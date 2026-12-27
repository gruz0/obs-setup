# Draws the on-screen status badges. status_badges.lua starts it and writes the
# state file: the token, one "colour|TEXT" line per badge, then "end". Lines
# starting with "+" go in a second, smaller row.
# It closes with OBS.
# CentreX and Top: centred on the 2560 wide terminal and browser, below the
# browser's tabs and address bar.
param([int]$ObsPid, [string]$StateFile, [string]$Token, [int]$CentreX = 1280, [int]$Top = 100)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

// Stays on top, lets clicks through and never takes the keyboard focus.
public class BadgeRow : Form {
    const int Padding_ = 9, Gap = 4, Tall = 30;
    const int Border = 2, Frame = Border + 4;   // light edge, then dark margin
    const int KeyPadding = 7, KeyTall = 22;
    readonly Font font = new Font("Segoe UI", 12, FontStyle.Bold);
    readonly Font small = new Font("Segoe UI", 10, FontStyle.Regular);
    string[] texts = new string[0], keys = new string[0];
    Color[] colours = new Color[0], keyColours = new Color[0], keyTexts = new Color[0];
    Rectangle[] boxes = new Rectangle[0], keyBoxes = new Rectangle[0];

    [StructLayout(LayoutKind.Sequential)] struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint command);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int tall, uint flags);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attribute, out int value, int size);

    // Puts the panel back in front. Returns what had hidden it, or "".
    public string Restore() {
        RECT me, other;
        GetWindowRect(Handle, out me);
        StringBuilder cause = new StringBuilder(IsWindowVisible(Handle) ? "" : "(hidden) ");
        for (IntPtr h = GetWindow(Handle, 3); h != IntPtr.Zero; h = GetWindow(h, 3)) {   // 3: the one above
            int cloaked;
            DwmGetWindowAttribute(h, 14, out cloaked, 4);
            if (!IsWindowVisible(h) || cloaked != 0) continue;
            GetWindowRect(h, out other);
            if (other.Right <= me.Left || other.Left >= me.Right || other.Bottom <= me.Top || other.Top >= me.Bottom) continue;
            StringBuilder name = new StringBuilder(80);
            GetClassName(h, name, 80);
            cause.Append(name).Append(' ');
        }
        // -1: topmost. Keep size and place, take no focus, show.
        SetWindowPos(Handle, new IntPtr(-1), 0, 0, 0, 0, 0x53);
        return cause.ToString().Trim();
    }

    public BadgeRow() {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        DoubleBuffered = true;
        Opacity = 0.92;
    }
    static Rectangle[] Arrange(string[] row, Font f, int padding, int y, int tall, out int width) {
        Rectangle[] result = new Rectangle[row.Length];
        int x = 0;
        for (int i = 0; i < row.Length; i++) {
            int w = TextRenderer.MeasureText(row[i], f).Width + 2 * padding;
            result[i] = new Rectangle(x, y, w, tall);
            x += w + Gap;
        }
        width = Math.Max(0, x - Gap);
        return result;
    }
    public void SetBadges(string[] newTexts, Color[] newColours, string[] newKeys,
                          Color[] newKeyColours, Color[] newKeyTexts, int centreX, int top) {
        texts = newTexts;
        colours = newColours;
        keys = newKeys;
        keyColours = newKeyColours;
        keyTexts = newKeyTexts;
        int first, second;
        boxes = Arrange(texts, font, Padding_, Frame, Tall, out first);
        keyBoxes = Arrange(keys, small, KeyPadding, Frame + Tall + Gap, KeyTall, out second);
        int inner = Math.Max(first, second);
        for (int i = 0; i < boxes.Length; i++) boxes[i].Offset(Frame + (inner - first) / 2, 0);
        for (int i = 0; i < keyBoxes.Length; i++) keyBoxes[i].Offset(Frame + (inner - second) / 2, 0);
        int total = inner + 2 * Frame;
        int height = Tall + (keys.Length > 0 ? Gap + KeyTall : 0) + 2 * Frame;
        Bounds = new Rectangle(centreX - total / 2, top, total, height);
        Invalidate();
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams {
        get {
            CreateParams p = base.CreateParams;
            // topmost, click-through, tool window, layered, no activation
            p.ExStyle |= 0x8 | 0x20 | 0x80 | 0x80000 | 0x08000000;
            return p;
        }
    }
    protected override void OnPaint(PaintEventArgs e) {
        // A panel that stands out on a black terminal and on a white page alike.
        e.Graphics.Clear(Color.FromArgb(72, 72, 86));
        using (Pen edge = new Pen(Color.FromArgb(215, 215, 228), Border))
            e.Graphics.DrawRectangle(edge, Border / 2, Border / 2, Width - Border, Height - Border);
        for (int i = 0; i < boxes.Length; i++) {
            using (Brush brush = new SolidBrush(colours[i])) e.Graphics.FillRectangle(brush, boxes[i]);
            TextRenderer.DrawText(e.Graphics, texts[i], font, boxes[i], Color.White,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }
        for (int i = 0; i < keyBoxes.Length; i++) {
            using (Brush brush = new SolidBrush(keyColours[i])) e.Graphics.FillRectangle(brush, keyBoxes[i]);
            TextRenderer.DrawText(e.Graphics, keys[i], small, keyBoxes[i], keyTexts[i],
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
        }
    }
}
'@

$obs = Get-Process -Id $ObsPid -ErrorAction SilentlyContinue
if (-not $obs) { exit }

$colours = @{
    red   = [System.Drawing.Color]::FromArgb(211, 47, 47)
    amber = [System.Drawing.Color]::FromArgb(191, 110, 0)
    blue  = [System.Drawing.Color]::FromArgb(25, 90, 160)
    green = [System.Drawing.Color]::FromArgb(40, 125, 60)
    grey  = [System.Drawing.Color]::FromArgb(85, 85, 85)
    dark  = [System.Drawing.Color]::FromArgb(45, 45, 52)
    # Second row: the panel colour, a quieter grey for text, and the current scene lit.
    label = [System.Drawing.Color]::FromArgb(72, 72, 86)
    dim   = [System.Drawing.Color]::FromArgb(58, 58, 70)
    lit   = [System.Drawing.Color]::FromArgb(232, 232, 242)
    panic = [System.Drawing.Color]::FromArgb(128, 36, 42)
}
$ink = @{
    label = [System.Drawing.Color]::FromArgb(185, 185, 200)
    dim   = [System.Drawing.Color]::FromArgb(215, 215, 228)
    lit   = [System.Drawing.Color]::FromArgb(25, 25, 32)
    amber = [System.Drawing.Color]::White
    panic = [System.Drawing.Color]::FromArgb(255, 222, 222)
}
$row = New-Object BadgeRow
$row.Text = "OBS status badges"
$script:shown = ""
$script:ticks = 0
$script:cause = ""
$log = [IO.Path]::ChangeExtension($StateFile, "log")

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 200
$timer.add_Tick({
    if ($obs.HasExited) { [System.Windows.Forms.Application]::ExitThread(); return }
    # The file may be half written; try again on the next tick.
    try { $lines = @([IO.File]::ReadAllLines($StateFile)) } catch { return }
    if ($lines.Count -lt 2 -or $lines[-1] -ne "end") { return }
    if ($lines[0] -ne $Token) { [System.Windows.Forms.Application]::ExitThread(); return }

    # Once a second: something can end up in front of the panel, or hide it.
    $script:ticks++
    if ($script:ticks % 5 -eq 0 -and $script:shown) {
        $cause = $row.Restore()
        if ($cause -and $cause -ne $script:cause) {
            Add-Content $log "$(Get-Date -Format s) put back in front of: $cause"
        }
        $script:cause = $cause
    }

    $badges = @($lines | Where-Object { $_ -like "*|*" })
    $text = $badges -join "`n"
    if ($text -eq $script:shown) { return }
    $script:shown = $text
    if ($badges.Count -eq 0) { $row.Hide(); return }

    $first = @($badges | Where-Object { $_ -notlike "+*" })
    $keys = @($badges | Where-Object { $_ -like "+*" } | ForEach-Object { $_.Substring(1) })
    $row.SetBadges([string[]]@($first | ForEach-Object { $_.Split("|", 2)[1] }),
                   [System.Drawing.Color[]]@($first | ForEach-Object { $colours[$_.Split("|")[0]] }),
                   [string[]]@($keys | ForEach-Object { $_.Split("|", 2)[1] }),
                   [System.Drawing.Color[]]@($keys | ForEach-Object { $colours[$_.Split("|")[0]] }),
                   [System.Drawing.Color[]]@($keys | ForEach-Object { $ink[$_.Split("|")[0]] }),
                   $CentreX, $Top)
    if (-not $row.Visible) { $row.Show() }
})
$timer.Start()
[System.Windows.Forms.Application]::Run()
