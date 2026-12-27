-- Moves the small camera between the bottom right corner and the top right one
-- (Ctrl+Alt+Up), for when it covers something at the bottom of the window. OBS
-- saves where it is, so it stays there until the next press.
obs = obslua

-- The Browser, Terminal and Files scenes all show this one, so they move together.
local SCENE, ITEM = "Shared Camera Group", "Camera Group"
-- How far the group is moved up, so the frame or its name tag sits on OBS's outer safe
-- area line (50 px from the edge). The scene has it 47 px to the left, 90 from the side.
local BOTTOM, TOP = -36, -878
local move_key = nil

function move_camera(pressed)
    if not pressed then return end
    local source = obs.obs_get_source_by_name(SCENE)
    if source == nil then return end
    local item = obs.obs_scene_find_source(obs.obs_scene_from_source(source), ITEM)
    if item ~= nil then
        local position = obs.vec2()
        obs.obs_sceneitem_get_pos(item, position)
        position.y = position.y < (TOP + BOTTOM) / 2 and BOTTOM or TOP
        obs.obs_sceneitem_set_pos(item, position)
    end
    obs.obs_source_release(source)
end

function script_description()
    return "Moves the small camera between the bottom and top right corners.\n"
        .. "Ctrl+Alt+Up, or the key set under Settings > Hotkeys."
end

function script_save(settings)
    local keys = obs.obs_hotkey_save(move_key)
    obs.obs_data_set_array(settings, "move_key", keys)
    obs.obs_data_array_release(keys)
end

-- Ctrl+Alt+Up until another key is chosen under Settings > Hotkeys.
function script_load(settings)
    move_key = obs.obs_hotkey_register_frontend("move_camera", "Move the small camera", move_camera)
    local keys
    if obs.obs_data_has_user_value(settings, "move_key") then
        keys = obs.obs_data_get_array(settings, "move_key")
    else
        keys = obs.obs_data_array_create()
        local key = obs.obs_data_create()
        obs.obs_data_set_bool(key, "control", true)
        obs.obs_data_set_bool(key, "alt", true)
        obs.obs_data_set_string(key, "key", "OBS_KEY_UP")
        obs.obs_data_array_push_back(keys, key)
        obs.obs_data_release(key)
    end
    obs.obs_hotkey_load(move_key, keys)
    obs.obs_data_array_release(keys)
end
