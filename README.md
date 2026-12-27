# Gemini 自动确认（Gemini Auto Continue）

<img src="Resources/icon_1024.png" width="96" alt="icon">

一个小巧的 macOS / Windows 辅助工具：监听 **Gemini 桌面端**的确认弹窗——备份失败提醒、运行命令 / 网络访问授权、文件夹访问等——自动点击「允许 / 继续」，让长时间的智能体任务不再卡在人工确认上。

## 为什么需要它

Gemini 桌面端的任务 / 智能体模式在执行需要网络访问的命令、访问关联文件夹、或文件备份失败（例如文件夹超过 100,000 个文件）时会弹出确认卡片，每次都需要点「允许 / 继续」或按确认快捷键。本工具轮询应用的界面树（macOS 辅助功能树 / Windows UI Automation 树）并自动按下肯定按钮，无需人工点击或按键。

## 功能特性

- **GUI 应用**，带一个小窗口：
  - 红 / 绿状态标记（macOS 红色 = 需要辅助功能权限，绿色 = 已授权；Windows 绿色 = 监听中，红色 = 已停用）
  - 实时运行日志面板
  - 「开始 / 停止监听」按钮（macOS 另有「请求辅助功能权限」「打开系统设置」；Windows 另有「以管理员身份重启」「打开日志文件夹」）
- **macOS 多会话监听**默认开启。先处理当前会话，再逐个打开边栏里标有橙旗的「需要注意」或「Needs attention」会话，核对窗口标题后点击确认卡片，处理完毕后停留在最后一个会话。可在 GUI 取消勾选自动切换，或在 CLI 使用 `--current-only`。
- **CLI**（`gemini-auto-continue` / `gemini-auto-continue.exe`），支持 `--dry-run`、`--key`、`--once`、`--dump`、`--interval`、`--log`（Windows 另有 `--process`）
- macOS：通用二进制（Apple Silicon + Intel），支持 macOS 13+；Windows：单个 exe，支持 Windows 10 / 11（依赖系统自带的 .NET Framework 4.x，无需额外安装）
- 中英文肯定按钮都能识别：`允许` / `继续` / `确认` / `同意` / `确定` / `批准` / `授权` / `打开系统设置` / `重启并继续` / `重试` 等，以及 `Allow` / `Continue` / `Confirm` / `Yes` / `OK` / `Approve` / `Grant` 等
- 只处理同时带有「肯定按钮 + 拒绝 / 停止 / 取消按钮」的确认卡片。侧栏橙旗只用于定位会话
- macOS 自动切换会话后只匹配明确的确认按钮，跳过「移除」「删除」等普通操作，默认不发送快捷键。当前会话按钮按下失败时，只有卡片提示确认快捷键且该窗口在前台才尝试 `⌘↩`。Windows 保留 `Ctrl+Enter` 回退

## 安装

### macOS

#### 方式一：下载预编译应用

1. 从最新 GitHub Release 下载 `GeminiAutoContinue-macOS.dmg`。
2. 双击打开 DMG，把 `GeminiAutoContinue.app` 拖到「应用程序」文件夹（也可直接双击运行）。
3. 首次启动时授予 **辅助功能** 权限：
   **系统设置 → 隐私与安全性 → 辅助功能 → 勾选 `GeminiAutoContinue`（Gemini 自动确认）**。
4. 窗口变为绿色并显示「权限已授权 / 监听中」即成功。

> 应用为 ad-hoc 签名（未做 Apple Developer ID 签名和公证）。如果首次打开被 Gatekeeper 拦截，右键应用 → **打开** 确认一次即可。

#### 方式二：从源码构建

需要安装 Xcode Command Line Tools（`swiftc`）。

```bash
# 构建 GUI 应用 -> build/GeminiAutoContinue.app
./scripts/build-app.sh

# 构建 DMG 安装包 -> build/GeminiAutoContinue-macOS.dmg
./scripts/build-dmg.sh

# 构建 CLI -> build/gemini-auto-continue
./scripts/build-cli.sh

# 运行 macOS 会话回归测试（模拟辅助功能树，无需权限）
./scripts/test-macos.sh
```

#### 方式三：只用 CLI

```bash
./build/gemini-auto-continue --prompt-permission --log ~/Library/Logs/GeminiAutoContinue.log
```

按 `Ctrl+C` 停止。CLI 参数：

```
--dry-run            只检测并记录，不切换会话或确认
--current-only       只监听当前会话
--key                使用 ⌘↩（仅当前台窗口为 Gemini 时）
--once               确认一次后退出，搭配 --dry-run 时只检查一轮
--interval <秒>      轮询间隔，默认 0.4
--dump               打印 Gemini 当前辅助功能树后退出
--prompt-permission  启动时请求辅助功能权限
--log <路径>         日志文件
```

### Windows

#### 方式一：下载预编译程序

1. 从最新 GitHub Release 下载 `GeminiAutoContinue-Windows.zip` 并解压。
2. 双击 `GeminiAutoContinue.exe` 启动 GUI（窗口显示绿色「监听中」即开始工作）。
3. 只用命令行时运行 `gemini-auto-continue.exe`。

#### 方式二：从源码构建

在 Windows 的 WSL（或装有 Git Bash 的环境）中运行，使用系统自带的 .NET Framework 编译器 `csc.exe`，无需安装 SDK：

```bash
# 构建 GUI 与 CLI -> build/windows/GeminiAutoContinue.exe、build/windows/gemini-auto-continue.exe
./scripts/build-windows.sh

# 运行 UI Automation 自测（模拟确认弹窗）
./scripts/test-windows.sh
```

Windows CLI 参数如下，Windows 版只监听已显示的确认卡片。

```
--dry-run            只检测并记录，不自动确认
--key                直接用 Ctrl+Enter 快捷键（默认优先点击“允许/继续”按钮）
--once               自动确认一次后退出
--interval <秒>      轮询间隔，默认 0.4
--dump               打印 Gemini 当前 UI Automation 树后退出
--process <名称>     目标进程名（默认匹配名称包含 gemini 的进程）
--log <路径>         日志文件
```

## 使用

1. 保持 `GeminiAutoContinue.app`（macOS）或 `GeminiAutoContinue.exe`（Windows）在后台运行（窗口会显示状态和日志）。
2. 正常使用 Gemini 桌面端。工具默认每 0.4 秒检查一次，实际响应时间还取决于会话长度和页面加载速度。macOS 版会在日志中记录切换和确认结果。
3. macOS 多会话模式下，请保持 Gemini 边栏展开、当前会话和目标会话能在边栏中找到。有多个橙旗时，会从刚处理完的会话直接切到下一个。名称重复、窗口标题无法匹配、正在输入或刚操作过 Gemini 时会跳过切换。中途手动切走时工具会放弃本次操作。
4. 如果橙旗表示需要人工输入，工具会等待约 4 秒，然后暂缓重试并检查其他待办。它不会代写回复或发送「继续」消息。

## 权限说明

- **macOS**：应用需要 **辅助功能**（Accessibility）权限才能读取 Gemini 界面树并按下按钮。
- 重新编译应用会改变 ad-hoc 签名，macOS 会把它当成新应用，需要重新授权。此时在系统设置里把开关关闭再打开，或移除后重新添加即可。
- 每个使用者首次使用时都需要在自己的 Mac 上授权一次。
- **Windows**：使用系统 UI Automation，无需额外授权。如果 Gemini 以管理员身份运行，本工具也需要管理员权限（GUI 可点击「以管理员身份重启」）。
- Windows 版默认监听进程名包含 `gemini` 的窗口；如果客户端进程名不同，可用 `--process <名称>` 指定，或用 `--dump` 查看界面树。

## 日志

- macOS GUI：`~/Library/Logs/GeminiAutoContinue.log`
- macOS CLI：通过 `--log` 指定（默认 `~/Library/Logs/gemini-auto-continue.log`）
- Windows GUI：`%LOCALAPPDATA%\GeminiAutoContinue\GeminiAutoContinue.log`
- Windows CLI：通过 `--log` 指定（默认 `%LOCALAPPDATA%\GeminiAutoContinue\gemini-auto-continue.log`）

## 项目结构

```
Sources/Mac/Accessibility.swift           macOS 辅助功能树与确认卡片匹配
Sources/Mac/SessionMonitor.swift          macOS 会话识别与切换
Sources/Mac/GeminiMonitor.swift           macOS GUI 和 CLI 共用的监听与操作逻辑
Sources/main.swift                        macOS CLI 实现
Sources/GUI/GeminiAutoContinueApp.swift   macOS SwiftUI 应用实现
Sources/GUI/Info.plist                    macOS 应用包元数据
Sources/GUI/make_icon.py                  图标生成脚本（PIL + numpy）
Sources/Windows/Core.cs                   Windows 共享核心（UI Automation 遍历、匹配、点击、快捷键回退）
Sources/Windows/Cli.cs                    Windows CLI 入口
Sources/Windows/Gui.cs                    Windows WinForms GUI 入口
Sources/Windows/SelfTest.cs               Windows UI Automation 自测（模拟确认弹窗）
Resources/AppIcon.icns                    macOS 应用图标
Resources/AppIcon.ico                     Windows 应用图标
Resources/icon_1024.png                   图标预览
scripts/build-app.sh                      构建 macOS 通用 .app
scripts/build-dmg.sh                      构建 macOS 可拖拽安装的 DMG
scripts/build-cli.sh                      构建 macOS 通用 CLI
scripts/build-windows.sh                  构建 Windows GUI 与 CLI（csc.exe）
scripts/test-macos.sh                     运行 macOS 多会话回归测试
scripts/test-windows.sh                   运行 Windows UI Automation 自测
```

## 免责声明

本工具会自动点击 Gemini 桌面端的确认弹窗，包括授予网络访问或文件访问的弹窗。请自行评估风险，仅对你会手动批准的弹窗使用。与 Google 无关。

## 许可证

[MIT](LICENSE)
