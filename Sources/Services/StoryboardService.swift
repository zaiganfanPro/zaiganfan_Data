import Foundation

/// 分镜表服务（迁移自「本地素材工坊」台本/时间线的核心能力）：
/// - 根据已分类素材的内容（主体/场景/标签/分类/描述 + 景别/运镜）自动生成分镜表；
/// - 镜头顺序遵循源软件「按真实拍摄时间排序」的叙事原则；
/// - 支持 JSON 持久化（跨次启动保留编辑结果）与 CSV / Markdown 导出。
final class StoryboardService {
    static let shared = StoryboardService(directory: ProcessInfo.processInfo.environment["JINGXU_ROUGH_OUTPUT"].map { URL(fileURLWithPath:$0) })

    /// 可选自定义目录（自检 / 测试用；默认使用 Application Support/RenamePro）
    private let customDir: URL?

    init(directory: URL? = nil) {
        self.customDir = directory
    }

    enum ExportFormat: String, CaseIterable {
        case csv, markdown
        var displayName: String {
            switch self {
            case .csv: return "CSV 表格"
            case .markdown: return "Markdown 表格"
            }
        }
        var fileExtension: String { self == .csv ? "csv" : "md" }
    }

    struct GenerationOutcome {
        var shots: [StoryboardShot]
        var skipped: Int
        var usedVLM: Bool
    }

    private let fm = FileManager.default

    private var appSupportDir: URL {
        if let customDir = customDir {
            try? fm.createDirectory(at: customDir, withIntermediateDirectories: true)
            return customDir
        }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("RenamePro", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var storeURL: URL { appSupportDir.appendingPathComponent("storyboard.json") }

    // MARK: - 生成分镜表

    /// 从已分析素材生成分镜表。返回 shots（按拍摄时间升序）、跳过的未识别素材数与是否使用了 Qwen 深度结果。
    func generate(from assets: [AssetItem]) -> GenerationOutcome {
        let eligible = assets.filter { $0.analysis != nil }
        let skipped = assets.count - eligible.count

        // 按拍摄时间升序（无时间排后），还原现场叙事顺序；同一时间按文件名稳定排序
        let sorted = eligible.sorted { a, b in
            switch (a.analysis?.date, b.analysis?.date) {
            case let (da?, db?) where da != db:
                return da < db
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return a.url.lastPathComponent.localizedStandardCompare(b.url.lastPathComponent) == .orderedAscending
            }
        }

        var shots: [StoryboardShot] = []
        for item in sorted {
            if let shot = Self.makeShot(from: item) { shots.append(shot) }
        }
        let usedVLM = shots.contains { $0.source == "vlm" }
        return GenerationOutcome(shots: shots, skipped: skipped, usedVLM: usedVLM)
    }

    /// 把单个素材转换为一条分镜镜头（生成与「添加镜头」共用）。
    static func makeShot(from item: AssetItem) -> StoryboardShot? {
        guard let analysis = item.analysis else { return nil }
        let desc = makeDescription(analysis: analysis, asset: item)
        let shotSize = ShotMetadataService.normalizeShotSize(analysis.shotSize)
            ?? ShotMetadataService.inferShotSize(subject: analysis.subject, scene: analysis.scene,
                                                 labels: analysis.labels, category: analysis.category)
        let movement = ShotMetadataService.normalizeCameraMovement(analysis.cameraMovement)
            ?? ShotMetadataService.inferCameraMovement(subject: analysis.subject, scene: analysis.scene,
                                                       labels: analysis.labels, category: analysis.category)
        let duration = ShotMetadataService.defaultShotDuration(kind: item.kind, assetDuration: analysis.duration)
        let source = analysis.modelIdentifier == "vlm" ? "vlm" : "builtin"
        return StoryboardShot(
            assetPath: item.url.path,
            assetName: item.url.lastPathComponent,
            assetKind: item.kind.rawValue,
            description: desc,
            shotSize: shotSize,
            cameraMovement: movement,
            duration: duration,
            narration: "",
            category: analysis.category ?? "",
            source: source
        )
    }

    /// 画面描述：优先一句话内容描述，其次由主体/场景/标签拼装，最后退回素材名。
    static func makeDescription(analysis: AnalysisResult, asset: AssetItem) -> String {
        if let s = analysis.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        var parts: [String] = []
        if let subject = analysis.subject, !subject.isEmpty { parts.append(subject) }
        if let scene = analysis.scene, !scene.isEmpty, scene != analysis.subject { parts.append(scene) }
        if !analysis.labels.isEmpty { parts.append(analysis.labels.prefix(3).joined(separator: "、")) }
        return parts.isEmpty ? asset.stem : parts.joined(separator: " · ")
    }

    /// 全部镜头总时长（秒）
    static func totalDuration(_ shots: [StoryboardShot]) -> Double {
        ((shots.reduce(0) { $0 + $1.duration }) * 10).rounded() / 10
    }

    // MARK: - 持久化

    func load() -> [StoryboardShot] {
        guard let data = try? Data(contentsOf: storeURL),
              let shots = try? JSONDecoder().decode([StoryboardShot].self, from: data) else { return [] }
        return shots
    }

    func save(_ shots: [StoryboardShot]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(shots) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    // MARK: - 导出

    /// 导出分镜表（CSV / Markdown），返回写入的文件路径。
    func export(_ shots: [StoryboardShot], format: ExportFormat) -> URL? {
        guard !shots.isEmpty else { return nil }
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let base = "分镜表_\(df.string(from: Date()))"
        let url = appSupportDir.appendingPathComponent(base + "." + format.fileExtension)

        switch format {
        case .csv:
            var lines: [String] = []
            lines.append(["序号", "关联素材", "画面描述", "景别", "运镜", "时长(秒)", "旁白", "分类", "素材路径"].map(csvEscape).joined(separator: ","))
            for (i, s) in shots.enumerated() {
                let cols = [
                    String(i + 1),
                    s.assetName,
                    s.description,
                    s.shotSize,
                    s.cameraMovement,
                    String(format: "%.1f", s.duration),
                    s.narration,
                    s.category,
                    s.assetPath
                ]
                lines.append(cols.map(csvEscape).joined(separator: ","))
            }
            // UTF-8 BOM + CRLF，兼容 WPS / 飞书表格直接导入
            let content = "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
            guard let data = content.data(using: .utf8) else { return nil }
            do { try data.write(to: url, options: .atomic); return url } catch { return nil }

        case .markdown:
            var lines: [String] = []
            lines.append("# 分镜表")
            lines.append("")
            lines.append("- 镜头数：\(shots.count)")
            lines.append(String(format: "- 总时长：%.1f 秒", Self.totalDuration(shots)))
            lines.append("")
            lines.append("| 序号 | 关联素材 | 画面描述 | 景别 | 运镜 | 时长 | 旁白 | 分类 |")
            lines.append("| --- | --- | --- | --- | --- | --- | --- | --- |")
            for (i, s) in shots.enumerated() {
                let row = [
                    String(i + 1),
                    s.assetName,
                    s.description,
                    s.shotSize,
                    s.cameraMovement,
                    s.durationText,
                    s.narration,
                    s.category
                ].map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
                lines.append("| " + row.joined(separator: " | ") + " |")
            }
            let content = lines.joined(separator: "\n") + "\n"
            guard let data = content.data(using: .utf8) else { return nil }
            do { try data.write(to: url, options: .atomic); return url } catch { return nil }
        }
    }

    private func csvEscape(_ s: String) -> String {
        let needsQuote = s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r")
        let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
        return needsQuote ? "\"\(escaped)\"" : escaped
    }
}
