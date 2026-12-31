import AppKit
import Foundation
if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--fcpxml" {
    do {
        let t=try CutTimeline.read(URL(fileURLWithPath:CommandLine.arguments[2]))
        try CutRenderer().exportFCP(t,to:URL(fileURLWithPath:CommandLine.arguments[3]))
        exit(0)
    } catch {print(error.localizedDescription);exit(1)}
}
if CommandLine.arguments.count == 4 && CommandLine.arguments[1] == "--drama" {
    Task { @MainActor in
        do {
            let job = try JSONDecoder().decode(DramaJob.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[2])))
            guard let local = VLMCaptionService.shared.selectedModelPath else { throw CutError("未安装视觉模型") }
            let renderer=CutRenderer()
            renderer.noisePreview=true
            try await Task.detached {
                let timeline=try renderer.directDrama(job,model:local,portrait:!job.brief.contains("横屏")) { print($0) }
                try renderer.export(timeline,to:URL(fileURLWithPath:CommandLine.arguments[3])) { n in
                    if n % 120 == 0 { print(n,"/",timeline.target_frames) }
                }
                print("原声与画面验证通过",timeline.target_frames)
            }.value
            exit(0)
        } catch { print(error.localizedDescription); exit(1) }
    }
    RunLoop.main.run()
}
if CommandLine.arguments.count == 5 && CommandLine.arguments[1] == "--direct" {
    Task { @MainActor in
        do {
            let brief = CommandLine.arguments[3]
            let source = URL(fileURLWithPath:CommandLine.arguments[2])
            var state = ClipSelectionState()
            if source.hasDirectoryPath || source.pathExtension == "txt" {
                let urls = source.hasDirectoryPath ? [source] : try String(contentsOf:source,encoding:.utf8).components(separatedBy:.newlines).filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath:$0) }
                var items = FileImportService.collect(urls:urls).filter { $0.kind == .video || $0.kind == .image }
                for i in items.indices {
                    let result = try await VLMAnalyzer().analyze(url:items[i].url,kind:items[i].kind,prompt:nil)
                    items[i].analysis = result
                    items[i].status = .analyzed
                    print(items[i].originalName, result.summary ?? "")
                }
                state.scores = ClipSelectionService.score(assets:items,theme:brief,weights:.default)
            } else {
                state = try JSONDecoder().decode(ClipSelectionState.self, from:Data(contentsOf:source))
            }
            let result = try await LocalDirector.direct(scores:state.scores, brief:brief, seconds:LocalDirector.seconds(brief, default:30), portrait:brief.contains("竖"))
            print(result.method)
            VLMCaptionService.shared.shutdown()
            try await Task.detached {
                try CutRenderer().export(result.timeline, to:URL(fileURLWithPath:CommandLine.arguments[4])) { _ in }
            }.value
            print("解码通过", result.timeline.target_frames)
            exit(0)
        } catch {
            print(error.localizedDescription)
            exit(1)
        }
    }
    RunLoop.main.run()
}
if CommandLine.arguments.count == 4 && ["--cut", "--cut-portrait"].contains(CommandLine.arguments[1]) {
    do {
        let url = URL(fileURLWithPath: CommandLine.arguments[2])
        let data = try Data(contentsOf: url)
        let plan: CutTimeline
        if let shots = try? JSONDecoder().decode([StoryboardShot].self, from: data) {
            plan = try CutTimeline.build(shots, portrait: CommandLine.arguments[1] == "--cut-portrait")
        } else {
            plan = try CutTimeline.read(url)
        }
        try CutRenderer().export(plan, to: URL(fileURLWithPath: CommandLine.arguments[3])) { n in
            if n % 120 == 0 { print(n, "/", plan.target_frames) }
        }
        print("验证通过", plan.target_frames)
        exit(0)
    } catch {
        print(error.localizedDescription)
        exit(1)
    }
}

// 入口：
// 1) `--selftest [图片...]`：无界面自检（验证中文标签、内置 MobileNetV2、分析链路），用于构建后验证
// 2) 正常启动：NSApplication + AppDelegate（NSHostingView 承载 SwiftUI 界面），兼容 macOS 10.15+
if CommandLine.arguments.contains("--pipeline-test") {
    Task { @MainActor in
        let code = await PipelineTest.run()
        exit(code)
    }
    RunLoop.main.run()
} else if CommandLine.arguments.contains("--selftest") {
    Task { @MainActor in
        let code = await SelfTest.run()
        exit(code)
    }
    RunLoop.main.run()
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.run()
}
