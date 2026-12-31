import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers

// v1.04 照确认效果图：独立框统一美化、大小一致（实时流量大一点倒数第二）、
// 可删（显示设置打钩恢复）、右下角直接拉调大小无标记、直接拖无手柄、
// 顶部五按钮颜色统一；主题三款粉紫/紫红黑莓/深蓝灰，换主题只换颜色。
// 侧栏196 粉紫渐变 #d946ef→#7c3aed 55%→#4c1d95、logo54圆、菜单胶囊13/16内边距、
// 主区 padding 20/22、卡片白底 #f0e2fb 边框圆角22 padding18/20 间距16、
// 开关66x37 关#d8d2e8 开粉紫渐变#ec4899→#9333ea；框整宽圆角白底淡紫边深色字。
extension Color {
    init(hex: UInt) {
        self.init(red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255)
    }
}
// 小猫图标：二进制由启动器从缓存目录运行，不在 .app 包里，
// NSApp.applicationIconImage 只会给蓝色占位图。必须按启动器给的
// XIAOMAOMI_RESOURCES 路径直接读包内 AppIcon.png/icns。
enum CatIcon {
    static let image: NSImage = {
        var dirs: [String] = []
        if let r = ProcessInfo.processInfo.environment["XIAOMAOMI_RESOURCES"] { dirs.append(r) }
        if let r = Bundle.main.resourcePath { dirs.append(r) }
        dirs.append((Bundle.main.bundlePath as NSString).appendingPathComponent("Contents/Resources"))
        for d in dirs {
            for name in ["AppIcon.png", "AppIcon.icns"] {
                if let img = NSImage(contentsOfFile: d + "/" + name) { return square(img) }
            }
        }
        return square(NSApp.applicationIconImage)
    }()
    // 中心裁成正方形并缩到 256：界面里定宽定高显示不会拉成椭圆，
    // 也不用每帧缩放大图（拖动/按钮卡顿的一部分原因）
    static func square(_ img: NSImage) -> NSImage {
        let side = min(img.size.width, img.size.height)
        guard side > 0 else { return img }
        let out = NSImage(size: NSSize(width: 256, height: 256))
        out.lockFocus()
        img.draw(in: NSRect(x: 0, y: 0, width: 256, height: 256),
                 from: NSRect(x: (img.size.width - side) / CGFloat(2), y: (img.size.height - side) / CGFloat(2),
                              width: side, height: side),
                 operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
    }
}
// 统一小猫图标视图：正圆、等比填充、不被布局拉伸
struct CatImage: View {
    var size: CGFloat
    var body: some View {
        Image(nsImage: CatIcon.image).resizable().aspectRatio(contentMode: .fill)
            .frame(width: size, height: size).clipShape(Circle()).fixedSize()
    }
}
// 主题三款：pink 粉紫 / berry 紫红黑莓 / slate 深蓝灰。旧主题回粉紫。
struct ThemePalette {
    let key: String; let name: String
    let bg: [UInt]; let ink: UInt; let sub: UInt; let card: UInt; let card2: UInt; let soft: UInt
    let line: UInt; let line2: UInt; let side: [UInt]; let sideCur: UInt
    let accent: [UInt]; let accentText: UInt; let preBg: UInt; let preText: UInt
    let selBg: UInt; let sw: [UInt]
}
enum T {
    static let themes: [ThemePalette] = [
        .init(key: "pink", name: "粉紫", bg: [0xfdf4ff, 0xede9fe], ink: 0x2e1065, sub: 0x8b7bb8,
              card: 0xf6efff, card2: 0xf3e8ff, soft: 0xfdf4ff, line: 0xf0e2fb, line2: 0xf5eafe,
              side: [0xd946ef, 0x7c3aed, 0x4c1d95], sideCur: 0x7c3aed,
              accent: [0xec4899, 0x7c3aed], accentText: 0x7c3aed,
              preBg: 0x2b1454, preText: 0xd8c8ff, selBg: 0xfaf5ff, sw: [0xf28fc0, 0xa06be8, 0x7b61ff]),
        .init(key: "berry", name: "紫红黑莓", bg: [0xfdf4ff, 0xfae8ff, 0xfce7f3], ink: 0x4a1042, sub: 0x9a6a92,
              card: 0xfdf4ff, card2: 0xfae8ff, soft: 0xfae8ff, line: 0xf0abfc, line2: 0xf5d0fe,
              side: [0xa855f7, 0xc026d3, 0xe11d48], sideCur: 0xc026d3,
              accent: [0x9333ea, 0xe11d48], accentText: 0xc026d3,
              preBg: 0x3b0764, preText: 0xf0abfc, selBg: 0xfae8ff, sw: [0xa855f7, 0xc026d3, 0xe11d48]),
        // 深蓝灰：照 Clash Verge 照片，深蓝灰底/卡片稍亮/侧边更深/钢蓝按钮/青蓝开关，不刺眼字清晰
        .init(key: "slate", name: "深蓝灰", bg: [0x343d57, 0x2e3650], ink: 0xf1f5f9, sub: 0xa8b3c7,
              card: 0x414b67, card2: 0x39425c, soft: 0x39425c, line: 0x5b6b8c, line2: 0x4a5878,
              side: [0x2e3650, 0x252d44, 0x1e2538], sideCur: 0x38bdf8,
              accent: [0x4a7fb5, 0x38bdf8], accentText: 0x7dd3fc,
              preBg: 0x1e2538, preText: 0xcbd5e1, selBg: 0x46536f, sw: [0x2e3650, 0x4a7fb5, 0x38bdf8]),
    ]
    static func normalize(_ t: String) -> String {
        return ["pink", "berry", "slate"].contains(t) ? t : "pink"
    }
    static var theme: String { normalize(UserDefaults.standard.string(forKey: "xmm-theme") ?? "pink") }
    static var pal: ThemePalette { themes.first { $0.key == theme } ?? themes[0] }
    static var ink: Color { Color(hex: pal.ink) }
    static var sub: Color { Color(hex: pal.sub) }
    static var line: Color { Color(hex: pal.line) }
    static var line2: Color { Color(hex: pal.line2) }
    static var soft: Color { Color(hex: pal.soft) }
    static var cardBg: Color { Color(hex: pal.card) }
    static var card2: Color { Color(hex: pal.card2) }
    static var nodeBg: Color { Color(hex: pal.card2) }
    static var selBg: Color { Color(hex: pal.selBg) }
    static var purple: Color { Color(hex: pal.accentText) }
    static var sideCur: Color { Color(hex: pal.sideCur) }
    static var preBg: Color { Color(hex: pal.preBg) }
    static var preText: Color { Color(hex: pal.preText) }
    static var sideGrad: LinearGradient {
        LinearGradient(colors: pal.side.map { Color(hex: $0) }, startPoint: .top, endPoint: .bottom)
    }
    static var btnGrad: LinearGradient {
        LinearGradient(colors: pal.accent.map { Color(hex: $0) }, startPoint: .leading, endPoint: .trailing)
    }
    static var bgGrad: LinearGradient {
        LinearGradient(colors: pal.bg.map { Color(hex: $0) }, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct GradButton: ButtonStyle {
    // v1.11：height 给定则胶囊等高（顶部五按钮/测速），文字单行自动缩字不截断
    var height: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 16, weight: .bold)).foregroundColor(.white)
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.vertical, height == nil ? 13 : 4).padding(.horizontal, height == nil ? 18 : 6)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(T.btnGrad).clipShape(Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1.0)
    }
}
struct GrayButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 15, weight: .bold)).foregroundColor(T.purple)
            .padding(.vertical, 12).padding(.horizontal, 18).frame(maxWidth: .infinity)
            .background(T.soft).overlay(Capsule().stroke(T.line, lineWidth: 1.5)).clipShape(Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1.0)
    }
}
struct SoftButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold)).foregroundColor(T.purple)
            .padding(.vertical, 9).padding(.horizontal, 16)
            .background(T.soft).overlay(Capsule().stroke(T.line, lineWidth: 1.5)).clipShape(Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1.0)
    }
}

// MARK: 路由器版开关（66x37，关#d8d2e8，开粉紫渐变，白圆钮阴影，下方开/关）
struct RouterSwitch: View {
    @Binding var isOn: Bool
    var small = false
    var disabled = false
    var body: some View {
        let w: CGFloat = small ? CGFloat(58) : CGFloat(66)
        let h: CGFloat = small ? CGFloat(32) : CGFloat(37)
        let knob: CGFloat = small ? CGFloat(26) : CGFloat(29)
        VStack(spacing: 2) {
            Button { if !disabled { withAnimation(.easeInOut(duration: 0.18)) { isOn.toggle() } } } label: {
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(isOn
                        ? AnyShapeStyle(T.btnGrad)
                        : AnyShapeStyle(Color(hex: 0xd8d2e8)))
                    Circle().fill(Color.white)
                        .frame(width: knob, height: knob)
                        .shadow(color: Color.black.opacity(0.25), radius: 3, y: 2)
                        .padding(4)
                }.frame(width: w, height: h)
            }.buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.55 : 1.0)
            Text(isOn ? "开" : "关").font(.system(size: 14, weight: .bold))
                .foregroundColor(T.purple)
        }
    }
}
// MARK: 路由器版框（整宽圆角、白底、淡紫边框、深色字）
struct RouterBox<Content: View>: View {
    var height: CGFloat = 52
    @ViewBuilder let content: () -> Content
    var body: some View {
        content()
            .font(.system(size: 15, weight: .semibold)).foregroundColor(T.ink)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .background(T.cardBg)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(T.purple.opacity(0.45), lineWidth: 1.5))
            .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}
struct RouterTextField: View {
    var placeholder: String
    @Binding var text: String
    var secure = false
    var height: CGFloat = 52
    var body: some View {
        RouterBox(height: height) {
            if secure {
                SecureField(placeholder, text: $text).textFieldStyle(.plain)
            } else {
                TextField(placeholder, text: $text).textFieldStyle(.plain)
            }
        }
    }
}
struct RouterNumField: View {
    @Binding var value: Int
    var body: some View {
        RouterBox {
            TextField("", value: $value, format: .number).textFieldStyle(.plain)
        }
    }
}
struct RouterPicker: View {
    @Binding var selection: String
    let options: [(String, String)] // (value, label)
    var body: some View {
        Menu {
            ForEach(options, id: \.0) { opt in
                Button {
                    selection = opt.0
                } label: {
                    if selection == opt.0 {
                        Label(opt.1, systemImage: "checkmark")
                    } else {
                        Text(opt.1)
                    }
                }
            }
        } label: {
            RouterBox {
                HStack(spacing: 8) {
                    Text(options.first { $0.0 == selection }?.1 ?? selection)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold)).foregroundColor(T.sub)
                }
            }
        }.buttonStyle(.plain)
    }
}

func card<Content: View>(_ title: String? = nil, fill: Bool = false, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 12) {
        if let title { Text(title).font(.system(size: 16, weight: .bold)).foregroundColor(T.ink) }
        content()
    }
    .padding(.vertical, 18).padding(.horizontal, 20)
    .frame(maxWidth: .infinity, maxHeight: fill ? .infinity : nil, alignment: .topLeading)
    .background(T.cardBg)
    .overlay(RoundedRectangle(cornerRadius: 22).stroke(T.purple.opacity(0.45), lineWidth: 1.5))
    .cornerRadius(22).shadow(color: T.purple.opacity(0.10), radius: 12, y: 4)
}

// MARK: 鼠标拖动换位（照 Mac 版：按住拖、跟随鼠标、原位留空、松手保存、无提示）
private struct SizeKey: PreferenceKey {
    static var defaultValue: [String: CGSize] = [:]
    static func reduce(value: inout [String: CGSize], nextValue: () -> [String: CGSize]) {
        value.merge(nextValue()) { $1 }
    }
}
struct ReorderStack<Content: View>: View {
    let ids: [String]
    let order: [String]
    var spacing: CGFloat = 16
    var horizontal = false
    let onOrderChanged: ([String]) -> Void
    @ViewBuilder let content: (String) -> Content
    @State private var sizes: [String: CGSize] = [:]
    @State private var dragging: String?
    @State private var dragOffset: CGFloat = 0
    @State private var liveOrder: [String] = []

    private var displayOrder: [String] {
        // 去重：旧存档若有重复 id，ForEach 重复 id 会让界面错乱/闪退
        var seen = Set<String>()
        let base = (dragging != nil && !liveOrder.isEmpty) ? liveOrder : order
        var out: [String] = []
        for id in base where ids.contains(id) && !seen.contains(id) {
            seen.insert(id); out.append(id)
        }
        for id in ids where !seen.contains(id) { seen.insert(id); out.append(id) }
        return out
    }
    var body: some View {
        let layout = horizontal
            ? AnyLayout(HStackLayout(spacing: spacing))
            : AnyLayout(VStackLayout(spacing: spacing))
        layout {
            ForEach(displayOrder, id: \.self) { id in
                content(id)
                    .background(GeometryReader { geo in
                        Color.clear.preference(key: SizeKey.self, value: [id: geo.size])
                    })
                    .offset(x: horizontal && dragging == id ? dragOffset : 0,
                            y: !horizontal && dragging == id ? dragOffset : 0)
                    .transaction { $0.animation = nil } // 跟随鼠标不带动画，无残影不卡
                    .zIndex(dragging == id ? 10.0 : 0.0)
                    .compositingGroup()
                    .simultaneousGesture(DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            if dragging == nil { dragging = id; liveOrder = displayOrder }
                            guard dragging == id else { return }
                            dragOffset = horizontal ? value.translation.width : value.translation.height
                            reorderLive(id: id)
                        }
                        .onEnded { _ in
                            if dragging == id {
                                let final = liveOrder.isEmpty ? displayOrder : liveOrder
                                dragging = nil; dragOffset = 0; liveOrder = []
                                onOrderChanged(final)
                            }
                        })
            }
        }
        .onPreferenceChange(SizeKey.self) { if dragging == nil && sizes != $0 { sizes = $0 } }
        .onDisappear { dragging = nil; dragOffset = 0; liveOrder = [] }
        .animation(dragging == nil ? .easeInOut(duration: 0.15) : nil, value: displayOrder)
    }
    private func reorderLive(id: String) {
        var ord = liveOrder.isEmpty ? displayOrder : liveOrder
        guard let from = ord.firstIndex(of: id) else { return }
        func extent(_ k: String) -> CGFloat {
            let s = sizes[k] ?? CGSize(width: 120, height: 60)
            return (horizontal ? s.width : s.height) + spacing
        }
        var target = from
        var acc: CGFloat = 0
        if dragOffset > 0 {
            var i = from
            while i + 1 < ord.count {
                let step = extent(ord[i + 1])
                if dragOffset - acc > step / CGFloat(2) { acc += step; i += 1; target = i } else { break }
            }
        } else if dragOffset < 0 {
            var i = from
            while i - 1 >= 0 {
                let step = extent(ord[i - 1])
                if -dragOffset - acc > step / CGFloat(2) { acc += step; i -= 1; target = i } else { break }
            }
        }
        if target != from {
            ord.remove(at: from)
            ord.insert(id, at: target)
            liveOrder = ord
            // 换位后把已跨过的距离扣掉，模块继续跟随鼠标不跳
            dragOffset -= (target > from ? acc : -acc)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var state: AppState
    // v1.04：拆小表达式防 type-check 超时，界面不变
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                sidebar(width: geo.size.width < 900 ? CGFloat(140) : CGFloat(196))
                mainArea
            }
        }
        .frame(minWidth: 760, minHeight: 520) // v1.11 窗口自动适应：窄窗侧边收窄，主区不被挤
        .foregroundColor(T.ink)
        .onAppear { UserDefaults.standard.set(T.normalize(state.settings.theme), forKey: "xmm-theme"); state.start() }
    }
    @ViewBuilder private func menuItem(_ key: String) -> some View {
        if let page = Page.fromKey(key) {
            // 用点按手势不用 Button：拖动主菜单松手不会误触发切页
            Text(page.rawValue).font(.system(size: 16, weight: state.page == page ? .bold : .regular))
                .foregroundColor(state.page == page ? T.sideCur : .white)
                .frame(maxWidth: .infinity).padding(.vertical, 13).padding(.horizontal, 16)
                .background(state.page == page ? Color.white : Color.clear).clipShape(Capsule())
                .contentShape(Capsule())
                .onTapGesture {
                    state.page = page
                    if page == .nodes { state.loadNodes() }
                    if page == .connections { state.loadConnections() }
                    if page == .logs { state.loadLogs() }
                }
        }
    }
    private func sidebar(width: CGFloat) -> some View {
            // 紫色侧边照 Mac 版：logo54圆 + 22粗体 + 12版本 + 胶囊菜单可拖；窄窗 140、宽窗 196
            VStack(spacing: 6) {
                CatImage(size: 54).background(Circle().fill(Color.white))
                Text("小猫咪").font(.system(size: 22, weight: .heavy)).foregroundColor(.white)
                Text("苹果版 v\(APP_VERSION)").font(.system(size: 12)).foregroundColor(.white.opacity(0.85))
                    .padding(.bottom, 14)
                ReorderStack(ids: Page.allCases.map { $0.key },
                             order: state.settings.uiLayout.menu_order, spacing: 6,
                             onOrderChanged: { state.settings.uiLayout.menu_order = $0; state.saveLayout() }) { key in
                    menuItem(key)
                }
                Spacer()
                Button("仓库地址") { if let u = URL(string: REPO_URL) { NSWorkspace.shared.open(u) } }
                    .font(.system(size: 15)).foregroundColor(.white).frame(maxWidth: .infinity).padding(.vertical, 12)
                    .overlay(Capsule().stroke(Color.white.opacity(0.75), lineWidth: 1.5)).buttonStyle(.plain)
                Button("退出小猫咪") { NSApp.terminate(nil) }
                    .font(.system(size: 15)).foregroundColor(.white).frame(maxWidth: .infinity).padding(.vertical, 12)
                    .overlay(Capsule().stroke(Color.white.opacity(0.75), lineWidth: 1.5)).buttonStyle(.plain)
            }
            .padding(.vertical, 18).padding(.horizontal, 14).frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top)
            .fixedSize(horizontal: true, vertical: false)
            .background(T.sideGrad)
    }
    private var mainArea: some View {
            VStack(spacing: 0) {
                Group {
                    switch state.page {
                    case .status: StatusPage()
                    case .nodes: NodesPage()
                    case .files: FilesPage()
                    case .connections: ConnectionsPage()
                    case .logs: LogsPage()
                    case .advanced: AdvancedPage()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                if !state.message.isEmpty {
                    HStack {
                        if state.busy { ProgressView().controlSize(.small) }
                        Text(state.message).font(.system(size: 14)).foregroundColor(T.ink).lineLimit(3)
                        Spacer()
                    }.padding(.horizontal, 18).padding(.vertical, 12)
                    .background(T.cardBg).overlay(RoundedRectangle(cornerRadius: 18).stroke(T.line, lineWidth: 1.5))
                    .shadow(color: T.purple.opacity(0.22), radius: 17, y: 10).cornerRadius(18)
                    .padding(.horizontal, 22).padding(.bottom, 14)
                }
            }.frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .background(T.bgGrad).clipped()
    }
}

// MARK: 运行状态 v1.04 三合一（照小猫咪-主页三合一效果图）
// 第一项顶部五按钮、第二项未运行+系统代理+虚拟网卡三合一，永远不可删除、位置固定；
// 主页不再有规则来源/运行方式（移到高级设置）；所有删除叉删掉，
// 其余模块拖到最左/最右（左滑/右滑）移除，显示设置打钩恢复（显示设置不动）；
// 模块大小可自定义拉伸（右下角直接拉，长宽都可，存 ui_layout）。
struct StatusPage: View {
    @EnvironmentObject var state: AppState
    @State private var showDisplay = false
    @State private var resizeStart: [String: [Double]] = [:]
    @State private var swipeX: [String: CGFloat] = [:]
    static let fixedIds: [String] = ["updates", "combined"]
    static let removableIds: [String] = ["speed", "plan", "traffic", "quick"]
    static let names: [String: String] = ["updates": "顶部按钮", "combined": "运行状态",
                        "speed": "测速", "plan": "流量套餐", "traffic": "实时流量", "quick": "快捷入口"]
    private var visibleRemovable: [String] {
        Self.removableIds.filter { !state.settings.uiLayout.hidden_modules.contains($0) }
    }
    var statusTitle: String {
        if state.settings.tunOn && state.running { return "虚拟网卡运行中" }
        if state.settings.sysProxyOn && state.running { return "系统代理运行中" }
        // v1.15：两开关都关就显示未运行（内核常驻不算运行中，不再显示内核运行中）
        return "未运行"
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                homeBox("updates")
                homeBox("combined")
                ReorderStack(ids: visibleRemovable,
                             order: state.settings.uiLayout.module_order["status"] ?? [],
                             spacing: 14,
                             onOrderChanged: { state.settings.uiLayout.module_order["status"] = $0; state.saveLayout() }) { id in
                    homeBox(id)
                }
            }.padding(.vertical, 20).padding(.horizontal, 22)
        }
        .sheet(isPresented: $showDisplay) { displaySheet }
    }
    // 显示设置不动：打钩显示、取消打钩隐藏，左滑移除的在这里打钩加回来
    private var displaySheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("自定义显示模块").font(.system(size: 18, weight: .bold))
            Text("打钩显示，取消打钩隐藏；删掉的模块在这里打钩加回来。")
                .font(.system(size: 13)).foregroundColor(T.sub)
            ForEach(Self.removableIds, id: \.self) { id in
                Toggle(Self.names[id] ?? id, isOn: Binding(
                    get: { !state.settings.uiLayout.hidden_modules.contains(id) },
                    set: { on in
                        if on { state.settings.uiLayout.hidden_modules.removeAll { $0 == id } }
                        else if !state.settings.uiLayout.hidden_modules.contains(id) {
                            state.settings.uiLayout.hidden_modules.append(id)
                        }
                    })).toggleStyle(.checkbox)
            }
            HStack(spacing: 10) {
                Button("保存") { state.saveLayout(); showDisplay = false }.buttonStyle(GradButton())
                Button("取消") { showDisplay = false }.buttonStyle(GrayButton())
            }
        }.padding(22).frame(width: 440)
        .background(T.cardBg).foregroundColor(T.ink)
        .preferredColorScheme(T.theme == "slate" ? .dark : .light)
    }
    private func baseHeight(_ id: String) -> CGFloat {
        switch id {
        case "combined": return 218
        case "plan": return 196
        case "traffic": return 300
        case "quick": return 132
        default: return 96
        }
    }
    // 模块框：大小可自定义拉伸（右下角无标记直接拉）；无删除叉；
    // 可移除模块横向拖到最左/最右松手移除，固定两项不响应左滑。
    @ViewBuilder private func homeBox(_ id: String) -> some View {
        let baseH: CGFloat = baseHeight(id)
        let saved = state.settings.uiLayout.module_sizes[id] ?? []
        let wFrac: CGFloat = saved.count > 0 ? CGFloat(min(1.0, max(0.45, saved[0]))) : CGFloat(1)
        let height: CGFloat = saved.count > 1 ? CGFloat(min(560.0, max(64.0, saved[1]))) : baseH
        GeometryReader { geo in
            module(id)
                .frame(width: geo.size.width * wFrac, height: height, alignment: .topLeading)
                .offset(x: swipeX[id] ?? 0)
                .opacity(1.0 - min(0.55, Double(abs(swipeX[id] ?? CGFloat(0))) / 400.0))
                .simultaneousGesture(swipeGesture(id, width: geo.size.width))
                .overlay(alignment: .bottomTrailing) { resizeHandle(id, baseH: baseH, width: geo.size.width) }
        }.frame(height: height)
    }
    private func swipeGesture(_ id: String, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { v in
                guard Self.removableIds.contains(id) else { return }
                // 只认横向拖动，竖向拖动留给上下排序
                if abs(v.translation.width) > abs(v.translation.height) * CGFloat(1.5) {
                    swipeX[id] = v.translation.width
                }
            }
            .onEnded { v in
                guard Self.removableIds.contains(id) else { return }
                let threshold: CGFloat = min(CGFloat(220), width * CGFloat(0.35))
                if abs(v.translation.width) > threshold
                    && abs(v.translation.width) > abs(v.translation.height) * CGFloat(1.5) {
                    if !state.settings.uiLayout.hidden_modules.contains(id) {
                        state.settings.uiLayout.hidden_modules.append(id)
                    }
                    state.saveLayout()
                }
                swipeX[id] = nil
            }
    }
    private func resizeHandle(_ id: String, baseH: CGFloat, width: CGFloat) -> some View {
        Color.clear.frame(width: 30, height: 30).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 2)
                .onChanged { v in
                    if resizeStart[id] == nil {
                        resizeStart[id] = state.settings.uiLayout.module_sizes[id] ?? [1, Double(baseH)]
                    }
                    let cur = resizeStart[id] ?? [1, Double(baseH)]
                    let newW: Double = min(1.0, max(0.45, cur[0] + Double(v.translation.width / max(CGFloat(1), width))))
                    let newH: Double = min(560.0, max(64.0, cur[1] + Double(v.translation.height)))
                    state.settings.uiLayout.module_sizes[id] = [newW, newH]
                }
                .onEnded { _ in resizeStart[id] = nil; state.saveLayout() })
    }
    @ViewBuilder private func module(_ id: String) -> some View {
        switch id {
        case "updates": updatesCard
        case "combined": combinedCard
        case "speed": speedCard
        case "plan": planCard
        case "traffic": trafficCard
        default: quickCard
        }
    }
    private var updatesCard: some View {
        // v1.11：五按钮严格等宽等高。旧版显示设置在拖动栈外抢剩余宽度，
        // 前四按钮被压到文字截断（更新…/检查…/v1.1 9…）
        card(fill: true) {
            GeometryReader { geo in
                let bw: CGFloat = max(CGFloat(64), (geo.size.width - CGFloat(40)) / CGFloat(5))
                HStack(spacing: 10) {
                    ReorderStack(ids: ["sub", "rules", "app", "core"],
                                 order: state.settings.uiLayout.top_update_order,
                                 spacing: 10, horizontal: true,
                                 onOrderChanged: { state.settings.uiLayout.top_update_order = $0; state.saveLayout() }) { key in
                        topButton(key).frame(width: bw)
                    }
                    Button("显示设置") { showDisplay = true }
                        .buttonStyle(GradButton(height: 48)).frame(width: bw)
                }
            }.frame(height: 56)
        }
    }
    // 三合一：未运行居中在上，系统代理/虚拟网卡左右两半在下，中间分隔线
    private var combinedCard: some View {
        card(fill: true) {
            VStack(spacing: 8) {
                CatImage(size: 52).background(Circle().fill(Color.white))
                    .overlay(Circle().stroke((state.running && (state.settings.tunOn || state.settings.sysProxyOn)) ? Color(hex: 0x22c55e) : T.purple.opacity(0.4),
                                             lineWidth: 3))
                Text(statusTitle).font(.system(size: 24, weight: .heavy)).foregroundColor(T.ink)
                Text(state.settings.startup.isEmpty
                     ? "还没有配置文件，没配置也能开开关（全部直连）"
                     : "当前配置：\(state.settings.startup)")
                    .font(.system(size: 13)).foregroundColor(T.sub).lineLimit(1)
                Divider().background(T.line2).padding(.vertical, 4)
                HStack(alignment: .center, spacing: 18) {
                    switchField(title: "系统代理", note: "浏览器等软件都走代理分流",
                                isOn: Binding(get: { state.settings.sysProxyOn },
                                              set: { state.toggleSysProxy($0) }))
                    Divider().frame(height: 52)
                    switchField(title: "虚拟网卡", note: "全部流量进小猫咪国内直连",
                                isOn: Binding(get: { state.settings.tunOn },
                                              set: { state.toggleTun($0) }))
                }
            }.frame(maxWidth: .infinity)
        }
    }
    @ViewBuilder private func topButton(_ key: String) -> some View {
        switch key {
        case "sub": Button("更新订阅") { state.updateSubscription() }.buttonStyle(GradButton(height: 48))
        case "rules": Button("更新规则") { state.updateRules() }.buttonStyle(GradButton(height: 48))
        case "app": Button("检查更新") { state.checkUpdate() }.buttonStyle(GradButton(height: 48))
        default:
            Button { state.updateKernel() } label: {
                VStack(spacing: 0) {
                    Text("更新内核").lineLimit(1)
                    Text(state.kernelVersion == "未启动" ? "内核版本读取中" : state.kernelVersion)
                        .font(.system(size: 11, weight: .regular)).opacity(0.88).lineLimit(1)
                }
            }.buttonStyle(GradButton(height: 48))
        }
    }
    private func switchField(title: String, note: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(note).font(.system(size: 13)).foregroundColor(T.sub)
                    .lineLimit(2).minimumScaleFactor(0.8)
            }
            Spacer()
            RouterSwitch(isOn: isOn, disabled: state.busy)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var speedCard: some View {
        // v1.11：左右两半严格等宽，按钮随半宽收窄，国外测速按钮不再被切出卡外
        card(fill: true) {
            VStack(alignment: .leading, spacing: 12) {
                GeometryReader { geo in
                    let half: CGFloat = max(CGFloat(120), (geo.size.width - CGFloat(15)) / CGFloat(2))
                    HStack(spacing: 14) {
                        speedHalf(title: "国内测速", value: state.speedCn, cn: true, width: half)
                        Divider().frame(height: 52)
                        speedHalf(title: "国外测速", value: state.speedOut, cn: false, width: half)
                    }
                }.frame(height: 56)
                if !state.speedDetail.isEmpty {
                    Text(state.speedDetail)
                        .font(.system(size: 14)).foregroundColor(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 12).padding(.horizontal, 16)
                        .background(Color(hex: 0x4c1d95)).cornerRadius(16)
                }
            }
        }
    }
    private func speedHalf(title: String, value: String, cn: Bool, width: CGFloat) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(value).font(.system(size: 22, weight: .heavy)).foregroundColor(Color(hex: 0x16a34a))
                    .lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(state.speedTesting == (cn ? 1 : 2) ? "取消" : "测速") { state.speedTest(cn: cn) }
                .buttonStyle(GradButton(height: 44))
                .frame(width: min(CGFloat(110), max(CGFloat(68), width * CGFloat(0.36))))
        }.frame(width: width)
    }
    private var planCard: some View {
        card(fill: true) {
            VStack(alignment: .leading, spacing: 12) {
                planHeader
                if state.plan.loaded {
                    HStack(spacing: 14) {
                        planBox(label: "已用", value: formatBytes(state.plan.used))
                        planBox(label: "剩余",
                                value: state.plan.total > 0
                                    ? formatBytes(max(0, state.plan.total - state.plan.used)) : "-")
                    }
                    planProgress
                    planFooter
                } else {
                    Text("机场没有返回用量，或订阅链接里没有用量信息，不影响正常使用。")
                        .font(.system(size: 13)).foregroundColor(T.sub)
                    Spacer()
                }
            }
        }.onAppear { state.loadPlan() }
    }
    private var planHeader: some View {
        HStack {
            Text("流量套餐").font(.system(size: 17, weight: .bold))
            Spacer()
            if state.plan.loaded && state.plan.total > 0 {
                Text("已用 \(Int(Double(state.plan.used) / Double(state.plan.total) * 100))%")
                    .font(.system(size: 13, weight: .bold)).foregroundColor(T.purple)
                    .padding(.vertical, 4).padding(.horizontal, 12)
                    .background(T.soft).clipShape(Capsule())
            }
        }
    }
    private func planBox(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 13)).foregroundColor(T.sub)
            Text(value).font(.system(size: 24, weight: .heavy)).foregroundColor(T.ink).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12).padding(.horizontal, 16)
            .background(T.card2).cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(T.purple.opacity(0.35), lineWidth: 1.5))
    }
    private var planProgress: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(T.line).frame(height: 10)
                Capsule().fill(T.btnGrad)
                    .frame(width: geo.size.width * CGFloat(state.plan.total > 0
                           ? min(1.0, Double(state.plan.used) / Double(state.plan.total)) : 0.0), height: 10)
            }
        }.frame(height: 10)
    }
    private var planFooter: some View {
        HStack {
            Text(state.plan.total > 0 ? "共 \(formatBytes(state.plan.total))" : "")
                .font(.system(size: 13)).foregroundColor(T.sub)
            Spacer()
            if state.plan.expire > 0 {
                Text("到期 \(Date(timeIntervalSince1970: Double(state.plan.expire)).formatted(date: .abbreviated, time: .omitted))")
                    .font(.system(size: 13)).foregroundColor(T.sub)
            }
        }
    }
    private var trafficCard: some View {
        card(fill: true) {
            HStack {
                Text("实时网络（流量）").font(.system(size: 18, weight: .bold))
                Spacer()
                RouterSwitch(isOn: Binding(get: { state.settings.trafficShow },
                                           set: { state.settings.trafficShow = $0; state.save() }),
                             small: true)
            }
            if state.settings.trafficShow {
                HStack(spacing: 14) {
                    trafficNum("↑ 上传", "\(formatBytes(state.trafficUp))/s", Color(hex: 0xffb340))
                    trafficNum("↓ 下载", "\(formatBytes(state.trafficDown))/s", Color(hex: 0x35b6ff))
                }
                WaveView(history: state.trafficHistory).frame(height: 62)
                trafficFooter
            }
        }
    }
    private var trafficFooter: some View {
        HStack(spacing: 14) {
            legendDot(Color(hex: 0xffb340), "上传")
            legendDot(Color(hex: 0x35b6ff), "下载")
            Spacer()
            Text("累计上传 \(formatBytes(state.trafficTotalUp)) · 累计下载 \(formatBytes(state.trafficTotalDown))")
                .font(.system(size: 13)).foregroundColor(T.sub)
        }
    }
    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(label).font(.system(size: 13)).foregroundColor(T.sub)
        }
    }
    private func trafficNum(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 14)).foregroundColor(T.sub)
            Text(value).font(.system(size: 24, weight: .bold)).foregroundColor(color).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 12).padding(.horizontal, 16)
            .background(color.opacity(0.12)).cornerRadius(18)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(color.opacity(0.45), lineWidth: 1.5))
    }
    private var quickCard: some View {
        card(fill: true) {
            VStack(alignment: .leading, spacing: 12) {
                Text("快捷入口").font(.system(size: 16, weight: .bold))
                HStack(spacing: 10) {
                    Button("节点面板") { state.page = .nodes; state.loadNodes() }.buttonStyle(GrayButton())
                    Button("文件订阅") { state.page = .files }.buttonStyle(GrayButton())
                    Button("连接管理") { state.page = .connections; state.loadConnections() }.buttonStyle(GrayButton())
                    Button("高级设置") { state.page = .advanced }.buttonStyle(GrayButton())
                }
            }
        }
    }
}
struct WaveView: View {
    let history: [(up: Double, down: Double)]
    var body: some View {
        Canvas { ctx, size in
            guard history.count > 1 else { return }
            let maxV: Double = max(1.0, history.map { max($0.up, $0.down) }.max() ?? 1.0)
            for (key, color) in [(0, Color(hex: 0xffb340)), (1, Color(hex: 0x35b6ff))] {
                var path = Path()
                for (i, h) in history.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(max(1, history.count - 1))
                    let v = key == 0 ? h.up : h.down
                    let y = size.height - CGFloat(v / maxV) * (size.height - CGFloat(8)) - CGFloat(4)
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(path, with: .color(color), lineWidth: 2)
            }
        }
    }
}

