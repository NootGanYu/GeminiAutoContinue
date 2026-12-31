import AppKit
import ApplicationServices

let GEMINI_BUNDLE_ID = "com.google.GeminiMacOS"

func axAttr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(el, name as CFString, &value)
    return err == .success ? value : nil
}

func axString(_ el: AXUIElement, _ name: String) -> String? {
    guard let v = axAttr(el, name) else { return nil }
    if let s = v as? String { return s }
    if let n = v as? NSNumber { return n.stringValue }
    if let text = v as? NSAttributedString { return text.string }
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

    init(el: AXUIElement, role: String, title: String, desc: String, value: String, help: String, enabled: Bool) {
        self.el = el
        self.role = role
        self.title = title
        self.desc = desc
        self.value = value
        self.help = help
        self.enabled = enabled
    }

    convenience init(el: AXUIElement) {
        self.init(el: el,
                  role: axString(el, kAXRoleAttribute as String) ?? "",
                  title: axString(el, kAXTitleAttribute as String) ?? "",
                  desc: axString(el, kAXDescriptionAttribute as String) ?? "",
                  value: axString(el, kAXValueAttribute as String) ?? "",
                  help: axString(el, kAXHelpAttribute as String) ?? "",
                  enabled: (axAttr(el, kAXEnabledAttribute as String) as? NSNumber)?.boolValue ?? true)
    }

    // ARC would otherwise release a deep chain recursively via Array.deinit.
    // Leave subtrees held by a different owner (e.g. a live Match) intact.
    deinit {
        guard !children.isEmpty else { return }
        var pending = children
        children = []
        while var child = pending.popLast() {
            guard isKnownUniquelyReferenced(&child), !child.children.isEmpty else { continue }
            pending.append(contentsOf: child.children)
            child.children = []
        }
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

func labels(_ n: Node) -> [String] {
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
    "拒绝", "停止", "取消", "关闭", "否", "不允许", "暂不", "稍后", "不用了", "返回", "再想想", "以后再说",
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
    let texts = labels(n)
    if texts.contains(where: { matchesLabel($0, strongConfirmLabels) }) { return .strong }
    if texts.contains(where: { matchesLabel($0, actionConfirmLabels) }) { return .action }
    return nil
}

func isDenyButton(_ n: Node) -> Bool {
    guard n.role == "AXButton" else { return false }
    return labels(n).contains(where: { matchesLabel($0, denyLabels) })
}

struct Match {
    let button: Node
    let container: Node
    let title: String
    let shortcutHint: Bool
}

// Apply the same boundary both walking up from a candidate and looking down
// for its cancel button. A composer action must not borrow a transcript button.
private let boundaries: Set<String> = [
    "AXWindow", "AXSplitGroup", "AXScrollArea", "AXList", "AXTable", "AXOutline", "AXToolbar"
]

private func cardNodes(_ group: Node) -> [Node] {
    var nodes = [group]
    var index = 0
    while index < nodes.count {
        let children = nodes[index].children
        nodes.append(contentsOf: children.filter { !boundaries.contains($0.role) && $0.role != "AXRow" })
        index += 1
    }
    return nodes
}

func findMatch(in window: Node, visiting: Bool = false) -> Match? {
    var stack = [window]
    while let node = stack.popLast() {
        if isSidebar(node) || node.role == "AXToolbar" || node.role == "AXColumn" { continue }
        stack.append(contentsOf: node.children)
        guard node.enabled, let kind = confirmKind(node) else { continue }
        // Navigating to a flag must not turn a generic action (e.g. Delete,
        // Send, Open) into a confirmation based on a shortcut alone.
        if visiting && kind == .action { continue }
        var ancestor = node.parent
        while let group = ancestor, !boundaries.contains(group.role) {
            let subtree = cardNodes(group)
            if subtree.contains(where: { $0.enabled && isDenyButton($0) }) {
                let hasShortcut = subtree.contains { item in
                    let text = item.combined.lowercased()
                    return shortcutMarkers.contains(where: text.contains)
                }
                if kind == .strong || hasShortcut {
                    return Match(button: node, container: group, title: labels(node).first ?? node.title,
                                 shortcutHint: hasShortcut)
                }
            }
            if group.role == "AXRow" { break }
            ancestor = group.parent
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

    // AX elements can appear in separate branches. Reject cycles only on the active path.
    let limit = 6000
    var roots: [Node] = []
    var queue: [(AXUIElement, Node?)] = rootEls.prefix(limit).map { ($0, nil) }
    var index = 0
    while index < queue.count {
        let (el, parent) = queue[index]
        index += 1
        let node = Node(el: el)
        node.parent = parent
        if let p = parent {
            p.children.append(node)
        } else {
            roots.append(node)
        }
        guard queue.count < limit, !pruneRoles.contains(node.role) else { continue }
        childLoop: for child in axChildren(el) {
            var ancestor: Node? = node
            while let current = ancestor {
                if CFEqual(current.el, child) { continue childLoop }
                ancestor = current.parent
            }
            queue.append((child, node))
            if queue.count == limit { break }
        }
    }
    return roots
}

func press(_ node: Node) -> Bool {
    let err = AXUIElementPerformAction(node.el, kAXPressAction as CFString)
    return err == .success
}
