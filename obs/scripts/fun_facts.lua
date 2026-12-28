-- Shows a fun fact to viewers (Ctrl+Alt+J, and again to take it away). The facts are a
-- Markdown list with checkboxes:
--   - [ ] not shown yet
--   - [x] shown, skipped until you untick it
-- One is picked at random from the unticked ones, and ticked if it goes out, on a stream
-- or a recording. The words go to the "Fun Fact" browser source (overlays/fact.html).
local ffi = require("ffi")
obs = obslua

ffi.cdef[[
uint32_t GetTickCount(void);
]]

local SOURCE = "Fun Fact"
local path, shortest, every = "D:/Videos/fun-facts.md", 10, 0
local LONGEST = 25
local hotkey = nil
local hide_at, shown_at, counted_at = 0, 0, 0
local sent_top = false
-- What is on screen, for status_badges.lua to show me too: until when, and the words.
-- A file, as anything set on the source would be saved with the scenes.
local onscreen = os.getenv("TEMP") .. "\\obs_fun_fact.txt"

local function tell_panel(text, duration_s)
    local file = io.open(onscreen, "w")
    if not file then return end
    file:write(string.format("%.0f\n%s\n", tonumber(ffi.C.GetTickCount()) + duration_s * 1000, text))
    file:close()
end

local function now() return obs.os_gettime_ns() / 1000000000 end

local function going_out()
    return obs.obs_frontend_streaming_active() or obs.obs_frontend_recording_active()
end

local function current_scene()
    local source = obs.obs_frontend_get_current_scene()
    if source == nil then return "" end
    local name = obs.obs_source_get_name(source)
    obs.obs_source_release(source)
    return name
end

-- The unticked facts, each with the place of the space in its box.
local function unticked()
    local file = io.open(path, "rb")
    if not file then return nil end
    local content = file:read("*a")
    file:close()
    local facts = {}
    local at = content:sub(1, 3) == "\239\187\191" and 4 or 1
    while at <= #content do
        local line_end = content:find("\n", at, true) or #content + 1
        local box, text = content:sub(at, line_end - 1):match("^%s*[-*]%s+%[() %]%s+(.-)%s*$")
        if box and text ~= "" then facts[#facts + 1] = { text = text, box = at + box - 1 } end
        at = line_end + 1
    end
    return facts
end

-- Changes one character, so the rest of the file stays as it is.
local function tick_off(fact)
    local file = io.open(path, "r+b")
    if not file then return false end
    file:seek("set", fact.box - 1)
    file:write("x")
    file:close()
    return true
end

local function json(text)
    return '"' .. text:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
end

-- Whether the small camera is in the top corner (camera_corner.lua).
local function camera_on_top()
    local source = obs.obs_get_source_by_name("Shared Camera Group")
    if source == nil then return false end
    local top = false
    local item = obs.obs_scene_find_source(obs.obs_scene_from_source(source), "Camera Group")
    if item ~= nil then
        local position = obs.vec2()
        obs.obs_sceneitem_get_pos(item, position)
        top = position.y < -457   -- halfway between camera_corner.lua's two places
    end
    obs.obs_source_release(source)
    return top
end

local function send(source, event, data)
    local call = obs.calldata_create()
    obs.calldata_set_string(call, "eventName", event)
    obs.calldata_set_string(call, "jsonString", data)
    obs.proc_handler_call(obs.obs_source_get_proc_handler(source), "javascript_event", call)
    obs.calldata_destroy(call)
end

-- Longer facts stay longer: 6 s, and 1 s for every 15 characters.
local function duration(text)
    local characters = select(2, text:gsub("[^\128-\191]", ""))
    return math.max(shortest, math.min(LONGEST, math.floor(6 + characters / 15 + 0.5)))
end

local function send_fact(source, text)
    sent_top = camera_on_top()
    send(source, "funFact", string.format('{"text":%s,"scene":%s,"seconds":%d,"top":%s}',
                                          json(text), json(current_scene()), duration(text), tostring(sent_top)))
end

-- For the panel's shortcut row, which shows how many are left.
local function count(source, left)
    local private = obs.obs_source_get_private_settings(source)
    obs.obs_data_set_int(private, "left", left)
    obs.obs_data_release(private)
end

local function show()
    local source = obs.obs_get_source_by_name(SOURCE)
    if source == nil then return obs.script_log(obs.LOG_WARNING, "no source named " .. SOURCE) end
    local facts = unticked()
    if not facts then
        obs.script_log(obs.LOG_WARNING, "cannot read " .. path)
    elseif #facts == 0 then
        obs.script_log(obs.LOG_WARNING, "no unticked facts left in " .. path)
        count(source, 0)
    else
        local fact = facts[math.random(#facts)]
        send_fact(source, fact.text)
        hide_at, shown_at = now() + duration(fact.text), now()
        tell_panel(fact.text, duration(fact.text))
        local ticked = going_out() and tick_off(fact)
        count(source, #facts - (ticked and 1 or 0))
    end
    obs.obs_source_release(source)
end

local function hide()
    local source = obs.obs_get_source_by_name(SOURCE)
    if source ~= nil then
        send_fact(source, "")
        obs.obs_source_release(source)
    end
    hide_at = 0
    tell_panel("", 0)
end

function show_fact(pressed)
    if not pressed then return end
    if now() < hide_at then hide() else show() end
end

function facts_tick()
    local time = now()
    -- The card goes with the camera if that moves meanwhile.
    if time < hide_at and camera_on_top() ~= sent_top then
        local source = obs.obs_get_source_by_name(SOURCE)
        if source ~= nil then
            sent_top = not sent_top
            send(source, "funFactMove", '{"top":' .. tostring(sent_top) .. '}')
            obs.obs_source_release(source)
        end
    end
    if every > 0 and going_out() and not current_scene():find("Privacy") and time - shown_at >= every * 60 then
        shown_at = time
        show()
    end
    -- The file may have been edited.
    if time - counted_at >= 5 then
        counted_at = time
        local source, facts = obs.obs_get_source_by_name(SOURCE), unticked()
        if source ~= nil then
            if facts then count(source, #facts) end
            obs.obs_source_release(source)
        end
    end
end

function script_description()
    return "Shows viewers a random unticked fact from a Markdown file. Ctrl+Alt+J, or the key "
        .. "set under Settings > Hotkeys."
end

function script_defaults(settings)
    obs.obs_data_set_default_string(settings, "path", "D:/Videos/fun-facts.md")
    obs.obs_data_set_default_int(settings, "shortest", 10)
    obs.obs_data_set_default_int(settings, "every", 0)
end

function script_properties()
    local properties = obs.obs_properties_create()
    obs.obs_properties_add_path(properties, "path", "Facts", obs.OBS_PATH_FILE, "Markdown (*.md)", nil)
    obs.obs_properties_add_int_slider(properties, "shortest", "Shortest time on screen (longer facts stay longer)", 5, 25, 1)
    obs.obs_properties_add_int_slider(properties, "every", "Also show one every N minutes (0: never)", 0, 60, 1)
    return properties
end

function script_update(settings)
    path = obs.obs_data_get_string(settings, "path")
    shortest = obs.obs_data_get_int(settings, "shortest")
    every = obs.obs_data_get_int(settings, "every")
end

function script_save(settings)
    local keys = obs.obs_hotkey_save(hotkey)
    obs.obs_data_set_array(settings, "fact_key", keys)
    obs.obs_data_array_release(keys)
end

-- Ctrl+Alt+J until another key is chosen under Settings > Hotkeys.
function script_load(settings)
    math.randomseed(os.time())
    os.remove(onscreen)   -- left from before
    shown_at = now()
    hotkey = obs.obs_hotkey_register_frontend("show_fact", "Show a fun fact", show_fact)
    local keys
    if obs.obs_data_has_user_value(settings, "fact_key") then
        keys = obs.obs_data_get_array(settings, "fact_key")
    else
        keys = obs.obs_data_array_create()
        local key = obs.obs_data_create()
        obs.obs_data_set_bool(key, "control", true)
        obs.obs_data_set_bool(key, "alt", true)
        obs.obs_data_set_string(key, "key", "OBS_KEY_J")
        obs.obs_data_array_push_back(keys, key)
        obs.obs_data_release(key)
    end
    obs.obs_hotkey_load(hotkey, keys)
    obs.obs_data_array_release(keys)
    obs.timer_add(facts_tick, 250)
end
