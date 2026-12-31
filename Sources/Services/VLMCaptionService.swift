import Foundation

/// 可选扩展：本地视觉语言大模型（VLM）看图描述服务。
///
/// 通过常驻子进程调用本机 MLX 视觉大模型（如 Qwen3.8-27B），输入图片路径输出中文描述。
/// 仅在用户手动点击「AI 深度描述」时使用，不参与默认批量识别，也不会阻塞界面。
///
/// 运行时完全可选：默认内置模型（MobileNetV2）不依赖它；若机器上有可用运行时，
/// 可通过环境变量 RENAMEPRO_PYTHON / RENAMEPRO_VLM_MODEL 指定，
/// 或放在 App 同级 `RenamePro-VLM/` 目录 / App 内 Resources/vlm 下自动发现。
@MainActor
final class VLMCaptionService: ObservableObject {
    static let shared = VLMCaptionService()

    /// 一个可用的本地视觉大模型规格（路径 + 展示名）。
    struct VLMModel: Identifiable, Equatable {
        let path: String
        let name: String
        var id: String { path }
    }

    @Published private(set) var isAvailable = false
    @Published private(set) var isBusy = false
    @Published private(set) var runtimeDescription = ""
    @Published var lastError: String?

    /// 扫描到的全部本地视觉大模型（4B / 8B / 32B 等）。
    @Published private(set) var availableModels: [VLMModel] = []
    /// 当前选用的模型（持久化到 UserDefaults，切换后下次启动沿用）。
    @Published var selectedModelPath: String? {
        didSet {
            if let p = selectedModelPath, !p.isEmpty {
                UserDefaults.standard.set(p, forKey: "vlm.selectedModelPath")
            } else {
                UserDefaults.standard.removeObject(forKey: "vlm.selectedModelPath")
            }
        }
    }

    private var process: Process?
    private var stdin: FileHandle?
    private var stdout: FileHandle?
    private var readBuffer = Data()
    private var pending: [(id: UUID, continuation: CheckedContinuation<String, Error>)] = []
    private var pendingStructured: [(id: UUID, continuation: CheckedContinuation<VLMStructuredResult, Error>)] = []
    private var pythonPath: String?
    private var modelPath: String?

    private let defaultPrompt = "请用一句简洁的中文描述这张图片的主要内容（主体、场景、氛围），直接给出描述，不要输出分析过程。"

    private init() {
        resolvePaths()
    }

    // MARK: - 运行时发现

    private func resolvePaths() {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        let resources = Bundle.main.resourceURL
        let appParent = Bundle.main.bundleURL.deletingLastPathComponent()

        // 1. 找 Python 运行时
        var py = env["RENAMEPRO_PYTHON"]
        if py == nil || !fm.isExecutableFile(atPath: py!) {
            let candidates: [String] = [
                resources?.appendingPathComponent("vlm/bin/python3").path,
                appParent.appendingPathComponent("RenamePro-VLM/python/bin/python3").path,
                appParent.appendingPathComponent("RenamePro-VLM/py/bin/python3").path,
                "\(NSHomeDirectory())/localreview/dist/本地素材工坊（便携版）.app/Contents/Resources/py/bin/python3"
            ].compactMap { $0 }
            py = candidates.first { fm.isExecutableFile(atPath: $0) }
        }

        // 2. 扫描全部本地视觉大模型（多规格：4B / 8B / 32B 等）
        var found: [VLMModel] = []
        var seenPaths = Set<String>()

        func addModel(_ path: String?) {
            guard let p = path, !p.isEmpty, fm.fileExists(atPath: p),
                  !seenPaths.contains(p) else { return }
            seenPaths.insert(p)
            let name = Self.displayName(forModelPath: p)
            found.append(VLMModel(path: p, name: name))
        }

        // 环境变量显式指定（优先）
        addModel(env["RENAMEPRO_VLM_MODEL"])

        // 扫描 ~/models/mlx/ 下所有 Qwen*-VL 目录
        let modelRoots: [String] = [
            "\(NSHomeDirectory())/models/mlx",
            (resources?.appendingPathComponent("vlm/models").path).map { $0 } ?? "",
            appParent.appendingPathComponent("RenamePro-VLM/models").path
        ]
        for root in modelRoots where fm.fileExists(atPath: root) {
            guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for name in entries {
                guard name.lowercased().contains("vl") else { continue }
                let full = (root as NSString).appendingPathComponent(name)
                // 只收录含 config.json 的完整模型目录（排除 ComfyUI 单文件等不完整目录）
                if fm.fileExists(atPath: (full as NSString).appendingPathComponent("config.json")) {
                    addModel(full)
                }
            }
        }

        // 兜底：旧的 Qwen3.8-27B 硬编码路径（若无扫描结果）
        addModel("\(NSHomeDirectory())/models/mlx/mlx-community--Qwen3.8-27B-8bit")

        // 按规格排序（4B < 8B < 32B，方便默认选较小/较快的模型；32B 等大模型排后）
        found.sort { Self.modelRank($0.path) < Self.modelRank($1.path) }
        availableModels = found
        let scriptExists = vmScriptURL != nil
        pythonPath = py

        // 3. 选定模型：优先用上次选择（若仍存在），否则用扫描到的第一个
        var chosen: String? = nil
        let saved = UserDefaults.standard.string(forKey: "vlm.selectedModelPath")
        if let s = saved, found.contains(where: { $0.path == s }) {
            chosen = s
        } else if let first = found.first {
            chosen = first.path
        }
        modelPath = chosen
        selectedModelPath = chosen   // 注意：会触发 didSet 持久化，但写入的是相同值，无害

        isAvailable = (py != nil) && (chosen != nil) && scriptExists
        if isAvailable, let modelPath = modelPath {
            runtimeDescription = "\(Self.displayName(forModelPath: modelPath))（MLX 本地）"
            lastError = nil
        } else {
            runtimeDescription = ""
            var missing: [String] = []
            if py == nil { missing.append("Python 运行时") }
            if chosen == nil { missing.append("模型权重") }
            if !scriptExists { missing.append("描述脚本") }
            lastError = "未检测到本地大模型（缺少：\(missing.joined(separator: "、"))），该功能为可选扩展，不影响内置模型识别"
        }
    }

    /// 当前选中视觉大模型的展示名（如 Qwen3-VL-4B-Instruct）；未检测到模型时为空。
    /// 基于 `selectedModelPath`（@Published）计算，模型切换或重新检测后界面会自动刷新。
    var activeModelDisplayName: String {
        guard let p = selectedModelPath, !p.isEmpty else { return "" }
        return Self.displayName(forModelPath: p)
    }

    /// 从模型目录名生成友好的展示名（如 mlx-community--Qwen3-VL-8B-Instruct-8bit → Qwen3-VL-8B）。
    static func displayName(forModelPath path: String) -> String {
        let base = (path as NSString).lastPathComponent
        var name = base
        // 去掉 mlx-community-- / lmstudio-community-- 等前缀
        for prefix in ["mlx-community--", "lmstudio-community--"] {
            if name.hasPrefix(prefix) { name = String(name.dropFirst(prefix.count)); break }
        }
        // 去掉量化后缀（-8bit / -4bit / -6bit / -5bit / -3bit / -bf16）
        let quantPatterns = ["-8bit", "-4bit", "-6bit", "-5bit", "-3bit", "-bf16"]
        for q in quantPatterns where name.hasSuffix(q) {
            name = String(name.dropLast(q.count))
            break
        }
        return name.isEmpty ? base : name
    }

    /// 模型规格排序权重：4B→1, 8B→2, 32B→3，其它→9（排在后面）。
    /// 注意排除量化后缀 -8bit/-4bit 的干扰，只匹配规格名（如 Qwen3-VL-4B）。
    private static func modelRank(_ path: String) -> Int {
        let lower = path.lowercased()
        if lower.contains("32b-instruct") || lower.contains("-32b-") { return 3 }
        if lower.contains("8b-instruct") || lower.contains("-8b-") { return 2 }
        if lower.contains("4b-instruct") || lower.contains("-4b-") { return 1 }
        // 兜底：用正则式匹配 -{数字}b- 段
        if lower.contains("32b") { return 3 }
        if lower.contains("8b") { return 2 }
        if lower.contains("4b") { return 1 }
        return 9
    }

    /// 切换当前模型（切换到新模型会终止旧进程，下次识别重新加载）。
    func selectModel(_ path: String) {
        guard path != modelPath else { return }
        // 终止当前进程，让下次 ensureStarted 用新模型启动
        stdout?.readabilityHandler = nil
        stdin?.closeFile()
        process?.terminate()
        failAllPending("已切换模型")
        resetProcess()
        modelPath = path
        selectedModelPath = path
        if isAvailable {
            runtimeDescription = "\(Self.displayName(forModelPath: path))（MLX 本地）"
        }
    }

    var vmScriptURL: URL? {
        Bundle.main.url(forResource: "vision_caption", withExtension: "py")
    }

    /// 重新检测运行时（模型管理页 / 设置页按钮）
    func recheck() {
        if process != nil && !(process?.isRunning ?? false) { resetProcess() }
        resolvePaths()
    }

    // MARK: - 子进程管理

    private func resetProcess() {
        stdin = nil
        stdout = nil
        process = nil
        readBuffer.removeAll()
    }

    private func failAllPending(_ message: String) {
        let items = pending
        pending.removeAll()
        for (_, cont) in items {
            cont.resume(throwing: NSError(domain: "VLMCaption", code: 2,
                                          userInfo: [NSLocalizedDescriptionKey: message]))
        }
        let structured = pendingStructured
        pendingStructured.removeAll()
        for (_, cont) in structured {
            cont.resume(throwing: NSError(domain: "VLMCaption", code: 2,
                                          userInfo: [NSLocalizedDescriptionKey: message]))
        }
    }

    private func ensureStarted() throws {
        if let process = process, process.isRunning { return }
        guard isAvailable, let pythonPath = pythonPath, let modelPath = modelPath, let script = vmScriptURL else {
            throw NSError(domain: "VLMCaption", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: lastError ?? "本地大模型不可用"])
        }

        let proc = Process()
        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = [script.path, "--serve", "--max-tokens", "160"]
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        proc.qualityOfService = .utility

        var env = ProcessInfo.processInfo.environment
        env["RENAMEPRO_VLM_MODEL"] = modelPath
        env["HF_HUB_OFFLINE"] = "1"
        env["TRANSFORMERS_OFFLINE"] = "1"
        env["PYTHONNOUSERSITE"] = "1"
        env["PYTHONDONTWRITEBYTECODE"] = "1"
        proc.environment = env

        try proc.run()
        process = proc
        stdin = inPipe.fileHandleForWriting
        stdout = outPipe.fileHandleForReading
        readBuffer.removeAll()
        isBusy = true

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            DispatchQueue.main.async {
                self?.consume(data)
            }
        }

        proc.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard let self = self, self.process === p else { return }
                self.isBusy = false
                let message = "本地大模型进程已退出（code \(p.terminationStatus)）"
                self.failAllPending(message)
                self.resetProcess()
                if p.terminationStatus != 0 { self.lastError = message }
            }
        }
    }

    private func consume(_ data: Data) {
        readBuffer.append(data)
        while let newline = readBuffer.firstIndex(of: 0x0A) {
            let lineData = readBuffer[..<newline]
            readBuffer.removeSubrange(...newline)
            handleLine(String(data: lineData, encoding: .utf8) ?? "")
        }
    }

    private func handleLine(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        // 优先匹配结构化请求（先处理 structured 队列）
        guard let id = json["request_id"] as? String else { return }
        if json["mode"] as? String == "structured" {
            guard let index = pendingStructured.firstIndex(where: { $0.0.uuidString == id }) else { return }
            guard let structuredObj = json["structured"] as? [String: Any] else {
                pendingStructured.remove(at:index).1.resume(throwing: CutError(json["error"] as? String ?? "模型识别失败"))
                isBusy = !pending.isEmpty || !pendingStructured.isEmpty
                return
            }
            isBusy = pending.count + pendingStructured.count > 1
            let (_, continuation) = pendingStructured.remove(at:index)
            let result = VLMStructuredResult(
                subject: structuredObj["subject"] as? String,
                scene: structuredObj["scene"] as? String,
                labels: (structuredObj["labels"] as? [String]) ?? [],
                summary: structuredObj["summary"] as? String,
                category: structuredObj["category"] as? String,
                shotSize: (structuredObj["shot_size"] as? String) ?? (structuredObj["景别"] as? String),
                cameraMovement: (structuredObj["camera_movement"] as? String) ?? (structuredObj["运镜"] as? String)
            )
            continuation.resume(returning: result)
            return
        }
        guard let index = pending.firstIndex(where: { $0.0.uuidString == id }) else { return }
        isBusy = pending.count + pendingStructured.count > 1
        let (_, continuation) = pending.remove(at:index)
        if json["ok"] as? Bool == true, let caption = json["caption"] as? String, !caption.isEmpty {
            continuation.resume(returning: caption)
        } else {
            continuation.resume(throwing: NSError(
                domain: "VLMCaption", code: 2,
                userInfo: [NSLocalizedDescriptionKey: json["error"] as? String ?? "描述生成失败"]))
        }
    }

    // MARK: - 请求

    /// 生成图片的中文描述（首次调用会加载模型，耗时较长；带超时保护）
    func caption(forImagePath path: String, prompt: String? = nil, editing: Bool = false, timeout: TimeInterval = 240) async throws -> String {
        guard isAvailable else {
            throw NSError(domain: "VLMCaption", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: lastError ?? "本地大模型不可用"])
        }
        try ensureStarted()
        isBusy = true

        let requestID = UUID()
        let finalPrompt = (prompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) ? defaultPrompt : prompt!
        let payload: [String: String] = ["request_id": requestID.uuidString, "image": path, "mode": editing ? "edit" : "caption", "prompt": finalPrompt.replacingOccurrences(of: "\n", with: " ")]

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            pending.append((requestID, continuation))
            do {
                let data = try JSONSerialization.data(withJSONObject: payload, options: [])
                guard let stdin = self.stdin else {
                    throw NSError(domain: "VLMCaption", code: 3,
                                  userInfo: [NSLocalizedDescriptionKey: "大模型进程输入通道不可用"])
                }
                stdin.write(data)
                stdin.write(Data([0x0A]))
            } catch {
                pending.removeAll { $0.id == requestID }
                continuation.resume(throwing: error)
                return
            }
            // 超时保护：避免 UI 永久等待
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self = self, let idx = self.pending.firstIndex(where: { $0.id == requestID }) else { return }
                let (_, cont) = self.pending.remove(at: idx)
                cont.resume(throwing: NSError(domain: "VLMCaption", code: 4,
                                              userInfo: [NSLocalizedDescriptionKey: "大模型描述超时（\(Int(timeout)) 秒）"]))
                self.isBusy = !self.pending.isEmpty
            }
        }
    }

    func shutdown() {
        stdout?.readabilityHandler = nil
        stdin?.closeFile()
        process?.terminate()
        failAllPending("应用退出")
        resetProcess()
    }

    // MARK: - 结构化识别（批量识别主通道）

    /// 用本地视觉大模型对图片做结构化识别：主体 / 场景 / 标签 / 一句话描述。
    /// 首次调用会加载模型（耗时较长），带超时保护；失败由调用方回退内置模型。
    func structuredResult(forImagePath path: String, prompt: String? = nil, timeout: TimeInterval = 300) async throws -> VLMStructuredResult {
        guard isAvailable else {
            throw NSError(domain: "VLMCaption", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: lastError ?? "本地大模型不可用"])
        }
        try ensureStarted()
        isBusy = true

        let requestID = UUID()
        var payload: [String: String] = ["request_id": requestID.uuidString, "image": path, "mode": "structured"]
        if let prompt = prompt?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
            payload["prompt"] = prompt.replacingOccurrences(of: "\n", with: " ")
        }

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<VLMStructuredResult, Error>) in
            pendingStructured.append((requestID, continuation))
            do {
                let data = try JSONSerialization.data(withJSONObject: payload, options: [])
                guard let stdin = self.stdin else {
                    throw NSError(domain: "VLMCaption", code: 3,
                                  userInfo: [NSLocalizedDescriptionKey: "大模型进程输入通道不可用"])
                }
                stdin.write(data)
                stdin.write(Data([0x0A]))
            } catch {
                pendingStructured.removeAll { $0.id == requestID }
                continuation.resume(throwing: error)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self = self, let idx = self.pendingStructured.firstIndex(where: { $0.id == requestID }) else { return }
                let (_, cont) = self.pendingStructured.remove(at: idx)
                cont.resume(throwing: NSError(domain: "VLMCaption", code: 4,
                                              userInfo: [NSLocalizedDescriptionKey: "大模型识别超时（\(Int(timeout)) 秒）"]))
                self.isBusy = !self.pending.isEmpty || !self.pendingStructured.isEmpty
            }
        }
    }
}
