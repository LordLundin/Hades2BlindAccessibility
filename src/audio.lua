-- Audio Manager - Lua interface for FMOD audio playback
-- Provides controllable audio with volume, 3D positioning, and looping

local AudioManager = {}
AudioManager.__index = AudioManager

function AudioManager.new()
    local self = setmetatable({}, AudioManager)

    -- Path to h2a_audio_manager.exe
    self.plugin_root = rom.path.combine(_PLUGIN.plugins_mod_folder_path, "..")
    self.manager_exe = rom.path.combine(self.plugin_root, "h2a_audio_manager.exe")
    self.work_dir = rom.path.combine(self.plugin_root, "src")
    self.log_path = rom.path.combine(self.plugin_root, "audio_debug.log")

    -- io.popen handle
    self.process = nil
    self.initialized = false

    -- Get audio driver from config, default to 0 if not set or -1
    self.driver = 0
    if config and config.AudioDriver and config.AudioDriver >= 0 then
        self.driver = config.AudioDriver
    end

    -- Log the actual paths for debugging
    rom.log.info("AudioManager paths:")
    rom.log.info("  _PLUGIN.plugins_mod_folder_path: " .. tostring(_PLUGIN.plugins_mod_folder_path))
    rom.log.info("  plugin_root: " .. tostring(self.plugin_root))

    rom.log.info("AudioManager: Created (manager: " .. self.manager_exe .. ", driver: " .. self.driver .. ")")

    return self
end

function AudioManager:start()
    rom.log.info("AudioManager:start() - BEGIN")

    if self.process then
        rom.log.warning("AudioManager: Already running")
        return false
    end

    -- Log the command we're about to run
    -- Use cmd /c to properly handle stderr redirection on Windows
    local cmd = string.format('cmd /c "%s 2> %s"', self.manager_exe, self.log_path)
    rom.log.info("AudioManager: About to execute command: " .. cmd)
    rom.log.info("AudioManager: manager_exe exists: " .. tostring(rom.path.exists(self.manager_exe)))
    rom.log.info("AudioManager: log_path: " .. self.log_path)

    -- Start the audio manager process
    rom.log.info("AudioManager: Calling io.popen...")
    self.process = io.popen(cmd, "w")
    rom.log.info("AudioManager: io.popen returned: " .. tostring(self.process))

    if not self.process then
        rom.log.error("AudioManager: Failed to start process - io.popen returned nil")
        return false
    end


    rom.log.info("AudioManager: Process started (driver " .. self.driver .. ", stderr -> audio_debug.log)")

    -- Test if process is alive by writing a test command
    rom.log.info("AudioManager: Testing if process is alive...")
    local write_ok, write_err = pcall(function()
        self.process:write("TEST\n")
        self.process:flush()
    end)
    if not write_ok then
        rom.log.error("AudioManager: Process appears dead - write failed: " .. tostring(write_err))
        self.process = nil
        return false
    end
    rom.log.info("AudioManager: Process appears alive (write succeeded)")

    -- Initialize FMOD with specific driver
    local init_cmd = string.format("INIT 64 %d", self.driver)
    rom.log.info("AudioManager: Sending INIT command: " .. init_cmd)
    local result = self:send_command(init_cmd)
    rom.log.info("AudioManager: INIT result: " .. tostring(result))

    rom.log.info("AudioManager:start() - END")
    return result
end

function AudioManager:send_command(cmd)
    rom.log.debug("AudioManager:send_command() - BEGIN: " .. cmd)

    if not self.process then
        rom.log.error("AudioManager: No process running (process is nil)")
        return false
    end

    -- Send command with error handling
    rom.log.debug("AudioManager: Writing command to pipe: " .. cmd)
    local write_success, write_error = pcall(function()
        self.process:write(cmd .. "\n")
    end)

    if not write_success then
        rom.log.error("AudioManager: Failed to write command: " .. tostring(write_error))
        return false
    end

    rom.log.debug("AudioManager: Flushing pipe...")
    local flush_success, flush_error = pcall(function()
        self.process:flush()
    end)

    if not flush_success then
        rom.log.error("AudioManager: Failed to flush: " .. tostring(flush_error))
        return false
    end

    rom.log.debug("AudioManager: Command sent successfully: " .. cmd)
    rom.log.debug("AudioManager:send_command() - END")
    return true
end

function AudioManager:load(source_id, filename, is_3d)
    rom.log.info("AudioManager:load() - BEGIN")
    rom.log.info("  source_id: " .. tostring(source_id))
    rom.log.info("  filename: " .. tostring(filename))
    rom.log.info("  is_3d: " .. tostring(is_3d))

    if is_3d == nil then is_3d = false end

    local is_3d_str = is_3d and "true" or "false"
    local command = "LOAD " .. source_id .. " " .. filename .. " " .. is_3d_str
    rom.log.info("  Full LOAD command: " .. command)

    local result = self:send_command(command)
    rom.log.info("AudioManager:load() - END, result: " .. tostring(result))
    return result
end

function AudioManager:play(source_id, x, y, z, volume, looping, bypass_master, min_dist, max_dist)
    rom.log.info("AudioManager:play() - BEGIN")
    rom.log.info("  source_id: " .. tostring(source_id))

    x = x or 0.0
    y = y or 0.0
    z = z or 0.0
    volume = volume or 1.0
    looping = looping or false
    bypass_master = bypass_master or false
    min_dist = min_dist or 1.0
    max_dist = max_dist or 100.0

    rom.log.info("  position: " .. string.format("(%.2f, %.2f, %.2f)", x, y, z))
    rom.log.info("  volume: " .. tostring(volume))
    rom.log.info("  looping: " .. tostring(looping))
    rom.log.info("  bypass_master: " .. tostring(bypass_master))
    rom.log.info("  distance: " .. tostring(min_dist) .. "-" .. tostring(max_dist))

    local looping_str = looping and "true" or "false"
    local bypass_str = bypass_master and "true" or "false"
    local command = string.format("PLAY %s %.2f %.2f %.2f %.2f %s %s %.2f %.2f",
        source_id, x, y, z, volume, looping_str, bypass_str, min_dist, max_dist)
    rom.log.info("  Full PLAY command: " .. command)

    local result = self:send_command(command)
    rom.log.info("AudioManager:play() - END, result: " .. tostring(result))
    return result
end

function AudioManager:play_simple(source_id, volume)
    volume = volume or 1.0
    return self:play(source_id, 0, 0, 0, volume, false)
end

function AudioManager:stop(source_id)
    return self:send_command("STOP " .. source_id)
end

function AudioManager:set_pitch(source_id, pitch)
    pitch = pitch or 1.0
    return self:send_command(string.format("PITCH %s %.2f", source_id, pitch))
end

function AudioManager:set_source_volume(source_id, volume)
    volume = volume or 1.0
    return self:send_command(string.format("SETVOL %s %.2f", source_id, volume))
end

function AudioManager:seek(source_id, position_ms)
    return self:send_command(string.format("SEEK %s %d", source_id, position_ms))
end

function AudioManager:set_pan(source_id, pan)
    -- Pan: -1.0 = left, 0.0 = center, 1.0 = right (2D sounds only)
    pan = pan or 0.0
    local command = string.format("PAN %s %.2f", source_id, pan)
    rom.log.info("AudioManager:set_pan() - Sending: " .. command)
    local result = self:send_command(command)
    rom.log.info("AudioManager:set_pan() - Result: " .. tostring(result))
    return result
end

function AudioManager:set_master_volume(volume)
    return self:send_command(string.format("VOLUME %.2f", volume))
end

function AudioManager:set_listener_position(x, y, z, forward_x, forward_y, forward_z, up_x, up_y, up_z)
    -- Set listener (player) position and optionally orientation in 3D space
    -- This is used for 3D spatial audio positioning with HRTF binaural processing
    -- IMPORTANT: forward and up vectors must be perpendicular!
    x = x or 0.0
    y = y or 0.0
    z = z or 0.0

    if forward_x and forward_y and forward_z then
        -- Include orientation (with up vector if provided)
        up_x = up_x or 0.0
        up_y = up_y or 0.0
        up_z = up_z or 1.0  -- Default up is Z-axis (perpendicular to XY plane)
        return self:send_command(string.format("LISTENER %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f %.2f",
            x, y, z, forward_x, forward_y, forward_z, up_x, up_y, up_z))
    else
        -- Position only
        return self:send_command(string.format("LISTENER %.2f %.2f %.2f", x, y, z))
    end
end

function AudioManager:update_source_position(source_id, x, y, z)
    -- Update the position of a playing 3D sound source
    x = x or 0.0
    y = y or 0.0
    z = z or 0.0
    return self:send_command(string.format("UPDATEPOS %s %.2f %.2f %.2f", source_id, x, y, z))
end

function AudioManager:set_distance(source_id, min_dist, max_dist)
    -- Set the 3D distance parameters for a playing sound
    -- min_dist: Distance at which sound is at full volume
    -- max_dist: Distance at which sound reaches minimum volume (silence for linear rolloff)
    min_dist = min_dist or 1.0
    max_dist = max_dist or 100.0
    return self:send_command(string.format("SETDISTANCE %s %.2f %.2f", source_id, min_dist, max_dist))
end

function AudioManager:set_rolloff(source_id, mode)
    -- Set the rolloff mode for a 3D sound
    -- mode: "linear", "logarithmic", "linearsquared", "inverse", "inversetapered"
    -- linear: Volume decreases linearly, reaches silence at max_distance (clearest for accessibility)
    -- logarithmic: Default FMOD behavior, more realistic but harder to judge distance
    mode = mode or "linear"
    return self:send_command(string.format("SETROLLOFF %s %s", source_id, mode))
end

function AudioManager:update()
    return self:send_command("UPDATE")
end

function AudioManager:pause()
    return self:send_command("PAUSE")
end

function AudioManager:resume()
    return self:send_command("RESUME")
end

function AudioManager:reset()
    rom.log.info("AudioManager:reset() - Killing and restarting audio process")

    -- Kill the current process
    if self.process then
        self:send_command("QUIT")
        self.process:close()
        self.process = nil
    end

    -- Small delay to ensure process is dead
    -- Note: Can't use wait() here as this isn't a coroutine

    -- Restart the process
    local cmd = string.format('cmd /c "%s 2> %s"', self.manager_exe, self.log_path)
    self.process = io.popen(cmd, "w")

    if not self.process then
        rom.log.error("AudioManager:reset() - Failed to restart process")
        return false
    end

    -- Reinitialize FMOD
    local init_cmd = string.format("INIT 64 %d", self.driver)
    local result = self:send_command(init_cmd)

    rom.log.info("AudioManager:reset() - Process restarted, INIT result: " .. tostring(result))
    return result
end

function AudioManager:shutdown()
    if self.process then
        self:send_command("QUIT")
        self.process:close()
        self.process = nil
        rom.log.info("AudioManager: Shutdown complete")
    end
end

-- Global audio manager instance (preserve existing on hot-reload)
public.audio_manager = public.audio_manager or nil

-- Initialize audio manager on mod load
local function init_audio()
    if public.audio_manager then
        rom.log.warning("Audio: Manager already initialized")
        return
    end

    public.audio_manager = AudioManager.new()

    if public.audio_manager:start() then
        rom.log.info("Audio: Manager initialized successfully")
    else
        rom.log.error("Audio: Failed to initialize manager")
        public.audio_manager = nil
    end
end

-- Cleanup on mod unload
local function cleanup_audio()
    if public.audio_manager then
        public.audio_manager:shutdown()
        public.audio_manager = nil
    end
end

-- Auto-initialize
init_audio()

-- Export public API
--
-- Usage examples:
--   2D Audio (UI sounds, notifications):
--     public.audio.load("beep", "data/sounds/beep.wav", false)  -- is_3d = false
--     public.audio.play_simple("beep", 1.0)                      -- volume = 1.0
--     public.audio.set_pan("beep", -0.5)                         -- pan left
--
--   3D Audio (positional sounds with HRTF binaural processing):
--     public.audio.load("ambient", "data/sounds/ambient.wav", true)  -- is_3d = true
--     public.audio.play("ambient", x, y, z, 0.8, true)               -- pos, volume, looping
--     public.audio.set_listener_position(player_x, player_y, 0)      -- set listener pos
--     public.audio.update_source_position("ambient", new_x, new_y, 0) -- update sound pos
--
--   Pitch/Seek:
--     public.audio.set_pitch("beep", 1.5)  -- 1.5x pitch (higher)
--     public.audio.seek("ambient", 5000)   -- seek to 5 seconds
public.audio = {
    load = function(...)
        if public.audio_manager then
            return public.audio_manager:load(...)
        end
        return false
    end,

    play = function(...)
        if public.audio_manager then
            return public.audio_manager:play(...)
        end
        return false
    end,

    play_simple = function(...)
        if public.audio_manager then
            return public.audio_manager:play_simple(...)
        end
        return false
    end,

    stop = function(...)
        if public.audio_manager then
            return public.audio_manager:stop(...)
        end
        return false
    end,

    set_pitch = function(...)
        if public.audio_manager then
            return public.audio_manager:set_pitch(...)
        end
        return false
    end,

    set_source_volume = function(...)
        if public.audio_manager then
            return public.audio_manager:set_source_volume(...)
        end
        return false
    end,

    seek = function(...)
        if public.audio_manager then
            return public.audio_manager:seek(...)
        end
        return false
    end,

    set_pan = function(...)
        if public.audio_manager then
            return public.audio_manager:set_pan(...)
        end
        return false
    end,

    set_volume = function(...)
        if public.audio_manager then
            return public.audio_manager:set_master_volume(...)
        end
        return false
    end,

    update = function()
        if public.audio_manager then
            return public.audio_manager:update()
        end
        return false
    end,

    pause = function()
        if public.audio_manager then
            return public.audio_manager:pause()
        end
        return false
    end,

    resume = function()
        if public.audio_manager then
            return public.audio_manager:resume()
        end
        return false
    end,

    set_listener_position = function(...)
        if public.audio_manager then
            return public.audio_manager:set_listener_position(...)
        end
        return false
    end,

    update_source_position = function(...)
        if public.audio_manager then
            return public.audio_manager:update_source_position(...)
        end
        return false
    end,

    set_distance = function(...)
        if public.audio_manager then
            return public.audio_manager:set_distance(...)
        end
        return false
    end,

    set_rolloff = function(...)
        if public.audio_manager then
            return public.audio_manager:set_rolloff(...)
        end
        return false
    end,

    reset = function()
        if public.audio_manager then
            return public.audio_manager:reset()
        end
        return false
    end,

    shutdown = cleanup_audio
}

rom.log.info("Audio module loaded")
