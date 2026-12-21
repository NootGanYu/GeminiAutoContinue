using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using GeminiAutoContinue;

// Self-test for the Windows core: spawns small WinForms fixture windows that
// look like Gemini confirmation cards and checks matching / clicking / watcher
// behaviour through real UI Automation. Compiled as GeminiSelfTest.exe.

namespace GeminiAutoContinueSelfTest
{
    static class Program
    {
        static Form current;
        static Thread uiThread;
        static readonly ManualResetEvent ready = new ManualResetEvent(false);
        static int passed = 0;
        static int failed = 0;
        static string logFile;

        [STAThread]
        static int Main(string[] args)
        {
            try { Console.OutputEncoding = new UTF8Encoding(false); } catch { }
            logFile = Path.Combine(Path.GetTempPath(), "gemini-selftest.log");
            try { if (File.Exists(logFile)) File.Delete(logFile); } catch { }
            Log.Setup(logFile);

            RunAll();

            Console.WriteLine();
            Console.WriteLine("结果：通过 " + passed + "，失败 " + failed);
            return failed == 0 ? 0 : 1;
        }

        static Form NewForm(string title)
        {
            Form f = new Form();
            f.Text = title;
            f.ClientSize = new Size(440, 220);
            f.StartPosition = FormStartPosition.Manual;
            f.Location = new Point(80, 80);
            f.ShowInTaskbar = false;
            return f;
        }

        static Button AddButton(Control parent, string text, int x, int y, int w, int h)
        {
            Button b = new Button();
            b.Text = text;
            b.Location = new Point(x, y);
            b.Size = new Size(w, h);
            parent.Controls.Add(b);
            return b;
        }

        static void StartUi(Form f)
        {
            current = f;
            ready.Reset();
            uiThread = new Thread(delegate()
            {
                f.Shown += delegate { ready.Set(); };
                Application.Run(f);
            });
            uiThread.SetApartmentState(ApartmentState.STA);
            uiThread.IsBackground = true;
            uiThread.Start();
            if (!ready.WaitOne(5000)) Console.WriteLine("警告：窗口显示超时");
            Thread.Sleep(200);
        }

        static void StopUi()
        {
            Form f = current;
            if (f != null)
            {
                try { f.BeginInvoke(new Action(delegate() { f.Close(); })); } catch { }
            }
            if (uiThread != null) uiThread.Join(3000);
            current = null;
            uiThread = null;
        }

        static List<Node> Snap()
        {
            return Core.Snapshot(Process.GetCurrentProcess().Id);
        }

        static void Check(string name, bool cond)
        {
            if (cond) { passed++; Console.WriteLine("PASS  " + name); }
            else { failed++; Console.WriteLine("FAIL  " + name); }
        }

        static void RunAll()
        {
            // 1. Backup-failure style card nested inside a panel.
            {
                bool clicked = false;
                Form f = NewForm("Gemini 测试 1");
                Panel card = new Panel();
                card.Location = new Point(12, 12);
                card.Size = new Size(400, 180);
                Label msg = new Label();
                msg.Text = "“NGY-Island” 超过 100,000 文件备份上限，无法备份。";
                msg.Location = new Point(12, 12);
                msg.Size = new Size(370, 50);
                AddButton(card, "停止", 170, 130, 90, 32);
                Button cont = AddButton(card, "继续", 280, 130, 90, 32);
                cont.Click += delegate { clicked = true; };
                card.Controls.Add(msg);
                f.Controls.Add(card);
                StartUi(f);
                Match m = Core.FindMatch(Snap());
                Check("嵌套卡片：匹配到“继续”", m != null && m.Title == "继续");
                bool ok = m != null && Core.Press(m.Button);
                Thread.Sleep(250);
                Check("嵌套卡片：InvokePattern 点击生效", ok && clicked);
                StopUi();
            }

            // 2. Command approval card.
            {
                bool clicked = false;
                Form f = NewForm("Gemini 测试 2");
                AddButton(f, "拒绝", 170, 150, 90, 32);
                Button allow = AddButton(f, "允许", 280, 150, 90, 32);
                allow.Click += delegate { clicked = true; };
                StartUi(f);
                Match m = Core.FindMatch(Snap());
                Check("运行命令卡片：匹配到“允许”", m != null && m.Title == "允许");
                bool ok = m != null && Core.Press(m.Button);
                Thread.Sleep(250);
                Check("运行命令卡片：点击生效", ok && clicked);
                StopUi();
            }

            // 3. Action-looking button without shortcut hint must not be clicked.
            {
                Form f = NewForm("Gemini 测试 3");
                AddButton(f, "取消", 170, 150, 90, 32);
                AddButton(f, "运行", 280, 150, 90, 32);
                StartUi(f);
                Match m = Core.FindMatch(Snap());
                Check("普通“运行”按钮（无快捷键提示）：不误点", m == null);
                StopUi();
            }

            // 4. Action button with Ctrl+Enter hint counts as confirmation.
            {
                bool clicked = false;
                Form f = NewForm("Gemini 测试 4");
                Label hint = new Label();
                hint.Text = "按 Ctrl+Enter 确认";
                hint.Location = new Point(20, 30);
                hint.Size = new Size(300, 24);
                AddButton(f, "取消", 170, 150, 90, 32);
                Button run = AddButton(f, "运行", 280, 150, 90, 32);
                run.Click += delegate { clicked = true; };
                f.Controls.Add(hint);
                StartUi(f);
                Match m = Core.FindMatch(Snap());
                Check("带 Ctrl+Enter 提示的“运行”按钮：匹配", m != null && m.Title == "运行" && m.ShortcutHint);
                bool ok = m != null && Core.Press(m.Button);
                Thread.Sleep(250);
                Check("带快捷键提示：点击生效", ok && clicked);
                StopUi();
            }

            // 5. Lone button with no deny sibling must not be clicked.
            {
                Form f = NewForm("Gemini 测试 5");
                AddButton(f, "打开", 170, 150, 90, 32);
                StartUi(f);
                Match m = Core.FindMatch(Snap());
                Check("无拒绝按钮：不误点“打开”", m == null);
                StopUi();
            }

            // 6. Disabled confirm button is ignored.
            {
                Form f = NewForm("Gemini 测试 6");
                AddButton(f, "停止", 170, 150, 90, 32);
                Button cont = AddButton(f, "继续", 280, 150, 90, 32);
                cont.Enabled = false;
                StartUi(f);
                Match m = Core.FindMatch(Snap());
                Check("禁用的“继续”按钮：不匹配", m == null);
                StopUi();
            }

            // 7. Skip an unrelated “打开” button and match the real confirm button.
            {
                bool clicked = false;
                Form f = NewForm("Gemini 测试 7");
                AddButton(f, "打开", 20, 60, 90, 32);
                AddButton(f, "取消", 170, 150, 90, 32);
                Button ok = AddButton(f, "确定", 280, 150, 90, 32);
                ok.Click += delegate { clicked = true; };
                StartUi(f);
                Match m = Core.FindMatch(Snap());
                Check("跳过普通“打开”，匹配“确定”", m != null && m.Title == "确定");
                bool okp = m != null && Core.Press(m.Button);
                Thread.Sleep(250);
                Check("“确定”点击生效", okp && clicked);
                StopUi();
            }

            // 8. English labels.
            {
                Form f = NewForm("Gemini Test 8");
                AddButton(f, "Cancel", 170, 150, 90, 32);
                AddButton(f, "Allow", 280, 150, 90, 32);
                StartUi(f);
                Match m = Core.FindMatch(Snap());
                Check("英文按钮：匹配“Allow”", m != null && m.Title == "Allow");
                StopUi();
            }

            // 9. Watcher end-to-end: dry-run then real confirmation.
            {
                bool clicked = false;
                Form f = NewForm("Gemini 测试 9");
                AddButton(f, "停止", 170, 150, 90, 32);
                Button cont = AddButton(f, "继续", 280, 150, 90, 32);
                cont.Click += delegate { clicked = true; };
                StartUi(f);

                Watcher dry = new Watcher();
                dry.DryRun = true;
                dry.ProcessFilter = "GeminiSelfTest";
                bool done = dry.Tick();
                Thread.Sleep(150);
                Check("Watcher dry-run：不点击", !done && !clicked && dry.ConfirmedCount == 0);

                Watcher real = new Watcher();
                real.ProcessFilter = "GeminiSelfTest";
                real.Once = true;
                bool done2 = real.Tick();
                Thread.Sleep(200);
                Check("Watcher 实际确认：点击并累计 1 次", done2 && clicked && real.ConfirmedCount == 1);
                StopUi();
            }

            // 10. DumpTree output.
            {
                Form f = NewForm("Gemini 测试 10");
                AddButton(f, "停止", 170, 150, 90, 32);
                AddButton(f, "继续", 280, 150, 90, 32);
                StartUi(f);
                StringWriter sw = new StringWriter();
                foreach (Node r in Snap()) Core.DumpTree(r, "", 0, sw);
                string dump = sw.ToString();
                Check("DumpTree 包含按钮文本", dump.IndexOf("继续", StringComparison.Ordinal) >= 0);
                StopUi();
            }
        }
    }
}
