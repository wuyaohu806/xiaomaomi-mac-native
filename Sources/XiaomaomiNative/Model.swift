import Foundation
import SwiftUI
import AppKit
import ServiceManagement

// 小猫咪苹果原生版 v1.04（照确认效果图：独立框统一美化/大小一致/可删可调/显示设置恢复/三主题）
// 原生 SwiftUI，不用 Python、不开本地网页。数据目录与 v0.92 共用，
// 配置/订阅/常驻服务状态文件同名，两个版本可互换使用同一份配置。
let APP_VERSION = "1.26"
// v1.15: 原版独立仓库（不再指 App 版 xiaomaomi-mac），仓库地址按钮直达下载页
let REPO_URL = "https://github.com/wuyaohu806/xiaomaomi-mac-native/releases"

// 与 Mac 版共用同一份 settings.json（同键名），拖动顺序 ui_layout 一并保存，
// 两个版本互换打开排版/配置不丢。保存时合并写回，不清 Mac 版其他字段。
struct UILayout: Codable, Equatable {
    var menu_order: [String] = ["status","proxy","sub","conn","log","settings"]
    var top_update_order: [String] = ["sub","rules","app","core"]
    var hidden_modules: [String] = []
    var module_sizes: [String:[Double]] = [:]
    var module_order: [String:[String]] = [
        "status":["updates","status","sysproxy","tun","runmode","rulesource","speed","plan","traffic","quick"],
        "sub":["profiles","import","add"],
        "settings":["set-common","set-helper","set-tun","set-theme","set-update","set-dns","set-clear"]]
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        menu_order = (try? c.decode([String].self, forKey: .menu_order)) ?? menu_order
        top_update_order = (try? c.decode([String].self, forKey: .top_update_order)) ?? top_update_order
        hidden_modules = (try? c.decode([String].self, forKey: .hidden_modules)) ?? hidden_modules
        module_sizes = (try? c.decode([String:[Double]].self, forKey: .module_sizes)) ?? module_sizes
        module_order = (try? c.decode([String:[String]].self, forKey: .module_order)) ?? module_order
    }
}
struct Settings: Codable {
    var startup: String = ""
    var subscriptionURL: String = ""   // sub_url
    var mixedPort: Int = 7890          // mixed_port
    var panelPort: Int = 9091          // panel_port
    var secret: String = ""            // panel_secret
    var allowLan: Bool = false         // allow_lan（Mac 版默认关）
    var runMode: String = "rule"       // run_mode
    var logLevel: String = "warning"
    var tunStack: String = "mixed"     // tun_stack
    var sysProxyOn: Bool = false       // sysproxy_on
    var tunOn: Bool = false            // tun_enabled
    var autoStart: Bool = false        // autostart
    var theme: String = "pink"
    var ruleSource: String = "software" // rule_source
    var autoUpdate: Bool = false
    var trafficShow: Bool = true
    var tunDevice: String = ""
    var tunAutoRoute: Bool = true
    var tunStrictRoute: Bool = false
    var tunAutoDetect: Bool = true
    var tunHijack: String = "any:53"
    var tunMtu: Int = 1500
    var tunExclude: String = ""
    var dnsOverride: Bool = true
    var dnsCn: String = "223.5.5.5, 119.29.29.29"
    var dnsForeign: String = "https://dns.google/dns-query, https://cloudflare-dns.com/dns-query"
    var dnsFakeIp: String = "198.18.0.0/16"
    var hiddenGroups: [String] = []
    var groupOrder: [String] = []
    var connColumns: [String] = ["host","source","group","node","rule","up","down","network","process"]
    var uiLayout = UILayout()
    enum CodingKeys: String, CodingKey {
        case startup, subscriptionURL="sub_url", mixedPort="mixed_port", panelPort="panel_port"
        case secret="panel_secret", allowLan="allow_lan", runMode="run_mode", logLevel="log_level"
        case tunStack="tun_stack", sysProxyOn="sysproxy_on", tunOn="tun_enabled", autoStart="autostart"
        case theme, ruleSource="rule_source", autoUpdate="auto_update", trafficShow="traffic_show"
        case tunDevice="tun_device", tunAutoRoute="tun_auto_route", tunStrictRoute="tun_strict_route"
        case tunAutoDetect="tun_auto_detect_interface", tunHijack="tun_dns_hijack", tunMtu="tun_mtu"
        case tunExclude="tun_exclude", dnsOverride="dns_override", dnsCn="dns_cn"
        case dnsForeign="dns_foreign", dnsFakeIp="dns_fake_ip_range"
        case hiddenGroups="hidden_groups", groupOrder="group_order", connColumns="conn_columns"
        case uiLayout="ui_layout"
    }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decode(T.self, forKey: k)) ?? def }
        startup=v(.startup,""); subscriptionURL=v(.subscriptionURL,""); mixedPort=v(.mixedPort,7890)
        panelPort=v(.panelPort,9091); secret=v(.secret,""); allowLan=v(.allowLan,false)
        runMode=v(.runMode,"rule"); logLevel=v(.logLevel,"warning"); tunStack=v(.tunStack,"mixed")
        sysProxyOn=v(.sysProxyOn,false); tunOn=v(.tunOn,false); autoStart=v(.autoStart,false)
        theme=(["pink","berry","slate"].contains(v(.theme,"pink")) ? v(.theme,"pink") : "pink"); ruleSource=v(.ruleSource,"software"); autoUpdate=v(.autoUpdate,false)
        trafficShow=v(.trafficShow,true); tunDevice=v(.tunDevice,""); tunAutoRoute=v(.tunAutoRoute,true)
        tunStrictRoute=v(.tunStrictRoute,false); tunAutoDetect=v(.tunAutoDetect,true)
        tunHijack=v(.tunHijack,"any:53"); tunMtu=v(.tunMtu,1500); tunExclude=v(.tunExclude,"")
        dnsOverride=v(.dnsOverride,true); dnsCn=v(.dnsCn,"223.5.5.5, 119.29.29.29")
        dnsForeign=v(.dnsForeign,"https://dns.google/dns-query, https://cloudflare-dns.com/dns-query")
        dnsFakeIp=v(.dnsFakeIp,"198.18.0.0/16"); hiddenGroups=v(.hiddenGroups,[])
        groupOrder=v(.groupOrder,[]); connColumns=v(.connColumns,connColumns); uiLayout=v(.uiLayout,UILayout())
    }
}

enum Page: String, CaseIterable, Identifiable {
    case status = "运行状态"
    case nodes = "节点面板"
    case files = "文件订阅"
    case connections = "连接管理"
    case logs = "运行日志"
    case advanced = "高级设置"
    var id: String { rawValue }
    var key: String {
        switch self {
        case .status: return "status"; case .nodes: return "proxy"; case .files: return "sub"
        case .connections: return "conn"; case .logs: return "log"; case .advanced: return "settings"
        }
    }
    static func fromKey(_ k: String) -> Page? { allCases.first { $0.key == k } }
}

struct ProxyGroup: Identifiable {
    var id: String { name }
    var name: String
    var now: String
    var all: [String]
}

struct ConnectionItem: Identifiable {
    var id: String
    var host: String
    var rule: String
    var chains: String
    var download: Int64
    var upload: Int64
    var source: String = ""
    var network: String = ""
    var process: String = ""
    var group: String = ""
    var node: String = ""
}
struct PlanInfo {
    var used: Int64 = 0; var total: Int64 = 0; var expire: Int64 = 0; var loaded = false
}

@MainActor
final class AppState: ObservableObject {
    @Published var page: Page = .status
    @Published var settings = Settings()
    @Published var running = false
    @Published var kernelVersion = "未启动"
    @Published var message = ""
    @Published var busy = false
    @Published var serviceText = "常驻服务：未知"
    @Published var groups: [ProxyGroup] = []
    @Published var connections: [ConnectionItem] = []
    @Published var logText = ""
    @Published var configFiles: [String] = []
    @Published var trafficUp: Int64 = 0
    @Published var trafficDown: Int64 = 0
    @Published var trafficTotalUp: Int64 = 0
    @Published var trafficTotalDown: Int64 = 0
    @Published var trafficHistory: [(up: Double, down: Double)] = []
    @Published var plan = PlanInfo()
    @Published var speedCn = "—"
    @Published var speedOut = "—"
    @Published var speedDetail = "" // v1.13 国外三站明细，照 App 版紫框
    @Published var speedTesting = 0 // 0 没测，1 国内，2 国外；测速中按钮变取消
    private var speedTask: Task<Void, Never>?
    private var speedGen = 0 // v1.15 测速代次：取消/新测后旧任务结果作废，不回写状态
    @Published var delays: [String:Int] = [:]
    @Published var expandedGroups: Set<String> = []
    @Published var openSettings: Set<String> = []
    private var lastTraffic: (t: Date, up: Int64, down: Int64)?

    let core = CoreManager()
    private var timer: Timer?

    private var started = false
    init() {
        // 首次打开闪退修复：初始化只读设置，不起定时器不发网络请求，
        // 等窗口出现后 start() 再做（App 还没启动完就跑这些会闪退）
        core.ensureDirs()
        settings = core.loadSettings()
        refreshFiles()
    }
    func start() {
        guard !started else { return }
        started = true
        refreshStatus()
        loadPlan()
        if settings.autoUpdate {
            Task { if let tip = await core.checkAppUpdateOnly() { message = tip } }
        }
        // 上次异常退出系统 DNS 还指 127.0.0.1、TUN 没跑时恢复，防全机断网
        Task { await core.cleanupStaleDns(settings: settings) }
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            // weak self 是可变捕获，不能直接在并发 Task 里引用（Swift 6 报错
            // "reference to captured var 'self' in concurrently-executing code"）。
            // 先转成强引用常量再进 Task。
            guard let self else { return }
            Task { @MainActor in self.refreshStatus() }
        }
    }

    func save() { core.saveSettings(settings) }
    func setAutoStart(_ on: Bool) {
        settings.autoStart = on
        save()
        do {
            if on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            message = on ? "✅ 开机启动已开" : "✅ 开机启动已关"
        } catch {
            settings.autoStart = !on
            save()
            message = "❌ 开机启动设置失败：\(error.localizedDescription)"
        }
    }

    func refreshFiles() {
        configFiles = core.listConfigFiles()
    }

    func refreshStatus() {
        // 只在变化时赋值：每 2 秒无条件改 @Published 会整页重绘，按钮/拖动卡
        let st = core.serviceStatusText()
        if serviceText != st { serviceText = st }
        Task {
            if let v = await core.controllerVersion() {
                if !running { running = true }
                if kernelVersion != v { kernelVersion = v }
                if let t = await core.traffic() {
                    let now = Date()
                    if let last = lastTraffic {
                        let dt = max(0.5, now.timeIntervalSince(last.t))
                        trafficUp = Int64(max(0.0, Double(t.0 - last.up) / dt))
                        trafficDown = Int64(max(0.0, Double(t.1 - last.down) / dt))
                    }
                    lastTraffic = (now, t.0, t.1)
                    if trafficTotalUp != t.0 { trafficTotalUp = t.0 }
                    if trafficTotalDown != t.1 { trafficTotalDown = t.1 }
                    trafficHistory.append((Double(trafficUp), Double(trafficDown)))
                    if trafficHistory.count > 60 { trafficHistory.removeFirst(trafficHistory.count - 60) }
                }
            } else {
                if running { running = false }
                if kernelVersion != "未启动" { kernelVersion = "未启动" }
            }
        }
    }

    private func run(_ label: String, _ work: @escaping @MainActor () async throws -> String) {
        if busy { return }
        busy = true
        message = label
        Task {
            do { message = try await work() }
            catch { message = "❌ " + error.localizedDescription }
            busy = false
            save()
            refreshStatus()
            refreshFiles()
            loadPlan() // 导入/切换/更新后用量跟着刷（10 分钟缓存不重复请求）
        }
    }

    // MARK: 核心开关（与 v0.92 同逻辑）
    func toggleSysProxy(_ on: Bool) {
        if busy { return }
        // v1.11：开关立即响应（旧版等全部 networksetup 在主线程串行跑完才动，卡 4-5 秒）；
        // 命令移到后台并行执行，失败回滚开关不假报
        settings.sysProxyOn = on
        run(on ? "正在开启系统代理…" : "正在关闭系统代理…") { [self] in
            do {
                if on {
                    if settings.tunOn { // 互斥：开系统代理先关虚拟网卡（重启内核、恢复系统 DNS）
                        try await core.hotTunSwitch(false, settings: settings)
                        settings.tunOn = false
                    }
                    try await core.ensureCoreRunning(settings: settings)
                    try await core.setSystemProxyAsync(on: true, port: core.effectiveProxyPort(settings: settings))
                    return "✅ 系统代理已开启"
                } else {
                    try await core.setSystemProxyAsync(on: false, port: core.effectiveProxyPort(settings: settings))
                    return "✅ 系统代理已关闭（内核常驻，不影响上网）"
                }
            } catch {
                settings.sysProxyOn = !on
                throw error
            }
        }
    }

    func toggleTun(_ on: Bool) {
        if busy { return }
        settings.tunOn = on // v1.11 开关立即响应，失败在 catch 回滚
        run(on ? "正在开启虚拟网卡…" : "正在关闭虚拟网卡…") { [self] in
            do {
                if on {
                    if settings.sysProxyOn {
                        try await core.setSystemProxyAsync(on: false, port: core.effectiveProxyPort(settings: settings))
                        settings.sysProxyOn = false
                    }
                    settings.tunOn = true
                    try core.generateRuntime(settings: settings)
                    try await core.ensureCoreRunning(settings: settings) // 没装服务时自动装（输一次密码）
                    try await core.hotTunSwitch(true, settings: settings) // 常驻重启内核+路由/DNS验证
                    return "✅ 虚拟网卡已开启（路由和 DNS 已接管，系统 DNS 已切到小猫咪）"
                } else {
                    if running { try await core.hotTunSwitch(false, settings: settings) }
                    settings.tunOn = false
                    try core.generateRuntime(settings: settings)
                    return "✅ 虚拟网卡已关闭，系统 DNS 已恢复"
                }
            } catch {
                settings.tunOn = !on // 验证不过回滚开关，不假报已开启
                throw error
            }
        }
    }

    func stopKernel() {
        run("正在停止内核…") { [self] in
            var note = ""
            do {
                try await core.setSystemProxyAsync(on: false, port: core.effectiveProxyPort(settings: settings))
                settings.sysProxyOn = false
            } catch { note = "（系统代理没关掉，请到系统设置关）" }
            settings.tunOn = false
            core.stopKernel()
            return "✅ 内核已停止，常驻服务仍在后台" + note
        }
    }

    // MARK: 四按钮
    func updateSubscription() {
        run("正在更新订阅…") { [self] in
            let name = try await core.downloadSubscription(url: settings.subscriptionURL)
            let prev = settings.startup
            settings.startup = name
            do {
                try core.generateRuntime(settings: settings)
                if running { try await core.reloadRuntime(settings: settings) }
            } catch { settings.startup = prev; throw error }
            loadPlan(force: true)
            return "✅ 订阅已更新：\(name)"
        }
    }
    func updateRules() {
        run("正在更新规则…") { [self] in
            if !running { throw CoreError.msg("请先启动小猫咪，再更新规则（内置规则不用更新也能用）") }
            try await core.reloadRuntime(settings: settings, force: true)
            return "✅ 规则已更新"
        }
    }
    func checkUpdate() {
        run("正在检查更新…") { [self] in try await core.performAppUpdate() }
    }
    func updateKernel() {
        run("正在更新内核…") { [self] in
            let v = try await core.downloadKernel()
            return "✅ 内核已更新：\(v)（重启内核后生效）"
        }
    }

    // 模式切换串行合并：连点只保留最后一次，逐个发 PATCH，
    // 不走 busy 锁（旧版 busy 时点击被吞、界面与内核不一致；
    // 内核没运行时 PATCH 等 6 秒超时，期间再点就卡住/闪退）。
    private var modePending: String?
    private var modeSending = false
    func setMode(_ mode: String) {
        guard ["rule", "direct", "global"].contains(mode) else { return }
        if settings.runMode == mode && !modeSending && modePending == nil { return }
        settings.runMode = mode
        save()
        if !running {
            message = "✅ 已切换模式（下次启动生效）"
            return
        }
        modePending = mode
        guard !modeSending else { return }
        modeSending = true
        Task { [weak self] in
            guard let self else { return }
            while let next = self.modePending {
                self.modePending = nil
                do {
                    try await self.core.patchConfigs(["mode": next], settings: self.settings)
                    if self.modePending == nil { self.message = "✅ 已切换模式" }
                } catch {
                    if self.modePending == nil {
                        self.message = "❌ 模式切换失败：\(error.localizedDescription)（已保存，下次启动生效）"
                    }
                }
            }
            self.modeSending = false
        }
    }

    func loadNodes() {
        Task {
            var gs = await core.proxyGroups(settings: settings)
            gs = gs.filter { !settings.hiddenGroups.contains($0.name) }
            let order = settings.groupOrder
            gs.sort {
                let a = order.firstIndex(of: $0.name) ?? Int.max
                let b = order.firstIndex(of: $1.name) ?? Int.max
                return a == b ? $0.name < $1.name : a < b
            }
            groups = gs
            if expandedGroups.isEmpty { expandedGroups = Set(gs.map { $0.name }) }
        }
    }
    func selectNode(group: String, node: String) {
        Task {
            _ = await core.selectProxy(group: group, node: node, settings: settings)
            loadNodes()
        }
    }
    func testGroup(_ group: String) {
        run("正在测速…") { [self] in
            let ms = await core.groupDelay(group: group, settings: settings)
            loadNodes()
            return ms.map { "✅ \(group) 延迟 \($0) ms" } ?? "⚠️ \(group) 测速超时，节点可能已失效"
        }
    }
    private var connLoadGen = 0
    func loadConnections() {
        connLoadGen += 1
        let gen = connLoadGen
        Task {
            let list = await core.connections(settings: settings)
            guard gen == connLoadGen else { return } // 旧请求晚回来不覆盖新结果
            var seen = Set<String>(); var out: [ConnectionItem] = []
            for c in list where !seen.contains(c.id) { seen.insert(c.id); out.append(c) }
            connections = out
        }
    }
    func closeConnection(_ id: String) {
        Task { await core.closeConnection(id, settings: settings); loadConnections() }
    }
    func loadLogs() { logText = core.tailLog() }
    func clearLogs() { core.clearLog(); loadLogs() }

    func importConfig(url: URL) { importConfigs(urls: [url]) }
    func importConfigs(urls: [URL]) {
        run("正在导入配置文件…") { [self] in
            var last = ""
            for url in urls { last = try core.importConfig(from: url) }
            let prev = settings.startup
            settings.startup = last
            do { try core.generateRuntime(settings: settings) }
            catch { settings.startup = prev; throw error }
            loadPlan(force: true) // 导入后强制刷新用量，不吃 10 分钟旧缓存
            return urls.count > 1
                ? "✅ 已导入 \(urls.count) 个配置，启动配置：\(last)"
                : "✅ 已导入并设为启动配置：\(last)"
        }
    }
    func useConfig(_ name: String) {
        let prev = settings.startup
        settings.startup = name
        run("正在切换配置…") { [self] in
            do {
                try core.generateRuntime(settings: settings)
                if running { try await core.reloadRuntime(settings: settings) }
            } catch { settings.startup = prev; throw error }
            loadPlan(force: true) // 切换配置后强制刷新用量，不吃旧缓存
            return "✅ 已设为启动配置：\(name)"
        }
    }
    func downloadConfig(_ name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let dst = panel.url {
            do {
                let tmpDst = dst.path + ".xiaomaomi-tmp"
                try? FileManager.default.removeItem(atPath: tmpDst)
                try FileManager.default.copyItem(atPath: core.filesDir + "/" + name, toPath: tmpDst)
                _ = try FileManager.default.replaceItemAt(dst, withItemAt: URL(fileURLWithPath: tmpDst))
                message = "✅ 已下载：\(name)"
            } catch { message = "❌ 下载失败：\(error.localizedDescription)" }
        }
    }
    func deleteConfig(_ name: String) {
        run("正在删除…") { [self] in
            try core.deleteConfig(name)
            if settings.startup == name { settings.startup = "" }
            return "✅ 已删除：\(name)"
        }
    }
    // MARK: 拖动排版保存（与 Mac 版 ui_layout 同格式）
    func saveLayout() { save() }
    func loadPlan(force: Bool = false) {
        Task { if let p = await core.planInfo(settings: settings, force: force) { plan = p } }
    }
    func speedTest(cn: Bool) {
        // v1.12 测速不占 busy 锁、可以取消：旧版走 run() 锁住整个界面，
        // 按钮被禁用，关不掉必须等测速完成。测速中再点就是取消，杀 curl 立即停。
        if speedTesting != 0 {
            // 只有正在测的那半按钮是取消；点另一半不误取消
            if speedTesting == (cn ? 1 : 2) { cancelSpeedTest() }
            return
        }
        speedTesting = cn ? 1 : 2
        // v1.21/v1.23：一点底下立刻出紫框显示正在测速（旧版等测完
        // 才出框，卡住时什么都看不到，Wu 照片实证），最多 10 秒
        speedDetail = cn ? "⏳ 正在测速…（国内多源并行，最多 10 秒）" : "⏳ 正在测速…（内核测当前节点延迟，失败重试一次，最多 10 秒）"
        message = cn ? "正在国内测速…（点取消可停）" : "正在国外测速…（点取消可停）"
        speedGen += 1
        let gen = speedGen
        let coreGen = core.beginSpeed()
        speedTask = Task { [self] in
            let outcome = await core.speedTest(cn: cn, settings: settings, gen: coreGen, running: running)
            // 旧任务（已取消或已开新一轮）结果作废，不回写、不清新一轮状态
            guard gen == speedGen, !Task.isCancelled else { return }
            // v1.18：国内 detail 也显示（旧版丢掉，只剩「超时」看不出原因）
            let head = outcome.ms.map { "\($0) ms" } ?? outcome.headline ?? "不通"
            if cn { speedCn = head } else { speedOut = head }
            speedDetail = outcome.detail
            // 照 App 版文案；紫框 15 秒后自动收起（App 版 hideSpeed）
            message = (outcome.ms != nil || outcome.headline?.contains("MB/s") == true)
                ? "✅ 测速完成，结果见下方" : "⚠️ 测速结果见下方"
            let hideGen = gen
            Task { [self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if hideGen == speedGen && speedTesting == 0 { speedDetail = "" }
            }
            speedTesting = 0
            speedTask = nil
        }
    }
    func cancelSpeedTest() {
        // v1.15 状态立即清：旧版要等测速任务返回才清 speedTesting，
        // curl 已关界面还一直显示测速中/取消。先清状态再杀进程，
        // 代次+1 让旧任务回来时作废。
        speedGen += 1
        speedTesting = 0
        message = "已取消测速"
        speedTask?.cancel()
        speedTask = nil
        core.cancelSpeed()
    }
    func speedAllGroups() {
        run("正在一键测速…") { [self] in
            let d = await core.allDelays(settings: settings)
            delays.merge(d) { _, new in new }
            loadNodes()
            let ok = d.values.filter { $0 > 0 }.count
            return ok > 0 ? "✅ 一键测速完成：\(ok)/\(d.count) 个节点有速度（已去重，只测节点加直连）"
                          : "❌ 一键测速全部失败：节点无响应"
        }
    }
    func closeAllConnections() {
        Task { await core.closeAllConnections(settings: settings); loadConnections() }
    }
    func clearData() {
        run("正在清除数据…") { [self] in
            // 先关系统代理再清，清完不留指向死端口的代理/DNS
            try? await core.setSystemProxyAsync(on: false, port: core.effectiveProxyPort(settings: settings))
            core.stopKernel()
            try core.clearData()
            settings = Settings()
            return "✅ 数据已清除，恢复打开空白，自己重新导入"
        }
    }
    func updateGeoData() {
        run("正在更新地理数据…") { [self] in
            if !running { throw CoreError.msg("请先启动小猫咪，再更新地理数据") }
            try await core.reloadRuntime(settings: settings, force: true)
            return "✅ 地理数据已更新"
        }
    }
    func installService() {
        run("正在安装 / 修复常驻服务…") { [self] in try await core.installService(settings: settings) }
    }
    func uninstallService() {
        run("正在卸载常驻服务…") { [self] in try core.uninstallService() }
    }
}
