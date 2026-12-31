import SwiftUI
import AppKit

/// 统一动效参数：参考 iOS 的弹簧与缓动节奏，保证全局手感一致，并全部使用 macOS 10.15 可用的 API。
enum Motion {
    /// 页面 / 分栏切换：平滑缓动，略带方向感
    static let page = Animation.easeInOut(duration: 0.24)
    /// 弹窗出现：带轻微回弹的弹簧
    static let modalIn = Animation.spring(response: 0.36, dampingFraction: 0.84)
    /// 弹窗消失：更快更干脆
    static let modalOut = Animation.easeIn(duration: 0.18)
    /// 列表增删、排序
    static let list = Animation.spring(response: 0.32, dampingFraction: 0.86)
    /// 悬浮 / 高亮 / 颜色过渡等微交互
    static let hover = Animation.easeOut(duration: 0.14)
    /// 选中态滑块（侧边栏 / 分段控件）
    static let pill = Animation.spring(response: 0.30, dampingFraction: 0.82)
    /// Toast 弹出：轻微过冲，iOS 风格
    static let toastIn = Animation.spring(response: 0.38, dampingFraction: 0.74)
    static let toastOut = Animation.easeIn(duration: 0.18)
    /// 进度条平滑推进
    static let progress = Animation.easeOut(duration: 0.25)
}

/// 列表行 / 卡片悬浮高亮：背景透明度平滑过渡
struct HoverHighlight: ViewModifier {
    var cornerRadius: CGFloat = 0
    var opacity: Double = 0.55
    var inset: CGFloat = 0
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(hovered ? T.rowHover.opacity(opacity) : Color.clear)
                    .padding(.horizontal, inset)
            )
            .onHover { hovered = $0 }
            .animation(Motion.hover)
    }
}

extension View {
    /// 统一的悬浮高亮效果（iOS 列表按压 / 悬浮反馈）
    func hoverHighlight(cornerRadius: CGFloat = 0, opacity: Double = 0.55, inset: CGFloat = 0) -> some View {
        modifier(HoverHighlight(cornerRadius: cornerRadius, opacity: opacity, inset: inset))
    }
}

/// 分段控件用：记录每个分段的 frame
struct SegmentFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// iOS 风格分段控件：选中块以弹簧动画滑动，替代系统 NSSegmentedControl 的硬切换。
struct MotionSegmentedControl: View {
    let items: [String]
    @Binding var selection: Int
    var onSelect: ((Int) -> Void)? = nil
    @State private var frames: [Int: CGRect] = [:]

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7)
                .fill(T.fill.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(T.separator.opacity(0.6), lineWidth: 0.6)
                )

            if let rect = frames[selection] {
                RoundedRectangle(cornerRadius: 6)
                    .fill(T.windowBG)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(T.separator.opacity(0.35), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(0.14), radius: 2, x: 0, y: 1)
                    .frame(width: max(0, rect.width - 4), height: max(0, rect.height - 4))
                    .offset(x: rect.minX + 2, y: rect.minY + 2)
                    .animation(Motion.pill)
                    .allowsHitTesting(false)
            }

            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { pair in
                    let idx = pair.offset
                    let active = selection == idx
                    Button {
                        guard selection != idx else { return }
                        withAnimation(Motion.page) { selection = idx }
                        onSelect?(idx)
                    } label: {
                        Text(pair.element)
                            .font(.system(size: 12, weight: active ? .semibold : .regular))
                            .foregroundColor(active ? T.text : T.sub)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainButtonStyle())
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: SegmentFrameKey.self,
                                value: [idx: geo.frame(in: .named("motionSegment"))]
                            )
                        }
                    )
                }
            }
            .animation(Motion.hover)
        }
        .coordinateSpace(name: "motionSegment")
        .onPreferenceChange(SegmentFrameKey.self) { frames = $0 }
        .frame(height: 28)
    }
}
