import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

// v1.04 照确认效果图：节点隐藏整组/文件三框平均铺满/连接小框20条/日志铺满/高级七组平均铺满。
// 节点/分组徽标：照 Mac 版 badge() 同色板同地区字（哈希选色）
func badgeView(_ name: String) -> some View {
    let colors: [UInt] = [0xec4899,0x8b5cf6,0x06b6d4,0xf59e0b,0x22c55e,0xef4444,0x3b82f6,0x14b8a6]
    var h: UInt32 = 0
    for c in name.unicodeScalars { h = h &* 31 &+ c.value }
    let regions: [(String, String)] = [("香港","港"),("日本","日"),("美国","美"),("台湾","台"),("新加坡","新"),("韩国","韩"),("英国","英"),("德国","德"),("法国","法"),("加拿大","加"),("澳大利亚","澳"),("印度","印"),("俄罗斯","俄"),("荷兰","荷"),("油管","油"),("谷歌","谷"),("微软","微"),("苹果","苹"),("奈飞","奈"),("聊天","聊"),("游戏","游"),("支付","付"),("人工智能","智"),("自动","自"),("节点","节"),("直连","直")]
    var ch = String(name.trimmingCharacters(in: .whitespaces).prefix(1))
    if ch.isEmpty { ch = "?" }
    for (k,v) in regions where name.contains(k) { ch = v; break }
    return Text(ch).font(.system(size: 13, weight: .heavy)).foregroundColor(.white)
        .frame(width: 30, height: 30)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(hex: colors[Int(h % 8)])))
}
// MARK: 节点面板（四编号按钮、分组整宽默认展开可拖、节点铺开）
struct NodesPage: View {
    @EnvironmentObject var state: AppState
    @State private var selBtn = 1
    @State private var showCustom = false
    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    numButton(1, "一键测速") { state.speedAllGroups() }
                    numButton(2, "展开全部") { state.expandedGroups = Set(state.groups.map { $0.name }) }
                    numButton(3, "收起全部") { state.expandedGroups = [] }
                    numButton(4, "显示设置") { showCustom = true }
                }.disabled(state.busy)
                if state.groups.isEmpty {
                    card { Text("还没运行，开启系统代理或虚拟网卡后能选节点测速。").foregroundColor(T.sub) }
                }
                // 每组独立框统一美化、大小一致（展开后节点铺开），直接拖排序
                ReorderStack(ids: state.groups.map { $0.name },
                             order: state.settings.groupOrder, spacing: 12,
                             onOrderChanged: { state.settings.groupOrder = $0; state.saveLayout(); state.loadNodes() }) { name in
                    if let group = state.groups.first(where: { $0.name == name }) {
                        groupCard(group)
                    }
                }
            }.padding(.vertical, 20).padding(.horizontal, 22)
        }.onAppear { state.loadNodes() }
        .sheet(isPresented: $showCustom) { CustomGroupsSheet() }
    }
    private func numButton(_ n: Int, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button { selBtn = n; action() } label: {
            HStack(spacing: 8) {
                Text("\(n)").font(.system(size: 13, weight: .heavy))
                    .foregroundColor(selBtn == n ? T.purple : .white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(selBtn == n ? Color.white : T.purple))
                Text(title).font(.system(size: 15, weight: .semibold))
            }.frame(maxWidth: .infinity).padding(.vertical, 13).padding(.horizontal, 10)
        }.buttonStyle(.plain)
        .foregroundColor(selBtn == n ? .white : T.purple)
        .background(selBtn == n ? AnyShapeStyle(T.btnGrad) : AnyShapeStyle(T.soft))
        .overlay(Capsule().stroke(selBtn == n ? Color.clear : T.line, lineWidth: 1.5))
        .clipShape(Capsule())
    }
    private func groupHeader(_ group: ProxyGroup) -> some View {
        HStack(spacing: 10) {
                badgeView(group.name)
                Text(group.name).font(.system(size: 15, weight: .bold))
                Text(group.now.isEmpty ? "未选" : group.now).font(.system(size: 12, weight: .semibold)).foregroundColor(T.purple)
                    .padding(.vertical, 3).padding(.horizontal, 11)
                    .background(T.soft).clipShape(Capsule())
                Text("\(group.all.count) 个节点").font(.system(size: 13)).foregroundColor(T.sub)
                Spacer()
                Button("测速") { state.testGroup(group.name) }.buttonStyle(SoftButton()).disabled(state.busy)
                // 测速后面加隐藏：点隐藏整个组消失，顶部显示设置打钩保存恢复
                Button("隐藏") {
                    if !state.settings.hiddenGroups.contains(group.name) {
                        state.settings.hiddenGroups.append(group.name)
                    }
                    state.saveLayout(); state.loadNodes()
                }.font(.system(size: 14, weight: .semibold)).foregroundColor(Color(hex: 0xe11d48))
                    .padding(.vertical, 9).padding(.horizontal, 16)
                    .background(T.soft)
                    .overlay(Capsule().stroke(Color(hex: 0xe11d48).opacity(0.55), lineWidth: 1.5))
                    .clipShape(Capsule()).buttonStyle(.plain)
        }.contentShape(Rectangle())
        .onTapGesture {
            if state.expandedGroups.contains(group.name) { state.expandedGroups.remove(group.name) }
            else { state.expandedGroups.insert(group.name) }
        }
    }
    private func nodeButton(_ group: ProxyGroup, _ node: String) -> some View {
                Button { state.selectNode(group: group.name, node: node) } label: {
                    HStack(spacing: 9) {
                        badgeView(node)
                        Text(node).font(.system(size: 13.5, weight: node == group.now ? .bold : .regular))
                            .lineLimit(1)
                        Spacer()
                        if let ms = state.delays[node] {
                            Text("\(ms) ms").font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Color(hex: 0x9a93ad))
                        }
                    }.padding(.vertical, 11).padding(.horizontal, 13)
                }.buttonStyle(.plain)
                .foregroundColor(T.ink)
                .background(node == group.now ? T.selBg : T.cardBg)
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .stroke(node == group.now ? T.purple : T.line, lineWidth: node == group.now ? CGFloat(2) : CGFloat(1.5)))
                .cornerRadius(14)
    }
    private func groupCard(_ group: ProxyGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            groupHeader(group)
        if state.expandedGroups.contains(group.name) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 9)], spacing: 9) {
                    ForEach(group.all, id: \.self) { node in nodeButton(group, node) }
                }
            }
        }.padding(.vertical, 14).padding(.horizontal, 16)
        .background(T.cardBg).overlay(RoundedRectangle(cornerRadius: 22).stroke(T.purple.opacity(0.45), lineWidth: 1.5))
        .cornerRadius(22).shadow(color: T.purple.opacity(0.10), radius: 12, y: 4)
    }
}
struct CustomGroupsSheet: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    private var allNames: [String] {
        var seen = Set<String>(); var out: [String] = []
        for n in state.groups.map({ $0.name }) + state.settings.hiddenGroups where !seen.contains(n) {
            seen.insert(n); out.append(n)
        }
        return out
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("自定义显示分组").font(.system(size: 18, weight: .bold))
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(allNames, id: \.self) { name in
                        Toggle(name, isOn: Binding(
                            get: { !state.settings.hiddenGroups.contains(name) },
                            set: { on in
                                if on { state.settings.hiddenGroups.removeAll { $0 == name } }
                                else if !state.settings.hiddenGroups.contains(name) {
                                    state.settings.hiddenGroups.append(name)
                                }
                            })).toggleStyle(.checkbox)
                    }
                }
            }.frame(maxHeight: 360)
            HStack(spacing: 10) {
                Button("保存") { state.saveLayout(); state.loadNodes(); dismiss() }.buttonStyle(GradButton())
                Button("取消") { dismiss() }.buttonStyle(GrayButton())
            }
        }.padding(22).frame(width: 480)
        .background(T.cardBg).foregroundColor(T.ink)
        .preferredColorScheme(T.theme == "slate" ? .dark : .light)
    }
}

// MARK: 文件订阅（模块顺序 profiles/import/add，可拖）
struct FilesPage: View {
    @EnvironmentObject var state: AppState
    @State private var showImporter = false
    @State private var dropOver = false
    var body: some View {
        // 三个窗口平均分配整页、铺满屏幕，随窗口自动适配
        GeometryReader { geo in
            let boxH: CGFloat = max(CGFloat(170), (geo.size.height - CGFloat(72)) / CGFloat(3))
            ScrollView {
                ReorderStack(ids: ["profiles", "import", "add"],
                             order: state.settings.uiLayout.module_order["sub"] ?? [],
                             spacing: 16,
                             onOrderChanged: { state.settings.uiLayout.module_order["sub"] = $0; state.saveLayout() }) { id in
                    module(id).frame(height: boxH)
                }.padding(.vertical, 20).padding(.horizontal, 22)
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [UTType(filenameExtension: "yaml") ?? .data,
                                            UTType(filenameExtension: "yml") ?? .data, .plainText],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                state.importConfigs(urls: urls)
            }
        }
        .onAppear { state.refreshFiles() }
    }
    @ViewBuilder private func module(_ id: String) -> some View {
        switch id {
        case "profiles": profilesCard
        case "import": importCard
        default: addCard
        }
    }
    private var profilesCard: some View {
            card("配置文件", fill: true) {
                if state.configFiles.isEmpty { Text("还没有配置文件，在下面添加。").foregroundColor(T.sub) }
                ForEach(state.configFiles, id: \.self) { name in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(name.replacingOccurrences(of: ".yaml", with: "")
                                         .replacingOccurrences(of: ".yml", with: ""))
                                    .font(.system(size: 15, weight: .bold))
                                if name == state.settings.startup {
                                    Text("使用中").font(.system(size: 12, weight: .semibold)).foregroundColor(T.purple)
                                        .padding(.vertical, 3).padding(.horizontal, 11)
                                        .background(T.soft).clipShape(Capsule())
                                }
                            }
                            Text(name == "订阅.yaml" ? "订阅地址" : "本地文件")
                                .font(.system(size: 13)).foregroundColor(T.sub)
                        }
                        Spacer()
                        Button("设为启动") { state.useConfig(name) }.buttonStyle(SoftButton())
                        Button("更新") { state.updateSubscription() }.buttonStyle(SoftButton()).disabled(state.busy)
                        Button("下载") { state.downloadConfig(name) }.buttonStyle(SoftButton())
                        Button("删除") { state.deleteConfig(name) }
                            .font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                            .padding(.vertical, 9).padding(.horizontal, 16)
                            .background(Color(hex: 0xef4444)).clipShape(Capsule()).buttonStyle(.plain)
                    }
                    Divider().background(T.line)
                }
            }
    }
    private var importCard: some View {
            card("一键导入订阅地址", fill: true) {
                HStack(spacing: 12) {
                    RouterTextField(placeholder: "粘贴订阅地址", text: $state.settings.subscriptionURL)
                    Button("一键导入") { state.updateSubscription() }
                        .buttonStyle(GradButton()).frame(width: 170).disabled(state.busy)
                }
                Text("直接填写订阅地址即可导入，导入后生成配置文件，显示在上面配置文件列表里。")
                    .font(.system(size: 13)).foregroundColor(T.sub)
            }
    }
    private var addCard: some View {
            card("添加配置", fill: true) {
                HStack(spacing: 12) {
                Text("把配置文件拖到这里，或点右边选择文件")
                    .foregroundColor(dropOver ? T.purple : T.sub)
                    .frame(maxWidth: .infinity).padding(.vertical, 34).padding(.horizontal, 18)
                    .background(dropOver ? T.soft : T.selBg)
                    .overlay(RoundedRectangle(cornerRadius: 18)
                        .stroke(dropOver ? T.purple : T.line,
                                style: StrokeStyle(lineWidth: 2, dash: [6])))
                    .cornerRadius(18)
                    .onTapGesture { showImporter = true }
                    .onDrop(of: [.fileURL], isTargeted: $dropOver) { providers in
                        // 多个文件收集齐一次导入，逐个调会被 busy 锁吞掉后面的
                        let group = DispatchGroup()
                        final class UrlBox: @unchecked Sendable { var urls: [URL] = [] }
                        let box = UrlBox(); let lock = NSLock()
                        for p in providers {
                            group.enter()
                            _ = p.loadObject(ofClass: URL.self) { url, _ in
                                if let url = url { lock.lock(); box.urls.append(url); lock.unlock() }
                                group.leave()
                            }
                        }
                        group.notify(queue: .main) {
                            if !box.urls.isEmpty { state.importConfigs(urls: box.urls) }
                        }
                        return true
                    }
                // 选择文件挪到最后右边，与上面一键导入上下对齐、大小一样放在一起
                Button("选择文件") { showImporter = true }.buttonStyle(GradButton()).frame(width: 170)
                }
            }
    }
}

// MARK: 连接管理 v1.04：框做小一页约20条、字大、照第一页美化、断开叉保留、自动适配
struct ConnectionsPage: View {
    @EnvironmentObject var state: AppState
    @State private var search = ""
    @State private var showCols = false
    private var filtered: [ConnectionItem] {
        search.isEmpty ? state.connections
            : state.connections.filter {
                ($0.host + $0.node + $0.group).localizedCaseInsensitiveContains(search)
            }
    }
    private let colNames = ["host": "域名", "source": "来源", "group": "分组", "node": "节点",
                            "rule": "规则", "up": "上传", "down": "下载",
                            "network": "网络", "process": "进程"]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            card(fill: false) {
                HStack(spacing: 12) {
                    Text("连接管理").font(.system(size: 20, weight: .heavy))
                    Text("共 \(filtered.count) 条").font(.system(size: 14, weight: .semibold)).foregroundColor(T.purple)
                        .padding(.vertical, 5).padding(.horizontal, 14)
                        .background(T.soft).clipShape(Capsule())
                    RouterTextField(placeholder: "搜索域名 / 节点 / 分组", text: $search, height: 44)
                        .frame(minWidth: 140)
                    Button("显示设置") { showCols = true }.buttonStyle(GrayButton()).frame(width: 126)
                    Button("全部断开") { state.closeAllConnections() }.buttonStyle(GradButton()).frame(width: 126)
                }
            }
            if filtered.isEmpty {
                card(fill: true) {
                    VStack(spacing: 12) {
                        CatImage(size: 92).overlay(Circle().stroke(T.purple, lineWidth: 6))
                        Text(state.running ? "暂无连接" : "未运行，去运行状态启动后这里显示连接")
                            .font(.system(size: 15)).foregroundColor(T.sub)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(Array(filtered.enumerated()), id: \.offset) { _, conn in
                            row(conn)
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.padding(.vertical, 20).padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { state.loadConnections() }
        .sheet(isPresented: $showCols) {
            VStack(alignment: .leading, spacing: 10) {
                Text("自定义显示列").font(.system(size: 18, weight: .bold))
                ForEach(["host", "source", "group", "node", "rule", "up", "down", "network", "process"], id: \.self) { col in
                    Toggle(colNames[col] ?? col, isOn: Binding(
                        get: { state.settings.connColumns.contains(col) },
                        set: { on in
                            if on { if !state.settings.connColumns.contains(col) { state.settings.connColumns.append(col) } }
                            else if state.settings.connColumns.count > 1 {
                                state.settings.connColumns.removeAll { $0 == col }
                            }
                        })).toggleStyle(.checkbox)
                }
                HStack(spacing: 10) {
                    Button("保存") { state.saveLayout(); showCols = false }.buttonStyle(GradButton())
                    Button("取消") { showCols = false }.buttonStyle(GrayButton())
                }
            }.padding(22).frame(width: 420)
            .background(T.cardBg).foregroundColor(T.ink)
            .preferredColorScheme(T.theme == "slate" ? .dark : .light)
        }
    }
    private func row(_ conn: ConnectionItem) -> some View {
        HStack(spacing: 12) {
            Text(conn.host.isEmpty ? "(无域名)" : conn.host)
                .font(.system(size: 16, weight: .bold)).lineLimit(1)
                .frame(minWidth: 180, alignment: .leading)
            Text([conn.group, conn.node].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 14)).foregroundColor(T.sub).lineLimit(1)
            Spacer()
            speedBox("↑", formatBytes(conn.upload), Color(hex: 0xffb340))
            speedBox("↓", formatBytes(conn.download), Color(hex: 0x35b6ff))
            Button("×") { state.closeConnection(conn.id) }
                .font(.system(size: 15, weight: .bold)).foregroundColor(Color(hex: 0xe11d48))
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white))
                .shadow(color: Color.black.opacity(0.15), radius: 2, y: 1)
                .buttonStyle(.plain)
        }.padding(.vertical, 7).padding(.horizontal, 16)
        .background(T.cardBg)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(T.purple.opacity(0.45), lineWidth: 1.5))
        .cornerRadius(16)
    }
    private func speedBox(_ arrow: String, _ value: String, _ color: Color) -> some View {
        Text("\(arrow) \(value)").font(.system(size: 14, weight: .bold)).foregroundColor(color)
            .lineLimit(1).frame(width: 118)
            .padding(.vertical, 5)
            .background(T.card2).cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(color.opacity(0.5), lineWidth: 1.5))
    }
}

// MARK: 运行日志（搜索 + 三编号按钮照 Mac 版）
struct LogsPage: View {
    @EnvironmentObject var state: AppState
    @State private var search = ""
    @State private var auto = true
    private var shown: String {
        let text = state.logText.isEmpty ? "暂无日志" : state.logText
        if search.isEmpty { return text }
        return text.components(separatedBy: "\n")
            .filter { $0.localizedCaseInsensitiveContains(search) }.joined(separator: "\n")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            card(fill: true) {
                HStack(spacing: 10) {
                    Text("运行日志").font(.system(size: 16, weight: .bold))
                    Spacer()
                    RouterTextField(placeholder: "搜索日志", text: $search, height: 46).frame(width: 240)
                }
                HStack(spacing: 10) {
                    logButton(1, "自动刷新", sel: auto) { auto = true; state.loadLogs() }
                    logButton(2, "暂停刷新", sel: !auto) { auto = false }
                    logButton(3, "清空日志", sel: false) { state.clearLogs() }
                }
                ScrollView {
                    Text(shown)
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundColor(T.preText)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 16).padding(.horizontal, 18)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(T.preBg)
                .cornerRadius(18)
            }
        }.padding(.vertical, 20).padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { state.loadLogs() }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            if auto && state.page == .logs { state.loadLogs() }
        }
    }
    private func logButton(_ n: Int, _ title: String, sel: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("\(n)").font(.system(size: 13, weight: .heavy))
                    .foregroundColor(sel ? T.purple : .white).frame(width: 24, height: 24)
                    .background(Circle().fill(sel ? Color.white : T.purple))
                Text(title).font(.system(size: 15, weight: .semibold))
            }.frame(maxWidth: .infinity).padding(.vertical, 13).padding(.horizontal, 10)
        }.buttonStyle(.plain)
        .foregroundColor(sel ? .white : T.purple)
        .background(sel ? AnyShapeStyle(T.btnGrad) : AnyShapeStyle(T.soft))
        .overlay(Capsule().stroke(sel ? Color.clear : T.line, lineWidth: 1.5))
        .clipShape(Capsule())
    }
}

// MARK: 高级设置（七组默认收起、可拖排序，字段照 Mac 版一模一样）
struct AdvancedPage: View {
    @EnvironmentObject var state: AppState
    // v1.04 修编译失败：原 body 整页一个大表达式，swiftc type-check 超时
    // （ViewsPages.swift:417）。拆成小函数逐个推断，界面不变。
    // 九组：原七组 + 运行方式/规则来源（v1.04 从主页移到高级设置，美化一样、点开、拖动排序）
    private static let groupIds: [String] = ["set-common", "set-runmode", "set-rulesource",
                                              "set-helper", "set-tun", "set-theme",
                                              "set-update", "set-dns", "set-clear"]
    var body: some View { pageContent }
    private var pageContent: some View {
        // 九组平均铺满整个屏幕、尺寸相同、合起没展开、不可删不可调大小只可拖、自动适配
        GeometryReader { geo in
            settingsScroll(boxH: boxHeight(geo.size.height))
        }
    }
    private func boxHeight(_ h: CGFloat) -> CGFloat {
        // v1.08 自动适应：扣标题/间距后九组平均分，正好铺满不滚动不挤
        let avail: CGFloat = h - CGFloat(40 + 34 + 16 + 12 * 8)
        return max(CGFloat(46), avail / CGFloat(9))
    }
    // v1.09 修编译失败（ViewsPages.swift:452 branches mismatching
    // 'some View' / 'ScrollView<some View>'）：普通函数 if/else 两分支
    // 类型不同，必须 @ViewBuilder 才能返回不透明类型。已全面排查
    // 全部 some View 函数/变量：其余 if/else/switch 都在 body、
    // @ViewBuilder 函数或 VStack/Group 等 ViewBuilder 闭包内，无同类。
    @ViewBuilder private func settingsScroll(boxH: CGFloat) -> some View {
        // 全合起：不滚动，九组平均铺满；有展开：滚动，合起组保持高度不被挤
        if state.openSettings.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Text("高级设置").font(.system(size: 26, weight: .heavy)).foregroundColor(T.ink)
                settingsStack(boxH: boxH)
            }.padding(.vertical, 20).padding(.horizontal, 22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("高级设置").font(.system(size: 26, weight: .heavy)).foregroundColor(T.ink)
                    settingsStack(boxH: max(CGFloat(64), boxH))
                }.padding(.vertical, 20).padding(.horizontal, 22)
            }
        }
    }
    private func settingsStack(boxH: CGFloat) -> some View {
        ReorderStack(ids: Self.groupIds,
                     order: state.settings.uiLayout.module_order["settings"] ?? [],
                     spacing: 12,
                     onOrderChanged: { state.settings.uiLayout.module_order["settings"] = $0; state.saveLayout() }) { id in
            group(id, minHeight: boxH)
        }
    }
    @ViewBuilder private func group(_ id: String, minHeight: CGFloat) -> some View {
        let titles: [String: String] = ["set-common": "常用", "set-runmode": "运行方式",
                      "set-rulesource": "规则来源", "set-helper": "常驻服务", "set-tun": "虚拟网卡",
                      "set-theme": "主题", "set-update": "更新", "set-dns": "DNS 覆写",
                      "set-clear": "清除数据"]
        let subs: [String: String] = ["set-common": "代理端口 / 控制端口 / 开机启动 / 局域网访问 / 控制密码",
                    "set-runmode": "规则 / 直连 / 全局，点选立即切换",
                    "set-rulesource": "软件规则 / 文件规则",
                    "set-helper": "常驻服务安装 / 修复 / 卸载，虚拟网卡切换重启内核",
                    "set-tun": "协议栈 / 网卡名称 / 路由 / 域名劫持 / 排除网段",
                    "set-theme": "粉紫 / 紫红黑莓 / 深蓝灰，换主题只换颜色",
                    "set-update": "自动检查更新 / 检查更新 / 更新内核 / 更新规则",
                    "set-dns": "DNS 覆写开关 / 国内 DNS / 国外 DNS / fake-ip 网段",
                    "set-clear": "停止内核清理残留 / 清除全部数据"]
        VStack(alignment: .leading, spacing: 0) {
            groupHeader(id, title: titles[id] ?? id, sub: subs[id] ?? "")
            if state.openSettings.contains(id) {
                groupBody(id).padding(.bottom, 14)
            }
        }.padding(.horizontal, 22)
        .frame(height: state.openSettings.contains(id) ? nil : minHeight, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(T.cardBg)
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(T.purple.opacity(0.45), lineWidth: 1.5))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3).fill(T.line).frame(width: 5)
        }
        .cornerRadius(22).shadow(color: T.purple.opacity(0.07), radius: 12, y: 4)
    }
    private func groupHeader(_ id: String, title: String, sub: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 17, weight: .bold))
                if !state.openSettings.contains(id) {
                    Text(sub).font(.system(size: 13)).foregroundColor(T.sub).lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer()
            Text("点开 / 拖动排序").font(.system(size: 12.5)).foregroundColor(T.sub)
                .padding(.vertical, 5).padding(.horizontal, 14)
                .background(T.soft).overlay(Capsule().stroke(T.line, lineWidth: 1.5)).clipShape(Capsule()).fixedSize(horizontal: true, vertical: false)
        }.padding(.vertical, 8).contentShape(Rectangle())
        .onTapGesture {
            if state.openSettings.contains(id) { state.openSettings.remove(id) }
            else { state.openSettings.insert(id) }
        }
    }
    // v1.04：七组内容拆成七个小函数，switch 只分发，避免整组 type-check 超时
    @ViewBuilder private func groupBody(_ id: String) -> some View {
        switch id {
        case "set-common": commonBody
        case "set-runmode": runmodeBody
        case "set-rulesource": rulesourceBody
        case "set-helper": helperBody
        case "set-tun": tunBody
        case "set-theme": themeBody
        case "set-update": updateBody
        case "set-dns": dnsBody
        default: clearBody
        }
    }
    private var commonBody: some View {
            VStack(spacing: 0) {
                field("代理端口") { numField($state.settings.mixedPort) }
                field("控制端口") { numField($state.settings.panelPort) }
                field("开机启动", isSwitch: true) {
                    RouterSwitch(isOn: Binding(get: { state.settings.autoStart },
                                               set: { state.setAutoStart($0) }), small: true)
                }
                field("局域网访问", isSwitch: true) { switchToggle($state.settings.allowLan) }
                field("控制密码", note: "配置文件里有密码时自动用文件里的") {
                    RouterTextField(placeholder: "", text: $state.settings.secret, secure: true)
                }
                saveButton("保存常用")
            }
    }
    private var runmodeBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                ForEach([("rule", "规则"), ("direct", "直连"), ("global", "全局")] as [(String, String)], id: \.0) { m in
                    runmodeOption(m.0, m.1)
                }
            }.padding(4).background(T.soft)
            .overlay(Capsule().stroke(T.purple.opacity(0.4), lineWidth: 1.5)).clipShape(Capsule())
            Text("规则：按规则分流，国内直连、国外走节点；直连：全部不走代理；全局：全部走节点。")
                .font(.system(size: 13)).foregroundColor(T.sub)
        }
    }
    private func runmodeOption(_ key: String, _ label: String) -> some View {
        Text(label)
            .font(.system(size: 15, weight: state.settings.runMode == key ? .bold : .regular))
            .foregroundColor(state.settings.runMode == key ? .white : T.sub)
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(state.settings.runMode == key ? AnyShapeStyle(T.btnGrad) : AnyShapeStyle(Color.clear))
            .clipShape(Capsule()).contentShape(Capsule())
            .onTapGesture { state.setMode(key) }
    }
    private var rulesourceBody: some View {
        VStack(spacing: 0) {
            field("规则来源", note: state.settings.ruleSource == "file"
                  ? "只用配置文件里的规则和规则集"
                  : "只用软件规则，配置只取节点分组") {
                RouterPicker(selection: Binding(get: { state.settings.ruleSource },
                                                set: { state.settings.ruleSource = $0; state.save() }),
                             options: [("software", "软件规则"), ("file", "文件规则")])
            }
        }
    }
    private var helperBody: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("首次开虚拟网卡输一次 Mac 管理员密码安装辅助，之后启停不再弹密码。")
                    .font(.system(size: 13)).foregroundColor(T.sub)
                Text("状态：\(state.serviceText.replacingOccurrences(of: "常驻服务：", with: ""))")
                    .font(.system(size: 15, weight: .bold))
                HStack(spacing: 10) {
                    Button("安装 / 修复服务") { state.installService() }.buttonStyle(GradButton())
                    Button("卸载服务") { state.uninstallService() }.buttonStyle(GrayButton())
                }.disabled(state.busy)
            }
    }
    private var tunBody: some View {
            VStack(spacing: 0) {
                field("协议栈", note: "推荐 mixed（混合）") {
                    RouterPicker(selection: $state.settings.tunStack,
                                 options: [("mixed", "mixed（混合，推荐）"),
                                           ("system", "system（系统）"),
                                           ("gvisor", "gvisor（用户态）")])
                }
                field("网卡名称") {
                    RouterTextField(placeholder: "", text: $state.settings.tunDevice)
                }
                field("自动全局路由", isSwitch: true) { switchToggle($state.settings.tunAutoRoute) }
                field("严格路由", isSwitch: true) { switchToggle($state.settings.tunStrictRoute) }
                field("自动选出口", isSwitch: true) { switchToggle($state.settings.tunAutoDetect) }
                field("域名劫持") {
                    RouterTextField(placeholder: "any:53", text: $state.settings.tunHijack)
                }
                field("最大传输单元") { numField($state.settings.tunMtu) }
                field("排除网段", note: "多个用逗号分开，可空") {
                    RouterTextField(placeholder: "", text: $state.settings.tunExclude)
                }
                saveButton("保存虚拟网卡")
            }
    }
    private var themeBody: some View {
            // 照 Mac 版：四列色卡网格（色块56高圆角18、选中描边+✓）+ 下拉同步
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: [GridItem](repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                    ForEach(T.themes, id: \.key) { th in themeCard(th) }
                }
                field("主题") {
                    RouterPicker(selection: Binding(get: { T.normalize(state.settings.theme) },
                                                    set: { setTheme($0) }),
                                 options: T.themes.map { (key: ThemePalette) -> (String, String) in (key.key, key.name) })
                }
                saveButton("保存主题")
            }
    }
    private var updateBody: some View {
            VStack(alignment: .leading, spacing: 12) {
                field("自动检查更新", isSwitch: true) { switchToggle($state.settings.autoUpdate) }
                HStack(spacing: 10) {
                    Button("检查更新") { state.checkUpdate() }.buttonStyle(GrayButton())
                    Button("更新内核") { state.updateKernel() }.buttonStyle(GrayButton())
                    Button("更新规则") { state.updateRules() }.buttonStyle(GrayButton())
                    Button("更新地理数据") { state.updateGeoData() }.buttonStyle(GrayButton())
                }.disabled(state.busy)
                Text("一键升级软件：点检查更新，有新版自动下载替换重启，旧版自动备份，失败退回旧版。")
                    .font(.system(size: 13)).foregroundColor(T.sub)
                saveButton("保存更新")
            }
    }
    private var dnsBody: some View {
            VStack(spacing: 0) {
                field("DNS 覆写", isSwitch: true) { switchToggle($state.settings.dnsOverride) }
                field("国内 DNS（逗号分隔）") {
                    RouterTextField(placeholder: "223.5.5.5, 119.29.29.29", text: $state.settings.dnsCn)
                }
                field("国外 DNS（逗号分隔，支持 DoH）") {
                    RouterTextField(placeholder: "https://dns.google/dns-query", text: $state.settings.dnsForeign)
                }
                field("fake-ip 网段") {
                    RouterTextField(placeholder: "198.18.0.0/16", text: $state.settings.dnsFakeIp)
                }
                saveButton("保存DNS 覆写")
            }
    }
    private var clearBody: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("删掉全部配置、订阅和设置，恢复打开空白，自己重新导入。不删 App 本身，不卸载特权辅助。")
                    .font(.system(size: 13)).foregroundColor(T.sub)
                HStack(spacing: 10) {
                    Button("停止内核/清理残留") { state.stopKernel() }.buttonStyle(GradButton())
                    Button("清除数据") { state.clearData() }
                        .font(.system(size: 15, weight: .bold)).foregroundColor(Color(hex: 0xe11d48))
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Color(hex: 0xfff1f2))
                        .overlay(Capsule().stroke(Color(hex: 0xfecdd3), lineWidth: 1.5))
                        .clipShape(Capsule()).buttonStyle(.plain)
                }
            }
    }
    private func themeCard(_ th: ThemePalette) -> some View {
                Button { setTheme(th.key) } label: {
                    VStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 18)
                            .fill(LinearGradient(colors: th.sw.map { Color(hex: $0) },
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(height: 56)
                            .overlay(RoundedRectangle(cornerRadius: 18)
                                .stroke(Color.black.opacity(0.12)))
                        HStack(spacing: 4) {
                            Text(th.name).font(.system(size: 15, weight: .semibold))
                            if T.normalize(state.settings.theme) == th.key {
                                Text("✓").font(.system(size: 15, weight: .bold))
                                    .foregroundColor(Color(hex: th.accentText))
                            }
                        }.foregroundColor(T.ink)
                    }.padding(12).frame(maxWidth: .infinity)
                    .background(T.card2).cornerRadius(24)
                    .overlay(RoundedRectangle(cornerRadius: 24)
                        .stroke(T.normalize(state.settings.theme) == th.key
                                ? Color(hex: th.accentText) : Color.clear, lineWidth: 2))
                }.buttonStyle(.plain)
    }
    private func setTheme(_ key: String) {
        let v = T.normalize(key)
        state.settings.theme = v
        UserDefaults.standard.set(v, forKey: "xmm-theme")
        state.save()
        let name = T.themes.first { $0.key == v }?.name ?? v
        state.message = "✅ 已切换到\(name)主题"
    }
    // 标签在上、框整宽在下（照路由器版）；开关行标签左、开关右。
    // 旧版标签左框右挤在右边，DNS 覆写没美化、框太小看不清。
    private func field<Content: View>(_ label: String, note: String? = nil, isSwitch: Bool = false,
                                      @ViewBuilder content: () -> Content) -> some View {
        Group {
            if isSwitch { switchRow(label, note: note, content: content) }
            else { normalRow(label, note: note, content: content) }
        }.padding(.vertical, 13)
        .overlay(alignment: .top) { Divider().background(T.line2) }
    }
    private func switchRow<Content: View>(_ label: String, note: String?,
                                          @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.system(size: 15, weight: .semibold))
                if let note = note { Text(note).font(.system(size: 13)).foregroundColor(T.sub) }
            }
            Spacer()
            content()
        }
    }
    private func normalRow<Content: View>(_ label: String, note: String?,
                                          @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.system(size: 15, weight: .semibold))
            content()
            if let note = note { Text(note).font(.system(size: 13)).foregroundColor(T.sub) }
        }
    }
    private func numField(_ value: Binding<Int>) -> some View {
        RouterNumField(value: value)
    }
    private func switchToggle(_ value: Binding<Bool>) -> some View {
        RouterSwitch(isOn: value, small: true)
    }
    private func saveButton(_ title: String) -> some View {
        HStack {
            Button(title) { state.save(); state.message = "✅ 设置已保存（下次启动内核生效）" }
                .buttonStyle(GradButton()).frame(width: 220)
            Spacer()
        }.padding(.top, 12)
    }
}

func formatBytes(_ n: Int64) -> String {
    let units = ["B", "KB", "MB", "GB"]
    var v = Double(n); var i = 0
    while v >= 1024 && i < units.count - 1 { v /= 1024; i += 1 }
    return String(format: "%.1f %@", v, units[i])
}
