import Foundation

/// 关联文件同步：识别与素材「同名不同扩展名」的附属文件（RAW 原片、XMP sidecar、字幕等），
/// 在重命名主素材时一并同步重命名，保持文件名一致（对标 RenamerX 的 rename_related_files）。
///
/// 规则：
/// - 关联文件必须是主素材同目录、同 stem（去掉扩展名的文件名）的文件；
/// - 扩展名在可配置的关联扩展名集合内（RAW / sidecar / 字幕 / 项目工程文件等）；
/// - 仅重命名、不移动目录（关联文件跟随主素材所在目标目录）；
/// - 纯本地、只读扫描，不修改任何文件，由 RenameService 调用执行。
enum RelatedFileService {

    /// 关联扩展名集合（小写，含点）。命中即视为关联文件。
    static let relatedExtensions: Set<String> = [
        // RAW 原片
        "arw", "cr2", "cr3", "nef", "nrw", "dng", "orf", "rw2", "raf", "pef", "srw", "raw",
        // sidecar / 元数据
        "xmp", "aae", "thm", "pp3", "on1", "cos", "dop",
        // 字幕 / 媒体附属
        "srt", "ass", "ssa", "vtt", "lrc",
        // 缩略图 / 预览
        "jpg", "jpeg",
    ]

    /// 查找某素材的关联文件（同目录、同 stem、扩展名在关联集合内、非自身）。
    static func relatedFiles(for item: AssetItem, in directory: URL? = nil) -> [URL] {
        let fm = FileManager.default
        let dir = directory ?? item.url.deletingLastPathComponent()
        let stem = item.url.deletingPathExtension().lastPathComponent

        guard let contents = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
            return []
        }

        let selfPath = item.url.standardizedFileURL.path
        var result: [URL] = []
        for url in contents {
            guard url.standardizedFileURL.path != selfPath else { continue }
            guard url.deletingPathExtension().lastPathComponent == stem else { continue }
            let ext = url.pathExtension.lowercased()
            guard relatedExtensions.contains(ext) else { continue }
            // 排除「主素材本身就是 jpg 但另一个 jpg 是别的」歧义：仅当扩展名确认为关联类
            result.append(url)
        }
        return result.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// 生成关联文件的目标路径：跟随主素材的新目标目录，保持原扩展名。
    static func destinations(for related: [URL], primaryNewURL: URL) -> [URL] {
        let dir = primaryNewURL.deletingLastPathComponent()
        let newStem = primaryNewURL.deletingPathExtension().lastPathComponent
        return related.map { dir.appendingPathComponent(newStem).appendingPathExtension($0.pathExtension) }
    }
}
