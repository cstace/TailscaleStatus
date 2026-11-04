// Tailscale Status — a tiny menu bar indicator for Tailscale.
// Filled circle = connected, hollow = disconnected, exclamation = issues.
// Updates instantly from Tailscale's event stream, with a 30s safety recheck.

import AppKit
import ServiceManagement

// MARK: - Model

struct TailscaleState {
    enum Kind { case connected, disconnected, warning, starting }

    var kind: Kind
    var summary: String
    var warnings: [String] = []
    var hostName: String?
    var ipv4: String?
    var tailnet: String?
    var peersOnline = 0
    var peersTotal = 0

    var symbolName: String {
        switch kind {
        // Filled = active, outlined = inactive (the same convention as Location Services)
        case .connected:    return "lock.shield.fill"
        case .disconnected: return "shield.slash"
        case .warning:      return "exclamationmark.shield.fill"
        case .starting:     return "shield"   // pulses while starting
        }
    }

    static func parse(_ data: Data?) -> TailscaleState {
        guard let data, !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return TailscaleState(kind: .disconnected, summary: "Tailscale isn’t running")
        }

        let backend = json["BackendState"] as? String ?? "Unknown"
        let health = json["Health"] as? [String] ?? []

        var state: TailscaleState
        switch backend {
        case "Running":
            state = health.isEmpty
                ? TailscaleState(kind: .connected, summary: "Connected")
                : TailscaleState(kind: .warning, summary: "Connected with issues", warnings: health)
        case "Starting":
            state = TailscaleState(kind: .starting, summary: "Starting…")
        case "Stopped":
            state = TailscaleState(kind: .disconnected, summary: "Disconnected")
        case "NeedsLogin":
            state = TailscaleState(kind: .disconnected, summary: "Logged out")
        case "NeedsMachineAuth":
            state = TailscaleState(kind: .disconnected, summary: "Waiting for device approval")
        default:
            state = TailscaleState(kind: .warning, summary: "Unexpected state: \(backend)")
        }

        if let me = json["Self"] as? [String: Any] {
            state.hostName = me["HostName"] as? String
            state.ipv4 = (me["TailscaleIPs"] as? [String])?.first { !$0.contains(":") }
        }
        state.tailnet = (json["CurrentTailnet"] as? [String: Any])?["Name"] as? String
        if let peers = json["Peer"] as? [String: [String: Any]] {
            state.peersTotal = peers.count
            state.peersOnline = peers.values.filter { $0["Online"] as? Bool == true }.count
        }
        return state
    }
}

// MARK: - Tailscale CLI

enum TailscaleCLI {
    static let path: String? = [
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
    ].first { FileManager.default.isExecutableFile(atPath: $0) }

    /// Runs `tailscale status --json` off the main thread.
    static func status(_ completion: @escaping (Data?) -> Void) {
        guard let path else { return completion(nil) }
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = ["status", "--json"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return completion(nil) }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            completion(data)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private var state = TailscaleState(kind: .starting, summary: "Checking…")
    private var watcher: Process?
    private var pendingRefresh: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem.button?.toolTip = "Tailscale status"
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        updateIcon()
        refresh()
        startWatcher()
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
    }

    // MARK: Status updates

    private func refresh() {
        TailscaleCLI.status { data in
            let newState = TailscaleState.parse(data)
            DispatchQueue.main.async {
                self.state = newState
                self.updateIcon()
            }
        }
    }

    /// Coalesces bursts of events into a single status check.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// Listens to Tailscale's notification stream; any event triggers a recheck.
    private func startWatcher() {
        guard let path = TailscaleCLI.path else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = ["debug", "watch-ipn", "--initial", "--peer-changes=false", "--peer-patches=false"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard !handle.availableData.isEmpty else { return }
            DispatchQueue.main.async { self?.scheduleRefresh() }
        }
        p.terminationHandler = { [weak self] _ in
            out.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                self?.refresh()
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.startWatcher() }
            }
        }
        do { try p.run(); watcher = p } catch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.startWatcher() }
        }
    }

    private func updateIcon() {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        let image = NSImage(systemSymbolName: state.symbolName,
                            accessibilityDescription: "Tailscale: \(state.summary)")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        statusItem.button?.image = image
        state.kind == .starting ? startPulse() : stopPulse()
    }

    // MARK: Pulse while starting

    private var pulseTimer: Timer?

    private func startPulse() {
        guard pulseTimer == nil, let button = statusItem.button else { return }
        var dim = true
        pulseTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { _ in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.8
                button.animator().alphaValue = dim ? 0.35 : 1
            }
            dim.toggle()
        }
        pulseTimer?.fire()
    }

    private func stopPulse() {
        pulseTimer?.invalidate()
        pulseTimer = nil
        statusItem.button?.alphaValue = 1
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
        menu.removeAllItems()

        if #available(macOS 14.0, *) {
            menu.addItem(.sectionHeader(title: "Tailscale status"))
        } else {
            let header = NSMenuItem(title: "Tailscale status", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
        }

        let summary = info(state.summary)
        summary.image = NSImage(systemSymbolName: state.symbolName, accessibilityDescription: nil)
        menu.addItem(summary)
        for warning in state.warnings { menu.addItem(info("⚠︎ \(warning)")) }

        if state.kind == .connected || state.kind == .warning {
            menu.addItem(.separator())
            if let host = state.hostName { menu.addItem(info("This Mac: \(host)")) }
            if let ip = state.ipv4 {
                let ipItem = NSMenuItem(title: "IP: \(ip)", action: #selector(copyIP), keyEquivalent: "")
                ipItem.target = self
                ipItem.toolTip = "Click to copy"
                menu.addItem(ipItem)
            }
            if let tailnet = state.tailnet { menu.addItem(info("Tailnet: \(tailnet)")) }
            if state.peersTotal > 0 {
                menu.addItem(info("Devices online: \(state.peersOnline) of \(state.peersTotal)"))
            }
        }

        menu.addItem(.separator())
        menu.addItem(action("Open Tailscale", #selector(openTailscale)))
        let login = action("Launch at Login", #selector(toggleLaunchAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(action("Quit Tailscale Status", #selector(quit), key: "q"))
    }

    private func info(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = true  // readable, not greyed out
        return item
    }

    private func action(_ title: String, _ selector: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func copyIP() {
        guard let ip = state.ipv4 else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ip, forType: .string)
    }

    @objc private func openTailscale() {
        let ids = ["io.tailscale.ipn.macsys", "io.tailscale.ipn.macos"]
        if let url = ids.lazy.compactMap({ NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }).first {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
    }

    @objc private func quit() {
        watcher?.terminate()
        NSApp.terminate(nil)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
