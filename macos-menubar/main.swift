import AppKit
import CFNetwork
import CoreImage
import Foundation

// MARK: - Persistent Config

struct BridgeConfig: Codable {
    var mode: String        // "headscale" | "lan" | "remote" | "local"
    var port: Int
    var token: String
    var cwd: String
    var repoPath: String
    var nodePath: String
    var customHost: String
    var proxyMode: String   // "system" | "custom" | "direct"
    var proxyURL: String

    init(
        mode: String,
        port: Int,
        token: String,
        cwd: String,
        repoPath: String,
        nodePath: String,
        customHost: String,
        proxyMode: String = "system",
        proxyURL: String = ""
    ) {
        self.mode = mode
        self.port = port
        self.token = token
        self.cwd = cwd
        self.repoPath = repoPath
        self.nodePath = nodePath
        self.customHost = customHost
        self.proxyMode = proxyMode
        self.proxyURL = proxyURL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? "lan"
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 4173
        token = try c.decodeIfPresent(String.self, forKey: .token) ?? ConfigStore.generateToken()
        cwd = try c.decodeIfPresent(String.self, forKey: .cwd) ?? ConfigStore.defaultRepoPath()
        repoPath = try c.decodeIfPresent(String.self, forKey: .repoPath) ?? ConfigStore.defaultRepoPath()
        nodePath = try c.decodeIfPresent(String.self, forKey: .nodePath) ?? ConfigStore.detectNodePath()
        customHost = try c.decodeIfPresent(String.self, forKey: .customHost) ?? ""
        proxyMode = try c.decodeIfPresent(String.self, forKey: .proxyMode) ?? "system"
        proxyURL = try c.decodeIfPresent(String.self, forKey: .proxyURL) ?? ""
    }
}

final class ConfigStore {
    static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/remote-codex", isDirectory: true)
    static let file = dir.appendingPathComponent("menubar-config.json")
    static let launchAgentURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/com.remotecodex.menubar.plist")
    static let launchAgentLabel = "com.remotecodex.menubar"

    static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func defaultRepoPath() -> String {
        // Resolve relative to dist/RemoteCodex.app/Contents/MacOS/RemoteCodex -> repo root
        let execURL = Bundle.main.bundleURL
        let candidate = execURL.deletingLastPathComponent().deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("src/server.mjs").path) {
            return candidate.path
        }
        let cwdCandidate = FileManager.default.currentDirectoryPath
        if FileManager.default.fileExists(atPath: (cwdCandidate as NSString).appendingPathComponent("src/server.mjs")) {
            return cwdCandidate
        }
        return FileManager.default.homeDirectoryForCurrentUser.path
    }

    static func detectNodePath() -> String {
        let candidates = [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
        ]
        // Also check nvm default/current versions
        let nvmDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nvm/versions/node")
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmDir.path) {
            for version in versions.sorted().reversed() {
                let path = nvmDir.appendingPathComponent("\(version)/bin/node").path
                if FileManager.default.isExecutableFile(atPath: path) {
                    return path
                }
            }
        }
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return "/usr/bin/env"
    }

    static func load() -> BridgeConfig {
        if let data = try? Data(contentsOf: file),
           var cfg = try? JSONDecoder().decode(BridgeConfig.self, from: data) {
            if !FileManager.default.fileExists(atPath: (cfg.repoPath as NSString).appendingPathComponent("src/server.mjs")) {
                cfg.repoPath = defaultRepoPath()
            }
            if !FileManager.default.isExecutableFile(atPath: cfg.nodePath) {
                cfg.nodePath = detectNodePath()
            }
            return cfg
        }
        let repo = defaultRepoPath()
        let initial = BridgeConfig(
            mode: NetworkDetector.headscaleIP() != nil ? "headscale" : "lan",
            port: 4173,
            token: generateToken(),
            cwd: repo,
            repoPath: repo,
            nodePath: detectNodePath(),
            customHost: ""
        )
        save(initial)
        return initial
    }

    static func save(_ config: BridgeConfig) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: file, options: .atomic)
        }
    }

    static var launchAtLoginEnabled: Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }

    static func setLaunchAtLogin(_ enabled: Bool) {
        if enabled {
            let appExec = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments[0]
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [appExec],
                "RunAtLoad": true,
                "KeepAlive": false,
                "StandardOutPath": dir.appendingPathComponent("menubar.out.log").path,
                "StandardErrorPath": dir.appendingPathComponent("menubar.err.log").path,
            ]
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(
                at: launchAgentURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: launchAgentURL, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: launchAgentURL)
        }
    }
}

// MARK: - Network Detection (Headscale / Tailscale & LAN IPv4)

enum NetworkDetector {
    static func allIPv4() -> [(iface: String, ip: String)] {
        var result: [(String, String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let iface = current.pointee
            if let addr = iface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let flags = Int32(iface.ifa_flags)
                if (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0 {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                    let ip = String(cString: host)
                    let name = String(cString: iface.ifa_name)
                    result.append((name, ip))
                }
            }
            ptr = iface.ifa_next
        }
        return result
    }

    /// Tailscale / Headscale CGNAT range: 100.64.0.0/10
    static func headscaleIP() -> String? {
        for (_, ip) in allIPv4() {
            let parts = ip.split(separator: ".").compactMap { Int($0) }
            if parts.count == 4 && parts[0] == 100 && parts[1] >= 64 && parts[1] <= 127 {
                return ip
            }
        }
        return nil
    }

    static func lanIP() -> String? {
        for (iface, ip) in allIPv4() {
            if iface.hasPrefix("utun") { continue }
            return ip
        }
        return nil
    }

    static func systemProxyURL() -> String? {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        if (settings[kCFNetworkProxiesHTTPSEnable as String] as? Int) == 1,
           let host = settings[kCFNetworkProxiesHTTPSProxy as String] as? String,
           let port = settings[kCFNetworkProxiesHTTPSPort as String] as? Int,
           !host.isEmpty {
            return "http://\(host):\(port)"
        }
        if (settings[kCFNetworkProxiesHTTPEnable as String] as? Int) == 1,
           let host = settings[kCFNetworkProxiesHTTPProxy as String] as? String,
           let port = settings[kCFNetworkProxiesHTTPPort as String] as? Int,
           !host.isEmpty {
            return "http://\(host):\(port)"
        }
        if (settings[kCFNetworkProxiesSOCKSEnable as String] as? Int) == 1,
           let host = settings[kCFNetworkProxiesSOCKSProxy as String] as? String,
           let port = settings[kCFNetworkProxiesSOCKSPort as String] as? Int,
           !host.isEmpty {
            return "socks5://\(host):\(port)"
        }
        return nil
    }

    static func effectiveProxy(for config: BridgeConfig) -> String? {
        switch config.proxyMode {
        case "direct":
            return nil
        case "custom":
            let trimmed = config.proxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        default:
            return systemProxyURL()
        }
    }
}

// MARK: - Bridge Process Manager

final class BridgeManager {
    enum State: String {
        case stopped = "已停止"
        case starting = "正在启动…"
        case running = "运行中"
        case error = "启动失败"
    }

    private var process: Process?
    private var logLines: [String] = []
    private(set) var state: State = .stopped
    private(set) var pairingURL: String?
    private(set) var lastError: String?

    var onChange: (() -> Void)?

    func logsText() -> String {
        logLines.suffix(200).joined(separator: "\n")
    }

    func start(config: BridgeConfig) {
        stop()
        let serverScript = (config.repoPath as NSString).appendingPathComponent("src/server.mjs")
        guard FileManager.default.fileExists(atPath: serverScript) else {
            state = .error
            lastError = "找不到 \(serverScript)"
            appendLog("错误：\(lastError!)")
            onChange?()
            return
        }

        let proc = Process()
        var args: [String] = []
        if config.nodePath == "/usr/bin/env" {
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            args.append("node")
        } else {
            proc.executableURL = URL(fileURLWithPath: config.nodePath)
        }
        args.append(contentsOf: [
            serverScript,
            "--port", String(config.port),
            "--token", config.token,
            "--cwd", config.cwd,
            "--no-qr",
        ])

        switch config.mode {
        case "headscale":
            if let tsIP = NetworkDetector.headscaleIP() {
                args.append(contentsOf: ["--host", tsIP])
            } else {
                args.append("--lan")
            }
        case "lan":
            args.append("--lan")
        case "remote":
            args.append("--remote")
        default:
            args.append(contentsOf: ["--host", "127.0.0.1"])
        }

        proc.arguments = args
        proc.currentDirectoryURL = URL(fileURLWithPath: config.repoPath)

        // Ensure PATH includes Homebrew, ~/.local/bin (agy), and node bin dir
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let nodeDir = (config.nodePath as NSString).deletingLastPathComponent
        let extraPath = [nodeDir, "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
            .joined(separator: ":")
        env["PATH"] = "\(extraPath):\(env["PATH"] ?? "")"

        let proxyKeys = ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy"]
        if let proxy = NetworkDetector.effectiveProxy(for: config) {
            for key in proxyKeys { env[key] = proxy }
            let bypass = "127.0.0.1,localhost,::1,100.64.0.0/10,192.168.0.0/16,10.0.0.0/8,.local"
            env["NO_PROXY"] = bypass
            env["no_proxy"] = bypass
            appendLog("代理：\(proxy)（已排除本机与内网）")
        } else {
            for key in proxyKeys { env.removeValue(forKey: key) }
            appendLog("代理：直连")
        }
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        state = .starting
        pairingURL = nil
        lastError = nil
        appendLog("--- 启动 Remote Codex (\(config.mode)) ---")
        onChange?()

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.consumeOutput(text) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async { self?.consumeOutput(text, isError: true) }
        }

        proc.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                guard let self, self.process === finished else { return }
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                self.process = nil
                if self.state != .stopped {
                    self.state = finished.terminationStatus == 0 ? .stopped : .error
                    if finished.terminationStatus != 0 && self.lastError == nil {
                        self.lastError = "进程退出（code \(finished.terminationStatus)）"
                    }
                    self.appendLog("--- 进程已退出（code \(finished.terminationStatus)） ---")
                    self.onChange?()
                }
            }
        }

        do {
            try proc.run()
            self.process = proc
        } catch {
            state = .error
            lastError = error.localizedDescription
            appendLog("启动异常：\(error.localizedDescription)")
            onChange?()
        }
    }

    func stop() {
        guard let proc = process else {
            state = .stopped
            pairingURL = nil
            onChange?()
            return
        }
        state = .stopped
        pairingURL = nil
        process = nil
        proc.terminate()
        onChange?()
    }

    private func consumeOutput(_ chunk: String, isError: Bool = false) {
        for rawLine in chunk.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            appendLog(isError ? "[stderr] \(line)" : line)
            if line.contains("/#token="), let range = line.range(of: #"https?://\S+"#, options: .regularExpression) {
                pairingURL = String(line[range])
                state = .running
                onChange?()
            } else if line.contains("Remote Codex 已启动") {
                state = .running
                onChange?()
            } else if isError && line.contains("启动失败") {
                lastError = line
                state = .error
                onChange?()
            }
        }
    }

    private func appendLog(_ line: String) {
        logLines.append(line)
        if logLines.count > 500 {
            logLines.removeFirst(logLines.count - 500)
        }
    }
}

// MARK: - QR Code Window

final class QRWindowController: NSWindowController {
    private let imageView = NSImageView()
    private let urlField = NSTextField(labelWithString: "")
    private var currentURL = ""

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "手机扫码配对 Remote Codex"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        guard let content = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.backgroundColor = NSColor.white.cgColor
        imageView.layer?.cornerRadius = 12
        imageView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalToConstant: 240),
            imageView.heightAnchor.constraint(equalToConstant: 240),
        ])

        urlField.lineBreakMode = .byTruncatingMiddle
        urlField.maximumNumberOfLines = 2
        urlField.alignment = .center
        urlField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        urlField.textColor = .secondaryLabelColor
        urlField.preferredMaxLayoutWidth = 290

        let copyButton = NSButton(title: "复制配对链接", target: self, action: #selector(copyURL))
        copyButton.bezelStyle = .rounded

        stack.addArrangedSubview(imageView)
        stack.addArrangedSubview(urlField)
        stack.addArrangedSubview(copyButton)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    func update(url: String) {
        currentURL = url
        urlField.stringValue = url
        imageView.image = generateQR(from: url)
    }

    @objc private func copyURL() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(currentURL, forType: .string)
    }

    private func generateQR(from text: String) -> NSImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

// MARK: - Log Window

final class LogWindowController: NSWindowController {
    private let textView = NSTextView()

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 400),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Remote Codex 日志"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)

        let scroll = NSScrollView(frame: window.contentView!.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        textView.isEditable = false
        textView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        scroll.documentView = textView
        window.contentView?.addSubview(scroll)
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(text: String) {
        textView.string = text
        textView.scrollToEndOfDocument(nil)
    }
}

// MARK: - App Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var config = ConfigStore.load()
    private let manager = BridgeManager()
    private lazy var qrWindow = QRWindowController()
    private lazy var logWindow = LogWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        manager.onChange = { [weak self] in
            self?.refreshMenu()
        }
        refreshMenu()
        manager.start(config: config)
    }

    func applicationWillTerminate(_ notification: Notification) {
        manager.stop()
    }

    private func refreshMenu() {
        if let button = statusItem.button {
            let dot: String
            switch manager.state {
            case .running: dot = "●"
            case .starting: dot = "◐"
            case .stopped: dot = "○"
            case .error: dot = "⚠"
            }
            button.title = "\(dot) RC"
            button.toolTip = "Remote Codex (\(manager.state.rawValue))"
        }

        let menu = NSMenu()

        let statusTitle = manager.lastError != nil
            ? "状态：\(manager.state.rawValue) - \(manager.lastError!)"
            : "状态：\(manager.state.rawValue)（端口 \(config.port)）"
        let statusEntry = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusEntry.isEnabled = false
        menu.addItem(statusEntry)

        if manager.pairingURL != nil {
            let qrItem = NSMenuItem(title: "显示手机配对二维码…", action: #selector(showQR), keyEquivalent: "q")
            qrItem.target = self
            menu.addItem(qrItem)

            let copyItem = NSMenuItem(title: "复制配对地址", action: #selector(copyPairingURL), keyEquivalent: "c")
            copyItem.target = self
            menu.addItem(copyItem)
        }

        menu.addItem(.separator())

        let modeMenu = NSMenu()
        let tsIP = NetworkDetector.headscaleIP()
        let modes: [(id: String, title: String)] = [
            ("headscale", tsIP != nil ? "Headscale / Tailscale 私网 (\(tsIP!))" : "Headscale / Tailscale（未检测到 100.64.x.x）"),
            ("lan", "局域网 Wi-Fi（0.0.0.0）"),
            ("remote", "Cloudflare 外网临时隧道"),
            ("local", "仅本机预览（127.0.0.1）"),
        ]
        for item in modes {
            let entry = NSMenuItem(title: item.title, action: #selector(selectMode(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = item.id
            entry.state = (config.mode == item.id) ? .on : .off
            modeMenu.addItem(entry)
        }
        let modeParent = NSMenuItem(title: "网络模式", action: nil, keyEquivalent: "")
        modeParent.submenu = modeMenu
        menu.addItem(modeParent)

        let proxyMenu = NSMenu()
        let sysProxy = NetworkDetector.systemProxyURL()
        let sysTitle = sysProxy != nil ? "跟随系统代理（\(sysProxy!)）" : "跟随系统代理（当前未开启）"
        let sysItem = NSMenuItem(title: sysTitle, action: #selector(selectProxyMode(_:)), keyEquivalent: "")
        sysItem.target = self
        sysItem.representedObject = "system"
        sysItem.state = (config.proxyMode == "system") ? .on : .off
        proxyMenu.addItem(sysItem)

        let customLabel = config.proxyURL.isEmpty ? "手动设置代理地址…" : "手动代理（\(config.proxyURL)）…"
        let customItem = NSMenuItem(title: customLabel, action: #selector(editCustomProxy), keyEquivalent: "")
        customItem.target = self
        customItem.state = (config.proxyMode == "custom") ? .on : .off
        proxyMenu.addItem(customItem)

        let directItem = NSMenuItem(title: "不使用代理（直连）", action: #selector(selectProxyMode(_:)), keyEquivalent: "")
        directItem.target = self
        directItem.representedObject = "direct"
        directItem.state = (config.proxyMode == "direct") ? .on : .off
        proxyMenu.addItem(directItem)

        let activeProxy = NetworkDetector.effectiveProxy(for: config)
        let proxyParent = NSMenuItem(title: activeProxy != nil ? "代理：\(activeProxy!)" : "代理：直连", action: nil, keyEquivalent: "")
        proxyParent.submenu = proxyMenu
        menu.addItem(proxyParent)

        let cwdItem = NSMenuItem(title: "默认目录：\((config.cwd as NSString).lastPathComponent)", action: #selector(chooseCwd), keyEquivalent: "")
        cwdItem.target = self
        menu.addItem(cwdItem)

        let loginItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = ConfigStore.launchAtLoginEnabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        if manager.state == .running || manager.state == .starting {
            let restartItem = NSMenuItem(title: "重启桥接服务", action: #selector(restartBridge), keyEquivalent: "r")
            restartItem.target = self
            menu.addItem(restartItem)

            let stopItem = NSMenuItem(title: "停止桥接服务", action: #selector(stopBridge), keyEquivalent: "")
            stopItem.target = self
            menu.addItem(stopItem)
        } else {
            let startItem = NSMenuItem(title: "启动桥接服务", action: #selector(restartBridge), keyEquivalent: "r")
            startItem.target = self
            menu.addItem(startItem)
        }

        let logItem = NSMenuItem(title: "查看日志…", action: #selector(showLogs), keyEquivalent: "l")
        logItem.target = self
        menu.addItem(logItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 Remote Codex", action: #selector(quitApp), keyEquivalent: "")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        if logWindow.window?.isVisible == true {
            logWindow.update(text: manager.logsText())
        }
    }

    @objc private func showQR() {
        guard let url = manager.pairingURL else { return }
        qrWindow.update(url: url)
        NSApp.activate(ignoringOtherApps: true)
        qrWindow.showWindow(nil)
    }

    @objc private func copyPairingURL() {
        guard let url = manager.pairingURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        config.mode = mode
        ConfigStore.save(config)
        manager.start(config: config)
    }

    @objc private func selectProxyMode(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String else { return }
        config.proxyMode = mode
        ConfigStore.save(config)
        manager.start(config: config)
    }

    @objc private func editCustomProxy() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "设置代理地址"
        alert.informativeText = "支持 http://、https:// 或 socks5://（例如 http://127.0.0.1:1087 或 http://127.0.0.1:7890）。"
        alert.addButton(withTitle: "保存并重启")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "http://127.0.0.1:1087"
        field.stringValue = config.proxyURL.isEmpty ? (NetworkDetector.systemProxyURL() ?? "") : config.proxyURL
        alert.accessoryView = field
        if alert.runModal() == .alertFirstButtonReturn {
            let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            config.proxyURL = trimmed
            config.proxyMode = trimmed.isEmpty ? "direct" : "custom"
            ConfigStore.save(config)
            manager.start(config: config)
        }
    }

    @objc private func chooseCwd() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: config.cwd)
        if panel.runModal() == .OK, let url = panel.url {
            config.cwd = url.path
            ConfigStore.save(config)
            manager.start(config: config)
        }
    }

    @objc private func toggleLaunchAtLogin() {
        ConfigStore.setLaunchAtLogin(!ConfigStore.launchAtLoginEnabled)
        refreshMenu()
    }

    @objc private func restartBridge() {
        manager.start(config: config)
    }

    @objc private func stopBridge() {
        manager.stop()
    }

    @objc private func showLogs() {
        logWindow.update(text: manager.logsText())
        NSApp.activate(ignoringOtherApps: true)
        logWindow.showWindow(nil)
    }

    @objc private func quitApp() {
        manager.stop()
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
