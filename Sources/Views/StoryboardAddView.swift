import SwiftUI
import AppKit

/// 添加镜头到分镜表：从已完成识别/分类的素材中勾选，追加为新的分镜镜头。
struct StoryboardAddView: View {
    @EnvironmentObject var vm: AppViewModel
    let onAdd: ([UUID]) -> Void
    let onClose: () -> Void

    @State private var selected: Set<UUID> = []
    @State private var query: String = ""

    private var candidates: [AssetItem] {
        let all = vm.storyboardCandidateAssets
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.originalName.localizedCaseInsensitiveContains(q)
            || ($0.analysis?.summary?.localizedCaseInsensitiveContains(q) ?? false)
            || ($0.analysis?.subject?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    private var allCandidatesSelected: Bool {
        let list = candidates
        return !list.isEmpty && list.allSatisfy { selected.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)
            filterBar
            Rectangle().fill(T.separator.opacity(0.7)).frame(height: 1)
            if candidates.isEmpty { emptyState } else { list }
            Rectangle().fill(T.separator).frame(height: 1)
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            IconView(systemName: "plus.square.on.square", fallback: "＋", size: 14, color: T.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("添加镜头到分镜表").font(.system(size: 15).bold()).foregroundColor(T.text)
                Text("选择已完成识别 / 分类的素材，追加到分镜表末尾。")
                    .font(.system(size: 11)).foregroundColor(T.sub)
            }
            Spacer()
            TBButton(title: "取消", style: .secondary) { onClose() }
            TBButton(title: selected.isEmpty ? "添加" : "添加（\(selected.count)）",
                     icon: "checkmark", fallback: "✓", style: .blue, disabled: selected.isEmpty) {
                onAdd(Array(selected))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                IconView(systemName: "magnifyingglass", fallback: "⌕", size: 11, color: T.faint)
                TextField("搜索文件名 / 描述…", text: $query)
                    .textFieldStyle(PlainTextFieldStyle())
                    .font(.system(size: 12))
                    .foregroundColor(T.text)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(width: 220)
            .background(RoundedRectangle(cornerRadius: 6).fill(T.fieldBG))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(T.separator.opacity(0.7), lineWidth: 0.6))

            Button { toggleSelectAll() } label: {
                HStack(spacing: 5) {
                    IconView(systemName: allCandidatesSelected ? "checkmark.square.fill" : "square",
                             fallback: allCandidatesSelected ? "☑" : "☐", size: 13,
                             color: allCandidatesSelected ? T.accent : T.faint)
                    Text(allCandidatesSelected ? "取消全选" : "全选")
                        .font(.system(size: 11)).foregroundColor(T.sub)
                }
            }
            .buttonStyle(PlainButtonStyle())
            .disabled(candidates.isEmpty)

            if !selected.isEmpty {
                Text("已选 \(selected.count) 项").font(.system(size: 11)).foregroundColor(T.accent)
            }
            Spacer(minLength: 0)
            Text("共 \(candidates.count) 个可选素材").font(.system(size: 11)).foregroundColor(T.faint)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(T.windowBG)
    }

    private var list: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 0) {
                ForEach(candidates) { item in
                    candidateRow(item)
                    Rectangle().fill(T.separator.opacity(0.5)).frame(height: 1)
                }
            }
        }
    }

    private func candidateRow(_ item: AssetItem) -> some View {
        let isSelected = selected.contains(item.id)
        let analysis = item.analysis
        return Button {
            if isSelected { selected.remove(item.id) } else { selected.insert(item.id) }
        } label: {
            HStack(spacing: 10) {
                IconView(systemName: isSelected ? "checkmark.square.fill" : "square",
                         fallback: isSelected ? "☑" : "☐", size: 15,
                         color: isSelected ? T.accent : T.faint)
                ThumbnailView(url: item.url, kind: item.kind, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.originalName)
                            .font(.system(size: 12))
                            .foregroundColor(T.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let category = analysis?.category, !category.isEmpty {
                            BadgeView(text: category, color: T.blue)
                        }
                    }
                    Text(analysis?.summary?.isEmpty == false ? (analysis?.summary ?? "") : (analysis?.subject ?? "（无描述）"))
                        .font(.system(size: 11))
                        .foregroundColor(T.sub)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
                if let shot = analysis?.shotSize, !shot.isEmpty {
                    BadgeView(text: shot, color: T.accent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(isSelected ? T.accent.opacity(0.08) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            IconView(systemName: "photo.on.rectangle.angled", fallback: "▣", size: 34, color: T.faint)
            Text(vm.storyboardCandidateAssets.isEmpty ? "还没有已完成识别 / 分类的素材" : "没有匹配的素材")
                .font(.system(size: 13)).foregroundColor(T.sub)
            Text(vm.storyboardCandidateAssets.isEmpty
                 ? "请先在「重命名」页添加素材并点击「AI 分析」，完成后再回到这里添加镜头。"
                 : "试试更换搜索关键词。")
                .font(.system(size: 11)).foregroundColor(T.faint)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        Text("提示：添加的镜头会自动继承该素材的识别结果（画面描述、景别、运镜、时长），添加后仍可在分镜表中编辑。")
            .font(.system(size: 11)).foregroundColor(T.sub).lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(T.panelBG)
    }

    private func toggleSelectAll() {
        if allCandidatesSelected {
            selected.removeAll()
        } else {
            selected.formUnion(candidates.map(\.id))
        }
    }
}
