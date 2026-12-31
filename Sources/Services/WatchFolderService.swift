import Foundation

/// 监控文件夹：监听目录变化，等文件写入稳定（防抖 1.2 秒）后把新素材交给回调加入识别队列。
/// 以文件 inode 作为身份标识，因此对监控目录内文件做重命名不会把同一文件再次当作新文件导入。
@MainActor
final class WatchFolderService: ObservableObject {
    static let shared = WatchFolderService()

    @Published private(set) var watchedFolders: [URL] = []

    /// 新素材回调（在主线程调用）
    var onNewFiles: (([URL]) -> Void)?

    @Published private(set) var paused = Set(UserDefaults.standard.stringArray(forKey:"watch.paused") ?? [])
    func togglePaused(_ url: URL) {
        let path = url.standardizedFileURL.path
        if paused.contains(path) {
            paused.remove(path)
            scheduleScan(path:path)
        } else {
            paused.insert(path)
        }
        UserDefaults.standard.set(Array(paused), forKey:"watch.paused")
    }

    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var knownIdentities: [String: Set<String>] = [:]
    private var pendingWork: [String: DispatchWorkItem] = [:]

    private enum Key { static let folders = "watch.folders.v2" }

    private init() {
        let paths = UserDefaults.standard.stringArray(forKey: Key.folders) ?? []
        for path in paths {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: path) {
                add(url: url, persist: false)
            }
        }
    }

    private static func identity(of url: URL) -> String {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let number = attrs[.systemFileNumber] as? NSNumber {
            return number.stringValue
        }
        return url.standardizedFileURL.path
    }

    private static func baselineIdentities(in url: URL) -> Set<String> {
        let items = FileImportService.collect(urls: [url], recursive: false)
        return Set(items.map { identity(of: $0.url) })
    }

    func add(url: URL, persist: Bool = true) {
        let path = url.standardizedFileURL.path
        guard !watchedFolders.contains(where: { $0.standardizedFileURL.path == path }) else { return }
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }

        knownIdentities[path] = Self.baselineIdentities(in: url)

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .link, .extend, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            self?.scheduleScan(path: path)
        }
        source.setCancelHandler { close(fd) }
        source.resume()

        sources[path] = source
        watchedFolders.append(url)
        if persist { persistFolders() }
    }

    func remove(url: URL) {
        let path = url.standardizedFileURL.path
        guard let idx = watchedFolders.firstIndex(where: { $0.standardizedFileURL.path == path }) else { return }
        pendingWork[path]?.cancel()
        pendingWork[path] = nil
        sources[path]?.cancel()
        sources[path] = nil
        knownIdentities[path] = nil
        watchedFolders.remove(at: idx)
        paused.remove(path)
        UserDefaults.standard.set(Array(paused), forKey:"watch.paused")
        persistFolders()
    }

    func removeAll() {
        for url in watchedFolders { remove(url: url) }
    }

    private func persistFolders() {
        UserDefaults.standard.set(watchedFolders.map(\.path), forKey: Key.folders)
    }

    /// 文件事件防抖：等待 1.2 秒，确保下载/拷贝中的文件写完后再处理
    private func scheduleScan(path: String) {
        pendingWork[path]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.scan(path: path)
        }
        pendingWork[path] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func scan(path: String) {
        guard sources[path] != nil, !paused.contains(path) else { return }
        let dir = URL(fileURLWithPath: path)
        let items = FileImportService.collect(urls: [dir], recursive: false)
        let current = Set(items.map { Self.identity(of: $0.url) })
        let known = knownIdentities[path] ?? []
        let newIdentities = current.subtracting(known)
        knownIdentities[path] = current
        guard !newIdentities.isEmpty else { return }
        let newURLs = items.filter { newIdentities.contains(Self.identity(of: $0.url)) }.map(\.url)
        if !newURLs.isEmpty { onNewFiles?(newURLs) }
    }
}
