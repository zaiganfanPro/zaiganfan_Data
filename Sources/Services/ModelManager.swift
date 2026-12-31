import Foundation
import CoreML
import Vision
import CryptoKit

/// 本地模型管理器：
/// - 内置 MobileNetV2（随 App 打包，首次启动在本机编译为 .mlmodelc，离线可用，Intel/Apple 芯片通用）
/// - 系统 Vision 分类器（永远可用的兜底）
/// - 扫描/导入本地 CoreML 图像分类模型（自动校验兼容性）
/// - 可选远程清单升级 / 下载扩展
@MainActor
final class ModelManager: ObservableObject {
    static let shared = ModelManager()

    @Published private(set) var models: [ModelInfo] = []
    @Published private(set) var activeModelID: String = "bundled-mobilenetv2"
    @Published private(set) var preparingBundled = false
    @Published private(set) var scanProgress: String?
    @Published var downloadProgress: [String: Double] = [:]
    @Published var lastError: String?
    @Published var lastMessage: String?

    /// 远程清单地址（可选，用于模型升级分发）
    @Published var manifestURL: URL? {
        didSet { UserDefaults.standard.set(manifestURL?.absoluteString, forKey: Keys.manifestURL) }
    }

    let bundledModelID = "bundled-mobilenetv2"
    let visionModelID = "vision-system"
    private let bundledVersion = "1.0"
    private let bundledResourceName = "MobileNetV2"

    private enum Keys {
        static let activeModel = "model.active.v2"
        static let manifestURL = "model.manifestURL"
        static let importedModels = "model.imported.v2"
    }

    let modelsDirectory: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("RenamePro/Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private var analyzerCache: [String: (url: URL, analyzer: any AssetAnalyzer)] = [:]

    private init() {
        let defaults = UserDefaults.standard
        if let s = defaults.string(forKey: Keys.manifestURL), let u = URL(string: s) { manifestURL = u }

        var list: [ModelInfo] = [
            ModelInfo(
                id: bundledModelID,
                displayName: "内置 MobileNetV2（中文）",
                version: bundledVersion,
                summary: "随应用打包的 Apple MobileNetV2 图像分类模型，1000 类物体识别并映射为中文，完全离线，Intel 与 Apple 芯片通用。",
                kind: .coreMLClassifier,
                downloadURL: nil,
                labelsURL: nil,
                sha256: nil,
                sizeBytes: 24_700_000,
                isBuiltIn: false,
                bundledResource: bundledResourceName,
                localState: .downloaded
            ),
            ModelInfo(
                id: visionModelID,
                displayName: "系统视觉分类器",
                version: "1.0",
                summary: "macOS 内置 Vision 分类器，无需模型文件；旧系统为 ImageNet 分类，新系统为场景/物体标签。",
                kind: .visionBuiltin,
                downloadURL: nil,
                labelsURL: nil,
                sha256: nil,
                sizeBytes: nil,
                isBuiltIn: true,
                bundledResource: nil,
                localState: .downloaded
            )
        ]

        if let data = defaults.data(forKey: Keys.importedModels),
           let saved = try? JSONDecoder().decode([ModelInfo].self, from: data) {
            list.append(contentsOf: saved)
        }
        // 清理已被外部删除的本地导入模型
        let cleaned = list.filter { model in
            if model.id.hasPrefix("local-") {
                return FileManager.default.fileExists(atPath: self.modelDirectory(for: model).path)
            }
            return true
        }
        models = cleaned

        let savedActive = defaults.string(forKey: Keys.activeModel) ?? bundledModelID
        activeModelID = cleaned.contains(where: { $0.id == savedActive }) ? savedActive : bundledModelID
        refreshLocalStates()
        // 用户可能直接放入本地模型。只在明确删除模型时移除对应目录。
    }

    // MARK: - 状态

    func modelDirectory(for model: ModelInfo) -> URL {
        modelsDirectory.appendingPathComponent("\(model.id)-\(model.version)", isDirectory: true)
    }

    func bundledCompiledURL() -> URL {
        modelsDirectory
            .appendingPathComponent("\(bundledModelID)-\(bundledVersion)", isDirectory: true)
            .appendingPathComponent("\(bundledResourceName).mlmodelc", isDirectory: true)
    }

    /// 可加载的模型路径（.mlmodelc / .mlmodel / .mlpackage）
    func compiledURL(for model: ModelInfo) -> URL? {
        if model.id == visionModelID { return nil }
        let dir = modelDirectory(for: model)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        if let c = items.first(where: { $0.pathExtension == "mlmodelc" }) { return c }
        if let m = items.first(where: { $0.pathExtension == "mlmodel" || $0.pathExtension == "mlpackage" }) { return m }
        return nil
    }

    private func refreshLocalStates() {
        let fm = FileManager.default
        for i in models.indices {
            if models[i].id == visionModelID {
                models[i].localState = .downloaded
                continue
            }
            if models[i].localState == .downloading { continue }
            if models[i].id == bundledModelID {
                models[i].localState = fm.fileExists(atPath: bundledCompiledURL().path) ? .downloaded : .notDownloaded
                continue
            }
            if compiledURL(for: models[i]) != nil {
                models[i].localState = .downloaded
            } else if models[i].downloadURL == nil {
                models[i].localState = .failed
            } else {
                models[i].localState = .notDownloaded
            }
        }
    }

    // MARK: - 内置模型准备

    /// 首次启动时把打包的 MobileNetV2 在本机编译为 .mlmodelc（几秒钟，异步不阻塞界面）
    func ensureBundledModelReady() async {
        guard !preparingBundled else { return }
        if FileManager.default.fileExists(atPath: bundledCompiledURL().path) {
            refreshLocalStates()
            return
        }
        guard let source = Bundle.main.url(forResource: bundledResourceName, withExtension: "mlmodel") else {
            lastError = "应用包内缺少内置模型 \(bundledResourceName).mlmodel"
            refreshLocalStates()
            return
        }
        preparingBundled = true
        let destDir = modelsDirectory.appendingPathComponent("\(bundledModelID)-\(bundledVersion)", isDirectory: true)
        let dest = bundledCompiledURL()
        do {
            try await Task.detached(priority: .utility) { () -> Void in
                let fm = FileManager.default
                try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
                let compiled = try MLModel.compileModel(at: source)
                try? fm.removeItem(at: dest)
                try fm.copyItem(at: compiled, to: dest)
            }.value
            analyzerCache.removeAll()
            refreshLocalStates()
            lastError = nil
        } catch {
            lastError = "内置模型初始化失败：\(error.localizedDescription)"
        }
        preparingBundled = false
    }

    /// 重置为内置模型（修复"无法识别"时常用于恢复默认）
    func resetToDefault() async {
        lastError = nil
        lastMessage = "已重置为内置模型"
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Keys.activeModel)
        activeModelID = bundledModelID
        analyzerCache.removeAll()
        await ensureBundledModelReady()
    }

    // MARK: - 激活与分析器

    func activate(modelID: String) {
        guard let model = models.first(where: { $0.id == modelID }) else { return }
        if modelID != visionModelID && modelID != bundledModelID && compiledURL(for: model) == nil {
            lastError = "模型「\(model.displayName)」尚未就绪，无法激活"
            return
        }
        activeModelID = modelID
        UserDefaults.standard.set(modelID, forKey: Keys.activeModel)
        lastError = nil
    }

    /// 根据当前激活模型构造分析器；任何异常都会回退到可用的系统 Vision 分类器
    func makeActiveAnalyzer() -> any AssetAnalyzer {
        if activeModelID == visionModelID { return VisionAnalyzer() }
        if let m = models.first(where: { $0.id == activeModelID }),
           let url = compiledURL(for: m), let a = cachedAnalyzer(for: m, url: url) {
            return a
        }
        if activeModelID != bundledModelID,
           let m = models.first(where: { $0.id == bundledModelID }),
           let url = compiledURL(for: m), let a = cachedAnalyzer(for: m, url: url) {
            return a
        }
        return VisionAnalyzer()
    }

    private func cachedAnalyzer(for model: ModelInfo, url: URL) -> (any AssetAnalyzer)? {
        if let cached = analyzerCache[model.id], cached.url == url { return cached.analyzer }
        guard let analyzer = try? CoreMLAnalyzer(modelInfo: model, compiledURL: url) else { return nil }
        analyzerCache[model.id] = (url, analyzer)
        return analyzer
    }

    var activeModelDisplayName: String {
        models.first(where: { $0.id == activeModelID })?.displayName ?? "系统视觉分类器"
    }

    func displayName(for modelID: String) -> String {
        if modelID == "vlm" {
            let name = VLMCaptionService.shared.activeModelDisplayName
            return name.isEmpty ? "本地视觉大模型" : name
        }
        if modelID == "metadata" { return "元数据" }
        return models.first(where: { $0.id == modelID })?.displayName ?? modelID
    }

    // MARK: - 下载（远程清单扩展）

    func refreshRemoteManifest() async {
        guard let manifestURL = manifestURL else { return }
        do {
            let (data, _) = try await URLSession.shared.dataCompat(from: manifestURL)
            let manifest = try JSONDecoder().decode(ModelManifest.self, from: data)
            var merged = models
            for remote in manifest.models where remote.id != bundledModelID && remote.id != visionModelID {
                if let idx = merged.firstIndex(where: { $0.id == remote.id }) {
                    var m = remote
                    let ready = merged[idx].localState == .downloaded && compiledURL(for: merged[idx]) != nil && merged[idx].version == remote.version
                    m.localState = ready ? .downloaded : .notDownloaded
                    merged[idx] = m
                } else {
                    var m = remote
                    m.localState = .notDownloaded
                    merged.append(m)
                }
            }
            models = merged
            refreshLocalStates()
            lastMessage = "模型清单已更新（共 \(merged.count) 个）"
        } catch {
            lastError = "拉取模型清单失败：\(error.localizedDescription)"
        }
    }

    func download(modelID: String) async {
        guard let idx = models.firstIndex(where: { $0.id == modelID }),
              let url = models[idx].downloadURL else { return }
        let model = models[idx]
        models[idx].localState = .downloading
        downloadProgress[modelID] = 0.1
        lastError = nil
        do {
            let (data, _) = try await URLSession.shared.dataCompat(from: url)
            downloadProgress[modelID] = 0.5
            if let expected = model.sha256 {
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                guard digest == expected.lowercased() else {
                    throw NSError(domain: "ModelManager", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: "模型文件校验失败（SHA256 不匹配）"])
                }
            }
            let fm = FileManager.default
            let destDir = modelDirectory(for: model)
            try? fm.removeItem(at: destDir)
            try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
            let raw = destDir.appendingPathComponent(url.lastPathComponent)
            try data.write(to: raw)
            if let labelsURL = model.labelsURL,
               let (labelsData, _) = try? await URLSession.shared.dataCompat(from: labelsURL) {
                try? labelsData.write(to: destDir.appendingPathComponent("labels_zh.json"))
                ChineseLabelService.shared.mergeExtraLabels(data: labelsData)
            }
            let ext = raw.pathExtension.lowercased()
            if ext == "mlpackage" || ext == "mlmodel" {
                let rawURL = raw
                let compiled = try await Task.detached(priority: .userInitiated) { try MLModel.compileModel(at: rawURL) }.value
                let dest = destDir.appendingPathComponent(compiled.lastPathComponent)
                try? fm.removeItem(at: dest)
                try fm.moveItem(at: compiled, to: dest)
                try? fm.removeItem(at: raw)
            }
            downloadProgress[modelID] = 1.0
            analyzerCache.removeValue(forKey: modelID)
            refreshLocalStates()
            if models.first(where: { $0.id == modelID })?.localState == .downloaded {
                lastMessage = "模型「\(model.displayName)」已就绪"
            } else {
                models[idx].localState = .failed
            }
        } catch {
            models[idx].localState = .failed
            lastError = "下载失败：\(error.localizedDescription)"
        }
        downloadProgress[modelID] = nil
    }

    func delete(modelID: String) {
        guard let idx = models.firstIndex(where: { $0.id == modelID }),
              modelID != bundledModelID, modelID != visionModelID, !models[idx].isBuiltIn else { return }
        let dir = modelDirectory(for: models[idx])
        try? FileManager.default.removeItem(at: dir)
        analyzerCache.removeValue(forKey: modelID)
        models.remove(at: idx)
        persistImported()
        if activeModelID == modelID { activate(modelID: bundledModelID) }
    }

    // MARK: - 扫描/导入本地模型

    /// 扫描并校验目录下的 CoreML 图像分类模型，兼容的导入到应用模型目录（异步、逐个校验）
    func scanAndImportLocalModels(in directory: URL) async {
        guard scanProgress == nil else { return }
        scanProgress = "正在扫描…"
        lastMessage = nil
        lastError = nil

        let root = directory
        let candidates = await Task.detached(priority: .userInitiated) {
            ModelManager.findModelCandidates(in: root)
        }.value
        guard !candidates.isEmpty else {
            scanProgress = nil
            lastMessage = "未在该文件夹发现 CoreML 模型（.mlmodel / .mlpackage / .mlmodelc）"
            return
        }

        let maxCount = 40
        let targets = Array(candidates.prefix(maxCount))
        var imported = 0
        var skipped = 0
        var reasons: [String] = []

        for (i, url) in targets.enumerated() {
            scanProgress = "正在校验模型 \(i + 1)/\(targets.count)：\(url.lastPathComponent)"
            await Task.yield()

            let base = url.deletingPathExtension().lastPathComponent
            let id = "local-" + Self.slug(base) + "-" + Self.shortHash(url.standardizedFileURL.path)
            if models.contains(where: { $0.id == id }) {
                skipped += 1
                continue
            }

            let result = await Task.detached(priority: .userInitiated) { () -> Result<(URL, Int64), Error> in
                do {
                    let (compiled, size) = try ModelManager.compileAndValidate(candidate: url)
                    return .success((compiled, size))
                } catch {
                    return .failure(error)
                }
            }.value

            switch result {
            case .success(let (compiledDir, size)):
                let destDir = modelsDirectory.appendingPathComponent("\(id)-local", isDirectory: true)
                do {
                    let fm = FileManager.default
                    try? fm.removeItem(at: destDir)
                    try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
                    let dest = destDir.appendingPathComponent(compiledDir.lastPathComponent)
                    try fm.copyItem(at: compiledDir, to: dest)
                    try? fm.removeItem(at: compiledDir)
                    let model = ModelInfo(
                        id: id, displayName: base, version: "local",
                        summary: "本地导入的 CoreML 图像分类模型：\(url.lastPathComponent)",
                        kind: .coreMLClassifier, downloadURL: nil, labelsURL: nil, sha256: nil,
                        sizeBytes: size, isBuiltIn: false, bundledResource: nil, localState: .downloaded
                    )
                    models.append(model)
                    persistImported()
                    imported += 1
                } catch {
                    skipped += 1
                    reasons.append("\(url.lastPathComponent)：写入失败")
                }
            case .failure(let error):
                skipped += 1
                reasons.append("\(url.lastPathComponent)：\(error.localizedDescription)")
            }
        }

        if candidates.count > maxCount {
            reasons.insert("候选模型较多，仅校验了前 \(maxCount) 个", at: 0)
        }
        scanProgress = nil
        var msg = "扫描完成：导入 \(imported) 个，跳过 \(skipped) 个"
        if let first = reasons.first { msg += "（\(first)\(reasons.count > 1 ? " 等" : "")）" }
        lastMessage = msg
        refreshLocalStates()
    }

    private func persistImported() {
        let imported = models.filter { $0.id.hasPrefix("local-") }
        if let data = try? JSONEncoder().encode(imported) {
            UserDefaults.standard.set(data, forKey: Keys.importedModels)
        }
    }

    // MARK: - 非隔离的校验/扫描工具

    nonisolated static func findModelCandidates(in directory: URL, limit: Int = 200) -> [URL] {
        let fm = FileManager.default
        let rootPath = directory.standardizedFileURL.path
        let skipPrefixes = ["/System/", "/Library/", "/Applications/", "/usr/", "/bin/", "/sbin/"]
        for p in skipPrefixes where rootPath.hasPrefix(p) { return [] }

        var result: [URL] = []
        var seen = Set<String>()
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return [] }

        for case let url as URL in enumerator {
            let path = url.standardizedFileURL.path
            if skipPrefixes.contains(where: { path.hasPrefix($0) }) {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            let ext = url.pathExtension.lowercased()
            guard ext == "mlmodel" || ext == "mlpackage" || ext == "mlmodelc" else { continue }
            if seen.insert(path.lowercased()).inserted {
                result.append(url)
            }
            if ext != "mlmodel" { enumerator.skipDescendants() }
            if result.count >= limit { break }
        }
        return result
    }

    /// 编译（如需要）并校验模型是否兼容：图像输入 + 分类输出
    nonisolated static func compileAndValidate(candidate: URL) throws -> (compiled: URL, size: Int64) {
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory.appendingPathComponent("RenameProModel-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        do {
            let ext = candidate.pathExtension.lowercased()
            let compiled: URL
            if ext == "mlmodelc" {
                let dest = tmpRoot.appendingPathComponent(candidate.lastPathComponent)
                try fm.copyItem(at: candidate, to: dest)
                compiled = dest
            } else {
                let out = try MLModel.compileModel(at: candidate)
                let dest = tmpRoot.appendingPathComponent(out.lastPathComponent)
                try fm.copyItem(at: out, to: dest)
                compiled = dest
            }
            let model = try MLModel(contentsOf: compiled)
            let desc = model.modelDescription
            let hasImageInput = desc.inputDescriptionsByName.values.contains { $0.type == .image }
            guard hasImageInput else {
                throw NSError(domain: "ModelManager", code: 11,
                              userInfo: [NSLocalizedDescriptionKey: "不是图像模型（输入不含图像）"])
            }
            var hasClassLabels = false
            if #available(macOS 11.0, *) {
                hasClassLabels = !(desc.classLabels?.isEmpty ?? true)
            }
            let outputTypes = desc.outputDescriptionsByName.values.map { $0.type }
            guard hasClassLabels || outputTypes.contains(.dictionary) || outputTypes.contains(.string) else {
                throw NSError(domain: "ModelManager", code: 12,
                              userInfo: [NSLocalizedDescriptionKey: "不是图像分类模型（输出不含分类标签）"])
            }
            _ = try VNCoreMLModel(for: model)
            let size = directorySize(compiled)
            return (compiled, size)
        } catch {
            try? fm.removeItem(at: tmpRoot)
            throw error
        }
    }

    nonisolated static func directorySize(_ url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        var total: Int64 = 0
        if let en = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let f as URL in en {
                total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }

    nonisolated static func slug(_ s: String) -> String {
        var out = ""
        for ch in s.lowercased() {
            if ch.isLetter || ch.isNumber {
                out.append(ch)
            } else if !out.hasSuffix("-") {
                out.append("-")
            }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return trimmed.isEmpty ? "model" : String(trimmed.prefix(32))
    }

    nonisolated static func shortHash(_ s: String) -> String {
        let digest = SHA256.hash(data: Data(s.utf8))
        return digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    }
}
