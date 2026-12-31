import SwiftUI
import AppKit

/// 分镜镜头编辑面板：编辑画面描述、景别、运镜、时长与旁白，也可按素材当前识别结果重新生成。
struct StoryboardEditView: View {
    @EnvironmentObject var vm: AppViewModel
    let shot: StoryboardShot
    let onSave: (StoryboardShot) -> Void
    let onDelete: (UUID) -> Void
    let onClose: () -> Void

    @State private var draft: StoryboardShot
    @State private var durationText: String
    @State private var startText: String
    @State private var validationMessage: String?

    init(shot: StoryboardShot,
         onSave: @escaping (StoryboardShot) -> Void,
         onDelete: @escaping (UUID) -> Void,
         onClose: @escaping () -> Void) {
        self.shot = shot
        self.onSave = onSave
        self.onDelete = onDelete
        self.onClose = onClose
        _draft = State(initialValue: shot)
        _startText = State(initialValue:String(shot.sourceStart ?? 0))
        _durationText = State(initialValue: String(format: "%.2f", shot.duration))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    assetSection
                    descriptionSection
                    paramsSection
                    narrationSection
                }
                .padding(20)
            }
            Rectangle().fill(T.separator).frame(height: 1)
            footer
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 8) {
            Text("编辑镜头 · 第 \(shotNumber) 镜").font(.system(size: 15).bold()).foregroundColor(T.text)
            if let message = validationMessage {
                Text(message).font(.system(size: 11)).foregroundColor(T.red).lineLimit(1)
            }
            Spacer()
            TBButton(title: "按素材重新生成", icon: "arrow.clockwise", fallback: "↻", style: .quiet) {
                regenerateFromAsset()
            }
            TBButton(title: "删除镜头", style: .quiet) { onDelete(draft.id) }
            TBButton(title: "取消", style: .secondary) { onClose() }
            TBButton(title: "保存", icon: "checkmark", fallback: "✓", style: .blue) { save() }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }

    private var shotNumber: Int {
        (vm.storyboard.firstIndex(where: { $0.id == shot.id }) ?? 0) + 1
    }

    // MARK: - 关联素材

    private var assetSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeaderView(title: "关联素材", subtitle: "分镜镜头对应的素材；画面描述、景别、运镜来自 AI 识别与分类结果。")
            HStack(spacing: 12) {
                ThumbnailView(url: draft.url, kind: draft.assetKindValue, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(draft.assetName)
                        .font(.system(size: 13).bold())
                        .foregroundColor(T.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(draft.assetPath)
                        .font(.system(size: 10))
                        .foregroundColor(T.sub)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 6) {
                        if !draft.category.isEmpty {
                            BadgeView(text: draft.category, color: T.blue)
                        }
                        BadgeView(text: "来源：\(draft.sourceDisplayName)",
                                  color: draft.source == "vlm" ? T.accent : (draft.source == "manual" ? T.orange : T.sub))
                        if !draft.assetExists {
                            BadgeView(text: "素材文件缺失", color: T.orange)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - 画面描述

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionHeaderView(title: "画面描述", subtitle: "这个镜头在讲什么，供剪辑师与协作者快速理解画面内容。")
                Spacer()
                Text("\(draft.description.count)/400").font(.system(size: 10)).foregroundColor(T.faint)
            }
            TextAreaView(text: $draft.description, maxLength: 400)
                .frame(height: 84)
                .background(RoundedRectangle(cornerRadius: 6).fill(T.fieldBG))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(T.separator.opacity(0.7), lineWidth: 0.6))
        }
    }

    // MARK: - 景别 / 运镜 / 时长

    private var paramsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if draft.assetKind == "video" {
                    Picker("旋转", selection:Binding(get:{ draft.rotationDegrees ?? -1 }, set:{ draft.rotationDegrees = $0 == -1 ? nil : $0 })) {
                        Text("自动").tag(-1)
                        ForEach([0,90,180,270], id: \.self) { n in Text("\(n)°").tag(n) }
                    }.frame(width:130)
                    Text("源入点（秒）")
                    TextField("0", text:$startText).frame(width:84)
                }
                Toggle("锁定区间与位置", isOn:Binding(get:{ draft.locked == true }, set:{ draft.locked = $0 }))
                Text("按 25 fps 对齐").foregroundColor(T.sub)
            }
            if let audio = draft.audioPath {
                Text((draft.productionGain == nil ? "同步原声 · " : "现场环境声 · ") + (audio as NSString).lastPathComponent + " · 修改入点会同步移动声音")
                    .font(.system(size:11)).foregroundColor(T.sub)
            }
            SectionHeaderView(title: "镜头参数", subtitle: "景别、运镜与时长共同决定这个镜头的剪辑节奏。")
            HStack(alignment: .top, spacing: 16) {
                pickerCell("景别", selection: $draft.shotSize, options: ShotMetadataService.shotSizes)
                pickerCell("运镜", selection: $draft.cameraMovement, options: ShotMetadataService.cameraMovements)
                VStack(alignment: .leading, spacing: 4) {
                    Text("时长（秒）").font(.system(size: 11)).foregroundColor(T.sub)
                    TextField("例如 3.0", text: $durationText)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .font(.system(size: 12))
                        .frame(width: 100)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func pickerCell(_ title: String, selection: Binding<String>, options: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundColor(T.sub)
            Picker(title, selection: selection) {
                ForEach(options, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 旁白

    private var narrationSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionHeaderView(title: "旁白（可选）", subtitle: "对应源软件台本中的旁白文案；可留空，导出分镜表时一并包含。")
                Spacer()
                Text("\(draft.narration.count)/200").font(.system(size: 10)).foregroundColor(T.faint)
            }
            TextAreaView(text: $draft.narration, maxLength: 200)
                .frame(height: 56)
                .background(RoundedRectangle(cornerRadius: 6).fill(T.fieldBG))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(T.separator.opacity(0.7), lineWidth: 0.6))
        }
    }

    // MARK: - 底部

    private var footer: some View {
        Text("保存后立即写入分镜表并自动持久化；「按素材重新生成」会重新采用该素材当前的识别结果（保留已填写的旁白）。")
            .font(.system(size: 11)).foregroundColor(T.sub).lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(T.panelBG)
    }

    // MARK: - 操作

    private func regenerateFromAsset() {
        guard let asset = vm.assets.first(where: { $0.url.path == draft.assetPath }) else {
            validationMessage = "当前素材列表中找不到该素材，请重新添加素材"
            return
        }
        guard let fresh = StoryboardService.makeShot(from: asset) else {
            validationMessage = "该素材尚未完成识别 / 分类"
            return
        }
        var next = fresh
        next.id = draft.id
        next.audioPath = draft.audioPath
        next.audioOffsetFrames = draft.audioOffsetFrames
        next.audioRemainder16k = draft.audioRemainder16k
        next.productionGain = draft.productionGain
        next.locked = draft.locked
        next.rotationDegrees = draft.rotationDegrees
        next.role = draft.role
        next.narration = draft.narration
        draft = next
        durationText = String(format: "%.2f", next.duration)
        validationMessage = nil
    }

    private func save() {
        let trimmed = durationText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(trimmed), value >= 0.04 else {
            validationMessage = "请输入有效的时长（秒，至少 0.04）"
            return
        }
        guard value <= 3600 else {
            validationMessage = "时长过大（上限 3600 秒）"
            return
        }
        var updated = draft
        guard let start = Double(startText), (0...86400).contains(start) else { validationMessage = "入点须在 0 到 86400 秒内"; return }
        updated.sourceStart = (start * 25).rounded() / 25
        updated.duration = (value * 25).rounded() / 25
        updated.description = updated.description.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.narration = updated.narration.trimmingCharacters(in: .whitespacesAndNewlines)
        validationMessage = nil
        onSave(updated)
    }
}
