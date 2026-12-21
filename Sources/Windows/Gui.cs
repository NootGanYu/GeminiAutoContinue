using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Threading;
using System.Windows.Forms;
using GeminiAutoContinue;

// WinForms GUI entry point (GeminiAutoContinue.exe).
// Window shows a green/red status indicator, monitor controls and a live log,
// mirroring the macOS SwiftUI app.

namespace GeminiAutoContinueGui
{
    static class Program
    {
        [STAThread]
        static void Main()
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }
    }

    sealed class MainForm : Form
    {
        private const int MaxLogLines = 300;
        private const int PollMs = 400;

        private readonly Watcher watcher = new Watcher();
        private readonly string logPath = Log.DefaultGuiPath;
        private readonly List<string> logLines = new List<string>();

        private System.Threading.Timer timer;
        private volatile bool running = true;
        private int ticking = 0;
        private volatile bool sawGemini = false;

        private Panel dotPanel;
        private Label titleLabel;
        private Label badgeLabel;
        private Label infoLabel;
        private Label statusLabel;
        private Button btnToggle;
        private Button btnAdmin;
        private Button btnOpenLog;
        private Panel divider;
        private Label logTitleLabel;
        private Label latestLabel;
        private TextBox logBox;

        private readonly Color Green = Color.FromArgb(34, 197, 94);
        private readonly Color GreenText = Color.FromArgb(22, 130, 70);
        private readonly Color GreenBack = Color.FromArgb(220, 245, 228);
        private readonly Color Red = Color.FromArgb(220, 60, 60);
        private readonly Color RedText = Color.FromArgb(190, 40, 40);
        private readonly Color RedBack = Color.FromArgb(253, 226, 226);

        public MainForm()
        {
            Text = "Gemini 自动确认";
            ClientSize = new Size(560, 420);
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            Font = new Font("Microsoft YaHei UI", 9F);
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

            BuildUi();
            LoadRecentLog();

            Log.Setup(logPath);
            Log.LineWritten += OnLogLine;
            Log.Write("启动 GUI：监听 Gemini 的确认弹窗（所有类型）");

            watcher.DryRun = false;
            watcher.ForceKey = false;
            watcher.Interval = PollMs / 1000.0;

            UpdateUiState();
            timer = new System.Threading.Timer(OnTimer, null, 200, PollMs);
        }

        private void BuildUi()
        {
            dotPanel = new Panel();
            dotPanel.Location = new Point(18, 20);
            dotPanel.Size = new Size(14, 14);
            dotPanel.Paint += DotPanelPaint;

            titleLabel = new Label();
            titleLabel.Text = "Gemini 自动确认";
            titleLabel.Font = new Font("Microsoft YaHei UI", 11F, FontStyle.Bold);
            titleLabel.AutoSize = true;
            titleLabel.Location = new Point(38, 16);

            badgeLabel = new Label();
            badgeLabel.AutoSize = false;
            badgeLabel.Size = new Size(104, 26);
            badgeLabel.Location = new Point(438, 15);
            badgeLabel.TextAlign = ContentAlignment.MiddleCenter;
            badgeLabel.Font = new Font("Microsoft YaHei UI", 9F, FontStyle.Bold);

            infoLabel = new Label();
            infoLabel.AutoSize = false;
            infoLabel.Location = new Point(18, 52);
            infoLabel.Size = new Size(524, 46);
            infoLabel.Font = new Font("Microsoft YaHei UI", 9.5F);

            statusLabel = new Label();
            statusLabel.AutoSize = true;
            statusLabel.Location = new Point(18, 104);
            statusLabel.ForeColor = Color.FromArgb(110, 110, 110);
            statusLabel.Font = new Font("Microsoft YaHei UI", 8.5F);

            btnToggle = new Button();
            btnToggle.Location = new Point(18, 132);
            btnToggle.Size = new Size(96, 28);
            btnToggle.Click += ToggleMonitor;

            btnAdmin = new Button();
            btnAdmin.Text = "以管理员身份重启";
            btnAdmin.Location = new Point(122, 132);
            btnAdmin.Size = new Size(140, 28);
            btnAdmin.Click += RestartAsAdmin;

            btnOpenLog = new Button();
            btnOpenLog.Text = "打开日志文件夹";
            btnOpenLog.Location = new Point(270, 132);
            btnOpenLog.Size = new Size(124, 28);
            btnOpenLog.Click += OpenLogFolder;

            divider = new Panel();
            divider.Location = new Point(18, 174);
            divider.Size = new Size(524, 1);
            divider.BackColor = Color.FromArgb(210, 210, 210);

            logTitleLabel = new Label();
            logTitleLabel.Text = "运行日志";
            logTitleLabel.AutoSize = true;
            logTitleLabel.Location = new Point(18, 184);
            logTitleLabel.ForeColor = Color.FromArgb(110, 110, 110);
            logTitleLabel.Font = new Font("Microsoft YaHei UI", 8.5F);

            latestLabel = new Label();
            latestLabel.AutoSize = false;
            latestLabel.Location = new Point(90, 184);
            latestLabel.Size = new Size(452, 18);
            latestLabel.TextAlign = ContentAlignment.MiddleRight;
            latestLabel.AutoEllipsis = true;
            latestLabel.ForeColor = Color.FromArgb(110, 110, 110);
            latestLabel.Font = new Font("Microsoft YaHei UI", 8.5F);
            latestLabel.Text = "最新：等待启动";

            logBox = new TextBox();
            logBox.Location = new Point(18, 208);
            logBox.Size = new Size(524, 194);
            logBox.Multiline = true;
            logBox.ReadOnly = true;
            logBox.ScrollBars = ScrollBars.Vertical;
            logBox.WordWrap = false;
            logBox.BackColor = Color.FromArgb(30, 27, 34);
            logBox.ForeColor = Color.FromArgb(232, 230, 238);
            logBox.BorderStyle = BorderStyle.None;
            logBox.Font = new Font("Consolas", 9F);
            logBox.Anchor = AnchorStyles.Top | AnchorStyles.Bottom | AnchorStyles.Left | AnchorStyles.Right;

            Controls.Add(dotPanel);
            Controls.Add(titleLabel);
            Controls.Add(badgeLabel);
            Controls.Add(infoLabel);
            Controls.Add(statusLabel);
            Controls.Add(btnToggle);
            Controls.Add(btnAdmin);
            Controls.Add(btnOpenLog);
            Controls.Add(divider);
            Controls.Add(logTitleLabel);
            Controls.Add(latestLabel);
            Controls.Add(logBox);
        }

        private void DotPanelPaint(object sender, PaintEventArgs e)
        {
            e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
            Color c = running ? Green : Red;
            using (SolidBrush b = new SolidBrush(c))
            {
                e.Graphics.FillEllipse(b, 0, 0, dotPanel.Width - 1, dotPanel.Height - 1);
            }
        }

        private void LoadRecentLog()
        {
            try
            {
                if (!File.Exists(logPath)) return;
                string[] lines = File.ReadAllLines(logPath);
                int start = Math.Max(0, lines.Length - MaxLogLines);
                for (int i = start; i < lines.Length; i++)
                {
                    if (lines[i].Trim().Length > 0) logLines.Add(lines[i]);
                }
                if (logLines.Count > 0)
                {
                    logBox.Text = string.Join("\r\n", logLines.ToArray());
                    latestLabel.Text = "最新：" + MessageOf(logLines[logLines.Count - 1]);
                }
            }
            catch { }
        }

        private static string MessageOf(string line)
        {
            int idx = line.IndexOf("] ", StringComparison.Ordinal);
            if (line.StartsWith("[", StringComparison.Ordinal) && idx >= 0) return line.Substring(idx + 2);
            return line;
        }

        private void OnLogLine(string line)
        {
            if (IsDisposed || !IsHandleCreated) return;
            try { BeginInvoke(new Action<string>(AppendLog), line); } catch { }
        }

        private void AppendLog(string line)
        {
            if (IsDisposed) return;
            logLines.Add(line);
            if (logLines.Count > MaxLogLines) logLines.RemoveRange(0, logLines.Count - MaxLogLines);
            logBox.Text = string.Join("\r\n", logLines.ToArray());
            logBox.SelectionStart = logBox.TextLength;
            logBox.ScrollToCaret();
            latestLabel.Text = "最新：" + MessageOf(line);
        }

        private void OnTimer(object state)
        {
            if (!running) return;
            if (Interlocked.Exchange(ref ticking, 1) == 1) return;
            try
            {
                watcher.Tick();
                bool saw = watcher.SawGemini;
                if (saw != sawGemini)
                {
                    sawGemini = saw;
                    if (!IsDisposed && IsHandleCreated)
                    {
                        try { BeginInvoke(new Action(UpdateStatusDetail)); } catch { }
                    }
                }
            }
            catch { }
            finally { Interlocked.Exchange(ref ticking, 0); }
        }

        private void ToggleMonitor(object sender, EventArgs e)
        {
            if (running)
            {
                running = false;
                Log.Write("已停止监听");
            }
            else
            {
                running = true;
                Log.Write("已开始监听");
            }
            UpdateUiState();
        }

        private void RestartAsAdmin(object sender, EventArgs e)
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo(Application.ExecutablePath);
                psi.UseShellExecute = true;
                psi.Verb = "runas";
                Process.Start(psi);
                Close();
            }
            catch (Exception ex)
            {
                MessageBox.Show(this, "无法以管理员身份重启：" + ex.Message, "Gemini 自动确认",
                    MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        private void OpenLogFolder(object sender, EventArgs e)
        {
            try
            {
                if (!File.Exists(logPath)) Log.Setup(logPath);
                Process.Start("explorer.exe", "/select,\"" + logPath + "\"");
            }
            catch { }
        }

        private void UpdateUiState()
        {
            if (running)
            {
                badgeLabel.Text = "监听中";
                badgeLabel.BackColor = GreenBack;
                badgeLabel.ForeColor = GreenText;
                infoLabel.Text = "无需额外权限，正在监听 Gemini 确认弹窗，自动点击“允许 / 继续”按钮。\r\n如果 Gemini 以管理员身份运行，本工具也需要管理员权限，可点击「以管理员身份重启」。";
                infoLabel.ForeColor = Color.FromArgb(30, 30, 30);
                btnToggle.Text = "停止监听";
            }
            else
            {
                badgeLabel.Text = "已停用";
                badgeLabel.BackColor = RedBack;
                badgeLabel.ForeColor = RedText;
                infoLabel.Text = "已停止监听。点击「开始监听」后继续自动确认 Gemini 确认弹窗。";
                infoLabel.ForeColor = Color.FromArgb(170, 40, 40);
                btnToggle.Text = "开始监听";
            }
            UpdateStatusDetail();
            dotPanel.Invalidate();
        }

        private void UpdateStatusDetail()
        {
            if (!running)
            {
                statusLabel.Text = "当前状态：已停用";
            }
            else if (sawGemini)
            {
                statusLabel.Text = "当前状态：监听中（每 0.4 秒检查一次）· 已找到 Gemini 窗口";
            }
            else
            {
                statusLabel.Text = "当前状态：监听中（每 0.4 秒检查一次）· 等待 Gemini 启动…";
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            running = false;
            if (timer != null) { try { timer.Dispose(); } catch { } timer = null; }
            Log.LineWritten -= OnLogLine;
            base.OnFormClosing(e);
        }
    }
}
