import Foundation
import CoreGraphics

/// 素材条目：一个待重命名的本地文件及其 AI 分析结果
struct AssetItem: Identifiable, Hashable {
    let id: UUID
    var url: URL
    var kind: AssetKind
    var fileSize: Int64
    var analysis: AnalysisResult?
    var suggestedName: String?
    var status: Status = .pending
    var errorMessage: String?
    /// 列表勾选状态（用于批量删除；不参与文件命名与分析）
    var isSelected: Bool = false

    enum AssetKind: String, Hashable, Sendable {
        case image, video, audio, other

        init(url: URL) {
            switch url.pathExtension.lowercased() {
            case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "dng", "raw", "cr2", "cr3", "nef", "arw", "svg":
                self = .image
            case "mp4", "mov", "m4v", "avi", "mkv", "wmv", "flv", "webm", "mts", "m2ts", "3gp", "mpg", "mpeg":
                self = .video
            case "mp3", "wav", "aac", "flac", "m4a", "ogg", "aiff", "aif":
                self = .audio
            default:
                self = .other
            }
        }
    }

    enum Status: String, Hashable {
        case pending      // 待分析
        case analyzing    // 分析中
        case analyzed     // 已生成建议
        case renamed      // 已重命名
        case failed       // 失败
        case skipped      // 跳过
    }

    var originalName: String { url.lastPathComponent }
    var stem: String { url.deletingPathExtension().lastPathComponent }
    var ext: String { url.pathExtension }
}

/// AI 分析结果（全部本地产生）
struct AnalysisResult: Hashable {
    var date: Date?                 // 拍摄/创建日期
    var subject: String?            // 主题（模型识别，原始标签）
    var scene: String?              // 场景（第二个标签）
    var labels: [String] = []       // 分类标签（置信度降序）
    var confidence: Double = 0      // 最高标签置信度
    var creator: String?            // 作者/设备
    var location: String?           // 地点（来自 EXIF GPS）
    var mediaType: String?          // 类型（图片/视频/音频）
    var width: Int?
    var height: Int?
    var duration: Double?
    var modelIdentifier: String     // 产生该结果的模型
    var analyzedAt: Date = Date()
    var summary: String?            // 中文内容描述（用于预览浮层与重命名日志）
    var category: String?           // 受控类型分类（如「照片/截图/海报/文档」），用于按类型归档
    var shotSize: String?           // 景别（远景/全景/中景/近景/特写），用于分镜表
    var cameraMovement: String?     // 运镜（固定/推/拉/摇/移/跟/升降/环绕），用于分镜表
}
