import Foundation

/// 素材分析表导出服务：
/// 汇总所有素材的标识、基础信息、识别结果与全部识别标签，导出为 CSV 或 TXT。
///
/// 兼容 WPS 表格与飞书在线表格一键导入：
/// - CSV 使用 UTF-8 编码并带 BOM（\u{FEFF}），避免中文乱码；
/// - 字段统一加引号并按 RFC 4180 转义（引号翻倍、含逗号/换行/引号的字段加引号），避免列错位；
/// - 列顺序固定稳定，标签展开为「标签1…标签N」多列，避免标签丢失。
final class AssetExportService {

    enum Format: String, CaseIterable, Identifiable {
        case csv, txt
        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .csv: return "CSV（WPS / 飞书表格）"
            case .txt: return "TXT（制表符分隔）"
            }
        }
        var fileExtension: String { rawValue }
    }

    struct Row {
        var index: Int
        var originalName: String
        var fileName: String
        var filePath: String
        var fileSize: String
        var kind: String
        var width: String
        var height: String
        var duration: String
        var date: String
        var status: String
        var subject: String
        var scene: String
        var labels: [String]
        var confidence: String
        var model: String
        var summary: String
    }

    /// 固定列头顺序（保证列顺序稳定）
    static let columns: [String] = [
        "序号", "原始文件名", "文件类型", "文件大小", "分辨率宽度", "分辨率高度",
        "时长(秒)", "拍摄/创建时间", "识别状态", "识别主体", "识别场景",
        "识别置信度", "识别模型", "标签1", "标签2", "标签3", "标签4", "标签5", "标签6",
        "中文描述", "文件路径"
    ]

    /// 标签最大列数（标签1…标签N）
    static let maxLabelColumns = 6

    private let fm = FileManager.default

    private var exportDirectory: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("RenamePro", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 行构建

    func buildRows(from assets: [AssetItem], modelDisplayName: (String) -> String) -> [Row] {
        let zh = ChineseLabelService.shared
        let sizeFormatter = ByteCountFormatter()
        sizeFormatter.countStyle = .file
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var rows: [Row] = []
        for (idx, item) in assets.enumerated() {
            let analysis = item.analysis
            var labels: [String] = []
            if let analysis = analysis {
                // 标签去重并翻译为中文（保持识别顺序，空值剔除）
                var seen = Set<String>()
                for raw in analysis.labels {
                    let t = zh.chinese(for: raw)
                    if !t.isEmpty, seen.insert(t).inserted {
                        labels.append(t)
                    }
                }
                // 补入主体/场景（若不在标签中）
                if let s = analysis.subject, !s.isEmpty {
                    let t = zh.chinese(for: s)
                    if seen.insert(t).inserted { labels.append(t) }
                }
            }

            let widthStr = analysis?.width.map(String.init) ?? ""
            let heightStr = analysis?.height.map(String.init) ?? ""
            let durationStr: String
            if let d = analysis?.duration, d > 0 {
                durationStr = d < 1 ? String(format: "%.2f", d) : String(format: "%.1f", d)
            } else {
                durationStr = ""
            }

            rows.append(Row(
                index: idx + 1,
                originalName: item.originalName,
                fileName: item.originalName,
                filePath: item.url.path,
                fileSize: sizeFormatter.string(fromByteCount: item.fileSize),
                kind: analysis?.mediaType ?? MetadataExtractor.mediaTypeName(item.kind),
                width: widthStr,
                height: heightStr,
                duration: durationStr,
                date: analysis?.date.map { df.string(from: $0) } ?? "",
                status: statusText(item.status),
                subject: analysis?.subject.map { zh.chinese(for: $0) } ?? "",
                scene: analysis?.scene.map { zh.chinese(for: $0) } ?? "",
                labels: labels,
                confidence: confidenceText(analysis),
                model: analysis.map { modelDisplayName($0.modelIdentifier) } ?? "",
                summary: analysis?.summary ?? ""
            ))
        }
        return rows
    }

    private func statusText(_ status: AssetItem.Status) -> String {
        switch status {
        case .pending: return "待分析"
        case .analyzing: return "分析中"
        case .analyzed: return "已识别"
        case .renamed: return "已重命名"
        case .failed: return "失败"
        case .skipped: return "跳过"
        }
    }

    private func confidenceText(_ analysis: AnalysisResult?) -> String {
        guard let analysis = analysis else { return "" }
        if analysis.modelIdentifier == "vlm" {
            return "语义识别"
        }
        if analysis.confidence > 0 {
            return String(format: "%.0f%%", analysis.confidence * 100)
        }
        return ""
    }

    // MARK: - 导出

    /// 导出为文件；返回写入的文件 URL。assets 为空时返回 nil。
    func export(assets: [AssetItem], format: Format, modelDisplayName: @escaping (String) -> String) -> URL? {
        guard !assets.isEmpty else { return nil }
        let rows = buildRows(from: assets, modelDisplayName: modelDisplayName)

        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let name = "素材分析表_\(df.string(from: Date())).\(format.fileExtension)"
        let url = exportDirectory.appendingPathComponent(name)

        let content: String
        switch format {
        case .csv: content = csv(rows: rows)
        case .txt: content = txt(rows: rows)
        }

        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return nil
        }
        return url
    }

    // MARK: - CSV 序列化（UTF-8 + BOM，RFC 4180 转义）

    private func csv(rows: [Row]) -> String {
        var lines: [String] = []
        lines.append(Self.columns.map(escapeCSV).joined(separator: ","))
        for row in rows {
            lines.append(csvLine(for: row).joined(separator: ","))
        }
        // 前置 BOM，保证 WPS/Excel 正确识别 UTF-8 中文
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    private func csvLine(for row: Row) -> [String] {
        var cells = [
            String(row.index), row.originalName, row.kind, row.fileSize,
            row.width, row.height, row.duration, row.date, row.status,
            row.subject, row.scene, row.confidence, row.model
        ]
        for i in 0..<Self.maxLabelColumns {
            cells.append(i < row.labels.count ? row.labels[i] : "")
        }
        cells.append(row.summary)
        cells.append(row.filePath)
        return cells.map(escapeCSV)
    }

    /// RFC 4180 转义：含逗号/引号/换行的字段加引号，引号翻倍
    private func escapeCSV(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }

    // MARK: - TXT 序列化（制表符分隔，UTF-8 + BOM）

    private func txt(rows: [Row]) -> String {
        var lines: [String] = []
        lines.append(Self.columns.joined(separator: "\t"))
        for row in rows {
            lines.append(txtLine(for: row).joined(separator: "\t"))
        }
        return "\u{FEFF}" + lines.joined(separator: "\n") + "\n"
    }

    private func txtLine(for row: Row) -> [String] {
        var cells = [
            String(row.index), row.originalName, row.kind, row.fileSize,
            row.width, row.height, row.duration, row.date, row.status,
            row.subject, row.scene, row.confidence, row.model
        ]
        for i in 0..<Self.maxLabelColumns {
            cells.append(i < row.labels.count ? row.labels[i] : "")
        }
        cells.append(row.summary)
        cells.append(row.filePath)
        // 制表符/换行替换，避免列错位
        return cells.map { $0.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }
    }
}
