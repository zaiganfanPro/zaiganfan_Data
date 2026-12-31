import Foundation

/// 受控词表服务：把自由文本的识别结果（subject / labels / scene）映射到固定、规范的中文分类词，
/// 使命名与归档保持一致、可预期（对标 RenamerX 的 Controlled Terms）。
///
/// 设计要点：
/// - 两类受控维度：主题（subject）与类型（type）；
/// - 每条受控词附带关键词别名，用于把 Qwen 自由输出的主体/标签归一到规范词；
/// - 未命中时保留原词（尽力规范化，不丢失信息）；
/// - 纯本地、线程安全。
final class ControlledVocabularyService {
    static let shared = ControlledVocabularyService()

    /// 受控词条目
    struct Term: Hashable {
        let canonical: String          // 规范词（中文，直接用于文件名/目录）
        let keywords: [String]         // 别名关键词（小写，用于匹配）
    }

    /// 受控维度
    enum Dimension: String {
        case subject, type
    }

    /// 主题受控词（素材命名常用大类）
    private let subjectTerms: [Term] = [
        Term(canonical: "人物", keywords: ["人", "人物", "人物肖像", "自拍", "人像", "男人", "女人", "男性", "女性", "儿童", "老人", "婴儿", "人群", "合影", "portrait", "person", "people", "face"]),
        Term(canonical: "猫", keywords: ["猫", "虎斑猫", "小猫", "猫咪", "kitten", "cat"]),
        Term(canonical: "狗", keywords: ["狗", "小狗", "狗狗", "幼犬", "puppy", "dog"]),
        Term(canonical: "宠物", keywords: ["宠物", "pet"]),
        Term(canonical: "动物", keywords: ["鸟", "鱼", "马", "牛", "羊", "动物", "野生动物", "昆虫", "蝴蝶", "animal", "bird", "fish", "wildlife"]),
        Term(canonical: "美食", keywords: ["食物", "美食", "水果", "蔬菜", "蛋糕", "咖啡", "饮品", "海鲜", "刺身", "寿司", "披萨", "甜点", "早餐", "午餐", "晚餐", "food", "meal", "dish", "cake", "coffee"]),
        Term(canonical: "风景", keywords: ["风景", "风光", "自然", "landscape", "scenery"]),
        Term(canonical: "山水", keywords: ["山", "山景", "山川", "山峰", "mountain", "hill"]),
        Term(canonical: "海洋", keywords: ["海", "海边", "海滩", "海景", "海洋", "湖水", "湖泊", "河流", "beach", "sea", "ocean", "lake", "river", "water"]),
        Term(canonical: "森林", keywords: ["森林", "树木", "树林", "丛林", "forest", "tree", "woods"]),
        Term(canonical: "花卉", keywords: ["花", "花卉", "花朵", "鲜花", "花园", "植物", "flower", "plant", "garden"]),
        Term(canonical: "天空", keywords: ["天空", "云", "日落", "日出", "星空", "彩虹", "夜景", "sky", "cloud", "sunset", "sunrise", "night"]),
        Term(canonical: "建筑", keywords: ["建筑", "楼房", "房屋", "高楼", "大厦", "building", "house", "architecture", "skyscraper"]),
        Term(canonical: "城市", keywords: ["城市", "都市", "街道", "街景", "城镇", "city", "cityscape", "street", "town"]),
        Term(canonical: "室内", keywords: ["室内", "房间", "客厅", "卧室", "办公室", "房间内", "indoor", "interior", "room", "office", "bedroom"]),
        Term(canonical: "户外", keywords: ["户外", "野外", "室外", "outdoor", "outdoors", "field"]),
        Term(canonical: "交通", keywords: ["汽车", "车", "火车", "飞机", "船", "自行车", "摩托车", "道路", "桥梁", "交通", "vehicle", "car", "train", "plane", "boat", "bike", "traffic", "road", "bridge"]),
        Term(canonical: "机房", keywords: ["机房", "服务器", "交换机", "路由器", "配线架", "网线", "机柜", "数据中心", "布线", "server", "datacenter", "rack", "switch", "router"]),
        Term(canonical: "设备", keywords: ["设备", "电脑", "笔记本", "显示器", "键盘", "鼠标", "相机", "镜头", "手机", "无人机", "机器", "机械", "device", "computer", "laptop", "monitor", "keyboard", "camera", "machine"]),
        Term(canonical: "存储", keywords: ["硬盘", "存储", "U盘", "光盘", "存储设备", "storage", "disk", "drive"]),
        Term(canonical: "线缆", keywords: ["线缆", "光纤", "电缆", "电线", "网线", "cable", "cord", "wire", "fiber"]),
        Term(canonical: "文档", keywords: ["文档", "文件", "纸张", "合同", "发票", "报表", "证书", "document", "paper", "contract", "invoice", "report"]),
        Term(canonical: "屏幕", keywords: ["屏幕", "截图", "界面", "网页", "图表", "代码", "screen", "screenshot", "interface", "chart", "code"]),
        Term(canonical: "海报", keywords: ["海报", "宣传", "广告", "宣传图", "poster", "banner", "advert"]),
        Term(canonical: "艺术", keywords: ["艺术", "绘画", "雕塑", "舞蹈", "表演", "舞台", "音乐", "乐器", "art", "painting", "sculpture", "dance", "stage", "music"]),
        Term(canonical: "运动", keywords: ["运动", "健身", "跑步", "球类", "比赛", "sport", "exercise", "game", "match"]),
        Term(canonical: "服饰", keywords: ["服饰", "衣服", "衣物", "鞋", "靴", "帽子", "眼镜", "包", "首饰", "clothing", "clothes", "shoe", "hat", "glasses", "bag", "jewelry"]),
        Term(canonical: "文字", keywords: ["文字", "文本", "字样", "文字图", "text", "typography"]),
    ]

    /// 类型受控词（对标 RenamerX 的 type 维度，覆盖素材常见类型）
    private let typeTerms: [Term] = [
        Term(canonical: "照片", keywords: ["照片", "图片", "相片", "photo", "image", "picture", "照片类"]),
        Term(canonical: "视频", keywords: ["视频", "录像", "短片", "视频片段", "video", "clip", "footage"]),
        Term(canonical: "截图", keywords: ["截图", "屏幕截图", "截屏", "screenshot", "screen capture"]),
        Term(canonical: "录屏", keywords: ["录屏", "屏幕录制", "屏幕录像", "screen recording"]),
        Term(canonical: "海报", keywords: ["海报", "宣传图", "banner", "poster"]),
        Term(canonical: "封面", keywords: ["封面", "封面图", "cover"]),
        Term(canonical: "头像", keywords: ["头像", "头像图", "avatar", "profile"]),
        Term(canonical: "图标", keywords: ["图标", "icon", "logo"]),
        Term(canonical: "插画", keywords: ["插画", "插图", "illustration", "illust"]),
        Term(canonical: "设计稿", keywords: ["设计", "设计稿", "效果图", "design", "mockup", "layout"]),
        Term(canonical: "绘画", keywords: ["绘画", "油画", "水彩", "素描", "painting", "drawing", "sketch"]),
        Term(canonical: "文档", keywords: ["文档", "文件", "合同", "报表", "证书", "资料", "document", "contract", "report", "certificate"]),
        Term(canonical: "表格", keywords: ["表格", "电子表格", "报表", "spreadsheet", "sheet", "table"]),
        Term(canonical: "演示", keywords: ["演示", "幻灯片", "PPT", "presentation", "slides", "deck"]),
        Term(canonical: "发票", keywords: ["发票", "收据", "票据", "invoice", "receipt", "bill"]),
        Term(canonical: "合同", keywords: ["合同", "协议", "contract", "agreement"]),
        Term(canonical: "会议", keywords: ["会议", "会议记录", "会议纪要", "meeting", "minutes"]),
        Term(canonical: "笔记", keywords: ["笔记", "便签", "note", "memo"]),
        Term(canonical: "论文", keywords: ["论文", "文献", "研究报告", "paper", "thesis", "research"]),
        Term(canonical: "说明书", keywords: ["说明书", "手册", "指南", "manual", "guide", "handbook"]),
        Term(canonical: "音频", keywords: ["音频", "录音", "声音", "audio", "recording", "sound"]),
        Term(canonical: "其它", keywords: ["其它", "其他", "other", "misc"]),
    ]

    private let subjectIndex: [String: String]
    private let typeIndex: [String: String]

    private init() {
        subjectIndex = Self.buildIndex(subjectTerms)
        typeIndex = Self.buildIndex(typeTerms)
    }

    /// 关键词 → 规范词 索引（键归一化后小写）
    private static func buildIndex(_ terms: [Term]) -> [String: String] {
        var map: [String: String] = [:]
        for t in terms {
            for kw in t.keywords {
                map[kw.lowercased()] = t.canonical
            }
        }
        return map
    }

    // MARK: - 查询

    /// 把任意文本归一到主题受控词；未命中返回原词（去空白，用于直接给 subject 赋值）。
    func subjectTerm(_ raw: String?) -> String? {
        normalize(raw, index: subjectIndex, preserveOriginal: true)
    }

    /// 把任意文本归一到类型受控词；未命中返回原词（去空白）。
    func typeTerm(_ raw: String?) -> String? {
        normalize(raw, index: typeIndex, preserveOriginal: true)
    }

    /// 从一组标签中推断最匹配的主题受控词（按命中优先级，未命中返回 nil）。
    func inferSubject(from labels: [String], fallback subject: String?) -> String? {
        // 1) 先尝试把每个标签精确/包含匹配到受控词
        for label in labels {
            if let hit = normalize(label, index: subjectIndex, preserveOriginal: false) { return hit }
        }
        // 2) 主体本身若已是受控词（或包含受控词）直接返回
        if let s = subject, let hit = normalize(s, index: subjectIndex, preserveOriginal: false) { return hit }
        return nil
    }

    /// 从主体 + 标签中推断类型受控词；未命中返回 nil。
    /// 两遍匹配：先精确匹配，再包含匹配（关键词需占词条一半以上长度，避免「笔记本电脑」误判「笔记」）。
    func inferType(from labels: [String], fallback subject: String?) -> String? {
        let pool = labels + (subject.map { [$0] } ?? [])
        // 1) 精确匹配优先
        for word in pool {
            let s = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let exact = typeIndex[s] { return exact }
        }
        // 2) 包含匹配（仅接受占词条长度一半以上的关键词）
        for word in pool {
            if let hit = normalize(word, index: typeIndex, preserveOriginal: false, requireDominant: true) {
                return hit
            }
        }
        return nil
    }

    // MARK: - 归一化

    /// 归一化核心：精确匹配 → 包含匹配（取最长命中关键词）→ 按 preserveOriginal 决定返回 nil 或原词。
    /// requireDominant=true 时，包含匹配要求关键词长度 ≥ 原词长度的一半（过滤长复合词里的短词误命中）。
    private func normalize(_ raw: String?, index: [String: String], preserveOriginal: Bool,
                           requireDominant: Bool = false) -> String? {
        guard let raw = raw else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        // 精确匹配（原词本身是关键词）
        if let exact = index[s.lowercased()] { return exact }
        // 包含匹配：原词包含关键词时命中，取最长关键词（避免"海边"被"海"过宽匹配；"服务器"优先于"线缆"）
        var best: (length: Int, canonical: String)? = nil
        for (kw, canonical) in index {
            guard kw.count >= 2 else { continue } // 单字关键词太宽，跳过包含匹配
            if requireDominant && kw.count * 2 < s.count { continue }
            if s.contains(kw) {
                if best == nil || kw.count > best!.length {
                    best = (kw.count, canonical)
                }
            }
        }
        if let b = best { return b.canonical }
        // 未命中
        return preserveOriginal ? s : nil
    }

    /// 全部主题受控词（供 UI / 归档分组使用）
    var allSubjects: [String] { subjectTerms.map(\.canonical) }
    /// 全部类型受控词
    var allTypes: [String] { typeTerms.map(\.canonical) }
}
