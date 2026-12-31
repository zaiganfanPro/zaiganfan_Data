import AVFoundation
import CoreImage
import CryptoKit

struct CutError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct CutTimeline: Codable, Equatable {
    struct Clip: Codable, Equatable {
        let clip_id: UUID, source_id: String
        let source_in: Int, source_out: Int, timeline_in: Int, timeline_out: Int
        let track: Int, locked: Bool
        let shot: StoryboardShot
    }
    let version: Int, fps_num: Int, fps_den: Int, width: Int, height: Int, target_frames: Int
    let clips: [Clip]

    static func build(_ shots: [StoryboardShot], portrait: Bool) throws -> Self {
        try Magnetic.validate(shots)
        guard !shots.isEmpty, Set(shots.map(\.id)).count == shots.count else { throw CutError("分镜为空或 ID 重复") }
        var cursor = 0
        var list: [Clip] = []
        for shot in shots {
            let start = shot.sourceStart ?? 0
            guard [nil,0,90,180,270].contains(shot.rotationDegrees), (0...86400).contains(start), (0.04...3600).contains(shot.duration),
                  shot.assetPath.hasPrefix("/"), ["image","video"].contains(shot.assetKind) else {
                throw CutError("请检查素材类型、入点与时长 · " + shot.assetName)
            }
            let first = Int((start * 25).rounded())
            if let audio = shot.audioPath {
                guard audio.hasPrefix("/"), let offset = shot.audioOffsetFrames, (-2160000...2160000).contains(offset), first + offset >= 0 else {
                    throw CutError("无效的原声音轨入点")
                }
            }
            let frames = Int((shot.duration * 25).rounded())
            let key = SHA256.hash(data: Data(shot.assetPath.utf8)).map { String(format: "%02x", $0) }.joined()
            list.append(Clip(clip_id: shot.id, source_id: key, source_in: first, source_out: first + frames,
                             timeline_in: cursor, timeline_out: cursor + frames, track: 1,
                             locked: shot.locked == true, shot: shot))
            cursor += frames
        }
        return Self(version: 1, fps_num: 25, fps_den: 1, width: portrait ? 1080 : 1920,
                    height: portrait ? 1920 : 1080, target_frames: cursor, clips: list)
    }

    static func read(_ url: URL) throws -> Self {
        let value = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard try build(value.clips.map(\.shot), portrait: value.height > value.width) == value else {
            throw CutError("时间线版本、入出点或轨道不一致")
        }
        return value
    }

    func save(_ url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

final class CutRenderer {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let rgb = CGColorSpaceCreateDeviceRGB()
    private let format = kCVPixelFormatType_32BGRA
    private let fm = FileManager.default
    private let stop = DispatchWorkItem {}
    func cancel() { stop.cancel() }
    var noisePreview = false
    var dramaEvidence: Data?
    var scriptForReview:String?
    var cancelled: Bool { stop.isCancelled }
    func check() throws { if stop.isCancelled { throw CutError("粗剪已取消") } }

    // Publish only complete, decoded versions. The destination must be new.
    func export(_ plan: CutTimeline, to folder: URL, progress: (Int) -> Void) throws {
        let temp = folder.deletingLastPathComponent().appendingPathComponent(".cut-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let json = temp.appendingPathComponent("timeline.json")
        try plan.save(json)
        let timeline = try CutTimeline.read(json)
        let movie = temp.appendingPathComponent("roughcut.mp4")
        let audio = timeline.clips.contains { $0.shot.audioPath != nil || $0.shot.layers?.contains(where:{$0.lane < 0}) == true }
        try encode(timeline, audio ? temp.appendingPathComponent("picture.mp4") : movie, progress)
        try dramaEvidence?.write(to:temp.appendingPathComponent("剧情与机位.json"))
        if audio {
            try runDrama(["mux",temp.path]) { _ in }
            if noisePreview { try runDrama(["preview",temp.path]) { _ in } }
        }
        let asset = AVURLAsset(url: movie)
        guard let track = asset.tracks(withMediaType: .video).first,
              track.naturalSize == CGSize(width: timeline.width, height: timeline.height) else {
            throw CutError("导出画幅异常")
        }
        if audio && asset.tracks(withMediaType:.audio).isEmpty { throw CutError("成片缺失原声") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
        reader.add(output)
        guard reader.startReading() else { throw CutError("无法验证成片") }
        var n = 0
        while let sample = output.copyNextSampleBuffer() {
            try check()
            guard CMSampleBufferGetImageBuffer(sample) != nil,
                  CMSampleBufferGetPresentationTimeStamp(sample) == time(n) else { throw CutError("第 \(n) 帧时间戳异常") }
            n += 1
        }
        guard reader.status == .completed, n == timeline.target_frames, track.timeRange.duration == time(n)
        else { throw CutError("成片帧数或时长不符，解码得到 \(n) 帧") }
        let rows = timeline.clips.map { "\($0.timeline_in)..<\($0.timeline_out)  \($0.shot.role ?? "")  \($0.shot.assetName)  源帧 \($0.source_in)..<\($0.source_out)" }
        let sound = audio ? "原声 AAC" : "无声"
        try (["H.264 · \(sound) · \(timeline.width)×\(timeline.height) · 25 fps", "解码 \(n) 帧 · 时间戳连续 · \(Double(n)/25) 秒"] + rows)
            .joined(separator: "\n").write(to: temp.appendingPathComponent("检查报告.txt"), atomically: true, encoding: .utf8)
        try check()
        try fm.moveItem(at: temp, to: folder)
    }

    private func time(_ n: Int) -> CMTime { CMTime(value: Int64(n), timescale: 25) }

    private func encode(_ plan: CutTimeline, _ url: URL, _ progress: (Int) -> Void) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: plan.width, AVVideoHeightKey: plan.height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10000000, AVVideoAllowFrameReorderingKey: false]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: format, kCVPixelBufferWidthKey as String: plan.width,
            kCVPixelBufferHeightKey as String: plan.height, kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CutError("无法启动编码") }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw CutError("无法初始化帧缓存") }
        let bounds = CGRect(x: 0, y: 0, width: plan.width, height: plan.height)
        for clip in plan.clips {
            try check()
            try autoreleasepool {
                try renderFrames(clip,portrait:plan.height>plan.width) { image, index in
                    try autoreleasepool {
                        try check()
                        let deadline = Date().addingTimeInterval(60)
                        while !input.isReadyForMoreMediaData {
                            try check()
                            guard writer.status == .writing, Date() < deadline else { throw writer.error ?? CutError("编码超时") }
                            Thread.sleep(forTimeInterval: 0.003)
                        }
                        var buffer: CVPixelBuffer?
                        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                              let pixel = buffer else { throw CutError("帧缓存不足") }
                        let e = image.extent
                        let scale = min(bounds.width/e.width, bounds.height/e.height)
                        let transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                            tx: bounds.midX - e.midX * scale, ty: bounds.midY - e.midY * scale)
                        let frame = image.transformed(by: transform).composited(over: CIImage(color: .black))
                        context.render(frame, to: pixel, bounds: bounds, colorSpace: rgb)
                        guard adaptor.append(pixel, withPresentationTime: time(index)) else { throw writer.error ?? CutError("写帧失败") }
                        if index % 12 == 0 { progress(index) }
                    }
                }
            }
        }
        writer.endSession(atSourceTime: time(plan.target_frames))
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        guard done.wait(timeout: .now() + 120) == .success, writer.status == .completed else { throw writer.error ?? CutError("封装失败") }
        progress(plan.target_frames)
    }

    private func renderFrames(_ clip:CutTimeline.Clip,portrait:Bool,consume:(CIImage,Int)throws->Void)throws {
        guard clip.shot.layers?.contains(where:{$0.lane>0}) == true else{try frames(clip,consume:consume);return}
        let engine=try SequencePlayer([clip.shot],portrait:portrait,full:true,angles:false,sound:false)
        let reader=try AVAssetReader(asset:engine.composition)
        let output=AVAssetReaderVideoCompositionOutput(videoTracks:engine.composition.tracks(withMediaType:.video),videoSettings:[kCVPixelBufferPixelFormatTypeKey as String:format])
        output.videoComposition=try engine.layout([clip.shot])
        guard reader.canAdd(output) else{throw CutError("无法读取连接画面")}
        reader.add(output)
        guard reader.startReading() else{throw reader.error ?? CutError("合成器启动失败")}
        var index=clip.timeline_in
        while let sample=output.copyNextSampleBuffer(){
            guard let buffer=CMSampleBufferGetImageBuffer(sample) else{throw CutError("连接画面解码失败")}
            try consume(CIImage(cvPixelBuffer:buffer),index)
            index+=1
        }
        guard reader.status == .completed,index==clip.timeline_out else{throw reader.error ?? CutError("连接轨帧数不符")}
    }

    private func frames(_ clip: CutTimeline.Clip, consume: (CIImage, Int) throws -> Void) throws {
        let shot = clip.shot
        guard shot.assetExists else { throw CutError("找不到原片 · " + shot.assetName) }
        if shot.assetKind == "image" {
            guard let image = CIImage(contentsOf: shot.url, options: [.applyOrientationProperty: true]) else { throw CutError("图片无法读取 · " + shot.assetName) }
            for i in clip.timeline_in..<clip.timeline_out { try consume(image, i) }
            return
        }
        let asset = AVURLAsset(url: shot.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let track = asset.tracks(withMediaType: .video).first else { throw CutError("视频轨不可读 · " + shot.assetName) }
        let base = track.timeRange.start
        let end = base + time(clip.source_out)
        let available = CMTimeConvertScale(track.timeRange.duration, timescale: 25, method: .roundTowardZero).value
        guard available >= clip.source_out else { throw CutError("\(shot.assetName) 缺少 \(Int64(clip.source_out)-available) 帧，请缩短镜头或提前入点") }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        reader.timeRange = CMTimeRange(start: base + time(max(0,clip.source_in-25)), end: end)
        guard reader.startReading() else { throw reader.error ?? CutError("解码失败") }
        defer { reader.cancelReading() }
        let t = track.preferredTransform
        let rotation = CGAffineTransform(a:t.a, b: -t.b, c: -t.c, d:t.d, tx:0, ty:0)
        var current: CMSampleBuffer?
        var next = output.copyNextSampleBuffer()
        for i in clip.source_in..<clip.source_out {
            let pts = base + time(i)
            while let sample = next, CMSampleBufferGetPresentationTimeStamp(sample) <= pts {
                current = sample
                next = output.copyNextSampleBuffer()
            }
            guard reader.status != .failed, let sample = current ?? next,
                  let pixel = CMSampleBufferGetImageBuffer(sample) else { throw reader.error ?? CutError("视频无有效画面 · " + shot.assetName) }
            let duration = CMSampleBufferGetDuration(sample)
            if next == nil && duration.isNumeric && duration.seconds > 0 && CMSampleBufferGetPresentationTimeStamp(sample) + duration <= pts {
                throw CutError("原片提前结束 · " + shot.assetName)
            }
            let image = CIImage(cvPixelBuffer: pixel).transformed(by: rotation)
            let angle = shot.rotationDegrees ?? (shot.assetName.contains("竖屏") && image.extent.width > image.extent.height ? 90 : 0)
            let oriented = image.oriented(angle == 90 ? .right : angle == 180 ? .down : angle == 270 ? .left : .up)
            try consume(oriented, clip.timeline_in + i - clip.source_in)
        }
    }
}
