import SwiftUI
import AppKit

/// 重命名中文日志查看器：按批次展示「原名 → 新名 + 素材内容中文描述」，可导出为文本文件。
struct RenameLogView: View {
    let onClose: () -> Void
    @State private var batches: [RenameLogService.Batch] = []
    @State private var hint: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)
            if batches.isEmpty {
                emptyState
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(batches.reversed().enumerated()), id: \.element.id) { pair in
                            batchView(pair.element)
                        }
                    }
                    .padding(18)
                }
            }
            if let hint = hint {
                Rectangle().fill(T.separator).frame(height: 1)
                HStack {
                    Text(hint).font(.system(size: 11)).foregroundColor(T.sub)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(T.panelBG)
            }
        }
        .onAppear { reload() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            IconView(systemName: "doc.text", fallback: "≡", size: 14, color: T.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("重命名日志").font(.system(size: 15).bold()).foregroundColor(T.text)
                Text("每次批量重命名后记录「原名 → 新名 + 中文内容描述」")
                    .font(.system(size: 11)).foregroundColor(T.sub)
            }
            Spacer()
            TBButton(title: "导出文本", icon: "square.and.arrow.up", fallback: "↗", style: .secondary, disabled: batches.isEmpty) {
                export()
            }
            TBButton(title: "清空", style: .quiet, disabled: batches.isEmpty) {
                RenameLogService.shared.clear()
                reload()
                hint = "日志已清空"
            }
            TBButton(title: "关闭", style: .secondary) { onClose() }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            IconView(systemName: "doc.text.magnifyingglass", fallback: "≡", size: 38, color: T.faint)
            Text("暂无重命名日志").font(.system(size: 13)).foregroundColor(T.sub)
            Text("批量重命名后，这里会记录每个文件的素材内容中文描述。")
                .font(.system(size: 11)).foregroundColor(T.faint)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func batchView(_ batch: RenameLogService.Batch) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                IconView(systemName: "clock", fallback: "◷", size: 10, color: T.sub)
                Text(formatted(batch.date)).font(.system(size: 11)).foregroundColor(T.sub)
                Text("· \(batch.entries.count) 个文件").font(.system(size: 11)).foregroundColor(T.faint)
                Spacer()
            }
            ForEach(batch.entries) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(entry.originalName)
                            .font(.system(size: 12)).foregroundColor(T.sub)
                            .lineLimit(1).truncationMode(.middle)
                        IconView(systemName: "arrow.right", fallback: "→", size: 9, color: T.faint)
                        Text(entry.newName)
                            .font(.system(size: 12)).foregroundColor(T.accent)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Text("内容：\(entry.summary)")
                        .font(.system(size: 11)).foregroundColor(T.sub)
                        .lineLimit(2)
                }
                .padding(.vertical, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(T.fill.opacity(0.08)))
    }

    private func reload() {
        batches = RenameLogService.shared.load()
    }

    private func formatted(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.string(from: date)
    }

    private func export() {
        guard let url = RenameLogService.shared.exportText() else {
            hint = "没有可导出的日志"
            return
        }
        hint = "已导出：\(url.path)"
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
