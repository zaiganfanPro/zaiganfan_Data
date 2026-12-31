import SwiftUI
import AppKit

/// 主界面：左侧导航 + 顶部模板/操作栏 + 素材列表 + 底部状态栏 + 自绘模态层 + Toast。
/// 全部使用 macOS 10.15 可用的 SwiftUI API；模态层用 ZStack 自绘（不依赖 sheet），行为在各系统版本一致。
struct MainView: View {
    var embeddedPage:Pane?=nil
    @EnvironmentObject var vm: AppViewModel
    @ObservedObject private var modelManager = ModelManager.shared
    /// 观察本地视觉大模型服务：Qwen 模型切换 / 重新检测后，顶栏按钮与底部状态栏同步刷新
    @ObservedObject private var vlm = VLMCaptionService.shared

    // 动效宿主状态：模态层与 Toast 的进出场由本地状态驱动，关闭时先播完退场动画再卸载内容
    @State private var displayedModal: AppViewModel.Modal?
    @State private var modalVisible = false
    @State private var displayedToast: String?
    @State private var toastVisible = false
    @State private var toastSeq = 0


    @ObservedObject private var dock=DockLayout.shared
    @State private var scopeMonitor=ScopeMonitor()
    func page(_ p:Pane,_ floating:Bool)->some View {
        VStack(spacing:0){
            if embeddedPage==nil {PanelHeader(tabs:[p],current:p,floating:floating){_ in}}
            if p == .scope {ScopePanel(monitor:scopeMonitor)}
            else {
                if p == .media {headerBar;Divider()}
                pageContent(p).frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
                Divider();statusBar
            }
        }.background(T.windowBG)
    }
    @ViewBuilder var body:some View {
        if let p=embeddedPage {page(p,false)}
        else {workspace}
    }
    private var workspace:some View {
        ZStack {
            VStack(spacing:0) {
                studioBar
                Divider()
                ZStack {
                    StudioWorkspace(store:StudioWindow.shared.store)
                        .opacity(dock.page==nil ? 1:0).allowsHitTesting(dock.page==nil).accessibility(hidden:dock.page != nil)
                    if let p=dock.page {page(p,false).id(p)}
                }
                ForEach(Pane.pages.filter{dock.floating.contains($0)}){p in
                    FloatPane(pane:p,content:AnyView(page(p,true).environmentObject(vm))).frame(width:0,height:0)
                }
            }
            if let modal = displayedModal {
                modalLayer(modal)
            }
            toastLayer
        }
        .background(T.windowBG)
        .frame(minWidth: 1180, minHeight: 700)
        .onReceive(vm.$modal) { handleModal($0) }
        .onReceive(vm.$toast) { handleToast($0) }
    }

    // MARK: - 动效驱动（模态 / Toast）

    /// 模态层：打开时内容淡入 + 轻微上浮回弹；关闭时先播退场再卸载
    private func handleModal(_ incoming: AppViewModel.Modal?) {
        if let incoming = incoming {
            StudioWindow.shared.window?.makeKeyAndOrderFront(nil)
            displayedModal = incoming
            guard !modalVisible else { return }
            // 等新内容参与一次布局后再触发进场动画
            DispatchQueue.main.async {
                guard vm.modal != nil else { return }
                withAnimation(Motion.modalIn) { modalVisible = true }
            }
        } else {
            hideModalIfNeeded()
        }
    }

    private func hideModalIfNeeded() {
        guard displayedModal != nil, modalVisible else { return }
        withAnimation(Motion.modalOut) { modalVisible = false }
        // 留出退场时长后卸载内容；期间若又打开了新模态则不卸载
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
            if vm.modal == nil && !modalVisible { displayedModal = nil }
        }
    }

    /// Toast：底部轻弹升起，消失时下沉淡出；连续提示直接替换文本不闪烁
    private func handleToast(_ text: String?) {
        toastSeq += 1
        let seq = toastSeq
        if let text = text, !text.isEmpty {
            displayedToast = text
            withAnimation(Motion.toastIn) { toastVisible = true }
        } else if displayedToast != nil {
            withAnimation(Motion.toastOut) { toastVisible = false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                if toastSeq == seq && !toastVisible { displayedToast = nil }
            }
        }
    }

    // MARK: - 侧边栏

    private func tab(_ p:Pane?,_ title:String)->some View {
        Button(action:{
            if let p=p {
                dock.join(p)
                let sections:[AppViewModel.SidebarSection]=[.rename,.selection,.storyboard,.watch]
                if let i=Pane.pages.firstIndex(of:p),i<sections.count {vm.selectSection(sections[i])}
            }
            dock.page=p.flatMap{dock.embedded($0) ? nil:$0}
        }){
            Text(title).font(.system(size:12,weight:.medium)).padding(.horizontal,11).frame(height:29)
                .foregroundColor(dock.page==p ? T.accent:T.text)
                .background(RoundedRectangle(cornerRadius:5).fill(dock.page==p ? T.accent.opacity(0.14):Color.clear))
        }.buttonStyle(PlainButtonStyle())
    }
    private var studioBar:some View {
        HStack(spacing:10){
            AppLogoView(size:28)
            Text("镜序").font(.system(size:16,weight:.bold))
            Text("STUDIO").font(T.mono).foregroundColor(T.sub)
            Spacer()
            HStack(spacing:1){
                tab(nil,"专业剪辑")
                ForEach(Pane.pages){p in tab(p,p.rawValue+(dock.floating.contains(p) ? " ↙":""))}
            }.padding(2).background(RoundedRectangle(cornerRadius:6).fill(Color.black.opacity(0.3)))
            Spacer()
            Button("布局…"){dock.manage()}
            Button("全部停靠"){dock.floating=[]}
            Button("重置布局"){dock.reset()}
            Divider().frame(height:16)
            Button("模型"){vm.openModelManager()}
            Button("设置"){vm.openSettings()}
        }.padding(.horizontal,12).frame(height:43).background(T.panelBG)
    }

    private var headerBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                IconView(systemName: "square.stack.3d.up", fallback: "▤", size: 12, color: T.sub)
                Text("命名模板").font(.system(size: 12)).foregroundColor(T.sub)
                Picker("命名模板", selection: templateBinding) {
                    ForEach(vm.templates) { t in
                        Text(t.name).tag(t.id)
                    }
                }
                .labelsHidden()
                .frame(width: 210)

                TBButton(title: "新建模板", icon: "plus", fallback: "+", style: .secondary) { vm.openNewTemplate() }
                TBButton(title: "编辑", icon: "slider.horizontal.3", fallback: "✎", style: .secondary) { vm.openEditSelectedTemplate() }

                Spacer(minLength: 8)
                searchField
                TBButton(title: "日志", icon: "doc.text", fallback: "≡", style: .secondary) { vm.openLog() }
                TBButton(title: "撤销", icon: "arrow.uturn.backward", fallback: "↶", style: .secondary, disabled: !vm.canUndo) { vm.undoLastRename() }
            }

            HStack(spacing: 6) {
                TBButton(title: "添加文件", icon: "doc.badge.plus", fallback: "＋", style: .secondary) { importFiles() }
                TBButton(title: "添加文件夹", icon: "folder.badge.plus", fallback: "＋", style: .secondary) { importFolder() }
                TBButton(title: "删除所选", icon: "trash", fallback: "🗑", style: .secondary,
                         disabled: vm.selectedCount == 0) { deleteSelected() }
                Spacer(minLength: 8)
                modelButton
                enginePicker
                analyzeButton
                TBButton(title: "导出分析表", icon: "tablecells", fallback: "▤", style: .secondary,
                         disabled: vm.assets.isEmpty) { vm.openExportAnalysis() }
                TBButton(title: "批量重命名", icon: "checkmark.circle", fallback: "✓", style: .blue,
                         disabled: vm.analyzedCount == 0 || vm.isAnalyzing) { vm.prepareRename() }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(T.windowBG)
    }

    private var templateBinding: Binding<UUID> {
        Binding(
            get: { vm.selectedTemplateID ?? NamingTemplate.builtIn.id },
            set: { vm.selectTemplate($0) }
        )
    }

    private var summaryText: String {
        if vm.isImporting { return "正在导入…" }
        return "全部 \(vm.assets.count) · 已识别 \(vm.analyzedCount) · 失败 \(vm.failedCount)"
    }

    private var searchField: some View {
        HStack(spacing: 4) {
            IconView(systemName: "magnifyingglass", fallback: "⌕", size: 11, color: T.faint)
            TextField("搜索文件名 / 描述…", text: $vm.searchText)
                .textFieldStyle(PlainTextFieldStyle())
                .font(.system(size: 12))
                .foregroundColor(T.text)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(width: 176)
        .background(RoundedRectangle(cornerRadius: 6).fill(T.fieldBG))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(T.separator.opacity(0.7), lineWidth: 0.6))
    }

    private var modelButton: some View {
        let isVLM = vm.analysisEngine == .vlm
        let preparing = modelManager.preparingBundled && !isVLM
        return Button { vm.openModelManager() } label: {
            HStack(spacing: 4) {
                IconView(systemName: isVLM ? "sparkles" : "cpu",
                         fallback: isVLM ? "✦" : "◈", size: 11,
                         color: isVLM ? T.accent : T.text)
                Text(preparing ? "内置模型初始化中…" : vm.activeModelShortName)
                    .font(.system(size: 12))
                    .foregroundColor(preparing ? T.orange : T.text)
                    .lineLimit(1).truncationMode(.tail)
                if preparing {
                    ProgressBarView(value: 0.6, height: 4, color: T.orange).frame(width: 30)
                }
            }
            .frame(width: 152, alignment: .center)
        }
        .buttonStyle(SecondaryButtonStyle())
        .animation(Motion.hover)
    }

    /// 分析引擎切换：内置模型 / Qwen 深度分析（批量一键切换，无需逐条进素材）
    private var enginePicker: some View {
        HStack(spacing: 2) {
            ForEach(AppViewModel.AnalysisEngine.allCases) { engine in
                let selected = vm.analysisEngine == engine
                let vlmUnavailable = engine == .vlm && !vm.vlm.isAvailable
                Button {
                    vm.setAnalysisEngine(engine)
                } label: {
                    HStack(spacing: 3) {
                        IconView(
                            systemName: engine == .vlm ? "sparkles" : "cpu",
                            fallback: engine == .vlm ? "✦" : "◈",
                            size: 10,
                            color: selected ? .white : (vlmUnavailable ? T.faint : T.sub)
                        )
                        Text(engine.displayName)
                            .font(.system(size: 11).bold())
                            .foregroundColor(selected ? .white : (vlmUnavailable ? T.faint : T.sub))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 5).fill(selected ? T.accent : T.fill.opacity(0.1)))
                    .animation(Motion.hover)
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(vlmUnavailable)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(T.separator.opacity(0.6), lineWidth: 0.6))
    }

    @ViewBuilder
    private var analyzeButton: some View {        if vm.isAnalyzing {
            Button { vm.cancelAnalysis() } label: {
                HStack(spacing: 6) {
                    Text(String(format: "停止 %.0f%%", vm.analysisProgress * 100))
                        .font(.system(size: 12).bold()).foregroundColor(.white)
                    ProgressBarView(value: vm.analysisProgress, height: 4, color: Color.white.opacity(0.9))
                        .frame(width: 42)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6).fill(T.orange))
                .contentShape(Rectangle())
            }
            .buttonStyle(PlainButtonStyle())
        } else {
            TBButton(title: "AI 分析", icon: "sparkles", fallback: "✦", style: .blue, disabled: vm.assets.isEmpty) {
                vm.analyzeAll()
            }
        }
    }

    // MARK: - 内容

    /// 页面容器：带方向感的滑入淡出过渡（向后切换从右侧滑入，向前切换从左侧滑入）
    @ViewBuilder private func pageContent(_ p:Pane)->some View {
        switch p {
        case .media:
            if vm.assets.isEmpty {emptyState}else{assetList}
        case .rough: SelectionView()
        case .story: StoryboardView()
        case .watch: WatchFolderView()
        default:EmptyView()
        }
    }

    private var emptyState: some View {
        ZStack {
            VStack(spacing: 12) {
                AppLogoView(size:84)
                Text("镜序 Studio").font(.system(size:25,weight:.semibold))
                Text("拖入素材文件夹，或直接打开已有剪辑工程").foregroundColor(T.sub)
                HStack(spacing:12) {
                    TBButton(title:"导入素材",icon:"folder.badge.plus",fallback:"+",style:.blue) { importFolder() }
                    TBButton(title:"打开工程",icon:"film",fallback:"▶",style:.secondary) { vm.openCut() }
                    if !vm.storyboard.isEmpty {
                        Button("继续剪辑"){vm.selectSection(.storyboard)}
                    }
                }.padding(.top,12)
                HStack(spacing:18) {
                    Text("01  本机素材分析")
                    Text("›")
                    Text("02  剧本与原声匹配")
                    Text("›")
                    Text("03  多机位精修")
                }.font(.system(size:12)).foregroundColor(T.sub).padding(.top,22)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(T.windowBG)
        .onDrop(of: ["public.file-url"], isTargeted: nil) { providers in
            handleDrop(providers)
            return true
        }
    }

    /// 列表工具行：全选 / 取消全选 + 已选数量提示
    private var selectionBar: some View {
        HStack(spacing: 8) {
            Button { vm.toggleSelectAll() } label: {
                HStack(spacing: 5) {
                    IconView(systemName: vm.allDisplayedSelected ? "checkmark.square.fill" : "square",
                             fallback: vm.allDisplayedSelected ? "☑" : "☐",
                             size: 13,
                             color: vm.allDisplayedSelected ? T.accent : T.faint)
                    Text(vm.allDisplayedSelected ? "取消全选" : "全选")
                        .font(.system(size: 11))
                        .foregroundColor(T.sub)
                }
            }
            .buttonStyle(PlainButtonStyle())
            .contentShape(Rectangle())
            .disabled(vm.displayedAssets.isEmpty)

            if vm.selectedCount > 0 {
                Text("已选 \(vm.selectedCount) 项")
                    .font(.system(size: 11))
                    .foregroundColor(T.accent)
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(T.panelBG)
    }

    private var assetList: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 0) {
                selectionBar
                Rectangle().fill(T.separator.opacity(0.7)).frame(height: 1)
                let items = vm.displayedAssets
                ForEach(Array(items.enumerated()), id: \.element.id) { pair in
                    VStack(spacing: 0) {
                        AssetRowView(
                            item: pair.element,
                            onOpen: { vm.modal = .preview(pair.element.id) },
                            onRemove: { vm.removeAssets(ids: [pair.element.id]) },
                            onReanalyze: { vm.reanalyze(id: pair.element.id) },
                            onToggleSelect: { vm.toggleSelection(id: pair.element.id) }
                        )
                        Rectangle().fill(T.separator.opacity(0.55)).frame(height: 1)
                    }
                    .transition(.opacity)
                }
                if vm.filteredAssets.isEmpty {
                    VStack(spacing: 8) {
                        Text("没有匹配「\(vm.searchText)」的素材").font(.system(size: 13)).foregroundColor(T.sub)
                        TBButton(title: "清空搜索", style: .quiet) { vm.searchText = "" }
                    }
                    .padding(.vertical, 40)
                } else if vm.filteredAssets.count > items.count {
                    TBButton(title: "显示更多（剩余 \(vm.filteredAssets.count - items.count) 项）", style: .quiet) {
                        vm.visibleCount += 200
                    }
                    .padding(.vertical, 12)
                }
            }
        }
        .background(T.windowBG)
        .onDrop(of: ["public.file-url"], isTargeted: nil) { providers in
            handleDrop(providers)
            return true
        }
    }

    // MARK: - 状态栏

    private var statusBar: some View {
        HStack(spacing: 8) {
            IconView(systemName: "lock.fill", fallback: "🔒", size: 10, color: T.sub)
            Text("全部在本机处理 · 素材不会上传").font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
            Text("·").font(.system(size: 11)).foregroundColor(T.faint)
            Text(vm.section == .storyboard ? "工程 · \(vm.storyboard.count) 个镜头" : summaryText).font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
            Spacer(minLength: 8)
            Text("当前模型：\(vm.activeModelDisplayName)").font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
            if modelManager.preparingBundled && vm.analysisEngine == .builtin {
                Text("· 内置模型首次初始化中（约几秒）").font(.system(size: 11)).foregroundColor(T.orange).lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(T.panelBG)
    }

    // MARK: - 模态层 & Toast

    /// 模态层：遮罩淡入淡出 + 卡片轻微缩放上浮（iOS 弹窗手感），关闭时先播退场动画再卸载内容
    private func modalLayer(_ modal: AppViewModel.Modal) -> some View {
        ZStack {
            Color.black.opacity(0.30 * (modalVisible ? 1 : 0))
                .edgesIgnoringSafeArea(.all)
            modalCard(modal)
                .scaleEffect(modalVisible ? 1 : 0.94)
                .offset(y: modalVisible ? 0 : 18)
                .opacity(modalVisible ? 1 : 0)
        }
        .allowsHitTesting(modalVisible)
    }

    @ViewBuilder
    private func modalCard(_ modal: AppViewModel.Modal) -> some View {
        switch modal {
        case .templateEditor(let ctx):
            TemplateEditorView(
                context: ctx,
                onSave: { tpl, originalID in vm.saveTemplate(tpl, originalID: originalID) },
                onDelete: { id in vm.deleteTemplate(id: id) },
                onCancel: { vm.modal = nil }
            )
            .frame(width: 720, height: 716)
            .modifier(ModalCard())

        case .modelManager:
            ModelManagerView(onClose: { vm.modal = nil })
                .frame(width: 740, height: 690)
                .modifier(ModalCard())

        case .renamePreview:
            RenamePreviewView(onClose: { vm.modal = nil })
                .frame(width: 780, height: 580)
                .modifier(ModalCard())

        case .log:
            RenameLogView(onClose: { vm.modal = nil })
                .frame(width: 740, height: 580)
                .modifier(ModalCard())

        case .preview(let assetID):
            AssetPreviewView(assetID: assetID, onClose: { vm.modal = nil })
                .frame(width: 800, height: 700)
                .modifier(ModalCard())

        case .settings:
            SettingsView(onClose: { vm.modal = nil })
                .frame(width: 640, height: 580)
                .modifier(ModalCard())

        case .exportAnalysis:
            ExportAnalysisView(onClose: { vm.modal = nil })
                .frame(width: 560, height: 560)
                .modifier(ModalCard())

        case .storyboardEdit(let shotID):
            if let shot = vm.storyboard.first(where: { $0.id == shotID }) {
                StoryboardEditView(
                    shot: shot,
                    onSave: { updated in
                        vm.updateStoryboardShot(updated)
                        vm.modal = nil
                    },
                    onDelete: { id in
                        vm.deleteStoryboardShot(id: id)
                        vm.modal = nil
                    },
                    onClose: { vm.modal = nil }
                )
                .frame(width: 660, height: 700)
                .modifier(ModalCard())
            }

        case .storyboardAdd:
            StoryboardAddView(
                onAdd: { ids in
                    vm.addStoryboardShots(assetIDs: ids)
                    vm.modal = nil
                },
                onClose: { vm.modal = nil }
            )
            .frame(width: 640, height: 640)
            .modifier(ModalCard())

        case .scoringWeights:
            ScoringWeightsView(
                weights: vm.selection.weights,
                onSave: { weights in
                    vm.updateScoringWeights(weights)
                    vm.modal = nil
                },
                onCancel: { vm.modal = nil }
            )
            .frame(width: 620, height: 680)
            .modifier(ModalCard())
        }
    }

    /// Toast：底部轻弹升起，消失时下沉淡出
    private var toastLayer: some View {
        VStack {
            Spacer()
            if let text = displayedToast {
                Text(text)
                    .font(.system(size: 12))
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.84)))
                    .shadow(color: Color.black.opacity(0.22), radius: 12, x: 0, y: 5)
                    .padding(.bottom, 44)
                    .offset(y: toastVisible ? 0 : 16)
                    .scaleEffect(toastVisible ? 1 : 0.96)
                    .opacity(toastVisible ? 1 : 0)
            }
        }
        .allowsHitTesting(false)
    }


    // MARK: - 导入

    private func importFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.message = "选择要重命名的图片 / 视频 / 音频素材"
        panel.prompt = "添加"
        if panel.runModal() == .OK { vm.importURLs(panel.urls) }
    }

    private func importFolder() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "选择包含素材的文件夹"
        panel.prompt = "添加"
        if panel.runModal() == .OK, let url = panel.url { vm.importURLs([url]) }
    }

    private func deleteSelected() {
        let count = vm.deleteSelected()
        if count > 0 { vm.showToast("已从列表移除 \(count) 个素材") }
    }

    private func handleDrop(_ providers: [NSItemProvider]) {
        for provider in providers {
            _ = provider.loadItem(forTypeIdentifier: "public.file-url", options: nil) { item, _ in
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let u = item as? URL {
                    url = u
                } else if let s = item as? String {
                    url = URL(string: s)
                }
                guard let dropped = url else { return }
                DispatchQueue.main.async {
                    vm.importURLs([dropped])
                }
            }
        }
    }
}

// MARK: - 侧边栏组件（带悬浮反馈与选中滑块定位）

/// 侧边栏项用：记录每个导航项的 frame，用于选中态滑块滑动定位
struct SidebarItemFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct SidebarNavItem: View {
    let section: AppViewModel.SidebarSection
    let title: String
    let icon: String
    let fallback: String
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                IconView(systemName: icon, fallback: fallback, size: 12, color: selected ? T.accent : T.sub)
                Text(title).font(.system(size: 13)).foregroundColor(selected ? T.text : T.sub)
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(hovered && !selected ? T.fill.opacity(0.14) : Color.clear)
            )
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .scaleEffect(hovered ? 1.01 : 1.0)
        }
        .buttonStyle(PlainButtonStyle())
        .onHover { hovered = $0 }
        .animation(Motion.hover)
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: SidebarItemFrameKey.self,
                    value: [section.rawValue: geo.frame(in: .named("sidebar"))]
                )
            }
        )
    }
}

struct SidebarActionItem: View {
    let title: String
    let icon: String
    let fallback: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                IconView(systemName: icon, fallback: fallback, size: 12, color: hovered ? T.text : T.sub)
                Text(title).font(.system(size: 13)).foregroundColor(hovered ? T.text : T.sub)
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(hovered ? T.fill.opacity(0.12) : Color.clear)
            )
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .onHover { hovered = $0 }
        .animation(Motion.hover)
    }
}
