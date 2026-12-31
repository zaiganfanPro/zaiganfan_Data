import SwiftUI
import AppKit

/// 重命名预览：执行前逐条确认「原文件名 → 新文件名（含归档目录）」，可单独跳过，冲突有标记。
struct RenamePreviewView: View {
    @EnvironmentObject var vm: AppViewModel
    let onClose: () -> Void

    @State private var output: URL?
    private func replan(_ url: URL?) {
        output = url
        let excluded = Set(vm.renamePlan.filter(\.skipped).map(\.id))
        vm.renamePlan = RenameService.shared.makePlan(items:vm.assets, template:vm.selectedTemplate, output:url).map {
            var item = $0
            item.skipped = excluded.contains(item.id)
            return item
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            header
            HStack {
                Button("指定移动目录…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.canCreateDirectories = true
                    if panel.runModal() == .OK { replan(panel.url) }
                }
                Text(output?.path ?? "保留原目录").lineLimit(1).truncationMode(.middle)
                Spacer()
                if output != nil { Button("恢复原目录") { replan(nil) } }
            }.font(.system(size:12)).padding(10)
            Rectangle().fill(T.separator).frame(height: 1)
            if vm.renamePlan.isEmpty {
                Spacer()
                Text("没有可重命名的文件").font(.system(size: 13)).foregroundColor(T.sub)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 0) {
                        ForEach(Array(vm.renamePlan.enumerated()), id: \.element.id) { pair in
                            planRow(pair.element)
                            Rectangle().fill(T.separator.opacity(0.55)).frame(height: 1)
                        }
                    }
                }
            }
            Rectangle().fill(T.separator).frame(height: 1)
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            IconView(systemName: "checkmark.circle", fallback: "✓", size: 14, color: T.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("重命名预览").font(.system(size: 15).bold()).foregroundColor(T.text)
                Text("先审阅每条建议，再执行；执行后仍可撤销上一批")
                    .font(.system(size: 11)).foregroundColor(T.sub)
            }
            Spacer()
            Text("共 \(vm.renamePlan.count) 项 · 可执行 \(executableCount) 项")
                .font(.system(size: 11)).foregroundColor(T.sub)
            TBButton(title: "取消", style: .secondary) { onClose() }
            TBButton(title: "执行重命名", icon: "checkmark", fallback: "✓", style: .blue,
                     disabled: executableCount == 0) {
                vm.executeRename()
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }

    private func planRow(_ item: RenamePlanItem) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button { vm.toggleSkip(item.id) } label: {
                IconView(
                    systemName: item.skipped ? "square" : "checkmark.square.fill",
                    fallback: item.skipped ? "☐" : "☑",
                    size: 15,
                    color: item.skipped ? T.faint : T.accent
                )
            }
            .buttonStyle(PlainButtonStyle())

            VStack(alignment: .leading, spacing: 3) {
                Text(item.source.lastPathComponent)
                    .font(.system(size: 12)).foregroundColor(T.sub)
                    .lineLimit(1).truncationMode(.middle)
                HStack(spacing: 5) {
                    IconView(systemName: "arrow.right", fallback: "→", size: 9, color: T.faint)
                    Text(destinationDisplay(item))
                        .font(.system(size: 13))
                        .foregroundColor(item.conflict == .unchanged ? T.sub : T.accent)
                        .lineLimit(1).truncationMode(.middle)
                }
                if !item.relatedFiles.isEmpty {
                    Text("同步 \(item.relatedFiles.count) 个关联文件（\(item.relatedFiles.map(\.pathExtension).joined(separator: "/"))）")
                        .font(.system(size: 10))
                        .foregroundColor(T.orange)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let conflict = item.conflict {
                BadgeView(text: conflict.rawValue, color: conflict == .unchanged ? T.sub : T.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .opacity(item.skipped ? 0.42 : 1)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("重命名、归档到子目录后都会写入中文日志，可在工具栏「日志」中查看与导出。")
                .font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
            Spacer(minLength: 8)
            TBButton(title: "全部跳过", style: .quiet) {
                for item in vm.renamePlan { if !item.skipped { vm.toggleSkip(item.id) } }
            }
            TBButton(title: "全部执行", style: .quiet) {
                for item in vm.renamePlan where item.skipped { vm.toggleSkip(item.id) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(T.panelBG)
    }

    private var executableCount: Int {
        vm.renamePlan.filter { !$0.skipped && $0.conflict != .unchanged }.count
    }

    private func destinationDisplay(_ item: RenamePlanItem) -> String {
        let sourceDir = item.source.deletingLastPathComponent().standardizedFileURL.path
        let destDir = item.destination.deletingLastPathComponent().standardizedFileURL.path
        if sourceDir == destDir {
            return item.destination.lastPathComponent
        }
        return item.destination.deletingLastPathComponent().lastPathComponent + "/" + item.destination.lastPathComponent
    }
}
