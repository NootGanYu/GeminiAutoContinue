using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Threading;
using GeminiAutoContinue;

// CLI entry point (gemini-auto-continue.exe).
// Watches Gemini desktop's UI Automation tree for confirmation cards and
// presses the affirmative button, falling back to Ctrl+Enter.

namespace GeminiAutoContinueCli
{
    static class Program
    {
        static void PrintHelp()
        {
            Console.WriteLine(
                "用法: gemini-auto-continue [选项]\n" +
                "  --dry-run            只检测并记录，不自动确认\n" +
                "  --key                直接用 Ctrl+Enter 快捷键（默认优先点击“允许/继续”按钮）\n" +
                "  --once               自动确认一次后退出\n" +
                "  --interval <秒>      轮询间隔，默认 0.4\n" +
                "  --dump               打印 Gemini 当前 UI Automation 树后退出\n" +
                "  --process <名称>     目标进程名（默认匹配名称包含 gemini 的进程）\n" +
                "  --log <路径>         日志文件，默认 %LOCALAPPDATA%\\GeminiAutoContinue\\gemini-auto-continue.log");
        }

        static int Main(string[] args)
        {
            try { Console.OutputEncoding = new UTF8Encoding(false); } catch { }

            bool dryRun = false;
            bool forceKey = false;
            bool once = false;
            bool dump = false;
            double interval = 0.4;
            string logPath = Log.DefaultCliPath;
            string processFilter = null;

            int i = 0;
            while (i < args.Length)
            {
                string a = args[i];
                if (a == "--dry-run") dryRun = true;
                else if (a == "--key") forceKey = true;
                else if (a == "--once") once = true;
                else if (a == "--dump") dump = true;
                else if (a == "--interval")
                {
                    i++;
                    double v;
                    if (i < args.Length && double.TryParse(args[i], NumberStyles.Float, CultureInfo.InvariantCulture, out v))
                        interval = Math.Max(0.1, v);
                }
                else if (a == "--log")
                {
                    i++;
                    if (i < args.Length) logPath = args[i];
                }
                else if (a == "--process")
                {
                    i++;
                    if (i < args.Length) processFilter = args[i];
                }
                else if (a == "--help" || a == "-h")
                {
                    PrintHelp();
                    return 0;
                }
                i++;
            }

            Log.Setup(logPath);
            Log.LineWritten += delegate(string line)
            {
                try { Console.Error.WriteLine(line); } catch { }
            };

            if (dump)
            {
                List<Process> procs = Core.GeminiProcesses(processFilter);
                if (procs.Count == 0)
                {
                    Log.Write("没有找到正在运行的 Gemini 应用（进程名包含 gemini）");
                    return 1;
                }
                foreach (Process p in procs)
                {
                    Console.WriteLine("== 进程 " + p.ProcessName + " (pid " + p.Id + ") ==");
                    List<Node> roots;
                    try { roots = Core.Snapshot(p.Id); } catch { continue; }
                    foreach (Node root in roots) Core.DumpTree(root, "", 0);
                }
                return 0;
            }

            Log.Write("启动：监听 Gemini 的确认弹窗（所有类型，间隔 " +
                      interval.ToString("0.###", CultureInfo.InvariantCulture) + "s，dryRun=" + dryRun +
                      "，forceKey=" + forceKey + "）");

            Watcher watcher = new Watcher();
            watcher.DryRun = dryRun;
            watcher.ForceKey = forceKey;
            watcher.Once = once;
            watcher.Interval = interval;
            watcher.ProcessFilter = processFilter;

            while (true)
            {
                bool done = false;
                try { done = watcher.Tick(); }
                catch (Exception ex) { Log.Write("轮询出错：" + ex.Message); }
                if (done)
                {
                    Log.Write("已自动确认 " + watcher.ConfirmedCount + " 次，退出");
                    return 0;
                }
                Thread.Sleep((int)Math.Round(interval * 1000));
            }
        }
    }
}
