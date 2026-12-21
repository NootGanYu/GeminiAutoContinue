import SwiftUI
import AppKit
import ApplicationServices
import Combine

let GEMINI_BUNDLE_ID = "com.google.GeminiMacOS"

// MARK: - AX helpers

func axAttr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(el, name as CFString, &value)
    return err == .success ? value : nil
}

func axString(_ el: AXUIElement, _ name: String) -> String? {
    guard let v = axAttr(el, name) else { return nil }
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    return nil
}

func axChildren(_ el: AXUIElement) -> [AXUIElement] {
    if let arr = axAttr(el, kAXChildrenAttribute as String) as? [AXUIElement] {
        return arr
    }
    return []
}

final class Node {
    let el: AXUIElement
    let role: String
    let title: String
    let desc: String
    let value: String
    let help: String
    let enabled: Bool
    var children: [Node] = []
    weak var parent: Node?

    init(el: AXUIElement) {
        self.el = el
        self.role = axString(el, kAXRoleAttribute as String) ?? ""
        self.title = axString(el, kAXTitleAttribute as String) ?? ""
        self.desc = axString(el, kAXDescriptionAttribute as String) ?? ""
        self.value = axString(el, kAXValueAttribute as String) ?? ""
        self.help = axString(el, kAXHelpAttribute as String) ?? ""
        self.enabled = (axAttr(el, kAXEnabledAttribute as String) as? NSNumber)?.boolValue ?? true
    }

    var combined: String {
        return [title, desc, value, help].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

let pruneRoles: Set<String> = [
    "AXTextArea", "AXTextField", "AXMenuBar", "AXMenu", "AXMenuItem"
]

func allNodes(_ root: Node) -> [Node] {
    var out: [Node] = []
    var stack: [Node] = [root]
    while let n = stack.popLast() {
        out.append(n)
        stack.append(contentsOf: n.children)
    }
    return out
}

func normalized(_ s: String) -> String {
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
}

func buttonTexts(_ n: Node) -> [String] {
    return [n.title, n.desc, n.value, n.help].map(normalized).filter { !$0.isEmpty }
}

let strongConfirmLabels = [
    "继续", "允许", "同意", "确认", "确定", "批准", "授权", "接受", "是", "好的", "好",
    "仍然继续", "继续执行", "允许访问", "始终允许", "允许一次", "允许全部", "始终同意",
    "允许并继续", "全部允许", "打开系统设置", "前往系统设置", "去设置", "前往设置",
    "重启并继续", "重试", "再试一次",
    "continue", "allow", "approve", "confirm", "yes", "ok", "okay", "grant", "accept",
    "proceed", "resume", "continue anyway", "allow once", "allow all", "always allow",
    "proceed anyway", "i agree", "agree", "allow and continue", "open settings",
    "open system settings", "go to settings", "restart and continue", "try again", "retry"
]

let actionConfirmLabels = [
    "运行", "打开", "连接", "启用", "发送", "提交", "删除", "重置", "移除", "安装", "更新",
    "run", "open", "connect", "enable", "send", "submit", "delete", "reset", "remove",
    "install", "update"
]

let denyLabels = [
    "拒绝", "停止", "取消", "关闭", "否", "不允许", "暂不", "稍后", "不用了", "返回", "再想想",
    "deny", "stop", "cancel", "close", "no", "reject", "decline", "dismiss", "back",
    "later", "not now", "never mind"
]

let shortcutMarkers = [
    "⌘↩", "⌘⏎", "⌘↵", "cmd+return", "command+return",
    "cmd+enter", "command+enter", "cmd return", "cmd enter"
]

func matchesLabel(_ text: String, _ labels: [String]) -> Bool {
    let t = normalized(text)
    if t.isEmpty { return false }
    let low = t.lowercased()
    for label in labels {
        let l = label.lowercased()
        if low == l { return true }
        if low.hasPrefix(l) {
            let rest = low.dropFirst(l.count)
            let restTrim = rest.trimmingCharacters(in: .whitespacesAndNewlines)
            if restTrim.isEmpty { return true }
            if restTrim.count <= 10 && (
                restTrim == "esc" ||
                restTrim.contains("⌘") || restTrim.contains("↩") ||
                restTrim.contains("⏎") || restTrim.contains("↵") ||
                restTrim.contains("return") || restTrim.contains("enter")
            ) {
                return true
            }
        }
    }
    return false
}

enum ConfirmKind {
    case strong
    case action
}

func confirmKind(_ n: Node) -> ConfirmKind? {
    guard n.role == "AXButton" else { return nil }
    let texts = buttonTexts(n)
    if texts.contains(where: { matchesLabel($0, strongConfirmLabels) }) { return .strong }
    if texts.contains(where: { matchesLabel($0, actionConfirmLabels) }) { return .action }
    return nil
}

func isDenyButton(_ n: Node) -> Bool {
    guard n.role == "AXButton" else { return false }
    return buttonTexts(n).contains(where: { matchesLabel($0, denyLabels) })
}

struct Match {
    let button: Node
    let container: Node
    let title: String
    let shortcutHint: Bool
}

func findMatch(roots: [Node]) -> Match? {
    for root in roots {
        let nodes = allNodes(root)
        for candidate in nodes {
            guard let kind = confirmKind(candidate), candidate.enabled else { continue }
            var ancestor = candidate.parent
            while let a = ancestor {
                let subtree = allNodes(a)
                if subtree.contains(where: isDenyButton) {
                    let text = subtree.map { $0.combined }.joined(separator: " ")
                    let low = text.lowercased()
                    let hasShortcut = shortcutMarkers.contains(where: { low.contains($0) }) ||
                        buttonTexts(candidate).contains(where: { t in
                            shortcutMarkers.contains(where: { t.lowercased().contains($0) })
                        })
                    if kind == .action && !hasShortcut {
                        ancestor = a.parent
                        continue
                    }
                    let title = buttonTexts(candidate).first ?? candidate.title
                    return Match(button: candidate, container: a, title: title, shortcutHint: hasShortcut)
                }
                ancestor = a.parent
            }
        }
    }
    return nil
}

func geminiApps() -> [NSRunningApplication] {
    return NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == GEMINI_BUNDLE_ID }
}

func snapshot(for pid: pid_t) -> [Node] {
    let appEl = AXUIElementCreateApplication(pid)
    var rootEls: [AXUIElement] = []
    if let wins = axAttr(appEl, kAXWindowsAttribute as String) as? [AXUIElement] {
        rootEls.append(contentsOf: wins)
    }
    if rootEls.isEmpty {
        rootEls.append(contentsOf: axChildren(appEl))
    }

    var roots: [Node] = []
    var queue: [(AXUIElement, Node?)] = rootEls.map { ($0, nil) }
    var index = 0
    var budget = 6000
    while index < queue.count && budget > 0 {
        let (el, parent) = queue[index]
        index += 1
        budget -= 1
        let node = Node(el: el)
        node.parent = parent
        if let p = parent {
            p.children.append(node)
        } else {
            roots.append(node)
        }
        if !pruneRoles.contains(node.role) {
            for child in axChildren(el) {
                queue.append((child, node))
            }
        }
    }
    return roots
}

func press(_ node: Node) -> Bool {
    let err = AXUIElementPerformAction(node.el, kAXPressAction as CFString)
    return err == .success
}

func sendCommandReturn(pid: pid_t) {
    if let app = NSRunningApplication(processIdentifier: pid) {
        app.activate()
    }
    usleep(180_000)
    let source = CGEventSource(stateID: .hidSystemState)
    if let down = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: true) {
        down.flags = .maskCommand
        down.post(tap: .cghidEventTap)
    }
    if let up = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: false) {
        up.flags = .maskCommand
        up.post(tap: .cghidEventTap)
    }
}

// MARK: - Monitor

final class Monitor: ObservableObject {
    @Published var isRunning = true
    @Published var trusted = AXIsProcessTrusted()
    @Published var lastEvent = "等待启动"
    @Published var logLines: [String] = []

    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "local.gemini-auto-continue.monitor")
    private let stateLock = NSLock()
    private var runningFlag = true
    private var lastActionAt = Date.distantPast
    private var confirmedCount = 0
    private var logHandle: FileHandle?
    private let maxLogLines = 300
    private let logPath: String = NSString(string: "~/Library/Logs/GeminiAutoContinue.log").expandingTildeInPath

    var statusText: String {
        if !isRunning { return "已停用" }
        return trusted ? "监听中" : "等待辅助功能权限"
    }

    init() {
        setupLog()
        loadRecentLog()
        startTimer()
        if AXIsProcessTrusted() {
            log("启动 GUI：监听 Gemini 的确认弹窗（所有类型）")
        } else {
            log("启动 GUI：等待辅助功能权限")
        }
    }

    private func setupLog() {
        let fm = FileManager.default
        let dir = (logPath as NSString).deletingLastPathComponent
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: logPath) {
            fm.createFile(atPath: logPath, contents: nil)
        }
        logHandle = FileHandle(forWritingAtPath: logPath)
        logHandle?.seekToEndOfFile()
    }

    private func loadRecentLog() {
        guard let data = FileManager.default.contents(atPath: logPath),
              let text = String(data: data, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let recent = Array(lines.suffix(maxLogLines))
        DispatchQueue.main.async {
            self.logLines = recent
            if let last = recent.last {
                self.lastEvent = last
            }
        }
    }

    private func log(_ message: String) {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        let line = "[\(f.string(from: Date()))] \(message)"
        if let data = (line + "\n").data(using: .utf8) {
            logHandle?.write(data)
        }
        DispatchQueue.main.async {
            self.logLines.append(line)
            if self.logLines.count > self.maxLogLines {
                self.logLines.removeFirst(self.logLines.count - self.maxLogLines)
            }
            self.lastEvent = message
        }
    }

    private func startTimer() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 0.2, repeating: 0.4)
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    func start() {
        stateLock.lock()
        runningFlag = true
        stateLock.unlock()
        DispatchQueue.main.async {
            self.isRunning = true
            self.lastEvent = "已开始监听"
        }
        log("已开始监听")
        if !AXIsProcessTrusted() {
            requestPermission()
        }
    }

    func stop() {
        stateLock.lock()
        runningFlag = false
        stateLock.unlock()
        DispatchQueue.main.async {
            self.isRunning = false
            self.lastEvent = "已停止监听"
        }
        log("已停止监听")
    }

    func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        let now = AXIsProcessTrusted()
        DispatchQueue.main.async {
            self.trusted = now
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func isRunningNow() -> Bool {
        stateLock.lock()
        let v = runningFlag
        stateLock.unlock()
        return v
    }

    private func tick() {
        let trustedNow = AXIsProcessTrusted()
        if trustedNow != trusted {
            DispatchQueue.main.async {
                self.trusted = trustedNow
            }
            log(trustedNow ? "辅助功能权限已获得" : "辅助功能权限已失效")
        }
        guard trustedNow, isRunningNow() else { return }

        for app in geminiApps() {
            let pid = app.processIdentifier
            let roots = snapshot(for: pid)
            guard let match = findMatch(roots: roots) else { continue }
            if Date().timeIntervalSince(lastActionAt) < 1.5 { continue }

            let preview = match.container.combined.replacingOccurrences(of: "\n", with: " ")
            let short = preview.count > 160 ? String(preview.prefix(160)) + "…" : preview

            var acted = false
            if press(match.button) {
                acted = true
                log("检测到确认弹窗，已按下“\(match.title)”：\(short)")
            } else {
                sendCommandReturn(pid: pid)
                acted = true
                log("检测到确认弹窗，已发送 ⌘↩：\(short)")
            }
            guard acted else { continue }

            lastActionAt = Date()
            confirmedCount += 1
            let event = "已确认“\(match.title)”（累计 \(confirmedCount) 次）"
            DispatchQueue.main.async {
                self.lastEvent = event
            }
            Thread.sleep(forTimeInterval: 0.8)
        }
    }
}

// MARK: - SwiftUI UI

struct ContentView: View {
    @EnvironmentObject var monitor: Monitor

    private var permissionColor: Color {
        monitor.trusted ? .green : .red
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(permissionColor).frame(width: 12, height: 12)
                Text("Gemini 自动确认").font(.headline)
                Spacer()
                Text(monitor.trusted ? "权限已授权" : "需要辅助功能权限")
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(permissionColor.opacity(0.18))
                    .foregroundStyle(permissionColor)
                    .clipShape(Capsule())
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: monitor.trusted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(permissionColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(monitor.trusted
                         ? "权限已请求成功，正在监听 Gemini 确认弹窗。"
                         : "权限未获取：请点击「请求辅助功能权限」，并在系统设置 → 隐私与安全性 → 辅助功能中勾选本应用。如果系统设置里已开启但仍显示红色，请把开关关闭再打开，或用「-」移除后重新添加（应用重新编译后需要重新授权）。")
                        .font(.callout)
                        .foregroundStyle(monitor.trusted ? Color.primary : Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("当前状态：\(monitor.statusText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 10) {
                Button(monitor.isRunning ? "停止监听" : "开始监听") {
                    if monitor.isRunning {
                        monitor.stop()
                    } else {
                        monitor.start()
                    }
                }
                Button("请求辅助功能权限") {
                    monitor.requestPermission()
                }
                Button("打开系统设置") {
                    monitor.openAccessibilitySettings()
                }
            }

            Divider()

            HStack {
                Text("运行日志").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("最新：\(monitor.lastEvent)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if monitor.logLines.isEmpty {
                            Text("暂无日志")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        ForEach(Array(monitor.logLines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Color.clear.frame(height: 1).id("logBottom")
                    }
                    .padding(8)
                }
                .frame(height: 170)
                .background(Color.black.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .onChange(of: monitor.logLines.count) { _ in
                    proxy.scrollTo("logBottom", anchor: .bottom)
                }
            }
        }
        .padding(18)
        .frame(width: 560, height: 420, alignment: .topLeading)
        .onAppear {
            if !monitor.trusted {
                monitor.requestPermission()
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
}

@main
struct GeminiAutoContinueApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var monitor = Monitor()

    var body: some Scene {
        WindowGroup("Gemini 自动确认") {
            ContentView().environmentObject(monitor)
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
