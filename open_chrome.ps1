# Opens the browser viewers see, unless it is already open. It has its own profile, so
# none of your history, bookmarks or autofill shows up, and its window is named
# stream-chrome, which is the only browser window OBS captures. It starts with the pages I
# show most, one tab each.
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Win {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowW(string cls, string title);
}
"@
if ([Win]::FindWindowW("Chrome_WidgetWin_1", "stream-chrome") -ne [IntPtr]::Zero) { return }

Start-Process chrome.exe -ArgumentList @(
    "--user-data-dir=`"$env:LOCALAPPDATA\Chrome-Stream`""
    "--window-name=stream-chrome"
    "--no-first-run"
    "--no-default-browser-check"
    "--force-prefers-no-reduced-motion"   # animations on, though Windows has them off
    "https://say42.com/"
    "https://alexkadyrov.com/"
    "https://github.com/say42hq"
    "https://github.com/gruz0"
)
