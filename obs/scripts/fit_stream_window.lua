-- Fits the focused Chrome / Edge / Windows Terminal / File Explorer / Photos window to the
-- OBS canvas size.
-- Edge is never captured; it gets the same place, one pixel narrower. Chrome stops
-- drawing when completely covered, and OBS would show its last frame.
--   * all open windows once, when OBS starts
--   * the focused one automatically while recording or streaming
--   * a focused File Explorer or Photos window at any time, as these keep opening new ones
--   * on demand with the "Fit focused window to stream" hotkey
-- Also puts OBS's own window into the space left to the right of them.
obs = obslua
local ffi = require("ffi")
local bit = require("bit")

pcall(ffi.cdef, [[
typedef struct { long left, top, right, bottom; } FSW_RECT;
void* GetForegroundWindow(void);
void* GetWindow(void* hwnd, unsigned int cmd);
long GetWindowLongA(void* hwnd, int index);
unsigned long GetWindowThreadProcessId(void* hwnd, unsigned long* pid);
int GetWindowRect(void* hwnd, FSW_RECT* rect);
int SetWindowPos(void* hwnd, void* after, int x, int y, int cx, int cy, unsigned int flags);
int ShowWindow(void* hwnd, int cmd);
int IsZoomed(void* hwnd);
int IsWindowVisible(void* hwnd);
void* FindWindowExA(void* parent, void* after, const char* cls, const char* title);
int IsIconic(void* hwnd);
int GetClassNameA(void* hwnd, char* buffer, int size);
int GetSystemMetrics(int index);
short GetAsyncKeyState(int key);
void* OpenProcess(unsigned long access, int inherit, unsigned long pid);
int QueryFullProcessImageNameA(void* process, unsigned long flags, char* name, unsigned long* size);
int CloseHandle(void* handle);
unsigned long GetCurrentProcessId(void);
int InternalGetWindowText(void* hwnd, unsigned short* buffer, int size);
int ShowWindowAsync(void* hwnd, int cmd);
int SystemParametersInfoA(unsigned int action, unsigned int param, void* out, unsigned int flags);
long DwmGetWindowAttribute(void* hwnd, unsigned long attr, void* out, unsigned long size);
]])
local dwm = ffi.load("dwmapi")
local C = ffi.C

-- How many pixels narrower than the canvas each app is made.
local APPS = { ["chrome.exe"] = 0, ["msedge.exe"] = 1, ["windowsterminal.exe"] = 0, ["explorer.exe"] = 0, ["photos.exe"] = 0 }
local ON_FOCUS = { ["explorer.exe"] = true, ["photos.exe"] = true }
local CLASSES = { "Chrome_WidgetWin_1", "CASCADIA_HOSTING_WINDOW_CLASS", "CabinetWClass",
    "WinUIDesktopWin32WindowClass" }
local cfg = { width = 1920, height = 1080, x = 0, y = 0, auto = true, on_start = true, place_obs = true }
local hotkey_id = obs.OBS_INVALID_HOTKEY_ID

local function exe_name(hwnd)
    local pid = ffi.new("unsigned long[1]")
    C.GetWindowThreadProcessId(hwnd, pid)
    local process = C.OpenProcess(0x1000, 0, pid[0]) -- query limited information
    if process == nil then return "" end
    local buf, size = ffi.new("char[1024]"), ffi.new("unsigned long[1]", 1024)
    local ok = C.QueryFullProcessImageNameA(process, 0, buf, size)
    C.CloseHandle(process)
    if ok == 0 then return "" end
    return (ffi.string(buf, size[0]):match("[^\\]+$") or ""):lower()
end

-- Normal resizable top-level windows only: no dialogs, popups,
-- picture-in-picture (topmost) or fullscreen (no resize border).
local function is_target(hwnd)
    if hwnd == nil or C.IsWindowVisible(hwnd) == 0 or C.IsIconic(hwnd) ~= 0 then return false end
    if C.GetWindow(hwnd, 4) ~= nil then return false end               -- has an owner
    if bit.band(C.GetWindowLongA(hwnd, -16), 0x40000) == 0 then return false end
    if bit.band(C.GetWindowLongA(hwnd, -20), 0x8) ~= 0 then return false end
    local exe = exe_name(hwnd)
    if exe == "explorer.exe" then
        -- Folder windows only, not the other windows Explorer owns.
        local class = ffi.new("char[64]")
        if ffi.string(class, C.GetClassNameA(hwnd, class, 64)) ~= "CabinetWClass" then return false end
    end
    return APPS[exe]
end

function fit_window(hwnd)
    local trim = is_target(hwnd)
    if not trim then return end
    local width = cfg.width - trim
    if C.IsZoomed(hwnd) ~= 0 then C.ShowWindow(hwnd, 9) end

    local x, y = cfg.x, cfg.y
    if x < 0 then x = math.max(0, math.floor((C.GetSystemMetrics(0) - cfg.width) / 2)) end
    if y < 0 then y = math.max(0, math.floor((C.GetSystemMetrics(1) - cfg.height) / 2)) end

    -- Windows adds invisible resize borders around a window; compensate so
    -- the visible frame (what OBS captures) is exactly width x height.
    local outer, shown = ffi.new("FSW_RECT"), ffi.new("FSW_RECT")
    if C.GetWindowRect(hwnd, outer) == 0 then return end
    if dwm.DwmGetWindowAttribute(hwnd, 9, shown, ffi.sizeof(shown)) ~= 0 then return end
    if shown.left == x and shown.top == y
        and shown.right - shown.left == width
        and shown.bottom - shown.top == cfg.height then
        return
    end
    local l, t = shown.left - outer.left, shown.top - outer.top
    local r, b = outer.right - shown.right, outer.bottom - shown.bottom
    C.SetWindowPos(hwnd, nil, x - l, y - t, width + l + r, cfg.height + t + b, 0x14)
end

function fit_all_windows()
    for _, class in ipairs(CLASSES) do
        local hwnd = C.FindWindowExA(nil, nil, class, nil)
        while hwnd ~= nil do
            fit_window(hwnd)
            hwnd = C.FindWindowExA(nil, hwnd, class, nil)
        end
    end
end

local function obs_main_window()
    local me, pid = C.GetCurrentProcessId(), ffi.new("unsigned long[1]")
    local title = ffi.new("unsigned short[8]")
    local hwnd = C.FindWindowExA(nil, nil, nil, nil)
    while hwnd ~= nil do
        C.GetWindowThreadProcessId(hwnd, pid)
        if pid[0] == me and C.IsWindowVisible(hwnd) ~= 0 and C.GetWindow(hwnd, 4) == nil
            -- InternalGetWindowText reads the title without sending the window a message
            and C.InternalGetWindowText(hwnd, title, 8) > 4
            and title[0] == 79 and title[1] == 66 and title[2] == 83 and title[3] == 32 then -- "OBS "
            return hwnd
        end
        hwnd = C.FindWindowExA(nil, hwnd, nil, nil)
    end
end

-- From the right edge of the captured windows to the edge of the screen.
-- With only_overflow, act just when OBS is still there but sticks out past the screen.
local function place_obs(only_overflow)
    if not cfg.place_obs or cfg.x < 0 then return end
    local hwnd = obs_main_window()
    if hwnd == nil or C.IsIconic(hwnd) ~= 0 then return end
    local area = ffi.new("FSW_RECT")
    if C.SystemParametersInfoA(0x30, 0, area, 0) == 0 then return end -- work area
    local x = cfg.x + cfg.width
    local width, height = area.right - x, area.bottom - area.top
    if width < 500 then return end -- no useful room, leave OBS where it is
    if C.IsZoomed(hwnd) ~= 0 then
        if only_overflow then return end
        C.ShowWindowAsync(hwnd, 9)
    end

    local outer, shown = ffi.new("FSW_RECT"), ffi.new("FSW_RECT")
    if C.GetWindowRect(hwnd, outer) == 0 then return end
    if dwm.DwmGetWindowAttribute(hwnd, 9, shown, ffi.sizeof(shown)) ~= 0 then return end
    local l, t = shown.left - outer.left, shown.top - outer.top
    local r, b = outer.right - shown.right, outer.bottom - shown.bottom
    if only_overflow and (shown.left ~= x or shown.right <= area.right) then return end
    -- 0x4000: asynchronous, as the window belongs to another thread of OBS
    C.SetWindowPos(hwnd, nil, x - l, area.top - t, width + l + r, height + t + b, 0x4014)
end

-- Once, a few seconds in, after OBS has restored its own position and docks.
function place_obs_window()
    obs.remove_current_callback()
    place_obs(false)
end

-- OBS widens itself when its status bar grows, as during the stream delay
-- countdown, and never shrinks back. Until the text is short again Windows
-- refuses the smaller size, so just keep asking.
function trim_obs_window()
    if C.GetAsyncKeyState(1) < 0 then return end -- don't fight a mouse drag
    place_obs(true)
end

local function on_startup()
    obs.remove_current_callback() -- run once
    if cfg.on_start then fit_all_windows() end
end

local function tick()
    if not cfg.auto then return end
    if C.GetAsyncKeyState(1) < 0 then return end -- don't fight a mouse drag
    local hwnd = C.GetForegroundWindow()
    if hwnd == nil then return end
    if obs.obs_frontend_recording_active() or obs.obs_frontend_streaming_active()
        or ON_FOCUS[exe_name(hwnd)] then
        fit_window(hwnd)
    end
end

local function on_hotkey(pressed)
    if pressed then fit_window(C.GetForegroundWindow()) end
end

function script_description()
    return "Sizes Chrome, Edge, Windows Terminal, File Explorer and Photos windows for the stream.\n"
        .. "All when OBS starts, then the focused one while live; Explorer and Photos always.\n"
        .. "Automatic while recording/streaming; bind the hotkey in Settings > Hotkeys."
end

function script_defaults(s)
    obs.obs_data_set_default_int(s, "width", 1920)
    obs.obs_data_set_default_int(s, "height", 1080)
    obs.obs_data_set_default_int(s, "x", 0)
    obs.obs_data_set_default_int(s, "y", 0)
    obs.obs_data_set_default_bool(s, "auto", true)
    obs.obs_data_set_default_bool(s, "on_start", true)
    obs.obs_data_set_default_bool(s, "place_obs", true)
end

function script_properties()
    local p = obs.obs_properties_create()
    obs.obs_properties_add_int(p, "width", "Window width", 640, 7680, 10)
    obs.obs_properties_add_int(p, "height", "Window height", 360, 4320, 10)
    obs.obs_properties_add_int(p, "x", "Left (-1 = centre)", -1, 7680, 10)
    obs.obs_properties_add_int(p, "y", "Top (-1 = centre)", -1, 4320, 10)
    obs.obs_properties_add_bool(p, "on_start", "Place all windows when OBS starts")
    obs.obs_properties_add_bool(p, "auto", "Resize focused windows automatically")
    obs.obs_properties_add_bool(p, "place_obs", "Keep OBS to the right of the windows")
    return p
end

function script_update(s)
    cfg.width = obs.obs_data_get_int(s, "width")
    cfg.height = obs.obs_data_get_int(s, "height")
    cfg.x = obs.obs_data_get_int(s, "x")
    cfg.y = obs.obs_data_get_int(s, "y")
    cfg.auto = obs.obs_data_get_bool(s, "auto")
    cfg.on_start = obs.obs_data_get_bool(s, "on_start")
    cfg.place_obs = obs.obs_data_get_bool(s, "place_obs")
end

function script_load(s)
    hotkey_id = obs.obs_hotkey_register_frontend(
        "fit_stream_window", "Fit focused window to stream", on_hotkey)
    local saved = obs.obs_data_get_array(s, "fit_hotkey")
    obs.obs_hotkey_load(hotkey_id, saved)
    obs.obs_data_array_release(saved)
    obs.timer_add(tick, 500)
    obs.timer_add(on_startup, 1000)
    obs.timer_add(place_obs_window, 4000)
    obs.timer_add(trim_obs_window, 2000)
end

function script_save(s)
    local saved = obs.obs_hotkey_save(hotkey_id)
    obs.obs_data_set_array(s, "fit_hotkey", saved)
    obs.obs_data_array_release(saved)
end
