import Foundation

/// 分镜表镜头：从素材分类结果自动生成的一条镜头，可在分镜表中查看、排序与编辑。
/// 字段对应源「本地素材工坊」台本/时间线的核心列：
/// 镜头顺序（数组顺序）、画面描述、景别、运镜、时长、关联素材、旁白。
struct StoryboardShot: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    /// Sound recorder is independent of camera angle. Position follows the edited source in.
    var audioPath: String?
    var audioOffsetFrames: Int?
    var audioRemainder16k: Int?
    var layers:[AttachedMedia]?
    var soundIn: Int?
    var soundOut: Int?
    var editSources: [EditSource]?
    var bankFile: String?
    var productionGain: Double?
    var directorNote:String?
    var takes319:[ActorTake319]?
    var intensity:Double?
    var reviewNote:String?
    var rotationDegrees: Int?
    var sourceStart: Double?
    var locked: Bool?
    var role: String?
    var assetPath: String = ""          // 关联素材路径
    var assetName: String = ""          // 关联素材文件名（快照，便于展示）
    var assetKind: String = "other"     // image / video / audio / other
    var description: String = ""        // 画面描述
    var shotSize: String = "中景"       // 景别：远景/全景/中景/近景/特写
    var cameraMovement: String = "固定" // 运镜：固定/推/拉/摇/移/跟/升降/环绕
    var duration: Double = 3.0          // 镜头时长（秒）
    var narration: String = ""          // 旁白（可编辑，可留空）
    var category: String = ""           // 内容分类（来自素材分类，只读展示）
    var source: String = "auto"         // 生成来源：vlm（Qwen 深度分析）/ builtin（内置模型）/ manual（手动）

    var url: URL { URL(fileURLWithPath: assetPath) }

    var assetKindValue: AssetItem.AssetKind {
        AssetItem.AssetKind(rawValue: assetKind) ?? AssetItem.AssetKind(url: url)
    }

    /// 时长展示：60 秒以内显示「x.x 秒」，超过 1 分钟显示「m:ss.s」
    var durationText: String {
        if duration >= 60 {
            let m = Int(duration) / 60
            let s = duration - Double(m * 60)
            return String(format: "%d:%04.1f", m, s)
        }
        return String(format: "%.2f 秒", duration)
    }

    /// 生成来源的展示名
    var sourceDisplayName: String {
        switch source {
        case "vlm": return "Qwen 深度分析"
        case "builtin": return "内置模型"
        case "manual": return "手动编辑"
        default: return "自动"
        }
    }

    /// 是否关联了仍然存在的素材文件
    var assetExists: Bool {
        !assetPath.isEmpty && FileManager.default.fileExists(atPath: assetPath)
    }
}
