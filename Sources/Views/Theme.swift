import SwiftUI
import AppKit

/// 统一配色与尺寸（全部使用 10.15 可用的 API）
enum T {
    static let windowBG = Color(red:0.102,green:0.106,blue:0.12)
    static let panelBG = Color(red:0.145,green:0.149,blue:0.166)
    static let rowHover = Color(red:0.145,green:0.149,blue:0.166)
    static let text = Color(NSColor.labelColor)
    static let sub = Color(NSColor.secondaryLabelColor)
    static let faint = Color(NSColor.tertiaryLabelColor)
    static let separator = Color(NSColor.separatorColor)
    static let accent = Color(red:0.39,green:0.76,blue:1.0)
    static let blue = Color(NSColor.systemBlue)
    static let green = Color(NSColor.systemGreen)
    static let orange = Color(NSColor.systemOrange)
    static let red = Color(NSColor.systemRed)
    static let fieldBG = Color(NSColor.textBackgroundColor)
    static let fill = Color(NSColor.quaternaryLabelColor)
    static let previewBG = Color(NSColor.underPageBackgroundColor)
    static let mono = Font.custom("Menlo", size: 12)
}

/// SF Symbols 仅在 macOS 11+ 可用；10.15 退化为文字/符号字符
struct IconView: View {
    let systemName: String
    var fallback: String = "•"
    var size: CGFloat = 13
    var color: Color? = nil

    var body: some View {
        Group {
            if #available(macOS 11.0, *) {
                Image(systemName: systemName).font(.system(size: size))
            } else {
                Text(fallback).font(.system(size: size))
            }
        }
        .foregroundColor(color)
        .frame(width: size + 6, height: size + 6)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var fill: Color = T.accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12).bold())
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(fill.opacity(configuration.isPressed ? 0.80 : 1)))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.hover)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(T.fill.opacity(configuration.isPressed ? 0.24 : 0.12)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(T.separator.opacity(0.7), lineWidth: 0.6))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.hover)
    }
}

struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(configuration.isPressed ? T.fill.opacity(0.2) : Color.clear))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(Motion.hover)
    }
}

/// 通用按钮：图标 + 文案，样式统一
struct TBButton: View {
    let title: String
    var icon: String? = nil
    var fallback: String = "•"
    var style: Style = .secondary
    var disabled: Bool = false
    let action: () -> Void

    enum Style { case secondary, primary, blue, danger, quiet }

    @ViewBuilder
    var body: some View {
        switch style {
        case .primary: base.buttonStyle(PrimaryButtonStyle(fill: T.accent))
        case .blue: base.buttonStyle(PrimaryButtonStyle(fill: T.blue))
        case .danger: base.buttonStyle(PrimaryButtonStyle(fill: T.red))
        case .secondary: base.buttonStyle(SecondaryButtonStyle())
        case .quiet: base.buttonStyle(QuietButtonStyle())
        }
    }

    private var fg: Color {
        switch style {
        case .primary, .blue, .danger: return .white
        case .quiet: return T.accent
        case .secondary: return T.text
        }
    }

    private var base: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon = icon {
                    IconView(systemName: icon, fallback: fallback, size: 11, color: fg)
                }
                Text(title).font(.system(size: 12)).foregroundColor(fg).lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .disabled(disabled)
        .opacity(disabled ? 0.42 : 1)
    }
}

struct ProgressBarView: View {
    var value: Double
    var height: CGFloat = 5
    var color: Color = T.accent

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: height / 2).fill(T.fill.opacity(0.35))
                RoundedRectangle(cornerRadius: height / 2).fill(color)
                    .frame(width: max(0, min(1, value)) * geo.size.width)
                    .animation(Motion.progress)
            }
        }
        .frame(height: height)
    }
}

struct BadgeView: View {
    let text: String
    var color: Color = T.sub

    var body: some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundColor(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.13)))
            .lineLimit(1)
    }
}

struct SectionHeaderView: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13).bold()).foregroundColor(T.text)
            if let subtitle = subtitle {
                Text(subtitle).font(.system(size: 11)).foregroundColor(T.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ModalCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(T.windowBG)
            .cornerRadius(12)
            .shadow(color: Color.black.opacity(0.28), radius: 26, x: 0, y: 12)
    }
}

struct AppLogoView: View {
    var size: CGFloat = 30

    var body: some View {
        if let logo = AppLogoView.logo {
            Image(nsImage: logo)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.22)
                .fill(T.accent)
                .frame(width: size, height: size)
        }
    }

    static let logo: NSImage? = {
        if let url = Bundle.main.url(forResource: "Studio", withExtension: "icns") {
            return NSImage(contentsOf: url)
        }
        return NSApplication.shared.applicationIconImage
    }()
}

/// NSTextView 封装（macOS 10.15 没有 SwiftUI TextEditor）
struct TextAreaView: NSViewRepresentable {
    @Binding var text: String
    var maxLength: Int? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor.textBackgroundColor
        scroll.autohidesScrollers = true

        let tv = NSTextView()
        tv.font = NSFont.systemFont(ofSize: 12)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.delegate = context.coordinator
        tv.textContainerInset = NSSize(width: 5, height: 6)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.string = text
        scroll.documentView = tv
        context.coordinator.textView = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = context.coordinator.textView else { return }
        if tv.string != text {
            tv.string = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let parent: TextAreaView
        weak var textView: NSTextView?

        init(_ parent: TextAreaView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            var value = tv.string
            if let maxLength = parent.maxLength, value.count > maxLength {
                value = String(value.prefix(maxLength))
                tv.string = value
            }
            if parent.text != value {
                parent.text = value
            }
        }
    }
}
