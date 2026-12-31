import Foundation

/// 重命名中文日志服务：批量重命名后，把「原名 → 新名 + 素材内容中文描述」写入本地日志，
/// 支持查看与导出。日志保存在 Application Support，完全本地。
final class RenameLogService {
    static let shared = RenameLogService()

    struct Entry: Codable, Identifiable {
        var id: UUID = UUID()
        var date: Date
        var originalName: String
        var newName: String
        var summary: String
    }

    struct Batch: Codable, Identifiable {
        var id: UUID
        var date: Date
        var entries: [Entry]
    }

    private let fm = FileManager.default
    private let logURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("RenamePro", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("rename-log.json")
    }()

    private init() {}

    func append(entries: [Entry]) {
        var batches = load()
        let batch = Batch(id: UUID(), date: Date(), entries: entries)
        batches.append(batch)
        save(batches)
    }

    func load() -> [Batch] {
        guard let data = try? Data(contentsOf: logURL),
              let batches = try? JSONDecoder().decode([Batch].self, from: data) else { return [] }
        return batches
    }

    func clear() {
        try? fm.removeItem(at: logURL)
    }

    private func save(_ batches: [Batch]) {
        if let data = try? JSONEncoder().encode(batches) {
            try? data.write(to: logURL)
        }
    }

    /// 导出为纯文本日志
    func exportText() -> URL? {
        let batches = load()
        guard !batches.isEmpty else { return nil }
        var lines: [String] = []
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        for batch in batches.reversed() {
            lines.append("===== \(df.string(from: batch.date)) =====")
            for e in batch.entries {
                lines.append("\(e.originalName)  →  \(e.newName)")
                lines.append("    内容：\(e.summary)")
            }
            lines.append("")
        }
        let exportURL = logURL.deletingLastPathComponent().appendingPathComponent("rename-log.txt")
        try? lines.joined(separator: "\n").write(to: exportURL, atomically: true, encoding: .utf8)
        return exportURL
    }
}
