-- Pauses the music once nothing is going out any more: the recording and the stream
-- have both stopped. The next recording or stream starts it again, but only if it was
-- paused here: music you paused yourself stays paused.
obs = obslua

local MUSIC = "Music"
local streaming = false       -- from Start Streaming to Stop Streaming
local ours = false            -- paused by this script, and still to be started again
local seen_paused = false     -- pausing takes a moment to show

local function with_music(use)
    local source = obs.obs_get_source_by_name(MUSIC)
    if source == nil then return end
    use(source, obs.obs_source_media_get_state(source))
    obs.obs_source_release(source)
end

local function pause()
    with_music(function(source, state)
        if state ~= obs.OBS_MEDIA_STATE_PLAYING then return end
        obs.obs_source_media_play_pause(source, true)
        ours, seen_paused = true, false
    end)
end

local function resume()
    if not ours then return end
    ours = false
    with_music(function(source, state)
        if state == obs.OBS_MEDIA_STATE_PAUSED then obs.obs_source_media_play_pause(source, false) end
    end)
end

-- Ctrl+Alt+Down after a pause from here: from then on the music is yours again.
function music_tick()
    if not ours then return end
    with_music(function(_, state)
        if state == obs.OBS_MEDIA_STATE_PAUSED then
            seen_paused = true
        elseif seen_paused and state == obs.OBS_MEDIA_STATE_PLAYING then
            ours = false
        end
    end)
end

function music_event(event)
    if event == obs.OBS_FRONTEND_EVENT_STREAMING_STARTING then
        streaming = true
        resume()
    elseif event == obs.OBS_FRONTEND_EVENT_RECORDING_STARTING then
        resume()
    elseif event == obs.OBS_FRONTEND_EVENT_STREAMING_STOPPING then
        streaming = false
        if not obs.obs_frontend_recording_active() then pause() end
    elseif event == obs.OBS_FRONTEND_EVENT_RECORDING_STOPPED then
        -- A stream that failed to start sends no stop event, so ask OBS as well.
        if not (streaming and obs.obs_frontend_streaming_active()) then pause() end
    end
end

function script_description()
    return "Pauses the music when both recording and stream have stopped, and starts it "
        .. "again with the next one."
end

function script_load()
    obs.obs_frontend_add_event_callback(music_event)
    obs.timer_add(music_tick, 500)
end
