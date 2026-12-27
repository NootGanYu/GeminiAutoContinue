import AppKit
import ApplicationServices

// SwiftUI lists may expose the row press, row selection or list selection.
private func selectChat(_ row: Node, log: (String) -> Void) -> Bool {
    guard let list = row.parent, isSidebar(list), let chat = Chat(row) else { return false }
    let live = Node(el: chat.labelNode.el)
    guard live.enabled, live.role == chat.labelNode.role, labels(live) == labels(chat.labelNode) else {
        log("边栏行发生变化，已跳过")
        return false
    }
    // A SwiftUI button inside an outline cell can own navigation even when
    // selection on the outer row only changes the outline highlight.
    var target: Node? = chat.labelNode
    while let item = target, item !== list {
        if press(item) { return true }
        target = item.parent
    }
    if AXUIElementSetAttributeValue(list.el, kAXSelectedRowsAttribute as CFString, [row.el] as CFArray) == .success {
        return true
    }
    if AXUIElementSetAttributeValue(row.el, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success {
        return true
    }
    if AXUIElementSetAttributeValue(list.el, kAXSelectedChildrenAttribute as CFString, [row.el] as CFArray) == .success {
        return true
    }
    log("Gemini 未接受边栏行的按下或选中操作")
    return false
}

private func canNavigate(_ app: NSRunningApplication, window: Node) -> Bool {
    // Avoid switching under a user typing in Gemini, scrolling or choosing a chat.
    if app.isActive {
        let events: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .scrollWheel]
        if events.contains(where: { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) < 2 }) {
            return false
        }
    }
    return !allNodes(window).contains {
        ($0.role == "AXTextField" || $0.role == "AXTextArea") && !$0.value.isEmpty &&
            (axAttr($0.el, kAXFocusedAttribute as String) as? Bool) == true
    }
}

private func sendCommandReturn(_ app: NSRunningApplication, window: Node) -> Bool {
    let pid = app.processIdentifier
    guard app.isActive,
          let focused = axAttr(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute as String),
          CFEqual(focused, window.el),
          let down = CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: false) else { return false }
    for event in [down, up] {
        event.flags = .maskCommand
        event.postToPid(pid)
    }
    return true
}

private func performAction(_ action: MonitorAction, app: NSRunningApplication, window: Node,
                           forceKey: Bool, log: (String) -> Void) -> Bool {
    // The snapshot may have taken several hundred ms. Fail closed if it is stale.
    guard axString(window.el, kAXTitleAttribute as String) == window.title else { return false }
    switch action {
    case .select(let row):
        return selectChat(row, log: log)
    case .confirm(let match, let visiting):
        let live = Node(el: match.button.el)
        guard live.enabled, live.role == "AXButton", labels(live) == labels(match.button) else { return false }
        let scope = visiting ? "待处理会话" : "当前会话"
        if !forceKey && press(match.button) {
            log("\(scope)已按下“\(match.title)”")
            return true
        }
        // After automatic navigation, only an explicit --key may use a shortcut.
        if (forceKey || (!visiting && match.shortcutHint)) && sendCommandReturn(app, window: window) {
            log("\(scope)已向 Gemini 发送 ⌘↩")
            return true
        }
        log("\(scope)无法按下“\(match.title)”，未发送快捷键")
        return false
    }
}

final class GeminiMonitor {
    private var sessions: [AXUIElement: SessionMonitor] = [:]

    func poll(dryRun: Bool = false, forceKey: Bool = false, once: Bool = false,
              switchChats: Bool = true, running: () -> Bool = { true }, log: (String) -> Void) -> Bool {
        var liveWindows = Set<AXUIElement>()
        var confirmed = false
        for app in geminiApps() {
            let windows = snapshot(for: app.processIdentifier)
            let openChats = Set(windows.compactMap(chatTitle))
            let visiting = windows.first { sessions[$0.el]?.isVisiting == true }
            var navigating = visiting?.el
            for window in windows {
                let id = window.el
                liveWindows.insert(id)
                if once, let navigating, navigating != id { continue }
                guard running() else { return false }
                var session = sessions[id] ?? SessionMonitor()
                let canSwitch = switchChats && (navigating == nil || navigating == id)
                    && (!forceKey || app.isActive) && canNavigate(app, window: window)
                let acted = session.tick(window: window, now: ProcessInfo.processInfo.systemUptime,
                                         canSwitch: canSwitch, dryRun: dryRun, openChats: openChats, perform: { action in
                    running() && performAction(action, app: app, window: window, forceKey: forceKey, log: log)
                }, log: log)
                sessions[id] = session
                if session.isVisiting { navigating = id }
                if once && (acted || session.isVisiting) { return acted }
                confirmed = confirmed || acted
            }
        }
        sessions = sessions.filter { liveWindows.contains($0.key) }
        return confirmed || (once && dryRun)
    }
}
