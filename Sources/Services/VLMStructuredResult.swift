import Foundation

/// 本地视觉大模型（Qwen）结构化识别结果。
/// 由 vision_caption.py 的 structured 模式返回，作为批量识别的语义主通道。
struct VLMStructuredResult: Sendable {
    var subject: String?   // 主体（中文名词）
    var scene: String?     // 场景/环境
    var labels: [String]   // 中文标签列表（已去重，含主体）
    var summary: String?   // 一句话中文描述
    var category: String?  // 类型分类（受控词：照片/视频/截图/海报/文档/发票…），供按类型归档
    var shotSize: String?  // 景别（远景/全景/中景/近景/特写），供分镜表
    var cameraMovement: String? // 运镜（固定/推/拉/摇/移/跟/升降/环绕），供分镜表
}
