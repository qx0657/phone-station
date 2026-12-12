local obs = obslua

local control_path = ""
local status_path = ""
local current_token = nil
local current_window = nil
local current_source = nil
local current_item = nil
local attempted_start = false
local became_active = false
local rejected = false
local source_ready = false
local last_status = ""
local last_status_time = 0
local source_started_at = 0

local function write_status(token, state)
    local now = os.time()
    local value = token .. " " .. state
    if value == last_status and now == last_status_time then return end
    local temporary = status_path .. ".tmp"
    local file = io.open(temporary, "w")
    if not file then return end
    file:write(value .. " " .. tostring(now) .. "\n")
    file:close()
    if os.rename(temporary, status_path) then
        last_status, last_status_time = value, now
    end
end

local function end_session()
    if attempted_start and obs.obs_frontend_virtualcam_active() then
        obs.obs_frontend_stop_virtualcam()
    end
    if current_source then
        if current_item then
            obs.obs_sceneitem_remove(current_item)
            obs.obs_sceneitem_release(current_item)
        end
        obs.obs_source_remove(current_source)
        obs.obs_source_release(current_source)
    end
    current_token = nil
    current_window = nil
    current_source = nil
    current_item = nil
    attempted_start = false
    became_active = false
    rejected = false
    source_ready = false
    source_started_at = 0
end

local function release_source()
    if current_item then
        obs.obs_sceneitem_remove(current_item)
        obs.obs_sceneitem_release(current_item)
    end
    if current_source then
        obs.obs_source_remove(current_source)
        obs.obs_source_release(current_source)
    end
    current_source = nil
    current_item = nil
    current_window = nil
    source_ready = false
end

-- Window 0 keeps this virtual camera and means the phone preview is changing.
local function read_request()
    local file = io.open(control_path, "r")
    if not file then return nil end
    local line = file:read("*l") or ""
    file:close()
    local token, window_text, expires_text = line:match("^(%x+) (%d+) (%d+)$")
    local window, expires = tonumber(window_text), tonumber(expires_text)
    if not token or window == nil or expires == nil or expires < os.time() then
        return nil
    end
    return token, window
end

local function attach_window(window)
    release_source()
    local scene_source = obs.obs_get_source_by_name("手机工位摄像头")
    if not scene_source then return false end
    local scene = obs.obs_scene_from_source(scene_source)
    if not scene then
        obs.obs_source_release(scene_source)
        return false
    end
    local settings = obs.obs_data_create()
    obs.obs_data_set_int(settings, "type", 1)
    obs.obs_data_set_int(settings, "window", window)
    obs.obs_data_set_bool(settings, "show_cursor", false)
    current_source = obs.obs_source_create("screen_capture", "手机工位摄像头画面", settings, nil)
    obs.obs_data_release(settings)
    if current_source then
        source_started_at = os.time()
        obs.obs_source_set_muted(current_source, true)
        current_item = obs.obs_scene_add(scene, current_source)
        if current_item then obs.obs_sceneitem_addref(current_item) end
        local video = obs.obs_video_info()
        if current_item and obs.obs_get_video_info(video) then
            local bounds = obs.vec2()
            bounds.x, bounds.y = video.base_width, video.base_height
            obs.obs_sceneitem_set_bounds_type(current_item, obs.OBS_BOUNDS_SCALE_INNER)
            obs.obs_sceneitem_set_bounds_alignment(current_item, 0)
            obs.obs_sceneitem_set_bounds(current_item, bounds)
        end
        current_window = window
    end
    obs.obs_source_release(scene_source)
    return current_source ~= nil and current_item ~= nil
end

local function tick()
    local token, window = read_request()
    if not token then
        if current_token then end_session() end
        write_status("-", "idle")
        return
    end

    if window == 0 then
        if current_token ~= token then
            if current_token then end_session() end
            current_token = token
        end
        if current_source then release_source() end
        write_status(token, "switching")
        return
    end

    if token ~= current_token then
        end_session()
        current_token = token
        if obs.obs_frontend_virtualcam_active() then
            rejected = true
            write_status(token, "busy")
            return
        end
        local previous = obs.obs_get_source_by_name("手机工位摄像头画面")
        if previous then
            obs.obs_source_remove(previous)
            obs.obs_source_release(previous)
        end
        if not attach_window(window) then
            rejected = true
            write_status(token, "missing")
            return
        end
    elseif window ~= current_window then
        if rejected then return end
        if not attach_window(window) then
            rejected = true
            write_status(token, "missing")
            return
        end
    end

    if rejected then return end
    if not source_ready then
        if not current_source
            or obs.obs_source_get_width(current_source) == 0
            or obs.obs_source_get_height(current_source) == 0 then
            write_status(token, became_active and "switching" or "waiting")
            -- ScreenCaptureKit can publish a new window after OBS has already
            -- taken its window snapshot. Recreate the source without dropping
            -- a virtual camera that is already running.
            if current_window and os.time() - source_started_at >= 2 then
                local retry = current_window
                if not attach_window(retry) then
                    rejected = true
                    write_status(token, "missing")
                end
            end
            return
        end
        source_ready = true
    end
    if not attempted_start then
        attempted_start = true
        obs.obs_frontend_start_virtualcam()
    end
    if obs.obs_frontend_virtualcam_active() then
        became_active = true
        write_status(token, "running")
    elseif became_active then
        rejected = true
        write_status(token, "stopped")
    else
        write_status(token, "starting")
    end
end

function script_load(settings)
    control_path = obs.obs_data_get_string(settings, "control_path")
    status_path = obs.obs_data_get_string(settings, "status_path")
    if control_path ~= "" and status_path ~= "" then
        obs.timer_add(tick, 300)
    end
end

function script_unload()
    obs.timer_remove(tick)
    end_session()
end
