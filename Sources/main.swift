import Cocoa
import ApplicationServices

struct Options {
    var dryRun = false
    var switchChats = true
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
        case "--current-only":
            opts.switchChats = false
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
              --dry-run            只检测并记录，不切换会话或确认
              --current-only       只监听当前会话
              --key                使用 ⌘↩（仅当前台窗口为 Gemini 时）
              --once               确认一次后退出，搭配 --dry-run 时只检查一轮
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

let monitor = GeminiMonitor()
while true {
    let done = monitor.poll(dryRun: opts.dryRun, forceKey: opts.forceKey, once: opts.once,
                            switchChats: opts.switchChats, log: log)
    if opts.once && done { break }
    Thread.sleep(forTimeInterval: opts.interval)
}
