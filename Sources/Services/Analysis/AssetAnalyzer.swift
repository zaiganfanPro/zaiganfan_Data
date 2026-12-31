import Foundation

/// 素材分析器协议 —— 所有模型（内置 MobileNetV2、系统 Vision、扫描导入的 CoreML、未来扩展）都通过该协议接入。
/// 替换/升级/新增模型只需实现此协议并在 ModelManager 注册，无需改动业务代码。
protocol AssetAnalyzer: Sendable {
    var identifier: String { get }
    func analyze(url: URL, kind: AssetItem.AssetKind, prompt: String?) async throws -> AnalysisResult
}

enum AnalyzerError: LocalizedError {
    case unsupportedModel(String)
    case emptyResult(String)
    case cannotReadFile

    var errorDescription: String? {
        switch self {
        case .unsupportedModel(let message): return message
        case .emptyResult(let message): return message
        case .cannotReadFile: return "无法读取文件内容"
        }
    }
}
