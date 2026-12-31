import Foundation

/// 自动选片与评分权重服务。
/// 迁移自「本地素材工坊」的自动挑片（打分 → 选直到目标时长 → 按拍摄时间还原叙事顺序 → 开场/主体/收尾），
/// 评分维度采用《AI 自动剪辑开发方案》ClipSelector 的六维权重：
/// 主题 30% / 质量 20% / 构图 15% / 稳定性 10% / 叙事价值 15% / 独特性 10%。
/// 缺失维度（未填需求 → 主题缺失；静态图片 → 稳定性不适用）按有效权重重新归一化。
final class ClipSelectionService {
    static let shared = ClipSelectionService()

    private let fm = FileManager.default
    private let customDir: URL?

    /// 自定义存储目录（自检用）；默认 Application Support/RenamePro
    init(directory: URL? = nil) {
        self.customDir = directory
    }

    private var appSupportDir: URL {
        if let customDir = customDir {
            try? fm.createDirectory(at: customDir, withIntermediateDirectories: true)
            return customDir
        }
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("RenamePro", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var storeURL: URL { appSupportDir.appendingPathComponent("selection.json") }

    // MARK: - 持久化

    func load() -> ClipSelectionState {
        guard let data = try? Data(contentsOf: storeURL),
              let state = try? JSONDecoder().decode(ClipSelectionState.self, from: data) else {
            return ClipSelectionState()
        }
        return state
    }

    func save(_ state: ClipSelectionState) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    // MARK: - 评分

    /// 对已识别的图片 / 视频素材做六维评分（只返回图片与视频；未识别素材不参与）。
    static func score(assets: [AssetItem], theme: String, weights: ScoringWeights) -> [ClipScore] {
        let candidates = assets.filter {
            $0.analysis != nil && ($0.kind == .image || $0.kind == .video)
        }
        guard !candidates.isEmpty else { return [] }

        let trimmedTheme = theme.trimmingCharacters(in: .whitespacesAndNewlines)
        let terms = themeTerms(trimmedTheme)
        let cleaned = weights.clamped()

        struct Prepared {
            let asset: AssetItem
            let analysis: AnalysisResult
            let snapshot: StoryboardShot
            let text: String
            let subjectKey: String
        }

        var prepared: [Prepared] = []
        for asset in candidates {
            guard let analysis = asset.analysis,
                  let snapshot = StoryboardService.makeShot(from: asset) else { continue }
            let text = semanticText(analysis: analysis, shot: snapshot)
            let key = subjectKey(analysis: analysis, shot: snapshot)
            prepared.append(Prepared(asset: asset, analysis: analysis, snapshot: snapshot,
                                     text: text, subjectKey: key))
        }
        guard !prepared.isEmpty else { return [] }

        // 独特性：同批素材中主题重复次数
        var subjectFreq: [String: Int] = [:]
        for p in prepared { subjectFreq[p.subjectKey, default: 0] += 1 }

        var results: [ClipScore] = []
        for p in prepared {
            let asset = p.asset
            let analysis = p.analysis
            let snapshot = p.snapshot

            // 参与计算的维度：主题（填了需求才有）、质量、构图、叙事、独特（恒有）；稳定性仅视频
            var applied: [ScoreDimension] = [.quality, .composition, .narrative, .uniqueness]
            if !terms.isEmpty { applied.append(.topic) }
            if asset.kind == .video { applied.append(.stability) }
            applied = ScoreDimension.allCases.filter { applied.contains($0) }

            var values: [ScoreDimension: Double] = [:]
            var reasons: [String: String] = [:]

            if !terms.isEmpty {
                let r = topicScore(text: p.text, terms: terms)
                values[.topic] = r.0
                reasons[ScoreDimension.topic.rawValue] = r.1
            }
            do {
                let r = qualityScore(analysis: analysis, asset: asset)
                values[.quality] = r.0
                reasons[ScoreDimension.quality.rawValue] = r.1
            }
            do {
                let r = compositionScore(shot: snapshot, analysis: analysis)
                values[.composition] = r.0
                reasons[ScoreDimension.composition.rawValue] = r.1
            }
            if asset.kind == .video {
                let r = stabilityScore(shot: snapshot)
                values[.stability] = r.0
                reasons[ScoreDimension.stability.rawValue] = r.1
            }
            do {
                let r = narrativeScore(text: p.text, shot: snapshot)
                values[.narrative] = r.0
                reasons[ScoreDimension.narrative.rawValue] = r.1
            }
            do {
                let freq = subjectFreq[p.subjectKey] ?? 1
                let r = uniquenessScore(freq: freq, key: p.subjectKey)
                values[.uniqueness] = r.0
                reasons[ScoreDimension.uniqueness.rawValue] = r.1
            }

            // 有效权重归一化：权重全为 0 时退化为等权
            let rawWeights = applied.map { max(0, cleaned[$0]) }
            let weightSum = rawWeights.reduce(0, +)
            let effective: [Double] = weightSum > 0
                ? rawWeights.map { $0 / weightSum }
                : applied.map { _ in 1.0 / Double(max(applied.count, 1)) }

            var breakdown: [String: Double] = [:]
            var effectiveMap: [String: Double] = [:]
            var total = 0.0
            for (i, dim) in applied.enumerated() {
                let v = max(0.0, min(1.0, values[dim] ?? 0))
                breakdown[dim.rawValue] = (v * 1000).rounded() / 1000
                effectiveMap[dim.rawValue] = (effective[i] * 10000).rounded() / 10000
                total += v * effective[i]
            }
            let finalScore = ((total * 100) * 10).rounded() / 10
            let reasonLine = applied.compactMap { reasons[$0.rawValue] }.joined(separator: " · ")

            let clip = ClipScore(
                assetPath: asset.url.path,
                assetName: asset.url.lastPathComponent,
                assetKind: asset.kind.rawValue,
                description: snapshot.description,
                shotSize: snapshot.shotSize,
                cameraMovement: snapshot.cameraMovement,
                category: snapshot.category,
                source: snapshot.source,
                shotDate: analysis.date,
                score: finalScore,
                breakdown: breakdown,
                effectiveWeights: effectiveMap,
                appliedDimensions: applied.map { $0.rawValue },
                reasons: reasons,
                reason: reasonLine,
                sourceIn: 0,
                sourceOut: snapshot.duration,
                picked: false,
                role: "",
                pickOrder: 0,
                scoredAt: Date()
            )
            results.append(clip)
        }

        return ranked(results)
    }

    /// 按总分降序、同分按文件名升序排序
    static func ranked(_ scores: [ClipScore]) -> [ClipScore] {
        scores.sorted { a, b in
            if abs(a.score - b.score) > 0.0001 { return a.score > b.score }
            return a.assetName.localizedStandardCompare(b.assetName) == .orderedAscending
        }
    }

    // MARK: - 自动挑片

    /// 按总分降序选入镜头直到目标时长（达到目标即停止，末镜按余量裁切）；
    /// 再按拍摄时间升序还原叙事顺序，按累计时长分配 开场 / 主体 / 收尾。
    /// 文件缺失的素材会被跳过（失效素材过滤）。
    static func pick(scores: [ClipScore], targetDuration: Double) -> [ClipScore] {
        let target = max(1.0, targetDuration)
        var all = scores
        for i in all.indices {
            all[i].picked = false
            all[i].role = ""
            all[i].pickOrder = 0
        }

        let rankedCandidates = ranked(all.filter { $0.assetExists && $0.plannedDuration > 0.05 })
        var chosen: [ClipScore] = []
        var total = 0.0
        for var s in rankedCandidates {
            if total >= target - 0.001 { break }
            s.sourceOut = min(s.sourceOut, s.sourceIn + target-total)
            chosen.append(s)
            total += s.plannedDuration
        }
        guard !chosen.isEmpty else { return all }

        // 叙事顺序：拍摄时间升序（无时间排后），同时间按文件名
        chosen.sort { a, b in
            switch (a.shotDate, b.shotDate) {
            case let (da?, db?) where da != db:
                return da < db
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return a.assetName.localizedStandardCompare(b.assetName) == .orderedAscending
            }
        }

        var acc = 0.0
        for (idx, var item) in chosen.enumerated() {
            acc += item.plannedDuration
            item.picked = true
            item.pickOrder = idx + 1
            if acc <= target * 0.15 {
                item.role = "开场"
            } else if acc > target * 0.85 {
                item.role = "收尾"
            } else {
                item.role = "主体"
            }
            if let i = all.firstIndex(where: { $0.assetPath == item.assetPath }) {
                all[i] = item
            }
        }
        return all
    }

    // MARK: - 需求词提取

    private static let themeStopWords: Set<String> = [
        "的", "了", "和", "与", "及", "或", "在", "是", "有", "要", "把", "被", "让", "给", "对", "从", "到",
        "一个", "一条", "一支", "一段", "视频", "片子", "成片", "短片", "镜头", "画面", "风格",
        "突出", "体现", "展现", "呈现", "先", "再", "然后", "并且", "以及", "最后", "开头", "结尾", "整体", "感觉", "节奏"
    ]

    /// 从「一句话需求」中提取匹配词：按标点切分，2 字以上中文词再拆 2 字切片，便于命中素材文本
    static func themeTerms(_ theme: String) -> [String] {
        let trimmed = theme.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let separators = CharacterSet(charactersIn: "，,。.；;、！!？?：: \n\t|/\\（）()【】[]「」“”\"'")
        let tokens = trimmed.components(separatedBy: separators).filter { !$0.isEmpty }
        var terms: [String] = []
        var seen = Set<String>()
        func add(_ term: String) {
            let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = t.lowercased()
            guard key.count >= 2, !themeStopWords.contains(key), !seen.contains(key) else { return }
            seen.insert(key)
            terms.append(t)
        }
        for token in tokens {
            add(token)
            let chars = Array(token)
            let allHan = chars.allSatisfy { ch in
                ch.unicodeScalars.allSatisfy { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
            }
            if allHan && chars.count >= 3 {
                for i in 0..<(chars.count - 1) { add(String(chars[i...i + 1])) }
            }
        }
        return terms
    }

    // MARK: - 各维度评分（0~1）

    private static func semanticText(analysis: AnalysisResult, shot: StoryboardShot) -> String {
        let zhLabels = analysis.labels.map { ChineseLabelService.shared.chinese(for: $0) }
        var parts: [String] = []
        if let s = analysis.subject, !s.isEmpty { parts.append(s) }
        if let s = analysis.scene, !s.isEmpty { parts.append(s) }
        parts.append(contentsOf: zhLabels)
        if let s = analysis.summary, !s.isEmpty { parts.append(s) }
        if !shot.category.isEmpty { parts.append(shot.category) }
        return parts.joined(separator: " ")
    }

    private static func subjectKey(analysis: AnalysisResult, shot: StoryboardShot) -> String {
        if let s = analysis.subject?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s.lowercased()
        }
        if let s = analysis.scene?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s.lowercased()
        }
        if !shot.category.isEmpty { return shot.category.lowercased() }
        let prefix = String(shot.description.prefix(6))
        return prefix.isEmpty ? "未命名" : prefix
    }

    private static func topicScore(text: String, terms: [String]) -> (Double, String) {
        let lower = text.lowercased()
        var hits: [String] = []
        for t in terms where lower.contains(t.lowercased()) { hits.append(t) }
        guard !hits.isEmpty else { return (0.15, "主题：未命中需求词") }
        let ratio = Double(hits.count) / Double(max(terms.count, 1))
        let value = min(1.0, 0.45 + 0.55 * ratio)
        let display = hits.prefix(3).joined(separator: "、")
        return (value, "主题：命中「\(display)」")
    }

    private static func qualityScore(analysis: AnalysisResult, asset: AssetItem) -> (Double, String) {
        var parts: [(value: Double, weight: Double)] = []

        // 置信度（Qwen 深度分析为语义识别，按满分计）
        let conf: Double
        if analysis.modelIdentifier == "vlm" {
            conf = 1.0
        } else {
            conf = max(0.0, min(1.0, analysis.confidence))
        }
        parts.append((conf, 0.35))

        // 分辨率（按短边）
        var detail = "分辨率未知"
        if let w = analysis.width, let h = analysis.height, w > 0, h > 0 {
            let shortSide = min(w, h)
            let res: Double
            if shortSide >= 1080 { res = 1.0 }
            else if shortSide >= 720 { res = 0.8 }
            else if shortSide >= 480 { res = 0.6 }
            else if shortSide >= 240 { res = 0.4 }
            else { res = 0.25 }
            parts.append((res, 0.25))
            detail = "\(w)×\(h)"
        }

        // 时长适配（仅视频）
        if asset.kind == .video {
            let dur = analysis.duration ?? 0
            let fit: Double
            if dur >= 30 && dur <= 1800 { fit = 1.0 }
            else if dur < 10 { fit = 0.35 }
            else { fit = 0.7 }
            parts.append((fit, 0.20))
            detail += "、\(String(format: "%.1f", dur)) 秒"
        }

        // 标签与描述丰富度
        let labelCount = analysis.labels.count
        let labelScore: Double
        if labelCount >= 4 { labelScore = 1.0 }
        else if labelCount == 3 { labelScore = 0.85 }
        else if labelCount == 2 { labelScore = 0.7 }
        else if labelCount == 1 { labelScore = 0.55 }
        else { labelScore = 0.3 }
        let summaryLen = analysis.summary?.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0
        let summaryScore: Double
        if summaryLen >= 20 { summaryScore = 1.0 }
        else if summaryLen >= 8 { summaryScore = 0.8 }
        else if summaryLen > 0 { summaryScore = 0.5 }
        else { summaryScore = 0.2 }
        parts.append((0.6 * labelScore + 0.4 * summaryScore, 0.20))

        let weightSum = parts.reduce(0) { $0 + $1.weight }
        let value = weightSum > 0 ? parts.reduce(0) { $0 + $1.value * $1.weight } / weightSum : 0.5
        let text = String(format: "质量：置信度 %.0f%%、%@、标签 %d 个", conf * 100, detail, labelCount)
        return (value, text)
    }

    private static func compositionScore(shot: StoryboardShot, analysis: AnalysisResult) -> (Double, String) {
        let table: [String: Double] = ["中景": 1.0, "近景": 0.95, "特写": 0.85, "全景": 0.80, "远景": 0.65]
        let base = table[shot.shotSize] ?? 0.80
        var clarity = 0.0
        if let s = analysis.subject, !s.isEmpty { clarity += 0.05 }
        if let s = analysis.scene, !s.isEmpty { clarity += 0.05 }
        if !shot.description.isEmpty { clarity += 0.05 }
        let value = min(1.0, base + clarity)
        var note = "构图：\(shot.shotSize)"
        if let s = analysis.subject, !s.isEmpty { note += "、主体「\(s.prefix(6))」" }
        return (value, note)
    }

    private static func stabilityScore(shot: StoryboardShot) -> (Double, String) {
        let table: [String: Double] = [
            "固定": 1.0, "摇": 0.85, "移": 0.72, "推": 0.72, "拉": 0.72,
            "升降": 0.65, "跟": 0.5, "环绕": 0.45
        ]
        let value = table[shot.cameraMovement] ?? 0.6
        return (value, "稳定：运镜 \(shot.cameraMovement)")
    }

    private static let peopleWords: [String] = [
        "人物", "人像", "男性", "女性", "男人", "女人", "男孩", "女孩", "儿童", "孩子", "宝宝",
        "老人", "人群", "自拍", "合影", "演讲", "表演", "主播", "演员", "歌手", "舞者",
        "厨师", "运动员", "观众", "家庭", "朋友", "情侣", "同事", "顾客", "工人", "工程师",
        "医生", "老师", "学生", "肖像", "面孔"
    ]

    private static let emotionWords: [String] = [
        "笑", "微笑", "大笑", "哭", "泪水", "温馨", "温暖", "幸福", "开心", "快乐", "悲伤",
        "感动", "生气", "愤怒", "惊讶", "紧张", "兴奋", "浪漫", "治愈", "宁静", "热闹",
        "欢乐", "深情", "慈祥", "专注", "亲密", "喜悦"
    ]

    private static let actionWords: [String] = [
        "做饭", "烹饪", "炒菜", "切菜", "吃饭", "用餐", "干杯", "制作", "手工", "劳动",
        "学习", "阅读", "绘画", "运动", "跑步", "奔跑", "骑行", "打球", "健身",
        "瑜伽", "舞蹈", "跳舞", "唱歌", "演奏", "弹琴", "游戏", "玩耍", "交流", "交谈",
        "拥抱", "握手", "行走", "散步", "逛街", "购物", "旅行", "会议", "讨论", "演示",
        "颁奖", "庆祝", "办公", "写作", "书写", "冲浪", "滑雪", "游泳"
    ]

    private static func narrativeScore(text: String, shot: StoryboardShot) -> (Double, String) {
        let hasPeople = peopleWords.contains { text.contains($0) }
        let hasEmotion = emotionWords.contains { text.contains($0) }
        let hasAction = actionWords.contains { text.contains($0) }
        var value = 0.30
        var notes: [String] = []
        if hasPeople { value += 0.30; notes.append("含人物") }
        if hasEmotion { value += 0.20; notes.append("有情绪") }
        if hasAction { value += 0.20; notes.append("有动作/生活场景") }
        if shot.description.count >= 20 { value += 0.10 }
        value = min(1.0, value)
        let note = notes.isEmpty ? "叙事：以静态信息为主" : "叙事：" + notes.joined(separator: "、")
        return (value, note)
    }

    private static func uniquenessScore(freq: Int, key: String) -> (Double, String) {
        let value = max(0.2, min(1.0, 1.0 - 0.30 * Double(max(0, freq - 1))))
        let shortKey = String(key.prefix(8))
        if freq <= 1 { return (value, "独特：主题「\(shortKey)」唯一") }
        return (value, "独特：同主题「\(shortKey)」共 \(freq) 个")
    }
}
