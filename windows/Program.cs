using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Microsoft.Win32;

namespace QingyunPet;

internal sealed class PetConfig
{
    public double Cx { get; set; } = -1;
    public double Cy { get; set; } = -1;
    public double Lx { get; set; } = -1;
    public double Ly { get; set; } = -1;
    public double Rx { get; set; } = -1;
    public double Ry { get; set; } = -1;
    public double Mx { get; set; } = 280;
    public double My { get; set; } = 360;
    public string LeftChar { get; set; } = "c1_motong";
    public string RightChar { get; set; } = "c2_maorong";
    public int LeftOutfit { get; set; } = 0;
    public int RightOutfit { get; set; } = 0;
    public string ScaleMode { get; set; } = "large";
    public string PaceMode { get; set; } = "focus";
    public bool RoamOn { get; set; } = true;
    public bool ChaseCursorOn { get; set; } = false;
    public bool SoundOn { get; set; } = false;
    public bool LockOn { get; set; } = false;
    public string StatsDay { get; set; } = "";
    public int PillsCount { get; set; } = 0;
    public int BoomsCount { get; set; } = 0;
}

internal sealed class UniversalWinMonitor : IDisposable
{
    private readonly HttpListener _http = new();
    private readonly CancellationTokenSource _cts = new();
    private readonly ConcurrentDictionary<string, long> _offsets = new();
    private readonly ConcurrentDictionary<string, (string Title, double LastActive, double Timeout)> _active = new();
    private readonly ConcurrentDictionary<string, (long Size, double LastGrow, bool Active)> _ideFiles = new();
    private int _pills;
    private int _booms;

    public event Action<object>? OnEvent;
    public event Action<List<Dictionary<string, object>>>? OnTasks;
    public event Action<int, int>? OnStats;

    public void SeedStats(int pills, int booms)
    {
        _pills = pills;
        _booms = booms;
    }

    public void Start()
    {
        StartHttpBridge();
        OnStats?.Invoke(_pills, _booms);
        Task.Run(PollLoopAsync);
    }

    private void StartHttpBridge()
    {
        try
        {
            _http.Prefixes.Add("http://127.0.0.1:27182/");
            _http.Start();
            Task.Run(async () =>
            {
                while (!_cts.IsCancellationRequested)
                {
                    try
                    {
                        var ctx = await _http.GetContextAsync();
                        _ = Task.Run(() => HandleHttp(ctx));
                    }
                    catch { if (_cts.IsCancellationRequested) break; }
                }
            });
        }
        catch { /* Port already bound by another instance */ }
    }

    private void HandleHttp(HttpListenerContext ctx)
    {
        try
        {
            var req = ctx.Request;
            var res = ctx.Response;
            res.Headers["Access-Control-Allow-Origin"] = "*";
            res.Headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS";
            res.Headers["Access-Control-Allow-Headers"] = "Content-Type";
            res.Headers["Access-Control-Allow-Private-Network"] = "true";
            res.ContentType = "application/json; charset=utf-8";

            if (req.HttpMethod == "OPTIONS")
            {
                res.StatusCode = 204;
                res.Close();
                return;
            }

            var path = req.Url?.AbsolutePath ?? "/";
            if (path == "/health")
            {
                WriteJson(res, "{\"ok\":true,\"app\":\"qingyun-pet\",\"platform\":\"windows\",\"port\":27182}");
                return;
            }

            string evType = path switch { "/start" => "start", "/done" or "/pill" => "done", "/error" or "/boom" => "error", _ => "" };
            string evId = req.QueryString["id"] ?? "web_task";
            string evTitle = req.QueryString["title"] ?? "AI 炼丹任务";
            if (!string.IsNullOrEmpty(req.QueryString["type"])) evType = req.QueryString["type"]!;

            if (req.HasEntityBody)
            {
                using var reader = new StreamReader(req.InputStream, Encoding.UTF8);
                var body = reader.ReadToEnd();
                try
                {
                    using var doc = JsonDocument.Parse(body);
                    var root = doc.RootElement;
                    if (root.TryGetProperty("type", out var t) && t.ValueKind == JsonValueKind.String) evType = t.GetString() ?? evType;
                    if (root.TryGetProperty("id", out var i) && i.ValueKind == JsonValueKind.String) evId = i.GetString() ?? evId;
                    if (root.TryGetProperty("title", out var ti) && ti.ValueKind == JsonValueKind.String) evTitle = ti.GetString() ?? evTitle;
                }
                catch { }
            }

            if (!string.IsNullOrEmpty(evType))
                InjectExternal(evType, evId, evTitle);

            WriteJson(res, "{\"ok\":true}");
        }
        catch { }
    }

    private static void WriteJson(HttpListenerResponse res, string json)
    {
        var bytes = Encoding.UTF8.GetBytes(json);
        res.ContentLength64 = bytes.Length;
        res.OutputStream.Write(bytes, 0, bytes.Length);
        res.Close();
    }

    private static double NowSec() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;

    private void InjectExternal(string type, string id, string title)
    {
        var now = NowSec();
        var key = "ext_" + id;
        if (type is "start" or "cook" or "tool")
        {
            _active[key] = (title, now, 180);
            OnEvent?.Invoke(new { type = "tool", convId = key, kind = "cook", title });
            PublishTasks();
        }
        else if (type is "done" or "pill" or "finish")
        {
            _active.TryRemove(key, out _);
            Interlocked.Increment(ref _pills);
            OnEvent?.Invoke(new { type = "pill", convId = key, title });
            OnStats?.Invoke(_pills, _booms);
            PublishTasks();
        }
        else if (type is "error" or "boom")
        {
            _active.TryRemove(key, out _);
            Interlocked.Increment(ref _booms);
            OnEvent?.Invoke(new { type = "boom", convId = key, title });
            OnStats?.Invoke(_pills, _booms);
            PublishTasks();
        }
    }

    private async Task PollLoopAsync()
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        var agyRoot = Path.Combine(home, ".gemini", "antigravity", "brain");
        var claudeRoot = Path.Combine(home, ".claude", "projects");
        var codexRoot = Path.Combine(home, ".codex", "sessions");
        string[] ideRoots =
        {
            Path.Combine(appData, "Code", "User", "globalStorage", "saoudrizwan.claude-dev", "tasks"),
            Path.Combine(appData, "Code", "User", "globalStorage", "rooveterinaryinc.roo-cline", "tasks"),
            Path.Combine(appData, "Cursor", "User", "globalStorage", "saoudrizwan.claude-dev", "tasks"),
            Path.Combine(appData, "Trae", "User", "globalStorage", "saoudrizwan.claude-dev", "tasks"),
        };

        // Bootstrap existing file sizes so historical logs don't fire on startup
        foreach (var f in EnumRecentFiles(agyRoot, "transcript.jsonl", 3)) TryRecordOffset(f);
        foreach (var f in EnumRecentFiles(claudeRoot, ".jsonl", 2)) TryRecordOffset(f);
        foreach (var f in EnumRecentFiles(codexRoot, ".jsonl", 4)) TryRecordOffset(f);

        while (!_cts.IsCancellationRequested)
        {
            try
            {
                PollAgy(agyRoot);
                PollClaude(claudeRoot);
                PollCodex(codexRoot);
                PollIdes(ideRoots);

                var now = NowSec();
                foreach (var kv in _active.ToArray())
                    if (now - kv.Value.LastActive > kv.Value.Timeout)
                        _active.TryRemove(kv.Key, out _);
                PublishTasks();
            }
            catch { }
            try { await Task.Delay(550, _cts.Token); } catch { break; }
        }
    }

    private void TryRecordOffset(string path)
    {
        try { _offsets[path] = new FileInfo(path).Length; } catch { }
    }

    private static IEnumerable<string> EnumRecentFiles(string root, string suffix, int maxDepth)
    {
        if (!Directory.Exists(root)) yield break;
        var cutoff = DateTime.UtcNow.AddHours(-2);
        var stack = new Stack<(string Dir, int Depth)>();
        stack.Push((root, 0));
        while (stack.Count > 0)
        {
            var (dir, depth) = stack.Pop();
            string[] files = Array.Empty<string>();
            try { files = Directory.GetFiles(dir); } catch { }
            foreach (var f in files)
            {
                if (!f.EndsWith(suffix, StringComparison.OrdinalIgnoreCase)) continue;
                bool recent = false;
                try { recent = File.GetLastWriteTimeUtc(f) >= cutoff; } catch { }
                if (recent) yield return f;
            }
            if (depth >= maxDepth) continue;
            string[] subs = Array.Empty<string>();
            try { subs = Directory.GetDirectories(dir); } catch { }
            foreach (var s in subs) stack.Push((s, depth + 1));
        }
    }

    private List<string> ReadNewLines(string path)
    {
        var outLines = new List<string>();
        try
        {
            var len = new FileInfo(path).Length;
            var prev = _offsets.GetOrAdd(path, len);
            if (len < prev) prev = 0;
            if (len <= prev) return outLines;
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            fs.Seek(prev, SeekOrigin.Begin);
            using var sr = new StreamReader(fs, Encoding.UTF8);
            var chunk = sr.ReadToEnd();
            _offsets[path] = len;
            foreach (var ln in chunk.Split('\n'))
                if (!string.IsNullOrWhiteSpace(ln)) outLines.Add(ln);
        }
        catch { }
        return outLines;
    }

    private void PollAgy(string root)
    {
        var now = NowSec();
        foreach (var f in EnumRecentFiles(root, "transcript.jsonl", 3))
        {
            var lines = ReadNewLines(f);
            if (lines.Count == 0) continue;
            var cid = "agy_" + Path.GetFileName(Path.GetDirectoryName(Path.GetDirectoryName(Path.GetDirectoryName(f))) ?? "t");
            foreach (var ln in lines)
            {
                try
                {
                    using var doc = JsonDocument.Parse(ln);
                    var r = doc.RootElement;
                    var rt = r.TryGetProperty("type", out var tp) ? tp.GetString() : "";
                    if (rt == "USER_INPUT")
                    {
                        _active[cid] = ("AGY 炼丹", now, 55);
                        OnEvent?.Invoke(new { type = "decree", convId = cid, title = "AGY 炼丹" });
                    }
                    else if (rt == "PLANNER_RESPONSE")
                    {
                        bool hasTools = r.TryGetProperty("tool_calls", out var tcs) && tcs.ValueKind == JsonValueKind.Array && tcs.GetArrayLength() > 0;
                        if (hasTools)
                        {
                            _active[cid] = ("AGY 炼丹", now, 55);
                            OnEvent?.Invoke(new { type = "tool", convId = cid, kind = "cook", title = "AGY 炼丹" });
                        }
                        else if (r.TryGetProperty("content", out var c) && !string.IsNullOrWhiteSpace(c.GetString()))
                        {
                            _active.TryRemove(cid, out _);
                            Interlocked.Increment(ref _pills);
                            OnEvent?.Invoke(new { type = "pill", convId = cid, title = "AGY 炼丹" });
                            OnStats?.Invoke(_pills, _booms);
                        }
                    }
                    else if (rt == "GENERIC")
                    {
                        var st = r.TryGetProperty("status", out var sp) ? sp.GetString() : "";
                        var err = r.TryGetProperty("error", out var ep) ? ep.GetString() : "";
                        if (st == "ERROR" || !string.IsNullOrEmpty(err))
                        {
                            _active.TryRemove(cid, out _);
                            Interlocked.Increment(ref _booms);
                            OnEvent?.Invoke(new { type = "boom", convId = cid, title = "AGY 炼丹" });
                            OnStats?.Invoke(_pills, _booms);
                        }
                    }
                }
                catch { }
            }
        }
    }

    private void PollClaude(string root)
    {
        var now = NowSec();
        foreach (var f in EnumRecentFiles(root, ".jsonl", 2))
        {
            var lines = ReadNewLines(f);
            if (lines.Count == 0) continue;
            var cid = "cc_" + Path.GetFileNameWithoutExtension(f);
            foreach (var ln in lines)
            {
                try
                {
                    using var doc = JsonDocument.Parse(ln);
                    var r = doc.RootElement;
                    var rt = r.TryGetProperty("type", out var tp) ? tp.GetString() : "";
                    if (rt == "user")
                    {
                        _active[cid] = ("ClaudeCode 炼丹", now, 60);
                        OnEvent?.Invoke(new { type = "decree", convId = cid, title = "ClaudeCode 炼丹" });
                    }
                    else if (rt == "assistant" && r.TryGetProperty("message", out var msg))
                    {
                        var sr = msg.TryGetProperty("stop_reason", out var srp) ? srp.GetString() : "";
                        if (sr == "tool_use")
                        {
                            _active[cid] = ("ClaudeCode 炼丹", now, 60);
                            OnEvent?.Invoke(new { type = "tool", convId = cid, kind = "woodfish", title = "ClaudeCode 炼丹" });
                        }
                        else if (sr == "end_turn")
                        {
                            _active.TryRemove(cid, out _);
                            Interlocked.Increment(ref _pills);
                            OnEvent?.Invoke(new { type = "pill", convId = cid, title = "ClaudeCode 炼丹" });
                            OnStats?.Invoke(_pills, _booms);
                        }
                    }
                }
                catch { }
            }
        }
    }

    private void PollCodex(string root)
    {
        var now = NowSec();
        foreach (var f in EnumRecentFiles(root, ".jsonl", 4))
        {
            var lines = ReadNewLines(f);
            if (lines.Count == 0) continue;
            var cid = "cx_" + Path.GetFileNameWithoutExtension(f);
            foreach (var ln in lines)
            {
                try
                {
                    using var doc = JsonDocument.Parse(ln);
                    var r = doc.RootElement;
                    if (r.TryGetProperty("type", out var tp) && tp.GetString() == "response_item" && r.TryGetProperty("payload", out var p))
                    {
                        var role = p.TryGetProperty("role", out var rp) ? rp.GetString() : "";
                        var ptype = p.TryGetProperty("type", out var ptp) ? ptp.GetString() : "";
                        if (role == "user" || ptype == "function_call")
                        {
                            _active[cid] = ("Codex 炼丹", now, 60);
                            OnEvent?.Invoke(new { type = "tool", convId = cid, kind = "cook", title = "Codex 炼丹" });
                        }
                        else if (role == "assistant" && ptype == "message")
                        {
                            _active.TryRemove(cid, out _);
                            Interlocked.Increment(ref _pills);
                            OnEvent?.Invoke(new { type = "pill", convId = cid, title = "Codex 炼丹" });
                            OnStats?.Invoke(_pills, _booms);
                        }
                    }
                }
                catch { }
            }
        }
    }

    private void PollIdes(string[] roots)
    {
        var now = NowSec();
        foreach (var root in roots)
        {
            foreach (var f in EnumRecentFiles(root, "api_conversation_history.json", 2))
            {
                long sz = 0;
                try { sz = new FileInfo(f).Length; } catch { continue; }
                var key = "ide_" + Path.GetFileName(Path.GetDirectoryName(f) ?? "t");
                var prev = _ideFiles.GetOrAdd(f, (sz, 0, false));
                if (sz > prev.Size)
                {
                    _ideFiles[f] = (sz, now, true);
                    _active[key] = ("IDE 炼丹", now, 45);
                    OnEvent?.Invoke(new { type = "tool", convId = key, kind = "cook", title = "IDE 炼丹" });
                }
                else if (prev.Active && now - prev.LastGrow > 4.0)
                {
                    _ideFiles[f] = (sz, prev.LastGrow, false);
                    _active.TryRemove(key, out _);
                    Interlocked.Increment(ref _pills);
                    OnEvent?.Invoke(new { type = "pill", convId = key, title = "IDE 炼丹" });
                    OnStats?.Invoke(_pills, _booms);
                }
            }
        }
    }

    private void PublishTasks()
    {
        var list = _active.Take(4).Select(kv => new Dictionary<string, object>
        {
            ["id"] = kv.Key,
            ["title"] = kv.Value.Title,
        }).ToList();
        OnTasks?.Invoke(list);
    }

    public void Dispose()
    {
        _cts.Cancel();
        try { _http.Stop(); _http.Close(); } catch { }
    }
}

internal sealed class PetOverlayForm : Form
{
    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_LAYERED = 0x80000;
    private const int WS_EX_TRANSPARENT = 0x20;
    private const int WS_EX_TOOLWINDOW = 0x80;

    [DllImport("user32.dll")] private static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("user32.dll")] private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    private readonly WebView2 _web = new();
    private readonly NotifyIcon _tray = new();
    private readonly ContextMenuStrip _menu = new();
    private readonly UniversalWinMonitor _monitor = new();
    private readonly System.Windows.Forms.Timer _hitTimer = new() { Interval = 45 };
    private readonly string _cfgPath;
    private PetConfig _cfg = new();

    private List<RectangleF> _hitBoxes = new();
    private bool _clickThrough = true;
    private bool _hidden = false;
    private PointF _lastPushedCursor = new(-999, -999);
    private int _cursorPushTick = 0;
    private ToolStripMenuItem _miStats = new("✨ 成丹 0 炉 | 💥 炸炉 0 次") { Enabled = false };
    private readonly Dictionary<string, ToolStripMenuItem> _leftCharItems = new();
    private readonly Dictionary<string, ToolStripMenuItem> _rightCharItems = new();
    private readonly Dictionary<int, ToolStripMenuItem> _leftOutfitItems = new();
    private readonly Dictionary<int, ToolStripMenuItem> _rightOutfitItems = new();
    private readonly Dictionary<string, ToolStripMenuItem> _scaleItems = new();
    private readonly Dictionary<string, ToolStripMenuItem> _paceItems = new();

    private const string AutoStartRegKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string AutoStartValueName = "QingyunZongAIPet";

    private static readonly (string Key, string Label)[] CharCatalog =
    {
        ("c1_motong",  "1号 · 痞萌魔童（坏笑小虎牙）"),
        ("c2_maorong", "2号 · 毛绒胖团子（白狐领抱奶瓶）"),
        ("c3_niantu",  "3号 · 软陶粘土丑萌娃（抱木鱼）"),
        ("c4_laozu",   "4号 · 三岁半白金小老祖（背巨剑）"),
        ("c18_baoya",  "18号 · 小龅牙贪吃仓鼠师弟（啃鸡腿）"),
        ("c20_jiwo",   "20号 · 鸡窝头翻白眼炸炉狂（举破勺）"),
    };

    public PetOverlayForm()
    {
        var dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "QingyunPet");
        Directory.CreateDirectory(dir);
        _cfgPath = Path.Combine(dir, "config.json");
        LoadConfig();

        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        Bounds = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1920, 1040);
        BackColor = Color.FromArgb(1, 2, 3);
        TransparencyKey = Color.FromArgb(1, 2, 3);

        _web.Dock = DockStyle.Fill;
        _web.DefaultBackgroundColor = Color.Transparent;
        Controls.Add(_web);

        BuildTrayMenu();
        SystemEvents.DisplaySettingsChanged += OnDisplayChanged;
        Load += async (_, _) => await InitAsync();
        FormClosed += (_, _) =>
        {
            SystemEvents.DisplaySettingsChanged -= OnDisplayChanged;
            _hitTimer.Stop();
            _monitor.Dispose();
            _tray.Visible = false;
        };
    }

    private void OnDisplayChanged(object? sender, EventArgs e)
    {
        BeginInvoke(() =>
        {
            Bounds = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1920, 1040);
            float scale = DeviceDpi / 96f;
            InvokeJs("window.PetEngine && window.PetEngine.onResize", new { w = (int)(Width / scale), h = (int)(Height / scale) });
        });
    }

    protected override CreateParams CreateParams
    {
        get
        {
            var cp = base.CreateParams;
            cp.ExStyle |= WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW;
            return cp;
        }
    }

    private void SetClickThrough(bool passThrough)
    {
        if (_clickThrough == passThrough) return;
        _clickThrough = passThrough;
        int ex = GetWindowLong(Handle, GWL_EXSTYLE);
        ex = passThrough ? (ex | WS_EX_TRANSPARENT) : (ex & ~WS_EX_TRANSPARENT);
        SetWindowLong(Handle, GWL_EXSTYLE, ex);
    }

    private void LoadConfig()
    {
        try
        {
            if (File.Exists(_cfgPath))
                _cfg = JsonSerializer.Deserialize<PetConfig>(File.ReadAllText(_cfgPath)) ?? new PetConfig();
        }
        catch { _cfg = new PetConfig(); }

        var today = DateTime.Now.ToString("yyyy-MM-dd");
        if (_cfg.StatsDay != today)
        {
            _cfg.StatsDay = today;
            _cfg.PillsCount = 0;
            _cfg.BoomsCount = 0;
        }
        _monitor.SeedStats(_cfg.PillsCount, _cfg.BoomsCount);
    }

    private void SaveConfig()
    {
        try { File.WriteAllText(_cfgPath, JsonSerializer.Serialize(_cfg)); } catch { }
    }

    private async Task InitAsync()
    {
        var userData = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "QingyunPetWebView2");
        var env = await CoreWebView2Environment.CreateAsync(null, userData);
        await _web.EnsureCoreWebView2Async(env);
        _web.CoreWebView2.Settings.AreDefaultContextMenusEnabled = false;
        _web.CoreWebView2.WebMessageReceived += OnWebMessage;

        var htmlPath = Path.Combine(AppContext.BaseDirectory, "pet_main.html");
        _web.CoreWebView2.Navigate(new Uri(htmlPath).AbsoluteUri);

        _hitTimer.Tick += (_, _) => UpdateSmartHitTest();
        _hitTimer.Start();

        _monitor.OnEvent += ev => InvokeJs("window.PetEngine && window.PetEngine.onAgyEvent", ev);
        _monitor.OnTasks += tasks => InvokeJs("window.PetEngine && window.PetEngine.onTasks", new { tasks });
        _monitor.OnStats += (p, b) => BeginInvoke(() =>
        {
            _miStats.Text = $"✨ 成丹 {p} 炉 | 💥 炸炉 {b} 次";
            _cfg.StatsDay = DateTime.Now.ToString("yyyy-MM-dd");
            _cfg.PillsCount = p;
            _cfg.BoomsCount = b;
            SaveConfig();
        });
        _monitor.Start();
    }

    private void UpdateSmartHitTest()
    {
        if (_hidden) { SetClickThrough(true); return; }
        var cur = Cursor.Position;
        var local = PointToClient(cur);
        float scale = DeviceDpi / 96f;
        float cssX = local.X / scale;
        float cssY = local.Y / scale;

        _cursorPushTick++;
        float dcx = cssX - _lastPushedCursor.X, dcy = cssY - _lastPushedCursor.Y;
        bool moved = Math.Sqrt(dcx * dcx + dcy * dcy) > 2.5;
        if (_cfg.ChaseCursorOn ? moved : (moved && _cursorPushTick % 4 == 0))
        {
            _lastPushedCursor = new PointF(cssX, cssY);
            InvokeJs("window.PetEngine && window.PetEngine.onGlobalCursor", new { x = (int)cssX, y = (int)cssY });
        }

        if (_cfg.LockOn) { SetClickThrough(true); return; }
        bool inside = _hitBoxes.Any(r => r.Contains(cssX, cssY));
        SetClickThrough(!inside);
    }

    private void OnWebMessage(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        try
        {
            using var doc = JsonDocument.Parse(e.WebMessageAsJson);
            var root = doc.RootElement;
            var cmd = root.TryGetProperty("cmd", out var cp) ? cp.GetString() : "";
            if (cmd == "hitBoxes" && root.TryGetProperty("rects", out var arr) && arr.ValueKind == JsonValueKind.Array)
            {
                var next = new List<RectangleF>();
                foreach (var r in arr.EnumerateArray())
                {
                    float x = (float)r.GetProperty("x").GetDouble();
                    float y = (float)r.GetProperty("y").GetDouble();
                    float w = (float)r.GetProperty("w").GetDouble();
                    float h = (float)r.GetProperty("h").GetDouble();
                    next.Add(new RectangleF(x, y, w, h));
                }
                _hitBoxes = next;
            }
            else if (cmd == "contextMenu")
            {
                _menu.Show(Cursor.Position);
            }
            else if (cmd == "savePos")
            {
                if (root.TryGetProperty("cx", out var cx)) _cfg.Cx = cx.GetDouble();
                if (root.TryGetProperty("cy", out var cy)) _cfg.Cy = cy.GetDouble();
                if (root.TryGetProperty("lx", out var lx)) _cfg.Lx = lx.GetDouble();
                if (root.TryGetProperty("ly", out var ly)) _cfg.Ly = ly.GetDouble();
                if (root.TryGetProperty("rx", out var rx)) _cfg.Rx = rx.GetDouble();
                if (root.TryGetProperty("ry", out var ry)) _cfg.Ry = ry.GetDouble();
                if (root.TryGetProperty("mx", out var mx)) _cfg.Mx = mx.GetDouble();
                if (root.TryGetProperty("my", out var my)) _cfg.My = my.GetDouble();
                SaveConfig();
            }
            else if (cmd == "ready")
            {
                float scale = DeviceDpi / 96f;
                int cssW = (int)(Width / scale), cssH = (int)(Height / scale);
                double cx = _cfg.Cx > 0 ? _cfg.Cx : cssW - 230;
                double cy = _cfg.Cy > 0 ? _cfg.Cy : cssH - 132;
                double lx = _cfg.Lx > 0 ? _cfg.Lx : cx - 64;
                double ly = _cfg.Ly > 0 ? _cfg.Ly : cy;
                double rx = _cfg.Rx > 0 ? _cfg.Rx : cx + 64;
                double ry = _cfg.Ry > 0 ? _cfg.Ry : cy;
                InvokeJs("window.PetEngine && window.PetEngine.initState", new
                {
                    w = cssW, h = cssH, cx, cy, lx, ly, rx, ry, mx = _cfg.Mx, my = _cfg.My,
                    leftChar = _cfg.LeftChar, rightChar = _cfg.RightChar,
                    leftOutfit = _cfg.LeftOutfit, rightOutfit = _cfg.RightOutfit,
                    scaleMode = _cfg.ScaleMode, pace = _cfg.PaceMode,
                    roam = _cfg.RoamOn, chase = _cfg.ChaseCursorOn, sound = _cfg.SoundOn
                });
            }
        }
        catch { }
    }

    private void InvokeJs(string fn, object payload)
    {
        if (_web.CoreWebView2 == null) return;
        var json = JsonSerializer.Serialize(payload);
        BeginInvoke(() => { try { _web.CoreWebView2.ExecuteScriptAsync($"{fn}({json});"); } catch { } });
    }

    private static bool IsAutoStartEnabled()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(AutoStartRegKey, false);
            return key?.GetValue(AutoStartValueName) != null;
        }
        catch { return false; }
    }

    private static void SetAutoStart(bool enabled)
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(AutoStartRegKey, true);
            if (key == null) return;
            if (enabled)
            {
                var exe = Environment.ProcessPath;
                if (!string.IsNullOrEmpty(exe)) key.SetValue(AutoStartValueName, $"\"{exe}\"");
            }
            else
            {
                key.DeleteValue(AutoStartValueName, false);
            }
        }
        catch { }
    }

    private void SyncMenuChecks()
    {
        foreach (var kv in _leftCharItems) kv.Value.Checked = kv.Key == _cfg.LeftChar;
        foreach (var kv in _rightCharItems) kv.Value.Checked = kv.Key == _cfg.RightChar;
        foreach (var kv in _leftOutfitItems) kv.Value.Checked = kv.Key == _cfg.LeftOutfit;
        foreach (var kv in _rightOutfitItems) kv.Value.Checked = kv.Key == _cfg.RightOutfit;
        foreach (var kv in _scaleItems) kv.Value.Checked = kv.Key == _cfg.ScaleMode;
        foreach (var kv in _paceItems) kv.Value.Checked = kv.Key == _cfg.PaceMode;
    }

    private void BuildTrayMenu()
    {
        _menu.Items.Add(_miStats);
        _menu.Items.Add(new ToolStripMenuItem("🌐 全模型通用桥已开启 (127.0.0.1:27182)") { Enabled = false });
        _menu.Items.Add(new ToolStripSeparator());
        _menu.Items.Add("✨ 演示：小丹炉炼丹 → 金光飞入大丹炉", null, (_, _) => InvokeJs("window.PetEngine && window.PetEngine.demoFlyingPill", new { }));
        _menu.Items.Add("📌 摆位模式：临时显示小丹炉", null, (_, _) => InvokeJs("window.PetEngine && window.PetEngine.pinMiniForPlacement", new { }));
        _menu.Items.Add("🎲 随机换一组新搭档（6 娃任搭）", null, (_, _) =>
        {
            var rng = Random.Shared;
            var shuffled = CharCatalog.OrderBy(_ => rng.Next()).ToArray();
            _cfg.LeftChar = shuffled[0].Key;
            _cfg.RightChar = shuffled[1].Key;
            _cfg.LeftOutfit = rng.Next(0, 3);
            _cfg.RightOutfit = rng.Next(0, 3);
            SaveConfig();
            SyncMenuChecks();
            PushActors();
        });
        _menu.Items.Add(new ToolStripSeparator());

        var lSub = new ToolStripMenuItem("👈 换左边角色（6 选 1）");
        var rSub = new ToolStripMenuItem("👉 换右边角色（6 选 1）");
        foreach (var (k, lbl) in CharCatalog)
        {
            var li = new ToolStripMenuItem(lbl);
            li.Click += (_, _) => { _cfg.LeftChar = k; SaveConfig(); SyncMenuChecks(); PushActors(); };
            lSub.DropDownItems.Add(li);
            _leftCharItems[k] = li;

            var ri = new ToolStripMenuItem(lbl);
            ri.Click += (_, _) => { _cfg.RightChar = k; SaveConfig(); SyncMenuChecks(); PushActors(); };
            rSub.DropDownItems.Add(ri);
            _rightCharItems[k] = ri;
        }
        _menu.Items.Add(lSub);
        _menu.Items.Add(rSub);

        var loSub = new ToolStripMenuItem("👘 左娃换衣服（3 套）");
        var roSub = new ToolStripMenuItem("👗 右娃换衣服（3 套）");
        string[] outfits = { "① 经典原版法袍", "② 仙门限定异色袍", "③ 暗夜/鎏金尊享袍" };
        for (int i = 0; i < 3; i++)
        {
            int idx = i;
            var loi = new ToolStripMenuItem(outfits[i]);
            loi.Click += (_, _) => { _cfg.LeftOutfit = idx; SaveConfig(); SyncMenuChecks(); PushActors(); };
            loSub.DropDownItems.Add(loi);
            _leftOutfitItems[idx] = loi;

            var roi = new ToolStripMenuItem(outfits[i]);
            roi.Click += (_, _) => { _cfg.RightOutfit = idx; SaveConfig(); SyncMenuChecks(); PushActors(); };
            roSub.DropDownItems.Add(roi);
            _rightOutfitItems[idx] = roi;
        }
        _menu.Items.Add(loSub);
        _menu.Items.Add(roSub);

        var scSub = new ToolStripMenuItem("📏 调整萌娃与丹炉大小");
        foreach (var (k, lbl) in new[] { ("large", "🖐 大号清晰（默认）"), ("medium", "👌 标准体型"), ("small", "🤏 精致小巧") })
        {
            var sci = new ToolStripMenuItem(lbl);
            sci.Click += (_, _) => { _cfg.ScaleMode = k; SaveConfig(); SyncMenuChecks(); InvokeJs("window.PetEngine && window.PetEngine.setScale", new { mode = k }); };
            scSub.DropDownItems.Add(sci);
            _scaleItems[k] = sci;
        }
        _menu.Items.Add(scSub);

        var pSub = new ToolStripMenuItem("⏱️ 动作频率模式（2 档）");
        foreach (var (k, lbl) in new[] { ("focus", "🧘 专注办公模式（默认 · 低打扰）"), ("lively", "🎬 活泼展示模式（拍视频用）") })
        {
            var pi = new ToolStripMenuItem(lbl);
            pi.Click += (_, _) => { _cfg.PaceMode = k; SaveConfig(); SyncMenuChecks(); InvokeJs("window.PetEngine && window.PetEngine.setPace", new { mode = k }); };
            pSub.DropDownItems.Add(pi);
            _paceItems[k] = pi;
        }
        _menu.Items.Add(pSub);

        _menu.Items.Add(new ToolStripSeparator());
        var skitSub = new ToolStripMenuItem("🎬 点播全部 18 套动作剧场");
        (string Key, string Label)[] skits =
        {
            ("thunder",     "⚡ 1. 迷你渡劫劈雷"),
            ("talismans",   "🧧 2. 掐诀撒黄符加持"),
            ("drink_milk",  "🍼 3. 坐地吨吨喝灵奶回血"),
            ("bossy",       "👑 4. 三岁半掌门背手放狠话"),
            ("hotpot",      "🍲 5. 丹炉偷偷涮火锅"),
            ("radish",      "💨 6. 施法翻车变大白萝卜"),
            ("dragon_ride", "🐉 7. 骑迷你胖小龙巡逻"),
            ("mirror",      "🪞 8. 掏小铜镜臭美晃脑袋"),
            ("cheer_flag",  "🚩 9. 举小红旗呐喊加油"),
            ("umbrella",    "☔ 10. 打雷撑油纸伞挡雷"),
            ("sword_duo",   "⚔️ 双娃 3D 御剑兜风"),
            ("woodfish",    "🥁 敲木鱼（功德+1 / Bug-1）"),
            ("edge_peek",   "👀 扒屏幕边沿「探头杀」"),
            ("train_walk",  "🚂 排小火车全屏巡山"),
            ("find_loot",   "🎁 溜达开盲盒捡灵石"),
            ("sect_party",  "🎉 三连成丹 · 宗门蹦迪狂欢"),
            ("water_break", "💧 久坐喝水护肝提醒"),
            ("night_lantern","🏮 深夜提灯笼催睡彩蛋"),
            ("boom",        "💥 炸炉双人焦黑甩锅"),
        };
        foreach (var (skKey, skLbl) in skits)
        {
            skitSub.DropDownItems.Add(skLbl, null, (_, _) => InvokeJs("window.PetEngine && window.PetEngine.playSkit", new { skit = skKey }));
        }
        _menu.Items.Add(skitSub);

        _menu.Items.Add(new ToolStripSeparator());
        var roamItem = new ToolStripMenuItem("🚶 全屏自由溜达巡山") { CheckOnClick = true, Checked = _cfg.RoamOn };
        roamItem.Click += (_, _) => { _cfg.RoamOn = roamItem.Checked; SaveConfig(); InvokeJs("window.PetEngine && window.PetEngine.setRoam", new { on = _cfg.RoamOn }); };
        _menu.Items.Add(roamItem);

        var chaseItem = new ToolStripMenuItem("🖱️ 开启追鼠标急刹车") { CheckOnClick = true, Checked = _cfg.ChaseCursorOn };
        chaseItem.Click += (_, _) => { _cfg.ChaseCursorOn = chaseItem.Checked; SaveConfig(); InvokeJs("window.PetEngine && window.PetEngine.setChaseCursor", new { on = _cfg.ChaseCursorOn }); };
        _menu.Items.Add(chaseItem);

        var lockItem = new ToolStripMenuItem("锁定防误触（100% 鼠标穿透）") { CheckOnClick = true, Checked = _cfg.LockOn };
        lockItem.Click += (_, _) => { _cfg.LockOn = lockItem.Checked; SaveConfig(); if (_cfg.LockOn) SetClickThrough(true); };
        _menu.Items.Add(lockItem);

        var sndItem = new ToolStripMenuItem("开启软萌音效") { CheckOnClick = true, Checked = _cfg.SoundOn };
        sndItem.Click += (_, _) => { _cfg.SoundOn = sndItem.Checked; SaveConfig(); InvokeJs("window.PetEngine && window.PetEngine.setSound", new { on = _cfg.SoundOn }); };
        _menu.Items.Add(sndItem);

        var autoItem = new ToolStripMenuItem("🚀 开机自动启动") { CheckOnClick = true, Checked = IsAutoStartEnabled() };
        autoItem.Click += (_, _) => SetAutoStart(autoItem.Checked);
        _menu.Items.Add(autoItem);

        var hideItem = new ToolStripMenuItem("暂时隐身") { CheckOnClick = true };
        hideItem.Click += (_, _) =>
        {
            _hidden = hideItem.Checked;
            InvokeJs("window.PetEngine && window.PetEngine.setPaused", new { paused = _hidden });
            Visible = !_hidden;
        };
        _menu.Items.Add(hideItem);

        _menu.Items.Add("重置全部默认位置", null, (_, _) =>
        {
            float scale = DeviceDpi / 96f;
            int cssW = (int)(Width / scale), cssH = (int)(Height / scale);
            _cfg.Cx = cssW - 230; _cfg.Cy = cssH - 132;
            _cfg.Lx = _cfg.Cx - 64; _cfg.Ly = _cfg.Cy;
            _cfg.Rx = _cfg.Cx + 64; _cfg.Ry = _cfg.Cy;
            _cfg.Mx = 280; _cfg.My = 360;
            SaveConfig();
            InvokeJs("window.PetEngine && window.PetEngine.resetPos", new
            {
                cx = _cfg.Cx, cy = _cfg.Cy, lx = _cfg.Lx, ly = _cfg.Ly,
                rx = _cfg.Rx, ry = _cfg.Ry, mx = _cfg.Mx, my = _cfg.My
            });
        });

        _menu.Items.Add(new ToolStripSeparator());
        _menu.Items.Add("退出青云宗萌娃", null, (_, _) => Close());

        SyncMenuChecks();

        _tray.Icon = SystemIcons.Application;
        _tray.Text = "青云宗 AI 修仙桌宠";
        _tray.ContextMenuStrip = _menu;
        _tray.Visible = true;
    }

    private void PushActors()
    {
        InvokeJs("window.PetEngine && window.PetEngine.setActors", new
        {
            leftChar = _cfg.LeftChar, rightChar = _cfg.RightChar,
            leftOutfit = _cfg.LeftOutfit, rightOutfit = _cfg.RightOutfit
        });
    }
}

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        using var mutex = new Mutex(true, "Global\\QingyunZongPetSingleInstance", out bool createdNew);
        if (!createdNew) return;
        ApplicationConfiguration.Initialize();
        Application.Run(new PetOverlayForm());
    }
}
