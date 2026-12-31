import Foundation
import SwiftUI
import AppKit

@MainActor
final class AppViewModel: ObservableObject {
    static let shared = AppViewModel()

    // MARK: - Published state

    @Published var assets: [AssetItem] = []
    @Published var templates: [NamingTemplate] = [.builtIn]
    @Published var selectedTemplateID: UUID? {
        didSet { persistSelection() }
    }
    @Published var searchText: String = "" {
        didSet { if oldValue != searchText { visibleCount = 100 } }
    }
    @Published var isAnalyzing = false
    @Published var analysisProgress: Double = 0
    @Published var renamePlan: [RenamePlanItem] = []
    @Published var toast: String?
    @Published var modal: Modal?
    @Published var section: SidebarSection = .rename
    /// 页面切换方向：1 向后（向右滑入）/ -1 向前（向左滑入），用于分页过渡动画
    @Published var sectionDirection: Int = 1
    @Published var visibleCount = 100
    @Published var deepDescribingIDs: Set<UUID> = []
    @Published var isImporting = false
    @Published var canUndo = false
    /// 批量分析引擎：内置模型（默认）或本地视觉大模型（Qwen 深度分析）
    @Published var analysisEngine: AnalysisEngine = .builtin {
        didSet { persistEngine() }
    }
    /// 分镜表：由已分类素材自动生成，可查看/编辑/排序/导出
    @Published var storyboard: [StoryboardShot] = []
    @Published var cutSession=UUID()
    /// 自动选片：六维评分权重、目标时长、一句话需求与评分/入选结果
    @Published var selection: ClipSelectionState = ClipSelectionState()

    enum AnalysisEngine: String, CaseIterable, Identifiable {
        case builtin, vlm
        var id: String { rawValue }
        var displayName: String {
            switch self {
            case .builtin: return "内置模型"
            case .vlm: return "Qwen 深度分析"
            }
        }
    }
    let modelManager = ModelManager.shared
    let vlm = VLMCaptionService.shared
    private let renameService = RenameService.shared
    @Published var noisePreview = false
    @Published var episodeScript: URL?
    @Published var recordings: [String] = []
    @Published var voiceProject = ""
    @Published var independentCut = true
    @Published var dramaMode = true
    @Published var cutBusy = false
    @Published var cutMessage = ""
    @Published var portraitCut = UserDefaults.standard.bool(forKey:"portraitCut") {
        didSet { UserDefaults.standard.set(portraitCut, forKey:"portraitCut") }
    }
    @Published var lastMovie: URL?
    @Published var previousCut: URL?
    var activeRenderer: CutRenderer?
    var cutTask: Task<Void,Never>?
    var analysisTask: Task<Void, Never>?
    var analysisGeneration = 0
    private var toastToken = 0

    enum SidebarSection: String {
        case rename, selection, storyboard, watch
    }

    enum Modal {
        case templateEditor(TemplateEditorContext)
        case modelManager
        case renamePreview
        case log
        case preview(UUID)
        case settings
        case exportAnalysis
        case storyboardEdit(UUID)
        case storyboardAdd
        case scoringWeights
    }

    private enum Key {
        static let templates = "templates.v1"
        static let selectedTemplate = "templates.selectedID"
        static let analysisEngine = "analysis.engine.v1"
    }

    private init() {
        loadTemplates()
        loadEngine()
        storyboard = StoryboardService.shared.load()
        selection = ClipSelectionService.shared.load()
        canUndo = !renameService.loadUndoLog().isEmpty
        // 调试/冒烟：支持 --section storyboard|watch 直接打开指定页面
        if let idx = CommandLine.arguments.firstIndex(of: "--section"), idx + 1 < CommandLine.arguments.count,
           let s = SidebarSection(rawValue: CommandLine.arguments[idx + 1]) {
            section = s
        }
        if CommandLine.arguments.contains("--open-weights") { modal = .scoringWeights }
        WatchFolderService.shared.onNewFiles = { [weak self] urls in
            self?.importURLs(urls, autoAnalyze: true)
        }
    }

    private func loadEngine() {
        if let s = UserDefaults.standard.string(forKey: Key.analysisEngine),
           let e = AnalysisEngine(rawValue: s) {
            analysisEngine = e
        }
        // 无历史选择时保持 .builtin，由 bootstrap 在检测到本地 VLM 后自动切到 Qwen
    }

    private func persistEngine() {
        UserDefaults.standard.set(analysisEngine.rawValue, forKey: Key.analysisEngine)
    }

    /// 当前实际生效的识别模型展示名（随引擎切换 / Qwen 模型选择即时同步，用于顶栏按钮与底部状态栏）
    var activeModelDisplayName: String {
        modelDisplayName(for: analysisEngine)
    }

    /// 指定引擎对应的模型展示名：
    /// - 内置模型：当前激活的内置 / 系统 / 导入 CoreML 模型；
    /// - Qwen 深度分析：当前选中的本地视觉大模型（不可用时说明已回退内置模型）。
    func modelDisplayName(for engine: AnalysisEngine) -> String {
        switch engine {
        case .vlm:
            if vlm.isAvailable {
                let name = vlm.activeModelDisplayName
                return name.isEmpty ? "Qwen 深度分析" : "\(name)（Qwen 深度分析）"
            }
            return "\(modelManager.activeModelDisplayName)（Qwen 不可用，已回退）"
        case .builtin:
            return modelManager.activeModelDisplayName
        }
    }

    /// 顶栏模型按钮的简短展示名（内置模型省略「内置」前缀，避免与左侧引擎分段重复）
    var activeModelShortName: String {
        switch analysisEngine {
        case .vlm:
            if vlm.isAvailable {
                let name = vlm.activeModelDisplayName
                return name.isEmpty ? "Qwen 深度分析" : name
            }
            return "Qwen 不可用"
        case .builtin:
            return modelManager.activeModelDisplayName
                .replacingOccurrences(of: "内置 ", with: "")
        }
    }

    /// 分析引擎切换（VLM 不可用时回退提示）
    func setAnalysisEngine(_ engine: AnalysisEngine) {
        if engine == .vlm && !vlm.isAvailable {
            showToast(vlm.lastError ?? "未检测到本地视觉大模型，已保持内置模型")
            return
        }
        analysisEngine = engine
        showToast("已切换为：\(engine.displayName)")
    }

    /// 切换侧边栏页面（带方向感的过渡动画）
    func selectSection(_ newSection: SidebarSection) {
        let target:Pane = [.rename:Pane.media,.selection:.rough,.storyboard:.story,.watch:.watch][newSection] ?? .media
        DockLayout.shared.join(target);DockLayout.shared.page=DockLayout.shared.embedded(target) ? nil:target
        guard newSection != section else { return }
        let order: [SidebarSection] = [.rename, .selection, .storyboard, .watch]
        let oldIndex = order.firstIndex(of: section) ?? 0
        let newIndex = order.firstIndex(of: newSection) ?? 0
        sectionDirection = newIndex >= oldIndex ? 1 : -1
        withAnimation(Motion.page) { section = newSection }
    }

    /// 应用窗口创建后调用：准备内置模型（异步）、检测可选大模型
    func bootstrap() {
        Task { await modelManager.ensureBundledModelReady() }
        vlm.recheck()
        // 首次启动且检测到本地视觉大模型时，默认启用 Qwen 深度分析（用户可随时切换回内置模型）
        if UserDefaults.standard.string(forKey: Key.analysisEngine) == nil, vlm.isAvailable {
            analysisEngine = .vlm
        }
    }

    // MARK: - 提示

    func showToast(_ text: String) {
        toastToken += 1
        let token = toastToken
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            guard let self = self, self.toastToken == token else { return }
            self.toast = nil
        }
    }

    // MARK: - 模板

    var selectedTemplate: NamingTemplate {
        templates.first(where: { $0.id == selectedTemplateID }) ?? templates.first ?? .builtIn
    }

    func loadTemplates() {
        var list: [NamingTemplate] = [.builtIn]
        if let data = UserDefaults.standard.data(forKey: Key.templates),
           let saved = try? JSONDecoder().decode([NamingTemplate].self, from: data) {
            for var t in saved where t.id != NamingTemplate.builtIn.id {
                t.isBuiltIn = false
                list.append(t)
            }
        }
        templates = list
        if let s = UserDefaults.standard.string(forKey: Key.selectedTemplate),
           let id = UUID(uuidString: s), list.contains(where: { $0.id == id }) {
            selectedTemplateID = id
        } else {
            selectedTemplateID = list.first?.id
        }
    }

    private func persistSelection() {
        UserDefaults.standard.set(selectedTemplateID?.uuidString, forKey: Key.selectedTemplate)
    }

    func saveTemplates() {
        let custom = templates.filter { !$0.isBuiltIn && $0.id != NamingTemplate.builtIn.id }
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: Key.templates)
        }
    }

    func selectTemplate(_ id: UUID) {
        guard templates.contains(where: { $0.id == id }) else { return }
        selectedTemplateID = id
        regenerateSuggestions()
    }

    func openNewTemplate() {
        let fresh = NamingTemplate(name: "")
        let ctx = TemplateEditorContext(template: fresh, originalID: nil, isBuiltinTemplate: false, isNew: true, canDelete: false)
        modal = .templateEditor(ctx)
    }

    func openEditSelectedTemplate() {
        let current = selectedTemplate
        if current.isBuiltIn {
            var copy = current
            copy.id = UUID()
            copy.isBuiltIn = false
            copy.name = current.name + "（自定义）"
            let ctx = TemplateEditorContext(template: copy, originalID: nil, isBuiltinTemplate: true, isNew: false, canDelete: false)
            modal = .templateEditor(ctx)
        } else {
            let ctx = TemplateEditorContext(template: current, originalID: current.id, isBuiltinTemplate: false, isNew: false, canDelete: true)
            modal = .templateEditor(ctx)
        }
    }

    /// 保存模板：编辑自定义模板时覆盖原条目；新建/内置副本则追加为新的自定义模板。
    func saveTemplate(_ edited: NamingTemplate, originalID: UUID?) {
        var t = edited
        t.isBuiltIn = false
        if let oid = originalID, let idx = templates.firstIndex(where: { $0.id == oid }), oid != NamingTemplate.builtIn.id {
            t.id = oid
            templates[idx] = t
        } else {
            if t.id == NamingTemplate.builtIn.id || templates.contains(where: { $0.id == t.id }) {
                t.id = UUID()
            }
            templates.append(t)
        }
        selectedTemplateID = t.id
        saveTemplates()
        regenerateSuggestions()
        modal = nil
        showToast("模板已保存")
    }

    func deleteTemplate(id: UUID) {
        guard id != NamingTemplate.builtIn.id,
              let t = templates.first(where: { $0.id == id }), !t.isBuiltIn else { return }
        templates.removeAll { $0.id == id }
        if selectedTemplateID == id { selectedTemplateID = templates.first?.id }
        saveTemplates()
        regenerateSuggestions()
        modal = nil
        showToast("模板已删除")
    }

    // MARK: - 导入

    var filteredAssets: [AssetItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return assets }
        return assets.filter {
            $0.originalName.localizedCaseInsensitiveContains(q)
            || ($0.suggestedName?.localizedCaseInsensitiveContains(q) ?? false)
            || ($0.analysis?.summary?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    var displayedAssets: [AssetItem] { Array(filteredAssets.prefix(visibleCount)) }

    var analyzedCount: Int { assets.filter { $0.status == .analyzed || $0.status == .renamed }.count }
    var failedCount: Int { assets.filter { $0.status == .failed }.count }

    /// 导入文件/文件夹：后台收集素材后回到主线程加入列表，并自动开始识别
    func importURLs(_ urls: [URL], autoAnalyze: Bool = true) {
        guard !urls.isEmpty else { return }
        isImporting = true
        Task {
            let collected = await Task.detached(priority: .userInitiated) {
                FileImportService.collect(urls: urls)
            }.value
            isImporting = false
            let existing = Set(assets.map { $0.url.standardizedFileURL.path })
            var seen = existing
            let newOnes = collected.filter { seen.insert($0.url.standardizedFileURL.path).inserted }
            guard !newOnes.isEmpty else {
                if !assets.isEmpty { showToast("没有新增素材（已存在或不是支持的媒体格式）") }
                return
            }
            withAnimation(Motion.list) {
                assets.append(contentsOf: newOnes)
                assets.sort { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
            }
            if searchText.isEmpty { visibleCount = max(visibleCount, min(assets.count, 100)) }
            showToast("已添加 \(newOnes.count) 个素材")
            if autoAnalyze { analyzeAll() }
        }
    }

    func removeAssets(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        withAnimation(Motion.list) {
            assets.removeAll { ids.contains($0.id) }
        }
        if case .preview(let id)? = modal, ids.contains(id) {
            withAnimation(Motion.modalOut) { modal = nil }
        }
    }

    // MARK: - 勾选（批量删除）

    /// 勾选/取消勾选单条素材
    func toggleSelection(id: UUID) {
        guard let idx = assets.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(Motion.hover) {
            assets[idx].isSelected.toggle()
        }
    }

    /// 当前已勾选的数量
    var selectedCount: Int { assets.filter { $0.isSelected }.count }

    /// 是否全部（当前显示的）素材均已勾选
    var allDisplayedSelected: Bool {
        let displayed = displayedAssets
        return !displayed.isEmpty && displayed.allSatisfy { $0.isSelected }
    }

    /// 全选 / 取消全选（作用于当前搜索结果下的显示列表）
    func toggleSelectAll() {
        let displayed = displayedAssets
        guard !displayed.isEmpty else { return }
        let shouldSelect = !allDisplayedSelected
        let ids = Set(displayed.map(\.id))
        withAnimation(Motion.hover) {
            assets = assets.map { item in
                guard ids.contains(item.id) else { return item }
                var copy = item
                copy.isSelected = shouldSelect
                return copy
            }
        }
    }

    /// 删除所有已勾选素材，返回删除数量
    @discardableResult
    func deleteSelected() -> Int {
        let ids = Set(assets.filter { $0.isSelected }.map(\.id))
        guard !ids.isEmpty else { return 0 }
        removeAssets(ids: ids)
        return ids.count
    }

    // MARK: - AI 分析（批量、限并发、分批刷新界面）

    nonisolated private static func runAnalysis(analyzer: any AssetAnalyzer, item: AssetItem, prompt: String?) async -> Result<AnalysisResult, Error> {
        do {
            return .success(try await analyzer.analyze(url: item.url, kind: item.kind, prompt: prompt))
        } catch {
            return .failure(error)
        }
    }

    /// 批量分析主通道：按「分析引擎」选择决定主分析器。
    /// - Qwen 深度分析：本地视觉大模型优先，失败/不可用时回退内置模型；
    /// - 内置模型：直接使用激活的内置/系统模型。
    /// 返回实际使用的分析器，便于日志与导出时标注识别来源。
    private func resolveAnalyzers(_ preferLocalModel: Bool = false) -> (primary: any AssetAnalyzer, fallback: any AssetAnalyzer, usesVLM: Bool) {
        let builtin = modelManager.makeActiveAnalyzer()
        if (preferLocalModel || analysisEngine == .vlm) && vlm.isAvailable {
            return (VLMAnalyzer(), builtin, true)
        }
        return (builtin, builtin, false)
    }

    func analyzeAll(preferLocalModel: Bool = false) {
        guard !isAnalyzing else { return }
        let targets = assets.filter { $0.status == .pending || $0.status == .failed || $0.status == .skipped }
        guard !targets.isEmpty else {
            showToast(assets.isEmpty ? "请先添加素材" : "全部素材已识别；如需重试请右键单条素材选择「重新分析」")
            return
        }

        isAnalyzing = true
        analysisProgress = 0
        analysisGeneration += 1
        let generation = analysisGeneration
        let (primaryAnalyzer, fallbackAnalyzer, usesVLM) = resolveAnalyzers(preferLocalModel)
        let prompt = selectedTemplate.customPrompt
        let total = targets.count
        let targetIDs = Set(targets.map(\.id))

        // 一次性把目标状态标记为分析中（单次发布，避免逐条刷新列表）
        assets = assets.map { item -> AssetItem in
            guard targetIDs.contains(item.id) else { return item }
            var copy = item
            copy.status = .analyzing
            copy.errorMessage = nil
            return copy
        }

        analysisTask = Task { [weak self] in
            guard let self = self else { return }
            var done = 0
            var lastFlush = Date(timeIntervalSince1970: 0)
            var pending: [(UUID, Result<AnalysisResult, Error>)] = []

            await withTaskGroup(of: (UUID, Result<AnalysisResult, Error>).self) { group in
                let maxConcurrent = usesVLM ? 1 : max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 1))
                var nextIndex = 0
                let initial = min(maxConcurrent, targets.count)
                for i in 0..<initial {
                    let t = targets[i]
                    group.addTask {
                        let r = await Self.runAnalysis(analyzer: primaryAnalyzer, item: t, prompt: prompt)
                        if usesVLM, case .failure = r {
                            return (t.id, await Self.runAnalysis(analyzer: fallbackAnalyzer, item: t, prompt: prompt))
                        }
                        return (t.id, r)
                    }
                }
                nextIndex = initial

                for await pair in group {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    pending.append(pair)
                    done += 1
                    if nextIndex < targets.count {
                        let t = targets[nextIndex]
                        nextIndex += 1
                        group.addTask {
                            let r = await Self.runAnalysis(analyzer: primaryAnalyzer, item: t, prompt: prompt)
                            if usesVLM, case .failure = r {
                                return (t.id, await Self.runAnalysis(analyzer: fallbackAnalyzer, item: t, prompt: prompt))
                            }
                            return (t.id, r)
                        }
                    }
                    let now = Date()
                    if pending.count >= 4 || done == total || now.timeIntervalSince(lastFlush) > 0.12 {
                        lastFlush = now
                        self.flushAnalysis(pending, generation: generation)
                        pending.removeAll()
                        if generation == self.analysisGeneration {
                            self.analysisProgress = Double(done) / Double(total)
                        }
                    }
                }
            }

            guard generation == self.analysisGeneration else { return }
            if !pending.isEmpty {
                self.flushAnalysis(pending, generation: generation)
                self.analysisProgress = 1
            }
            self.isAnalyzing = false
            self.analysisTask = nil
            self.showToast("识别完成：\(done)/\(total) 项")
        }
    }

    private func flushAnalysis(_ pending: [(UUID, Result<AnalysisResult, Error>)], generation: Int) {
        guard generation == analysisGeneration, !pending.isEmpty else { return }
        let template = selectedTemplate
        var updated = assets
        var indexByID: [UUID: Int] = [:]
        indexByID.reserveCapacity(updated.count)
        for (i, item) in updated.enumerated() { indexByID[item.id] = i }

        for (id, result) in pending {
            guard let i = indexByID[id] else { continue }
            switch result {
            case .success(let analysis):
                updated[i].analysis = analysis
                updated[i].status = .analyzed
                updated[i].errorMessage = nil
                updated[i].suggestedName = TemplateEngine.render(item: updated[i], template: template, sequence: i + 1)
                    ?? (template.renameUnrecognized ? updated[i].stem : nil)
            case .failure(let error):
                updated[i].status = .failed
                updated[i].errorMessage = error.localizedDescription
            }
        }
        assets = updated
    }

    func cancelAnalysis() {
        analysisGeneration += 1
        analysisTask?.cancel()
        analysisTask = nil
        isAnalyzing = false
        var updated = assets
        for i in updated.indices where updated[i].status == .analyzing {
            updated[i].status = .pending
        }
        assets = updated
        showToast("已停止分析")
    }

    /// 单条重新分析：重置后加入队列
    func reanalyze(id: UUID) {
        guard let idx = assets.firstIndex(where: { $0.id == id }) else { return }
        assets[idx].status = .pending
        assets[idx].analysis = nil
        assets[idx].suggestedName = nil
        assets[idx].errorMessage = nil
        if !isAnalyzing { analyzeAll() }
    }

    /// 按当前模板重新生成全部已识别素材的建议名
    func regenerateSuggestions() {
        let template = selectedTemplate
        var updated = assets
        for i in updated.indices where updated[i].status == .analyzed {
            updated[i].suggestedName = TemplateEngine.render(item: updated[i], template: template, sequence: i + 1)
                ?? (template.renameUnrecognized ? updated[i].stem : nil)
        }
        assets = updated
    }

    // MARK: - 预览 & 深度描述（可选本地大模型）

    nonisolated static func frameImagePath(for item: AssetItem) async -> String? {
        if item.kind == .image { return item.url.path }
        guard let cgImage = try? await VisionAnalyzer.representativeImage(url: item.url, kind: item.kind, sequence:true) else { return nil }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("RenamePro-vlm-\(item.id.uuidString).jpg")
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return nil }
        do {
            try data.write(to: tmp)
            return tmp.path
        } catch {
            return nil
        }
    }

    /// 手动触发：用本地视觉大模型为单条素材生成深度中文描述（不参与批量，不阻塞界面）
    func deepDescribe(assetID: UUID) {
        guard !deepDescribingIDs.contains(assetID) else { return }
        guard let item = assets.first(where: { $0.id == assetID }) else { return }
        guard item.kind == .image || item.kind == .video else {
            showToast("仅图片/视频支持大模型深度描述")
            return
        }
        guard vlm.isAvailable else {
            showToast(vlm.lastError ?? "未检测到本地视觉大模型（可选扩展）")
            return
        }
        deepDescribingIDs.insert(assetID)
        let custom = selectedTemplate.customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = custom.isEmpty ? nil : custom

        Task {
            defer { deepDescribingIDs.remove(assetID) }
            do {
                guard let path = await Self.frameImagePath(for: item) else {
                    throw NSError(domain: "RenamePro", code: 31,
                                  userInfo: [NSLocalizedDescriptionKey: "无法读取素材画面"])
                }
                let caption = try await vlm.caption(forImagePath: path, prompt: prompt, timeout: 240)
                guard let idx = assets.firstIndex(where: { $0.id == assetID }) else { return }
                var updated = assets
                if updated[idx].analysis == nil {
                    var base = MetadataExtractor.extract(url: updated[idx].url, kind: updated[idx].kind)
                    base.modelIdentifier = "vlm"
                    updated[idx].analysis = base
                    if updated[idx].status == .pending || updated[idx].status == .failed { updated[idx].status = .analyzed }
                }
                updated[idx].analysis?.summary = caption
                assets = updated
                regenerateSuggestions()
                showToast("AI 深度描述已生成")
            } catch {
                showToast("深度描述失败：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - 重命名（先审阅再执行，可撤销）

    func prepareRename() {
        let plan = renameService.makePlan(items: assets, template: selectedTemplate)
        renamePlan = plan
        guard !plan.isEmpty else {
            showToast("没有可重命名的文件，请先完成 AI 分析")
            return
        }
        modal = .renamePreview
    }

    func toggleSkip(_ id: UUID) {
        guard let idx = renamePlan.firstIndex(where: { $0.id == id }) else { return }
        renamePlan[idx].skipped.toggle()
    }

    private func relink(_ moves:[(from:URL,to:URL)]) {
        guard !moves.isEmpty else { return }
        let paths = Dictionary(moves.map { ($0.from.standardizedFileURL.path,$0.to) }, uniquingKeysWith:{ _,last in last })
        for i in storyboard.indices {
            storyboard[i].editSources=storyboard[i].editSources?.map { source in
                var item=source
                if let to=paths[URL(fileURLWithPath:item.path).standardizedFileURL.path] {item.path=to.path}
                return item
            }
            if let audio = storyboard[i].audioPath, let new = paths[URL(fileURLWithPath:audio).standardizedFileURL.path] {
                storyboard[i].audioPath = new.path
            }
            if let url = paths[storyboard[i].url.standardizedFileURL.path] {
                storyboard[i].assetPath = url.path
                storyboard[i].assetName = url.lastPathComponent
            }
        }
        for i in selection.scores.indices {
            if let url = paths[selection.scores[i].url.standardizedFileURL.path] {
                selection.scores[i].assetPath = url.path
                selection.scores[i].assetName = url.lastPathComponent
            }
        }
        persistStoryboard()
        persistClipSelection()
    }

    func executeRename() {
        let result = renameService.execute(plan: renamePlan)
        relink(result.succeeded)
        modal = nil

        var updated = assets
        for pair in result.succeeded {
            if let idx = updated.firstIndex(where: { $0.url.standardizedFileURL == pair.from.standardizedFileURL }) {
                updated[idx].url = pair.to
                updated[idx].status = .renamed
                updated[idx].suggestedName = pair.to.deletingPathExtension().lastPathComponent
            }
        }
        assets = updated
        canUndo = !renameService.loadUndoLog().isEmpty

        // 写入中文重命名日志
        var entries: [RenameLogService.Entry] = []
        for pair in result.succeeded {
            let item = updated.first(where: { $0.url.standardizedFileURL == pair.to.standardizedFileURL })
            entries.append(RenameLogService.Entry(
                date: Date(),
                originalName: pair.from.lastPathComponent,
                newName: pair.to.lastPathComponent,
                summary: item?.analysis?.summary ?? "（无内容描述）"
            ))
        }
        if !entries.isEmpty { RenameLogService.shared.append(entries: entries) }

        if result.failed.isEmpty {
            showToast("重命名完成：成功 \(result.succeeded.count) 个")
        } else {
            showToast("完成 \(result.succeeded.count) 个，失败 \(result.failed.count) 个：\(result.failed.first?.error ?? "")")
        }
    }

    func undoLastRename() {
        let outcome = renameService.undoLastBatch()
        relink(outcome.pairs)
        var updated = assets
        for pair in outcome.pairs {
            if let idx = updated.firstIndex(where: { $0.url.standardizedFileURL == pair.from.standardizedFileURL }) {
                updated[idx].url = pair.to
                updated[idx].status = .analyzed
            }
        }
        assets = updated
        canUndo = !renameService.loadUndoLog().isEmpty
        if outcome.errors.isEmpty {
            showToast("已撤销 \(outcome.pairs.count) 个文件的重命名")
        } else {
            showToast(outcome.errors.first ?? "撤销未完成")
        }
    }

    // MARK: - 设置 / 模型面板

    func openModelManager() { modal = .modelManager }
    func openSettings() { modal = .settings }
    func openLog() { modal = .log }
    func openExportAnalysis() { modal = .exportAnalysis }

    /// 导出素材分析表（CSV / TXT），返回导出文件路径；无素材返回 nil。
    @discardableResult
    func exportAnalysis(format: AssetExportService.Format) -> String? {
        guard !assets.isEmpty else {
            showToast("没有可导出的素材，请先添加素材")
            return nil
        }
        guard let url = AssetExportService().export(
            assets: assets,
            format: format,
            modelDisplayName: { [weak self] id in self?.modelManager.displayName(for: id) ?? id }
        ) else {
            showToast("导出失败：无法写入文件")
            return nil
        }
        showToast("已导出分析表：\(url.lastPathComponent)")
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return url.path
    }

    // MARK: - 分镜表（迁移自「本地素材工坊」：素材分类内容 → 分镜表）

    /// 分镜表总时长（秒）
    var storyboardTotalDuration: Double { StoryboardService.totalDuration(storyboard) }

    /// 可加入分镜表的素材（已完成识别/分类）
    var storyboardCandidateAssets: [AssetItem] {
        assets.filter { $0.analysis != nil }
    }

    func persistStoryboard() {
        StoryboardService.shared.save(storyboard)
    }

    /// 根据素材分类内容自动生成分镜表。
    /// - selectedOnly 为 true 时仅使用素材列表中已勾选的素材；
    /// - 景别/运镜优先采用 Qwen 深度分析结果，内置模型或无标注时按内容启发式推断。
    func generateStoryboard(selectedOnly: Bool = false) {
        guard canReplaceShots() else { return }
        let sourceAssets: [AssetItem]
        if selectedOnly {
            sourceAssets = assets.filter { $0.isSelected }
            if sourceAssets.isEmpty {
                showToast("请先在素材列表勾选要生成分镜表的素材")
                return
            }
        } else {
            sourceAssets = assets
        }
        guard sourceAssets.contains(where: { $0.analysis != nil }) else {
            showToast("请先完成素材识别与分类，再生成分镜表")
            return
        }
        let outcome = StoryboardService.shared.generate(from: sourceAssets)
        guard !outcome.shots.isEmpty else {
            showToast("没有可用于生成分镜表的已识别素材")
            return
        }
        withAnimation(Motion.list) { storyboard = outcome.shots }
        persistStoryboard()
        var msg = "已生成分镜表：\(outcome.shots.count) 个镜头"
        if outcome.skipped > 0 { msg += "（跳过 \(outcome.skipped) 个未识别素材）" }
        msg += " · " + (outcome.usedVLM ? "Qwen 深度分析" : "内置模型")
        showToast(msg)
    }

    /// 打开单条镜头的编辑面板
    func openStoryboardEdit(_ id: UUID) {
        guard storyboard.contains(where: { $0.id == id }) else { return }
        modal = .storyboardEdit(id)
    }

    /// 保存编辑后的镜头（内容有变化时标为手动编辑）
    func updateStoryboardShot(_ shot: StoryboardShot) {
        guard let idx = storyboard.firstIndex(where: { $0.id == shot.id }) else { return }
        var updated = shot
        let old = storyboard[idx]
        if old.detached && (old.duration != updated.duration || old.sourceStart != updated.sourceStart || !updated.detached) {showToast("请先重置 J/L 切点");return}
        if old.firstFrame != updated.firstFrame || old.frameCount != updated.frameCount || old.assetPath != updated.assetPath { updated.editSources=nil }
        if old.locked == true && updated.locked == true && (updated.duration != old.duration || (updated.sourceStart ?? 0) != (old.sourceStart ?? 0) || updated.rotationDegrees != old.rotationDegrees) {
            showToast("请先解锁再修改区间"); return
        }
        if storyboard.dropFirst(idx+1).contains(where: { $0.locked == true }) && (updated.duration*25).rounded() != (old.duration*25).rounded() {
            showToast("时长变化会移动后方锁定镜头"); return
        }
        let changed = old.description != updated.description
            || old.shotSize != updated.shotSize
            || old.cameraMovement != updated.cameraMovement
            || abs(old.duration - updated.duration) > 0.001
            || old.narration != updated.narration
            || old.assetPath != updated.assetPath
        if changed { updated.source = "manual" }
        
        withAnimation(Motion.list) { storyboard[idx] = updated }
        persistStoryboard()
        showToast("镜头已保存")
    }

    /// 按关联素材重新生成该镜头（保留手动填写的旁白）
    func regenerateStoryboardShot(id: UUID) {
        guard let index = storyboard.firstIndex(where: { $0.id == id }), !storyboard[index...].contains(where: { $0.locked == true }) else { showToast("请先解锁当前或后方镜头"); return }
        guard let idx = storyboard.firstIndex(where: { $0.id == id }) else { return }
        guard !storyboard[idx].detached else {showToast("请先重置 J/L 切点");return}
        let path = storyboard[idx].assetPath
        guard let item = assets.first(where: { $0.url.path == path }),
              let fresh = StoryboardService.makeShot(from: item) else {
            showToast("找不到对应素材或素材尚未识别")
            return
        }
        var updated = fresh
        updated.id = storyboard[idx].id
        updated.audioPath = storyboard[idx].audioPath
        updated.audioOffsetFrames = storyboard[idx].audioOffsetFrames
        updated.audioRemainder16k = storyboard[idx].audioRemainder16k
        updated.rotationDegrees = storyboard[idx].rotationDegrees
        updated.role = storyboard[idx].role
        updated.narration = storyboard[idx].narration
        withAnimation(Motion.list) { storyboard[idx] = updated }
        persistStoryboard()
        showToast("已按素材重新生成该镜头")
    }

    /// 删除单条镜头
    func deleteStoryboardShot(id: UUID) {
        guard let index = storyboard.firstIndex(where: { $0.id == id }), !storyboard[index...].contains(where: { $0.locked == true }) else { showToast("删除会影响锁定镜头"); return }
        guard !storyboard[index].detached else {showToast("请先重置 J/L 切点");return}
        withAnimation(Motion.list) { storyboard.removeAll { $0.id == id } }
        persistStoryboard()
    }

    /// 上移 / 下移镜头（调整镜头顺序）
    func moveStoryboardShot(id: UUID, up: Bool) {
        guard let idx = storyboard.firstIndex(where: { $0.id == id }) else { return }
        let target = up ? idx - 1 : idx + 1
        guard storyboard.indices.contains(target) else { return }
        guard storyboard[idx].locked != true, storyboard[target].locked != true else { showToast("请先解锁镜头"); return }
        guard let next=try? Magnetic.move(storyboard,from:idx,to:target) else {showToast("请先重置 J/L 切点");return}
        withAnimation(Motion.list) { storyboard=next }
        persistStoryboard()
    }

    /// 清空分镜表
    func clearStoryboard() {
        guard canReplaceShots() else { return }
        guard !storyboard.isEmpty else { return }
        withAnimation(Motion.list) { storyboard = [] }
        persistStoryboard()
        showToast("已清空分镜表")
    }

    // MARK: 添加镜头

    func openStoryboardAdd() { modal = .storyboardAdd }

    /// 从已识别素材添加一条镜头到分镜表末尾
    @discardableResult
    func addStoryboardShot(assetID: UUID) -> Bool {
        guard let item = assets.first(where: { $0.id == assetID }),
              let shot = StoryboardService.makeShot(from: item) else { return false }
        withAnimation(Motion.list) { storyboard.append(shot) }
        persistStoryboard()
        return true
    }

    /// 批量添加镜头，返回成功数量
    @discardableResult
    func addStoryboardShots(assetIDs: [UUID]) -> Int {
        var count = 0
        for id in assetIDs where addStoryboardShot(assetID: id) { count += 1 }
        if count > 0 { showToast("已添加 \(count) 个镜头到分镜表") }
        return count
    }

    // MARK: 导出

    /// 导出分镜表（CSV / Markdown），返回导出文件路径。
    @discardableResult
    func exportStoryboard(format: StoryboardService.ExportFormat) -> String? {
        guard !storyboard.isEmpty else {
            showToast("分镜表为空，请先生成或添加镜头")
            return nil
        }
        guard let url = StoryboardService.shared.export(storyboard, format: format) else {
            showToast("导出失败：无法写入文件")
            return nil
        }
        showToast("已导出分镜表：\(url.lastPathComponent)")
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return url.path
    }

    // MARK: - 自动选片（迁移自「本地素材工坊」自动挑片 + ClipSelector 六维评分权重）

    /// 可参与选片的素材：已识别的图片 / 视频（音频与其它文件不参与镜头挑选）
    var selectionCandidates: [AssetItem] {
        assets.filter { $0.analysis != nil && ($0.kind == .image || $0.kind == .video) }
    }

    /// 入选镜头（按叙事顺序：开场 → 主体 → 收尾）
    var selectionPicked: [ClipScore] { selection.picked }

    /// 入选镜头总时长（秒）
    var selectionTotalDuration: Double { selection.totalPickedDuration }

    private func persistClipSelection() {
        ClipSelectionService.shared.save(selection)
    }

    func setSelectionTheme(_ text: String) {
        guard selection.theme != text else { return }
        selection.theme = text
        persistClipSelection()
    }

    /// 设置目标时长（秒，限制 5~600）
    func setSelectionTarget(_ value: Double) {
        let clamped = min(600.0, max(5.0, (value * 10).rounded() / 10))
        guard abs(selection.targetDuration - clamped) > 0.001 else { return }
        selection.targetDuration = clamped
        persistClipSelection()
    }

    /// 评分并自动挑片：六维评分 → 按总分选到目标时长 → 按拍摄时间排序 → 分配 开场/主体/收尾
    func scoreAndPickSelection() {
        let candidates = selectionCandidates
        guard !candidates.isEmpty else {
            showToast(assets.isEmpty ? "请先在「重命名」页添加素材并完成 AI 分析" : "没有可参与选片的已识别图片 / 视频，请先完成 AI 分析")
            return
        }
        var scores = ClipSelectionService.score(assets: candidates, theme: selection.theme, weights: selection.weights)
        guard !scores.isEmpty else {
            showToast("评分失败：没有有效的图片 / 视频素材")
            return
        }
        scores = ClipSelectionService.pick(scores: scores, targetDuration: selection.targetDuration)
        withAnimation(Motion.list) {
            selection.scores = scores
            selection.scoredAt = Date()
        }
        persistClipSelection()

        let picked = selection.picked
        let total = selection.totalPickedDuration
        let shortfall = selection.shortfall
        if picked.isEmpty {
            showToast("已评分 \(scores.count) 个素材，但没有可入镜的素材（文件可能已缺失）")
            return
        }
        var msg = String(format: "已评分 %d 个素材，入选 %d 个镜头 · 共 %.1f 秒", scores.count, picked.count, total)
        if shortfall > 0.05 {
            msg += String(format: "（素材不足，距目标还差 %.1f 秒）", shortfall)
        }
        showToast(msg)
    }

    /// 更新评分权重并保存；当前有候选素材时立即按新权重重新评分挑片
    func updateScoringWeights(_ weights: ScoringWeights) {
        selection.weights = weights.clamped()
        if selectionCandidates.isEmpty {
            persistClipSelection()
            showToast("评分权重已保存")
        } else {
            scoreAndPickSelection()
        }
    }

    func openScoringWeights() { modal = .scoringWeights }

    /// 清空选片结果（保留权重、目标时长与需求）
    func clearSelection() {
        guard selection.hasScores else { return }
        withAnimation(Motion.list) {
            selection.scores = []
            selection.scoredAt = nil
        }
        persistClipSelection()
        showToast("已清空选片结果")
    }

    /// 用入选镜头（按叙事顺序）生成分镜表并跳转到分镜表页
    @discardableResult
    func generateStoryboardFromSelection() -> Int {
        guard canReplaceShots() else { return 0 }
        let picked = selection.picked
        guard !picked.isEmpty else {
            showToast("还没有入选镜头，请先评分并挑片")
            return 0
        }
        let shots: [StoryboardShot] = picked.map { c in
            StoryboardShot(
                sourceStart: c.sourceIn, role: c.role, assetPath: c.assetPath,
                assetName: c.assetName,
                assetKind: c.assetKind,
                description: c.description,
                shotSize: c.shotSize,
                cameraMovement: c.cameraMovement,
                duration: c.plannedDuration,
                narration: "",
                category: c.category,
                source: c.source
            )
        }
        withAnimation(Motion.list) { storyboard = shots }
        persistStoryboard()
        selectSection(.storyboard)
        showToast(String(format: "已用入选镜头生成分镜表：%d 个镜头 · 总时长 %.1f 秒",
                         shots.count, StoryboardService.totalDuration(shots)))
        return shots.count
    }
}
