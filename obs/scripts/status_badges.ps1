# Draws the on-screen status badges. status_badges.lua starts it and writes the
# state file: the token, one "colour|TEXT" line per badge, then "end". Lines
# starting with "+" go in a second, smaller row.
# A line "@mic|on, off or ignore|device id|talking level in dB" turns on the level
# meter and the mic warnings. The level is read from Windows, so it is the mic
# before OBS's filters and it moves while OBS has the mic muted.
# A line "@cam|x|y|width|height" draws a dashed box there: what the camera covers.
# A line "@quiet|seconds" means a stream is going out: after that long without a word
# that viewers hear, the panel reminds me to talk.
# With a line "@keys|hold" the second row shows only while Ctrl+Alt is held.
# A line "@frame|red" or "@frame|amber" colours the panel's edge.
# A line "@place|left" or "@place|right" puts the panel against that edge of the captured
# window instead of centred on it.
# A line "@vertical" stacks everything in one column, as wide as the mic badge, with the
# text against its left side.
# A line "@count|end|muted|beeps" is the Starting page's clock: when it runs out, as a
# GetTickCount value. Its last ten seconds show large in the middle of the screen.
# A line "@fact|code, talk or page|camera on top (0 or 1)|fact or open|words" shows that card
# where viewers see it (overlays/fact.html), for me to read.
# It closes with OBS.
# CentreX and Top: centred on the 2560 wide terminal and browser, below the browser's
# address bar and a page's title: in Say42, the gap between the title and the first card.
param([int]$ObsPid, [string]$StateFile, [string]$Token, [int]$CentreX = 1280, [int]$Top = 155)

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @'
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class DeviceEnumerator {}
[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator {
    [PreserveSig] int EnumAudioEndpoints(int flow, int states, out IntPtr devices);
    [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice device);
    [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IMMDevice device);
}
[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice {
    [PreserveSig] int Activate(ref Guid iid, int context, IntPtr options, [MarshalAs(UnmanagedType.IUnknown)] out object o);
}
[ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioMeterInformation {
    [PreserveSig] int GetPeakValue(out float peak);
}

// The peak level of a capture device, 0 to 1, or -1 when it is not there.
public class MicMeter {
    IAudioMeterInformation meter;
    string opened;
    int wait;
    public float Read(string id) {
        float peak;
        if (meter != null && id == opened) {
            if (meter.GetPeakValue(out peak) == 0) return peak;
            meter = null;   // unplugged, or replaced
        }
        if (id == opened && wait-- > 0) return -1;   // look again every 2 s
        opened = id;
        wait = 40;
        meter = Open(id);
        return meter != null && meter.GetPeakValue(out peak) == 0 ? peak : -1;
    }
    static IAudioMeterInformation Open(string id) {
        try {
            IMMDeviceEnumerator all = (IMMDeviceEnumerator)new DeviceEnumerator();
            IMMDevice device;
            int found = id == "default" ? all.GetDefaultAudioEndpoint(1, 0, out device) : all.GetDevice(id, out device);   // 1: capture
            if (found != 0) return null;
            Guid iid = typeof(IAudioMeterInformation).GUID;
            object o;
            return device.Activate(ref iid, 23, IntPtr.Zero, out o) == 0 ? (IAudioMeterInformation)o : null;
        } catch (COMException) { return null; }
    }
}

// Decides what is wrong with the mic, from a level every 50 ms.
public class MicWatch {
    const int Window = 20, Needed = 8;          // talking: 0.4 s of the last second
    const long Grace = 1500, Hold = 3000;       // finishing a sentence as you mute; how long the warning stays
    const long Dead = 5000, Gone = 2000;
    readonly bool[] loud = new bool[Window];
    int at;
    string state = "";
    long changed, talked = -1, silentSince = -1, missingSince = -1;
    public bool Talking { get; private set; }

    public string Update(float peak, string newState, double thresholdDb, long ms) {
        if (newState != state) {
            state = newState;
            changed = ms;
            talked = -1;
            Array.Clear(loud, 0, Window);
        }
        if (peak < 0) { if (missingSince < 0) missingSince = ms; } else missingSince = -1;
        // Dead: below -60 dB, far under any mic's hiss.
        if (peak >= 0 && peak < 0.001f) { if (silentSince < 0) silentSince = ms; } else silentSince = -1;
        // Muted, what comes just after the click does not count.
        loud[at] = peak > 0 && 20 * Math.Log10(peak) >= thresholdDb && (state == "on" || ms - changed >= Grace);
        at = (at + 1) % Window;
        int count = 0;
        foreach (bool b in loud) if (b) count++;
        Talking = count >= Needed;
        if (Talking) talked = ms;
        if (state != "on" && state != "off") return "";
        if (missingSince >= 0 && ms - missingSince >= Gone) return "THE MIC IS NOT CONNECTED";
        if (state == "on")
            return silentSince >= 0 && ms - silentSince >= Dead ? "MIC IS ON BUT SENDS NOTHING" : "";
        return talked >= 0 && ms - talked < Hold ? "YOU'RE TALKING, BUT THE MIC IS OFF   Ctrl+Alt+M" : "";
    }
}

// Reminds me to talk after a long quiet while a stream goes out. Words said with the mic
// off do not count, as viewers do not hear them.
public class SilenceWatch {
    long since = -1;
    // after: seconds, 0 when there is nothing to remind about.
    public string Update(bool heard, bool micOff, int after, long ms) {
        if (after <= 0) { since = -1; return ""; }
        if (since < 0 || heard) since = ms;
        long quiet = (ms - since) / 1000;
        if (quiet < after) return "";
        string so = "QUIET FOR " + (quiet < 60 ? quiet + " S" : quiet / 60 + " MIN");
        return so + (micOff ? " AND THE MIC IS OFF   Ctrl+Alt+M" : ". SAY WHAT YOU'RE DOING");
    }
}

// Whether the shortcuts show: from a short hold of Ctrl+Alt until just after letting go.
public class KeyReveal {
    // AltGr is Ctrl+Alt to Windows, so typing with it must not open them.
    const long Hold = 250, Linger = 1200;
    long down = -1, until = -1;
    public bool Update(bool held, long ms) {
        if (!held) down = -1;
        else if (down < 0) down = ms;
        if (held && ms - down >= Hold) until = ms + Linger;
        return ms < until;
    }
}

// A dashed box on screen where the camera covers the window in the video. Only a
// 1 px line is drawn, so the text there stays readable, and clicks pass through it.
public class CameraOutline : Form {
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int tall, uint flags);
    public CameraOutline() {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        DoubleBuffered = true;
        BackColor = TransparencyKey = Color.Magenta;   // this colour is see-through
        Opacity = 0.85;
    }
    public void Place(int x, int y, int w, int tall) {
        Rectangle to = new Rectangle(x, y, w, tall);
        if (Bounds != to) {
            Bounds = to;
            Invalidate();
        }
        if (!Visible) Show();
    }
    public void Restore() { SetWindowPos(Handle, new IntPtr(-1), 0, 0, 0, 0, 0x53); }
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
        // Amber dashes on a dark line, to show on a black terminal and a white page.
        Rectangle box = new Rectangle(0, 0, Width - 1, Height - 1);
        using (Pen under = new Pen(Color.FromArgb(25, 26, 24))) e.Graphics.DrawRectangle(under, box);
        using (Pen dashes = new Pen(Color.FromArgb(228, 172, 92))) {
            dashes.DashPattern = new float[] { 8, 6 };
            e.Graphics.DrawRectangle(dashes, box);
        }
    }
}

// The last ten seconds of the Starting page, large in the middle of the screen, then
// what to do. Scenes do not capture it, and clicks pass through.
public class StartCountdown : Form {
    readonly Font huge = new Font("Segoe UI", 150, FontStyle.Bold);
    readonly Font head = new Font("Segoe UI", 54, FontStyle.Bold);
    readonly Font line = new Font("Segoe UI", 24, FontStyle.Regular);
    readonly System.Media.SoundPlayer first = Tone(880, 250), last = Tone(1175, 120);
    readonly Timer sampler = new Timer();
    readonly int centreX, centreY;
    long end = -1;
    int stage = -1;
    bool muted, beeps;

    public StartCountdown(int x, int y) {
        centreX = x;
        centreY = y;
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        DoubleBuffered = true;
        Opacity = 0.93;
        sampler.Interval = 50;
        sampler.Tick += delegate { Sample(); };
        sampler.Start();
    }
    // end below 0: no countdown.
    public void Set(long endTick, bool micMuted, bool sound) {
        beeps = sound;
        end = endTick;
        if (micMuted != muted) {
            muted = micMuted;
            Invalidate();
        }
    }
    // -1: nothing yet. 10 to 1: seconds left. 0: time.
    public static int Stage(long left) {
        if (left > 10000) return -1;
        return left <= 0 ? 0 : (int)((left + 999) / 1000);
    }
    void Sample() {
        int now = end < 0 ? -1 : Stage(end - unchecked((uint)Environment.TickCount));
        if (now == stage) return;
        stage = now;
        if (stage < 0) { Hide(); return; }
        int w = stage > 0 ? 340 : 1040, tall = stage > 0 ? 300 : 250;
        Bounds = new Rectangle(centreX - w / 2, centreY - tall / 2, w, tall);
        Invalidate();
        if (!Visible) Show();
        if (beeps && stage == 10) first.Play();
        if (beeps && stage >= 1 && stage <= 3) last.Play();
    }
    // A short sine beep, faded at both ends so it does not click.
    static System.Media.SoundPlayer Tone(int hertz, int ms) {
        const int Rate = 44100;
        int samples = Rate * ms / 1000, fade = Rate / 100;
        System.IO.MemoryStream wave = new System.IO.MemoryStream();
        System.IO.BinaryWriter w = new System.IO.BinaryWriter(wave);
        w.Write(Encoding.ASCII.GetBytes("RIFF")); w.Write(36 + 2 * samples);
        w.Write(Encoding.ASCII.GetBytes("WAVEfmt ")); w.Write(16); w.Write((short)1); w.Write((short)1);
        w.Write(Rate); w.Write(2 * Rate); w.Write((short)2); w.Write((short)16);
        w.Write(Encoding.ASCII.GetBytes("data")); w.Write(2 * samples);
        for (int i = 0; i < samples; i++) {
            double volume = 0.25 * Math.Min(1.0, Math.Min(i, samples - 1 - i) / (double)fade);
            w.Write((short)(32767 * volume * Math.Sin(2 * Math.PI * hertz * i / Rate)));
        }
        wave.Position = 0;
        System.Media.SoundPlayer player = new System.Media.SoundPlayer(wave);
        player.Load();
        return player;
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
        Color amber = Color.FromArgb(228, 172, 92), cream = Color.FromArgb(248, 237, 213);
        e.Graphics.Clear(Color.FromArgb(25, 26, 24));
        using (Pen edge = new Pen(amber, 6)) e.Graphics.DrawRectangle(edge, 3, 3, Width - 6, Height - 6);
        TextFormatFlags centred = TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter;
        if (stage > 0) {
            TextRenderer.DrawText(e.Graphics, stage.ToString(), huge, ClientRectangle, cream, centred);
        } else {
            TextRenderer.DrawText(e.Graphics, "SWITCH TO TALK", head, new Rectangle(0, 24, Width, 130), amber, centred);
            string keys = muted ? "Ctrl+Alt+2, then Ctrl+Alt+M" : "Ctrl+Alt+2";
            TextRenderer.DrawText(e.Graphics, keys, line, new Rectangle(0, 150, Width, 70), cream, centred);
        }
    }
}

// The fun fact as viewers have it: the same place and look as overlays/fact.html, so a
// change to one belongs in the other. Scenes do not capture it, and clicks pass through.
public class FactCard : Form {
    const int Side = 34, Above = 26, Below = 30, Shield = 52, Under = 18, Line = 57;
    readonly Font words = new Font("Segoe UI Semibold", 44, GraphicsUnit.Pixel);
    readonly Font shield = new Font("Verdana", 30, GraphicsUnit.Pixel);
    string shown = "";
    string[] lines = new string[0];
    string[] labels = new string[0];
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int tall, uint flags);

    public FactCard() {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        DoubleBuffered = true;
        BackColor = Color.FromArgb(25, 26, 24);
    }
    static int Wide(string text, Font font) {
        return TextRenderer.MeasureText(text, font, Size.Empty, TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix).Width;
    }
    public void Set(string place, bool cameraOnTop, string kind, string text) {
        string next = place + cameraOnTop + kind + text;
        if (next == shown && Visible) return;
        shown = next;
        int widest = (place == "talk" ? 1018 : place == "page" ? 700 : 760) - 2 * Side;
        System.Collections.Generic.List<string> wrapped = new System.Collections.Generic.List<string>();
        string line = "";
        foreach (string word in text.Split(' ')) {
            string longer = line == "" ? word : line + " " + word;
            if (line != "" && Wide(longer, words) > widest) { wrapped.Add(line); line = word; }
            else line = longer;
        }
        wrapped.Add(line);
        lines = wrapped.ToArray();
        labels = kind == "open" ? new string[] { "open to", "founding roles" } : new string[] { "fun fact", "about me" };
        int inner = Wide(labels[0], shield) + Wide(labels[1], shield) + 64;
        foreach (string l in lines) inner = Math.Max(inner, Wide(l, words));
        int w = inner + 2 * Side, tall = Above + Shield + Under + lines.Length * Line + Below;
        int x = place == "talk" ? 152 : place == "page" ? 2432 - w : 2000 - w;
        int y = place == "talk" ? 1237 - tall : place == "page" ? 300 : cameraOnTop ? 57 : 893;
        Bounds = new Rectangle(x, y, w, tall);
        Invalidate();
        if (!Visible) Show();
    }
    public void Restore() { SetWindowPos(Handle, new IntPtr(-1), 0, 0, 0, 0, 0x53); }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams {
        get {
            CreateParams p = base.CreateParams;
            // topmost, click-through, tool window, layered, no activation
            p.ExStyle |= 0x8 | 0x20 | 0x80 | 0x80000 | 0x08000000;
            return p;
        }
    }
    protected override void OnHandleCreated(EventArgs e) {
        base.OnHandleCreated(e);
        Opacity = 0.98;   // a layered window shows nothing until its opacity is set
    }
    protected override void OnPaint(PaintEventArgs e) {
        Color cream = Color.FromArgb(248, 237, 213), ink = Color.FromArgb(25, 26, 24);
        using (Pen edge = new Pen(Color.FromArgb(74, 74, 64), 2)) e.Graphics.DrawRectangle(edge, 1, 1, Width - 2, Height - 2);
        TextFormatFlags flags = TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix;
        int x = Side;
        foreach (string label in labels) {
            bool first = label == labels[0];
            Rectangle box = new Rectangle(x, Above, Wide(label, shield) + 32, Shield);
            using (Brush brush = new SolidBrush(first ? Color.FromArgb(52, 53, 47) : Color.FromArgb(228, 172, 92)))
                e.Graphics.FillRectangle(brush, box);
            TextRenderer.DrawText(e.Graphics, label, shield, box, first ? cream : ink,
                flags | TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
            x = box.Right;
        }
        for (int i = 0; i < lines.Length; i++)
            TextRenderer.DrawText(e.Graphics, lines[i], words, new Point(Side, Above + Shield + Under + i * Line), cream, flags);
    }
}

// Stays on top, lets clicks through and never takes the keyboard focus.
public class BadgeRow : Form {
    const int Bars = 10, BarWide = 4, BarGap = 2, MeterWide = Bars * (BarWide + BarGap) - BarGap;
    const int WarnTall = 40;
    readonly Font big = new Font("Segoe UI", 15, FontStyle.Bold);
    readonly MicMeter meter = new MicMeter();
    readonly MicWatch watch = new MicWatch();
    readonly SilenceWatch silence = new SilenceWatch();
    int quietAfter;
    readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
    readonly Timer sampler = new Timer();
    string micState = "", micId = "", warning = "";
    double threshold = -20;
    int mic = -1, shownBars, middle, high;
    Rectangle warnBox;
    readonly KeyReveal reveal = new KeyReveal();
    bool holdKeys, revealed;
    string frame = "", place = "";
    bool vertical;
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);

    const int Padding_ = 9, Gap = 4, Tall = 30;
    const int Edge = 24;                        // from the side, when not centred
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
        sampler.Interval = 50;
        sampler.Tick += delegate { Sample(); };
        sampler.Start();
    }
    public void SetMic(string state, string id, double thresholdDb) {
        micState = state;
        micId = id;
        threshold = thresholdDb;
    }
    public void SetQuiet(int seconds) { quietAfter = seconds; }
    // From -36 dB: a mic hisses at about -29, which should look nearly empty.
    public void SetHold(bool hold) {
        if (hold == holdKeys) return;
        holdKeys = hold;
        Arrange();
    }
    public void SetPlace(string side) {
        if (side == place) return;
        place = side;
        Arrange();
    }
    public void SetVertical(bool upright) {
        if (upright == vertical) return;
        vertical = upright;
        Arrange();
    }
    public void SetFrame(string colour) {
        if (colour == frame) return;
        frame = colour;
        Invalidate();
    }
    int BarsFor(double db) {
        return Math.Max(0, Math.Min(Bars, (int)Math.Ceiling((db + 36) / 3.6)));
    }
    void Sample() {
        float peak = micState == "" ? -1 : meter.Read(micId);
        string next = micState == "" ? "" : watch.Update(peak, micState, threshold, clock.ElapsedMilliseconds);
        string nudge = silence.Update(micState == "on" && watch.Talking, micState == "off",
                                      micState == "" ? 0 : quietAfter, clock.ElapsedMilliseconds);
        if (next == "") next = nudge;   // a fault with the mic comes first
        int level = peak > 0 ? BarsFor(20 * Math.Log10(peak)) : 0;
        level = Math.Max(level, shownBars - 1);   // fall slowly enough to see
        bool ctrlAlt = (GetAsyncKeyState(0x11) & 0x8000) != 0 && (GetAsyncKeyState(0x12) & 0x8000) != 0;
        bool open = reveal.Update(ctrlAlt, clock.ElapsedMilliseconds);
        if (next != warning || (holdKeys && open != revealed)) {
            warning = next;
            revealed = open;
            shownBars = level;
            Arrange();
        } else if (level != shownBars) {
            shownBars = level;
            if (mic >= 0) Invalidate(boxes[mic]);
        }
    }
    static Rectangle[] Line(string[] row, Font f, int padding, int y, int tall, int wider, out int width) {
        Rectangle[] result = new Rectangle[row.Length];
        int x = 0;
        for (int i = 0; i < row.Length; i++) {
            int w = TextRenderer.MeasureText(row[i], f).Width + 2 * padding;
            if (i == wider) w += MeterWide + Padding_;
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
        middle = centreX;
        high = top;
        Arrange();
    }
    // Left-aligned text wraps inside its box, so measuring and drawing use the same flags.
    const TextFormatFlags Stacked = TextFormatFlags.NoPadding | TextFormatFlags.WordBreak;
    static int TallFor(string text, Font f, int wide) {
        return TextRenderer.MeasureText(text, f, new Size(wide, int.MaxValue), Stacked).Height;
    }
    // One under another. A badge whose words do not fit the column gets a second line.
    static Rectangle[] Column(string[] row, Font f, int y, int tall, int wide, int meterAt, out int bottom) {
        Rectangle[] result = new Rectangle[row.Length];
        for (int i = 0; i < row.Length; i++) {
            int room = wide - 2 * Padding_ - (i == meterAt ? MeterWide + Padding_ : 0);
            int h = Math.Max(tall, TallFor(row[i], f, room) + 8);
            result[i] = new Rectangle(Frame, y, wide, h);
            y += h + Gap;
        }
        bottom = y;
        return result;
    }
    void ArrangeColumn() {
        // As wide as the mic badge at its widest, so the column never changes width.
        int inner = TextRenderer.MeasureText("MIC OFF", font).Width + 2 * Padding_ + MeterWide + Padding_;
        int y;
        boxes = Column(texts, font, Frame, Tall, inner, mic, out y);
        keyBoxes = Column(!holdKeys || revealed ? keys : new string[0], small, y, KeyTall, inner, -1, out y);
        if (warning != "") {
            warnBox = new Rectangle(Frame, y, inner, TallFor(warning, big, inner - 2 * Padding_) + 2 * Padding_);
            y = warnBox.Bottom + Gap;
        }
        Put(inner + 2 * Frame, y - Gap + Frame);
    }
    void Put(int total, int height) {
        // The captured window starts at 0 and is twice as wide as its middle.
        int x = place == "left" ? Edge : place == "right" ? 2 * middle - Edge - total : middle - total / 2;
        Bounds = new Rectangle(x, high, total, height);
        Invalidate();
    }
    void Arrange() {
        if (texts.Length == 0) return;
        mic = Array.FindIndex(texts, t => t.StartsWith("MIC "));
        if (vertical) { ArrangeColumn(); return; }
        int first, second;
        boxes = Line(texts, font, Padding_, Frame, Tall, mic, out first);
        keyBoxes = Line(!holdKeys || revealed ? keys : new string[0], small, KeyPadding, Frame + Tall + Gap, KeyTall, -1, out second);
        int inner = Math.Max(first, second);
        int warn = warning == "" ? 0 : TextRenderer.MeasureText(warning, big).Width + 4 * Padding_;
        inner = Math.Max(inner, warn);
        for (int i = 0; i < boxes.Length; i++) boxes[i].Offset(Frame + (inner - first) / 2, 0);
        for (int i = 0; i < keyBoxes.Length; i++) keyBoxes[i].Offset(Frame + (inner - second) / 2, 0);
        int total = inner + 2 * Frame;
        int height = Tall + (keyBoxes.Length > 0 ? Gap + KeyTall : 0) + 2 * Frame;
        if (warn > 0) {
            warnBox = new Rectangle(Frame, height - Frame + Gap, inner, WarnTall);
            height += Gap + WarnTall;
        }
        Put(total, height);
    }
    // Centred, or in the column against the left side.
    void Words(Graphics g, string text, Font f, Rectangle box, Color colour) {
        if (!vertical) {
            TextRenderer.DrawText(g, text, f, box, colour, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter);
            return;
        }
        int wide = box.Width - 2 * Padding_, tall = TallFor(text, f, wide);
        Rectangle at = new Rectangle(box.X + Padding_, box.Y + (box.Height - tall) / 2, wide, tall);
        TextRenderer.DrawText(g, text, f, at, colour, Stacked);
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
        // Thicker when coloured, to be seen from the corner of an eye.
        Color colour = frame == "red" ? Color.FromArgb(255, 70, 70) : frame == "amber" ? Color.FromArgb(255, 176, 32)
                     : Color.FromArgb(215, 215, 228);
        int wide = frame == "" ? Border : 2 * Border;
        using (Pen edge = new Pen(colour, wide))
            e.Graphics.DrawRectangle(edge, wide / 2, wide / 2, Width - wide, Height - wide);
        for (int i = 0; i < boxes.Length; i++) {
            using (Brush brush = new SolidBrush(colours[i])) e.Graphics.FillRectangle(brush, boxes[i]);
            Rectangle words = boxes[i];
            if (i == mic) {
                words.Width -= MeterWide + Padding_;
                DrawMeter(e.Graphics, boxes[i]);
            }
            Words(e.Graphics, texts[i], font, words, Color.White);
        }
        if (warning != "") {
            using (Brush brush = new SolidBrush(Color.FromArgb(255, 176, 32))) e.Graphics.FillRectangle(brush, warnBox);
            using (Pen edge = new Pen(Color.White, 2)) e.Graphics.DrawRectangle(edge, warnBox);
            Words(e.Graphics, warning, big, warnBox, Color.FromArgb(26, 18, 0));
        }
        for (int i = 0; i < keyBoxes.Length; i++) {
            using (Brush brush = new SolidBrush(keyColours[i])) e.Graphics.FillRectangle(brush, keyBoxes[i]);
            Words(e.Graphics, keys[i], small, keyBoxes[i], keyTexts[i]);
        }
    }
    // Ten rising bars, lit up to the level. The line underneath marks where talking starts.
    void DrawMeter(Graphics g, Rectangle box) {
        int left = box.Right - Padding_ - MeterWide, bottom = box.Bottom - 6;
        Color lit = micState == "on" ? Color.White : Color.FromArgb(255, 176, 32);
        using (Brush on = new SolidBrush(lit))
        using (Brush off = new SolidBrush(Color.FromArgb(60, 255, 255, 255))) {
            for (int i = 0; i < Bars; i++) {
                int tall = 6 + i * 3 / 2;
                g.FillRectangle(i < shownBars ? on : off, left + i * (BarWide + BarGap), bottom - tall, BarWide, tall);
            }
        }
        int from = left + Math.Max(0, BarsFor(threshold) - 1) * (BarWide + BarGap);
        using (Brush mark = new SolidBrush(Color.FromArgb(150, 255, 255, 255)))
            g.FillRectangle(mark, from, bottom + 2, left + MeterWide - from, 2);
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
$countdown = New-Object StartCountdown $CentreX, 720
$countdown.Text = "OBS start countdown"
$outline = New-Object CameraOutline
$outline.Text = "OBS camera outline"
$fact = New-Object FactCard
$fact.Text = "OBS fun fact"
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
        if ($outline.Visible) { $outline.Restore() }
        if ($fact.Visible) { $fact.Restore() }
    }

    $count = @($lines | Where-Object { $_ -like "@count|*" })
    if ($count.Count) {
        $part = $count[0].Split("|")
        $countdown.Set($part[1], $part[2] -eq "1", $part[3] -eq "1")
    } else {
        $countdown.Set(-1, $false, $false)
    }

    $cam = @($lines | Where-Object { $_ -like "@cam|*" })
    if ($cam.Count) {
        $part = $cam[0].Split("|")
        $outline.Place($part[1], $part[2], $part[3], $part[4])
    } elseif ($outline.Visible) {
        $outline.Hide()
    }

    $line = @($lines | Where-Object { $_ -like "@fact|*" })
    if ($line.Count) {
        $part = $line[0].Split("|", 5)
        $fact.Set($part[1], $part[2] -eq "1", $part[3], $part[4])
    } elseif ($fact.Visible) {
        $fact.Hide()
    }

    $row.SetHold($lines -contains "@keys|hold")
    $row.SetVertical($lines -contains "@vertical")
    $row.SetPlace($(if ($lines -contains "@place|left") { "left" } elseif ($lines -contains "@place|right") { "right" } else { "" }))
    $row.SetFrame($(if ($lines -contains "@frame|red") { "red" } elseif ($lines -contains "@frame|amber") { "amber" } else { "" }))
    $quiet = @($lines | Where-Object { $_ -like "@quiet|*" })
    $row.SetQuiet($(if ($quiet.Count) { [int]$quiet[0].Split("|")[1] } else { 0 }))
    $mic = @($lines | Where-Object { $_ -like "@mic|*" })
    if ($mic.Count) {
        $part = $mic[0].Split("|")
        $row.SetMic($part[1], $part[2], [double]$part[3])
    } else {
        $row.SetMic("", "", 0)
    }

    $badges = @($lines | Where-Object { $_ -like "*|*" -and $_ -notlike "@*" })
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
