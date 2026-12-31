import Foundation

/// 命名模板：文件名模式（token 序列）+ 输出设置 + 自定义提示词
struct NamingTemplate: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var tokens: [Token] = [.date, .subject, .title]
    var separator: Separator = .underscore
    var dateFormat: DateFormatStyle = .ymdDash
    var locationFormat: LocationFormat = .district
    var outputLanguage: OutputLanguage = .chinese
    var organizeMode: OrganizeMode = .renameOnly
    var customPrompt: String = ""          // 自定义提示词（供本地模型生成命名字段）
    var renameUnrecognized: Bool = false   // 是否重命名未识别文件
    var project: String?
    var organization: String?
    var statusLabel: String?
    var customLabel: String?
    var renameRelated: Bool?
    var isBuiltIn: Bool = false

    enum Token: String, Codable, CaseIterable, Hashable {
        case date, subject, title, type, creator, identifier, location, status, sequence, custom, original, project, organization

        var displayName: String {
            switch self {
            case .date: return "日期"
            case .subject: return "主题"
            case .title: return "标题"
            case .type: return "类型"
            case .creator: return "作者"
            case .identifier: return "编号"
            case .location: return "地点"
            case .status: return "状态"
            case .sequence: return "序号"
            case .custom: return "自定义"
            case .original: return "源文件名"
            case .project: return "项目"
            case .organization: return "机构"
            }
        }

        var placeholder: String { "{\(rawValue)}" }
    }

    enum Separator: String, Codable, CaseIterable, Hashable {
        case underscore, hyphen, space, none
        var displayName: String {
            switch self {
            case .underscore: return "下划线 (_)"
            case .hyphen: return "连字符 (-)"
            case .space: return "空格 ( )"
            case .none: return "无分隔"
            }
        }
        var value: String {
            switch self {
            case .underscore: return "_"
            case .hyphen: return "-"
            case .space: return " "
            case .none: return ""
            }
        }
    }

    enum DateFormatStyle: String, Codable, CaseIterable, Hashable {
        case ymdDash, ymdCompact, ymdSlash, ymd
        var displayName: String {
            switch self {
            case .ymdDash: return "YYYY-MM-DD"
            case .ymdCompact: return "YYYYMMDD"
            case .ymdSlash: return "YYYY/MM/DD"
            case .ymd: return "YYYY年MM月DD日"
            }
        }
        var format: String {
            switch self {
            case .ymdDash: return "yyyy-MM-dd"
            case .ymdCompact: return "yyyyMMdd"
            case .ymdSlash: return "yyyy-MM-dd"   // 文件名不允许 /，渲染时降级为连字符
            case .ymd: return "yyyy年MM月dd日"
            }
        }
    }

    enum LocationFormat: String, Codable, CaseIterable, Hashable {
        case district, city, full
        var displayName: String {
            switch self {
            case .district: return "区/县"
            case .city: return "城市"
            case .full: return "完整地址"
            }
        }
    }

    enum OutputLanguage: String, Codable, CaseIterable, Hashable {
        case chinese, english
        var displayName: String {
            switch self {
            case .chinese: return "中文"
            case .english: return "英文"
            }
        }
    }

    enum OrganizeMode: String, Codable, CaseIterable, Hashable {
        case renameOnly, bySubject, byType, byCategory, byDate, byCreator, byProject, byOrganization
        var displayName: String {
            switch self {
            case .renameOnly: return "仅重命名"
            case .bySubject: return "按主题归档"
            case .byType: return "按媒体类型归档"
            case .byCategory: return "按内容分类归档"
            case .byDate: return "按年月归档"
            case .byCreator: return "按作者/设备归档"
            case .byProject: return "按项目归档"
            case .byOrganization: return "按机构归档"
            }
        }
        /// 整理到子目录时使用的分组键（中文输出时主题会翻译为中文）
        func groupKey(for result: AnalysisResult?, language: OutputLanguage) -> String? {
            switch self {
            case .renameOnly, .byProject, .byOrganization: return nil
            case .bySubject:
                guard let s = result?.subject, !s.isEmpty else { return nil }
                return language == .chinese ? ChineseLabelService.shared.chinese(for: s) : ChineseLabelService.shared.english(for: s)
            case .byType:
                return result?.mediaType
            case .byCategory:
                guard let c = result?.category, !c.isEmpty else { return result?.mediaType }
                return c
            case .byDate:
                guard let d = result?.date else { return nil }
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM"
                return f.string(from: d)
            case .byCreator:
                guard let c = result?.creator, !c.isEmpty else { return nil }
                return c
            }
        }
    }

    static let builtIn = NamingTemplate(
        name: "通用命名模板（默认）",
        tokens: [.date, .subject, .title, .type],
        isBuiltIn: true
    )
}

/// 模板编辑器的打开上下文：区分新建 / 编辑自定义 / 另存内置模板副本
struct TemplateEditorContext {
    var template: NamingTemplate      // 编辑器内的工作副本
    var originalID: UUID?             // 要覆盖的自定义模板 ID（nil 表示新增）
    var isBuiltinTemplate: Bool       // 是否来自内置模板（保存时另存为自定义模板）
    var isNew: Bool
    var canDelete: Bool

    var title: String {
        if isNew { return "新建命名模板" }
        if isBuiltinTemplate { return "编辑命名模板（另存为自定义模板）" }
        return "编辑命名模板"
    }
}
