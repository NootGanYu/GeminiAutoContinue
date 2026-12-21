# Gemini Auto Continue

A tiny macOS menu-less helper app that watches the **Gemini desktop app** (`com.google.GeminiMacOS`) and automatically approves confirmation dialogs — backup-failure warnings, command / network-access approvals, folder-access prompts and similar — so long-running agent tasks don't stall waiting for a human click.

一个小巧的 macOS 辅助工具，监听 **Gemini 桌面端** 的确认弹窗（备份失败提醒、运行命令 / 网络访问授权、文件夹访问等），自动点击「允许 / 继续」，让长时间的智能体任务不再卡在人工确认上。

![icon](Resources/icon_1024.png)

## Why

Gemini desktop's Task / agent mode asks for approval before running commands that need network access, before touching connected folders, and when a file backup can't be completed (for example a folder with more than 100,000 files). Each prompt needs a click on 「允许」 or 「继续」 (or `⌘↩`). This tool polls the app's accessibility tree and presses the affirmative button for you.

Gemini 桌面端的任务 / 智能体模式在执行需要网络访问的命令、访问关联文件夹、或文件备份失败（例如文件夹超过 100,000 个文件）时会弹出确认卡片，每次都需要点「允许 / 继续」或按 `⌘↩`。本工具轮询应用的辅助功能树并自动按下肯定按钮。

## Features

- **GUI app** (`GeminiAutoContinue.app`) with a small window:
  - red / green permission badge (red = accessibility permission needed, green = granted)
  - live log panel
  - Start / Stop listening, Request accessibility permission, Open System Settings buttons
- **CLI** (`gemini-auto-continue`) for terminal users, with `--dry-run`, `--key`, `--once`, `--dump`, `--interval`, `--log`
- Universal binary (Apple Silicon + Intel), macOS 13+
- Recognises affirmative buttons in Chinese and English: `允许` / `继续` / `确认` / `同意` / `确定` / `批准` / `授权` / `打开系统设置` / `重启并继续` / `重试` …, `Allow` / `Continue` / `Confirm` / `Yes` / `OK` / `Approve` / `Grant` …
- Only acts on a confirmation card that has both an affirmative button and a deny/stop/cancel button, so it won't click random buttons
- Falls back to sending `⌘↩` if the button can't be pressed directly

## Install

### Option A — download the prebuilt app

1. Download `GeminiAutoContinue-macOS.zip` from the latest GitHub Release.
2. Unzip and double-click `GeminiAutoContinue.app`.
3. On first launch, grant **Accessibility** permission:
   **System Settings → Privacy & Security → Accessibility → enable `GeminiAutoContinue` (Gemini 自动确认)**.
4. The window turns green and shows 「权限已授权 / 监听中」.

> The app is ad-hoc signed (no Apple Developer ID / notarization). If Gatekeeper blocks it on first launch, right-click the app → **Open** and confirm once.

### Option B — build from source

Requires Xcode Command Line Tools (`swiftc`).

```bash
# GUI app -> build/GeminiAutoContinue.app
./scripts/build-app.sh

# CLI -> build/gemini-auto-continue
./scripts/build-cli.sh
```

### Option C — CLI only

```bash
./build/gemini-auto-continue --prompt-permission --log ~/Library/Logs/GeminiAutoContinue.log
```

Press `Ctrl+C` to stop. CLI options:

```
--dry-run            只检测并记录，不自动确认
--key                直接用 ⌘↩ 快捷键（默认优先点击“允许/继续”按钮）
--once               自动确认一次后退出
--interval <秒>      轮询间隔，默认 0.4
--dump               打印 Gemini 当前辅助功能树后退出
--prompt-permission  启动时请求辅助功能权限
--log <路径>         日志文件
```

## Usage

1. Keep `GeminiAutoContinue.app` running in the background (it has a small window with status and logs).
2. Use Gemini desktop as usual. When a confirmation card appears, the tool presses the affirmative button within ~0.4 s and logs it.

## Permission notes

- The app needs **Accessibility** (`辅助功能`) permission to read the Gemini UI tree and press buttons.
- Rebuilding the app changes its ad-hoc code signature, so macOS treats it as a new app and the permission must be granted again. Toggle the switch off/on or remove and re-add it in System Settings.
- Each user grants permission once on their own Mac.

## Logs

- GUI: `~/Library/Logs/GeminiAutoContinue.log`
- CLI: path passed via `--log` (default `~/Library/Logs/gemini-auto-continue.log`)

## Project layout

```
Sources/main.swift                  CLI implementation
Sources/GUI/GeminiAutoContinueApp.swift  SwiftUI app implementation
Sources/GUI/Info.plist              app bundle metadata
Sources/GUI/make_icon.py            icon generator (PIL + numpy)
Resources/AppIcon.icns              app icon
Resources/icon_1024.png             icon preview
scripts/build-app.sh                build universal .app
scripts/build-cli.sh                build universal CLI binary
```

## Disclaimer

This tool automates clicks on Gemini desktop's confirmation dialogs, including ones that grant network access or file access. Use it at your own risk and only for dialogs you would approve manually. Not affiliated with Google.

## License

[MIT](LICENSE)
