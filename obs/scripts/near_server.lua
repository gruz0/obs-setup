-- YouTube's DNS sometimes answers with a server far away, and the upload then can't keep up.
-- When a stream starts, this has near_server.ps1 see to it that Windows answers with a near
-- one. OBS connects only after the stream delay, so it needs the delay on.
local ffi = require("ffi")
obs = obslua

ffi.cdef[[
unsigned long GetCurrentProcessId(void);
void* ShellExecuteA(void* hwnd, const char* verb, const char* file, const char* params,
                    const char* dir, int show);
]]
local state_file, pid, folder, token
local streams = 0

local function write(state)
    local file = io.open(state_file, "w")
    if not file then return end
    file:write(token, "\n", state, "\nend\n")
    file:close()
end

-- Only the address is read from the service settings; the stream key sits beside it.
local function server_name()
    local service = obs.obs_frontend_get_streaming_service()
    if service == nil then return nil end
    local settings = obs.obs_service_get_settings(service)
    local server = obs.obs_data_get_string(settings, "server")
    obs.obs_data_release(settings)
    local name = server:match("^rtmps?://([%w%.%-]+)")
    if name and name:match("youtube%.com$") then return name end
end

local function on_event(event)
    if event == obs.OBS_FRONTEND_EVENT_STREAMING_STARTING then
        local name = server_name()
        if not name then return end
        -- A new token makes a helper left over from the last stream stop.
        streams = streams + 1
        token = os.time() .. "." .. pid .. "." .. streams
        write("on")
        local params = string.format('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%snear_server.ps1" '
            .. '-ObsPid %d -StateFile "%s" -Token %s -ServerName %s', folder, pid, state_file, token, name)
        ffi.load("shell32").ShellExecuteA(nil, "open", "powershell.exe", params, nil, 0) -- 0: hidden
    elseif token and (event == obs.OBS_FRONTEND_EVENT_STREAMING_STOPPED
                      or event == obs.OBS_FRONTEND_EVENT_EXIT) then
        write("off")
    end
end

function script_description()
    return "Keeps the stream from going to a far-away YouTube server. Needs the stream delay."
end

function script_load()
    state_file = os.getenv("TEMP") .. "\\obs_near_server.txt"
    pid = tonumber(ffi.C.GetCurrentProcessId())
    folder = script_path()
    obs.obs_frontend_add_event_callback(on_event)
end

function script_unload()
    if token then write("off") end
end
