import Foundation

/// 本地模型描述：内置模型 / 远程清单模型 / 本地扫描导入模型
struct ModelInfo: Identifiable, Codable, Hashable {
    var id: String                 // 唯一标识，如 "bundled-mobilenetv2" / "vision-system" / "local-xxx"
    var displayName: String
    var version: String
    var summary: String
    var kind: Kind
    var downloadURL: URL?          // 可下载模型的地址（.mlmodel / .mlpackage）
    var labelsURL: URL?            // 可选：模型附带的中文标签映射 JSON
    var sha256: String?
    var sizeBytes: Int64?
    var isBuiltIn: Bool            // 系统/内置，不允许删除
    var bundledResource: String? = nil  // 随 App 打包的模型资源名（如 "MobileNetV2"）

    enum Kind: String, Codable, Hashable {
        case visionBuiltin         // 系统 Vision 内置分类器
        case coreMLClassifier      // CoreML 图像分类模型（内置或导入/下载）
        case coreMLFeaturePrint    // 预留扩展
    }

    var localState: LocalState = .notDownloaded

    enum LocalState: String, Codable, Hashable {
        case notDownloaded
        case downloading
        case downloaded
        case failed
    }

    var isBundled: Bool { bundledResource != nil }
}

/// 模型清单（支持本地内置清单与远程升级清单，格式一致）
struct ModelManifest: Codable {
    var schemaVersion: Int
    var models: [ModelInfo]
}
