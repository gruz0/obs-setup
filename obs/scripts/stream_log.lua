-- While a stream is running, logs the PC's load and what OBS loses to D:\Streams\Logs, so
-- a warning from YouTube can be matched with what was going on. stream_log.ps1 writes the
-- file; this script tells it OBS's side once a second.
local ffi = require("ffi")
obs = obslua

ffi.cdef[[
void *obs_get_video(void);
uint32_t video_output_get_skipped_frames(const void *video);
unsigned long GetCurrentProcessId(void);
void* ShellExecuteA(void* hwnd, const char* verb, const char* file, const char* params,
                    const char* dir, int show);
]]
local libobs = ffi.load("obs")
local state_file, token
local base = nil     -- OBS's lost-frame counts when this stream began

local function write(line)
    local file = io.open(state_file, "w")
    if not file then return end
    file:write(token, "\n", line, "\nend\n")
    file:close()
end

function log_tick()
    -- Missed (rendering) and skipped (encoding) count from when OBS started.
    local missed = obs.obs_get_lagged_frames()
    local skipped = tonumber(libobs.video_output_get_skipped_frames(libobs.obs_get_video()))
    local line = "off"
    local output = obs.obs_frontend_get_streaming_output()
    if output ~= nil and obs.obs_output_active(output) then
        base = base or { missed = missed, skipped = skipped }
        line = string.format("live|%.0f|%.2f|%d|%d|%d", obs.obs_output_get_total_bytes(output),
                             obs.obs_output_get_congestion(output), obs.obs_output_get_frames_dropped(output),
                             missed - base.missed, skipped - base.skipped)
    else
        base = nil
    end
    if output ~= nil then obs.obs_output_release(output) end
    write(line)
end

function script_description()
    return "While streaming, logs the PC's load and lost frames to D:\\Streams\\Logs."
end

function script_load()
    state_file = os.getenv("TEMP") .. "\\obs_stream_log.txt"
    local pid = tonumber(ffi.C.GetCurrentProcessId())
    -- A new token makes a logger left over from an earlier load stop.
    token = tostring(os.time()) .. "." .. pid
    write("off")
    local params = string.format('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%sstream_log.ps1" '
        .. '-ObsPid %d -StateFile "%s" -Token %s', script_path(), pid, state_file, token)
    ffi.load("shell32").ShellExecuteA(nil, "open", "powershell.exe", params, nil, 0) -- 0: hidden
    obs.timer_add(log_tick, 1000)
end

function script_unload()
    if state_file then
        token = "quit"
        write("off")
    end
end
