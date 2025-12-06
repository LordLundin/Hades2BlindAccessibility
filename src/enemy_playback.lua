-- Enemy Playback - 3D spatial audio for enemy positioning
-- Uses FMOD's HRTF binaural processing for realistic directional sound

local EnemyPlayback = {}

-- ============================================================================
-- CONFIGURATION - Adjust these values to tune the audio behavior
-- ============================================================================

-- Debug/Testing
local TEST_AUDIO = false           -- Keep playing audio at last enemy position even when no enemies alive
local DEBUG_LOGGING = true         -- Enable verbose logging (set false for production)
local DEBUG_DUMP_INTERVAL = 2      -- Seconds between debug dumps (when DEBUG_LOGGING is true)

-- Update frequency
local UPDATE_INTERVAL = 0.05       -- Seconds between updates (0.05 = 50ms = 20Hz)
EnemyPlayback.UPDATE_INTERVAL = UPDATE_INTERVAL  -- Exposed for main.lua

-- Coordinate conversion
-- Game coords are in thousands, FMOD expects meters
local COORD_SCALE = 0.01           -- Scale factor: game units -> FMOD meters

-- Audio playback
local AUDIO_VOLUME = 1.0           -- Base volume for enemy audio (0.0 - 1.0)
local AUDIO_LOOPING = true         -- Whether enemy audio loops
local AUDIO_BYPASS_MASTER = true   -- Bypass game's master volume

-- Pitch modulation for front/behind differentiation
local PITCH_FRONT = 1.0            -- Pitch when enemy is in front (north)
local PITCH_BEHIND = 0.7           -- Pitch when enemy is behind (south)

-- 3D Distance parameters (affects volume falloff with distance)
local MIN_DISTANCE = 1.0           -- Distance at which sound is at full volume (FMOD meters)
local MAX_DISTANCE = 50.0          -- Distance at which sound reaches silence (FMOD meters)
                                   -- Note: With COORD_SCALE=0.01, 50 FMOD meters = 5000 game units

-- Rolloff mode: how volume decreases with distance
-- Options: "linear", "logarithmic", "linearsquared", "inverse", "inversetapered"
local ROLLOFF_MODE = "linear"      -- Linear is clearest for accessibility - silence at max_distance

-- Listener orientation (which way the player "faces" for audio purposes)
-- In Hades 2, north is negative Y on screen
-- IMPORTANT: Forward and Up vectors must be perpendicular for FMOD
local LISTENER_FORWARD_X = 0.0
local LISTENER_FORWARD_Y = -1.0    -- Facing north (up on screen)
local LISTENER_FORWARD_Z = 0.0
-- Up vector must be perpendicular to forward - since forward is along Y, up is along Z
local LISTENER_UP_X = 0.0
local LISTENER_UP_Y = 0.0
local LISTENER_UP_Z = 1.0          -- Z-up (perpendicular to forward)

-- ============================================================================
-- STATE
-- ============================================================================

local current_closest_enemy = nil  -- ObjectId of the currently tracked enemy
local last_enemy_location = nil    -- For TEST_AUDIO mode - last known enemy position
local audio_source_id = "closest_enemy"
local audio_loaded = false

-- ============================================================================
-- COORDINATE CONVERSION
-- ============================================================================

-- Hades 2's isometric 2D -> FMOD's 3D space
-- We map: game X -> FMOD X, game Y -> FMOD Y, Z = 0 (flat 2D plane)
local function game_to_3d(game_x, game_y)
    return game_x * COORD_SCALE, game_y * COORD_SCALE, 0.0
end

-- Calculate distance squared between two points (faster than sqrt for comparison)
local function distance_sq(x1, y1, x2, y2)
    local dx = x2 - x1
    local dy = y2 - y1
    return dx * dx + dy * dy
end

-- Dump table keys (one level deep)
local function dump_keys(t, name)
    if type(t) ~= "table" then
        rom.log.info("DUMP " .. name .. " = " .. tostring(t))
        return
    end
    rom.log.info("DUMP " .. name .. " keys:")
    for k, v in pairs(t) do
        local vtype = type(v)
        local vstr = tostring(v)
        if vtype == "number" or vtype == "string" or vtype == "boolean" then
            vstr = tostring(v)
        elseif vtype == "table" then
            vstr = "table"
        end
        rom.log.info("  " .. tostring(k) .. " = " .. vstr .. " (" .. vtype .. ")")
    end
end

-- Comprehensive debug dump - runs at DEBUG_DUMP_INTERVAL
local last_dump_time = 0
local function debug_dump()
    if not DEBUG_LOGGING then return end

    local now = os.time()
    if now - last_dump_time < DEBUG_DUMP_INTERVAL then return end
    last_dump_time = now

    rom.log.info("=== COMPREHENSIVE DEBUG DUMP ===")

    -- 1. ActiveEnemies global
    rom.log.info("--- ActiveEnemies ---")
    if ActiveEnemies then
        local count = 0
        for id, enemy in pairs(ActiveEnemies) do
            count = count + 1
            local name = enemy.Name or "?"
            local dtype = enemy.DamageType or "?"
            local oid = enemy.ObjectId or "?"
            local alive = "?"
            if enemy.ObjectId then
                alive = tostring(IsAlive({ Id = enemy.ObjectId }))
            end
            rom.log.info("  [" .. tostring(id) .. "] Name=" .. name .. " DamageType=" .. dtype .. " ObjectId=" .. tostring(oid) .. " IsAlive=" .. alive)
        end
        rom.log.info("  Total: " .. count)
    else
        rom.log.info("  NIL")
    end

    -- 2. Encounter.ActiveSpawns
    rom.log.info("--- Encounter.ActiveSpawns ---")
    if CurrentRun and CurrentRun.CurrentRoom and CurrentRun.CurrentRoom.Encounter then
        local enc = CurrentRun.CurrentRoom.Encounter
        if enc.ActiveSpawns then
            local count = 0
            for id, spawn in pairs(enc.ActiveSpawns) do
                count = count + 1
                local stype = type(spawn)
                if stype == "table" then
                    local name = spawn.Name or "?"
                    local oid = spawn.ObjectId or "?"
                    local alive = "?"
                    if spawn.ObjectId then
                        alive = tostring(IsAlive({ Id = spawn.ObjectId }))
                    end
                    rom.log.info("  [" .. tostring(id) .. "] Name=" .. name .. " ObjectId=" .. tostring(oid) .. " IsAlive=" .. alive)
                else
                    rom.log.info("  [" .. tostring(id) .. "] = " .. tostring(spawn) .. " (" .. stype .. ")")
                end
            end
            rom.log.info("  Total: " .. count)
        else
            rom.log.info("  NIL")
        end
    else
        rom.log.info("  No Encounter")
    end

    -- 3. RequiredKillEnemies global (if exists)
    rom.log.info("--- RequiredKillEnemies ---")
    if RequiredKillEnemies then
        local count = 0
        for id, enemy in pairs(RequiredKillEnemies) do
            count = count + 1
            rom.log.info("  [" .. tostring(id) .. "] = " .. tostring(enemy))
        end
        rom.log.info("  Total: " .. count)
    else
        rom.log.info("  NIL")
    end

    -- 4. MapState.ActiveEnemies (if exists)
    rom.log.info("--- MapState.ActiveEnemies ---")
    if MapState and MapState.ActiveEnemies then
        local count = 0
        for id, enemy in pairs(MapState.ActiveEnemies) do
            count = count + 1
            local name = "?"
            if type(enemy) == "table" then name = enemy.Name or "?" end
            rom.log.info("  [" .. tostring(id) .. "] = " .. tostring(name))
        end
        rom.log.info("  Total: " .. count)
    else
        rom.log.info("  NIL")
    end

    -- 5. SessionMapState.ActiveEnemies (if exists)
    rom.log.info("--- SessionMapState.ActiveEnemies ---")
    if SessionMapState and SessionMapState.ActiveEnemies then
        local count = 0
        for id, enemy in pairs(SessionMapState.ActiveEnemies) do
            count = count + 1
            local name = "?"
            if type(enemy) == "table" then name = enemy.Name or "?" end
            rom.log.info("  [" .. tostring(id) .. "] = " .. tostring(name))
        end
        rom.log.info("  Total: " .. count)
    else
        rom.log.info("  NIL")
    end

    -- 6. Encounter keys that might have enemy IDs
    rom.log.info("--- Encounter enemy-related keys ---")
    if CurrentRun and CurrentRun.CurrentRoom and CurrentRun.CurrentRoom.Encounter then
        local enc = CurrentRun.CurrentRoom.Encounter
        local keys_to_check = {"SpawnedUnitIds", "ActiveEnemyIds", "EnemyIds", "RequiredKillIds", "NonBlockingEnemyIds", "SpawnedIds"}
        for _, key in ipairs(keys_to_check) do
            if enc[key] then
                rom.log.info("  " .. key .. ":")
                if type(enc[key]) == "table" then
                    for i, v in pairs(enc[key]) do
                        rom.log.info("    [" .. tostring(i) .. "] = " .. tostring(v))
                    end
                else
                    rom.log.info("    " .. tostring(enc[key]))
                end
            end
        end
    end

    rom.log.info("=== END DUMP ===")
end

-- Get all active enemies in the current room
local function get_active_enemies()
    -- Run debug dump
    debug_dump()

    local enemies = {}

    -- Use ActiveEnemies filtered by DamageType == "Enemy"
    if ActiveEnemies then
        for id, enemy in pairs(ActiveEnemies) do
            if type(enemy) == "table"
               and enemy.ObjectId
               and enemy.DamageType == "Enemy"
               and IsAlive({ Id = enemy.ObjectId }) then
                table.insert(enemies, enemy)
            end
        end
    end

    return enemies
end

-- Find the closest enemy to the player
local function find_closest_enemy()
    if DEBUG_LOGGING then rom.log.info("EnemyPlayback: find_closest_enemy() called") end

    if not CurrentRun or not CurrentRun.Hero or not CurrentRun.Hero.ObjectId then
        if DEBUG_LOGGING then rom.log.info("  Missing CurrentRun/Hero/ObjectId, returning nil") end
        return nil
    end

    -- Get hero location via GetLocation (Hero doesn't have .Location directly)
    local heroLoc = GetLocation({ Id = CurrentRun.Hero.ObjectId })
    if not heroLoc or not heroLoc.X or not heroLoc.Y then
        if DEBUG_LOGGING then rom.log.info("  Could not get hero location, returning nil") end
        return nil
    end

    if DEBUG_LOGGING then rom.log.info("  Hero location: (" .. heroLoc.X .. ", " .. heroLoc.Y .. ")") end

    local enemies = get_active_enemies()

    if #enemies == 0 then
        if DEBUG_LOGGING then rom.log.info("  No enemies found, returning nil") end
        return nil
    end

    if DEBUG_LOGGING then rom.log.info("  Found " .. #enemies .. " enemies, finding closest") end

    local closest = nil
    local closest_dist_sq = math.huge

    for _, enemy in ipairs(enemies) do
        local enemyLoc = GetLocation({ Id = enemy.ObjectId })
        if enemyLoc and enemyLoc.X and enemyLoc.Y then
            local dist_sq = distance_sq(heroLoc.X, heroLoc.Y, enemyLoc.X, enemyLoc.Y)
            if DEBUG_LOGGING then rom.log.info("    Enemy at (" .. enemyLoc.X .. ", " .. enemyLoc.Y .. "), dist_sq = " .. dist_sq) end
            if dist_sq < closest_dist_sq then
                closest_dist_sq = dist_sq
                closest = enemy
                closest.CachedLocation = enemyLoc  -- Cache for later use
            end
        end
    end

    if closest and DEBUG_LOGGING then
        rom.log.info("  Closest enemy at (" .. closest.CachedLocation.X .. ", " .. closest.CachedLocation.Y .. "), dist_sq = " .. closest_dist_sq)
    end

    return closest
end

-- Update listener (player) position and orientation
function EnemyPlayback.UpdateListener()
    if not CurrentRun or not CurrentRun.Hero or not CurrentRun.Hero.ObjectId then
        return
    end

    local heroLoc = GetLocation({ Id = CurrentRun.Hero.ObjectId })
    if not heroLoc or not heroLoc.X or not heroLoc.Y then
        return
    end

    local x, y, z = game_to_3d(heroLoc.X, heroLoc.Y)
    public.audio.set_listener_position(x, y, z, LISTENER_FORWARD_X, LISTENER_FORWARD_Y, LISTENER_FORWARD_Z, LISTENER_UP_X, LISTENER_UP_Y, LISTENER_UP_Z)
end

-- Track if audio is currently playing
local audio_playing = false
local had_enemies_last_frame = false

-- Update closest enemy tracking
function EnemyPlayback.Update()
    if not public.audio then
        rom.log.error("EnemyPlayback.Update: public.audio not available")
        return
    end

    -- Update listener position
    EnemyPlayback.UpdateListener()

    -- Find closest enemy
    local closest = find_closest_enemy()

    -- No enemies
    if not closest then
        -- LOG TRANSITION: had enemies -> no enemies (potential bug moment)
        if had_enemies_last_frame then
            rom.log.info("EnemyPlayback: TRANSITION - had enemies, now none.")
            if current_closest_enemy then
                rom.log.info("  Was tracking: Name=" .. tostring(current_closest_enemy.Name) .. " ObjectId=" .. tostring(current_closest_enemy.ObjectId))
            end
            rom.log.info("  ActiveEnemies contents:")
            if ActiveEnemies then
                local count = 0
                for id, enemy in pairs(ActiveEnemies) do
                    count = count + 1
                    local name = enemy.Name or "?"
                    local dtype = enemy.DamageType or "?"
                    local oid = enemy.ObjectId or "?"
                    local alive = "?"
                    if enemy.ObjectId then
                        alive = tostring(IsAlive({ Id = enemy.ObjectId }))
                    end
                    rom.log.info("  [" .. tostring(id) .. "] Name=" .. name .. " DamageType=" .. dtype .. " ObjectId=" .. tostring(oid) .. " IsAlive=" .. alive)
                end
                rom.log.info("  Total in ActiveEnemies: " .. count)
            else
                rom.log.info("  ActiveEnemies is NIL")
            end
        end
        had_enemies_last_frame = false

        -- TEST_AUDIO mode: keep playing at last known position
        if TEST_AUDIO and last_enemy_location and audio_playing then
            -- Just update listener, audio keeps playing at last position
            return
        end

        -- Normal mode: stop audio
        if audio_playing then
            public.audio.stop(audio_source_id)
            audio_playing = false
            if DEBUG_LOGGING then rom.log.info("EnemyPlayback: No enemies, stopped audio") end
        end
        current_closest_enemy = nil
        return
    end

    had_enemies_last_frame = true

    -- Store last known enemy location for TEST_AUDIO mode
    if closest and closest.CachedLocation then
        last_enemy_location = { X = closest.CachedLocation.X, Y = closest.CachedLocation.Y }
    end

    -- Get hero location for pitch calculation
    local heroLoc = nil
    if CurrentRun and CurrentRun.Hero and CurrentRun.Hero.ObjectId then
        heroLoc = GetLocation({ Id = CurrentRun.Hero.ObjectId })
    end

    -- Calculate if enemy is behind (south = higher Y = behind)
    local is_behind = false
    if heroLoc and closest.CachedLocation then
        is_behind = closest.CachedLocation.Y > heroLoc.Y
    end

    -- Pitch based on front/behind
    local pitch = is_behind and PITCH_BEHIND or PITCH_FRONT

    if DEBUG_LOGGING and closest and closest.CachedLocation then
        rom.log.info("EnemyPlayback: Found closest enemy at " .. tostring(closest.CachedLocation.X) .. ", " .. tostring(closest.CachedLocation.Y) .. " behind=" .. tostring(is_behind))
    end

    -- Handle closest enemy change or start playing
    if closest ~= current_closest_enemy or not audio_playing then
        -- Stop previous audio
        if audio_playing then
            public.audio.stop(audio_source_id)
        end

        -- Update current closest
        current_closest_enemy = closest

        -- Start audio for new closest enemy
        if closest and closest.CachedLocation then
            local x, y, z = game_to_3d(closest.CachedLocation.X, closest.CachedLocation.Y)
            public.audio.play(audio_source_id, x, y, z, AUDIO_VOLUME, AUDIO_LOOPING, AUDIO_BYPASS_MASTER, MIN_DISTANCE, MAX_DISTANCE)
            public.audio.set_rolloff(audio_source_id, ROLLOFF_MODE)
            public.audio.set_pitch(audio_source_id, pitch)
            audio_playing = true
        end
    elseif closest and closest.CachedLocation then
        -- Same enemy still closest - update position and pitch
        local x, y, z = game_to_3d(closest.CachedLocation.X, closest.CachedLocation.Y)
        public.audio.update_source_position(audio_source_id, x, y, z)
        public.audio.set_pitch(audio_source_id, pitch)
    end
end

-- Active state (no thread needed - driven by main.lua on_update)
local active = false

-- Check if enemy tracking is active
function EnemyPlayback.IsActive()
    return active
end

-- Module initialization
function EnemyPlayback.Init()
    rom.log.info("EnemyPlayback: Initializing...")

    -- Load enemy audio
    if public.audio then
        local plugin_root = rom.path.combine(_PLUGIN.plugins_mod_folder_path, "..")
        local audio_path = rom.path.combine(plugin_root, "data", "sounds", "enemy_loop.wav")
        rom.log.info("EnemyPlayback: Loading audio from " .. audio_path)
        if public.audio.load(audio_source_id, audio_path, true) then
            audio_loaded = true
            rom.log.info("EnemyPlayback: Loaded enemy_loop.wav")
        else
            rom.log.error("EnemyPlayback: Failed to load enemy_loop.wav from " .. audio_path)
        end
    else
        rom.log.error("EnemyPlayback: public.audio not available")
    end

    -- Auto-start enemy tracking (continuous operation)
    active = true
    rom.log.info("EnemyPlayback: Auto-started (continuous)")
end

-- Start enemy tracking
function EnemyPlayback.Start()
    rom.log.info("EnemyPlayback.Start() called")

    if active then
        rom.log.warning("EnemyPlayback: Already running")
        return
    end

    active = true
    rom.log.info("EnemyPlayback: Started (driven by on_update)")
end

-- Stop enemy tracking
function EnemyPlayback.Stop()
    active = false
    audio_playing = false
    if current_closest_enemy and public.audio then
        public.audio.stop(audio_source_id)
    end
    current_closest_enemy = nil
    rom.log.info("EnemyPlayback: Stopped")
end

-- Full reset - clears all state for audio manager restart
function EnemyPlayback.Reset()
    rom.log.info("EnemyPlayback.Reset() - Clearing all state")
    active = false
    audio_playing = false
    audio_loaded = false
    current_closest_enemy = nil
    last_enemy_location = nil
    last_dump_time = 0
    rom.log.info("EnemyPlayback: State cleared, will reinitialize on next Start()")
end

-- Toggle and dump - for debugging with Rarify key
function EnemyPlayback.Toggle()
    if active then
        rom.log.info("===== ENEMY PLAYBACK DISABLED =====")
        rom.tolk.output("Enemy tracking disabled", true)
        EnemyPlayback.Stop()
    else
        rom.log.info("===== ENEMY PLAYBACK ENABLED =====")
        rom.tolk.output("Enemy tracking enabled", true)

        -- Force a fresh dump
        last_dump_time = 0

        EnemyPlayback.Start()
    end
end

return EnemyPlayback
