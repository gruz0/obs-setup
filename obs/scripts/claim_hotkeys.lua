-- Keeps the OBS keyboard shortcuts from also reaching the focused window.
-- OBS only watches the keyboard, so without this a terminal receives Ctrl+Alt+M
-- as Alt+Enter. Claiming the keys with Windows stops that; OBS still sees them.
local ffi = require("ffi")
obs = obslua

ffi.cdef[[
typedef struct { void *hwnd; unsigned int message; uintptr_t wparam; intptr_t lparam;
                 unsigned long time; long x, y; } CH_MSG;
int RegisterHotKey(void *hwnd, int id, unsigned int modifiers, unsigned int vk);
int PeekMessageW(CH_MSG *msg, void *hwnd, unsigned int min, unsigned int max, unsigned int remove);
]]
local user32 = ffi.load("user32")
local message = ffi.new("CH_MSG")

local CTRL_ALT = 0x0002 + 0x0001 + 0x4000    -- Ctrl, Alt, no auto-repeat
local KEYS = {                               -- keep in step with the shortcuts set in OBS
    0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,   -- 0 to 7: scenes
    0x38, 0x68,                              -- 8, and on the number pad: move the status panel
    0x39, 0x69,                              -- 9: turn the status panel
    0x60, 0x61, 0x62, 0x63, 0x64, 0x65, 0x66, 0x67,   -- the same on the number pad
    0x4D,                                    -- M: mute the microphone
    0x46,                                    -- F: fit the focused window
    0x42,                                    -- B: mark this moment
    0x4A,                                    -- J: show a fun fact
    0x25, 0x27,                              -- Left, Right: previous and next track
    0x28,                                    -- Down: pause or resume the music
    0x26,                                    -- Up: move the small camera
    0x23,                                    -- End: panic, stop the stream and drop the delay
}
local NO_REPEAT = 0x4000
local PLAIN_KEYS = { 0x77, 0x78 }            -- F8: camera, F9: recording (no Ctrl or Alt)
local claimed = false

-- Windows ties a claim to the thread that makes it, and drops it when OBS exits.
-- Timers all run on the same OBS thread, so claim and tidy up from there.
function claim_tick()
    if not claimed then
        claimed = true
        for i, vk in ipairs(KEYS) do
            if user32.RegisterHotKey(nil, 0x4F00 + i, CTRL_ALT, vk) == 0 then
                obs.script_log(obs.LOG_WARNING, string.format("Ctrl+Alt+0x%02X is taken by another program", vk))
            end
        end
        for i, vk in ipairs(PLAIN_KEYS) do
            if user32.RegisterHotKey(nil, 0x4F80 + i, NO_REPEAT, vk) == 0 then
                obs.script_log(obs.LOG_WARNING, string.format("Key 0x%02X is taken by another program", vk))
            end
        end
    end
    while user32.PeekMessageW(message, nil, 0x312, 0x312, 1) ~= 0 do end -- discard WM_HOTKEY
end

function script_description()
    return "Stops the shortcuts used by OBS from also typing into the terminal or browser.\n"
        .. "The keys are released when OBS closes."
end

function script_load()
    obs.timer_add(claim_tick, 250)
end
