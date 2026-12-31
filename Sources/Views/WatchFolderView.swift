import SwiftUI
import AppKit

/// 监控文件夹：新文件写入稳定后自动加入识别队列并生成命名建议（先审阅再执行，不自动改动磁盘）。
struct WatchFolderView: View {
    @EnvironmentObject var vm: AppViewModel
    @ObservedObject private var watcher = WatchFolderService.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)
            if watcher.watchedFolders.isEmpty {
                emptyState
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 0) {
                        ForEach(watcher.watchedFolders, id: \.self) { url in
                            folderRow(url)
                            Rectangle().fill(T.separator.opacity(0.55)).frame(height: 1)
                        }
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("监控文件夹").font(.system(size: 15).bold()).foregroundColor(T.text)
                Text("新文件写入稳定（约 1.2 秒）后自动加入识别队列并生成命名建议；不自动重命名，先审阅再执行")
                    .font(.system(size: 11)).foregroundColor(T.sub)
            }
            Spacer()
            if !watcher.watchedFolders.isEmpty {
                TBButton(title: "全部移除", style: .quiet) { watcher.removeAll() }
            }
            TBButton(title: "添加文件夹", icon: "folder.badge.plus", fallback: "＋", style: .blue) { addFolder() }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(T.windowBG)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            IconView(systemName: "folder.badge.plus", fallback: "▸", size: 38, color: T.faint)
            Text("暂无监控文件夹").font(.system(size: 13)).foregroundColor(T.sub)
            Text("添加文件夹后，新增的图片 / 视频 / 音频素材会自动进入识别列表。\n所有处理都在本机完成，且不会自动修改文件。")
                .font(.system(size: 11)).foregroundColor(T.faint)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func folderRow(_ url: URL) -> some View {
        HStack(spacing: 10) {
            IconView(systemName: "folder.fill", fallback: "▸", size: 15, color: T.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent).font(.system(size: 13)).foregroundColor(T.text).lineLimit(1)
                Text(url.path).font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if watcher.paused.contains(url.standardizedFileURL.path) {
                BadgeView(text:"已暂停",color:T.orange)
                Button("恢复") { watcher.togglePaused(url) }
            } else {
                BadgeView(text:"监控中",color:T.green)
                Button("暂停") { watcher.togglePaused(url) }
            }
            TBButton(title: "移除", style: .quiet) { watcher.remove(url: url) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = "选择要监控的文件夹"
        panel.prompt = "开始监控"
        if panel.runModal() == .OK, let url = panel.url {
            watcher.add(url: url)
            vm.showToast("已开始监控：\(url.lastPathComponent)")
        }
    }
}
