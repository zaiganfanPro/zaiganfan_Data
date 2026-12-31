import Foundation

/// 评分维度：对应《AI 自动剪辑开发方案》ClipSelector 的六维权重
enum ScoreDimension: String, CaseIterable, Codable, Hashable {
    case topic, quality, composition, stability, narrative, uniqueness

    var displayName: String {
        switch self {
        case .topic: return "主题匹配"
        case .quality: return "质量"
        case .composition: return "构图"
        case .stability: return "稳定性"
        case .narrative: return "叙事价值"
        case .uniqueness: return "独特性"
        }
    }

    /// 表格中的单字简称
    var shortName: String {
        switch self {
        case .topic: return "主"
        case .quality: return "质"
        case .composition: return "构"
        case .stability: return "稳"
        case .narrative: return "叙"
        case .uniqueness: return "独"
        }
    }

    /// 权重设置面板中的维度说明
    var explanation: String {
        switch self {
        case .topic:
            return "与「一句话需求」关键词的命中程度；未填需求时此项不计入，权重自动分摊到其它维度"
        case .quality:
            return "识别置信度、分辨率、时长适配与标签/描述丰富度"
        case .composition:
            return "景别（中景 / 近景 / 特写优先）与主体、场景清晰度"
        case .stability:
            return "运镜方式（固定最稳，跟拍 / 环绕偏低）；静态图片不计入，权重自动分摊"
        case .narrative:
            return "人物、情绪、动作与生活场景等叙事线索"
        case .uniqueness:
            return "与同批素材的主题重复度，同主题越多越降权"
        }
    }
}

/// 六维评分权重（默认 30 / 20 / 15 / 10 / 15 / 10，合计不强制为 100；
/// 计算时按当前素材实际参与的有效权重重新归一化）
struct ScoringWeights: Codable, Equatable, Hashable {
    var topic: Double = 30
    var quality: Double = 20
    var composition: Double = 15
    var stability: Double = 10
    var narrative: Double = 15
    var uniqueness: Double = 10

    static let `default` = ScoringWeights()

    subscript(dim: ScoreDimension) -> Double {
        get {
            switch dim {
            case .topic: return topic
            case .quality: return quality
            case .composition: return composition
            case .stability: return stability
            case .narrative: return narrative
            case .uniqueness: return uniqueness
            }
        }
        set {
            switch dim {
            case .topic: topic = newValue
            case .quality: quality = newValue
            case .composition: composition = newValue
            case .stability: stability = newValue
            case .narrative: narrative = newValue
            case .uniqueness: uniqueness = newValue
            }
        }
    }

    var total: Double { ScoreDimension.allCases.reduce(0) { $0 + self[$1] } }

    /// 各维度限制在 0~100 并取整
    func clamped() -> ScoringWeights {
        var w = self
        for dim in ScoreDimension.allCases {
            w[dim] = min(100, max(0, w[dim].rounded()))
        }
        return w
    }
}

/// 单个素材的评分与入选结果（自动选片的最小单元）
struct ClipScore: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var assetPath: String
    var assetName: String
    var assetKind: String = "image"          // image / video
    var description: String = ""             // 画面描述快照（与分镜表一致）
    var shotSize: String = "中景"
    var cameraMovement: String = "固定"
    var category: String = ""
    var source: String = "builtin"           // vlm / builtin
    var shotDate: Date?                      // 拍摄时间（叙事排序依据）
    var score: Double = 0                    // 总分 0~100
    var breakdown: [String: Double] = [:]    // 各维度得分 0~1（键为 ScoreDimension.rawValue）
    var effectiveWeights: [String: Double] = [:] // 实际生效权重（已归一化，合计 1）
    var appliedDimensions: [String] = []     // 参与计算的维度
    var reasons: [String: String] = [:]      // 各维度理由
    var reason: String = ""                  // 汇总理由
    var sourceIn: Double = 0                 // 镜头入点（源素材秒）
    var sourceOut: Double = 0                // 镜头出点（源素材秒）
    var picked: Bool = false                 // 是否入选
    var role: String = ""                    // 叙事角色：开场 / 主体 / 收尾
    var pickOrder: Int = 0                   // 入选后的叙事顺序（1 起）
    var scoredAt: Date = Date()

    var url: URL { URL(fileURLWithPath: assetPath) }
    var assetKindValue: AssetItem.AssetKind { AssetItem.AssetKind(rawValue: assetKind) ?? .other }
    /// 可用镜头时长（源出点 - 源入点），保留 1 位小数
    var plannedDuration: Double { max(0.1, ((sourceOut - sourceIn) * 10).rounded() / 10) }
    var assetExists: Bool { !assetPath.isEmpty && FileManager.default.fileExists(atPath: assetPath) }
    var sourceDisplayName: String { source == "vlm" ? "Qwen" : "内置" }
    var durationText: String { String(format: "%.1f 秒", plannedDuration) }

    func dimensionValue(_ dim: ScoreDimension) -> Double? { breakdown[dim.rawValue] }
    func weightValue(_ dim: ScoreDimension) -> Double? { effectiveWeights[dim.rawValue] }
    func isApplied(_ dim: ScoreDimension) -> Bool { appliedDimensions.contains(dim.rawValue) }
    func reason(for dim: ScoreDimension) -> String { reasons[dim.rawValue] ?? "" }
}

/// 自动选片的持久化状态（权重、目标时长、一句话需求、评分与入选结果）
struct ClipSelectionState: Codable, Hashable {
    var weights: ScoringWeights = .default
    var targetDuration: Double = 30
    var theme: String = ""
    var scores: [ClipScore] = []
    var scoredAt: Date?

    /// 入选镜头（按叙事顺序：pickOrder 升序）
    var picked: [ClipScore] {
        scores.filter { $0.picked && $0.pickOrder > 0 }.sorted { $0.pickOrder < $1.pickOrder }
    }

    /// 入选镜头总时长（秒，保留 1 位小数）
    var totalPickedDuration: Double {
        let total = picked.reduce(0) { $0 + $1.plannedDuration }
        return (total * 10).rounded() / 10
    }

    /// 距目标时长的缺口（素材不足时 > 0）
    var shortfall: Double {
        let diff = targetDuration - totalPickedDuration
        return diff > 0.05 ? (diff * 10).rounded() / 10 : 0
    }

    var hasScores: Bool { !scores.isEmpty }
}
