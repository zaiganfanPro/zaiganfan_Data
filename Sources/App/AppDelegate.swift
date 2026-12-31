import AppKit
import SwiftUI

/// 应用代理：创建主窗口（NSHostingView + SwiftUI）、菜单栏，兼容 macOS 10.15.7 ~ 最新 macOS 27。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?

    /// 允许从 main.swift 顶层（非隔离上下文）创建；代理方法均在主线程由 AppKit 调用
    nonisolated override init() {
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        buildMenu()
        let vm = AppViewModel.shared
        let root = MainView().environmentObject(vm)
        let host = NSHostingView(rootView: root)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "镜序 Studio"
        window.minSize = NSSize(width: 1180, height: 700)
        StudioWindow.shared.window=window;window.delegate=StudioWindow.shared
        window.contentView = host
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("RenamePro.MainWindow")
        window.makeKeyAndOrderFront(nil)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
        vm.bootstrap()
        if let folder=ProcessInfo.processInfo.environment["JINGXU_ROUGH_INPUT"] {
            vm.dramaMode=true
            vm.selectSection(.selection)
            vm.importURLs([URL(fileURLWithPath:folder)],autoAnalyze:false)
        }
        if let idx=CommandLine.arguments.firstIndex(of:"--workspace"),idx+1<CommandLine.arguments.count {
            StudioWindow.shared.show(URL(fileURLWithPath:CommandLine.arguments[idx+1]))
        }
    }

    func application(_ sender:NSApplication,openFiles filenames:[String]) {
        if let file=filenames.first,file.lowercased().hasSuffix(".jingxulibrary"){
            DispatchQueue.main.async {StudioWindow.shared.show(URL(fileURLWithPath:file))}
            sender.reply(toOpenOrPrint:.success);return
        }
        guard let path=filenames.first, path.lowercased().hasSuffix(".jingxu") else {sender.reply(toOpenOrPrint:.failure);return}
        DispatchQueue.main.async {
            AppViewModel.shared.openCut(URL(fileURLWithPath:path))
            sender.reply(toOpenOrPrint:.success)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        VLMCaptionService.shared.shutdown()
    }

    // MARK: - 菜单

    private func buildMenu() {
        let mainMenu = NSMenu()
        let appName = "镜序 Studio"

        // 应用菜单
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu(title: appName)
        appMenu.addItem(withTitle: "关于 \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏 \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // 编辑菜单（保证文本框可撤销/复制/粘贴）
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        // 窗口菜单
        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
