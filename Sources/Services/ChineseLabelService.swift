import Foundation

/// 中文标签服务：
/// - 内置完整 ImageNet 中文映射（labels_zh.json，996+ 类），覆盖打包的 MobileNetV2 输出的全部 1001 个标签；
/// - 内置 Vision 新分类体系（场景/物体标签，如 peopleAdult / structureSign / circuit_board）的常用中文映射；
/// - 可在运行时合并外部模型附带的 labels_zh.json（扩展接口）。
/// 线程安全，可在任意后台线程查询。
final class ChineseLabelService {
    static let shared = ChineseLabelService()

    private let lock = NSLock()
    /// 归一化键（小写、连字符连接）→ 中文
    private var fullMap: [String: String] = [:]
    /// 归一化键（小写、去除分隔符）→ 中文（Vision 新体系标签）
    private var taxonomyMap: [String: String] = [:]

    /// 内置兜底表（常用词）
    private let fallback: [String: String] = [
        "cat": "猫", "dog": "狗", "person": "人物", "people": "人群", "food": "美食",
        "landscape": "风景", "mountain": "山景", "beach": "海滩", "sea": "海景",
        "city": "城市", "building": "建筑", "car": "汽车", "vehicle": "车辆",
        "flower": "花卉", "plant": "植物", "tree": "树木", "sky": "天空",
        "sunset": "日落", "night": "夜景", "document": "文档", "screen": "屏幕",
        "screenshot": "截图", "animal": "动物", "bird": "鸟类", "water": "水面",
        "indoor": "室内", "outdoor": "户外", "sport": "运动", "music": "音乐",
        "art": "艺术", "text": "文字", "poster": "海报", "machine": "机械",
        "keyboard": "键盘", "computer": "电脑", "phone": "手机", "table": "桌面",
        "dance": "舞蹈", "stage": "舞台", "performance": "表演", "interior": "室内",
        "snow": "雪景", "forest": "森林", "lake": "湖泊", "river": "河流",
        "garden": "花园", "wedding": "婚礼", "birthday": "生日", "baby": "婴儿",
        "face": "人像", "portrait": "肖像", "office": "办公室", "street": "街道",
        "coffee": "咖啡", "cake": "蛋糕", "fruit": "水果", "vegetable": "蔬菜",
    ]

    private init() {
        loadBundledLabels()
        taxonomyMap = Self.buildTaxonomy()
    }

    // MARK: - 加载

    private func loadBundledLabels() {
        var urls: [URL] = []
        if let u = Bundle.main.url(forResource: "labels_zh", withExtension: "json") { urls.append(u) }
        // CLI / 测试环境下 Bundle.main 可能不是 app bundle，兜底查找可执行文件旁的 Resources
        let exeDir = URL(fileURLWithPath: CommandLine.arguments.first ?? "").deletingLastPathComponent()
        urls.append(exeDir.appendingPathComponent("../Resources/labels_zh.json"))
        for url in urls {
            if let data = try? Data(contentsOf: url),
               let map = try? JSONDecoder().decode([String: String].self, from: data) {
                mergeIntoFullMap(map)
                break
            }
        }
    }

    private func mergeIntoFullMap(_ map: [String: String]) {
        lock.lock(); defer { lock.unlock() }
        for (k, v) in map {
            fullMap[Self.normalizeKey(k)] = v
        }
    }

    /// 合并外部模型附带的标签映射（供扩展模型使用）
    func mergeExtraLabels(data: Data) {
        guard let map = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        mergeIntoFullMap(map)
    }

    // MARK: - 查询

    /// 任意模型标签 → 中文（优先完整表，其次内置体系表/兜底表，最后返回可读英文）
    func chinese(for label: String) -> String {
        let raw = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }
        if Self.containsHan(raw) { return raw }

        let candidates = raw.split(separator: ",").map { String($0) } + [raw]

        lock.lock()
        let full = fullMap
        let taxonomy = taxonomyMap
        lock.unlock()

        // 1) ImageNet 同义词 / 完整标签表
        for c in candidates {
            if let hit = full[Self.normalizeKey(c)] { return hit }
        }
        // 2) Vision 新分类体系（camelCase / snake_case 均可）
        for c in candidates {
            if let hit = taxonomy[Self.taxKey(c)] { return hit }
        }
        // 3) 内置常用兜底
        if let hit = fallback[Self.normalizeKey(raw)] { return hit }

        // 4) 组合标签（如 cat-animal）逐段翻译，全部命中中文才拼接
        if raw.contains("-") {
            let parts = raw.split(separator: "-").map { String($0) }
            let translated = parts.map { chinese(for: $0) }
            if !translated.isEmpty, translated.allSatisfy({ Self.containsHan($0) }) {
                return translated.joined()
            }
        }
        // 5) 最后兜底：英文可读化（取第一个同义词）
        return Self.prettyEnglish(raw)
    }

    /// 英文输出使用：取第一个同义词并做可读化
    func english(for label: String) -> String {
        Self.prettyEnglish(label)
    }

    func hasChinese(for label: String) -> Bool {
        Self.containsHan(chinese(for: label))
    }

    // MARK: - 归一化

    /// 小写、去括号内容、空白/下划线折叠为连字符
    static func normalizeKey(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // 去掉括号中的拉丁学名等，如 "tench (Tinca tinca)"
        t = t.replacingOccurrences(of: "\\s*\\([^)]*\\)", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "[\\s_]+", with: "-", options: .regularExpression)
        t = t.replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// 小写、仅保留字母数字（用于 camelCase / snake_case 体系标签）
    static func taxKey(_ s: String) -> String {
        s.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func containsHan(_ s: String) -> Bool {
        s.range(of: "\\p{Han}", options: .regularExpression) != nil
    }

    static func prettyEnglish(_ raw: String) -> String {
        if containsHan(raw) { return raw }
        let first = raw.split(separator: ",").first.map(String.init) ?? raw
        var out = ""
        var lastWasSpace = true
        for ch in first {
            if ch == "_" || ch == "-" || ch == " " {
                if !lastWasSpace { out.append(" "); lastWasSpace = true }
                continue
            }
            if ch.isUppercase && !lastWasSpace {
                out.append(" ")
            }
            out.append(ch)
            lastWasSpace = false
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? raw : trimmed
    }

    // MARK: - Vision 新分类体系常用中文映射（键使用 taxKey 归一化）

    private static func buildTaxonomy() -> [String: String] {
        let pairs: [(String, String)] = [
            // 人物
            ("people", "人物"), ("person", "人物"), ("adult", "成年人"), ("child", "儿童"),
            ("baby", "婴儿"), ("infant", "婴儿"), ("teenager", "青少年"), ("teen", "青少年"),
            ("peopleadult", "人物"), ("peoplechild", "儿童"), ("peoplegroup", "人群"),
            ("peopleyoungadult", "年轻人"), ("peoplematureadult", "中年人"), ("peoplesenior", "老年人"),
            ("peoplebaby", "婴儿"), ("peopleteen", "青少年"), ("peopleteenager", "青少年"),
            ("face", "人脸"), ("humanface", "人脸"), ("body", "身体"), ("humanbody", "人体"),
            ("hand", "手"), ("head", "头部"), ("hair", "头发"), ("smile", "微笑"), ("portrait", "肖像"),
            // 服饰
            ("clothing", "服饰"), ("clothes", "服饰"), ("dress", "连衣裙"), ("shirt", "衬衫"),
            ("tshirt", "T恤"), ("pants", "裤子"), ("jeans", "牛仔裤"), ("shoe", "鞋"),
            ("shoes", "鞋"), ("footwear", "鞋类"), ("hat", "帽子"), ("cap", "帽子"),
            ("sunglasses", "太阳镜"), ("glasses", "眼镜"), ("eyewear", "眼镜"), ("watch", "手表"),
            ("bag", "包"), ("handbag", "手提包"), ("backpack", "背包"), ("jewelry", "首饰"), ("uniform", "制服"),
            // 自然
            ("plant", "植物"), ("plants", "植物"), ("flower", "花卉"), ("flowers", "花卉"),
            ("tree", "树木"), ("trees", "树木"), ("grass", "草地"), ("leaf", "树叶"), ("leaves", "树叶"),
            ("forest", "森林"), ("mountain", "山景"), ("mountains", "山景"), ("hill", "山丘"),
            ("rock", "岩石"), ("stone", "石头"), ("sand", "沙地"), ("beach", "海滩"), ("coast", "海岸"),
            ("sea", "海景"), ("ocean", "海洋"), ("water", "水面"), ("lake", "湖泊"), ("river", "河流"),
            ("waterfall", "瀑布"), ("sky", "天空"), ("cloud", "云"), ("clouds", "云"),
            ("sunset", "日落"), ("sunrise", "日出"), ("snow", "雪景"), ("ice", "冰"),
            ("fire", "火"), ("smoke", "烟雾"), ("landscape", "风景"), ("naturalscene", "自然风光"),
            ("outdoor", "户外"), ("outdoors", "户外"), ("field", "田野"), ("garden", "花园"),
            ("park", "公园"), ("desert", "沙漠"), ("island", "岛屿"), ("cave", "洞穴"),
            ("underwater", "水下"), ("rainbow", "彩虹"), ("night", "夜景"), ("moon", "月亮"),
            ("sun", "太阳"), ("star", "星星"), ("stars", "星空"),
            // 动物
            ("animal", "动物"), ("animals", "动物"), ("animalkingdom", "动物"), ("dog", "狗"),
            ("puppy", "小狗"), ("cat", "猫"), ("kitten", "小猫"), ("bird", "鸟类"), ("fish", "鱼"),
            ("horse", "马"), ("cow", "牛"), ("sheep", "羊"), ("goat", "山羊"), ("pig", "猪"),
            ("chicken", "鸡"), ("duck", "鸭子"), ("rabbit", "兔子"), ("rodent", "啮齿动物"),
            ("insect", "昆虫"), ("butterfly", "蝴蝶"), ("bee", "蜜蜂"), ("spider", "蜘蛛"),
            ("snake", "蛇"), ("lizard", "蜥蜴"), ("turtle", "海龟"), ("frog", "青蛙"),
            ("wildlife", "野生动物"), ("pet", "宠物"),
            // 美食
            ("food", "美食"), ("foods", "美食"), ("meal", "餐食"), ("dish", "菜肴"),
            ("fruit", "水果"), ("fruits", "水果"), ("vegetable", "蔬菜"), ("vegetables", "蔬菜"),
            ("dessert", "甜点"), ("cake", "蛋糕"), ("bread", "面包"), ("pastry", "糕点"),
            ("bakedgoods", "烘焙食品"), ("beverage", "饮品"), ("drink", "饮品"), ("coffee", "咖啡"),
            ("tea", "茶"), ("wine", "葡萄酒"), ("beer", "啤酒"), ("juice", "果汁"),
            ("milk", "牛奶"), ("meat", "肉类"), ("seafood", "海鲜"), ("pizza", "披萨"),
            ("burger", "汉堡"), ("hamburger", "汉堡"), ("sandwich", "三明治"), ("salad", "沙拉"),
            ("soup", "汤"), ("rice", "米饭"), ("noodles", "面条"), ("sushi", "寿司"),
            ("snack", "零食"), ("candy", "糖果"), ("chocolate", "巧克力"), ("icecream", "冰淇淋"),
            ("breakfast", "早餐"), ("lunch", "午餐"), ("dinner", "晚餐"), ("restaurant", "餐厅"), ("kitchen", "厨房"),
            // 建筑与场所
            ("structure", "建筑结构"), ("structures", "建筑结构"), ("building", "建筑"), ("buildings", "建筑"),
            ("architecture", "建筑"), ("house", "房屋"), ("home", "住宅"), ("apartment", "公寓"),
            ("cottage", "小屋"), ("cabin", "木屋"), ("church", "教堂"), ("temple", "寺庙"),
            ("castle", "城堡"), ("palace", "宫殿"), ("tower", "塔"), ("skyscraper", "摩天大楼"),
            ("bridge", "桥梁"), ("fence", "栅栏"), ("wall", "墙"), ("door", "门"), ("window", "窗户"),
            ("stairs", "楼梯"), ("staircase", "楼梯"), ("roof", "屋顶"), ("ceiling", "天花板"), ("floor", "地板"),
            ("room", "房间"), ("interior", "室内"), ("indoor", "室内"), ("indoors", "室内"),
            ("bedroom", "卧室"), ("livingroom", "客厅"), ("bathroom", "浴室"), ("office", "办公室"),
            ("classroom", "教室"), ("library", "图书馆"), ("museum", "博物馆"), ("store", "商店"),
            ("shop", "商店"), ("market", "市场"), ("stadium", "体育场"), ("theater", "剧院"),
            ("hospital", "医院"), ("factory", "工厂"), ("warehouse", "仓库"), ("garage", "车库"),
            ("construction", "施工现场"), ("structuresign", "标识牌"), ("sign", "标牌"), ("signage", "标识"),
            // 物品与设备
            ("object", "物品"), ("objects", "物品"), ("vehicle", "交通工具"), ("vehicles", "车辆"),
            ("car", "汽车"), ("cars", "汽车"), ("truck", "卡车"), ("bus", "公交车"), ("van", "厢式车"),
            ("motorcycle", "摩托车"), ("bicycle", "自行车"), ("bike", "自行车"), ("boat", "船"),
            ("ship", "轮船"), ("airplane", "飞机"), ("aircraft", "飞行器"), ("train", "火车"),
            ("helicopter", "直升机"), ("vehiclecar", "汽车"), ("vehicletruck", "卡车"), ("vehiclebus", "公交车"),
            ("vehiclemotorcycle", "摩托车"), ("vehiclebicycle", "自行车"), ("vehicleboat", "船只"),
            ("vehicleaircraft", "飞机"), ("vehicletrain", "火车"), ("machine", "机器"), ("machinery", "机械"),
            ("tool", "工具"), ("tools", "工具"), ("device", "设备"), ("electronicdevice", "电子设备"),
            ("consumerelectronics", "消费电子"), ("computer", "电脑"), ("computers", "电脑"),
            ("computermonitor", "电脑显示器"), ("keyboard", "键盘"), ("computermouse", "鼠标"),
            ("laptop", "笔记本电脑"), ("computerlaptop", "笔记本电脑"), ("monitor", "显示器"),
            ("screen", "屏幕"), ("television", "电视"), ("tv", "电视"), ("phone", "手机"),
            ("smartphone", "智能手机"), ("cellularTelephone".lowercased(), "手机"), ("tablet", "平板电脑"),
            ("camera", "相机"), ("furniture", "家具"), ("chair", "椅子"), ("table", "桌子"),
            ("desk", "书桌"), ("sofa", "沙发"), ("couch", "沙发"), ("bed", "床"), ("lamp", "灯"),
            ("mirror", "镜子"), ("shelf", "架子"), ("cabinet", "柜子"), ("clock", "时钟"),
            ("book", "书"), ("books", "书籍"), ("paper", "纸张"), ("document", "文档"),
            ("documents", "文档"), ("documentchart", "图表文档"), ("chart", "图表"), ("diagram", "图表"),
            ("text", "文字"), ("poster", "海报"), ("painting", "绘画"), ("art", "艺术"),
            ("sculpture", "雕塑"), ("textile", "纺织品"), ("fabric", "织物"), ("cloth", "布料"),
            ("material", "材料"), ("wood", "木材"), ("woodprocessed", "木制品"), ("metal", "金属"),
            ("steel", "钢铁"), ("plastic", "塑料"), ("glass", "玻璃"), ("paperproduct", "纸制品"),
            ("cord", "线缆"), ("cable", "线缆"), ("wire", "电线"), ("rope", "绳索"), ("chain", "链条"),
            ("ball", "球"), ("toy", "玩具"), ("game", "游戏"), ("sport", "运动"), ("sports", "运动"),
            ("ballgame", "球类运动"), ("music", "音乐"), ("instrument", "乐器"), ("guitar", "吉他"),
            ("piano", "钢琴"), ("drum", "鼓"), ("stage", "舞台"), ("performance", "表演"), ("dance", "舞蹈"),
            ("wedding", "婚礼"), ("party", "聚会"), ("festival", "节日"), ("fireworks", "烟花"),
            ("traffic", "交通"), ("street", "街道"), ("road", "道路"), ("city", "城市"),
            ("cityscape", "城市景观"), ("town", "城镇"), ("village", "村庄"), ("square", "广场"),
        ]
        var map: [String: String] = [:]
        map.reserveCapacity(pairs.count)
        for (k, v) in pairs { map[Self.taxKey(k)] = v }
        return map
    }
}
