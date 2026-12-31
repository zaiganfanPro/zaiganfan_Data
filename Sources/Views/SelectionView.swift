import SwiftUI
import AppKit

/// 自动选片：迁移自「本地素材工坊」的自动挑片 + 《AI 自动剪辑开发方案》ClipSelector 六维评分权重。
/// 展示入选镜头（按拍摄时间还原的叙事顺序：开场 / 主体 / 收尾）与全部候选的评分明细；
/// 支持设置目标时长、一句话需求、调整权重，并可一键把入选镜头生成分镜表。
struct SelectionView: View {
    @EnvironmentObject var vm: AppViewModel

    @State private var tab: Int = 0
    @State private var targetText: String = ""

    private let colIndex: CGFloat = 34
    private let colRole: CGFloat = 54
    private let colAsset: CGFloat = 190
    private let colTotal: CGFloat = 58
    private let colDims: CGFloat = 204
    private let colDuration: CGFloat = 88

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Rectangle().fill(T.separator).frame(height: 1)
            if vm.dramaMode {
                dramaPanel
            } else if vm.selection.scores.isEmpty {
                emptyState
            } else {
                tabBar
                Rectangle().fill(T.separator.opacity(0.7)).frame(height: 1)
                tableHeader
                Rectangle().fill(T.separator.opacity(0.7)).frame(height: 1)
                list
                Rectangle().fill(T.separator).frame(height: 1)
                footer
            }
        }
        .background(T.windowBG)
        .onAppear {
            syncTargetText()
            if vm.selection.picked.isEmpty && vm.selection.hasScores { tab = 1 }
        }
    }

    // MARK: - 工具栏

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                IconView(systemName: "wand.and.stars", fallback: "✦", size: 13, color: T.accent)
                Text("自动选片").font(.system(size: 14).bold()).foregroundColor(T.text)
                Text(vm.dramaMode ? "同步原声 · 25 fps" : statsText).font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
                Spacer(minLength: 8)
                if vm.dramaMode {
                    Text("本机识别 · Whisper + " + vm.vlm.activeModelDisplayName).font(.system(size:11)).foregroundColor(T.sub)
                } else {
                TBButton(title: vm.selection.hasScores ? "重新评分挑片" : "评分并挑片",
                         icon: "sparkles", fallback: "✦", style: .blue,
                         disabled: vm.selectionCandidates.isEmpty) {
                    commitTarget()
                    vm.scoreAndPickSelection()
                }
                TBButton(title: "生成分镜表", icon: "list.number", fallback: "☰", style: .secondary,
                         disabled: vm.selection.picked.isEmpty) {
                    vm.generateStoryboardFromSelection()
                }
                TBButton(title: "清空", icon: "trash", fallback: "🗑", style: .quiet,
                         disabled: !vm.selection.hasScores) {
                    vm.clearSelection()
                }
                }
            }

            CutBar(automatic:true, commit:commitTarget)
            if vm.dramaMode && vm.episodeScript != nil {
                HStack {
                    Button("添加同期录音…") {
                        let panel=NSOpenPanel()
                        panel.allowsMultipleSelection=true
                        panel.allowedFileTypes=["wav","bwf","aiff","aif","caf","flac","m4a"]
                        if panel.runModal() == .OK { vm.recordings=Array(Set(vm.recordings + panel.urls.map { $0.path })) }
                    }
                    Text("另选 \(vm.recordings.count) 条").font(.system(size:12))
                    if !vm.recordings.isEmpty { Button("清空另选") { vm.recordings=[] } }
                    Toggle("独立分析",isOn:$vm.independentCut)
                    if !vm.independentCut {
                    TextField("声纹库名称（默认按剧本目录）",text:$vm.voiceProject).frame(maxWidth:230)
                    }
                    Button("声纹库目录") {
                        let url=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/RenamePro/VoiceBanks")
                        try? FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
                        NSWorkspace.shared.open(url)
                    }
                }.disabled(vm.cutBusy)
            } else {
            HStack(spacing: 8) {
                Text("目标时长").font(.system(size: 11)).foregroundColor(T.sub)
                TextField("30", text: $targetText, onCommit: { commitTarget() })
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .font(.system(size: 12))
                    .frame(width: 54)
                    .multilineTextAlignment(.trailing)
                Text("秒").font(.system(size: 11)).foregroundColor(T.sub)

                Text("一句话需求").font(.system(size: 11)).foregroundColor(T.sub).padding(.leading, 6)
                TextField(vm.dramaMode ? "竖屏，保留质问与回答，突出人物反应" : "30秒竖屏，先慢后快，必选夜景，排除模糊", text: themeBinding)
                    .textFieldStyle(RoundedBorderTextFieldStyle())
                    .font(.system(size: 12))
                    .frame(maxWidth: 360)
                    .disabled(vm.isAnalyzing)

                if vm.dramaMode {
                    Text("时长为参考，优先保留整句").font(.system(size:11)).foregroundColor(T.sub)
                    Spacer(minLength:0)
                } else {
                Text("候选 \(vm.selectionCandidates.count) 个（仅图片 / 视频参与）")
                    .font(.system(size: 10.5)).foregroundColor(T.faint).lineLimit(1)
                Spacer(minLength: 8)
                TBButton(title: "评分权重", icon: "slider.horizontal.3", fallback: "⚙", style: .secondary) {
                    vm.openScoringWeights()
                }
                }
            }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(T.windowBG)
    }

    private var dramaPanel: some View {
        let videos = vm.assets.filter { $0.kind == .video }
        let selected = videos.filter { $0.isSelected }
        let inputs = vm.episodeScript != nil || selected.isEmpty ? videos : selected
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Button("导入剧本…") {
                    let panel = NSOpenPanel()
                    panel.allowedFileTypes = ["pdf","txt"]
                    if panel.runModal() == .OK { vm.episodeScript = panel.url; vm.portraitCut = true; vm.cutMessage = "" }
                }
                if let url = vm.episodeScript {
                    Text(url.lastPathComponent).lineLimit(1)
                    Button("移除") { vm.episodeScript = nil; vm.cutMessage = "" }
                } else { Text("文字版 PDF / TXT").foregroundColor(T.sub) }
            }.disabled(vm.cutBusy)
            if vm.episodeScript != nil {
                Text("整集素材 · \(videos.count) 条").bold()
                Text("在「素材库」页添加整集视频。全部机位和项目音频参与同期比对，配音目录除外。按 1-1 等场号和“人物：台词”解析，代念风险和低置信度对白见剧本核对表。")
            } else {
            Text("同场素材 · \(inputs.count) 条").font(.system(size:16).bold()).foregroundColor(T.text)
            Text("在「素材库」页添加同场视频。勾选视频后只用勾选项，未勾选则使用全部视频。无需先改名或评分。")
                .font(.system(size:12)).foregroundColor(T.sub)
            VStack(alignment:.leading,spacing:7) {
                Text("对白优先").bold()
                Text("描述冲突和想保留的对白。识别到同步机位时切换画面，沿用连续原声。")
                Text("不同条次拍摄的正反打").bold()
                Text("需求中写“正反打”，程序会寻找重复台词。也可用【接戏】分段，各段用起句「…」和末句「…」指定转写原文。")
                Text("示例  竖屏正反打，女子追问承诺算什么，男子冷漠回应，最后一句是请回吧。")
                    .foregroundColor(T.accent)
            }.font(.system(size:12)).padding(14).frame(maxWidth:.infinity,alignment:.leading)
                .background(RoundedRectangle(cornerRadius:9).fill(T.panelBG))
            }
            if inputs.isEmpty {
                Text("请先在「素材库」页导入有声原片").foregroundColor(T.orange)
            } else {
                List(inputs) { item in
                    HStack {
                        Text(item.originalName).lineLimit(1)
                        Spacer()
                        Text(item.url.deletingLastPathComponent().lastPathComponent).foregroundColor(T.sub)
                    }.font(.system(size:12)).padding(.vertical,4)
                }
            }
            Spacer(minLength:0)
            Text("导出原声 MP4、可编辑时间线、机位分析和待校字幕。现场噪声较大时可另存降噪版。")
                .font(.system(size:11)).foregroundColor(T.sub)
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }

    private var themeBinding: Binding<String> {
        Binding(get: { vm.selection.theme }, set: { vm.setSelectionTheme($0) })
    }

    private var weightsSummaryText: String {
        let w = vm.selection.weights
        return "权重：主题 \(Int(w.topic)) · 质量 \(Int(w.quality)) · 构图 \(Int(w.composition)) · 稳定 \(Int(w.stability)) · 叙事 \(Int(w.narrative)) · 独特 \(Int(w.uniqueness))"
    }

    private var statsText: String {
        guard vm.selection.hasScores else { return "尚未评分" }
        if vm.selection.picked.isEmpty { return "已评分 \(vm.selection.scores.count) 个 · 无入选镜头" }
        let total = vm.selection.totalPickedDuration
        let target = vm.selection.targetDuration
        let short = vm.selection.shortfall
        if short > 0.05 {
            return String(format: "入选 %d 镜 · 共 %.1f 秒 / 目标 %.1f 秒（素材不足，差 %.1f 秒）",
                          vm.selection.picked.count, total, target, short)
        }
        return String(format: "入选 %d 镜 · 共 %.1f 秒 / 目标 %.1f 秒",
                      vm.selection.picked.count, total, target)
    }

    // MARK: - 空状态

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            IconView(systemName: "wand.and.stars", fallback: "✦", size: 40, color: T.faint)
            Text("还没有进行自动选片").font(.system(size: 15).bold()).foregroundColor(T.text)
            VStack(alignment: .leading, spacing: 6) {
                stepText("1", "先在「素材库」页添加素材并完成 AI 识别与分类（仅已识别的图片 / 视频参与选片）")
                stepText("2", "设置目标时长（默认 30 秒），可选填「一句话需求」用于主题匹配；点「评分权重」可调整六个维度的占比")
                stepText("3", "点击「评分并挑片」：按六维加权评分，自动选到目标时长，并按拍摄时间还原叙事顺序（开场 / 主体 / 收尾）")
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 8).fill(T.panelBG))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(T.separator.opacity(0.7), lineWidth: 0.6))

            Text(weightsSummaryText).font(.system(size: 11)).foregroundColor(T.sub)

            HStack(spacing: 10) {
                TBButton(title: "评分并挑片", icon: "sparkles", fallback: "✦", style: .blue,
                         disabled: vm.selectionCandidates.isEmpty) {
                    commitTarget()
                    vm.scoreAndPickSelection()
                }
                TBButton(title: "评分权重", icon: "slider.horizontal.3", fallback: "⚙", style: .secondary) {
                    vm.openScoringWeights()
                }
            }
            if vm.assets.isEmpty {
                Text("还没有素材，请先到「素材库」页添加素材并分析。")
                    .font(.system(size: 11)).foregroundColor(T.orange)
            } else if vm.selectionCandidates.isEmpty && !vm.isAnalyzing {
                Text("素材尚未完成识别 / 分类，请先在「素材库」页点击「AI 分析」。")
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

    // MARK: - 切换栏

    private var tabBar: some View {
        HStack(spacing: 10) {
            MotionSegmentedControl(
                items: [
                    "入选镜头（\(vm.selection.picked.count)）",
                    "全部候选评分（\(vm.selection.scores.count)）"
                ],
                selection: $tab
            )
            .frame(width: 300)
            Text(tab == 0 ? "按拍摄时间排序，还原现场叙事顺序并分配 开场 / 主体 / 收尾"
                          : "按总分从高到低排序；分项为 主 / 质 / 构 / 稳 / 叙 / 独 六维得分")
                .font(.system(size: 10.5)).foregroundColor(T.sub).lineLimit(1)
                .animation(nil)
            Spacer(minLength: 8)
            if vm.selectionCandidates.isEmpty {
                Text("当前素材列表为空，显示上次评分结果").font(.system(size: 10.5)).foregroundColor(T.orange).lineLimit(1)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(T.windowBG)
    }

    // MARK: - 表头 / 列表

    private var tableHeader: some View {
        HStack(spacing: 8) {
            Text(tab == 0 ? "镜号" : "排名").frame(width: colIndex, alignment: .center)
            Text("角色").frame(width: colRole, alignment: .center)
            Text("关联素材").frame(width: colAsset, alignment: .leading)
            Text("总分").frame(width: colTotal, alignment: .center)
            Text("六维得分").frame(width: colDims, alignment: .center)
            Text("区间 / 时长").frame(width: colDuration, alignment: .center)
            Text(tab == 0 ? "入选理由" : "评分理由").frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11).bold())
        .foregroundColor(T.sub)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(T.panelBG)
    }

    private var displayedScores: [ClipScore] {
        if tab == 0 { return vm.selection.picked }
        return ClipSelectionService.ranked(vm.selection.scores)
    }

    private var list: some View {
        let items = displayedScores
        return ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { pair in
                    row(index: pair.offset, item: pair.element)
                        .hoverHighlight(opacity: 0.5)
                        .transition(.opacity)
                    Rectangle().fill(T.separator.opacity(0.55)).frame(height: 1)
                }
                if items.isEmpty {
                    Text("没有入选镜头：素材文件缺失或时长无效，请检查素材后重新评分挑片。")
                        .font(.system(size: 12)).foregroundColor(T.sub)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 28)
                }
            }
        }
        .background(T.windowBG)
    }

    private func row(index: Int, item: ClipScore) -> some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.system(size: 12).bold())
                .foregroundColor(T.sub)
                .frame(width: colIndex, alignment: .center)

            roleCell(item)
                .frame(width: colRole, alignment: .center)

            assetCell(item)
                .frame(width: colAsset, alignment: .leading)

            Text(String(format: "%.1f", item.score))
                .font(.system(size: 13).bold())
                .foregroundColor(totalColor(item.score))
                .frame(width: colTotal, alignment: .center)

            dimsCell(item)
                .frame(width: colDims, alignment: .center)

            durationCell(item)
                .frame(width: colDuration, alignment: .center)

            Text(item.reason.isEmpty ? "—" : item.reason)
                .font(.system(size: 10.5))
                .foregroundColor(item.reason.isEmpty ? T.faint : T.sub)
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(item.assetExists ? 1 : 0.6)
    }

    private func roleCell(_ item: ClipScore) -> some View {
        Group {
            if item.role.isEmpty {
                Text("—").font(.system(size: 11)).foregroundColor(T.faint)
            } else {
                BadgeView(text: item.role, color: roleColor(item.role))
            }
        }
    }

    private func roleColor(_ role: String) -> Color {
        switch role {
        case "开场": return T.blue
        case "收尾": return T.orange
        default: return T.green
        }
    }

    private func assetCell(_ item: ClipScore) -> some View {
        HStack(spacing: 8) {
            ThumbnailView(url: item.url, kind: item.assetKindValue, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.assetName)
                    .font(.system(size: 12))
                    .foregroundColor(T.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 4) {
                    if !item.category.isEmpty {
                        BadgeView(text: item.category, color: T.blue)
                    }
                    Text(item.sourceDisplayName)
                        .font(.system(size: 10))
                        .foregroundColor(item.source == "vlm" ? T.accent : T.faint)
                }
                if !item.assetExists {
                    Text("素材文件缺失").font(.system(size: 10)).foregroundColor(T.orange)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func dimsCell(_ item: ClipScore) -> some View {
        HStack(spacing: 2) {
            ForEach(ScoreDimension.allCases, id: \.rawValue) { dim in
                VStack(spacing: 1) {
                    Text(dim.shortName)
                        .font(.system(size: 9))
                        .foregroundColor(T.faint)
                    if let v = item.dimensionValue(dim) {
                        Text("\(Int((v * 100).rounded()))")
                            .font(.system(size: 10).weight(.medium))
                            .foregroundColor(dimColor(v))
                    } else {
                        Text("—")
                            .font(.system(size: 10))
                            .foregroundColor(T.faint)
                    }
                }
                .frame(width: 30)
            }
        }
    }

    private func durationCell(_ item: ClipScore) -> some View {
        VStack(spacing: 1) {
            Text(item.durationText).font(T.mono).foregroundColor(T.text)
            Text(String(format: "%.1f→%.1f", item.sourceIn, item.sourceOut))
                .font(.system(size: 9))
                .foregroundColor(T.faint)
        }
    }

    private func dimColor(_ value: Double) -> Color {
        if value >= 0.8 { return T.green }
        if value >= 0.6 { return T.blue }
        if value >= 0.4 { return T.orange }
        return T.red
    }

    private func totalColor(_ score: Double) -> Color {
        if score >= 80 { return T.green }
        if score >= 65 { return T.text }
        return T.sub
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 8) {
            IconView(systemName: "info.circle", fallback: "ⓘ", size: 10, color: T.sub)
            Text("缺失维度按有效权重重新归一化：未填需求不计主题、静态图片不计稳定性。\(weightsSummaryText)")
                .font(.system(size: 10.5)).foregroundColor(T.sub).lineLimit(1)
            Spacer(minLength: 8)
            Text(footerRightText)
                .font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(T.panelBG)
    }

    private var footerRightText: String {
        var text = String(format: "目标 %.1f 秒 · 已选 %d 镜 · %.1f 秒",
                          vm.selection.targetDuration, vm.selection.picked.count, vm.selection.totalPickedDuration)
        let short = vm.selection.shortfall
        if short > 0.05 { text += String(format: " · 缺口 %.1f 秒", short) }
        return text
    }

    // MARK: - 目标时长输入

    private func syncTargetText() {
        targetText = formatTarget(vm.selection.targetDuration)
    }

    private func formatTarget(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.001 { return String(format: "%.0f", value) }
        return String(format: "%.1f", value)
    }

    private func commitTarget() {
        let trimmed = targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "秒", with: "")
            .replacingOccurrences(of: " ", with: "")
        if let v = Double(trimmed), v.isFinite, v > 0 {
            vm.setSelectionTarget(v)
        }
        syncTargetText()
    }
}
