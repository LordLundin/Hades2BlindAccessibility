---@meta _
-- globals we define are private to our plugin!
---@diagnostic disable: lowercase-global

-- here is where your mod sets up all the things it will do.
-- this file will not be reloaded if it changes during gameplay
-- 	so you will most likely want to have it reference
--	values and functions later defined in `reload.lua`.

--[[
Mod: DoorMenu
Author: hllf & JLove
Version: 29

Intended as an accessibility mod. Places all doors in a menu, allowing the player to select a door and be teleported to it.
--]]

mod = modutil.mod.Mod.Register(_PLUGIN.guid)

local function setupData()
	ModUtil.Table.Merge(ScreenData, {
		BlindAccessibilityRewardMenu = {
			Components = {},
			BlockPause=true,
			Name = "BlindAccessibilityRewardMenu"
		},
		BlindAccesibilityDoorMenu = {
			Components = {},
			BlockPause=true,
			Name = "BlindAccesibilityDoorMenu"
		},
		BlindAccesibilityStoreMenu = {
			Components = {},
			BlockPause=true,
			Name = "BlindAccesibilityStoreMenu"
		},
	})

	-- Changes the radius of the moving circle in the Typhon VoR fight and the Asphodel anomaly to count the whole map (the visual will stay the same as before)
	rom.game.EncounterData.BossTyphonHead02.CapturePointRadius = 9999
	rom.game.EncounterData.GeneratedAnomalyBase.CapturePointRadius = 9999
end

OnControlPressed { "Inventory", function(triggerArgs)
	if OnInventoryPress then
		OnInventoryPress()
	end
end }

modutil.mod.Path.Wrap("InventoryScreenDisplayCategory", function(baseFunc, screen, categoryIndex, args)
	local ret = baseFunc(screen, categoryIndex, args)
	if wrap_InventoryScreenDisplayCategory then
		wrap_InventoryScreenDisplayCategory(screen, categoryIndex, args)
	end
	return ret
end)

modutil.mod.Path.Wrap("ExitDoorUnlockedPresentation", function(baseFunc, exitDoor)
	local ret = baseFunc(exitDoor)
	if OnExitDoorUnlocked then
		OnExitDoorUnlocked()
	end
	return ret
end)

OnControlPressed { "Codex", function(triggerArgs)
	if OnCodexPress then
		OnCodexPress()
	end
end }

OnControlPressed { "AdvancedTooltip", function(triggerArgs)
	if OnAdvancedTooltipPress then
		OnAdvancedTooltipPress()
	end
end }

-- DEBUG BINDINGS (commented out for production - raycast enabled by default now)
-- Uncomment these for development/testing:
--[[
-- Manual reload trigger (use ItemPin/Forget-Me-Not key during gameplay to reload the mod)
OnControlPressed { "ItemPin", function(triggerArgs)
	-- Only reload if not in a menu screen
	if not AreScreensActive() then
		rom.log.info("Manual reload triggered - resetting audio system first")

		-- Reset enemy playback state before audio reset
		if enemy_playback and enemy_playback.Reset then
			enemy_playback.Reset()
		end

		-- Reset raycast state before audio reset
		if raycast and raycast.Reset then
			raycast.Reset()
		end

		-- Reset audio system (kills and restarts audio manager)
		if public.audio and public.audio.reset then
			public.audio.reset()
		end

		-- Now reload the lua modules
		import 'reload.lua'
		import 'screendata.lua'
		rom.tolk.output("Mod and audio reloaded", true)
	end
end }

-- Rarify key: Toggle raycast only
OnControlPressed { "Rarify", function(triggerArgs)
	rom.log.info("===== RARIFY KEY PRESSED =====")
	-- Toggle raycast only
	if raycast and raycast.Toggle then
		raycast.Toggle()
	end
end }

-- Debug key: Dump object info near player (use Gift key)
OnControlPressed { "Gift", function(triggerArgs)
	if OnDebugDumpObjects then
		OnDebugDumpObjects()
	end
end }
--]]

modutil.mod.Path.Wrap("TraitTrayScreenShowCategory", function(baseFunc, screen, categoryIndex, args)
	if wrap_TraitTrayScreenShowCategory then
		return wrap_TraitTrayScreenShowCategory(baseFunc, screen, categoryIndex, args)
	else
		return baseFunc(screen, categoryIndex, args)
	end
end)

modutil.mod.Path.Wrap("GetDisplayName", function(baseFunc, args)
	if wrap_GetDisplayName then
		return wrap_GetDisplayName(baseFunc, args)
	else
		return baseFunc(args)
	end
end)

modutil.mod.Path.Override("SpawnStoreItemInWorld", function(itemData, kitId)
	if override_SpawnStoreItemInWorld then
		return override_SpawnStoreItemInWorld(itemData, kitId)
	else
		-- Fallback to default behavior if override not loaded yet
		return nil
	end
end)

--arcana menu button speaking

modutil.mod.Path.Wrap("MetaUpgradeCardAction", function(baseFunc, screen, button)
	local rV = baseFunc(screen, button)
	wrap_MetaUpgradeCardAction(screen, button)
	return rV
end)

modutil.mod.Path.Context.Wrap("UpdateMetaUpgradeCard", function(screen, row, column)
	modutil.mod.Path.Wrap("CreateTextBox", function(baseFunc, args, ...)
		if wrap_UpdateMetaUpgradeCardCreateTextBox then
			return wrap_UpdateMetaUpgradeCardCreateTextBox(baseFunc, screen, row, column, args)
		else
			return baseFunc(args, ...)
		end
	end)
end)

modutil.mod.Path.Wrap("UpdateMetaUpgradeCard", function(baseFunc, screen, row, column)
	if wrap_UpdateMetaUpgradeCard then
		wrap_UpdateMetaUpgradeCard(screen, row, column)
	end
	return baseFunc(screen, row, column)
end)

modutil.mod.Path.Wrap("IncreaseMetaUpgradeCardLimit", function(baseFunc, screen, ...)
	local ret = baseFunc(screen, ...)
	wrap_UpdateMetaUpgradeCard(screen)
	return ret
end)

-- Shrine screen (Oath of the Unseen) accessibility wraps for real-time updates
modutil.mod.Path.Wrap("ShrineScreenRankUp", function(baseFunc, screen, button)
	local ret = baseFunc(screen, button)
	wrap_ShrineScreenRankUp(screen, button)
	return ret
end)

modutil.mod.Path.Wrap("ShrineScreenRankDown", function(baseFunc, screen, button)
	local ret = baseFunc(screen, button)
	wrap_ShrineScreenRankDown(screen, button)
	return ret
end)

-- Announce when shrine is reset to 0
modutil.mod.Path.Wrap("ShrineLogicResetAll", function(baseFunc, ...)
	local ret = baseFunc(...)
	if rom and rom.tolk then
		rom.tolk.output("Fear reset to 0", true)
	end
	return ret
end)

-- Reset testament announcement flag when closing shrine
modutil.mod.Path.Wrap("CloseShrineUpgradeScreen", function(baseFunc, ...)
	_G.ShrineTestamentsAnnouncedThisSession = false
	return baseFunc(...)
end)

-- Try different function names for shrine opening
modutil.mod.Path.Wrap("OpenShrineUpgradeMenu", function(baseFunc, ...)
	local ret = baseFunc(...)
	AnnounceBossTestaments()
	return ret
end)

-- Also try when navigating shrine upgrades for first time
modutil.mod.Path.Wrap("MouseOverShrineUpgrade", function(baseFunc, screen, button, ...)
	local ret = baseFunc(screen, button, ...)
	-- Announce testaments first time hovering a shrine upgrade
	if screen and not screen.TestamentsAnnounced then
		screen.TestamentsAnnounced = true
		AnnounceBossTestaments()
	end
	return ret
end)

modutil.mod.Path.Context.Wrap("OpenGraspLimitScreen", function(parentScreen)
	modutil.mod.Path.Wrap("HandleScreenInput", function(baseFunc, ...)
		wrap_OpenGraspLimitAcreen()

		return baseFunc(...)
	end)
end)

modutil.mod.Path.Wrap("ShipsSteeringWheelChoicePresentation", function(baseFunc, ...)
	thread(function()
		wait(0.1)
		OpenAssesDoorShowerMenu(CollapseTable(MapState.ShipWheels))
	end)
	return baseFunc(...)
end)

modutil.mod.Path.Wrap("GhostAdminDisplayCategory", function(baseFunc, screen, button)
	local ret = baseFunc(screen, button)
	
	wrap_GhostAdminDisplayCategory(screen, button)

	return ret
end)

modutil.mod.Path.Override("GhostAdminScreenRevealNewItemsPresentation", function(screen, button)
	-- Add comprehensive safety checks before calling override function
	if not screen then
		return
	end
	-- Safely call the override function with error handling
	local success, result = pcall(override_GhostAdminScreenRevealNewItemsPresentation, screen, button)
	if not success then
		-- Log the error but don't crash the game
		print("Accessibility mod: Error in GhostAdminScreenRevealNewItemsPresentation - " .. tostring(result))
		return
	end
	return result
end)

modutil.mod.Path.Wrap("MarketScreenDisplayCategory", function(baseFunc, screen, categoryIndex)
	local ret = baseFunc(screen, categoryIndex)
	wrap_MarketScreenDisplayCategory(screen, categoryIndex)
	return ret
end)

modutil.mod.Path.Override("CreateSurfaceShopButtons", function(screen)
	return override_CreateSurfaceShopButtons(screen)
end)

modutil.mod.Path.Context.Wrap("HandleSurfaceShopAction", function(screen, button)
	modutil.mod.Path.Wrap("SwitchToSpeedupPresentation", function(baseFunc, ...) --we do this so that the wrap only happens if all of the inbuilt logic passes to purchase the item
		wrap_HandleSurfaceShopAction(screen, button)
		return baseFunc(...)
	end)

end)

modutil.mod.Path.Context.Wrap("CreateKeepsakeIcon", function(screen, components, keepsakeArgs)
	modutil.mod.Path.Wrap("CreateTextBox", function(baseFunc, args)
		if args.ignoreWrap == true then
			return baseFunc(args)
		end
		 wrap_CreateKeepsakeIconText(args, keepsakeArgs)
		 return baseFunc(args)
	end)

end)

modutil.mod.Path.Context.Wrap("CreateStoreButtons", function(screen)
	modutil.mod.Path.Wrap("CreateTextBox", function(baseFunc, args)
		return wrap_CreateStoreButtons(baseFunc, args)
	end)
end)

modutil.mod.Path.Context.Wrap("CreateSpellButtons", function(screen)
	modutil.mod.Path.Wrap("CreateTextBox", function(baseFunc, args)
		return wrap_CreateSpellButtons(baseFunc, args)
	end)
end)

modutil.mod.Path.Override("OpenTalentScreen", function(args, spellItem)
	override_OpenTalentScreen(args, spellItem)
end)

-- modutil.mod.Path.Wrap("UpdateTalentButtons", function(baseFunc, screen, skipUsableCheck )
-- 	local ret = baseFunc(screen, skipUsableCheck)
-- 	wrap_UpdateTalentButtons(screen, skipUsableCheck)
-- 	return ret
-- end)

-- modutil.mod.Path.Context.Wrap("HighlightTalentButton", function( button )
-- 	modutil.mod.Path.Wrap("ModifyTextBox", function(baseFunc, args)
-- 		-- Allow the base ModifyTextBox to work so TOLK can read it
-- 		return baseFunc(args)
-- 	end)
-- end)

modutil.mod.Path.Override("HecateHideAndSeekExit", function(source, args)
	override_HecateHideAndSeekExit(source, args)
end)

modutil.mod.Path.Wrap("UseableOff", function(baseFunc, args)
	if wrap_UseableOff then
		return wrap_UseableOff(baseFunc, args)
	else
		return baseFunc(args)
	end
end)

modutil.mod.Path.Override("ExorcismSequence", function(source, exorcismData, args, user )
	return override_ExorcismSequence(source, exorcismData, args, user)
end)

modutil.mod.Path.Wrap("Damage", function(baseFunc, victim, triggerArgs)
	return wrap_Damage(baseFunc, victim, triggerArgs)
end)

local projectilePath = rom.path.combine(rom.paths.Content, 'Game/Projectiles/Enemy_BiomeI_Projectiles.sjson')

sjson.hook(projectilePath, function(data)
	return sjson_Chronos(data)
end)

-- Bounty Board accessibility wrap
modutil.mod.Path.Wrap("MouseOverBounty", function(baseFunc, button)
	local ret = baseFunc(button)
	wrap_MouseOverBounty(button)
	return ret
end)

-- Fix vanilla game bug: IsRarityForcedCommon doesn't check if referencedData is nil
modutil.mod.Path.Wrap("IsRarityForcedCommon", function(baseFunc, name, args)
	args = args or {}
	-- Early return checks
	if CurrentRun.CurrentRoom.ForceCommonLootFirstRun and GetCompletedRuns() == 0 then
		return true
	end

	local referencedTable = "BoonData"
	if name == "StackUpgrade" then
		return true
	elseif name == "WeaponUpgrade" then
		return true
	end

	if CurrentRun.Hero[referencedTable] ~= nil and CurrentRun.Hero[referencedTable].AllowRarityOverride and CurrentRun.CurrentRoom.BoonRaritiesOverride then
		return false
	end

	if CurrentRun.Hero[referencedTable] == nil or CurrentRun.Hero[referencedTable].ForceCommon then
		return true
	end

	-- Check if referencedData exists before accessing it
	local referencedData = nil
	if LootData[name] then
		referencedData = LootData[name]
	elseif FieldLootData[name] then
		referencedData = FieldLootData[name]
	end

	-- FIX: Add nil check for referencedData to prevent crash
	if referencedData and not args.IgnoreCurse and HeroHasTrait("ChaosCommonCurse") and referencedTable == "BoonData" and
		((referencedData.GodLoot or referencedData.TreatAsGodLootByShops) and not referencedData.BlockForceCommon) then
		return true
	end

	return false
end)

-- DEBUG: StartRoom wrap (commented out - no longer used for enemy tracking)
--[[
modutil.mod.Path.Wrap("StartRoom", function(baseFunc, currentRun, currentRoom)
	rom.log.info("===== STARTROOM WRAP IN READY.LUA =====")
	local ret = baseFunc(currentRun, currentRoom)
	if wrap_StartRoom then
		wrap_StartRoom(function() end)  -- Dummy baseFunc since we already called it
	else
		rom.log.info("wrap_StartRoom not defined yet")
	end
	return ret
end)
--]]

setupData()
