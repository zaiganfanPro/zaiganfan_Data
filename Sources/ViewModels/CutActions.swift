import AppKit
import SwiftUI

extension AppViewModel {
    var hasLocks: Bool { storyboard.contains { $0.locked == true } }
    func canReplaceShots() -> Bool {
        if hasLocks { showToast("请先解锁镜头，再替换分镜") }
        return !hasLocks
    }

    func replaceShots(_ plan: CutTimeline) throws {
        guard !hasLocks else { throw CutError("当前分镜有锁定镜头") }
        if !storyboard.isEmpty {
            let dir = FileManager.default.urls(for:.applicationSupportDirectory, in:.userDomainMask)[0]
                .appendingPathComponent("RenamePro/Versions")
            try FileManager.default.createDirectory(at:dir, withIntermediateDirectories:true)
            let previous = dir.appendingPathComponent(UUID().uuidString + ".json")
            try CutTimeline.build(storyboard, portrait:portraitCut).save(previous)
            previousCut = previous
        }
        cutSession=UUID()
        portraitCut = plan.height > plan.width
        storyboard = plan.clips.map(\.shot)
        persistStoryboard()
        selectSection(.storyboard)
    }

    func saveProject() {
        let panel=NSSavePanel()
        panel.nameFieldStringValue="镜序工程.jingxu"
        guard panel.runModal() == .OK,let url=panel.url else {return}
        do {try CutTimeline.build(storyboard,portrait:portraitCut).save(url);showToast("工程已保存")}
        catch {cutFailure(error)}
    }

    func openCut(_ previous: URL? = nil) {
        guard !cutBusy, canReplaceShots() else { return }
        var url = previous
        if url == nil {
            let panel = NSOpenPanel()
            panel.allowedFileTypes = ["json","jingxu"]
            panel.message = "选择镜序工程或 timeline.json，当前分镜会另存为上一版"
            guard panel.runModal() == .OK else { return }
            url = panel.url
        }
        guard let url = url else { return }
        do {
            try replaceShots(CutTimeline.read(url))
            cutMessage = "已载入 · " + url.lastPathComponent
        } catch { cutFailure(error) }
    }

    func cutFailure(_ error: Error) {
        cutMessage = error is CancellationError ? "已取消" : error.localizedDescription
        let alert = NSAlert()
        alert.messageText = "粗剪未完成"
        alert.informativeText = cutMessage
        alert.runModal()
    }

    func startCut(automatic: Bool) {
        guard !cutBusy, !automatic || canReplaceShots() else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "选择输出目录"
        panel.message = "将在此新建粗剪文件夹，保存 MP4、时间线和检查报告"
        let parent:URL
        if let path=ProcessInfo.processInfo.environment["JINGXU_ROUGH_OUTPUT"] {
            parent=URL(fileURLWithPath:path)
        } else {
            guard panel.runModal() == .OK,let url=panel.url else{return}
            parent=url
        }
        let folder = parent.appendingPathComponent("粗剪-" + UUID().uuidString.prefix(8))
        let script = automatic && dramaMode ? episodeScript?.path : nil
        let brief = script == nil ? selection.theme : (portraitCut ? "竖屏" : "横屏")
        let drama = automatic && dramaMode
        let initial = storyboard
        let portrait = brief.contains("竖屏") || brief.contains("竖版") || brief.contains("9:16") ||
            (!brief.contains("横") && !brief.contains("16:9") && portraitCut)
        let seconds = LocalDirector.seconds(brief, default:selection.targetDuration)
        let renderer = CutRenderer()
        renderer.noisePreview = noisePreview
        activeRenderer = renderer
        cutBusy = true
        cutTask = Task { [weak self] in
            guard let self = self else { return }
            defer { self.cutBusy = false; self.cutTask = nil; self.activeRenderer = nil }
            do {
                let plan: CutTimeline
                var method = "分镜表"
                if drama {
                    guard let local = self.vlm.selectedModelPath, self.vlm.isAvailable else { throw CutError("短剧原声模式需要本机 Qwen 与 Whisper") }
                    let videos = self.assets.filter { $0.kind == .video }
                    let marked = videos.filter { $0.isSelected }
                    let paths = (script != nil || marked.isEmpty ? videos : marked).map { $0.url.path }
                    let job = DramaJob(paths:paths,seconds:script == nil ? seconds : 0,brief:brief,script:script,
                        recordings: Array(Set(self.recordings + self.assets.filter { $0.kind == .audio }.map { $0.url.path })),
                        voiceProject:self.voiceProject,independent:self.independentCut)
                    let owner = self
                    self.cutMessage = "正在读取同场素材"
                    plan = try await Task.detached(priority:.userInitiated) {
                        try renderer.directDrama(job,model:local,portrait:portrait) { message in
                            DispatchQueue.main.async {
                                if owner.activeRenderer === renderer { owner.cutMessage = message }
                            }
                        }
                    }.value
                    try Task.checkCancellation()
                    guard self.storyboard == initial else { throw CutError("分镜已变化，请重新开始") }
                    method = "短剧原声 · "+self.vlm.activeModelDisplayName
                    try self.replaceShots(plan)
                } else if automatic {
                    if self.assets.contains(where: { [.pending,.failed,.skipped].contains($0.status) }) {
                        self.cutMessage = "本机识别 · " + self.vlm.activeModelDisplayName
                        self.analyzeAll(preferLocalModel:true)
                        let generation = self.analysisGeneration
                        await self.analysisTask?.value
                        guard generation == self.analysisGeneration else { throw CancellationError() }
                    }
                    try Task.checkCancellation()
                    let scores = self.assets.isEmpty ? self.selection.scores :
                        ClipSelectionService.score(assets:self.selectionCandidates, theme:brief, weights:self.selection.weights)
                    guard !scores.isEmpty else { throw CutError("请先添加图片或视频") }
                    self.cutMessage = "检查素材并编排 · " + self.vlm.activeModelDisplayName
                    let result = try await LocalDirector.direct(scores:scores, brief:brief, seconds:seconds, portrait:portrait)
                    try Task.checkCancellation()
                    guard self.storyboard == initial else { throw CutError("编排期间分镜已修改，请重新开始") }
                    plan = result.timeline
                    method = result.method
                    try self.replaceShots(plan)
                } else {
                    plan = try CutTimeline.build(initial, portrait:self.portraitCut)
                }
                self.cutMessage = "准备导出"
                let model = self
                try await Task.detached(priority:.userInitiated) {
                    try renderer.export(plan, to:folder) { n in
                        DispatchQueue.main.async {
                            guard model.activeRenderer === renderer else { return }
                            model.cutMessage = n == plan.target_frames ? "逐帧校验中…" : "渲染 \(n) / \(plan.target_frames) 帧"
                        }
                    }
                }.value
                self.cutMessage = "\(method) · \(plan.target_frames) 帧已验证"
                self.lastMovie = folder.appendingPathComponent("roughcut.mp4")
                NSWorkspace.shared.open(self.lastMovie!)
            } catch { self.cutFailure(error) }
        }
    }

    func stopCut() {
        cutTask?.cancel()
        activeRenderer?.cancel()
        if isAnalyzing { cancelAnalysis() }
        cutMessage = "正在取消…"
    }
}

struct CutBar: View {
    @EnvironmentObject var vm: AppViewModel
    let automatic: Bool
    var commit: () -> Void = {}
    var body: some View {
        HStack(spacing:10) {
            if automatic {
                Toggle("短剧原声", isOn:$vm.dramaMode).disabled(vm.cutBusy)
            }
            if automatic ? vm.dramaMode : vm.storyboard.contains(where:{ $0.audioPath != nil }) {
                Toggle("另存降噪版", isOn:$vm.noisePreview).disabled(vm.cutBusy)
            }
            Toggle("竖屏", isOn:$vm.portraitCut).disabled(vm.cutBusy)
            if vm.cutBusy {
                Button("取消粗剪") { vm.stopCut() }
            } else {
                TBButton(title:automatic ? (vm.dramaMode ? (vm.episodeScript == nil ? "一键多机位粗剪" : "整集粗剪") : "本地自动粗剪") : "导出粗剪 MP4", icon:"film", fallback:"▶", style:.blue,
                         disabled: vm.isAnalyzing || (automatic ? vm.dramaMode ? !vm.assets.contains(where:{ $0.kind == .video }) : vm.assets.isEmpty && vm.selection.scores.isEmpty : vm.storyboard.isEmpty)) {
                    commit()
                    vm.startCut(automatic:automatic)
                }
                if !automatic {
                    Button("打开时间线") { vm.openCut() }
                    if let previous = vm.previousCut { Button("上一版") { vm.openCut(previous) } }
                }
                if let movie = vm.lastMovie { Button("查看文件") { NSWorkspace.shared.activateFileViewerSelecting([movie]) } }
            }
            Text(vm.cutMessage.isEmpty && automatic && vm.dramaMode ? (vm.episodeScript == nil ? "自动分组 · 匹配对白 · 原声正反打" : "整集 · 使用全部视频") : vm.cutBusy && vm.isAnalyzing ? "本地看素材 · \(Int(vm.analysisProgress * 100))%" : vm.cutMessage.isEmpty ? (automatic ? (vm.assets.isEmpty ? "使用上次评分缓存 · 无声硬切" : "本机识别 → 编排 → 无声 MP4") : "25 fps · 自动保存工程") : vm.cutMessage)
                .font(.system(size:11)).foregroundColor(T.sub).lineLimit(1)
            Spacer(minLength:0)
        }.font(.system(size:12))
    }
}
