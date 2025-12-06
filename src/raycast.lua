-- Raycast Wall Detection with Audio Feedback
-- Continuously scans cardinal directions and adjusts wall sound volumes based on distance

local raycast = {}

-- ============================================================================
-- CONSTANTS - Adjust these for testing
-- ============================================================================

-- Raycast configuration
local NUM_DIRECTIONS = 4                -- Number of directions to scan (N, S, E, W)
local MAX_RAYCAST_DISTANCE = 1000       -- Maximum distance to check for walls (units)
local BINARY_SEARCH_PRECISION = 5       -- Stop binary search when within this many units
local UPDATE_INTERVAL = 0.02            -- How often to update raycasts (seconds)

-- Volume calculation
local MIN_DISTANCE = 10                 -- Distance at which volume is maximum
local MAX_DISTANCE = 1000                -- Distance at which volume is minimum
local MIN_VOLUME = 0.0                  -- Minimum volume (silent)
local MAX_VOLUME = 0.5                  -- Maximum volume (full)

-- Audio panning (-1.0 = left, 0.0 = center, 1.0 = right)
local PAN_NORTH = 0.0
local PAN_SOUTH = 0.0
local PAN_EAST = 1.0
local PAN_WEST = -1.0

-- Build absolute sound file paths with forward slashes
local plugin_root = rom.path.combine(_PLUGIN.plugins_mod_folder_path, "..")
-- Replace backslashes with forward slashes for cross-platform compatibility
local function normalize_path(path)
    return string.gsub(path, "\\", "/")
end
local SOUND_NORTH = normalize_path(rom.path.combine(plugin_root, "data/sounds/radar/wall_north.wav"))
local SOUND_SOUTH = normalize_path(rom.path.combine(plugin_root, "data/sounds/radar/wall_south.wav"))
local SOUND_EAST = normalize_path(rom.path.combine(plugin_root, "data/sounds/radar/wall_east.wav"))
local SOUND_WEST = normalize_path(rom.path.combine(plugin_root, "data/sounds/radar/wall_west.wav"))

-- Source IDs for audio manager
local SRC_NORTH = "wall_north"
local SRC_SOUTH = "wall_south"
local SRC_EAST = "wall_east"
local SRC_WEST = "wall_west"

-- ============================================================================
-- MODULE STATE
-- ============================================================================

local raycastActive = false
local raycastThread = nil
local audioLoaded = false

-- ============================================================================
-- HELPER FUNCTIONS
-- ============================================================================

-- Binary search to find exact wall distance
-- Returns: distance (number or nil), found (boolean)
local function FindWallDistanceBinary(heroId, dirX, dirY, minDist, maxDist)
	minDist = minDist or 0
	maxDist = maxDist or MAX_RAYCAST_DISTANCE

	-- Normalize direction vector
	local length = math.sqrt(dirX * dirX + dirY * dirY)
	dirX = dirX / length
	dirY = dirY / length

	while (maxDist - minDist) > BINARY_SEARCH_PRECISION do
		local midDist = (minDist + maxDist) / 2

		local success, blocked = pcall(IsLocationBlocked, {
			Id = heroId,
			OffsetX = dirX * midDist,
			OffsetY = dirY * midDist
		})

		if not success then
			return nil, false
		end

		if blocked then
			maxDist = midDist  -- Wall closer, search lower half
		else
			minDist = midDist  -- Wall farther, search upper half
		end
	end

	-- Final check
	local success, blocked = pcall(IsLocationBlocked, {
		Id = heroId,
		OffsetX = dirX * maxDist,
		OffsetY = dirY * maxDist
	})

	if success and blocked then
		return maxDist, true
	else
		return maxDist, false
	end
end

-- Get nearby known objects (to skip them in raycasts)
local function GetNearbyObjects(heroId, maxDistance)
	local objects = {
		enemies = {},
		loot = {},
		interactables = {}
	}

	-- Enemies
	local success, enemyIds = pcall(GetClosestIds, {
		Id = heroId,
		DestinationName = "EnemyTeam",
		Distance = maxDistance
	})

	if success and enemyIds then
		for _, id in ipairs(enemyIds) do
			local loc = GetLocation({ Id = id })
			if loc and loc.X and loc.Y then
				table.insert(objects.enemies, { Id = id, X = loc.X, Y = loc.Y })
			end
		end
	end

	-- Loot
	if LootObjects then
		for id, lootObj in pairs(LootObjects) do
			local objId = id
			if type(lootObj) == "table" and lootObj.ObjectId then
				objId = lootObj.ObjectId
			end
			local loc = GetLocation({ Id = objId })
			if loc and loc.X and loc.Y then
				table.insert(objects.loot, { Id = objId, X = loc.X, Y = loc.Y })
			end
		end
	end

	-- Interactables
	if MapState and MapState.RoomRequiredObjects then
		for _, objId in pairs(MapState.RoomRequiredObjects) do
			local loc = GetLocation({ Id = objId })
			if loc and loc.X and loc.Y then
				table.insert(objects.interactables, { Id = objId, X = loc.X, Y = loc.Y })
			end
		end
	end

	return objects
end

-- Convert distance to volume (closer = louder)
-- Returns: volume (0.0 to 1.0)
local function DistanceToVolume(distance)
	if not distance then
		return MIN_VOLUME
	end

	if distance <= MIN_DISTANCE then
		return MAX_VOLUME
	elseif distance >= MAX_DISTANCE then
		return MIN_VOLUME
	else
		-- Linear interpolation between min and max
		local t = (distance - MIN_DISTANCE) / (MAX_DISTANCE - MIN_DISTANCE)
		return MAX_VOLUME - (t * (MAX_VOLUME - MIN_VOLUME))
	end
end

-- ============================================================================
-- AUDIO MANAGEMENT
-- ============================================================================

-- Load and start all wall sounds (looping)
local function LoadAndStartAudio()
	rom.log.info("Raycast: LoadAndStartAudio() - BEGIN")
	rom.log.info("Raycast: Checking for audio system...")
	rom.log.info("  public = " .. tostring(public))
	rom.log.info("  public.audio = " .. tostring(public and public.audio))

	if not public or not public.audio then
		rom.log.warning("Raycast: Audio system not available (public.audio is nil)")
		return false
	end

	rom.log.info("Raycast: Audio system found")

	-- Log the paths being loaded
	rom.log.info("Raycast: Loading sounds from:")
	rom.log.info("  North: " .. SOUND_NORTH)
	rom.log.info("  South: " .. SOUND_SOUTH)
	rom.log.info("  East: " .. SOUND_EAST)
	rom.log.info("  West: " .. SOUND_WEST)

	-- Load sounds (2D, not 3D)
	rom.log.info("Raycast: Loading sounds...")
	public.audio.load(SRC_NORTH, SOUND_NORTH, false)
	public.audio.load(SRC_SOUTH, SOUND_SOUTH, false)
	public.audio.load(SRC_EAST, SOUND_EAST, false)
	public.audio.load(SRC_WEST, SOUND_WEST, false)

	-- Start all sounds looping at medium volume for testing
	rom.log.info("Raycast: Starting sounds...")
	public.audio.play(SRC_NORTH, 0, 0, 0, 0.5, true)  -- looping = true
	public.audio.play(SRC_SOUTH, 0, 0, 0, 0.5, true)
	public.audio.play(SRC_EAST, 0, 0, 0, 0.5, true)
	public.audio.play(SRC_WEST, 0, 0, 0, 0.5, true)

	-- Send an UPDATE to ensure sounds are playing
	rom.log.info("Raycast: Sending UPDATE...")
	public.audio.update()

	-- Set panning after sounds are playing
	rom.log.info("Raycast: Setting panning...")
	public.audio.set_pan(SRC_NORTH, PAN_NORTH)
	public.audio.set_pan(SRC_SOUTH, PAN_SOUTH)
	public.audio.set_pan(SRC_EAST, PAN_EAST)
	public.audio.set_pan(SRC_WEST, PAN_WEST)

	rom.log.info("Raycast: Audio loaded and started (looping)")
	audioLoaded = true
	return true
end

-- Stop all wall sounds
local function StopAudio()
	if not public or not public.audio or not audioLoaded then
		rom.log.info("Raycast: StopAudio() - no audio system or not loaded")
		return
	end

	rom.log.info("Raycast: Stopping all wall sounds...")
	public.audio.stop(SRC_NORTH)
	public.audio.stop(SRC_SOUTH)
	public.audio.stop(SRC_EAST)
	public.audio.stop(SRC_WEST)

	rom.log.info("Raycast: Audio stopped")
	audioLoaded = false
end

-- Update volume for a direction based on distance
local function UpdateDirectionVolume(sourceId, distance)
	if not public or not public.audio or not audioLoaded then
		return
	end

	local volume = DistanceToVolume(distance)
	public.audio.set_source_volume(sourceId, volume)
end

-- ============================================================================
-- MAIN RAYCAST LOOP
-- ============================================================================

local function RaycastLoop()
	rom.log.info("===== Raycast loop STARTED =====")

	-- Define cardinal directions (N, S, E, W)
	local directions = {
		{ x = 0,    y = -1,  name = "North", sourceId = SRC_NORTH },
		{ x = 0,    y = 1,   name = "South", sourceId = SRC_SOUTH },
		{ x = 1,    y = 0,   name = "East",  sourceId = SRC_EAST  },
		{ x = -1,   y = 0,   name = "West",  sourceId = SRC_WEST  }
	}

	while raycastActive do
		-- Get hero
		local hero = nil
		if CurrentRun and CurrentRun.Hero then
			hero = CurrentRun.Hero
		end

		if not hero or not hero.ObjectId then
			wait(UPDATE_INTERVAL)
			goto continue
		end

		local heroLoc = GetLocation({ Id = hero.ObjectId })
		if not heroLoc or not heroLoc.X or not heroLoc.Y then
			wait(UPDATE_INTERVAL)
			goto continue
		end

		-- Get nearby known objects (to skip them)
		local nearby = GetNearbyObjects(hero.ObjectId, MAX_RAYCAST_DISTANCE)

		-- Raycast each cardinal direction
		for _, dir in ipairs(directions) do
			local dist, found = FindWallDistanceBinary(
				hero.ObjectId,
				dir.x * 100,  -- Scale to reasonable search distance
				dir.y * 100,
				0,
				MAX_RAYCAST_DISTANCE
			)

			-- Update volume based on distance
			-- Note: Currently assumes all blocked locations are walls
			-- Future: Could check if known object is at this location and skip
			if found and dist then
				UpdateDirectionVolume(dir.sourceId, dist)
			else
				-- No wall found, set to minimum volume
				UpdateDirectionVolume(dir.sourceId, MAX_RAYCAST_DISTANCE)
			end
		end

		-- Update audio system
		if public and public.audio then
			public.audio.update()
		end

		wait(UPDATE_INTERVAL)
		::continue::
	end

	rom.log.info("===== Raycast loop STOPPED =====")
end

-- ============================================================================
-- PUBLIC API
-- ============================================================================

-- Toggle raycast on/off
function raycast.Toggle()
	raycastActive = not raycastActive

	if raycastActive then
		rom.log.info("===== RAYCAST ENABLED =====")
		rom.tolk.output("Raycast enabled", true)

		-- Load and start audio
		if LoadAndStartAudio() then
			-- Start raycast thread
			raycastThread = thread(RaycastLoop)
		else
			rom.log.warning("Raycast: Failed to load audio, disabling")
			raycastActive = false
		end
	else
		rom.log.info("===== RAYCAST DISABLED =====")
		rom.tolk.output("Raycast disabled", true)

		-- Stop audio
		StopAudio()
	end
end

-- Test function (called by Rarify key)
function raycast.Test()
	raycast.Toggle()
end

-- Full reset - clears all state for audio manager restart
function raycast.Reset()
	rom.log.info("raycast.Reset() - Clearing all state")
	raycastActive = false
	raycastThread = nil
	audioLoaded = false
	rom.log.info("Raycast: State cleared, will reinitialize on next Toggle()")
end

return raycast
