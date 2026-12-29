-- Switches scenes to follow the focused window, but never leaves Privacy, Starting or Ending.
-- Replaces OBS's built-in Automatic Scene Switcher, which would switch away from it.
local ffi = require("ffi")
obs = obslua

ffi.cdef[[
void *GetForegroundWindow(void);
int IsWindow(void *hwnd);
int IsWindowVisible(void *hwnd);
int IsIconic(void *hwnd);
void *FindWindowA(const char *cls, const char *title);
int GetWindowTextW(void *hwnd, unsigned short *buffer, int size);
int GetClassNameA(void *hwnd, char *buffer, int size);
int WideCharToMultiByte(unsigned int page, unsigned long flags, const unsigned short *wide, int count,
                        char *out, int size, const char *fallback, int *used);
unsigned long GetWindowThreadProcessId(void *hwnd, unsigned long *pid);
unsigned long GetCurrentProcessId(void);
void *OpenProcess(unsigned long access, int inherit, unsigned long pid);
int QueryFullProcessImageNameA(void *process, unsigned long flags, char *name, unsigned long *size);
int CloseHandle(void *handle);
]]
local user32 = ffi.load("user32")
local wide = ffi.new("unsigned short[512]")
local buffer = ffi.new("char[2048]")
local pid = ffi.new("unsigned long[1]")

local RULES = {                      -- window title ending -> scene
    { "^stream%-chrome$", "03 - Browser" },  -- never your everyday browser
    { "^stream%-tmux$",  "04 - Terminal" }, -- never a plain tmux, which has history and work in it
}
-- File Explorer and Photos titles are folder and file names, so these are matched by
-- program. One capture is pointed at whichever of them you focus, and it shows
-- nothing until you have focused one.
local FILES = { scene = "05 - Files", source = "Files and Photos" }
-- These captures only take a window with exactly this title (set in the source). OBS
-- keeps hold of a window after its title changes, so a shell with its history, or
-- another tab, would stay on screen. "seen" is that window at the last look.
local GUARDED = {
    { source = "Terminal", class = "CASCADIA_HOSTING_WINDOW_CLASS", title = "stream-tmux" },
    { source = "Google Chrome", class = "Chrome_WidgetWin_1", title = "stream-chrome" },
}
-- Scenes with one of these in their name are never left by following the focus.
local HOLD = { "Privacy", "Starting", "Ending" }
local last_key = ""
local captured = nil                 -- the window the Files capture points at
local missing = 0                    -- ticks in a row without that window
local back = "02 - Talk"             -- where to go then: the last Browser or Terminal scene
local settle = 20                    -- ticks (6 s) after start that leave the starting scene alone

local function program(id)
    local process = ffi.C.OpenProcess(0x1000, 0, id) -- query limited information
    if process == nil then return "" end
    local size = ffi.new("unsigned long[1]", 2048)
    local ok = ffi.C.QueryFullProcessImageNameA(process, 0, buffer, size)
    ffi.C.CloseHandle(process)
    if ok == 0 then return "" end
    return (ffi.string(buffer, size[0]):match("[^\\]+$") or ""):lower()
end

-- Title and handle of the focused window, and whether it belongs on the Files scene.
local function focused_window()
    local hwnd = user32.GetForegroundWindow()
    if hwnd == nil then return "", nil, false end
    -- Asking one of OBS's own windows for its title waits for OBS to answer,
    -- which freezes OBS if it is busy unloading this script.
    user32.GetWindowThreadProcessId(hwnd, pid)
    if pid[0] == ffi.C.GetCurrentProcessId() then return "OBS", nil, false end
    local length = user32.GetWindowTextW(hwnd, wide, 512)
    local bytes = ffi.C.WideCharToMultiByte(65001, 0, wide, length, buffer, 2048, nil, nil)
    local title = ffi.string(buffer, bytes)
    local class = ffi.string(buffer, user32.GetClassNameA(hwnd, buffer, 2048))
    -- Folder windows only, not the desktop or taskbar. Many apps share the Photos
    -- window class, so that one is told by its program.
    local files = class == "CabinetWClass"
        or (class == "WinUIDesktopWin32WindowClass" and program(pid[0]) == "photos.exe")
    return title, hwnd, files
end

-- Match by exact title (priority 1): of several, OBS takes the topmost, which is the
-- focused one, and it never falls back to another window. OBS then ignores the class
-- and program in the setting, so they stay the same for both apps.
local function point_capture(title)
    local source = obs.obs_get_source_by_name(FILES.source)
    if source == nil then return end
    local settings = obs.obs_data_create()
    local encoded = title:gsub("#", "#22"):gsub(":", "#3A")
    obs.obs_data_set_string(settings, "window", encoded .. ":CabinetWClass:explorer.exe")
    obs.obs_data_set_int(settings, "priority", 1)
    obs.obs_source_update(source, settings)
    obs.obs_data_release(settings)
    obs.obs_source_release(source)
end

-- A capture that found no window has no size.
local function capture_is_empty()
    local source = obs.obs_get_source_by_name(FILES.source)
    if source == nil then return false end
    local width = obs.obs_source_get_width(source)
    obs.obs_source_release(source)
    return width == 0
end

local function current_scene()
    local source = obs.obs_frontend_get_current_scene()
    if source == nil then return "" end
    local name = obs.obs_source_get_name(source)
    obs.obs_source_release(source)
    return name
end

local function show(name)
    local source = obs.obs_get_source_by_name(name)
    if source == nil then return end
    obs.obs_frontend_set_current_scene(source)
    obs.obs_source_release(source)
    obs.script_log(obs.LOG_INFO, "switched to " .. name)
end

-- Makes OBS look again when such a window appears or goes; with none, it shows nothing.
local function guard(capture)
    local hwnd = user32.FindWindowA(capture.class, capture.title)
    local found = hwnd == nil and "" or tostring(hwnd)
    if found == capture.seen then return end
    local source = obs.obs_get_source_by_name(capture.source)
    if source == nil then return end
    capture.seen = found
    local settings = obs.obs_source_get_settings(source)
    obs.obs_source_update(source, settings)
    obs.obs_data_release(settings)
    obs.obs_source_release(source)
end

local function guard_captures()
    for _, capture in ipairs(GUARDED) do guard(capture) end
end

local started = false

-- With its window closed or minimised, the Files scene has nothing to show, so leave it
-- once. Three ticks (1 s), as closing Photos can hand the focus back to Explorer late.
local function leave_empty_files(current, files)
    for _, rule in ipairs(RULES) do
        if current == rule[2] then back = current end
    end
    if captured == nil then return end
    if user32.IsWindow(captured) ~= 0 and user32.IsWindowVisible(captured) ~= 0
        and user32.IsIconic(captured) == 0 then
        missing = 0
        return
    end
    missing = missing + 1
    if missing < 3 or files then return end
    captured, missing = nil, 0
    if current == FILES.scene then show(back) end
end

function tick()
    if not started then
        started = true
        point_capture("No window yet")   -- forget what was shown last time
    end
    local title, hwnd, files = focused_window()
    local key = files and (tostring(hwnd) .. title) or title
    if settle > 0 then settle = settle - 1 end
    local current = current_scene()
    leave_empty_files(current, files)
    if key == last_key then return end   -- like OBS: act only when the window changes
    last_key = key
    if settle > 0 then return end
    current = current_scene()
    if current == "" then return end
    for _, name in ipairs(HOLD) do
        if current:find(name, 1, true) then return end
    end
    if files then
        -- A new name in the same window (next picture, another folder) needs no new
        -- capture, unless OBS missed the window while its name was changing.
        if hwnd ~= captured or capture_is_empty() then
            captured, missing = hwnd, 0
            point_capture(title)
        end
        if current ~= FILES.scene then show(FILES.scene) end
        return
    end
    for _, rule in ipairs(RULES) do
        if title:find(rule[1]) then
            if current ~= rule[2] then show(rule[2]) end
            return
        end
    end
end

function script_description()
    return "Follows the focused window (stream-chrome, stream-tmux, File Explorer, Photos), leaves Files when its window is closed, and stays on Privacy, Starting and Ending until you leave them."
end

function script_load()
    obs.timer_add(tick, 300)
    obs.timer_add(guard_captures, 100)
end
