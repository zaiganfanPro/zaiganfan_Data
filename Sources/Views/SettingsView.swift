import SwiftUI
import AppKit

/// 设置：隐私说明、模型修复/重置、撤销与日志路径、关于信息。
struct SettingsView: View {
    @EnvironmentObject var vm: AppViewModel
    @ObservedObject private var manager = ModelManager.shared
    @ObservedObject private var vlm = VLMCaptionService.shared
    let onClose: () -> Void
    @State private var message: String?

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(T.separator).frame(height: 1)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    privacySection
                    modelSection
                    undoSection
                    aboutSection
                    if let message = message {
                        Text(message).font(.system(size: 11)).foregroundColor(T.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(18)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            IconView(systemName: "gear", fallback: "⚙", size: 14, color: T.accent)
            Text("设置").font(.system(size: 15).bold()).foregroundColor(T.text)
            Spacer()
            TBButton(title: "完成", style: .secondary) { onClose() }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(T.panelBG)
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeaderView(title: "本地处理与隐私")
            infoRow("lock.fill", "🔒", "所有素材识别、命名与重命名都在本机完成，素材不会上传到任何服务器。")
            infoRow("wifi.slash", "⊘", "仅在模型管理页点击「下载 / 检查更新」或触发可选大模型时才会访问网络或本地运行时。")
            infoRow("photo", "▣", "缩略图与预览在本机异步生成并缓存，GPS 坐标仅保留两位小数。")
        }
    }

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeaderView(title: "模型", subtitle: "遇到识别异常时，可一键恢复为随应用打包的内置模型。")
            HStack(spacing: 8) {
                TBButton(title: "重置为内置模型", icon: "arrow.clockwise", fallback: "↻", style: .secondary) {
                    Task {
                        await manager.resetToDefault()
                        message = manager.lastError == nil ? "已恢复为内置 MobileNetV2 模型" : (manager.lastError ?? "")
                    }
                }
                Text("内置模型当前：\(manager.activeModelDisplayName)").font(.system(size: 11)).foregroundColor(T.sub)
                Spacer(minLength: 4)
                Text("生效中：\(vm.activeModelDisplayName)").font(.system(size: 11)).foregroundColor(T.sub).lineLimit(1)
                Spacer()
            }
            Text("模型目录：\(manager.modelsDirectory.path)")
                .font(.system(size: 10)).foregroundColor(T.faint).lineLimit(2)
        }
    }

    private var undoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeaderView(title: "撤销与日志")
            HStack(spacing: 8) {
                TBButton(title: "撤销上一批重命名", icon: "arrow.uturn.backward", fallback: "↶", style: .secondary, disabled: !vm.canUndo) {
                    vm.undoLastRename()
                    message = "已尝试撤销上一批重命名"
                }
                Spacer()
            }
            Text("撤销日志：~/Library/Application Support/RenamePro/undo-log.json")
                .font(.system(size: 10)).foregroundColor(T.faint)
            Text("重命名日志：~/Library/Application Support/RenamePro/rename-log.json")
                .font(.system(size: 10)).foregroundColor(T.faint)
        }
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeaderView(title: "关于 镜序 Studio")
            Text("版本 2.9.0 · 通用二进制（Apple 芯片 + Intel）")
                .font(.system(size: 11)).foregroundColor(T.sub)
            Text("镜序 Studio 在本机分析与剪辑，短剧模式使用本机安装的模型与运行环境。")
                .font(.system(size: 11)).foregroundColor(T.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func infoRow(_ icon: String, _ fallback: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            IconView(systemName: icon, fallback: fallback, size: 11, color: T.sub)
            Text(text).font(.system(size: 11)).foregroundColor(T.sub)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
