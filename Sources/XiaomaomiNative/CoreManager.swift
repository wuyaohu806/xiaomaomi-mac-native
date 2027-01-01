import Foundation
#if canImport(Darwin)
import Darwin
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum CoreError: LocalizedError {
    case msg(String)
    var errorDescription: String? { if case .msg(let s) = self { return s }; return nil }
}

// 内核/服务管理：照 v0.92 架构移植到原生 Swift
// - 常驻服务 LaunchDaemon com.xiaomaomi.service，内核由服务以 root 常驻跑
// - 虚拟网卡切换常驻重启内核（PATCH 热切换路由没接管已弃用）；TUN 时 dns 53+系统 DNS 切 127.0.0.1，关恢复
// - 配置文件优先：文件配了 7890/9090 就用文件的，缺的必需项才用面板设置补
final class CoreManager {
    let home = (NSHomeDirectory() as NSString)
        .appendingPathComponent("Library/Application Support/Xiaomaomi-v2")
    var filesDir: String { home + "/files" }
    var corePath: String { home + "/mihomo" }
    var runtimePath: String { home + "/runtime.yaml" }
    var settingsPath: String { home + "/settings.json" } // 与 Mac 版同一份配置
    var logPath: String { home + "/mihomo-tun.log" }
    var desiredPath: String { home + "/service-desired" }
    var statusPath: String { home + "/service-status" }
    var restartPath: String { home + "/service-restart" }
    var dnsBackupPath: String { home + "/dns-backup.json" } // 与 Mac App 版同文件
    let serviceLabel = "com.xiaomaomi.service"
    let serviceBin = "/Library/PrivilegedHelperTools/com.xiaomaomi.service"
    let servicePlist = "/Library/LaunchDaemons/com.xiaomaomi.service.plist"
    let helperCore = "/Library/PrivilegedHelperTools/com.xiaomaomi.mihomo"
    private var localProc: Process?

    func ensureDirs() {
        try? FileManager.default.createDirectory(atPath: filesDir, withIntermediateDirectories: true)
    }

    // MARK: 设置
    func loadSettings() -> Settings {
        if let d = try? Data(contentsOf: URL(fileURLWithPath: settingsPath)),
           let s = try? JSONDecoder().decode(Settings.self, from: d) { return s }
        // 旧原生版单独文件迁移一次
        let old = home + "/settings-native.json"
        if let d = try? Data(contentsOf: URL(fileURLWithPath: old)),
           let s = try? JSONDecoder().decode(Settings.self, from: d) { return s }
        return Settings()
    }
    func saveSettings(_ s: Settings) {
        // 合并写回 Mac 版 settings.json：只覆盖原生版认的键，Mac 版其他字段原样保留
        var dict: [String: Any] = [:]
        if let d = try? Data(contentsOf: URL(fileURLWithPath: settingsPath)),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { dict = o }
        if let d = try? JSONEncoder().encode(s),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            for (k, v) in o { dict[k] = v }
        }
        if let d = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: URL(fileURLWithPath: settingsPath), options: .atomic)
        }
    }
    func clearData() throws {
        for name in ["settings.json", "runtime.yaml"] {
            try? FileManager.default.removeItem(atPath: home + "/" + name)
        }
        if let items = try? FileManager.default.contentsOfDirectory(atPath: filesDir) {
            for f in items { try? FileManager.default.removeItem(atPath: filesDir + "/" + f) }
        }
    }
    /// 流量套餐：读订阅响应头 subscription-userinfo（与 Mac 版同口径）
    /// v1.24 真机无数值根因：原生版只发带 Range 的 GET 且走系统代理，
    /// 部分机场/CDN 对 Range 请求回 206 缓存响应不带用量头，系统代理
    /// 指向没跑的内核时请求直接失败；Mac 版一直是直连先 HEAD 再 GET
    /// Range，所以有数值。另配置文件里带引号的 provider url 旧正则
    /// 提取不到。修：直连 HEAD→GET Range→GET 无 Range，直连不通再走系统
    /// 代理同三档兜底（无 Range 档防 CDN 对 Range 回 206 不带用量头）；地址从订阅设置/runtime/启动文件/订阅文件依次找，
    /// 引号写法都认。
    private func providerURL(in text: String) -> String {
        var inProviders = false
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("proxy-providers:") { inProviders = true; continue }
            if let first = line.first, first.isLetter || first == "_" || first == "-",
               line.contains(":") { inProviders = false }
            guard inProviders, line.contains("url:") else { continue }
            let tail = line.components(separatedBy: "url:").dropFirst().joined(separator: "url:")
            if let u = regex("(https?://[^\\s'\"},]+)", in: tail) { return u }
        }
        return ""
    }
    private func parsePlanHeader(_ info: String) -> PlanInfo? {
        var plan = PlanInfo(); var seen = false
        for part in info.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2,
                  let n = Double(kv[1].trimmingCharacters(in: .whitespaces)) else { continue }
            switch kv[0].trimmingCharacters(in: .whitespaces).lowercased() {
            case "upload", "download": plan.used += Int64(n); seen = true
            case "total": plan.total = Int64(n); seen = true
            case "expire": plan.expire = Int64(n); seen = true
            default: break
            }
        }
        guard seen else { return nil }
        plan.loaded = true
        return plan
    }
    private var planCache: (at: Date, key: String, plan: PlanInfo)?
    func planInfo(settings: Settings, force: Bool = false) async -> PlanInfo? {
        var candidates: [String] = []
        let sub = settings.subscriptionURL.trimmingCharacters(in: .whitespaces)
        if sub.hasPrefix("http"), !sub.contains("example.com") { candidates.append(sub) }
        for path in [runtimePath,
                     settings.startup.isEmpty ? "" : filesDir + "/" + settings.startup,
                     filesDir + "/订阅.yaml"] where !path.isEmpty {
            if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                let u = providerURL(in: text)
                if u.hasPrefix("http"), !candidates.contains(u) { candidates.append(u) }
            }
        }
        // 10 分钟缓存（Mac 版 30 分钟）：开关/刷新频繁触发不 hammer 机场，
        // 订阅地址变了 key 变自动失效；拿不到不缓存，下次还重试
        let cacheKey = candidates.joined(separator: "|")
        if !force, let c = planCache, c.key == cacheKey,
           Date().timeIntervalSince(c.at) < 600 { return c.plan }
        // 直连会话（不走系统代理，与 Mac 版 _opener(False) 同口径）
        let directCfg = URLSessionConfiguration.ephemeral
        directCfg.connectionProxyDictionary = [:]
        directCfg.timeoutIntervalForRequest = 8
        let direct = URLSession(configuration: directCfg)
        for urlStr in candidates {
            guard let url = URL(string: urlStr) else { continue }
            // 直连 HEAD → GET Range → GET 无 Range → 系统代理同三档。
            // 无 Range 档是关键兜底：部分机场/CDN 对 Range 回 206
            // 缓存响应不带用量头，普通 GET 才带（路由器版同口径）。
            for (session, method, useRange) in [(direct, "HEAD", false), (direct, "GET", true),
                                                (direct, "GET", false),
                                                (URLSession.shared, "HEAD", false),
                                                (URLSession.shared, "GET", true),
                                                (URLSession.shared, "GET", false)] {
                var req = URLRequest(url: url, timeoutInterval: 8)
                req.httpMethod = method
                req.setValue("clash.meta", forHTTPHeaderField: "User-Agent")
                if useRange { req.setValue("bytes=0-0", forHTTPHeaderField: "Range") }
                guard let (_, resp) = try? await session.data(for: req),
                      let http = resp as? HTTPURLResponse else { continue }
                var info = http.value(forHTTPHeaderField: "subscription-userinfo") ?? ""
                if info.isEmpty { // 响应头大小写兜底
                    for (k, v) in http.allHeaderFields
                    where String(describing: k).lowercased() == "subscription-userinfo" {
                        info = String(describing: v)
                    }
                }
                if let plan = parsePlanHeader(info) {
                    planCache = (Date(), cacheKey, plan)
                    return plan
                }
            }
        }
        return nil
    }
    struct SpeedTiming { var conn: Double; var ttfb: Double; var total: Double; var viaTun: Bool }
    struct SpeedOutcome { var ms: Int?; var detail: String; var headline: String? = nil }
    // v1.23 国外测速照 Clash Verge 内核 delay 接口（见 speedTestSync 国外段）；
    // 国内仍照 Mac App 版 ping+下载（真机已通）。此前 v1.19 测速换思路：照 Mac App 版 curl 子进程做法，
    // 但全部跑在真线程（Thread）上，绝不进 Swift 协作线程池。
    // v1.13-v1.16 在任务组里同步等 curl 把协作线程堵死；v1.17/v1.18
    // 改内核 delay 接口 + URLSession 真机还是测不通。App 版 Python
    // threading.Thread + subprocess curl 一直能通，原生版照搬这个模型：
    // ①国外三站各一条真线程，站内逐个地址/代理端口 curl -x 试，
    //   通了立即返回，都不通直连（--noproxy *，走虚拟网卡）兜底；
    // ②国内多源各一条真线程并行 curl --noproxy * 直连（百度 http/https
    //   不带 Range + 阿里/清华/腾讯/npmmirror 镜像带 Range 只下 1KB），
    //   没开代理也应通，任一通就有结果；
    // ③curl 输出写临时文件不用 Pipe，连接超时 5 秒/总 8 秒只下 1KB，
    //   超时也解析 -w 时间，TLS 连上就算通（与 App 版同口径）；
    // ④取消登记杀全部 curl 进程，代次作废旧结果，状态立即清。
    private var speedGen = 0
    private let speedLock = NSLock()
    private var speedProcs: [Process] = []
    func beginSpeed() -> Int {
        speedLock.lock(); defer { speedLock.unlock() }
        speedGen += 1; return speedGen
    }
    private func speedIsCancelled(_ gen: Int) -> Bool {
        speedLock.lock(); defer { speedLock.unlock() }; return gen != speedGen
    }
    func cancelSpeed() {
        speedLock.lock(); speedGen += 1
        let procs = speedProcs; speedProcs = []
        speedLock.unlock()
        for p in procs where p.isRunning { p.terminate() }
    }
    // 看门狗专用：代次已变（新一轮已开）就不杀，避免误杀下一轮
    func cancelSpeed(ifGen gen: Int) {
        speedLock.lock()
        guard gen == speedGen else { speedLock.unlock(); return }
        speedGen += 1
        let procs = speedProcs; speedProcs = []
        speedLock.unlock()
        for p in procs where p.isRunning { p.terminate() }
    }
    // 真线程结果盒子（锁保护，不捕获 var 进并发闭包）
    final class SpeedBox {
        private let lock = NSLock()
        private var timings: [String: SpeedTiming] = [:]
        private var diags: [String: [String]] = [:]
        func set(_ name: String, _ timing: SpeedTiming?, _ diag: [String]) {
            lock.lock()
            if let t = timing { timings[name] = t }
            diags[name] = diag
            lock.unlock()
        }
        func timing(_ name: String) -> SpeedTiming? {
            lock.lock(); defer { lock.unlock() }; return timings[name]
        }
        func diag(_ name: String) -> [String] {
            lock.lock(); defer { lock.unlock() }; return diags[name] ?? []
        }
    }
    // 只 resume 一次的盒子：正常结果和看门狗超时谁先到谁算
    final class SpeedOnceBox {
        private let lock = NSLock()
        private var done = false
        private var cont: CheckedContinuation<SpeedOutcome, Never>?
        func set(_ c: CheckedContinuation<SpeedOutcome, Never>) {
            lock.lock(); cont = c; lock.unlock()
        }
        @discardableResult
        func resume(_ outcome: SpeedOutcome) -> Bool {
            lock.lock()
            if done { lock.unlock(); return false }
            done = true; let c = cont; cont = nil
            lock.unlock()
            c?.resume(returning: outcome)
            return true
        }
    }
    func speedTest(cn: Bool, settings: Settings, gen: Int, running: Bool) async -> SpeedOutcome {
        // 桥到真线程：同步 curl 全程不在协作线程池里跑，不堵界面/任务。
        // 硬看门狗 10 秒：国内/国外整轮最多 10 秒，不通就显示不通，
        // 请求发不出去/线程卡死也必须返回，绝不无限测速中（Wu 定）。
        let box = SpeedOnceBox()
        Thread.detachNewThread { [self] in
            Thread.sleep(forTimeInterval: 10)
            // 先抢 resume，抢到才杀进程，避免误杀下一轮测速
            if !speedIsCancelled(gen),
               box.resume(SpeedOutcome(ms: nil,
                    detail: (cn ? "🇨🇳 国内测速" : "🌍 国外测速") + "：不通（10 秒无结果，请求发不出去或网络不通）")) {
                cancelSpeed(ifGen: gen)
            }
        }
        return await withCheckedContinuation { (cont: CheckedContinuation<SpeedOutcome, Never>) in
            box.set(cont)
            Thread.detachNewThread { [self] in
                box.resume(speedTestSync(cn: cn, settings: settings, gen: gen, running: running))
            }
        }
    }
    // v1.21 国内照 Mac App 版 v1.07 speed_cn() 实际做法全部翻：
    // ping 223.5.5.5 / 119.29.29.29（-c 2 -W 1000，取 avg）+
    // 阿里/清华/腾讯/npmmirror 四镜像各下 10MB（Range，--noproxy *
    // 直连，取最快），明细文案与 App 版一字不差。App 版整轮约 26 秒，
    // Wu 定限 10 秒：ping 与下载全部并行一起跑，9 秒杀剩余、10 秒
    // 硬看门狗，不通显示不通。标题毫秒取第一个 ping（照 App 版正则
    // 取文中第一个 ms），ping 不通才取下载 MB/s。
    final class CnBox {
        private let lock = NSLock()
        private var pings: [String: Double] = [:]
        private var downs: [(String, Double, Double)] = []
        func setPing(_ host: String, _ ms: Double?) {
            lock.lock(); if let ms = ms { pings[host] = ms }; lock.unlock()
        }
        func ping(_ host: String) -> Double? {
            lock.lock(); defer { lock.unlock() }; return pings[host]
        }
        func addDown(_ name: String, _ mbps: Double, _ dt: Double) {
            lock.lock(); downs.append((name, mbps, dt)); lock.unlock()
        }
        func downloads() -> [(String, Double, Double)] {
            lock.lock(); defer { lock.unlock() }; return downs
        }
    }
    private func pingProbe(_ host: String, gen: Int) -> Double? {
        let (_, out) = runProc("/sbin/ping", ["-c", "2", "-W", "1000", host], gen: gen, seconds: 6)
        guard let re = try? NSRegularExpression(pattern: "avg[^=]*= [0-9.]+/([0-9.]+)/"),
              let m = re.firstMatch(in: out, range: NSRange(out.startIndex..., in: out)),
              let r = Range(m.range(at: 1), in: out) else { return nil }
        return Double(out[r])
    }
    private func cnDownload(_ name: String, _ url: String, gen: Int, box: CnBox) {
        // 照 App 版 _cn_speed_one：各下 10MB，只改 max-time 20→8 适配 10 秒限
        let bytes = 10 * 1024 * 1024
        let args = ["-sL", "-o", "/dev/null", "--noproxy", "*",
                    "--connect-timeout", "5", "--max-time", "8",
                    "-r", "0-\(bytes - 1)",
                    "-w", "%{http_code} %{size_download} %{time_total}", url]
        let (_, out) = runProc("/usr/bin/curl", args, gen: gen, seconds: 9)
        let p = out.split(separator: " ").compactMap { Double($0) }
        if p.count >= 3, Int(p[0]) == 200 || Int(p[0]) == 206,
           p[1] >= Double(bytes) * 0.9, p[2] > 0 {
            box.addDown(name, p[1] / 1048576.0 / p[2], p[2]); return
        }
        box.addDown(name, 0, 0)
    }
    private func speedTestSync(cn: Bool, settings: Settings, gen: Int, running: Bool) -> SpeedOutcome {
        if cn {
            let hosts = ["223.5.5.5", "119.29.29.29"]
            let sources: [(String, String)] = [
                ("阿里云镜像", "https://mirrors.aliyun.com/nodejs-release/v20.18.0/node-v20.18.0-darwin-arm64.tar.gz"),
                ("清华镜像", "https://mirrors.tuna.tsinghua.edu.cn/nodejs-release/v20.18.0/node-v20.18.0-darwin-arm64.tar.gz"),
                ("腾讯云镜像", "https://mirrors.cloud.tencent.com/nodejs-release/v20.18.0/node-v20.18.0-darwin-arm64.tar.gz"),
                ("npmmirror", "https://registry.npmmirror.com/-/binary/node/v20.18.0/node-v20.18.0-darwin-arm64.tar.gz")]
            let box = CnBox()
            let group = DispatchGroup()
            for host in hosts {
                group.enter()
                Thread.detachNewThread { [self] in
                    box.setPing(host, pingProbe(host, gen: gen)); group.leave()
                }
            }
            for src in sources {
                group.enter()
                Thread.detachNewThread { [self] in
                    cnDownload(src.0, src.1, gen: gen, box: box); group.leave()
                }
            }
            let waitResult = group.wait(timeout: .now() + 9)
            let userCancelled = speedIsCancelled(gen)
            if waitResult == .timedOut && !userCancelled { cancelSpeed(ifGen: gen) }
            if userCancelled { return SpeedOutcome(ms: nil, detail: "") }
            var lines = ["🇨🇳 国内测速（直连，不走代理/TUN）"]
            for host in hosts {
                if let ms = box.ping(host) {
                    lines.append(String(format: "延迟 %@：%.3f ms", host, ms))
                } else { lines.append("延迟 \(host)：不通") }
            }
            lines.append("正在测国内下载（多源各 10MB，取最快）...")
            let ok = box.downloads().filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
            if !ok.isEmpty {
                for d in ok {
                    lines.append(String(format: "%@：%.2f MB/s（约 %.1f Mbps），用时 %.1f 秒",
                                        d.0, d.1, d.1 * 8, d.2))
                }
                lines.append(String(format: "国内下载速度（最快源）：%.2f MB/s（约 %.1f Mbps）",
                                    ok[0].1, ok[0].1 * 8))
            } else {
                lines.append("下载测速失败：国内测速源都连不上/超时，检查网络")
            }
            let pingMs = box.ping(hosts[0]) ?? box.ping(hosts[1])
            if let pingMs = pingMs {
                return SpeedOutcome(ms: Int(pingMs.rounded()), detail: lines.joined(separator: "\n"))
            }
            if let best = ok.first {
                return SpeedOutcome(ms: nil, detail: lines.joined(separator: "\n"),
                                    headline: String(format: "%.2f MB/s", best.1))
            }
            return SpeedOutcome(ms: nil, detail: lines.joined(separator: "\n"), headline: "不通")
        }
        // v1.23 国外照 Clash Verge 内核测法（Wu 定再写一版）：
        // 不 ping、不下载、不自己发小包。调 mihomo 控制接口
        // GET /proxies/{当前节点}/delay?url=http://cp.cloudflare.com/generate_204&timeout=毫秒
        // 内核自己经节点发 HEAD 测延迟返回毫秒（Verge 默认地址/口径）。
        // 当前节点从 GLOBAL 的 now 逐层解析到最终节点，节点名严格编码，
        // 控制接口走无代理 session + Bearer 密码（v1.18 已修端口/密码/编码）。
        // Wu 限整轮 10 秒：解析+第一次+重试一次全在 10 秒预算内，
        // 第一次失败/超时自动重试一次，两次都不通显示不通，不无限转。
        if !running {
            return SpeedOutcome(ms: nil,
                detail: "🌍 国外测速（内核测速，照 Clash Verge）\n内核还没启动，先打开首页系统代理或虚拟网卡开关再测",
                headline: "未启动")
        }
        let deadline = Date().addingTimeInterval(9.5)
        var lines = ["🌍 国外测速（内核测速，照 Clash Verge：内核经节点测延迟）"]
        // 1) 解析当前节点：GLOBAL -> now -> now ... -> 最终节点
        let proxiesResult = controllerSync("GET", "/proxies", settings: settings,
                                           timeout: 2, gen: gen)
        if speedIsCancelled(gen) { return SpeedOutcome(ms: nil, detail: "") }
        guard let proxies = proxiesResult.0?["proxies"] as? [String: Any] else {
            lines.append("连不上内核控制接口：" + (proxiesResult.1 ?? "无响应"))
            lines.append("检查：内核是否在跑、控制端口/密码是否与配置一致")
            return SpeedOutcome(ms: nil, detail: lines.joined(separator: "\n"), headline: "不通")
        }
        var chain: [String] = []
        var node = "GLOBAL"
        var visited = Set<String>()
        while let item = proxies[node] as? [String: Any],
              let now = item["now"] as? String, !now.isEmpty,
              now != node, !visited.contains(now) {
            visited.insert(node)
            chain.append(node)
            node = now
            if chain.count >= 10 { break }
        }
        if chain.isEmpty {
            lines.append("当前节点：\(node)")
        } else {
            lines.append("当前节点：\(node)（" + (chain + [node]).joined(separator: " → ") + "）")
        }
        lines.append("测速地址：http://cp.cloudflare.com/generate_204")
        // 2) 内核 delay：第一次失败/超时重试一次（照 Verge），总预算 10 秒内
        let enc = pathEncode(node)
        var lastError = ""
        for attempt in 1...2 {
            if speedIsCancelled(gen) { return SpeedOutcome(ms: nil, detail: "") }
            let remain = deadline.timeIntervalSinceNow
            if remain < 1 {
                lines.append("第 \(attempt) 次：没时间了（整轮限 10 秒）")
                break
            }
            // 第一次最多 4.5 秒，给重试留时间；第二次用完剩余预算
            let budget = attempt == 1 ? min(4.5, remain - 0.3) : remain - 0.3
            let kernelTimeout = max(500, Int((budget - 0.4) * 1000))
            let path = "/proxies/\(enc)/delay?url=http%3A%2F%2Fcp.cloudflare.com%2Fgenerate_204&timeout=\(kernelTimeout)"
            let started = Date()
            let result = controllerSync("GET", path, settings: settings,
                                        timeout: budget, gen: gen)
            if speedIsCancelled(gen) { return SpeedOutcome(ms: nil, detail: "") }
            let elapsed = Date().timeIntervalSince(started)
            if let ms = (result.0?["delay"] as? NSNumber)?.intValue, ms > 0 {
                lines.append(attempt == 1
                    ? "第 1 次：\(ms) ms"
                    : "第 2 次（重试）：\(ms) ms")
                lines.append("结果：\(ms) ms（内核经节点测的延迟，通不代表虚拟网卡通）")
                return SpeedOutcome(ms: ms, detail: lines.joined(separator: "\n"))
            }
            lastError = result.1 ?? "内核返回无延迟（节点不通或超时）"
            let label = attempt == 1 ? "第 1 次" : "第 2 次（重试）"
            lines.append(String(format: "%@：不通（%.1f 秒，%@）", label, elapsed, lastError))
        }
        lines.append("结果：不通（两次都没测到，节点不可用或超时）")
        return SpeedOutcome(ms: nil, detail: lines.joined(separator: "\n"), headline: "不通")
    }
    // 同步桥：真线程里等控制接口结果（URLSession 异步挂起不堵协作池），
    // 取消/超时立即返回，旧结果靠代次作废。结果盒子锁保护不捕获 var。
    final class ControllerBox {
        private let lock = NSLock()
        private var value: ([String: Any]?, String?)?
        func set(_ v: ([String: Any]?, String?)) {
            lock.lock(); value = v; lock.unlock()
        }
        func get() -> ([String: Any]?, String?)? {
            lock.lock(); defer { lock.unlock() }; return value
        }
    }
    private func controllerSync(_ method: String, _ path: String, settings: Settings,
                                timeout: Double, gen: Int) -> ([String: Any]?, String?) {
        let box = ControllerBox()
        Task { [self] in
            box.set(await controllerDetailed(method, path, settings: settings, timeout: timeout))
        }
        let deadline = Date().addingTimeInterval(timeout + 0.1)
        while Date() < deadline {
            if speedIsCancelled(gen) { return (nil, "已取消") }
            if let v = box.get() { return v }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return (nil, "等内核控制接口超时")
    }
    // 单次 curl 探测（照 App 版 _curl）：port 非 nil 经代理端口，
    // nil 直连 --noproxy *（绕系统代理，开虚拟网卡时走 TUN）。
    // 在真线程里同步跑 curl：输出写临时文件不用 Pipe（管道写端被
    // 子进程继承时等不到 EOF 会挂）；登记进程，取消/超时立即杀。
    private func runProc(_ path: String, _ args: [String], gen: Int, seconds: Double) -> (Int32, String) {
        let tmp = NSTemporaryDirectory() + "xiaomaomi-curl-" + UUID().uuidString + ".txt"
        FileManager.default.createFile(atPath: tmp, contents: nil)
        guard let handle = FileHandle(forWritingAtPath: tmp) else { return (-1, "") }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        proc.standardOutput = handle
        proc.standardError = FileHandle.nullDevice
        proc.standardInput = FileHandle.nullDevice
        speedLock.lock(); speedProcs.append(proc); speedLock.unlock()
        defer {
            speedLock.lock(); speedProcs.removeAll { $0 === proc }; speedLock.unlock()
            try? handle.close()
            try? FileManager.default.removeItem(atPath: tmp)
        }
        do { try proc.run() } catch { return (-1, "") }
        let deadline = Date().addingTimeInterval(seconds)
        while proc.isRunning {
            if speedIsCancelled(gen) || Date() > deadline { proc.terminate(); break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        // terminate 后还不退就强杀，waitUntilExit 绝不无限等
        let killDeadline = Date().addingTimeInterval(1)
        while proc.isRunning && Date() < killDeadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            #if canImport(Darwin)
            Darwin.kill(proc.processIdentifier, SIGKILL)
            #endif
        }
        proc.waitUntilExit()
        let out = (try? String(contentsOfFile: tmp, encoding: .utf8)) ?? ""
        return (proc.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines))
    }
    // 节点名严格编码：urlPathAllowed 不编码 / # ?，节点名带这些字符
    // 路径就断了（v1.18 修，allDelays/整组测速/选节点同改）
    func pathEncode(_ v: String) -> String {
        v.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics
            .union(CharacterSet(charactersIn: "-._~"))) ?? v
    }
    func allDelays(settings: Settings) async -> [String:Int] {
        let gs = await proxyGroups(settings: settings)
        let groupNames = Set(gs.map { $0.name })
        var seen = Set<String>(); var names: [String] = []
        for g in gs { for n in g.all where !groupNames.contains(n) && !seen.contains(n) {
            seen.insert(n); names.append(n)
        } }
        if !names.contains("DIRECT") { names.append("DIRECT") }
        var out: [String:Int] = [:]
        // 分批并发最多 10 个（照 Clash Verge），节点多时不打爆控制接口
        for chunkStart in stride(from: 0, to: names.count, by: 10) {
        let chunk = Array(names[chunkStart..<min(chunkStart + 10, names.count)])
        await withTaskGroup(of: (String, Int?).self) { group in
            for name in chunk {
                group.addTask { [self] in
                    let enc = pathEncode(name)
                    let path = "/proxies/\(enc)/delay?url=https%3A%2F%2Fwww.gstatic.com%2Fgenerate_204&timeout=5000"
                    let d = await controller("GET", path, settings: settings)
                    return (name, (d?["delay"] as? NSNumber)?.intValue)
                }
            }
            for await (name, ms) in group { if let ms = ms, ms > 0 { out[name] = ms } }
        }
        }
        return out
    }
    func closeAllConnections(settings: Settings) async {
        _ = await controller("DELETE", "/connections", settings: settings)
    }

    // MARK: 配置文件
    func listConfigFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: filesDir)) ?? [])
            .filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".yml") }
            .sorted()
    }
    func importConfig(from url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.lastPathComponent
        let dst = filesDir + "/" + name
        if FileManager.default.fileExists(atPath: dst) {
            try FileManager.default.removeItem(atPath: dst)
        }
        try FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: dst))
        return name
    }
    func deleteConfig(_ name: String) throws {
        let safe = (name as NSString).lastPathComponent
        guard safe == name, !safe.isEmpty else { throw CoreError.msg("文件名不正确") }
        try FileManager.default.removeItem(atPath: filesDir + "/" + safe)
    }
    func downloadSubscription(url: String) async throws -> String {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard let parsed = URL(string: u), u.hasPrefix("http") else {
            throw CoreError.msg("订阅地址不正确，先在文件订阅页填订阅地址")
        }
        var req = URLRequest(url: parsed)
        req.setValue("clash.meta", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, data.count > 100 else {
            throw CoreError.msg("订阅下载失败，检查订阅地址和网络")
        }
        // 校验像 Clash 配置才替换，下载到网页/空内容不覆盖好订阅
        let text = String(data: data, encoding: .utf8) ?? ""
        guard text.contains("proxies:") || text.contains("proxy-providers:")
                || text.contains("proxy-groups:") else {
            throw CoreError.msg("订阅内容不对（不是配置文件），旧订阅没动")
        }
        let name = "订阅.yaml"
        let dst = filesDir + "/" + name
        let bak = dst + ".bak"
        let hadOld = FileManager.default.fileExists(atPath: dst)
        if hadOld {
            try? FileManager.default.removeItem(atPath: bak)
            try? FileManager.default.copyItem(atPath: dst, toPath: bak)
        }
        do {
            try data.write(to: URL(fileURLWithPath: dst), options: .atomic)
        } catch {
            if hadOld { try? FileManager.default.copyItem(atPath: bak, toPath: dst) }
            throw error
        }
        return name
    }

    // MARK: runtime 生成（配置文件优先，只补缺的必需项）
    private func regex(_ pattern: String, in text: String) -> String? {
        guard let r = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]),
              let m = r.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1,
              let range = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
    }
    private func hasTop(_ key: String, in text: String) -> Bool {
        regex("^\(key)\\s*:(.*)$", in: text) != nil
    }
    private func topScalar(_ key: String, in text: String) -> String? {
        guard var v = regex("^\(key)\\s*:\\s*([^#\\n]*?)\\s*$", in: text), !v.isEmpty else { return nil }
        // v1.18：YAML 值带引号（secret: 'xxx' 很常见）要剥掉，旧版原样
        // 拿去当 Bearer 密码，控制接口一直 401，delay 测速全失败
        if v.count >= 2, (v.hasPrefix("'") && v.hasSuffix("'")) || (v.hasPrefix("\"") && v.hasSuffix("\"")) {
            v = String(v.dropFirst().dropLast())
        }
        return v.isEmpty ? nil : v
    }
    private func portOf(_ v: String?) -> Int? {
        guard let v = v, let p = Int(v.split(separator: ":").last ?? "") else { return nil }
        return (1...65535).contains(p) ? p : nil
    }
    func effectiveProxyPort(settings: Settings) -> Int {
        let text = (try? String(contentsOfFile: runtimePath, encoding: .utf8)) ?? ""
        return portOf(topScalar("mixed-port", in: text))
            ?? portOf(topScalar("port", in: text)) ?? settings.mixedPort
    }
    func effectiveCtrlPort(settings: Settings) -> Int {
        let text = (try? String(contentsOfFile: runtimePath, encoding: .utf8)) ?? ""
        return portOf(topScalar("external-controller", in: text)) ?? settings.panelPort
    }
    private func effectiveSecret(settings: Settings) -> String {
        let text = (try? String(contentsOfFile: runtimePath, encoding: .utf8)) ?? ""
        return topScalar("secret", in: text) ?? settings.secret
    }

    /// 字段续行结束下标（块式列表/嵌套块）：缩进更深的行或同缩进列表项
    private func fieldContinuationEnd(_ lines: [String], _ idx: Int, _ indent: Int) -> Int {
        var j = idx + 1
        while j < lines.count {
            let line = lines[j]
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                var k = j + 1
                while k < lines.count && lines[k].trimmingCharacters(in: .whitespaces).isEmpty { k += 1 }
                if k < lines.count {
                    let ind = lines[k].prefix(while: { $0 == " " || $0 == "\t" }).count
                    let stripped = lines[k].trimmingCharacters(in: .whitespaces)
                    if ind > indent || (ind >= indent && stripped.hasPrefix("- ")) {
                        j = k; continue
                    }
                }
                break
            }
            let ind = line.prefix(while: { $0 == " " || $0 == "\t" }).count
            let stripped = line.trimmingCharacters(in: .whitespaces)
            if ind > indent || (ind >= indent && stripped.hasPrefix("- ")) {
                j += 1; continue
            }
            break
        }
        return j
    }
    /// 块式顶层段内设字段（改已有行，没有就插到段首）；流式 {..} 段不硬改
    /// v1.07 同步 Mac App 版 v1.04：dns-hijack/route-exclude-address/
    /// nameserver 等在用户配置里是块式列表，旧版只换字段行、留下
    /// 「- any:53」孤儿列表项，runtime.yaml 非法、内核 test failed
    /// 拒绝启动、TUN 开关弹回。覆盖时连续行一起换掉。
    private func setBlockField(_ text: String, block: String, field: String, value: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: {
            $0.range(of: "^\(block)\\s*:\\s*$", options: .regularExpression) != nil
        }) else { return text }
        var i = start + 1
        while i < lines.count {
            let line = lines[i]
            if !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") && !line.hasPrefix("- ") { break }
            if line.range(of: "^[ \\t]+\(field)\\s*:", options: .regularExpression) != nil {
                let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                let end = fieldContinuationEnd(lines, i, indent)
                lines.replaceSubrange(i..<end, with: ["  \(field): \(value)"])
                return lines.joined(separator: "\n")
            }
            i += 1
        }
        lines.insert("  \(field): \(value)", at: start + 1)
        return lines.joined(separator: "\n")
    }
    private func blockHasField(_ text: String, block: String, field: String) -> Bool {
        var inBlock = false
        for line in text.components(separatedBy: "\n") {
            if line.range(of: "^\(block)\\s*:", options: .regularExpression) != nil { inBlock = true; continue }
            if inBlock {
                if !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") && !line.hasPrefix("- ") { break }
                if line.range(of: "^[ \\t]+\(field)\\s*:", options: .regularExpression) != nil { return true }
                if line.contains("\(field):") { return true } // 流式写法
            }
        }
        return false
    }

    private func blockFieldValue(_ text: String, block: String, field: String) -> String? {
        let all = text.components(separatedBy: "\n")
        var inBlock = false
        for (idx, line) in all.enumerated() {
            if line.range(of: "^\(block)\\s*:", options: .regularExpression) != nil {
                inBlock = true
                if line.contains("{") { // 流式 dns: {enable: true, ...}
                    return regex("\(field)\\s*:\\s*(\\[[^\\]]*\\]|[^,}]+)", in: line)
                }
                continue
            }
            if inBlock {
                if !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") && !line.hasPrefix("- ") { break }
                if let v = regex("^[ \\t]+\(field)\\s*:[ \\t]*(\\S.*?)\\s*$", in: line) { return v }
                // v1.07 块式列表：字段行无值，收集下面「- item」返回 [a, b]，
                // 否则合并 route-exclude/补 DNS 时读不到配置原有项
                if line.range(of: "^[ \\t]+\(field)\\s*:\\s*$", options: .regularExpression) != nil {
                    let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                    let end = fieldContinuationEnd(all, idx, indent)
                    var items: [String] = []
                    if idx + 1 < end {
                        for cont in all[(idx + 1)..<end] {
                            if let item = regex("^[ \\t]*-[ \\t]+(.+?)\\s*$", in: cont) {
                                items.append(item.trimmingCharacters(
                                    in: CharacterSet(charactersIn: " '\"")))
                            }
                        }
                    }
                    return items.isEmpty ? nil : "[" + items.joined(separator: ", ") + "]"
                }
            }
        }
        return nil
    }
    private func listItems(_ v: String?) -> [String] {
        guard let v = v else { return [] }
        let inner = v.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return inner.split(separator: ",")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) }
            .filter { !$0.isEmpty }
    }
    /// DNS 列表补国内直连兜底（只补不删）：DoH-only 时节点/DNS 死循环
    private func ensureDnsList(_ text: String, field: String, front: Bool) -> String {
        let cn = ["223.5.5.5", "119.29.29.29"]
        var items = listItems(blockFieldValue(text, block: "dns", field: field))
        let missing = cn.filter { !items.contains($0) }
        items = front ? missing + items : items + missing
        return setBlockField(text, block: "dns", field: field,
                             value: "[" + items.joined(separator: ", ") + "]")
    }
    private func stripBlockField(_ text: String, block: String, field: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var inBlock = false
        var skipIndent: Int? = nil
        var out: [String] = []
        for line in lines {
            if line.range(of: "^\(block)\\s*:", options: .regularExpression) != nil { inBlock = true; out.append(line); continue }
            if inBlock && !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") { inBlock = false }
            if inBlock && line.range(of: "^[ \\t]+\(field)\\s*:", options: .regularExpression) != nil {
                // v1.07 连块式续行一起删，不留孤儿列表项
                let indent = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                skipIndent = indent
                continue
            }
            if let si = skipIndent {
                let ind = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                let stripped = line.trimmingCharacters(in: .whitespaces)
                if stripped.isEmpty || ind > si || (ind >= si && stripped.hasPrefix("- ")) {
                    if !stripped.isEmpty { continue }
                    continue
                }
                skipIndent = nil
            }
            out.append(line)
        }
        lines = out
        return lines.joined(separator: "\n")
    }
    /// 内置规则集复制到数据目录（原版此前漏了：29 个 MRS 在线拉 GitHub
    /// EOF 拖启动/规则为空，国外流量走兜底直连打不开）
    func ensureBundledRuleset() {
        guard let res = ProcessInfo.processInfo.environment["XIAOMAOMI_RESOURCES"] ?? Bundle.main.resourcePath else { return }
        let fm = FileManager.default
        let srcDir = res + "/cores/ruleset"
        let dstDir = home + "/ruleset"
        try? fm.createDirectory(atPath: dstDir + "/bundled", withIntermediateDirectories: true)
        let cnSrc = srcDir + "/xiaomaomi-cn-ip.mrs"
        let cnDst = dstDir + "/xiaomaomi-cn-ip.mrs"
        if fm.fileExists(atPath: cnSrc) && !fm.fileExists(atPath: cnDst) {
            try? fm.copyItem(atPath: cnSrc, toPath: cnDst)
        }
        let bundled = (try? fm.contentsOfDirectory(atPath: srcDir + "/bundled")) ?? []
        for name in bundled where name.hasSuffix(".mrs") {
            let dst = dstDir + "/bundled/" + name
            if !fm.fileExists(atPath: dst) {
                try? fm.copyItem(atPath: srcDir + "/bundled/" + name, toPath: dst)
            }
        }
    }
    /// http 规则集改走内置本地 MRS（照 Mac App 版 _localize_rule_providers）
    private func localizeRuleProviders(_ text: String) -> String {
        guard text.contains("rule-providers") else { return text }
        ensureBundledRuleset()
        var out: [String] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        var inRp = false
        while i < lines.count {
            let line = lines[i]
            if line.range(of: "^rule-providers\\s*:", options: .regularExpression) != nil {
                inRp = true; out.append(line); i += 1; continue
            }
            if inRp && !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") && !line.hasPrefix("-") { inRp = false }
            if inRp, let name = regex("^  ([^\\s:#][^:]*):\\s*$", in: line) {
                var j = i + 1
                var block: [String] = []
                while j < lines.count {
                    let l = lines[j]
                    let indent = l.prefix(while: { $0 == " " }).count
                    if !l.trimmingCharacters(in: .whitespaces).isEmpty && indent <= 2 { break }
                    block.append(l); j += 1
                }
                let joined = block.joined(separator: "\n")
                if let fn = bundledMrsName(joined), joined.contains("http") || joined.contains("<<") {
                    let behavior = fn.hasPrefix("geoip-") ? "ipcidr" : "domain"
                    out.append("  \(name):")
                    out.append("    type: file")
                    out.append("    behavior: \(behavior)")
                    out.append("    format: mrs")
                    out.append("    path: ./ruleset/bundled/\(fn)")
                } else {
                    out.append(line)
                    out.append(contentsOf: block)
                }
                i = j
                continue
            }
            if inRp, let name = regex("^  ([^\\s:#][^:]*):\\s*\\{", in: line),
               let fn = bundledMrsName(line), line.contains("http") || line.contains("<<") {
                let behavior = fn.hasPrefix("geoip-") ? "ipcidr" : "domain"
                out.append("  \(name):")
                out.append("    type: file")
                out.append("    behavior: \(behavior)")
                out.append("    format: mrs")
                out.append("    path: ./ruleset/bundled/\(fn)")
                i += 1
                continue
            }
            out.append(line); i += 1
        }
        return out.joined(separator: "\n")
    }
    private func bundledMrsName(_ text: String) -> String? {
        guard let kind = regex("/geo/(geosite|geoip)/", in: text),
              let name = regex("/geo/(?:geosite|geoip)/([^/]+)\\.mrs", in: text) else { return nil }
        let fn = "\(kind)-\(name).mrs"
        let path = home + "/ruleset/bundled/" + fn
        return FileManager.default.fileExists(atPath: path) ? fn : nil
    }
    /// 国内 IP 排除集 provider（绕过大陆：国内 IP 不进 TUN）
    private func injectCnProvider(_ text: String) -> String {
        if text.contains("xiaomaomi-cn-ip:") { return text }
        ensureBundledRuleset()
        let entry = """
          xiaomaomi-cn-ip:
            type: file
            behavior: ipcidr
            format: mrs
            path: ./ruleset/xiaomaomi-cn-ip.mrs
        """
        if let r = text.range(of: "(?m)^rule-providers\\s*:\\s*$", options: .regularExpression) {
            var t = text
            t.insert(contentsOf: "\n" + entry, at: r.upperBound)
            return t
        }
        return text + "\nrule-providers:\n" + entry + "\n"
    }

    func generateRuntime(settings: Settings) throws {
        guard !settings.startup.isEmpty else {
            throw CoreError.msg("还没导入配置文件，先到文件订阅页导入或更新订阅")
        }
        var text = try String(contentsOfFile: filesDir + "/" + settings.startup, encoding: .utf8)
        // 剥 external-ui 防双面板（历史问题）
        text = text.components(separatedBy: "\n")
            .filter { $0.range(of: "^external-ui", options: .regularExpression) == nil }
            .joined(separator: "\n")
        var head = ""
        let mixedPort = (1...65535).contains(settings.mixedPort) ? settings.mixedPort : 7890
        let panelPort = (1...65535).contains(settings.panelPort) ? settings.panelPort : 9091
        if !hasTop("mixed-port", in: text) && !hasTop("port", in: text) {
            head += "mixed-port: \(mixedPort)\n"
        }
        if !hasTop("external-controller", in: text) {
            head += "external-controller: 127.0.0.1:\(panelPort)\n"
        }
        if !hasTop("secret", in: text) && !settings.secret.isEmpty {
            let esc = settings.secret.replacingOccurrences(of: "'", with: "''")
            head += "secret: '\(esc)'\n"
        }
        if !hasTop("allow-lan", in: text) { head += "allow-lan: \(settings.allowLan)\n" }
        if !hasTop("mode", in: text) {
            head += "mode: \(["rule", "direct", "global"].contains(settings.runMode) ? settings.runMode : "rule")\n"
        }
        if !hasTop("log-level", in: text) {
            head += "log-level: \(["debug", "info", "warning", "error", "silent"].contains(settings.logLevel) ? settings.logLevel : "warning")\n"
        }
        text = head + text
        // v1.05 照 Mac App 版 v1.03 修 TUN 上不了网：系统 DNS 是路由器
        // 10.0.0.1，10/8 在 route-exclude 里，DNS 不进 TUN、劫持不到、
        // fake-ip 不生效，国外域名拿真实 IP 直连被挡（测速走代理端口
        // 却通）。TUN 时 dns.listen 强制 53 + 系统 DNS 切 127.0.0.1
        // （备份/恢复见 setSystemDnsTun），dns-hijack 保留兜底。
        let dnsPort = settings.tunOn ? 53 : 1053
        if !hasTop("dns", in: text) && (settings.dnsOverride || settings.tunOn) {
            text += """

            dns:
              enable: true
              listen: 0.0.0.0:\(dnsPort)
              enhanced-mode: fake-ip
              respect-rules: false
              fake-ip-range: \(settings.dnsFakeIp)
              fake-ip-filter: ['*.lan', '*.local', '*.home.arpa', '+.msftconnecttest.com', '+.msftncsi.com', '*.in-addr.arpa']
              default-nameserver: [223.5.5.5, 119.29.29.29]
              proxy-server-nameserver: [223.5.5.5, 119.29.29.29]
              direct-nameserver: [223.5.5.5, 119.29.29.29]
              nameserver: [\(settings.dnsCn)]
              fallback: [\(settings.dnsForeign), 223.5.5.5, 119.29.29.29]
            """
        } else if hasTop("dns", in: text) && (settings.dnsOverride || settings.tunOn) {
            text = setBlockField(text, block: "dns", field: "enable", value: "true")
            let curListen = blockFieldValue(text, block: "dns", field: "listen")
            let curPort = portOf(curListen)
            // TUN 必须 53（系统 DNS 切 127.0.0.1 只认 53）；普通模式
            // 残留 53 且非常驻 root 时改 1053（普通用户绑不了 53）
            if settings.tunOn || curPort == nil || (curPort == 53 && !serviceRunning()) {
                text = setBlockField(text, block: "dns", field: "listen",
                                     value: "0.0.0.0:\(dnsPort)")
            }
            // respect-rules 必须关（DNS 查询走代理规则=DoH 死循环）
            text = setBlockField(text, block: "dns", field: "respect-rules", value: "false")
            // TUN 强制 fake-ip（redir-host 时域名规则靠嗅探，嗅不到全走兜底）
            if settings.tunOn {
                text = setBlockField(text, block: "dns", field: "enhanced-mode", value: "fake-ip")
            } else if !blockHasField(text, block: "dns", field: "enhanced-mode") {
                text = setBlockField(text, block: "dns", field: "enhanced-mode", value: "fake-ip")
            }
            if !blockHasField(text, block: "dns", field: "fake-ip-range") {
                text = setBlockField(text, block: "dns", field: "fake-ip-range",
                                     value: settings.dnsFakeIp)
            }
            if !blockHasField(text, block: "dns", field: "fake-ip-filter")
                && !blockHasField(text, block: "dns", field: "fake-ip-filter-mode") {
                text = setBlockField(text, block: "dns", field: "fake-ip-filter",
                    value: "['*.lan', '*.local', '*.home.arpa', '+.msftconnecttest.com', '+.msftncsi.com', '*.in-addr.arpa']")
            }
            if settings.dnsOverride {
                // 国内直连兜底只补不删（DoH-only 死循环，历史问题）
                text = ensureDnsList(text, field: "default-nameserver", front: true)
                text = ensureDnsList(text, field: "proxy-server-nameserver", front: true)
                text = ensureDnsList(text, field: "direct-nameserver", front: true)
                text = ensureDnsList(text, field: "nameserver", front: false)
                text = ensureDnsList(text, field: "fallback", front: false)
            }
        }
        // TUN 必需例外强制（配置文件优先的例外，不强制 TUN 形同虚设）
        if !hasTop("tun", in: text) {
            text += "\n\ntun:\n  enable: \(settings.tunOn)\n"
        }
        text = setBlockField(text, block: "tun", field: "enable", value: "\(settings.tunOn)")
        if !settings.tunOn {
            // v1.07 内核对关着的 tun 也校验 stack/device，普通模式也清
            let cfgStack = blockFieldValue(text, block: "tun", field: "stack") ?? ""
            if !cfgStack.isEmpty && !["system", "gvisor", "mixed"].contains(cfgStack) {
                text = setBlockField(text, block: "tun", field: "stack", value: "mixed")
            }
            let cfgDev = blockFieldValue(text, block: "tun", field: "device") ?? ""
            if !cfgDev.isEmpty && cfgDev.range(of: "^utun[0-9]+$", options: .regularExpression) == nil {
                text = stripBlockField(text, block: "tun", field: "device")
            }
        }
        if settings.tunOn {
            let stack = ["system", "gvisor", "mixed"].contains(settings.tunStack)
                ? settings.tunStack : "mixed"
            let cfgStack = blockFieldValue(text, block: "tun", field: "stack") ?? ""
            if cfgStack.isEmpty || !["system", "gvisor", "mixed"].contains(cfgStack) {
                text = setBlockField(text, block: "tun", field: "stack", value: stack)
            }
            // 配置 device 在 Mac 不合法（路由器写法）剥掉，内核自动选 utun
            let cfgDev = blockFieldValue(text, block: "tun", field: "device") ?? ""
            if !cfgDev.isEmpty && cfgDev.range(of: "^utun[0-9]+$", options: .regularExpression) == nil {
                text = stripBlockField(text, block: "tun", field: "device")
            }
            text = setBlockField(text, block: "tun", field: "auto-route",
                                 value: "\(settings.tunAutoRoute)")
            if !blockHasField(text, block: "tun", field: "strict-route") {
                text = setBlockField(text, block: "tun", field: "strict-route",
                                     value: "\(settings.tunStrictRoute)")
            }
            text = setBlockField(text, block: "tun", field: "auto-detect-interface",
                                 value: "\(settings.tunAutoDetect)")
            let hijack = settings.tunHijack.trimmingCharacters(in: .whitespaces)
            let hijackOk = hijack.range(of: "^[A-Za-z0-9_.:-]+$", options: .regularExpression) != nil
            text = setBlockField(text, block: "tun", field: "dns-hijack",
                                 value: "[\(hijackOk && !hijack.isEmpty ? hijack : "any:53")]")
            let wantDev = settings.tunDevice.trimmingCharacters(in: .whitespaces)
            if wantDev.range(of: "^utun[0-9]+$", options: .regularExpression) != nil {
                text = setBlockField(text, block: "tun", field: "device", value: wantDev)
            }
            if !blockHasField(text, block: "tun", field: "mtu") {
                let mtu = (576...9000).contains(settings.tunMtu) ? settings.tunMtu : 1500
                text = setBlockField(text, block: "tun", field: "mtu", value: "\(mtu)")
            }
            // route-exclude 与配置合并，剥掉让 TUN 失效的排除
            // （0.0.0.0/0 全排除、198.18 fake-ip 段排除=国外绕过 TUN）
            var excl = ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16",
                        "100.64.0.0/10", "169.254.0.0/16", "224.0.0.0/4",
                        "255.255.255.255/32"]
            let cfgExcl = listItems(blockFieldValue(text, block: "tun",
                                                    field: "route-exclude-address"))
            for x in cfgExcl where !["0.0.0.0/0", "198.18.0.0/15", "198.18.0.0/16"].contains(x) {
                if !excl.contains(x) { excl.append(x) }
            }
            for x in settings.tunExclude.split(separator: ",")
                .map({ $0.trimmingCharacters(in: .whitespaces) })
                .filter({ $0.range(of: "^[0-9.]+/[0-9]+$", options: .regularExpression) != nil })
                where !["0.0.0.0/0", "198.18.0.0/15", "198.18.0.0/16"].contains(x) {
                if !excl.contains(x) { excl.append(x) }
            }
            text = setBlockField(text, block: "tun", field: "route-exclude-address",
                                 value: "[" + excl.joined(separator: ", ") + "]")
            if !blockHasField(text, block: "tun", field: "route-exclude-address-set") {
                text = setBlockField(text, block: "tun",
                                     field: "route-exclude-address-set",
                                     value: "[xiaomaomi-cn-ip]")
                text = injectCnProvider(text)
            } else if !text.contains("xiaomaomi-cn-ip:") {
                text = injectCnProvider(text)
            }
        }
        // 规则集本地化（防在线拉 GitHub EOF 拖启动/规则为空）
        text = localizeRuleProviders(text)
        try text.write(toFile: runtimePath, atomically: true, encoding: .utf8)
    }

    // MARK: 内置内核
    func ensureBundledCore() throws {
        ensureBundledRuleset()
        if FileManager.default.fileExists(atPath: corePath),
           ((try? FileManager.default.attributesOfItem(atPath: corePath))?[.size] as? Int ?? 0) > 1_000_000 {
            return
        }
        guard let res = ProcessInfo.processInfo.environment["XIAOMAOMI_RESOURCES"] ?? Bundle.main.resourcePath else { throw CoreError.msg("找不到 App 资源目录") }
        let arch = isArm64() ? "arm64" : "amd64"
        for name in ["geoip.metadb", "geoip.dat", "geosite.dat"] {
            let src = res + "/cores/" + name
            if FileManager.default.fileExists(atPath: src),
               !FileManager.default.fileExists(atPath: home + "/" + name) {
                try? FileManager.default.copyItem(atPath: src, toPath: home + "/" + name)
            }
        }
        let plain = res + "/cores/mihomo-darwin-\(arch)"
        if FileManager.default.fileExists(atPath: corePath) {
            try? FileManager.default.removeItem(atPath: corePath)
        }
        if FileManager.default.fileExists(atPath: plain) {
            try FileManager.default.copyItem(atPath: plain, toPath: corePath)
        } else if FileManager.default.fileExists(atPath: plain + ".xz") {
            // macOS 自带 python3 解 xz（只解压一次，界面与开关全原生）
            let py = "import lzma,shutil,sys\nwith lzma.open(sys.argv[1]) as i, open(sys.argv[2],'wb') as o: shutil.copyfileobj(i,o,1048576)"
            try runProcess("/usr/bin/python3", ["-c", py, plain + ".xz", corePath])
        } else {
            throw CoreError.msg("App 里没带内核，先点更新内核下载")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: corePath)
        _ = try? runProcess("/usr/bin/xattr", ["-d", "com.apple.quarantine", corePath])
        _ = try? runProcess("/usr/bin/codesign", ["--force", "--sign", "-", corePath])
    }
    private func isArm64() -> Bool {
        var sysinfo = utsname()
        uname(&sysinfo)
        let machine = withUnsafePointer(to: &sysinfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
        return machine.contains("arm64")
    }

    @discardableResult
    func runProcess(_ path: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        if p.terminationStatus != 0 { throw CoreError.msg(text.isEmpty ? "命令失败：\(path)" : text) }
        return text
    }

    // MARK: 常驻服务
    func serviceRunning() -> Bool {
        guard FileManager.default.fileExists(atPath: serviceBin),
              FileManager.default.fileExists(atPath: servicePlist),
              let raw = try? String(contentsOfFile: statusPath, encoding: .utf8),
              raw.contains("ok-v09"),
              let t = regex("time=(\\d+)", in: raw), let ts = Double(t) else { return false }
        return abs(Date().timeIntervalSince1970 - ts) < 15
    }
    func serviceStatusText() -> String {
        if serviceRunning() { return "常驻服务：运行中" }
        if FileManager.default.fileExists(atPath: servicePlist) { return "常驻服务：已安装，没跑起来（点安装 / 修复服务）" }
        return "常驻服务：未安装（开虚拟网卡时自动装，输一次密码）"
    }
    private func serviceScript() -> String {
        // 与 v0.92 同一服务脚本：监督内核常驻、崩溃自愈、只认 run/stop
        """
        #!/bin/sh
        # 小猫咪常驻服务：监督内核常驻，崩溃自愈
        exec </dev/null
        cleanup_tun_routes() {
          _routes=$(/usr/sbin/netstat -rn -f inet 2>/dev/null | /usr/bin/grep -E '^(0/1|128/1|1|2/7|4/6|8/5|11|16/4|32/3|64/2|128/2|160/3|192/3|224/3|198\\.18/15)[[:space:]].*utun' 2>/dev/null)
          [ -z "$_routes" ] && return 0
          for _seg in 0.0.0.0/1 128.0.0.0/1 1.0.0.0/8 2.0.0.0/7 4.0.0.0/6 8.0.0.0/5 11.0.0.0/8 16.0.0.0/4 32.0.0.0/3 64.0.0.0/2 128.0.0.0/2 160.0.0.0/3 192.0.0.0/3 224.0.0.0/3 198.18.0.0/15; do
            /sbin/route -n delete -net "$_seg" >/dev/null 2>&1
          done
        }
        CORE='\(helperCore)'
        HOME_DIR='\(home)'
        RUNTIME='\(runtimePath)'
        LOGF='\(logPath)'
        PIDF='\(home)/mihomo.pid'
        DESIRED='\(desiredPath)'
        STATUS='\(statusPath)'
        RESTART_REQ='\(restartPath)'
        child=''
        last_restart=''
        fails=0
        started=0
        write_status() { _now=$(/bin/date +%s); printf 'ok-v093 desired=%s pid=%s time=%s\\n' "$1" "${child:-0}" "$_now" > "$STATUS.tmp" 2>/dev/null && /bin/mv "$STATUS.tmp" "$STATUS" 2>/dev/null; /bin/chmod 666 "$STATUS" 2>/dev/null; }
        stop_child() { if [ -n "$child" ] && kill -0 "$child" 2>/dev/null; then kill -9 "$child" 2>/dev/null; for _i in $(seq 1 30); do kill -0 "$child" 2>/dev/null || break; sleep 0.1; done; cleanup_tun_routes; _owner=$(/usr/bin/stat -f %Su "$HOME_DIR" 2>/dev/null); if [ -n "$_owner" ]; then ( /usr/bin/find "$HOME_DIR" ! -user "$_owner" -exec /usr/sbin/chown "$_owner" {} + >/dev/null 2>&1 ) & fi; fi; child=''; }
        trap 'stop_child; exit 0' TERM INT
        while true; do
          desired=$(/bin/cat "$DESIRED" 2>/dev/null | /usr/bin/tr -d ' \\n\\r')
          req=$(/usr/bin/stat -f %m "$RESTART_REQ" 2>/dev/null || echo '')
          if [ "$desired" = run ]; then
            if [ -n "$req" ] && [ "$req" != "$last_restart" ]; then last_restart="$req"; stop_child; fi
            if [ -z "$child" ] || ! kill -0 "$child" 2>/dev/null; then
              if [ -n "$child" ]; then _now=$(/bin/date +%s); if [ $((_now-started)) -lt 10 ]; then fails=$((fails+1)); else fails=0; fi; _back=$fails; [ "$_back" -gt 10 ] && _back=10; [ "$_back" -gt 0 ] && sleep "$_back"; child=''; fi
              if [ -x "$CORE" ] && [ -f "$RUNTIME" ]; then "$CORE" -d "$HOME_DIR" -f "$RUNTIME" >> "$LOGF" 2>&1 & child=$!; started=$(/bin/date +%s); echo "$child" > "$PIDF"; /bin/chmod 666 "$PIDF" "$LOGF" 2>/dev/null; fi
            fi
          else
            [ -n "$child" ] && stop_child
          fi
          write_status "${desired:-stop}"
          sleep 1
        done
        """
    }
    private func servicePlistText() -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Label</key><string>\(serviceLabel)</string>
        <key>ProgramArguments</key><array><string>/bin/sh</string><string>\(serviceBin)</string></array>
        <key>RunAtLoad</key><true/>
        <key>KeepAlive</key><true/>
        <key>ThrottleInterval</key><integer>2</integer>
        </dict></plist>
        """
    }
    func installService(settings: Settings) async throws -> String {
        try ensureBundledCore()
        let tmpSvc = home + "/xiaomaomi.service.tmp"
        let tmpPlist = home + "/xiaomaomi.service.plist.tmp"
        try serviceScript().write(toFile: tmpSvc, atomically: true, encoding: .utf8)
        try servicePlistText().write(toFile: tmpPlist, atomically: true, encoding: .utf8)
        let script = home + "/install-service.sh"
        let body = """
        #!/bin/sh
        set -e
        mkdir -p /Library/PrivilegedHelperTools
        cp '\(corePath)' '\(helperCore)'
        cp '\(tmpSvc)' '\(serviceBin)'
        cp '\(tmpPlist)' '\(servicePlist)'
        chown root:wheel '\(serviceBin)' '\(helperCore)' '\(servicePlist)'
        chmod 755 '\(serviceBin)' '\(helperCore)'
        chmod 644 '\(servicePlist)'
        /bin/launchctl enable system/\(serviceLabel) 2>/dev/null || true
        /bin/launchctl bootout system/\(serviceLabel) 2>/dev/null || true
        _i=0; while [ $_i -lt 50 ]; do /bin/launchctl print system/\(serviceLabel) >/dev/null 2>&1 || break; _i=$((_i+1)); sleep 0.2; done
        _ok=0; _i=0; while [ $_i -lt 15 ]; do if /bin/launchctl bootstrap system '\(servicePlist)' 2>>'\(home)/service-install.log'; then _ok=1; break; fi; _i=$((_i+1)); sleep 0.5; done
        [ $_ok -eq 1 ] || { echo "bootstrap failed" >> '\(home)/service-install.log'; exit 1; }
        /bin/launchctl kickstart -k system/\(serviceLabel) 2>>'\(home)/service-install.log' || true
        """
        try body.write(toFile: script, atomically: true, encoding: .utf8)
        try runAdmin(script)
        for _ in 0..<30 {
            if serviceRunning() { return "✅ 常驻服务已安装并在运行，虚拟网卡切换时重启内核" }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw CoreError.msg("服务已写入但还没跑起来，再点一次安装 / 修复服务")
    }
    func uninstallService() throws -> String {
        let script = home + "/uninstall-service.sh"
        let body = """
        #!/bin/sh
        /bin/launchctl bootout system/\(serviceLabel) 2>/dev/null || true
        rm -f '\(serviceBin)' '\(servicePlist)' '\(helperCore)'
        """
        try body.write(toFile: script, atomically: true, encoding: .utf8)
        try runAdmin(script)
        return "✅ 常驻服务已卸载"
    }
    private func runAdmin(_ script: String) throws {
        let osa = "do shell script \"/bin/sh \" & quoted form of \"\(script)\" with administrator privileges"
        do { _ = try runProcess("/usr/bin/osascript", ["-e", osa]) }
        catch { throw CoreError.msg("安装被取消：需要输入一次 Mac 管理员密码，之后开关不用再输") }
    }
    private func setDesired(_ v: String) {
        try? v.write(toFile: desiredPath + ".tmp", atomically: true, encoding: .utf8)
        _ = try? FileManager.default.replaceItemAt(
            URL(fileURLWithPath: desiredPath),
            withItemAt: URL(fileURLWithPath: desiredPath + ".tmp"))
        if !FileManager.default.fileExists(atPath: desiredPath) {
            try? v.write(toFile: desiredPath, atomically: true, encoding: .utf8)
        }
    }

    // MARK: 内核启停（常驻优先，没服务时普通模式本地兜底）
    func ensureCoreRunning(settings: Settings) async throws {
        try ensureBundledCore()
        try generateRuntime(settings: settings)
        if await controllerVersion(settings: settings) != nil { return }
        if settings.tunOn && !serviceRunning() {
            _ = try await installService(settings: settings)
        }
        if serviceRunning() {
            setDesired("run")
        } else {
            // 普通模式兜底：本进程拉内核（开虚拟网卡会自动装常驻服务）
            let p = Process()
            p.executableURL = URL(fileURLWithPath: corePath)
            p.arguments = ["-d", home, "-f", runtimePath]
            _ = FileManager.default.createFile(atPath: logPath, contents: nil)
            if let fh = FileHandle(forWritingAtPath: logPath) {
                fh.seekToEndOfFile()
                p.standardOutput = fh
                p.standardError = fh
            }
            try p.run()
            localProc = p
        }
        for _ in 0..<50 {
            if await controllerVersion(settings: settings) != nil { return }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        throw CoreError.msg("内核没起来，看运行日志最后一行原因")
    }
    func stopKernel() {
        _ = restoreSystemDns() // 系统 DNS 还指 127.0.0.1 时停内核会全机断网
        setDesired("stop")
        localProc?.terminate()
        localProc = nil
    }

    // MARK: 控制接口
    func controller(_ method: String, _ path: String, body: [String: Any]? = nil,
                    settings: Settings, timeout: Double = 6) async -> [String: Any]? {
        await controllerDetailed(method, path, body: body, settings: settings, timeout: timeout).0
    }
    /// 带真实失败原因的控制接口调用：HTTP 状态码+响应体 / 网络错误原文，不吞错误
    // v1.18：控制接口专用无代理 session。旧版用 URLSession.shared，
    // 开系统代理时连 127.0.0.1 控制端口也可能被送进代理绕一圈失败
    private static let controllerSession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:]
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: c)
    }()
    func controllerDetailed(_ method: String, _ path: String, body: [String: Any]? = nil,
                            settings: Settings, timeout: Double = 6,
                            portOverride: Int? = nil) async -> ([String: Any]?, String?) {
        let ctrlPort = portOverride ?? effectiveCtrlPort(settings: settings)
        guard let url = URL(string: "http://127.0.0.1:\(ctrlPort)\(path)") else {
            return (nil, "控制地址不正确")
        }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        let secret = effectiveSecret(settings: settings)
        if !secret.isEmpty { req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization") }
        if let body = body {
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, resp) = try await CoreManager.controllerSession.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) {
                if data.isEmpty { return ([:], nil) }
                return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any], nil)
            }
            let bodyText = String(data: data, encoding: .utf8) ?? ""
            return (nil, "内核控制接口 HTTP \(code)" + (bodyText.isEmpty ? "" : "：\(String(bodyText.prefix(200)))"))
        } catch {
            let e = error as NSError
            return (nil, "连不上内核控制接口（\(ctrlPort) 端口）：\(e.domain) \(e.code) \(e.localizedDescription)")
        }
    }
    func controllerVersion(settings: Settings? = nil) async -> String? {
        let s = settings ?? loadSettings()
        guard let d = await controller("GET", "/version", settings: s) else { return nil }
        return d["version"] as? String
    }
    func traffic() async -> (Int64, Int64)? {
        guard let d = await controller("GET", "/connections", settings: loadSettings()) else { return nil }
        return ((d["uploadTotal"] as? NSNumber)?.int64Value ?? 0,
                (d["downloadTotal"] as? NSNumber)?.int64Value ?? 0)
    }
    func patchConfigs(_ body: [String: Any], settings: Settings) async throws {
        if await controller("PATCH", "/configs", body: body, settings: settings) == nil {
            throw CoreError.msg("内核没响应，先打开系统代理或虚拟网卡开关")
        }
    }
    func reloadRuntime(settings: Settings, force: Bool = false) async throws {
        let path = force ? "/configs?force=true" : "/configs"
        if await controller("PUT", path, body: ["path": runtimePath], settings: settings) == nil {
            throw CoreError.msg("配置重载失败，看运行日志")
        }
    }

    private func lastLogReason() -> String {
        let lines = tailLog().components(separatedBy: "\n")
        let bad = lines.last { l in
            let s = l.lowercased()
            return s.contains("error") || s.contains("fail") || s.contains("permission")
                || s.contains("not permitted") || s.contains("already in use")
        }
        return bad.map { "；日志：\(String($0.prefix(180)))" } ?? ""
    }

    /// 虚拟网卡切换（v1.05 照 Mac App 版 v1.03：改回常驻重启内核，
    /// 不再 PATCH 热切换）。PATCH 后 tun.enable 显示开但路由没接管、
    /// 系统 DNS 路由器 10.0.0.1 被 route-exclude 挡在 TUN 外，
    /// fake-ip 不生效，测速通网页不通。重启后验证真实状态+路由表+
    /// fake-ip，TUN 开切系统 DNS 到 127.0.0.1、关恢复原 DNS；
    /// 验证不过重试一次，仍不过回滚原状态如实报失败，不假报。
    func hotTunSwitch(_ on: Bool, settings: Settings) async throws {
        var desired = settings
        desired.tunOn = on
        try generateRuntime(settings: desired)
        if on && !serviceRunning() {
            _ = try await installService(settings: desired)
        }
        var lastWhy = ""
        for _ in 0..<2 {
            if await restartKernelViaService(settings: desired, wantTun: on) {
                if on {
                    if !tunRoutesOk() {
                        lastWhy = "虚拟网卡开了但路由没接管（流量没进虚拟网卡）"
                        continue
                    }
                    if !dnsFakeIpOk() {
                        lastWhy = "内核 DNS 没给国外域名 fake-ip（DNS 没被接管）"
                        continue
                    }
                    let dnsMsg = setSystemDnsTun()
                    if dnsMsg.contains("⚠️") {
                        lastWhy = dnsMsg
                        break
                    }
                    return
                }
                _ = restoreSystemDns()
                return
            }
            lastWhy = "内核重启后虚拟网卡还是\(on ? "关着" : "开着")"
        }
        // 回滚：恢复系统 DNS、runtime 改回原状态并重启内核，不留假开
        _ = restoreSystemDns()
        var restore = settings
        restore.tunOn = !on
        try? generateRuntime(settings: restore)
        _ = await restartKernelViaService(settings: restore, wantTun: !on)
        throw CoreError.msg("虚拟网卡\(on ? "开启" : "关闭")失败：\(lastWhy)"
            + lastLogReason())
    }
    private func restartKernelViaService(settings: Settings, wantTun: Bool) async -> Bool {
        if !serviceRunning() && localProc != nil {
            // 没常驻服务（普通模式本地内核）：本地重启，TUN 开会先装服务
            localProc?.terminate()
            localProc = nil
            try? await Task.sleep(nanoseconds: 500_000_000)
            do {
                try await ensureCoreRunning(settings: settings)
                return await tunActual(settings: settings) == wantTun
            } catch { return false }
        }
        // 重启请求靠文件 mtime（秒级）识别，同秒重复请求服务看不见
        if let attrs = try? FileManager.default.attributesOfItem(atPath: restartPath),
           let mt = attrs[.modificationDate] as? Date {
            let gap = Date().timeIntervalSince(mt)
            if gap < 1.1 {
                try? await Task.sleep(nanoseconds: UInt64((1.1 - gap) * 1_000_000_000))
            }
        }
        setDesired("run")
        try? "\(Date().timeIntervalSince1970)".write(toFile: restartPath,
                                                    atomically: true, encoding: .utf8)
        for _ in 0..<60 {
            if await tunActual(settings: settings) == wantTun,
               await controllerVersion(settings: settings) != nil {
                // 再等路由/DNS 落地
                try? await Task.sleep(nanoseconds: 500_000_000)
                return await tunActual(settings: settings) == wantTun
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return false
    }
    /// 路由表有 utun 分段路由才算流量进了虚拟网卡
    private func tunRoutesOk() -> Bool {
        guard let out = try? runProcess("/usr/sbin/netstat", ["-rn", "-f", "inet"]) else {
            return true // 查不到不拦，靠 fake-ip 验证
        }
        for line in out.components(separatedBy: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            if parts.count >= 4,
               ["0/1", "0.0.0.0/1", "128/1", "128.0.0.0/1", "1", "1.0.0.0/8"].contains(parts[0]),
               parts.last?.hasPrefix("utun") == true {
                return true
            }
        }
        return false
    }
    /// 向内核 DNS（127.0.0.1:53）查国外域名，应拿到 fake-ip
    private func dnsFakeIpOk() -> Bool {
        let domain = "www.google.com"
        var pkt: [UInt8] = [0x58, 0x4e, 0x01, 0x00, 0x00, 0x01,
                            0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        for part in domain.split(separator: ".") {
            pkt.append(UInt8(part.count))
            pkt.append(contentsOf: Array(part.utf8))
        }
        pkt.append(contentsOf: [0x00, 0x00, 0x01, 0x00, 0x01])
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        if fd < 0 { return true }
        defer { close(fd) }
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv,
                   socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(53).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let sent = pkt.withUnsafeBufferPointer { buf in
            withUnsafePointer(to: &addr) { ap in
                ap.withMemoryRebound(to: sockaddr.self, capacity: 1) { sap in
                    sendto(fd, buf.baseAddress, pkt.count, 0, sap,
                           socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        if sent < 0 { return true }
        var data = [UInt8](repeating: 0, count: 2048)
        let n = recv(fd, &data, data.count, 0)
        if n < 12 { return false }
        return parseFakeIpAnswer(Array(data[0..<n]))
    }
    private func parseFakeIpAnswer(_ data: [UInt8]) -> Bool {
        guard data.count >= 12 else { return false }
        func u16(_ i: Int) -> Int {
            guard i >= 0, i + 1 < data.count else { return 0 }
            return (Int(data[i]) << 8) | Int(data[i + 1])
        }
        let qd = u16(4)
        let an = u16(6)
        var off = 12
        for _ in 0..<qd {
            while off < data.count && data[off] != 0 {
                if data[off] & 0xc0 == 0xc0 { off += 1; break }
                off += Int(data[off]) + 1
            }
            off += 5
            if off > data.count { return false }
        }
        for _ in 0..<an {
            if off >= data.count { return false }
            if data[off] & 0xc0 == 0xc0 { off += 2 } else {
                while off < data.count && data[off] != 0 { off += Int(data[off]) + 1 }
                off += 1
            }
            if off + 10 > data.count { return false }
            let rtype = u16(off)
            let rdlen = u16(off + 8)
            if rtype == 1 && rdlen == 4 && off + 14 <= data.count {
                return data[off + 10] == 198 && (data[off + 11] == 18 || data[off + 11] == 19)
            }
            off += 10 + rdlen
        }
        return false
    }
    // MARK: 系统 DNS（TUN 时切 127.0.0.1，关/停恢复，备份与 App 版同文件）
    private func dnsServers(_ svc: String) -> [String]? {
        guard let out = try? runProcess("/usr/sbin/networksetup",
                                        ["-getdnsservers", svc]) else { return nil }
        return out.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.range(of: "^[0-9a-fA-F:.]+$",
                                               options: .regularExpression) != nil
                      && ($0.contains(".") || $0.contains(":")) }
    }
    private func flushDnsCache() {
        _ = try? runProcess("/usr/bin/dscacheutil", ["-flushcache"])
        _ = try? runProcess("/usr/bin/killall", ["-HUP", "mDNSResponder"])
    }
    func setSystemDnsTun() -> String {
        let services = networkServices()
        if services.isEmpty { return "⚠️ 没找到网络服务，系统 DNS 没切，网页可能打不开" }
        var backup: [String: [String]] = [:]
        if let d = try? Data(contentsOf: URL(fileURLWithPath: dnsBackupPath)),
           let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: [String]] {
            backup = o
        }
        for svc in services {
            if let cur = dnsServers(svc), backup[svc] == nil, cur != ["127.0.0.1"] {
                backup[svc] = cur // 只记第一次原值，重复开 TUN 不覆盖
            }
        }
        if let d = try? JSONSerialization.data(withJSONObject: backup) {
            try? d.write(to: URL(fileURLWithPath: dnsBackupPath), options: .atomic)
        }
        var failed: [String] = []
        for svc in services {
            _ = try? runProcess("/usr/sbin/networksetup",
                                ["-setdnsservers", svc, "127.0.0.1"])
            if dnsServers(svc) != ["127.0.0.1"] { failed.append(svc) }
        }
        flushDnsCache()
        if !failed.isEmpty {
            _ = restoreSystemDns()
            return "⚠️ \(failed.joined(separator: "、")) 的系统 DNS 没切上，已回滚全部系统 DNS，网页可能打不开"
        }
        return ""
    }
    @discardableResult
    func restoreSystemDns() -> String {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: dnsBackupPath)),
              let backup = (try? JSONSerialization.jsonObject(with: d)) as? [String: [String]],
              !backup.isEmpty else { return "" }
        var failed: [String] = []
        for (svc, orig) in backup {
            let args = ["-setdnsservers", svc] + (orig.isEmpty ? ["empty"] : orig)
            _ = try? runProcess("/usr/sbin/networksetup", args)
            if dnsServers(svc) != orig { failed.append(svc) }
        }
        flushDnsCache()
        if !failed.isEmpty {
            return "⚠️ \(failed.joined(separator: "、")) 的系统 DNS 没恢复好，请到系统设置→网络→DNS 改回自动"
        }
        try? FileManager.default.removeItem(atPath: dnsBackupPath)
        return ""
    }
    /// 启动清理：上次异常退出系统 DNS 还指 127.0.0.1、TUN 没跑时恢复
    func cleanupStaleDns(settings: Settings) async {
        if await tunActual(settings: settings) == true { return }
        _ = restoreSystemDns()
    }
    private func tunActual(settings: Settings) async -> Bool? {
        guard let d = await controller("GET", "/configs", settings: settings),
              let tun = d["tun"] as? [String: Any] else { return nil }
        return tun["enable"] as? Bool
    }

    // MARK: 系统代理（networksetup，备份恢复）
    private func networkServices() -> [String] {
        guard let out = try? runProcess("/usr/sbin/networksetup", ["-listallnetworkservices"]) else { return [] }
        return out.components(separatedBy: "\n")
            .filter { !$0.isEmpty && !$0.hasPrefix("*") && !$0.contains("denotes") }
    }
    /// v1.11：后台执行（nonisolated async 不占主线程），开关立即响应不卡界面
    func setSystemProxyAsync(on: Bool, port: Int) async throws {
        try setSystemProxy(on: on, port: port)
    }
    func setSystemProxy(on: Bool, port: Int) throws {
        let services = networkServices()
        guard !services.isEmpty else { throw CoreError.msg("没找到网络服务（Wi-Fi/以太网）") }
        // v1.11 照 App 版 v0.84：各网络服务并行设置（服务内串行），
        // 旧版全部串行几十次 networksetup，开关卡 4-5 秒
        // v1.14: 并发闭包不捕获 var，用锁保护的盒子
        final class FailedBox: @unchecked Sendable { var items: [String] = [] }
        let failedBox = FailedBox()
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: services.count) { i in
            let svc = services[i]
            do {
                if on {
                    _ = try runProcess("/usr/sbin/networksetup", ["-setwebproxy", svc, "127.0.0.1", "\(port)"])
                    _ = try runProcess("/usr/sbin/networksetup", ["-setsecurewebproxy", svc, "127.0.0.1", "\(port)"])
                    _ = try runProcess("/usr/sbin/networksetup", ["-setsocksfirewallproxy", svc, "127.0.0.1", "\(port)"])
                    _ = try runProcess("/usr/sbin/networksetup", ["-setwebproxystate", svc, "on"])
                    _ = try runProcess("/usr/sbin/networksetup", ["-setsecurewebproxystate", svc, "on"])
                    _ = try runProcess("/usr/sbin/networksetup", ["-setsocksfirewallproxystate", svc, "on"])
                } else {
                    _ = try runProcess("/usr/sbin/networksetup", ["-setwebproxystate", svc, "off"])
                    _ = try runProcess("/usr/sbin/networksetup", ["-setsecurewebproxystate", svc, "off"])
                    _ = try runProcess("/usr/sbin/networksetup", ["-setsocksfirewallproxystate", svc, "off"])
                }
            } catch {
                lock.lock(); failedBox.items.append(svc); lock.unlock()
            }
        }
        if failedBox.items.count == services.count {
            throw CoreError.msg("系统代理\(on ? "开启" : "关闭")失败：\(failedBox.items.joined(separator: "、"))")
        }
    }

    // MARK: 节点 / 连接 / 日志
    func proxyGroups(settings: Settings) async -> [ProxyGroup] {
        guard let d = await controller("GET", "/proxies", settings: settings),
              let proxies = d["proxies"] as? [String: Any] else { return [] }
        var result: [ProxyGroup] = []
        for (name, value) in proxies {
            guard let item = value as? [String: Any],
                  let all = item["all"] as? [String] else { continue }
            result.append(ProxyGroup(name: name, now: item["now"] as? String ?? "", all: all))
        }
        return result.sorted { $0.name < $1.name }
    }
    func selectProxy(group: String, node: String, settings: Settings) async -> Bool {
        let encoded = pathEncode(group)
        return await controller("PUT", "/proxies/\(encoded)", body: ["name": node], settings: settings) != nil
    }
    func groupDelay(group: String, settings: Settings) async -> Int? {
        let encoded = pathEncode(group)
        let path = "/group/\(encoded)/delay?url=https%3A%2F%2Fwww.gstatic.com%2Fgenerate_204&timeout=5000"
        guard let d = await controller("GET", path, settings: settings) else { return nil }
        let values = d.values.compactMap { ($0 as? NSNumber)?.intValue }.filter { $0 > 0 }
        return values.min()
    }
    func connections(settings: Settings) async -> [ConnectionItem] {
        guard let d = await controller("GET", "/connections", settings: settings),
              let list = d["connections"] as? [[String: Any]] else { return [] }
        return list.map { c in
            let meta = c["metadata"] as? [String: Any] ?? [:]
            return ConnectionItem(
                id: c["id"] as? String ?? UUID().uuidString,
                host: (meta["host"] as? String) ?? (meta["destinationIP"] as? String) ?? "",
                rule: c["rule"] as? String ?? "",
                chains: (c["chains"] as? [String] ?? []).joined(separator: " → "),
                download: (c["download"] as? NSNumber)?.int64Value ?? 0,
                upload: (c["upload"] as? NSNumber)?.int64Value ?? 0,
                source: (meta["sourceIP"] as? String) ?? "",
                network: (meta["network"] as? String) ?? "",
                process: (meta["process"] as? String) ?? "",
                group: (c["chains"] as? [String])?.last ?? "",
                node: (c["chains"] as? [String])?.first ?? "")
        }
    }
    func closeConnection(_ id: String, settings: Settings) async {
        _ = await controller("DELETE", "/connections/\(pathEncode(id))", settings: settings)
    }
    func tailLog() -> String {
        guard let text = try? String(contentsOfFile: logPath, encoding: .utf8) else {
            return "暂无日志（内核还没启动）"
        }
        return text.components(separatedBy: "\n").suffix(300).joined(separator: "\n")
    }
    func clearLog() { try? "".write(toFile: logPath, atomically: true, encoding: .utf8) }

    // MARK: 更新（v1.24 真在线更新：查新版→下载 zip→解压核对版本→
    // 后台脚本等本进程退出后备份旧版、替换、失败退回、重新打开）
    /// 自动检查更新只查不装：有新版提示，点检查更新才真更新
    func checkAppUpdateOnly() async -> String? {
        let url = URL(string: "https://api.github.com/repos/wuyaohu806/xiaomaomi-mac-native/releases?per_page=100")!
        var req = URLRequest(url: url)
        req.setValue("xiaomaomi-native", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let tags = list.filter {
            (($0["tag_name"] as? String) ?? "").hasPrefix("native-v")
                && ($0["prerelease"] as? Bool) != true && ($0["draft"] as? Bool) != true
        }.compactMap { $0["tag_name"] as? String }
        guard let latest = tags.max(by: { versionLess($0, $1) }) else { return nil }
        let ver = String(latest.dropFirst("native-v".count))
        return versionLess(APP_VERSION, ver)
            ? "有新版本 v\(ver)，点检查更新升级" : nil
    }
    func performAppUpdate() async throws -> String {
        let url = URL(string: "https://api.github.com/repos/wuyaohu806/xiaomaomi-mac-native/releases?per_page=100")!
        var req = URLRequest(url: url)
        req.setValue("xiaomaomi-native", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw CoreError.msg("检查更新失败（GitHub 返回 \(http.statusCode)），稍后再试")
        }
        guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw CoreError.msg("检查更新失败，稍后再试")
        }
        let releases = list.filter {
            (($0["tag_name"] as? String) ?? "").hasPrefix("native-v")
                && ($0["prerelease"] as? Bool) != true
                && ($0["draft"] as? Bool) != true
        }
        guard let latest = releases.max(by: {
            versionLess(($0["tag_name"] as? String) ?? "", ($1["tag_name"] as? String) ?? "")
        }), let tag = latest["tag_name"] as? String else {
            throw CoreError.msg("仓库还没有发布版本，稍后再试")
        }
        let latestVer = String(tag.dropFirst("native-v".count))
        guard versionLess(APP_VERSION, latestVer) else {
            return "✅ 已是最新版 v\(APP_VERSION)"
        }
        let assets = (latest["assets"] as? [[String: Any]]) ?? []
        guard let asset = assets.first(where: {
            let n = ($0["name"] as? String) ?? ""
            return n.hasSuffix(".zip") && n.contains(latestVer)
        }), let dl = asset["browser_download_url"] as? String, let dlURL = URL(string: dl) else {
            throw CoreError.msg("有新版本 v\(latestVer)，但没找到安装包，点仓库地址手动下载")
        }
        var dlReq = URLRequest(url: dlURL)
        dlReq.timeoutInterval = 300
        let (zipData, dlResp) = try await URLSession.shared.data(for: dlReq)
        if let http = dlResp as? HTTPURLResponse, http.statusCode != 200 {
            throw CoreError.msg("下载新版本失败（返回 \(http.statusCode)），旧版没动")
        }
        let fm = FileManager.default
        let work = NSTemporaryDirectory() + "xiaomaomi-update-\(latestVer)-" + UUID().uuidString
        try? fm.removeItem(atPath: work)
        try fm.createDirectory(atPath: work, withIntermediateDirectories: true)
        let zipPath = work + "/update.zip"
        try zipData.write(to: URL(fileURLWithPath: zipPath))
        _ = try runProcess("/usr/bin/ditto", ["-x", "-k", zipPath, work + "/x"])
        // 解压后找 .app 并核对版本号，不对就停，旧版不动
        var newApp = ""
        if let en = fm.enumerator(atPath: work + "/x") {
            var found: [String] = []
            for case let f as String in en where f.hasSuffix(".app") { found.append(f) }
            if let top = found.min(by: { $0.components(separatedBy: "/").count < $1.components(separatedBy: "/").count }) {
                newApp = work + "/x/" + top
            }
        }
        guard !newApp.isEmpty else {
            throw CoreError.msg("新版本包里没找到 App，旧版没动")
        }
        guard let plist = NSDictionary(contentsOfFile: newApp + "/Contents/Info.plist"),
              let v = plist["CFBundleShortVersionString"] as? String else {
            throw CoreError.msg("新版本包不完整（缺版本信息），旧版没动")
        }
        guard v == latestVer else {
            throw CoreError.msg("新版本包版本号对不上（包里 v\(v)），旧版没动")
        }
        let currentApp = Bundle.main.bundlePath
        guard currentApp.hasSuffix(".app") else {
            throw CoreError.msg("当前不是从 App 打开的，没法自动替换，点仓库地址手动下载 v\(latestVer)")
        }
        // 替换脚本：等本进程退出→新版先拷到暂存→核对版本→旧版改名备份→
        // 暂存移入→再核对→打开新版。App 在下载文件夹打开时 macOS 会隔离
        // 移位（App Translocation），bundlePath 是只读临时副本，移不动也
        // 不能替换，旧脚本就静默打开旧版（v1.24 升 v1.25 真机复现）。
        // 这种情况直接装到 ~/Applications；原地替换失败也兜底装那里，
        // 全程写日志，不再假报成功。
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = work + "/swap.sh"
        func q(_ s: String) -> String {
            "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let home = NSHomeDirectory()
        let fallbackApp = home + "/Applications/小猫咪.app"
        let translocated = currentApp.contains("/AppTranslocation/")
        let inDownloads = currentApp.hasPrefix(home + "/Downloads/")
        let targetApp = (translocated || inDownloads) ? fallbackApp : currentApp
        let logDir = home + "/Library/Logs"
        try? fm.createDirectory(atPath: logDir, withIntermediateDirectories: true)
        let logPath = logDir + "/xiaomaomi-update.log"
        let sh = """
        #!/bin/sh
        exec >>\(q(logPath)) 2>&1
        echo "=== $(date) update to v\(latestVer) cur=\(currentApp) target=\(targetApp) translocated=\(translocated) ==="
        for i in $(seq 1 100); do kill -0 \(pid) 2>/dev/null || break; sleep 0.2; done
        if kill -0 \(pid) 2>/dev/null; then echo "old process still running, abort"; exit 1; fi
        NEW=\(q(newApp)); VER=\(q(latestVer)); FALLBACK=\(q(fallbackApp))
        install_to() {
          DEST="$1"; BAK="$DEST.bak-\(APP_VERSION)"; STAGE="$DEST.update-stage"
          mkdir -p "$(dirname "$DEST")" || return 1
          rm -rf "$STAGE"
          ditto "$NEW" "$STAGE" || { echo "ditto to stage failed: $STAGE"; rm -rf "$STAGE"; return 1; }
          xattr -dr com.apple.quarantine "$STAGE" 2>/dev/null
          V=$(defaults read "$STAGE/Contents/Info" CFBundleShortVersionString 2>/dev/null)
          if [ "$V" != "$VER" ]; then echo "stage version mismatch: $V != $VER"; rm -rf "$STAGE"; return 1; fi
          rm -rf "$BAK"
          if [ -e "$DEST" ]; then
            mv "$DEST" "$BAK" || { echo "backup move failed: $DEST"; rm -rf "$STAGE"; return 1; }
          fi
          if mv "$STAGE" "$DEST"; then
            V=$(defaults read "$DEST/Contents/Info" CFBundleShortVersionString 2>/dev/null)
            if [ "$V" = "$VER" ]; then echo "installed v$VER at $DEST"; open "$DEST"; return 0; fi
            echo "installed version mismatch: $V != $VER, rollback"
            rm -rf "$DEST"
          else
            echo "stage move failed: $DEST"
          fi
          if [ -e "$BAK" ]; then mv "$BAK" "$DEST"; fi
          rm -rf "$STAGE"
          return 1
        }
        if install_to \(q(targetApp)); then exit 0; fi
        if [ \(q(targetApp)) != "$FALLBACK" ] && install_to "$FALLBACK"; then exit 0; fi
        echo "update failed, reopening old app if present"
        if [ -e \(q(currentApp)) ]; then open \(q(currentApp)); fi
        exit 1
        """
        try sh.write(toFile: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        p.arguments = ["/bin/sh", script]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { exit(0) }
        return targetApp == fallbackApp
            ? "✅ 新版本 v\(latestVer) 已下载，正在安装到应用程序文件夹并重启"
            : "✅ 新版本 v\(latestVer) 已下载，正在替换重启，旧版自动备份"
    }
    // 版本号逐段比数字（1.9 < 1.15），标签可带 native-v 前缀
    private func versionLess(_ a: String, _ b: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.replacingOccurrences(of: "native-v", with: "")
                .split(separator: ".").map { Int($0.prefix(while: { $0.isNumber })) ?? 0 }
        }
        let pa = parts(a); let pb = parts(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y }
        }
        return false
    }
    func downloadKernel() async throws -> String {
        let arch = isArm64() ? "arm64" : "amd64"
        let api = URL(string: "https://api.github.com/repos/MetaCubeX/mihomo/releases/latest")!
        var req = URLRequest(url: api)
        req.setValue("xiaomaomi-native", forHTTPHeaderField: "User-Agent")
        let (data, kResp) = try await URLSession.shared.data(for: req)
        if let http = kResp as? HTTPURLResponse, http.statusCode != 200 {
            throw CoreError.msg("查内核版本失败（返回 \(http.statusCode)），稍后再试")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let assets = obj["assets"] as? [[String: Any]] else {
            throw CoreError.msg("查内核版本失败，稍后再试")
        }
        let wanted = assets.first {
            let n = ($0["name"] as? String) ?? ""
            return n.contains("darwin-\(arch)") && n.hasSuffix(".gz") && !n.contains("compatible")
        }
        guard let asset = wanted, let dl = asset["browser_download_url"] as? String,
              let dlURL = URL(string: dl) else {
            throw CoreError.msg("没找到适合这台 Mac 的内核包")
        }
        var dlReq = URLRequest(url: dlURL); dlReq.timeoutInterval = 300
        let (gz, dlResp) = try await URLSession.shared.data(for: dlReq)
        if let http = dlResp as? HTTPURLResponse, http.statusCode != 200 {
            throw CoreError.msg("下载内核失败（返回 \(http.statusCode)），旧内核没动")
        }
        let tmpGz = home + "/mihomo.gz"
        try gz.write(to: URL(fileURLWithPath: tmpGz))
        // 直接跑 gzip 写文件，不拼 shell 字符串（路径带空格/引号也不断）
        _ = FileManager.default.createFile(atPath: corePath + ".new", contents: nil)
        guard let outFh = FileHandle(forWritingAtPath: corePath + ".new") else {
            throw CoreError.msg("内核解压失败，旧内核没动")
        }
        let gp = Process()
        gp.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gp.arguments = ["-dc", tmpGz]
        gp.standardOutput = outFh
        gp.standardError = FileHandle.nullDevice
        try gp.run()
        gp.waitUntilExit()
        try? outFh.close()
        guard gp.terminationStatus == 0 else {
            try? FileManager.default.removeItem(atPath: corePath + ".new")
            throw CoreError.msg("内核包解压失败，旧内核没动")
        }
        let newSize = (try? FileManager.default.attributesOfItem(atPath: corePath + ".new")[.size] as? Int) ?? 0
        guard newSize > 1_000_000 else {
            try? FileManager.default.removeItem(atPath: corePath + ".new")
            throw CoreError.msg("下载的内核包不完整，旧内核没动")
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: corePath + ".new")
        // 先备份旧内核再替换，替换失败退回，不留没内核的空档
        let bak = corePath + ".bak"
        try? FileManager.default.removeItem(atPath: bak)
        let hadOld = FileManager.default.fileExists(atPath: corePath)
        if hadOld { try FileManager.default.moveItem(atPath: corePath, toPath: bak) }
        do {
            try FileManager.default.moveItem(atPath: corePath + ".new", toPath: corePath)
        } catch {
            if hadOld { try? FileManager.default.moveItem(atPath: bak, toPath: corePath) }
            throw error
        }
        _ = try? runProcess("/usr/bin/codesign", ["--force", "--sign", "-", corePath])
        return tag
    }
}
