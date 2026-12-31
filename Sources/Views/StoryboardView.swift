import SwiftUI
import AppKit

/// 分镜表：由已分类素材自动生成镜头列表（镜头顺序、画面描述、景别、运镜、时长、关联素材、旁白），
/// 支持逐条查看、编辑、排序、删除、补充素材与导出 CSV/Markdown。
/// 能力迁移自「本地素材工坊」的台本/时间线，并复用 RenamePro 现有素材分类与可切换 AI 引擎。
struct StoryboardView: View {
    @EnvironmentObject var vm: AppViewModel

    @State private var table=false
    @ObservedObject private var deck=TimelinePreview()
    private let colIndex: CGFloat = 34
    private let colAsset: CGFloat = 188
    private let colShotSize: CGFloat = 62
    private let colMovement: CGFloat = 62
    private let colDuration: CGFloat = 76
    private let colNarration: CGFloat = 168
    private let colOps: CGFloat = 112

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("",selection:$table) {Text("时间线").tag(false);Text("分镜表").tag(true)}
                    .pickerStyle(SegmentedPickerStyle()).labelsHidden().frame(width:154)
                CutBar(automatic:false)
            }.padding(.horizontal,14).padding(.vertical,9)
            Divider()
            if !table && !vm.storyboard.isEmpty {
                EditDesk(deck:deck).id(vm.cutSession).environmentObject(StudioWindow.shared.store)
            } else if vm.storyboard.isEmpty {
                toolbar
                emptyState
            } else {
                toolbar
                tableHeader
                Rectangle().fill(T.separator.opacity(0.7)).frame(height: 1)
                list
                Rectangle().fill(T.separator).frame(height: 1)
                footer
            }
        }
        .background(T.windowBG)
    }

    // MARK: - 工具栏

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                IconView(systemName: "list.number", fallback: "☰", size: 13, color: T.accent)
                Text("分镜表").font(.system(size: 14).bold()).foregroundColor(T.text)
                Text(statsText).font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
                Spacer(minLength: 8)
                TBButton(title: vm.storyboard.isEmpty ? "生成分镜表" : "重新生成",
                         icon: "sparkles", fallback: "✦", style: .blue,
                         disabled: vm.assets.isEmpty || vm.isAnalyzing) {
                    vm.generateStoryboard()
                }
                TBButton(title: "添加镜头", icon: "plus", fallback: "+", style: .secondary,
                         disabled: vm.storyboardCandidateAssets.isEmpty) { vm.openStoryboardAdd() }
            }

            HStack(spacing: 8) {
                Text("生成依据：当前「\(vm.analysisEngine.displayName)」的素材分类结果（景别 / 运镜由模型给出，缺失时规则推断）")
                    .font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
                Spacer(minLength: 8)
                if vm.selectedCount > 0 {
                    TBButton(title: "用所选生成（\(vm.selectedCount)）", icon: "checkmark.square", fallback: "☑",
                             style: .secondary) { vm.generateStoryboard(selectedOnly: true) }
                }
                TBButton(title: "导出 CSV", icon: "tablecells", fallback: "▤", style: .secondary,
                         disabled: vm.storyboard.isEmpty) { vm.exportStoryboard(format: .csv) }
                TBButton(title: "导出 MD", icon: "doc.text", fallback: "≡", style: .secondary,
                         disabled: vm.storyboard.isEmpty) { vm.exportStoryboard(format: .markdown) }
                TBButton(title: "清空", icon: "trash", fallback: "🗑", style: .quiet,
                         disabled: vm.storyboard.isEmpty) { vm.clearStoryboard() }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(T.windowBG)
    }

    private var statsText: String {
        guard !vm.storyboard.isEmpty else { return "尚未生成" }
        return String(format: "共 %d 个镜头 · 总时长 %.1f 秒", vm.storyboard.count, vm.storyboardTotalDuration)
    }

    // MARK: - 空状态

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            IconView(systemName: "list.number", fallback: "☰", size: 40, color: T.faint)
            Text("还没有分镜表").font(.system(size: 15).bold()).foregroundColor(T.text)
            VStack(alignment: .leading, spacing: 6) {
                stepText("1", "先在「重命名」页添加素材并完成 AI 识别与分类（内置模型或 Qwen 深度分析均可）")
                stepText("2", "点击下方「生成分镜表」，软件会按素材内容自动生成镜头顺序、画面描述、景别、运镜、时长与关联素材")
                stepText("3", "在列表中逐条查看、编辑、调整顺序或补充素材，并可导出 CSV / Markdown")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 8).fill(T.panelBG))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.separator.opacity(0.7), lineWidth: 0.6))

            HStack(spacing: 10) {
                TBButton(title: "生成分镜表", icon: "sparkles", fallback: "✦", style: .blue,
                         disabled: vm.assets.isEmpty || vm.isAnalyzing) { vm.generateStoryboard() }
                if vm.selectedCount > 0 {
                    TBButton(title: "用所选生成（\(vm.selectedCount)）", icon: "checkmark.square", fallback: "☑",
                             style: .secondary) { vm.generateStoryboard(selectedOnly: true) }
                }
            }
            if vm.assets.isEmpty {
                Text("还没有素材，请先到「重命名」页添加素材并分析。")
                    .font(.system(size: 11)).foregroundColor(T.orange)
            } else if vm.storyboardCandidateAssets.isEmpty && !vm.isAnalyzing {
                Text("素材尚未完成识别 / 分类，请先在「重命名」页点击「AI 分析」。")
                    .font(.system(size: 11)).foregroundColor(T.orange)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(T.windowBG)
    }

    private func stepText(_ index: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(index).font(.system(size: 11).bold()).foregroundColor(.white)
                .frame(width: 16, height: 16)
                .background(Circle().fill(T.accent))
            Text(text).font(.system(size: 12)).foregroundColor(T.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 表头

    private var tableHeader: some View {
        HStack(spacing: 8) {
            Text("序号").frame(width: colIndex, alignment: .center)
            Text("关联素材").frame(width: colAsset, alignment: .leading)
            Text("画面描述").frame(maxWidth: .infinity, alignment: .leading)
            Text("景别").frame(width: colShotSize, alignment: .center)
            Text("运镜").frame(width: colMovement, alignment: .center)
            Text("时长").frame(width: colDuration, alignment: .center)
            Text("旁白").frame(width: colNarration, alignment: .leading)
            Text("操作").frame(width: colOps, alignment: .center)
        }
        .font(.system(size: 11).bold())
        .foregroundColor(T.sub)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(T.panelBG)
    }

    // MARK: - 列表

    private var list: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 0) {
                ForEach(Array(vm.storyboard.enumerated()), id: \.element.id) { pair in
                    shotRow(index: pair.offset, shot: pair.element)
                        .hoverHighlight(opacity: 0.5)
                        .transition(.opacity)
                    Rectangle().fill(T.separator.opacity(0.55)).frame(height: 1)
                }
            }
        }
        .background(T.windowBG)
    }

    private func shotRow(index: Int, shot: StoryboardShot) -> some View {
        HStack(spacing: 8) {
            // 镜头顺序
            Text("\(index + 1)")
                .font(.system(size: 12).bold())
                .foregroundColor(T.sub)
                .frame(width: colIndex, alignment: .center)

            // 关联素材：缩略图 + 文件名 + 分类/来源
            HStack(spacing: 8) {
                ThumbnailView(url: shot.url, kind: shot.assetKindValue, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text((shot.locked == true ? "🔒 " : "") + (shot.role.map { $0 + " · " } ?? "") + shot.assetName)
                        .font(.system(size: 12))
                        .foregroundColor(T.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 4) {
                        if !shot.category.isEmpty {
                            BadgeView(text: shot.category, color: T.blue)
                        }
                        Text(shot.source == "vlm" ? "Qwen" : (shot.source == "manual" ? "已编辑" : "内置"))
                            .font(.system(size: 10))
                            .foregroundColor(shot.source == "vlm" ? T.accent : T.faint)
                    }
                    if !shot.assetExists {
                        Text("素材文件缺失").font(.system(size: 10)).foregroundColor(T.orange)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: colAsset, alignment: .leading)

            // 画面描述
            Text(shot.description.isEmpty ? "（未填写画面描述）" : shot.description)
                .font(.system(size: 12))
                .foregroundColor(shot.description.isEmpty ? T.faint : T.text)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            // 景别
            BadgeView(text: shot.shotSize, color: T.accent)
                .frame(width: colShotSize, alignment: .center)

            // 运镜
            BadgeView(text: shot.cameraMovement, color: T.green)
                .frame(width: colMovement, alignment: .center)

            // 时长
            Text(shot.durationText)
                .font(T.mono)
                .foregroundColor(T.text)
                .frame(width: colDuration, alignment: .center)

            // 旁白
            Text(shot.narration.isEmpty ? "—" : shot.narration)
                .font(.system(size: 11))
                .foregroundColor(shot.narration.isEmpty ? T.faint : T.sub)
                .lineLimit(2)
                .frame(width: colNarration, alignment: .leading)

            // 操作：上移 / 下移 / 编辑 / 删除
            HStack(spacing: 2) {
                iconButton("arrow.up", fallback: "↑", color: T.sub,
                           disabled: index == 0) { vm.moveStoryboardShot(id: shot.id, up: true) }
                iconButton("arrow.down", fallback: "↓", color: T.sub,
                           disabled: index >= vm.storyboard.count - 1) { vm.moveStoryboardShot(id: shot.id, up: false) }
                iconButton("pencil", fallback: "✎", color: T.accent) { vm.openStoryboardEdit(shot.id) }
                iconButton("trash", fallback: "×", color: T.red) { vm.deleteStoryboardShot(id: shot.id) }
            }
            .frame(width: colOps, alignment: .center)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button("编辑镜头") { vm.openStoryboardEdit(shot.id) }
            Button("按素材重新生成") { vm.regenerateStoryboardShot(id: shot.id) }
            Divider()
            Button("上移") { vm.moveStoryboardShot(id: shot.id, up: true) }
            Button("下移") { vm.moveStoryboardShot(id: shot.id, up: false) }
            Divider()
            Button("删除镜头") { vm.deleteStoryboardShot(id: shot.id) }
        }
    }

    private func iconButton(_ systemName: String, fallback: String, color: Color,
                            disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IconView(systemName: systemName, fallback: fallback, size: 11, color: disabled ? T.faint : color)
                .opacity(disabled ? 0.35 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .frame(width: 24, height: 24)
        .disabled(disabled)
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 8) {
            IconView(systemName: "checkmark.circle", fallback: "✓", size: 10, color: T.sub)
            Text("编辑后自动保存到本地；导出的 CSV / Markdown 可用于 WPS、飞书表格与剪辑软件。")
                .font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
            Spacer(minLength: 8)
            Text(String(format: "总时长 %.1f 秒", vm.storyboardTotalDuration))
                .font(.system(size: 11)).foregroundColor(T.sub)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(T.panelBG)
    }
}
