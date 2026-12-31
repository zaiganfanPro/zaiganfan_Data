import AppKit
import ImageIO
import AVFoundation

/// 本地图片/视频帧加载服务：缩略图与预览大图全部异步生成 + NSCache 缓存，
/// 不在 SwiftUI body 中同步解码，避免列表滚动/刷新卡顿。
final class MediaImageService {
    static let shared = MediaImageService()

    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 800
        cache.totalCostLimit = 120 * 1024 * 1024
    }

    func cachedThumbnail(for url: URL) -> NSImage? {
        cache.object(forKey: ("thumb:" + url.standardizedFileURL.path) as NSString)
    }

    func thumbnail(for url: URL, kind: AssetItem.AssetKind) async -> NSImage? {
        let key = ("thumb:" + url.standardizedFileURL.path) as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let img = await Self.generateImage(url: url, kind: kind, maxPixel: 120) else { return nil }
        cache.setObject(img, forKey: key, cost: 120 * 120 * 4)
        return img
    }

    func preview(for url: URL, kind: AssetItem.AssetKind) async -> NSImage? {
        let key = ("preview:" + url.standardizedFileURL.path) as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let img = await Self.generateImage(url: url, kind: kind, maxPixel: 1600) else { return nil }
        cache.setObject(img, forKey: key, cost: 1600 * 1600 * 4)
        return img
    }

    /// 在后台线程用 ImageIO / AVFoundation 生成位图（降采样，避免整张超大图解码）
    nonisolated static func generateImage(url: URL, kind: AssetItem.AssetKind, maxPixel: Int) async -> NSImage? {
        await Task.detached(priority: .userInitiated) { () -> NSImage? in
            autoreleasepool {
                switch kind {
                case .image:
                    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                    let opts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                        kCGImageSourceShouldCacheImmediately: true
                    ]
                    let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                        ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
                    guard let image = cg else { return nil }
                    return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
                case .video:
                    let asset = AVAsset(url: url)
                    let gen = AVAssetImageGenerator(asset: asset)
                    gen.appliesPreferredTrackTransform = true
                    gen.maximumSize = CGSize(width: maxPixel, height: maxPixel)
                    let duration = CMTimeGetSeconds(asset.duration)
                    let seconds: Double
                    if duration.isFinite && duration > 0 {
                        seconds = min(max(duration * 0.25, 0.3), 3.0)
                    } else {
                        seconds = 0.5
                    }
                    let time = CMTime(seconds: seconds, preferredTimescale: 600)
                    var actual = CMTime.zero
                    guard let cg = try? gen.copyCGImage(at: time, actualTime: &actual) else { return nil }
                    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                default:
                    return nil
                }
            }
        }.value
    }
}
