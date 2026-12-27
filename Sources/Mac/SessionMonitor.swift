import Foundation

// macOS can insert bidi formatting marks independently into the window
// title, interpolated chat name and translated status. Keep punctuation.
private func plainLabel(_ text: String) -> String {
    normalized(String(text.unicodeScalars.filter { !$0.properties.isBidiControl }))
}

func isSidebar(_ node: Node) -> Bool {
    ["AXList", "AXOutline", "AXTable", "AXGroup"].contains(node.role) &&
        [node.title, node.desc, node.value].contains { ["边栏", "側欄", "Sidebar"].contains(plainLabel($0)) }
}

struct Chat {
    let row: Node
    let labelNode: Node
    let name: String
    let pending: Bool

    private static let attention = ["需要注意", "需要處理", "needs attention"]
    private static let badges = attention + ["进行中", "准备就绪", "進行中", "已有結果", "準備就緒",
                                             "in progress", "ready", "未读", "unread"]

    init?(_ row: Node) {
        // AXOutline exposes the same cells under AXRow and AXColumn. Only
        // inspect each row once, including the control inside its cell.
        guard ["AXRow", "AXGroup", "AXButton"].contains(row.role) else { return nil }
        self.row = row
        var plain: (Node, String)?
        var items = [row]
        while let item = items.popLast() {
            if ["AXMenuButton", "AXMenu", "AXColumn"].contains(item.role) { continue }
            items.append(contentsOf: item.children.reversed())
            for field in [item.title, item.desc, item.value] where !field.isEmpty {
                let label = plainLabel(field)
                guard !label.isEmpty, label != "0", label != "1", !label.contains("\n") else { continue }
                if plain == nil { plain = (item, label) }
                // Gemini formats badges as “name”，需要注意 or name, Needs attention.
                // A name itself may contain commas.
                guard let separator = label.lastIndex(where: { $0 == "," || $0 == "，" }) else { continue }
                let badge = normalized(String(label[label.index(after: separator)...])).lowercased()
                guard Self.badges.contains(badge) else { continue }
                var text = normalized(String(label[..<separator]))
                if (text.hasPrefix("“") && text.hasSuffix("”")) || (text.hasPrefix("「") && text.hasSuffix("」")) {
                    text = String(text.dropFirst().dropLast())
                }
                guard !text.isEmpty else { continue }
                name = text
                labelNode = item
                pending = Self.attention.contains(badge)
                return
            }
        }
        guard let plain else { return nil }
        (labelNode, name) = plain
        pending = false
    }
}

func chatTitle(_ window: Node) -> String? {
    let title = plainLabel(window.title)
    for prefix in ["Gemini - ", "Gemini — "] where title.hasPrefix(prefix) {
        return String(title.dropFirst(prefix.count))
    }
    return nil
}

private struct Sidebar {
    let chats: [Chat]
    let current: String?
    let list: Node?

    init(_ window: Node) {
        list = allNodes(window).first(where: isSidebar)
        let rows = list?.children.compactMap(Chat.init) ?? []
        let counts = Dictionary(grouping: rows, by: \.name)
        chats = rows.filter { $0.row.enabled && counts[$0.name]?.count == 1 }
        // AXSelected is not consistently exposed on Gemini's SwiftUI rows.
        // Verify the title of this specific window on every fresh snapshot.
        let title = chatTitle(window)
        current = chats.first { $0.name == title }?.name
    }
}

enum MonitorAction {
    case select(Node)
    case confirm(Match, visiting: Bool)
}

// One state machine per window. Never retain a row or button across snapshots:
// the sidebar reorders as tasks run and the transcript loads asynchronously.
struct SessionMonitor {
    private struct Visit {
        let origin: String
        let target: String
        let started: TimeInterval
        var arrived: TimeInterval?
        var attempted: TimeInterval?
    }

    private var visit: Visit?
    private var retryAfter: [String: TimeInterval] = [:]
    private var lastCard: String?
    private var nextAction: TimeInterval = 0
    private var reportedSidebar = false
    var isVisiting: Bool { visit != nil }

    mutating func tick(window: Node, now: TimeInterval, canSwitch: Bool = true, dryRun: Bool = false,
                       openChats: Set<String> = [], perform: (MonitorAction) -> Bool, log: (String) -> Void = { _ in }) -> Bool {
        guard now >= nextAction else { return false }
        let sidebar = Sidebar(window)
        let match = findMatch(in: window, visiting: visit != nil)
        let pending = sidebar.chats.filter { $0.pending && $0.name != sidebar.current && !openChats.contains($0.name) }
        if !reportedSidebar, chatTitle(window) != nil {
            reportedSidebar = true
            if sidebar.current != nil {
                let role = sidebar.chats.first { $0.name == sidebar.current }?.labelNode.role ?? ""
                log("已匹配当前会话（\(role)），另有 \(pending.count) 个会话需要注意")
            } else if let list = sidebar.list {
                let rows = list.children.filter { $0.role == "AXRow" }
                let roles = Set(rows.flatMap(allNodes).map(\.role)).sorted().joined(separator: ", ")
                log("边栏有 \(rows.count) 行（\(roles)），识别到 \(sidebar.chats.count) 个不同名称，当前会话未匹配")
            } else {
                log("未找到 Gemini 边栏，请展开边栏")
            }
        }

        if dryRun {
            if let match { log("检测到“\(match.title)”（dry-run，不操作）") }
            if !pending.isEmpty { log("边栏有 \(pending.count) 个待处理会话（dry-run，不切换）") }
            nextAction = now + 1.5
            return false
        }

        if let active = visit {
            guard canSwitch else {
                visit = nil
                log("检测到手动操作，停止本次会话切换")
                return false
            }
            return advance(active, sidebar: sidebar, match: match, now: now, perform: perform, log: log)
        }

        // A skipped flag can still be the current chat. Keep its backoff
        // when proceeding directly to the next one.
        retryAfter = retryAfter.filter { name, until in
            until > now && sidebar.chats.contains { $0.name == name && $0.pending }
        }
        let target = pending.first(where: { retryAfter[$0.name] == nil })
        let card = match.map { window.title + "\n" + $0.title + "\n" + $0.container.combined }
        let repeated = card != nil && card == lastCard
        lastCard = card
        // A stuck card should yield a turn to other flagged conversations.
        if let match, !repeated || !canSwitch || target == nil || sidebar.current == nil {
            let success = perform(.confirm(match, visiting: false))
            nextAction = now + (success && !repeated ? 1.5 : 2.5)
            return success
        }

        guard canSwitch, let origin = sidebar.current, let target,
              !allNodes(window).contains(where: { $0.role == "AXSheet" }) else { return false }
        retryAfter[target.name] = now + 15
        if perform(.select(target.row)) {
            visit = Visit(origin: origin, target: target.name, started: now)
            log("发现待处理会话，已请求切换，等待核对窗口标题")
        } else {
            log("边栏会话选择失败，稍后重试")
        }
        return false
    }

    private mutating func advance(_ active: Visit, sidebar: Sidebar, match: Match?, now: TimeInterval,
                                  perform: (MonitorAction) -> Bool, log: (String) -> Void) -> Bool {
        guard sidebar.current == active.target else {
            if active.arrived != nil || now - active.started >= 4 ||
                (sidebar.current != nil && sidebar.current != active.origin) {
                log("会话已改变或切换超时，取消本次操作")
                visit = nil
            }
            return false
        }

        guard let arrived = active.arrived else {
            visit?.arrived = now
            log("已进入待处理会话，等待确认卡片")
            return false
        }
        guard now - arrived >= 0.4 else { return false }
        if let attempted = active.attempted {
            guard now - attempted >= 0.8, match == nil || now - attempted >= 3 else { return false }
            log(match == nil ? "待处理会话的确认卡片已消失" : "确认卡片仍在，稍后复查")
        } else if let match {
            visit?.attempted = now
            let success = perform(.confirm(match, visiting: true))
            if success { retryAfter[active.target] = now + 5 }
            return success
        } else {
            guard now - arrived >= 4 else { return false }
            retryAfter[active.target] = now + 60
            log("未找到可确认的卡片，跳过此会话")
        }

        visit = nil
        return false
    }
}
