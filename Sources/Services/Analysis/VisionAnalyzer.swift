import CoreImage
import Foundation
import Vision
import AVFoundation
import ImageIO

/// 内置兜底分析器：使用系统 Vision 框架内置分类器（无需任何模型文件，完全离线）。
/// 在旧系统（macOS 10.15~）上输出 ImageNet 标签，在新系统上输出场景/物体标签，
/// 两者均通过 ChineseLabelService 翻译为中文。
struct VisionAnalyzer: AssetAnalyzer {
    let identifier = "vision-system"

    func analyze(url: URL, kind: AssetItem.AssetKind, prompt: String?) async throws -> AnalysisResult {
        var result = MetadataExtractor.extract(url: url, kind: kind)

        guard let cgImage = try await Self.representativeImage(url: url, kind: kind) else {
            result.modelIdentifier = identifier
            result.summary = SummaryGenerator.summary(for: result, kind: kind)
            return result
        }

        let labels = try await classify(cgImage: cgImage)
        result.labels = labels.map(\.0)
        result.confidence = labels.first?.1 ?? 0
        result.modelIdentifier = identifier

        // 受控词表归一化：把原始英文标签翻译成中文后，映射到规范主题词，并推断内容分类
        let vocab = ControlledVocabularyService.shared
        let zhLabels = labels.map { ChineseLabelService.shared.chinese(for: $0.0) }
        let rawSubject = labels.first?.0
        let zhSubject = rawSubject.map { ChineseLabelService.shared.chinese(for: $0) }
        result.subject = zhSubject.flatMap { vocab.subjectTerm($0) } ?? zhSubject
        result.category = vocab.inferType(from: zhLabels, fallback: result.subject)
            ?? VLMAnalyzer.categoryFallback(for: kind)
        if labels.count > 1 { result.scene = ChineseLabelService.shared.chinese(for: labels[1].0) }
        ShotMetadataService.fill(on: &result)
        result.summary = SummaryGenerator.summary(for: result, kind: kind)
        return result
    }

    /// 图片：降采样读取（最长边 1280）；视频：取前段一帧；其他返回 nil
    static func representativeImage(url: URL, kind: AssetItem.AssetKind, sequence: Bool = false) async throws -> CGImage? {
        switch kind {
        case .image:
            return await Task.detached(priority: .userInitiated) { () -> CGImage? in
                autoreleasepool {
                    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                    let opts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 1280,
                        kCGImageSourceShouldCacheImmediately: true
                    ]
                    if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) { return cg }
                    return CGImageSourceCreateImageAtIndex(src, 0, nil)
                }
            }.value
        case .video:
            return await Task.detached(priority: .userInitiated) { () -> CGImage? in
                autoreleasepool {
                    let asset = AVAsset(url: url)
                    let duration = CMTimeGetSeconds(asset.duration)
                    let seconds: Double = (duration.isFinite && duration > 0) ? min(max(duration * 0.25, 0.3), 3.0) : 0.5
                    let gen = AVAssetImageGenerator(asset: asset)
                    gen.appliesPreferredTrackTransform = true
                    gen.maximumSize = CGSize(width: 1280, height: 1280)
                    func grab(_ second: Double) -> CGImage? {
                        guard let cg = try? gen.copyCGImage(at:CMTime(seconds:second,preferredTimescale:600),actualTime:nil) else { return nil }
                        if url.lastPathComponent.contains("竖屏"), cg.width > cg.height {
                            let oriented = CIImage(cgImage:cg).oriented(.right)
                            return CIContext().createCGImage(oriented,from:oriented.extent)
                        }
                        return cg
                    }
                    guard sequence, duration.isFinite, duration > 1 else { return grab(seconds) }
                    let samples = [0.12,0.48,0.84].compactMap { grab(min(duration,8) * $0) }
                    guard let first = samples.first else { return grab(seconds) }
                    let w = 420, h = max(1, min(1000, w * first.height / first.width))
                    guard let context = CGContext(data:nil,width:w*samples.count,height:h,bitsPerComponent:8,
                        bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return first }
                    for (i,image) in samples.enumerated() {
                        context.draw(image,in:CGRect(x:w*i,y:0,width:w,height:h))
                    }
                    return context.makeImage()
                }
            }.value
        case .audio, .other:
            return nil
        }
    }

    private func classify(cgImage: CGImage) async throws -> [(String, Double)] {
        try await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                let request = VNClassifyImageRequest()
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    return []
                }
                let observations = (request.results ?? [])
                    .filter { $0.confidence > 0.05 }
                    .prefix(6)
                return observations.map { ($0.identifier, Double($0.confidence)) }
            }
        }.value
    }
}
