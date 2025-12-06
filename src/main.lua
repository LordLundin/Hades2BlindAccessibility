---@meta _
-- grabbing our dependencies,
-- these funky (---@) comments are just there
--	 to help VS Code find the definitions of things

---@diagnostic disable-next-line: undefined-global
local mods = rom.mods

---@module 'SGG_Modding-ENVY-auto'
mods['SGG_Modding-ENVY'].auto()
-- ^ this gives us `public` and `import`, among others
--	and makes all globals we define private to this plugin.
---@diagnostic disable: lowercase-global

---@diagnostic disable-next-line: undefined-global
rom = rom
---@diagnostic disable-next-line: undefined-global
_PLUGIN = _PLUGIN

-- get definitions for the game's globals
---@module 'game'
game = rom.game
---@module 'game-import'
import_as_fallback(game)

---@module 'SGG_Modding-SJSON'
sjson = mods['SGG_Modding-SJSON']
---@module 'SGG_Modding-ModUtil'
modutil = mods['SGG_Modding-ModUtil']

---@module 'SGG_Modding-Chalk'
chalk = mods["SGG_Modding-Chalk"]
---@module 'SGG_Modding-ReLoad'
reload = mods['SGG_Modding-ReLoad']

---@module 'config'
config = chalk.auto 'config.lua'
-- ^ this updates our `.cfg` file in the config folder!
public.config = config -- so other mods can access our config

local function on_ready()
	-- what to do when we are ready, but not re-do on reload.

	import 'ready.lua'
end

local function on_reload()
	-- what to do when we are ready, but also again on every reload.
	-- only do things that are safe to run over and over.

	import 'reload.lua'
	import 'screendata.lua'
end

-- this allows us to limit certain functions to not be reloaded.
local loader = reload.auto_single()

-- Continuous update loop for enemy tracking (runs every imgui frame)
local last_enemy_update = 0
local DEFAULT_UPDATE_INTERVAL = 0.05  -- Fallback if enemy_playback not loaded yet
local continuous_update_logged = false
local function continuous_update()
	-- Get update interval from enemy_playback if available, else use default
	local interval = DEFAULT_UPDATE_INTERVAL
	if enemy_playback and enemy_playback.UPDATE_INTERVAL then
		interval = enemy_playback.UPDATE_INTERVAL
	end

	-- Throttle to avoid running every single frame
	local now = os.clock()
	if now - last_enemy_update < interval then
		return
	end
	last_enemy_update = now

	-- Log once when continuous update starts working
	if not continuous_update_logged then
		rom.log.info("continuous_update: First tick")
		continuous_update_logged = true
	end

	-- Only run if we have an active game session
	if not CurrentRun or not CurrentRun.Hero then
		return
	end

	-- Call enemy playback update if available and active
	if enemy_playback and enemy_playback.IsActive and enemy_playback.IsActive() then
		enemy_playback.Update()
	end
end

-- Register continuous update loop immediately (runs every imgui frame)
rom.log.info("main.lua: Registering on_update callback")
loader.queue.on_update(continuous_update)

-- this runs only when modutil and the game's lua is ready
modutil.once_loaded.game(function()
	loader.load(on_ready, on_reload)
end)