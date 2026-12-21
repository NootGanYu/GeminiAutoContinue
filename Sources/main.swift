import Cocoa
import ApplicationServices

// Gemini desktop (com.google.GeminiMacOS) confirmation auto-approver.
// Watches the Gemini AX tree for confirmation cards (backup, network access,
// command approval, folder access, etc.) and presses the affirmative button
// (e.g. 允许 / 继续), falling back to sending ⌘↩.

let GEMINI_BUNDLE_ID = "com.google.GeminiMacOS"

struct Options {
    var dryRun = false
    var forceKey = false
    var once = false
    var interval: TimeInterval = 0.4
    var promptPermission = false
    var dump = false
    var logPath: String = NSString(string: "~/Library/Logs/gemini-auto-continue.log").expandingTildeInPath
}

var opts = Options()
var logHandle: FileHandle?

func setupLog() {
    let fm = FileManager.default
    let dir = (opts.logPath as NSString).deletingLastPathComponent
    try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    if !fm.fileExists(atPath: opts.logPath) {
        fm.createFile(atPath: opts.logPath, contents: nil)
    }
    logHandle = FileHandle(forWritingAtPath: opts.logPath)
    logHandle?.seekToEndOfFile()
}

func log(_ message: String) {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    let line = "[\(f.string(from: Date()))] \(message)\n"
    if let data = line.data(using: .utf8) {
        logHandle?.write(data)
        FileHandle.standardError.write(data)
    }
}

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

// Skip only irrelevant subtrees. Do NOT prune scroll areas: the confirmation
// card can be rendered inline inside the chat transcript.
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
                        // Action-looking buttons (打开/运行/删除…) only count as a
                        // confirmation when the card advertises the ⌘↩ shortcut.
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

func dumpTree(_ node: Node, indent: String = "", depth: Int = 0) {
    if depth > 20 { return }
    let text = node.combined.replacingOccurrences(of: "\n", with: " ")
    let short = text.count > 100 ? String(text.prefix(100)) + "…" : text
    print("\(indent)\(node.role) \(short)")
    for c in node.children {
        dumpTree(c, indent: indent + "  ", depth: depth + 1)
    }
}

func parseArgs() {
    var i = 1
    let args = CommandLine.arguments
    while i < args.count {
        switch args[i] {
        case "--dry-run":
            opts.dryRun = true
        case "--key":
            opts.forceKey = true
        case "--once":
            opts.once = true
        case "--dump":
            opts.dump = true
        case "--prompt-permission":
            opts.promptPermission = true
        case "--interval":
            i += 1
            if i < args.count, let v = Double(args[i]) { opts.interval = max(0.1, v) }
        case "--log":
            i += 1
            if i < args.count { opts.logPath = NSString(string: args[i]).expandingTildeInPath }
        case "--help", "-h":
            print("""
            用法: gemini-auto-continue [选项]
              --dry-run            只检测并记录，不自动确认
              --key                直接用 ⌘↩ 快捷键（默认优先点击“允许/继续”按钮）
              --once               自动确认一次后退出
              --interval <秒>      轮询间隔，默认 0.4
              --dump               打印 Gemini 当前辅助功能树后退出（需辅助功能权限）
              --prompt-permission  启动时请求辅助功能权限
              --log <路径>         日志文件，默认 ~/Library/Logs/gemini-auto-continue.log
            """)
            exit(0)
        default:
            break
        }
        i += 1
    }
}

parseArgs()
setupLog()

if opts.dump {
    guard AXIsProcessTrusted() else {
        log("缺少辅助功能权限。请到 系统设置 → 隐私与安全性 → 辅助功能 中为本程序/终端开启权限。")
        exit(2)
    }
    guard let app = geminiApps().first else {
        log("没有找到正在运行的 Gemini 应用（\(GEMINI_BUNDLE_ID)）")
        exit(1)
    }
    for root in snapshot(for: app.processIdentifier) {
        dumpTree(root)
    }
    exit(0)
}

if opts.promptPermission {
    let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
}

if !AXIsProcessTrusted() {
    log("缺少辅助功能权限。请到 系统设置 → 隐私与安全性 → 辅助功能 中为 gemini-auto-continue（或运行它的终端）开启权限；授权后会自动继续。")
    while !AXIsProcessTrusted() {
        Thread.sleep(forTimeInterval: 3.0)
    }
    log("辅助功能权限已获得")
}

log("启动：监听 Gemini 的确认弹窗（所有类型，间隔 \(opts.interval)s，dryRun=\(opts.dryRun)，forceKey=\(opts.forceKey)）")

var lastActionAt = Date.distantPast
var confirmedCount = 0

while true {
    let apps = geminiApps()
    if apps.isEmpty {
        if opts.dump { log("Gemini 未运行") }
        Thread.sleep(forTimeInterval: max(1.0, opts.interval))
        continue
    }

    for app in apps {
        let pid = app.processIdentifier
        let roots = snapshot(for: pid)
        guard let match = findMatch(roots: roots) else { continue }

        let preview = match.container.combined.replacingOccurrences(of: "\n", with: " ")
        let short = preview.count > 160 ? String(preview.prefix(160)) + "…" : preview

        // Avoid re-triggering while the dialog is animating away.
        if Date().timeIntervalSince(lastActionAt) < 1.5 { continue }

        if opts.dryRun {
            log("检测到确认弹窗（dry-run，不操作）：按钮=\(match.title)｜\(short)")
            lastActionAt = Date()
            continue
        }

        log("检测到确认弹窗，自动选择“\(match.title)”：\(short)")

        var acted = false
        if !opts.forceKey {
            if press(match.button) {
                log("已通过辅助功能按下“\(match.title)”按钮")
                acted = true
            } else {
                log("AXPress 失败，改用 ⌘↩ 快捷键")
            }
        }
        if !acted {
            sendCommandReturn(pid: pid)
            log("已向 Gemini 发送 ⌘↩ 快捷键")
        }

        lastActionAt = Date()
        confirmedCount += 1
        if opts.once {
            log("已自动确认 \(confirmedCount) 次，退出")
            exit(0)
        }
        Thread.sleep(forTimeInterval: 0.8)
    }

    Thread.sleep(forTimeInterval: opts.interval)
}
