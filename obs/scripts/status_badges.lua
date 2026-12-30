-- Puts a panel of status badges on the screen: setup, microphone, recording and
-- stream, with the scene shortcuts underneath. Scenes capture single windows, so
-- the badges are not part of the stream or the recording.
-- They are drawn by their own process (status_badges.ps1); this script decides
-- what they say and hands it over in a file.
-- Ctrl+Alt+8 moves the panel between the center, right and left, for when it covers
-- something, and Ctrl+Alt+9 stacks it upright or lays it flat again.
-- It also does "mark this moment" (Ctrl+Alt+B), as it knows the video's clock: the
-- time goes into a .markers.txt file next to the recording, ready to use as
-- YouTube chapters.
local ffi = require("ffi")
obs = obslua

ffi.cdef[[
void* ShellExecuteA(void* hwnd, const char* verb, const char* file, const char* params,
                    const char* dir, int show);
unsigned long GetCurrentProcessId(void);
unsigned long GetTickCount(void);
]]

local MIC = "Microphone"
local MUSIC = "Music"
local state_file, token, last
local show_keys = true
local show_fact = true
local show_outline = true
local hold_keys = true       -- the shortcuts only while Ctrl+Alt is held
local break_since = nil      -- when the Privacy scene came on
local COUNTDOWN = 5 * 60000  -- as MINUTES in overlays/starting.html
local starting_end = nil     -- when the Starting page's clock runs out
local show_countdown, countdown_beeps = true, true
local talking_level = -20   -- dB: above this counts as talking
local quiet_after = 180     -- seconds without a word on stream before the reminder; 0: never

local stream = { phase = "off", since = 0 }  -- off, starting, live, ending
local LEAD = 30000                           -- you press after the good part, so go back this far
local APART = 10000                          -- YouTube chapters are at least this far apart
local pressed_at = nil                       -- when Start Streaming was clicked
local recording = nil                        -- path of this session's recording
local marks = { file = nil, last = nil, flash = nil, hide_at = 0 }
local mark_key, place_key, turn_key = nil, nil, nil
local vertical = false       -- the badges one under another
local PLACES = { center = "right", right = "left", left = "center" }  -- where a press takes it
local place = "center"
local recorded, ticked = 0, nil              -- milliseconds recorded, last tick
local dropped, dropping_until = 0, 0

local function now() return tonumber(ffi.C.GetTickCount()) end

local function clock(ms)
    local s = math.floor(ms / 1000)
    return string.format("%02d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60)
end

local function mic_badge()
    local source = obs.obs_get_source_by_name(MIC)
    if source == nil then return nil end
    local muted = obs.obs_source_muted(source)
    obs.obs_source_release(source)
    return muted and "grey|MIC OFF" or "green|MIC ON"
end

-- For the panel's level meter and warnings, which it reads from Windows itself. Muted
-- on Privacy and Starting is on purpose, so no warnings there.
local function mic_line(current)
    local source = obs.obs_get_source_by_name(MIC)
    if source == nil then return nil end
    local muted = obs.obs_source_muted(source)
    local settings = obs.obs_source_get_settings(source)
    local device = obs.obs_data_get_string(settings, "device_id")
    obs.obs_data_release(settings)
    obs.obs_source_release(source)
    local state = "on"
    if muted then
        current = current or ""
        state = (current:find("Privacy") or current:find("Starting")) and "ignore" or "off"
    end
    return "@mic|" .. state .. "|" .. (device ~= "" and device or "default") .. "|" .. talking_level
end

-- While a stream is going out, the panel times the quiet and reminds me to talk. Privacy
-- and Starting are quiet on purpose, and the time starts again after them.
local function quiet_line(current)
    local going_out = stream.phase == "starting" or stream.phase == "live"
    if quiet_after == 0 or not going_out then return nil end
    if current and (current:find("Privacy") or current:find("Starting")) then return nil end
    return "@quiet|" .. quiet_after
end

local function record_badge(elapsed)
    if not obs.obs_frontend_recording_active() then
        recorded = 0
        return "grey|REC OFF"
    end
    if obs.obs_frontend_recording_paused() then return "amber|PAUSED " .. clock(recorded) end
    recorded = recorded + elapsed
    return "red|REC " .. clock(recorded)
end

-- With a stream delay, viewers are behind: count down until they see the start,
-- and until the end has reached them.
local function stream_badges(time)
    local output = obs.obs_frontend_get_streaming_output()
    local delay, reconnecting, drops = 0, false, 0
    if output ~= nil then
        delay = obs.obs_output_get_delay(output)
        reconnecting = obs.obs_output_reconnecting(output)
        drops = obs.obs_output_get_frames_dropped(output)
        obs.obs_output_release(output)
    end

    local passed = time - stream.since
    local left = math.ceil(delay - passed / 1000)
    -- A start that failed early sends no "stopped" event.
    if stream.phase == "starting" and left < -30 and not obs.obs_frontend_streaming_active() then
        stream.phase = "off"
    end

    if stream.phase == "starting" then
        return left > 0 and ("amber|LIVE IN " .. left .. "s") or "amber|CONNECTING"
    elseif stream.phase == "ending" then
        return left > 0 and ("amber|ENDING IN " .. left .. "s") or "amber|ENDING"
    elseif stream.phase == "live" then
        if drops > dropped then dropping_until = time + 10000 end
        dropped = drops
        local warning = time < dropping_until and "amber|DROPPING FRAMES" or nil
        if reconnecting then return "amber|RECONNECTING", warning end
        return "red|LIVE " .. clock(passed), warning
    end
    return "grey|OFFLINE"
end

local function current_scene()
    local scene = obs.obs_frontend_get_current_scene()
    if scene == nil then return nil end
    local name = obs.obs_source_get_name(scene)
    obs.obs_source_release(scene)
    return name
end

local function scene_badge(name)
    if not name then return nil end
    name = name:gsub("^%d+ %- ", ""):upper()
    return (name:find("PRIVACY") and "amber|" or "dark|") .. name
end

local function recording_path()
    local output = obs.obs_frontend_get_recording_output()
    if output == nil then return nil end
    local settings = obs.obs_output_get_settings(output)
    local path = obs.obs_data_get_string(settings, "path")
    obs.obs_data_release(settings)
    obs.obs_output_release(output)
    return path ~= "" and path or nil
end

local function flash(badge)
    marks.flash, marks.hide_at = badge, now() + 4000
end

local function video_time(ms)
    local s = math.floor(ms / 1000)
    return string.format("%d:%02d:%02d", math.floor(s / 3600), math.floor(s / 60) % 60, s % 60)
end

-- The time into the video: from the click on Start Streaming, as YouTube's copy
-- begins there whatever the delay, or else into the recording.
function mark_moment(pressed)
    if not pressed then return end
    local elapsed
    if pressed_at and stream.phase ~= "off" then
        elapsed = now() - pressed_at
    elseif obs.obs_frontend_recording_active() then
        elapsed = recorded
    else
        return flash("amber|NOT RECORDING")
    end

    local base = recording and recording:gsub("%.%w+$", "")
        or os.getenv("USERPROFILE") .. "\\Videos\\stream " .. os.date("%Y-%m-%d")
    local path = base .. ".markers.txt"
    if path ~= marks.file then marks.file, marks.last = path, nil end

    local at = math.max(elapsed - LEAD, APART)
    if marks.last and at - marks.last < APART then
        return flash("green|MARKED " .. video_time(marks.last))
    end
    local file = io.open(path, "a")
    if not file then return flash("amber|MARK NOT SAVED") end
    if file:seek("end") == 0 then file:write("0:00:00 Start\n") end
    local scene = (current_scene() or ""):gsub("^%d+ %- ", "")
    file:write(video_time(at), " ", scene, "\n")
    file:close()
    marks.last = at
    flash("green|MARKED " .. video_time(at))
    obs.script_log(obs.LOG_INFO, "marked " .. video_time(at))
end

function move_panel(pressed)
    if pressed then place = PLACES[place] end
end

function turn_panel(pressed)
    if pressed then vertical = not vertical end
end

-- Off when paused, stopped or muted in the mixer. nil without a music source.
local function music_badge()
    local source = obs.obs_get_source_by_name(MUSIC)
    if source == nil then return nil end
    local state = obs.obs_source_media_get_state(source)
    local on = not obs.obs_source_muted(source)
        and state ~= obs.OBS_MEDIA_STATE_PAUSED and state ~= obs.OBS_MEDIA_STATE_STOPPED
    obs.obs_source_release(source)
    return on and "green|MUSIC ON" or "grey|MUSIC OFF"
end

-- The fun fact key, with how many facts fun_facts.lua has left.
local function fact_key()
    local source = obs.obs_get_source_by_name("Fun Fact")
    if source == nil then return nil end
    local private = obs.obs_source_get_private_settings(source)
    local label = "+dim|J Fact"
    if obs.obs_data_has_user_value(private, "left") then
        local left = obs.obs_data_get_int(private, "left")
        label = (left == 0 and "+amber" or "+dim") .. "|J Fact " .. left
    end
    obs.obs_data_release(private)
    obs.obs_source_release(source)
    return label
end

local function has_small_camera(current)
    return current == "03 - Browser" or current == "04 - Terminal" or current == "05 - Files"
end

-- Where the small camera and its name tag cover the window: the frame in
-- corner-frame.html, moved as far as its group is. The captured windows fill the screen
-- from 0,0, so a place in the video is the same place on screen.
local CAMERA = { x = 2070, y = 929, w = 447, h = 497 }

local function camera_line(current)
    if not show_outline or not has_small_camera(current) then return nil end
    local source = obs.obs_get_source_by_name("Shared Camera Group")
    if source == nil then return nil end
    local line
    local item = obs.obs_scene_find_source(obs.obs_scene_from_source(source), "Camera Group")
    if item ~= nil and obs.obs_sceneitem_visible(item) then
        local position = obs.vec2()
        obs.obs_sceneitem_get_pos(item, position)
        line = string.format("@cam|%d|%d|%d|%d", math.floor(CAMERA.x + position.x + 0.5),
                             math.floor(CAMERA.y + position.y + 0.5), CAMERA.w, CAMERA.h)
    end
    obs.obs_source_release(source)
    return line
end

-- The fun fact or "open to" card on screen where viewers see it (fun_facts.lua), so I can read it: which of
-- fact.html's three places, and whether the camera is in the top corner.
local function fact_line(current)
    if not show_fact then return nil end
    local file = io.open(os.getenv("TEMP") .. "\\obs_fun_fact.txt", "r")
    if not file then return nil end
    local ends, kind, text = tonumber(file:read("*l")), file:read("*l"), file:read("*l")
    file:close()
    if not (current and ends and text and text ~= "" and now() < ends) then return nil end
    local place = (current:find("Talk") or current:find("Ending")) and "talk"
        or (current:find("Privacy") or current:find("Starting")) and "page" or "code"
    local top = false
    local source = obs.obs_get_source_by_name("Shared Camera Group")
    if source ~= nil then
        local item = obs.obs_scene_find_source(obs.obs_scene_from_source(source), "Camera Group")
        if item ~= nil then
            local position = obs.vec2()
            obs.obs_sceneitem_get_pos(item, position)
            top = position.y < -457   -- halfway between camera_corner.lua's two places
        end
        obs.obs_source_release(source)
    end
    return string.format("@fact|%s|%d|%s|%s", place, top and 1 or 0, kind, text)
end

-- On Privacy, how long the break has been.
local function break_badge(current, time)
    if not (current and current:find("Privacy")) then
        break_since = nil
        return nil
    end
    break_since = break_since or time
    local s = math.floor((time - break_since) / 1000)
    return string.format("amber|PRIVACY %d:%02d", math.floor(s / 60), s % 60)
end

-- The panel's edge: amber on Privacy, else red while what you do will be seen, live
-- (from the start of the delay countdown) or in a recording.
local function frame_line(on_break)
    if on_break then return "@frame|amber" end
    local recording_now = obs.obs_frontend_recording_active() and not obs.obs_frontend_recording_paused()
    if recording_now or stream.phase == "starting" or stream.phase == "live" then return "@frame|red" end
    return nil
end

-- The Starting page's clock, which restarts when the scene comes on and when the stream
-- is started. The panel's process counts its last seconds down on screen, but only
-- while something is going out.
local function countdown_line(current, time)
    if not (current and current:find("Starting")) then
        starting_end = nil
        return nil
    end
    starting_end = starting_end or time + COUNTDOWN
    local going_out = obs.obs_frontend_recording_active() or stream.phase == "starting" or stream.phase == "live"
    if not (show_countdown and going_out) then return nil end
    local muted = false
    local source = obs.obs_get_source_by_name(MIC)
    if source ~= nil then
        muted = obs.obs_source_muted(source)
        obs.obs_source_release(source)
    end
    return string.format("@count|%.0f|%d|%d", starting_end, muted and 1 or 0, countdown_beeps and 1 or 0)
end

-- Whether viewers see you: the big camera on Talk and Ending, the small one on Browser,
-- Terminal and Files. F8 hides it, except on Ending.
local function camera_badge(current)
    if current == "07 - Ending" then return "green|CAM ON" end
    local scene_name, item_name
    if current == "02 - Talk" then
        scene_name, item_name = current, "Talk Camera + Frame"
    elseif has_small_camera(current) then
        scene_name, item_name = "Shared Camera Group", "Camera Group"
    end
    local shown = false
    if scene_name then
        local source = obs.obs_get_source_by_name(scene_name)
        if source ~= nil then
            local item = obs.obs_scene_find_source(obs.obs_scene_from_source(source), item_name)
            shown = item ~= nil and obs.obs_sceneitem_visible(item)
            obs.obs_source_release(source)
        end
    end
    return shown and "green|CAM ON" or "grey|CAM OFF"
end

-- The second row, lines starting with "+": one entry for each numbered scene, as
-- "01 - Privacy / Break" is on Ctrl+Alt+1. Also says whether the current scene is one.
local function key_row(current, streaming_setup)
    local row, lit = { "+label|Ctrl+Alt" }, false
    for _, name in ipairs(obs.obs_frontend_get_scene_names() or {}) do
        local number, label = name:match("^0*(%d+) %- ([^/]+)")
        if number then
            local colour = "dim"
            if name == current then
                lit = true
                colour = name:find("Privacy") and "amber" or "lit"
            end
            row[#row + 1] = "+" .. colour .. "|" .. number .. " " .. label:gsub("%s+$", "")
        end
    end
    row[#row + 1] = "+dim|M Mic"
    row[#row + 1] = "+dim|B Mark"
    local fact = fact_key()
    if fact then row[#row + 1] = fact end
    if has_small_camera(current) then row[#row + 1] = "+dim|↑ Move cam" end
    row[#row + 1] = "+dim|← → Track"
    row[#row + 1] = "+dim|↓ Music"
    row[#row + 1] = "+dim|8 Move"
    row[#row + 1] = "+dim|9 Turn"
    -- Stop the stream and drop the delay. Only the streaming profile has it bound.
    if streaming_setup then row[#row + 1] = "+panic|End Panic" end
    return row, lit
end

function badge_lines()
    local time = now()
    local elapsed = ticked and time - ticked or 0
    ticked = time
    if obs.obs_frontend_recording_active() then recording = recording_path() or recording end

    local streaming_setup = (obs.obs_frontend_get_current_profile() or ""):find("Streaming") ~= nil
    local lines = { streaming_setup and "blue|STREAM SETUP" or "blue|RECORD SETUP" }
    local function add(badge) if badge then lines[#lines + 1] = badge end end

    add(mic_badge())
    add(camera_badge(current_scene()))
    add(music_badge())
    add(record_badge(elapsed))
    local live, warning = stream_badges(time)
    if streaming_setup or stream.phase ~= "off" then add(live) end

    local current = current_scene()
    add(mic_line(current))
    add(quiet_line(current))
    add(camera_line(current))
    add(fact_line(current))
    local keys, lit = {}, false
    if show_keys then keys, lit = key_row(current, streaming_setup) end
    -- The lit shortcut names the scene; without one, or with the shortcuts put away,
    -- the top row has to.
    local put_away = show_keys and hold_keys
    local on_break = break_badge(current, time)
    if on_break then
        add(on_break)
    elseif not lit or put_away then
        add(scene_badge(current))
    end
    add(frame_line(on_break))
    add(countdown_line(current, time))
    if put_away then add("@keys|hold") end
    if place ~= "center" then add("@place|" .. place) end
    if vertical then add("@vertical") end
    add(warning)
    if time < marks.hide_at then add(marks.flash) end
    for _, key in ipairs(keys) do add(key) end
    return table.concat(lines, "\n")
end

local function write(text)
    local file = io.open(state_file, "w")
    if not file then return end
    file:write(token, "\n", text, "\nend\n")
    file:close()
    last = text
end

function badge_tick()
    local text = badge_lines()
    if text ~= last then write(text) end
end

function badge_event(event)
    local phases = {
        [obs.OBS_FRONTEND_EVENT_STREAMING_STARTING] = "starting",
        [obs.OBS_FRONTEND_EVENT_STREAMING_STARTED] = "live",
        [obs.OBS_FRONTEND_EVENT_STREAMING_STOPPING] = "ending",
        [obs.OBS_FRONTEND_EVENT_STREAMING_STOPPED] = "off",
    }
    local phase = phases[event]
    if not phase then return end
    if phase == "starting" then
        dropped, dropping_until = 0, 0
        pressed_at, recording = now(), nil
        if starting_end then starting_end = now() + COUNTDOWN end
    end
    stream.phase, stream.since = phase, now()
end

function script_description()
    return "Shows setup, mic, recording, stream and scene shortcuts on top of the screen.\n"
        .. "They are not captured by the scenes."
end

function script_defaults(settings)
    obs.obs_data_set_default_bool(settings, "show_keys", true)
    obs.obs_data_set_default_bool(settings, "show_outline", true)
    obs.obs_data_set_default_bool(settings, "show_fact", true)
    obs.obs_data_set_default_bool(settings, "hold_keys", true)
    obs.obs_data_set_default_bool(settings, "show_countdown", true)
    obs.obs_data_set_default_bool(settings, "countdown_beeps", true)
    obs.obs_data_set_default_int(settings, "talking_level", -20)
    obs.obs_data_set_default_int(settings, "quiet_after", 180)
end

function script_properties()
    local properties = obs.obs_properties_create()
    obs.obs_properties_add_bool(properties, "show_keys", "Show the scene shortcuts under the badges")
    obs.obs_properties_add_bool(properties, "hold_keys", "Show them only while I hold Ctrl+Alt")
    obs.obs_properties_add_bool(properties, "show_countdown", "Count down on screen at the end of Starting")
    obs.obs_properties_add_bool(properties, "countdown_beeps", "Beep at 10, 3, 2 and 1")
    obs.obs_properties_add_bool(properties, "show_outline", "Outline on screen where the camera covers the window")
    obs.obs_properties_add_bool(properties, "show_fact", "Show the fun fact on screen too, where viewers see it")
    obs.obs_properties_add_int_slider(properties, "talking_level", "Talking level (dB)", -35, -5, 1)
    obs.obs_properties_add_int_slider(properties, "quiet_after", "Remind me to talk after (seconds of quiet, 0: never)",
                                      0, 600, 10)
    return properties
end

function script_save(settings)
    local keys = obs.obs_hotkey_save(mark_key)
    obs.obs_data_set_array(settings, "mark_key", keys)
    obs.obs_data_array_release(keys)
    keys = obs.obs_hotkey_save(place_key)
    obs.obs_data_set_array(settings, "place_key", keys)
    obs.obs_data_array_release(keys)
    obs.obs_data_set_string(settings, "panel_place", place)
    keys = obs.obs_hotkey_save(turn_key)
    obs.obs_data_set_array(settings, "turn_key", keys)
    obs.obs_data_array_release(keys)
    obs.obs_data_set_bool(settings, "panel_vertical", vertical)
end

function script_update(settings)
    show_keys = obs.obs_data_get_bool(settings, "show_keys")
    show_outline = obs.obs_data_get_bool(settings, "show_outline")
    show_fact = obs.obs_data_get_bool(settings, "show_fact")
    hold_keys = obs.obs_data_get_bool(settings, "hold_keys")
    show_countdown = obs.obs_data_get_bool(settings, "show_countdown")
    countdown_beeps = obs.obs_data_get_bool(settings, "countdown_beeps")
    talking_level = obs.obs_data_get_int(settings, "talking_level")
    quiet_after = obs.obs_data_get_int(settings, "quiet_after")
end

-- Ctrl+Alt with the given keys until others are chosen under Settings > Hotkeys.
local function register_key(settings, name, saved, label, callback, defaults)
    local hotkey = obs.obs_hotkey_register_frontend(name, label, callback)
    local keys
    if obs.obs_data_has_user_value(settings, saved) then
        keys = obs.obs_data_get_array(settings, saved)
    else
        keys = obs.obs_data_array_create()
        for _, default in ipairs(defaults) do
            local key = obs.obs_data_create()
            obs.obs_data_set_bool(key, "control", true)
            obs.obs_data_set_bool(key, "alt", true)
            obs.obs_data_set_string(key, "key", default)
            obs.obs_data_array_push_back(keys, key)
            obs.obs_data_release(key)
        end
    end
    obs.obs_hotkey_load(hotkey, keys)
    obs.obs_data_array_release(keys)
    return hotkey
end

function script_load(settings)
    mark_key = register_key(settings, "mark_moment", "mark_key", "Mark this moment", mark_moment,
                            { "OBS_KEY_B" })
    place_key = register_key(settings, "move_panel", "place_key", "Move the status panel", move_panel,
                             { "OBS_KEY_8", "OBS_KEY_NUM8" })
    turn_key = register_key(settings, "turn_panel", "turn_key", "Turn the status panel", turn_panel,
                            { "OBS_KEY_9", "OBS_KEY_NUM9" })
    vertical = obs.obs_data_get_bool(settings, "panel_vertical")
    -- Read here only: script_update also runs on a property change, with the values last saved.
    local saved = obs.obs_data_get_string(settings, "panel_place")
    place = PLACES[saved] and saved or "center"
    state_file = os.getenv("TEMP") .. "\\obs_status_badges.txt"
    -- A new token makes badges left over from an earlier load close themselves.
    token = tostring(os.time()) .. "." .. tostring(now())
    write("")
    local params = string.format('-NoProfile -WindowStyle Hidden -File "%sstatus_badges.ps1" '
        .. '-ObsPid %d -StateFile "%s" -Token %s',
        script_path(), tonumber(ffi.C.GetCurrentProcessId()), state_file, token)
    ffi.load("shell32").ShellExecuteA(nil, "open", "powershell.exe", params, nil, 0) -- 0: hidden
    obs.obs_frontend_add_event_callback(badge_event)
    obs.timer_add(badge_tick, 200)
end

function script_unload()
    if not token then return end
    local file = io.open(state_file, "w")
    if file then
        file:write("quit\nend\n")
        file:close()
    end
end
