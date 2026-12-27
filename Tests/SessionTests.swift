import ApplicationServices
import Foundation

// Only the snapshot data is used. No AX queries or actions are sent to Gemini.
extension Node {
    convenience init(role: String, title: String = "", desc: String = "", value: String = "",
                     help: String = "", enabled: Bool = true, children: [Node] = []) {
        self.init(el: AXUIElementCreateSystemWide(), role: role, title: title, desc: desc,
                  value: value, help: help, enabled: enabled)
        self.children = children
        for child in children { child.parent = self }
    }
}

private func button(_ title: String, enabled: Bool = true) -> Node {
    Node(role: "AXButton", title: title, enabled: enabled)
}

private func window(_ current: String, _ rows: [String], _ controls: [Node] = [],
                    english: Bool = false) -> Node {
    let list = Node(role: "AXList", title: english ? "Sidebar" : "边栏", children: rows.map {
        english ? Node(role: "AXRow", desc: $0) : Node(role: "AXRow", title: $0)
    })
    let sidebar = Node(role: "AXGroup", children: [Node(role: "AXScrollArea", children: [list])])
    let card = Node(role: "AXGroup", children: controls)
    let row = Node(role: "AXRow", children: [Node(role: "AXCell", children: [card])])
    let chat = Node(role: "AXGroup", children: [Node(role: "AXScrollArea", children: [row])])
    return Node(role: "AXWindow", title: (english ? "Gemini — " : "Gemini - ") + current,
                children: [Node(role: "AXSplitGroup", children: [sidebar, chat])])
}

private enum Event: Equatable {
    case select(String), confirm(String, visiting: Bool)
}

private struct Probe {
    var monitor = SessionMonitor()
    var now: TimeInterval = 100

    // Rebuild the tree on every poll, so matching by Node identity cannot pass.
    mutating func poll(_ snapshot: @autoclosure () -> Node, attempts: Int = 1,
                       interval: TimeInterval = 0.5, canSwitch: Bool = true,
                       dryRun: Bool = false, succeeds: Bool = true) -> Event? {
        for _ in 0..<attempts {
            now += interval
            var event: Event?
            let confirmed = monitor.tick(window: snapshot(), now: now, canSwitch: canSwitch,
                                         dryRun: dryRun, perform: { action in
                precondition(event == nil, "同一快照不应执行多个动作")
                switch action {
                case .select(let row): event = .select(row.title.isEmpty ? row.desc : row.title)
                case .confirm(let match, let visiting): event = .confirm(match.title, visiting: visiting)
                }
                return succeeds
            })
            if case .confirm = event {
                precondition(confirmed == succeeds, "只有执行成功才计为确认")
            } else {
                precondition(!confirmed, "切换会话不计为确认")
            }
            if let event { return event }
        }
        return nil
    }
}

@main
enum SessionTests {
    static func main() {
        nativeOutline()
        swiftUIRows()
        multiplePending()
        stuckCard()
        selectionFailures()
        visibleElsewhere()
        missingCard()
        manualNavigation()
        currentSession()
        noActions()
        unrelatedButtons()
        print("macOS 会话监听测试通过")
    }

    static func nativeOutline() {
        // AXOutline exposes the same cells by row AND by column. Only rows
        // identify selectable targets. Text can belong to a nested control.
        var monitor = SessionMonitor()
        func outline(_ current: String, _ now: Double, card: Bool = false) -> Event? {
            func cell(_ label: String) -> Node {
                Node(role: "AXCell", children: [
                    Node(role: "AXGroup", children: [Node(role: "AXButton", desc: label)])
                ])
            }
            let a = "“甲”，进行中"
            let b = now < 3 ? "“乙”，需要注意" : "“乙”，进行中"
            let rows = [a, b].map { Node(role: "AXRow", value: "0", children: [cell($0)]) }
            let column = Node(role: "AXColumn", children: [cell(a), cell(b)])
            let list = Node(role: "AXOutline", desc: "边栏", children: rows + [column])
            let chat = Node(role: "AXRow", children: card ? [button("取消"), button("继续")] : [])
            let root = Node(role: "AXWindow", title: "Gemini - " + current, children: [list, chat])
            var event: Event?
            _ = monitor.tick(window: root, now: now, perform: { action in
                switch action {
                case .select(let row):
                    precondition(row === rows[1])
                    precondition(Chat(row)?.labelNode.role == "AXButton", "真机边栏的可按控件在单元格内")
                    event = .select("乙")
                case .confirm(let match, let visiting):
                    event = .confirm(match.title, visiting: visiting)
                }
                return true
            })
            return event
        }
        precondition(outline("甲", 1) == .select("乙"))
        precondition(outline("乙", 1.5, card: true) == nil)
        precondition(outline("乙", 2, card: true) == .confirm("继续", visiting: true))
        precondition(outline("乙", 3) == nil, "处理后应停留在乙，不可返回甲")
        precondition(outline("乙", 4) == nil && !monitor.isVisiting)
    }

    static func swiftUIRows() {
        // SwiftUI can wrap interpolated names and badges in directional isolates.
        let target = "“\u{2068}目标\u{2069}”，\u{2068}需要注意\u{2069}"
        for role in ["AXRow", "AXGroup"] {
            var probe = Probe()
            let list = Node(role: "AXList", desc: "边栏", children: [
                Node(role: role, desc: "“\u{2068}当前\u{2069}”，\u{2068}进行中\u{2069}"),
                Node(role: role, desc: target)
            ])
            let tree = Node(role: "AXWindow", title: "Gemini - \u{2068}当前\u{2069}", children: [list])
            precondition(probe.poll(tree) == .select(target), "会话名和状态需要清理双向文本控制符")
        }
    }

    static func multiplePending() {
        var probe = Probe()
        var current = "当前"
        var rows = ["“当前”，进行中", "“甲”，需要注意", "“乙”，需要注意"]
        for _ in 0..<2 {
            guard case .select(let row) = probe.poll(window(current, rows), attempts: 8),
                  let index = rows.firstIndex(of: row), row.hasSuffix("，需要注意") else {
                preconditionFailure("应逐一切换到待处理会话")
            }
            let target = index == 1 ? "甲" : "乙"
            let stale = probe.poll(window(current, rows, [button("允许"), button("拒绝")]), interval: 0.1)
            precondition(stale == nil, "切换中不可操作原会话的卡片")
            precondition(probe.poll(window(target, rows, [button("允许"), button("拒绝")]),
                                    interval: 0.1) == nil, "应等待新会话内容加载")
            precondition(probe.poll(window(target, rows, [button("继续"), button("取消")]),
                                    attempts: 6) == .confirm("继续", visiting: true))
            rows[index] = "“\(target)”，进行中"
            current = target
            precondition(probe.poll(window(current, rows), interval: 0.2) == nil)
            precondition(probe.poll(window(current, rows), interval: 1) == nil && !probe.monitor.isVisiting,
                         "卡片消失后应留在目标会话")
        }
        precondition(probe.poll(window(current, rows), attempts: 12) == nil, "无待办时应留在最后处理的会话")
        rows[0] = "“当前”，需要注意"
        precondition(probe.poll(window(current, rows)) == .select(rows[0]), "原会话有新待办时才切回")
    }

    static func stuckCard() {
        let rows = ["“当前”，需要注意", "“目标”，需要注意"]
        var probe = Probe()
        func blocked() -> Node { window("当前", rows, [button("允许"), button("拒绝")]) }
        precondition(probe.poll(blocked(), succeeds: false) == .confirm("允许", visiting: false))
        precondition(probe.poll(blocked(), attempts: 6) == .select(rows[1]), "当前卡片点击失败不能挡住其他会话")
    }

    static func selectionFailures() {
        let rows = ["原会话", "“甲”，需要注意", "“乙”，需要注意"]
        var failed = Probe()
        precondition(failed.poll(window("原会话", rows), succeeds: false) == .select(rows[1]))
        precondition(failed.poll(window("原会话", rows)) == .select(rows[2]))
        var delayed = Probe()
        precondition(delayed.poll(window("原会话", rows)) == .select(rows[1]))
        precondition(delayed.poll(window("原会话", rows), attempts: 10) == .select(rows[2]),
                     "边栏接受了点击却没有真正切换时，应在超时后尝试下一个会话")
        var manual = Probe()
        precondition(manual.poll(window("原会话", rows)) == .select(rows[1]))
        precondition(manual.poll(window("甲", rows)) == nil)
        precondition(manual.poll(window("乙", rows, [button("允许"), button("拒绝")])) == nil,
                     "不能把手动切换后的其他卡片当成目标会话的卡片")
        precondition(!manual.monitor.isVisiting)
    }

    static func visibleElsewhere() {
        let tree = window("A", ["A", "B, Needs attention"], english: true)
        var monitor = SessionMonitor()
        let confirmed = monitor.tick(window: tree, now: 1, openChats: ["A", "B"], perform: { _ in
            preconditionFailure("另一窗口已打开待处理的会话，不应重复访问")
        })
        precondition(!confirmed && !monitor.isVisiting)
    }

    static func missingCard() {
        let rows = ["“最初”，进行中", "“甲”，需要注意", "“乙，乙”，需要注意"]
        var probe = Probe()
        precondition(probe.poll(window("最初", rows)) == .select(rows[1]))
        precondition(probe.poll(window("甲", rows), attempts: 12) == .select(rows[2]),
                     "无需人工确认的卡片超时后直接选择下一个待办")
        // The same row index now points to a different chat.
        let reordered = [rows[2], rows[1], rows[0]]
        precondition(probe.poll(window("乙，乙", reordered, [button("继续"), button("取消")]),
                                attempts: 5) == .confirm("继续", visiting: true))
        precondition(probe.poll(window("乙，乙", reordered), attempts: 6) == nil,
                     "未匹配到卡片的会话应保持退避，无需来回切换")
    }

    static func manualNavigation() {
        var probe = Probe()
        let rows = ["A, In progress", "B, Needs attention", "C, In progress"]
        precondition(probe.poll(window("A", rows, english: true), attempts: 3) == .select(rows[1]))
        precondition(probe.poll(window("B", rows, [button("Continue"), button("Cancel")], english: true),
                                attempts: 5) == .confirm("Continue", visiting: true))
        let done = [rows[0], "B, In progress", rows[2]]
        precondition(probe.poll(window("C", done, english: true), attempts: 8) == nil,
                     "用户已手动切换，不可强行恢复 A")
    }

    static func currentSession() {
        let rows = ["“当前”，需要注意", "“其他”，需要注意"]
        var probe = Probe()
        precondition(probe.poll(window("当前", rows, [button("允许一次"), button("拒绝")]),
                                canSwitch: false) == .confirm("允许一次", visiting: false))
        var failed = Probe()
        precondition(failed.poll(window("当前", rows, [button("继续"), button("取消")]),
                                 succeeds: false) == .confirm("继续", visiting: false))
    }

    static func noActions() {
        let current = "“当前”，进行中"
        let rows = [current, "“目标”，需要注意"]
        var probe = Probe()
        precondition(probe.poll(window("当前", rows), attempts: 4, dryRun: true) == nil)
        precondition(probe.poll(window("当前", rows, [button("继续"), button("取消")]),
                                attempts: 4, dryRun: true) == nil)
        precondition(probe.poll(window("当前", rows), attempts: 4, canSwitch: false) == nil)
        precondition(probe.poll(window("当前", rows + ["“目标”，进行中"]), attempts: 4) == nil)
        precondition(probe.poll(window("当前", [current, "“继续”，进行中"], [
            Node(role: "AXStaticText", value: "继续"), button("继续", enabled: false),
            button("运行"), button("取消")
        ]), attempts: 4) == nil)
    }

    static func unrelatedButtons() {
        let action = window("当前", ["当前"], [button("取消"), button("删除 ⌘↩")])
        precondition(findMatch(in: action, visiting: true) == nil)
        precondition(findMatch(in: action) != nil)
        let sidebar = Node(role: "AXList", title: "边栏", children: [
            Node(role: "AXRow", children: [button("继续"), button("取消")])
        ])
        let transcript = Node(role: "AXScrollArea", children: [
            Node(role: "AXRow", children: [button("允许")]),
            Node(role: "AXRow", children: [button("停止")])
        ])
        let input = Node(role: "AXGroup", children: [
            button("移除"), Node(role: "AXScrollArea", children: [
                Node(role: "AXRow", children: [button("取消"), Node(role: "AXStaticText", value: "⌘↩")])
            ])
        ])
        let tree = Node(role: "AXWindow", children: [sidebar, transcript, input, button("关闭")])
        precondition(findMatch(in: tree) == nil, "不能匹配边栏按钮或跨消息拼成确认卡片")
    }
}
