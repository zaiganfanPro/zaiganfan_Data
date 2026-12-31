import Foundation

/// 重命名计划项
struct RenamePlanItem: Identifiable, Hashable {
    let id: UUID
    var source: URL
    var destination: URL
    var conflict: Conflict?
    var skipped: Bool = false
    var skipReason: String?
    /// 关联文件（RAW/XMP/字幕等）：随主文件一起重命名，保持同名
    var relatedFiles: [URL] = []

    enum Conflict: String, Hashable {
        case duplicateInBatch = "与批内其他文件重名"
        case existsOnDisk = "目标位置已存在同名文件"
        case unchanged = "新旧文件名相同"
    }
}

/// 关联文件移动记录（from 原位置 → to 新位置），用于撤销
struct RelatedFileMove: Codable, Hashable {
    let from: String
    let to: String
}

/// 重命名结果（一次批量操作）
struct RenameBatchResult {
    var succeeded: [(from: URL, to: URL)] = []
    var failed: [(url: URL, error: String)] = []
    var batchID: UUID
    /// 每个主文件的关联文件移动记录（key = 主文件源路径），用于撤销
    var relatedMovesBySource: [String: [RelatedFileMove]] = [:]
}

/// 重命名服务：生成计划 → 冲突检测 → 执行（重命名 + 归档到子目录）→ 记录撤销日志（JSON，本地）
final class RenameService {
    static let shared = RenameService()

    private let fm = FileManager.default
    private let undoLogURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("RenamePro", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("undo-log.json")
    }()

    struct UndoEntry: Codable {
        let batchID: UUID
        let date: Date
        let pairs: [Pair]
        struct Pair: Codable {
            let from: String
            let to: String
            var related: [RelatedFileMove] = []
        }
    }

    // MARK: - 计划生成

    func makePlan(items: [AssetItem], template: NamingTemplate, output: URL? = nil) -> [RenamePlanItem] {
        var plan: [RenamePlanItem] = []
        var usedNames: Set<String> = []

        for item in items {
            guard item.status == .analyzed, let suggested = item.suggestedName, !suggested.isEmpty else {
                continue
            }
            let dir = output ?? item.url.deletingLastPathComponent()
            var newStem = suggested

            // 整理模式：按组键放入子目录
            var targetDir = dir
            let group = template.organizeMode == .byProject ? template.project :
                template.organizeMode == .byOrganization ? template.organization :
                template.organizeMode.groupKey(for: item.analysis, language: template.outputLanguage)
            if let groupKey = group,
               !groupKey.isEmpty {
                targetDir = dir.appendingPathComponent(TemplateEngine.sanitize(groupKey), isDirectory: true)
            }

            var dest = targetDir.appendingPathComponent(newStem).appendingPathExtension(item.ext)
            var conflict: RenamePlanItem.Conflict?

            if dest.standardizedFileURL == item.url.standardizedFileURL {
                conflict = .unchanged
            } else {
                // 冲突处理：追加 -2, -3 ...，并标记冲突原因
                var n = 2
                var bumped = false
                while usedNames.contains(dest.path.lowercased()) || fm.fileExists(atPath: dest.path) {
                    let batchDup = usedNames.contains(dest.path.lowercased())
                    newStem = "\(suggested)-\(n)"
                    dest = targetDir.appendingPathComponent(newStem).appendingPathExtension(item.ext)
                    if !bumped {
                        conflict = batchDup ? .duplicateInBatch : .existsOnDisk
                        bumped = true
                    }
                    n += 1
                }
            }
            usedNames.insert(dest.path.lowercased())

            // 关联文件同步：识别同名附属文件（RAW/XMP/字幕等），一并重命名
            let related = template.renameRelated == false ? [] : RelatedFileService.relatedFiles(for: item)

            plan.append(RenamePlanItem(
                id: item.id,
                source: item.url,
                destination: dest,
                conflict: conflict,
                skipped: false,
                relatedFiles: related
            ))
        }
        return plan
    }

    // MARK: - 执行

    @discardableResult
    func execute(plan: [RenamePlanItem]) -> RenameBatchResult {
        var result = RenameBatchResult(batchID: UUID())
        for item in plan where !item.skipped && item.conflict != .unchanged {
            do {
                let parent = item.destination.deletingLastPathComponent()
                if !fm.fileExists(atPath: parent.path) {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                // 执行前再次确认目标不存在（防止计划生成后磁盘变化）
                if fm.fileExists(atPath: item.destination.path) {
                    throw NSError(domain: "RenameService", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "目标位置已存在同名文件"])
                }
                try fm.moveItem(at: item.source, to: item.destination)

                // 关联文件同步重命名：仅移动成功且目标不存在时才移动；失败不影响主文件
                var relatedMoves: [RelatedFileMove] = []
                for rel in item.relatedFiles {
                    let relDest = RelatedFileService.destinations(for: [rel], primaryNewURL: item.destination).first
                    guard let relDest = relDest, fm.fileExists(atPath: rel.path) else { continue }
                    if fm.fileExists(atPath: relDest.path) { continue } // 目标已存在则跳过该关联文件
                    do {
                        try fm.moveItem(at: rel, to: relDest)
                        relatedMoves.append(.init(from: rel.path, to: relDest.path))
                    } catch {
                        // 关联文件移动失败不阻塞主流程，仅记录到失败列表
                        result.failed.append((rel, "关联文件移动失败：\(error.localizedDescription)"))
                    }
                }

                result.succeeded.append((item.source, item.destination))
                if !relatedMoves.isEmpty {
                    result.relatedMovesBySource[item.source.path] = relatedMoves
                }
            } catch {
                result.failed.append((item.source, error.localizedDescription))
            }
        }
        if !result.succeeded.isEmpty {
            appendUndoLog(result: result)
        }
        return result
    }

    // MARK: - 撤销

    private func appendUndoLog(result: RenameBatchResult) {
        var entries = loadUndoLog()
        entries.append(UndoEntry(
            batchID: result.batchID,
            date: Date(),
            pairs: result.succeeded.map {
                .init(from: $0.from.path, to: $0.to.path,
                      related: result.relatedMovesBySource[$0.from.path] ?? [])
            }
        ))
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: undoLogURL)
        }
    }

    func loadUndoLog() -> [UndoEntry] {
        guard let data = try? Data(contentsOf: undoLogURL),
              let entries = try? JSONDecoder().decode([UndoEntry].self, from: data) else { return [] }
        return entries
    }

    /// 撤销最近一批重命名（目标文件仍存在且原位置空闲才回滚）
    /// 返回已还原的 (from: 当前位置, to: 原始位置) 对，供界面同步列表。
    @discardableResult
    func undoLastBatch() -> (pairs: [(from: URL, to: URL)], errors: [String]) {
        var entries = loadUndoLog()
        guard let last = entries.last else { return ([], ["没有可撤销的重命名记录"]) }
        var restored: [(from: URL, to: URL)] = []
        var errors: [String] = []
        for pair in last.pairs.reversed() {
            let current = URL(fileURLWithPath: pair.to)
            let original = URL(fileURLWithPath: pair.from)
            do {
                guard fm.fileExists(atPath: current.path) else {
                    errors.append("\(current.lastPathComponent)：文件已不存在，跳过")
                    continue
                }
                guard !fm.fileExists(atPath: original.path) else {
                    errors.append("\(original.lastPathComponent)：原位置已有文件，跳过")
                    continue
                }
                let parent = original.deletingLastPathComponent()
                if !fm.fileExists(atPath: parent.path) {
                    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                try fm.moveItem(at: current, to: original)
                restored.append((current, original))

                // 回滚关联文件（RAW/XMP/字幕等）
                for rel in pair.related.reversed() {
                    let relCurrent = URL(fileURLWithPath: rel.to)
                    let relOriginal = URL(fileURLWithPath: rel.from)
                    guard fm.fileExists(atPath: relCurrent.path) else { continue }
                    guard !fm.fileExists(atPath: relOriginal.path) else {
                        errors.append("\(relOriginal.lastPathComponent)：原位置已有文件，跳过")
                        continue
                    }
                    do {
                        try fm.moveItem(at: relCurrent, to: relOriginal)
                    } catch {
                        errors.append("\(relCurrent.lastPathComponent)：\(error.localizedDescription)")
                    }
                }
            } catch {
                errors.append("\(current.lastPathComponent)：\(error.localizedDescription)")
            }
        }
        if errors.isEmpty { entries.removeLast() }
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: undoLogURL)
        }
        return (restored, errors)
    }
}
