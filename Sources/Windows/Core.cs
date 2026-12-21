using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Automation;

// Windows implementation of Gemini Auto Continue.
// Watches Gemini desktop's UI Automation tree for confirmation cards
// (backup failure, network access, command approval, folder access, etc.)
// and presses the affirmative button (e.g. 允许 / 继续), falling back to
// sending Ctrl+Enter.

namespace GeminiAutoContinue
{
    public sealed class Node
    {
        public AutomationElement El;
        public ControlType Type;
        public string Name = "";
        public string Help = "";
        public string ItemStatus = "";
        public string AcceleratorKey = "";
        public bool Enabled = true;
        public bool Offscreen = false;
        public Node Parent;
        public List<Node> Children = new List<Node>();

        public string Combined
        {
            get
            {
                List<string> parts = new List<string>();
                AddPart(parts, Name);
                AddPart(parts, Help);
                AddPart(parts, ItemStatus);
                AddPart(parts, AcceleratorKey);
                return string.Join(" ", parts.ToArray());
            }
        }

        public List<string> Texts
        {
            get
            {
                List<string> parts = new List<string>();
                AddPart(parts, Name);
                AddPart(parts, Help);
                AddPart(parts, ItemStatus);
                AddPart(parts, AcceleratorKey);
                return parts;
            }
        }

        public bool IsButton
        {
            get
            {
                if (Type == null) return false;
                return Type.Equals(ControlType.Button) ||
                       Type.Equals(ControlType.Hyperlink) ||
                       Type.Equals(ControlType.SplitButton);
            }
        }

        public string RoleName
        {
            get { return Type == null ? "" : Type.ProgrammaticName.Replace("ControlType.", ""); }
        }

        private static void AddPart(List<string> parts, string s)
        {
            if (s == null) return;
            string t = s.Trim();
            if (t.Length > 0) parts.Add(t);
        }
    }

    public enum ConfirmKind
    {
        None,
        Strong,
        Action
    }

    public sealed class Match
    {
        public Node Button;
        public Node Container;
        public string Title;
        public bool ShortcutHint;
    }

    public static class Core
    {
        private static readonly string[] StrongConfirmLabels = new string[]
        {
            "继续", "允许", "同意", "确认", "确定", "批准", "授权", "接受", "是", "好的", "好",
            "仍然继续", "继续执行", "允许访问", "始终允许", "允许一次", "允许全部", "始终同意",
            "允许并继续", "全部允许", "打开系统设置", "前往系统设置", "去设置", "前往设置",
            "重启并继续", "重试", "再试一次",
            "continue", "allow", "approve", "confirm", "yes", "ok", "okay", "grant", "accept",
            "proceed", "resume", "continue anyway", "allow once", "allow all", "always allow",
            "proceed anyway", "i agree", "agree", "allow and continue", "open settings",
            "open system settings", "go to settings", "restart and continue", "try again", "retry"
        };

        private static readonly string[] ActionConfirmLabels = new string[]
        {
            "运行", "打开", "连接", "启用", "发送", "提交", "删除", "重置", "移除", "安装", "更新",
            "run", "open", "connect", "enable", "send", "submit", "delete", "reset", "remove",
            "install", "update"
        };

        private static readonly string[] DenyLabels = new string[]
        {
            "拒绝", "停止", "取消", "关闭", "否", "不允许", "暂不", "稍后", "不用了", "返回", "再想想",
            "deny", "stop", "cancel", "close", "no", "reject", "decline", "dismiss", "back",
            "later", "not now", "never mind"
        };

        private static readonly string[] ShortcutMarkers = new string[]
        {
            "⌘↩", "⌘⏎", "⌘↵", "cmd+return", "command+return",
            "cmd+enter", "command+enter", "cmd return", "cmd enter",
            "ctrl+enter", "ctrl+return", "ctrl+↩", "ctrl+⏎", "ctrl+↵",
            "control+enter", "control+return", "ctrl enter", "ctrl return",
            "ctrl+回车", "ctrl 回车", "control+回车", "⌃↩", "⌃⏎", "⌃↵", "⌃enter", "⌃return"
        };

        private static readonly string[] ShortcutRestHints = new string[]
        {
            "esc", "⌘", "↩", "⏎", "↵", "⌃", "⌥", "ctrl", "control", "return", "enter", "回车"
        };

        public static string Normalized(string s)
        {
            if (s == null) return "";
            return s.Trim();
        }

        public static bool MatchesLabel(string text, string[] labels)
        {
            string t = Normalized(text);
            if (t.Length == 0) return false;
            string low = t.ToLowerInvariant();
            foreach (string label in labels)
            {
                string l = label.ToLowerInvariant();
                if (low == l) return true;
                if (low.StartsWith(l, StringComparison.Ordinal))
                {
                    string rest = low.Substring(l.Length);
                    string restTrim = rest.Trim();
                    if (restTrim.Length == 0) return true;
                    if (restTrim.Length <= 16)
                    {
                        foreach (string hint in ShortcutRestHints)
                        {
                            if (restTrim.IndexOf(hint, StringComparison.Ordinal) >= 0) return true;
                        }
                    }
                }
            }
            return false;
        }

        public static ConfirmKind ConfirmKindOf(Node n)
        {
            if (!n.IsButton) return ConfirmKind.None;
            List<string> texts = n.Texts;
            foreach (string t in texts)
            {
                if (MatchesLabel(t, StrongConfirmLabels)) return ConfirmKind.Strong;
            }
            foreach (string t in texts)
            {
                if (MatchesLabel(t, ActionConfirmLabels)) return ConfirmKind.Action;
            }
            return ConfirmKind.None;
        }

        public static bool IsDenyButton(Node n)
        {
            if (!n.IsButton) return false;
            foreach (string t in n.Texts)
            {
                if (MatchesLabel(t, DenyLabels)) return true;
            }
            return false;
        }

        public static List<Node> AllNodes(Node root)
        {
            List<Node> output = new List<Node>();
            Stack<Node> stack = new Stack<Node>();
            stack.Push(root);
            while (stack.Count > 0)
            {
                Node n = stack.Pop();
                output.Add(n);
                for (int i = 0; i < n.Children.Count; i++) stack.Push(n.Children[i]);
            }
            return output;
        }

        public static Match FindMatch(List<Node> roots)
        {
            foreach (Node root in roots)
            {
                List<Node> nodes = AllNodes(root);
                foreach (Node candidate in nodes)
                {
                    ConfirmKind kind = ConfirmKindOf(candidate);
                    if (kind == ConfirmKind.None || !candidate.Enabled || candidate.Offscreen) continue;

                    Node ancestor = candidate.Parent;
                    while (ancestor != null)
                    {
                        List<Node> subtree = AllNodes(ancestor);
                        bool hasDeny = false;
                        foreach (Node n in subtree)
                        {
                            if (IsDenyButton(n)) { hasDeny = true; break; }
                        }
                        if (hasDeny)
                        {
                            StringBuilder sb = new StringBuilder();
                            foreach (Node n in subtree) sb.Append(n.Combined).Append(' ');
                            string low = sb.ToString().ToLowerInvariant();
                            bool hasShortcut = false;
                            foreach (string marker in ShortcutMarkers)
                            {
                                if (low.IndexOf(marker, StringComparison.Ordinal) >= 0) { hasShortcut = true; break; }
                            }
                            if (!hasShortcut)
                            {
                                foreach (string t in candidate.Texts)
                                {
                                    string tlow = t.ToLowerInvariant();
                                    foreach (string marker in ShortcutMarkers)
                                    {
                                        if (tlow.IndexOf(marker, StringComparison.Ordinal) >= 0) { hasShortcut = true; break; }
                                    }
                                    if (hasShortcut) break;
                                }
                            }
                            if (kind == ConfirmKind.Action && !hasShortcut)
                            {
                                // Action-looking buttons (打开/运行/删除…) only count as a
                                // confirmation when the card advertises a confirm shortcut.
                                ancestor = ancestor.Parent;
                                continue;
                            }
                            string title = candidate.Texts.Count > 0 ? candidate.Texts[0] : candidate.Name;
                            Match m = new Match();
                            m.Button = candidate;
                            m.Container = ancestor;
                            m.Title = title;
                            m.ShortcutHint = hasShortcut;
                            return m;
                        }
                        ancestor = ancestor.Parent;
                    }
                }
            }
            return null;
        }

        private static bool IsPruned(ControlType type)
        {
            if (type == null) return false;
            return type.Equals(ControlType.Edit) ||
                   type.Equals(ControlType.MenuBar) ||
                   type.Equals(ControlType.Menu) ||
                   type.Equals(ControlType.MenuItem) ||
                   type.Equals(ControlType.TitleBar);
        }

        private static Node MakeNode(AutomationElement el)
        {
            Node n = new Node();
            n.El = el;
            try { n.Type = el.Current.ControlType; } catch { }
            try { n.Name = el.Current.Name ?? ""; } catch { }
            try { n.Help = el.Current.HelpText ?? ""; } catch { }
            try { n.ItemStatus = el.Current.ItemStatus ?? ""; } catch { }
            try { n.AcceleratorKey = el.Current.AcceleratorKey ?? ""; } catch { }
            try { n.Enabled = el.Current.IsEnabled; } catch { }
            try { n.Offscreen = el.Current.IsOffscreen; } catch { }
            return n;
        }

        // BFS snapshot of a process's top-level windows, capped like the macOS
        // version (6000 nodes). Properties are cached in one cross-process round
        // trip per element to keep polling cheap.
        public static List<Node> Snapshot(int pid)
        {
            List<Node> roots = new List<Node>();
            CacheRequest cr = new CacheRequest();
            cr.Add(AutomationElement.ControlTypeProperty);
            cr.Add(AutomationElement.NameProperty);
            cr.Add(AutomationElement.HelpTextProperty);
            cr.Add(AutomationElement.ItemStatusProperty);
            cr.Add(AutomationElement.AcceleratorKeyProperty);
            cr.Add(AutomationElement.IsEnabledProperty);
            cr.Add(AutomationElement.IsOffscreenProperty);
            cr.AutomationElementMode = AutomationElementMode.Full;
            cr.Push();
            try
            {
                List<AutomationElement> rootEls = new List<AutomationElement>();
                try
                {
                    AutomationElementCollection top = AutomationElement.RootElement.FindAll(
                        TreeScope.Children,
                        new PropertyCondition(AutomationElement.ProcessIdProperty, pid));
                    foreach (AutomationElement e in top) rootEls.Add(e);
                }
                catch { }

                Queue<KeyValuePair<AutomationElement, Node>> queue = new Queue<KeyValuePair<AutomationElement, Node>>();
                foreach (AutomationElement e in rootEls) queue.Enqueue(new KeyValuePair<AutomationElement, Node>(e, null));

                int budget = 6000;
                while (queue.Count > 0 && budget > 0)
                {
                    KeyValuePair<AutomationElement, Node> item = queue.Dequeue();
                    budget--;
                    Node node = MakeNode(item.Key);
                    node.Parent = item.Value;
                    if (item.Value == null) roots.Add(node);
                    else item.Value.Children.Add(node);

                    if (IsPruned(node.Type)) continue;
                    AutomationElement child = null;
                    try { child = TreeWalker.ControlViewWalker.GetFirstChild(item.Key); } catch { }
                    while (child != null)
                    {
                        queue.Enqueue(new KeyValuePair<AutomationElement, Node>(child, node));
                        try { child = TreeWalker.ControlViewWalker.GetNextSibling(child); } catch { child = null; }
                    }
                }
            }
            finally
            {
                cr.Pop();
            }
            return roots;
        }

        public static bool Press(Node node)
        {
            if (node == null || node.El == null) return false;
            try
            {
                object pattern;
                if (node.El.TryGetCurrentPattern(InvokePattern.Pattern, out pattern))
                {
                    ((InvokePattern)pattern).Invoke();
                    return true;
                }
            }
            catch { }
            return false;
        }

        public static List<Process> GeminiProcesses(string filter)
        {
            List<Process> result = new List<Process>();
            Process[] all;
            try { all = Process.GetProcesses(); } catch { return result; }
            foreach (Process p in all)
            {
                try
                {
                    string name = p.ProcessName;
                    if (string.IsNullOrEmpty(name)) continue;
                    string low = name.ToLowerInvariant();
                    if (low.IndexOf("autocontinue") >= 0 || low.IndexOf("auto-continue") >= 0 || low.IndexOf("auto_continue") >= 0) continue;
                    bool match;
                    if (!string.IsNullOrEmpty(filter)) match = low.IndexOf(filter.ToLowerInvariant()) >= 0;
                    else match = low.IndexOf("gemini") >= 0;
                    if (match) result.Add(p);
                }
                catch { }
            }
            return result;
        }

        public static void DumpTree(Node node, string indent, int depth)
        {
            DumpTree(node, indent, depth, Console.Out);
        }

        public static void DumpTree(Node node, string indent, int depth, TextWriter output)
        {
            if (depth > 20) return;
            string text = node.Combined.Replace("\n", " ").Replace("\r", " ");
            if (text.Length > 100) text = text.Substring(0, 100) + "…";
            output.WriteLine(indent + node.RoleName + " " + text);
            foreach (Node c in node.Children) DumpTree(c, indent + "  ", depth + 1, output);
        }

        // ---- Win32 keyboard fallback ----

        private const byte VK_CONTROL = 0x11;
        private const byte VK_RETURN = 0x0D;
        private const uint KEYEVENTF_KEYUP = 0x0002;
        private const int SW_RESTORE = 9;

        [DllImport("user32.dll")]
        private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);

        [DllImport("user32.dll")]
        private static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool BringWindowToTop(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        private static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        private static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        private static extern bool AttachThreadInput(uint idAttach, uint idAttachTo, bool fAttach);

        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentThreadId();

        private static void ActivateWindow(IntPtr hwnd)
        {
            try
            {
                if (IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
                IntPtr fg = GetForegroundWindow();
                uint dummy;
                uint fgThread = GetWindowThreadProcessId(fg, out dummy);
                uint curThread = GetCurrentThreadId();
                if (fgThread != curThread && fgThread != 0)
                {
                    AttachThreadInput(curThread, fgThread, true);
                    SetForegroundWindow(hwnd);
                    BringWindowToTop(hwnd);
                    AttachThreadInput(curThread, fgThread, false);
                }
                else
                {
                    SetForegroundWindow(hwnd);
                    BringWindowToTop(hwnd);
                }
            }
            catch { }
        }

        public static void SendCtrlEnter(int pid)
        {
            IntPtr hwnd = IntPtr.Zero;
            try { hwnd = Process.GetProcessById(pid).MainWindowHandle; } catch { }
            if (hwnd == IntPtr.Zero)
            {
                try
                {
                    AutomationElementCollection wins = AutomationElement.RootElement.FindAll(
                        TreeScope.Children,
                        new PropertyCondition(AutomationElement.ProcessIdProperty, pid));
                    foreach (AutomationElement w in wins)
                    {
                        try
                        {
                            int h = w.Current.NativeWindowHandle;
                            if (h != 0) { hwnd = new IntPtr(h); break; }
                        }
                        catch { }
                    }
                }
                catch { }
            }
            if (hwnd != IntPtr.Zero) ActivateWindow(hwnd);
            Thread.Sleep(180);
            keybd_event(VK_CONTROL, 0, 0, UIntPtr.Zero);
            keybd_event(VK_RETURN, 0, 0, UIntPtr.Zero);
            keybd_event(VK_RETURN, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
            keybd_event(VK_CONTROL, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
        }
    }

    public static class Log
    {
        private static readonly object Gate = new object();
        private static StreamWriter writer;
        private static string currentPath = "";

        public static event Action<string> LineWritten;

        public static string DefaultCliPath
        {
            get
            {
                return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "GeminiAutoContinue", "gemini-auto-continue.log");
            }
        }

        public static string DefaultGuiPath
        {
            get
            {
                return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "GeminiAutoContinue", "GeminiAutoContinue.log");
            }
        }

        public static string CurrentPath
        {
            get { lock (Gate) { return currentPath; } }
        }

        public static void Setup(string path)
        {
            lock (Gate)
            {
                try
                {
                    if (writer != null) { writer.Dispose(); writer = null; }
                    currentPath = path;
                    string dir = Path.GetDirectoryName(path);
                    if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
                    FileStream fs = new FileStream(path, FileMode.Append, FileAccess.Write, FileShare.ReadWrite);
                    writer = new StreamWriter(fs, new UTF8Encoding(false));
                    writer.AutoFlush = true;
                }
                catch { writer = null; }
            }
        }

        public static string Format(string message)
        {
            return "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + "] " + message;
        }

        public static void Write(string message)
        {
            string line = Format(message);
            lock (Gate)
            {
                if (writer != null)
                {
                    try { writer.WriteLine(line); } catch { }
                }
            }
            Action<string> h = LineWritten;
            if (h != null)
            {
                try { h(line); } catch { }
            }
        }
    }

    public sealed class Watcher
    {
        public bool DryRun;
        public bool ForceKey;
        public bool Once;
        public double Interval = 0.4;
        public string ProcessFilter;
        public int ConfirmedCount;
        public volatile bool SawGemini;

        private DateTime lastActionAt = DateTime.MinValue;

        // Returns true when --once has confirmed something and the caller should exit.
        public bool Tick()
        {
            List<Process> procs = Core.GeminiProcesses(ProcessFilter);
            SawGemini = procs.Count > 0;
            foreach (Process p in procs)
            {
                List<Node> roots;
                try { roots = Core.Snapshot(p.Id); } catch { continue; }
                Match m = Core.FindMatch(roots);
                if (m == null) continue;

                // Avoid re-triggering while the dialog is animating away.
                if ((DateTime.Now - lastActionAt).TotalSeconds < 1.5) continue;

                string preview = m.Container.Combined.Replace("\n", " ").Replace("\r", " ");
                string shortPreview = preview.Length > 160 ? preview.Substring(0, 160) + "…" : preview;

                if (DryRun)
                {
                    Log.Write("检测到确认弹窗（dry-run，不操作）：按钮=" + m.Title + "｜" + shortPreview);
                    lastActionAt = DateTime.Now;
                    continue;
                }

                Log.Write("检测到确认弹窗，自动选择“" + m.Title + "”：" + shortPreview);

                bool acted = false;
                if (!ForceKey)
                {
                    if (Core.Press(m.Button))
                    {
                        Log.Write("已通过 UI Automation 按下“" + m.Title + "”按钮");
                        acted = true;
                    }
                    else
                    {
                        Log.Write("InvokePattern 失败，改用 Ctrl+Enter 快捷键");
                    }
                }
                if (!acted)
                {
                    Core.SendCtrlEnter(p.Id);
                    Log.Write("已向 Gemini 发送 Ctrl+Enter 快捷键");
                }

                lastActionAt = DateTime.Now;
                ConfirmedCount++;
                if (Once) return true;
                Thread.Sleep(800);
            }
            return false;
        }
    }
}
