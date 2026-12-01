---@meta _
-- ThreeWayDevotion mod implementation

local function spawnDevotionLoot( lootName, offsetX, offsetY )
	local loot = GiveLoot({
		OffsetX = offsetX,
		OffsetY = offsetY,
		ForceLootName = lootName,
		BlockRarities = { Duo = true },
		SuppressSpawnSounds = true,
	})
	loot.CanReceiveGift = false
	loot.BlockTextLines = true
	SetThingProperty({ Property = "SortBoundsScale", Value = 1, DestinationId = loot.ObjectId })
	SetObstacleProperty({ Property = "MagnetismWhileBlocked", Value = 0, DestinationId = loot.ObjectId })
	return loot
end

-- 1. Roll for a 3-way devotion when setting up a Devotion room reward
modutil.mod.Path.Wrap("SetupRoomReward", function( base, currentRun, room, previouslyChosenRewards, args )
	base( currentRun, room, previouslyChosenRewards, args )

	if room.ChosenRewardType == "Devotion" and room.Encounter ~= nil then
		local interactedGods = GetInteractedGodsThisRun()
		if #interactedGods >= 3 and RandomChance( config.ThreeWayChance ) then
			local candidates = {}
			for _, godName in ipairs( interactedGods ) do
				if godName ~= room.Encounter.LootAName and godName ~= room.Encounter.LootBName then
					table.insert( candidates, godName )
				end
			end
			if #candidates > 0 then
				room.Encounter.LootCName = GetRandomValue( candidates )
				room.Encounter.IsThreeWayDevotion = true
			end
		end
	end
end)

-- 2. Spawn 3 boons at the start of a 3-way devotion encounter and spurn the 2 unpicked gods
modutil.mod.Path.Wrap("StartDevotionTest", function( base, currentEncounter, args )
	if not (currentEncounter.IsThreeWayDevotion and currentEncounter.LootCName ~= nil) then
		return base( currentEncounter, args )
	end

	thread( PlayVoiceLines, GlobalVoiceLines.DevotionLootGrantedVoiceLines )

	local lootA = spawnDevotionLoot( currentEncounter.LootAName, -130, 35 )
	local lootB = spawnDevotionLoot( currentEncounter.LootBName, 0, -55 )
	local lootC = spawnDevotionLoot( currentEncounter.LootCName, 130, 35 )

	waitUntil( UIData.BoonMenuId )

	local allLoots = { lootA, lootB, lootC }
	local allLootIds = { lootA.ObjectId, lootB.ObjectId, lootC.ObjectId }
	local chosenLootName = NotifyResultsTable[ UIData.BoonMenuId ]

	local spurnedLoots = {}
	for _, loot in ipairs( allLoots ) do
		if loot.Name ~= chosenLootName then
			table.insert( spurnedLoots, loot )
		end
	end

	currentEncounter.ChosenGodName = chosenLootName
	currentEncounter.SpurnedGodNames = {}
	currentEncounter.SpawnPassiveRoomWeapons = currentEncounter.SpawnPassiveRoomWeapons or {}

	for _, spurnedLoot in ipairs( spurnedLoots ) do
		table.insert( currentEncounter.SpurnedGodNames, spurnedLoot.Name )
		if EnemyData[spurnedLoot.Name.."RoomWeapon"] ~= nil then
			table.insert( currentEncounter.SpawnPassiveRoomWeapons, spurnedLoot.Name.."RoomWeapon" )
		end
	end

	MapState.RejectedLoot = spurnedLoots[1]
	UseableOff({ Ids = allLootIds })

	for _, spurnedLoot in ipairs( spurnedLoots ) do
		StartDevotionTestPresentation( CurrentRun.CurrentRoom, spurnedLoot, spurnedLoot.ObjectId )
	end

	Destroy({ Ids = allLootIds })
	EnableRoomTraps()

	for _, spurnedLoot in ipairs( spurnedLoots ) do
		MapState.RoomRequiredObjects[spurnedLoot.ObjectId] = nil
	end

	RemoveInputBlock({ Name = "DevotionTest" })
	wait(0.5)
	StartEncounterEffects( currentEncounter )
end)

-- 3. After winning the encounter, offer the 2 spurned gods' boons; spurn the unpicked one a second time
modutil.mod.Path.Wrap("SpawnRoomReward", function( base, eventSource, args )
	local currentRun = CurrentRun
	local currentRoom = currentRun.CurrentRoom
	local currentEncounter = currentRoom.Encounter
	local rewardType = args.RewardOverride or currentRoom.ChosenRewardType

	if rewardType == "Devotion"
		and currentEncounter ~= nil
		and currentEncounter.IsThreeWayDevotion
		and currentEncounter.SpurnedGodNames ~= nil
		and #currentEncounter.SpurnedGodNames == 2
	then
		local lootPointId = args.LootPointId or SelectRoomRewardSpawnPoint( currentRoom )
		local lootOffset = args.LootOffset or { X = 0, Y = 0 }

		local god1 = currentEncounter.SpurnedGodNames[1]
		local god2 = currentEncounter.SpurnedGodNames[2]

		local reward1 = GiveLoot({
			ForceLootName = god1,
			ExchangeOnlyFromLootName = currentEncounter.ChosenGodName,
			BlockRarities = { Duo = true },
			SpawnPoint = lootPointId,
			OffsetX = lootOffset.X - 85,
			OffsetY = lootOffset.Y + 35,
			AutoLoadPackages = args.AutoLoadPackages,
		})
		reward1.CanReceiveGift = false
		reward1.BlockTextLines = true

		local reward2 = GiveLoot({
			ForceLootName = god2,
			ExchangeOnlyFromLootName = currentEncounter.ChosenGodName,
			BlockRarities = { Duo = true },
			SpawnPoint = lootPointId,
			OffsetX = lootOffset.X + 85,
			OffsetY = lootOffset.Y - 35,
			AutoLoadPackages = args.AutoLoadPackages,
		})
		reward2.CanReceiveGift = false
		reward2.BlockTextLines = true

		MapState.RewardPointsUsed[lootPointId] = reward1.ObjectId

		thread(function()
			waitUntil( UIData.BoonMenuId )

			local secondChosenName = NotifyResultsTable[ UIData.BoonMenuId ]
			local twiceSpurnedLoot = (reward1.Name == secondChosenName) and reward2 or reward1

			UseableOff({ Ids = { reward1.ObjectId, reward2.ObjectId } })
			StartDevotionTestPresentation( currentRoom, twiceSpurnedLoot, twiceSpurnedLoot.ObjectId )
			Destroy({ Ids = { twiceSpurnedLoot.ObjectId } })
			MapState.RoomRequiredObjects[twiceSpurnedLoot.ObjectId] = nil
			RemoveInputBlock({ Name = "DevotionTest" })
			CheckRoomExitsReady( currentRoom )
		end)

		return reward1
	end

	return base( eventSource, args )
end)
