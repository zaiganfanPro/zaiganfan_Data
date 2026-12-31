import Foundation

/// 文件导入：收集文件/文件夹中的素材（跳过隐藏文件与目录）
enum FileImportService {

    static func collect(urls: [URL], recursive: Bool = true) -> [AssetItem] {
        var items: [AssetItem] = []
        let fm = FileManager.default

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
                guard let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, recursive ? [] : .skipsSubdirectoryDescendants]
                ) else { continue }
                for case let fileURL as URL in enumerator {
                    if let item = makeItem(fileURL) { items.append(item) }
                }
            } else if let item = makeItem(url) {
                items.append(item)
            }
        }
        // 去重 + 排序，保证序号稳定
        var seen = Set<String>()
        return items
            .filter { seen.insert($0.url.standardizedFileURL.path).inserted }
            .sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
    }

    private static func makeItem(_ url: URL) -> AssetItem? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true else { return nil }
        let kind = AssetItem.AssetKind(url: url)
        guard kind != .other else { return nil }  // 仅处理媒体素材
        return AssetItem(
            id: UUID(),
            url: url,
            kind: kind,
            fileSize: Int64(values.fileSize ?? 0)
        )
    }
}
