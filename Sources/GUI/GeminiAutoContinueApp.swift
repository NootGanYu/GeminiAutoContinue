import SwiftUI
import AppKit
import ApplicationServices
import Combine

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
    private var engine = GeminiMonitor()
    @Published var switchChats = UserDefaults.standard.object(forKey: "switchChats") as? Bool ?? true {
        didSet { UserDefaults.standard.set(switchChats, forKey: "switchChats") }
    }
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
            log("启动多会话版，监听 Gemini 确认卡片")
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
        queue.async { self.engine = GeminiMonitor() }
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

        let switchChats = UserDefaults.standard.object(forKey: "switchChats") as? Bool ?? true
        _ = engine.poll(switchChats: switchChats, running: isRunningNow, log: log)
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
                         ? "已获得读取 Gemini 界面和点击确认按钮的权限。"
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

            Toggle("自动切换到标有「需要注意」的会话，处理后停留在该会话", isOn: $monitor.switchChats)
                .font(.callout)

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
        .frame(width: 560, height: 456, alignment: .topLeading)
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
