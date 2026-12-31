import Foundation

/// 分镜元数据服务：景别 / 运镜的规范化与启发式推断。
/// - 优先使用视觉大模型（Qwen）结构化输出中的景别/运镜；
/// - 内置模型或旧分析结果没有时，按主体/场景/标签/分类做规则推断，保证分镜表字段完整；
/// - 所有结果都可被用户在分镜表中编辑覆盖。
enum ShotMetadataService {

    /// 可选景别（顺序即分镜下拉顺序）
    static let shotSizes = ["远景", "全景", "中景", "近景", "特写"]
    /// 可选运镜
    static let cameraMovements = ["固定", "推", "拉", "摇", "移", "跟", "升降", "环绕"]

    // MARK: - 规范化（模型输出 → 标准枚举）

    /// 把模型输出的景别归一到标准枚举；无法识别返回 nil。
    static func normalizeShotSize(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let s = raw.replacingOccurrences(of: " ", with: "")
        if shotSizes.contains(s) { return s }
        if s.contains("大远景") || s.contains("超远景") { return "远景" }
        if s.contains("特写") || s.contains("微距") { return "特写" }
        if s.contains("近景") { return "近景" }
        if s.contains("中景") { return "中景" }
        if s.contains("全景") { return "全景" }
        if s.contains("远景") { return "远景" }
        return nil
    }

    /// 把模型输出的运镜归一到标准枚举；无法识别返回 nil。
    static func normalizeCameraMovement(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let s = raw.replacingOccurrences(of: " ", with: "")
        if cameraMovements.contains(s) { return s }
        if s.contains("固定") || s.contains("静止") || s.contains("定格") { return "固定" }
        if s.contains("环绕") || s.contains("旋转") || s.contains("绕拍") { return "环绕" }
        if s.contains("升降") || s.contains("上升") || s.contains("下降") || s.contains("俯冲") { return "升降" }
        if s.contains("跟") || s.contains("跟随") { return "跟" }
        if s.contains("推") || s.contains("zoom in") { return "推" }
        if s.contains("拉") || s.contains("zoom out") { return "拉" }
        if s.contains("摇") || s.contains("pan") { return "摇" }
        if s.contains("移") || s.contains("平移") || s.contains("track") { return "移" }
        return nil
    }

    // MARK: - 启发式推断（无模型标注时的兜底）

    /// 按主体/场景/标签/分类推断景别（先匹配更具象的景别）。
    static func inferShotSize(subject: String?, scene: String?, labels: [String], category: String?) -> String {
        // 标签统一翻译为中文（内置模型标签可能是英文）
        let zhLabels = labels.map { ChineseLabelService.shared.chinese(for: $0) }
        let text = ([subject ?? "", scene ?? "", category ?? ""] + zhLabels)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !text.isEmpty else { return "中景" }

        // 特写：物体细节、美食/文档/屏幕等近距离主体
        let closeUp = ["特写", "微距", "细节", "美食", "食物", "菜肴", "咖啡", "饮品", "甜点", "蛋糕",
                       "物品", "产品", "手部", "键盘", "鼠标", "书本", "文档", "截图", "屏幕", "文字",
                       "发票", "收据", "表格", "图标", "花卉", "花朵", "眼镜", "饰品"]
        if closeUp.contains(where: { text.contains($0) }) { return "特写" }

        // 近景：人物半身/表情/宠物/人像
        let mediumClose = ["近景", "人像", "肖像", "脸部", "面部", "表情", "微笑", "自拍", "主播",
                           "宠物", "猫", "狗", "人像特写", "半身"]
        if mediumClose.contains(where: { text.contains($0) }) { return "近景" }

        // 中景：人物互动、室内活动、表演
        let medium = ["中景", "人物", "人群", "演讲", "表演", "舞台", "会议", "办公室", "室内",
                      "餐桌", "做饭", "厨房", "客厅", "卧室", "合影", "舞蹈", "运动", "球赛"]
        if medium.contains(where: { text.contains($0) }) { return "中景" }

        // 全景：建筑/街道/交通等完整场景
        let full = ["全景", "建筑", "楼房", "街道", "城市", "广场", "公园", "田野", "乡村", "校园",
                    "交通", "汽车", "火车站", "机场", "商场", "球场", "机柜", "机房", "仓库"]
        if full.contains(where: { text.contains($0) }) { return "全景" }

        // 远景：自然风光/大场面/航拍
        let distant = ["远景", "大远景", "山脉", "山峰", "森林", "天空", "日落", "日出", "夜景",
                       "航拍", "俯瞰", "城市景观", "海岸", "海洋", "海边", "海滩", "湖泊", "草原", "沙漠", "风景"]
        if distant.contains(where: { text.contains($0) }) { return "远景" }

        return "中景"
    }

    /// 按主体/场景/标签/分类推断运镜（信息有限时默认「固定」，可编辑）。
    static func inferCameraMovement(subject: String?, scene: String?, labels: [String], category: String?) -> String {
        let zhLabels = labels.map { ChineseLabelService.shared.chinese(for: $0) }
        let text = ([subject ?? "", scene ?? "", category ?? ""] + zhLabels)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !text.isEmpty else { return "固定" }

        if ["航拍", "无人机", "俯瞰", "空中"].contains(where: { text.contains($0) }) { return "移" }
        if ["跟拍", "跟随", "奔跑", "跑步", "骑行", "追逐", "开车", "行走"].contains(where: { text.contains($0) }) { return "跟" }
        if ["环绕", "旋转", "绕拍"].contains(where: { text.contains($0) }) { return "环绕" }
        if ["升降", "上升", "下降", "俯冲"].contains(where: { text.contains($0) }) { return "升降" }
        return "固定"
    }

    /// 给分析结果补齐景别/运镜（优先模型值，缺失则启发式），用于内置分析器与旧结果补全。
    static func fill(on result: inout AnalysisResult) {
        if result.shotSize == nil || result.shotSize?.isEmpty == true {
            result.shotSize = inferShotSize(subject: result.subject, scene: result.scene,
                                            labels: result.labels, category: result.category)
        }
        if result.cameraMovement == nil || result.cameraMovement?.isEmpty == true {
            result.cameraMovement = inferCameraMovement(subject: result.subject, scene: result.scene,
                                                        labels: result.labels, category: result.category)
        }
    }

    /// 分镜默认时长：视频（≤8 秒取原片时长，超长默认 8 秒）、音频（≤10 秒）、图片 3 秒。
    static func defaultShotDuration(kind: AssetItem.AssetKind, assetDuration: Double?) -> Double {
        let actual = assetDuration ?? 0
        switch kind {
        case .video:
            if actual > 0 { return ((min(actual, 8.0)) * 10).rounded(.down) / 10 }
            return 6.0
        case .audio:
            if actual > 0 { return ((min(actual, 10.0)) * 10).rounded() / 10 }
            return 5.0
        case .image:
            return 3.0
        case .other:
            return 3.0
        }
    }
}
