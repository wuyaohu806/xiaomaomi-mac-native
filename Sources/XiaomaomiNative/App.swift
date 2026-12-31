import SwiftUI
import AppKit
import Darwin

// 小猫咪 Mac 原生版入口：SwiftUI 原生窗口 + 菜单栏图标
// 无 Python、无本地网页服务。--check 自检直接退出 0。
@main
struct XiaomaomiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var state = AppState()
    static var defaultWidth: CGFloat {
        let w: CGFloat = NSScreen.main?.visibleFrame.width ?? CGFloat(1280)
        return min(max(w * CGFloat(0.92), CGFloat(760)), CGFloat(1500))
    }
    static var defaultHeight: CGFloat {
        let h: CGFloat = NSScreen.main?.visibleFrame.height ?? CGFloat(800)
        return min(max(h * CGFloat(0.92), CGFloat(520)), CGFloat(1000))
    }

    init() {
        if CommandLine.arguments.contains("--check") {
            print("xiaomaomi-native-ok")
            exit(0)
        }
        UserDefaults.standard.set(["zh-Hans"], forKey: "AppleLanguages")
    }

    var body: some Scene {
        WindowGroup("小猫咪") {
            ContentView()
                .environmentObject(state)
        }
        .windowResizability(.contentMinSize)
        // v1.11：默认窗口按屏幕可见区域约 92% 自动适应，不再固定 1180×820 超出小屏幕
        .defaultSize(width: Self.defaultWidth, height: Self.defaultHeight)
        MenuBarExtra("小猫咪", systemImage: "cat") {
            Button((state.running && (state.settings.tunOn || state.settings.sysProxyOn)) ? "🟢 运行中 — 打开主界面" : "🔴 未运行 — 打开主界面") {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first?.makeKeyAndOrderFront(nil)
            }
            Divider()
            Toggle("系统代理", isOn: Binding(
                get: { state.settings.sysProxyOn },
                set: { state.toggleSysProxy($0) }))
            Toggle("虚拟网卡", isOn: Binding(
                get: { state.settings.tunOn },
                set: { state.toggleTun($0) }))
            Divider()
            Button("更新订阅") { state.updateSubscription() }
            Button("退出小猫咪") { NSApp.terminate(nil) }
        }
    }
}

// 点窗口左上角红叉关闭最后一个窗口就退出，不用再去 Dock 右击退出。
// 之前只有 MenuBarExtra 常驻，关窗后 App 还活着，看起来像关不掉。
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = CatIcon.image // Dock 图标也用小猫，不用蓝色占位
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { sender.windows.first?.makeKeyAndOrderFront(nil) }
        return true
    }
}
