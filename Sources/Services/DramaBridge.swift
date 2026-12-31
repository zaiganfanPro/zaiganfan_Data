import Foundation
import PDFKit

struct DramaJob: Codable {
    let paths: [String]
    let seconds: Double
    let brief: String
    var script: String? = nil
    var scriptText: String? = nil
    var recordings: [String]? = nil
    var voiceProject: String? = nil
    var independent: Bool = true
    var seriesMode: Bool = false
    var seriesLedger: String? = nil
}

struct DramaPlan: Decodable {
    let shots: [StoryboardShot]
    let story: String
    let frames: Int
    let model: String
    let master: String
    let brief: String
}

extension CutRenderer {
    func runDrama(_ arguments: [String], model: String? = nil, status: (String) -> Void) throws {
        guard let file = Bundle.main.url(forResource:"drama",withExtension:"py") else { throw CutError("缺少短剧剪辑组件") }
        let process = Process()
        let base = Bundle.main.bundleURL.deletingLastPathComponent()
        var env = ProcessInfo.processInfo.environment
        let options: [String?] = [env["RENAMEPRO_PYTHON"],Bundle.main.resourceURL?.appendingPathComponent("vlm/bin/python3").path,
                       base.appendingPathComponent("RenamePro-VLM/python/bin/python3").path,
                       base.appendingPathComponent("RenamePro-VLM/py/bin/python3").path,
                       NSHomeDirectory()+"/localreview/dist/本地素材工坊（便携版）.app/Contents/Resources/py/bin/python3"]
        guard let python = options.compactMap({ $0 }).first(where:{ FileManager.default.isExecutableFile(atPath:$0) })
        else { throw CutError("缺少本机 MLX Python 运行时") }
        env["PYTHONDONTWRITEBYTECODE"]="1"
        env["PYTHONNOUSERSITE"]="1"
        env["HF_HUB_OFFLINE"]="1"
        env["TRANSFORMERS_OFFLINE"]="1"
        if let model = model { env["RENAMEPRO_VLM_MODEL"]=model }
        process.environment=env
        process.executableURL=URL(fileURLWithPath:python)
        process.arguments=["-u",file.path]+arguments
        let pipe = Pipe()
        process.standardOutput=pipe
        process.standardError=pipe
        process.standardInput=FileHandle.nullDevice
        try check()
        try process.run()
        let monitor = DispatchSource.makeTimerSource(queue:DispatchQueue.global())
        monitor.schedule(deadline:.now(),repeating:.milliseconds(250))
        monitor.setEventHandler { [weak self] in
            if self?.cancelled == true && process.isRunning { process.terminate() }
        }
        monitor.resume()
        defer { monitor.cancel() }
        var errorText = ""
        var line = ""
        while true {
            let data = pipe.fileHandleForReading.availableData
            if data.isEmpty { break }
            let text = String(decoding:data,as:UTF8.self)
            for part in text.split(separator:"\n") {
                line=String(part)
                if line.hasPrefix("短剧剪辑失败") { errorText=line }
                if ["识别对白","本机分析","对齐机位","分析动作"].contains(where:line.hasPrefix) { status(line) }
            }
        }
        process.waitUntilExit()
        try check()
        guard process.terminationStatus == 0 else { throw CutError(errorText.isEmpty ? "本机剪辑失败 · "+line : errorText) }
    }

    func directDrama(_ job: DramaJob, model: String, portrait: Bool, status: (String) -> Void) throws -> CutTimeline {
        guard !job.paths.isEmpty else { throw CutError("请先导入同场次的有声视频") }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:dir) }
        let input=dir.appendingPathComponent("input.json"), output=dir.appendingPathComponent("result.json")
        var request = job
        if let path = job.script {
            let url = URL(fileURLWithPath:path)
            let text: String
            switch url.pathExtension.lowercased() {
            case "pdf":
                guard let doc = PDFDocument(url:url) else { throw CutError("无法打开剧本 PDF") }
                text = (0..<doc.pageCount).compactMap { doc.page(at:$0)?.string }.joined(separator:"\n")
            case "txt": text = try String(contentsOf:url)
            default: throw CutError("请选择 PDF 或 TXT 剧本")
            }
            guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw CutError("剧本无可提取文字，请使用文字版 PDF 或 TXT") }
            request.scriptText = text
        }
        self.scriptForReview=request.scriptText
        try JSONEncoder().encode(request).write(to:input)
        try runDrama(["plan",input.path,output.path],model:model,status:status)
        let data=try Data(contentsOf:output)
        let result=try JSONDecoder().decode(DramaPlan.self,from:data)
        guard job.paths.contains(result.master), result.shots.allSatisfy({ job.paths.contains($0.assetPath) && ($0.layers ?? []).allSatisfy({job.paths.contains($0.path)}) && ($0.audioPath.map((job.paths + (job.recordings ?? [])).contains) ?? (job.script != nil)) })
        else { throw CutError("剪辑计划引用未知素材") }
        let plan=try CutTimeline.build(result.shots,portrait:portrait)
        guard plan.target_frames == result.frames else { throw CutError("对白区间与画面不一致") }
        dramaEvidence=data
        return plan
    }
}
