import Foundation
import ImageIO
import AVFoundation

/// 元数据提取：拍摄日期、尺寸、时长、作者、GPS（全部本地读取，不上传）
enum MetadataExtractor {

    static func extract(url: URL, kind: AssetItem.AssetKind) -> AnalysisResult {
        var result = AnalysisResult(modelIdentifier: "metadata")
        result.mediaType = mediaTypeName(kind)

        switch kind {
        case .image:
            extractImageMetadata(url: url, into: &result)
        case .video, .audio:
            extractAVMetadata(url: url, into: &result)
        case .other:
            break
        }

        // 兜底：文件系统创建/修改时间
        if result.date == nil {
            if let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]) {
                result.date = values.creationDate ?? values.contentModificationDate
            }
        }
        return result
    }

    static func mediaTypeName(_ kind: AssetItem.AssetKind) -> String {
        switch kind {
        case .image: return "图片"
        case .video: return "视频"
        case .audio: return "音频"
        case .other: return "文件"
        }
    }

    private static func extractImageMetadata(url: URL, into result: inout AnalysisResult) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] else { return }

        result.width = props[kCGImagePropertyPixelWidth as String] as? Int
        result.height = props[kCGImagePropertyPixelHeight as String] as? Int

        if let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            let dateStr = (exif[kCGImagePropertyExifDateTimeOriginal as String] as? String)
                ?? (exif[kCGImagePropertyExifDateTimeDigitized as String] as? String)
            if let dateStr = dateStr {
                let f = DateFormatter()
                f.dateFormat = "yyyy:MM:dd HH:mm:ss"
                result.date = f.date(from: dateStr)
            }
            if result.creator == nil {
                result.creator = (exif[kCGImagePropertyExifLensModel as String] as? String)
            }
        }
        if let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            result.creator = (tiff[kCGImagePropertyTIFFArtist as String] as? String)
                ?? (tiff[kCGImagePropertyTIFFModel as String] as? String)
                ?? result.creator
        }
        if let gps = props[kCGImagePropertyGPSDictionary as String] as? [String: Any],
           let lat = gps[kCGImagePropertyGPSLatitude as String] as? Double,
           let lon = gps[kCGImagePropertyGPSLongitude as String] as? Double {
            // 隐私设计：坐标仅保留两位小数（约 1km 精度），不做联网逆地理编码
            result.location = String(format: "%.2f,%.2f", abs(lat), abs(lon))
        }
    }

    private static func extractAVMetadata(url: URL, into result: inout AnalysisResult) {
        let asset = AVAsset(url: url)
        let duration = CMTimeGetSeconds(asset.duration)
        if duration.isFinite && duration > 0 { result.duration = duration }
        if let track = asset.tracks(withMediaType: .video).first {
            let size = track.naturalSize.applying(track.preferredTransform)
            result.width = Int(abs(size.width))
            result.height = Int(abs(size.height))
        }
        for item in asset.commonMetadata {
            switch item.commonKey?.rawValue {
            case "creationDate":
                if let s = item.stringValue {
                    let f = ISO8601DateFormatter()
                    result.date = f.date(from: s)
                }
            case "creator", "artist", "author":
                result.creator = item.stringValue
            case "location":
                result.location = item.stringValue
            default:
                break
            }
        }
    }
}
