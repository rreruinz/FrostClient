--[[
    Frost Client - Rage tab, RIGHT panel (tabs/rage/rage2.lua)
    Gun mods: Rapid Fire (cooldown upvalue patch + hold-to-fire), Bullet Teleport (FireServer origin rewrite),
    and Auto Use (auto-fires at marked targets without you having to aim), now with Teleport and HvH mode.

    Cross-file contract on getgenv().FrostRage (shared with rage1.lua's Silent Aim and medic):
      link.shot         - { part, time, position }; written by rage1.lua's GetAim wrapper, read here by rewriteShot
                           for Bullet Teleport. position is the predicted aim point.
      link.aimOn        - read here: true while rage1.lua's Silent Aim is installed. One of Auto Use's three
                           "must be on" dependencies.
      link.autoOn       - set here: true only while Auto Use is actually engaged (requested AND Silent Aim,
                           Rapid Fire and Bullet Teleport are all currently on). rage1.lua reads this to decide
                           whether to override its FOV-based target pick with Auto Use's marked-target list.
      link.hvhActive    - set here: true while Auto Use is engaged with Teleport or HvH on, i.e. this file is
                           moving the character. rage1.lua's shop trips read it (no walking back home then).
      link.getTargets() - set here: returns an array of Player instances currently marked as Auto Use targets,
                           from either the Player List's "Target" status (env.FROST_PLAYER_STATUS, written by
                           ui/players/playerlist.lua) or a manual username list typed into this panel.
      link.pickMarked(origin, range, ignoreShield) - read here (set by rage1.lua): the marked target part picked by
                           link.select.Mode. ignoreShield = true also returns targets that only have a respawn shield.
      link.select       - read here (set by rage1.lua): { Mode, RotateInterval }; the Multi-Target controls write to it.
      link.moveLockUntil - read here (set by rage1.lua during a shop trip): while os.clock() is below it this file
                           does not write the character's CFrame and does not fire.
      link.toolLockUntil - read here (set by rage1.lua during a stim use): while active this file neither equips
                           nor fires guns.
      link.velocityOf(part) - read here (set by rage1.lua): smoothed target velocity, used to project the target
                           distance for weapon choice. Missing = treated as zero velocity.

    Auto Use's gating: engaging is NOT tied to the Auto Use checkbox alone (ui.checkbox gives tab scripts no way
    to un-tick a checkbox from the outside), so the checkbox only records what the user wants ("requested"). A
    Heartbeat monitor engages the real effect only once all three dependencies are true, whatever bind mode
    (Hold / Toggle / Always) armed each of them, and disengages the instant any one of them turns off again.
    While engaged it shares Rapid Fire's own cooldown clock (lastActivate) so holding the mouse yourself and
    Auto Use firing never double the effective fire rate.

    Speed: the work is split in two. acquire() (target pick, weapon choice, mode) runs once per Heartbeat. actFast()
    (teleport follow, roam step, equip, fire) runs on RenderStepped, Stepped AND Heartbeat, so the first shot after the
    cooldown ends, or after a target appears, waits at most a third of a frame. It measures its own elapsed time, so
    movement speed does not depend on how many times per frame it runs. The weapon ladder is sorted once, not per frame.
    The game's own per-shot cooldown (client patch from Rapid Fire plus whatever the server enforces) still limits the
    fire rate; that part cannot be sped up from here.

    Teleport (checkbox "Auto Use Teleport"): while Auto Use has a target, the character is placed next to it every tick
    (Placement / Distance / Height / Speed, 0 speed = instant) and the weapon is chosen for that close distance.
    HvH mode (checkbox "HvH Mode") turns Teleport on and in addition:
      - picks the marked target at ANY distance (no gun range limit), because it teleports there;
      - uses the short HvH weapon switch interval;
      - "Pre-Position": a marked player that is alive but under a respawn shield is followed without ever being shot,
        so the first shot lands the instant the shield drops;
      - "Roam": when marked players are in the server but none can be targeted (dead / knocked out / respawning), the
        character moves around the whole map at RoamSpeed, hovering RoamHover studs over the ground. Every step is
        ray-checked against the ground, a point with no ground below (void) is never entered, and the last safe
        position is the fallback. The map area is taken from SpawnLocations, shop items, players and your own position
        (or a fixed RoamRadius around where roaming started);
      - "Pre-Equip": the close-range weapon is held while waiting.
    Multi-Target Select (Nearest / Lowest Health / Stick Until Dead / Rotate) is carried out by rage1.lua's pickMarked.

    Auto Use weapon ladder (tools in the Backpack, names include the brackets): the nearest alive marked target
    decides which gun is out. The smallest range that still covers the distance wins:
      distance <= 65  -> [TacticalShotgun]      distance <= 95 -> [Double-Barrel SG]      distance <= 250 -> [Revolver]
    Beyond the largest range nothing is equipped or fired (unless Teleport / HvH brings you into range). A target that
    dies drops out of the pick, so the next live marked player (or none) decides. Equipping uses Humanoid:EquipTool, at
    most once per SwitchInterval. The ranges are the user's numbers and are sliders below; the guns' own Range values
    were not measured here.

    Predictive weapon choice (without Teleport): the gun is picked for the distance after a Lookahead window (target
    velocity minus your own velocity), but only if that gun already covers the CURRENT distance, so a closing target
    switches down as it enters range and a retreating target pre-switches up without ever leaving a gap where nothing
    can hit. The held gun keeps Hysteresis extra studs of reach so a target hovering on a border does not flap the guns.
    With SkipEmpty, guns with no ammo or mid-reload are skipped for the next gun that covers the distance. Not
    measured: whether swapping away from a reloading gun cancels the reload in this game (hence the checkbox).

    Game-specific names carried over from the supplied script (not re-measured here):
      GunHandler.GetCanShoot; tool children ShootingCooldown / Ammo; tool attributes "Cooldown" / "Reloading";
      the Activated handler's script source contains "GunClient";
      ReplicatedStorage.MainRemotes.MainRemoteEvent:FireServer("ShootGun", _, origin, list, hitPos, hitInstance)
    Not measured: whether the server or an anti-cheat reacts to the teleports (misc2.lua loads spoofers/disabler.lua,
    which is not part of this rebuild), the map's size and shape (roam bounds are derived at runtime), and whether the
    map's ground parts are what the ground ray hits (decorative parts with CanCollide off are ignored).
]]
return function(ui, page, panelObj)
	local Players = game:GetService("Players")
	local UserInputService = game:GetService("UserInputService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local RunService = game:GetService("RunService")

	local env = getgenv()
	local link = env.FrostRage
	if type(link) ~= "table" then
		link = {}
		env.FrostRage = link
	end
	if link.stopGun then
		pcall(link.stopGun)
	end
	env.FrostRageRewrite = nil
	link.autoOn = false -- Auto Use dependency flag read by rage1.lua; set true/false below as Auto Use (dis)engages
	link.hvhActive = false

	local player = Players.LocalPlayer

	local CONFIG = {
		RapidFire = {
			RateMultiplier = 2,             -- 2 = twice the gun's own fire rate
			MinInterval = 0.04,             -- seconds; effective cooldown never goes below this
			HoldToFire = false,
			IgnoreCooldownAttribute = false, -- CanShoot refuses while the tool has a "Cooldown" attribute; clear it locally
		},
		BulletTeleport = {
			Distance = 3,                   -- studs in front of the target where the reported muzzle origin is placed
			Debug = false,                  -- print where each shot was moved and whether the target lost health
		},
		AutoUse = {
			UseMarkedStatus = true, -- true = pull targets from the Player List's "Target" status; false = manual usernames below
			ManualNames = {},       -- set [lowercased username] = true, filled from the textbox below
			SwitchWeapons = true,   -- false = fire whatever gun is already equipped, no range ladder
			SwitchInterval = 0.15,  -- seconds between equip attempts, so a target on a border can't flap guns
			Lookahead = 0.3,        -- seconds ahead the gun choice looks (roughly the equip delay)
			Hysteresis = 5,         -- studs of extra reach the held gun keeps, so border distances don't flap
			SkipEmpty = true,       -- skip guns with no ammo or mid-reload and fall to the next one that covers the distance
			Weapons = {             -- tool names include the brackets; ranges in studs, smallest covering range wins
				{ name = "[TacticalShotgun]", range = 65 },
				{ name = "[Double-Barrel SG]", range = 95 },
				{ name = "[Revolver]", range = 250 },
			},
			Teleport = {            -- untuned starting values
				Enabled = false,
				Placement = "Side", -- "Side" (stable bearing) | "Behind" (opposite the target's facing) | "Above"
				Distance = 10,      -- studs from the target (for "Above": studs over it)
				Height = 0,         -- extra studs up
				Speed = 0,          -- studs/s; 0 = instant
				PrePosition = true, -- follow a target that only has a respawn shield (never fires at it)
			},
			HvH = {                 -- untuned starting values
				Enabled = false,
				SwitchInterval = 0.04, -- seconds between equip attempts while HvH is on
				Roam = true,
				RoamSpeed = 260,    -- studs/s
				RoamHover = 6,      -- studs above the ground / roof under the character
				RoamRadius = 0,     -- 0 = derive the area from spawns, shops and players; else studs around where roaming started
				RoamMargin = 150,   -- studs added around the derived area
				PreEquip = true,
			},
		},
	}

	local canPatch = type(getconnections) == "function"
		and type(debug.getupvalues) == "function"
		and type(debug.setupvalue) == "function"
		and type(debug.info) == "function"

	local rapid = nil -- non-nil while Rapid Fire is installed
	local GunHandler, originalCanShoot
	local patched = {} -- [handler function] = { tool, index, base }
	local scannedTools = setmetatable({}, { __mode = "k" })
	local holding, lastActivate = false, 0 -- lastActivate is shared with Auto Use below so the two can't double-fire

	-- ====== Rapid Fire ======
	local function equippedGun()
		local character = player.Character
		local tool = character and character:FindFirstChildOfClass("Tool")
		if tool and tool:FindFirstChild("Ammo") and tool:FindFirstChild("Damage") and tool:FindFirstChild("Range") then
			return tool
		end
		return nil
	end

	local function baseCooldown(tool)
		local value = tool:FindFirstChild("ShootingCooldown")
		return value and tonumber(value.Value)
	end

	local function effectiveCooldown(base)
		local cfg = CONFIG.RapidFire
		if not canPatch then
			return base
		end
		return math.min(base, math.max(cfg.MinInterval, base / math.max(cfg.RateMultiplier, 1)))
	end

	local function applyCooldowns()
		for fn, entry in pairs(patched) do
			if entry.tool.Parent then
				pcall(debug.setupvalue, fn, entry.index, effectiveCooldown(entry.base))
			else
				patched[fn] = nil
			end
		end
	end

	-- Finds the game's Activated handler of a gun and the upvalue that holds its captured ShootingCooldown.
	local function patchTool(tool)
		if scannedTools[tool] then
			return false
		end
		local base = baseCooldown(tool)
		if not base then
			return false
		end
		local okList, list = pcall(getconnections, tool.Activated)
		if not okList then
			return false
		end
		for _, connection in ipairs(list) do
			local fn = connection.Function
			if type(fn) == "function" and not patched[fn] then
				local source = debug.info(fn, "s")
				if type(source) == "string" and string.find(source, "GunClient", 1, true) then
					local okUp, upvalues = pcall(debug.getupvalues, fn)
					if okUp and type(upvalues) == "table" then
						local found = nil
						for index, value in pairs(upvalues) do
							if value == base and (not found or index < found) then
								found = index
							end
						end
						if found then
							patched[fn] = { tool = tool, index = found, base = base }
							scannedTools[tool] = true
							return true
						end
					end
				end
			end
		end
		return false
	end

	local function scanContainer(container)
		if not container then
			return false
		end
		local added = false
		for _, child in ipairs(container:GetChildren()) do
			if child:IsA("Tool") and patchTool(child) then
				added = true
			end
		end
		return added
	end

	local function scanTools()
		local addedBackpack = scanContainer(player:FindFirstChildOfClass("Backpack"))
		local addedCharacter = scanContainer(player.Character)
		if addedBackpack or addedCharacter then
			applyCooldowns()
		end
	end

	local function wrappedGetCanShoot(character, tool, ...)
		if rapid and CONFIG.RapidFire.IgnoreCooldownAttribute and typeof(character) == "Instance" then
			local gun = tool or character:FindFirstChildWhichIsA("Tool")
			if gun and gun:GetAttribute("Cooldown") then
				gun:SetAttribute("Cooldown", nil)
			end
		end
		return originalCanShoot(character, tool, ...)
	end

	local function uninstallRapid()
		local current = rapid
		if not current then
			return
		end
		rapid = nil
		holding = false
		for _, connection in ipairs(current.connections) do
			connection:Disconnect()
		end
		if GunHandler.GetCanShoot == wrappedGetCanShoot then
			GunHandler.GetCanShoot = originalCanShoot
		end
		for fn, entry in pairs(patched) do
			pcall(debug.setupvalue, fn, entry.index, entry.base)
		end
		table.clear(patched)
		table.clear(scannedTools)
	end

	local function installRapid()
		if rapid then
			return true
		end
		local modules = ReplicatedStorage:FindFirstChild("Modules")
		local gunScript = modules and modules:FindFirstChild("GunHandler")
		local okGun, gun = false, nil
		if gunScript then
			okGun, gun = pcall(require, gunScript)
		end
		if not (okGun and type(gun) == "table" and type(gun.GetCanShoot) == "function") then
			warn("[Frost/Rage] could not load GunHandler.GetCanShoot; rapid fire was not installed")
			return false
		end
		if not canPatch then
			warn("[Frost/Rage] getconnections/debug.getupvalues/debug.setupvalue/debug.info missing: cooldown patch is off, hold-to-fire runs at the gun's own rate")
		end
		GunHandler, originalCanShoot = gun, gun.GetCanShoot

		local current = { connections = {} }
		rapid = current
		GunHandler.GetCanShoot = wrappedGetCanShoot

		table.insert(current.connections, UserInputService.InputBegan:Connect(function(input, processed)
			if input.UserInputType == Enum.UserInputType.MouseButton1 and not processed then
				holding = true
			end
		end))
		table.insert(current.connections, UserInputService.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 then
				holding = false
			end
		end))
		table.insert(current.connections, UserInputService.WindowFocusReleased:Connect(function()
			holding = false
		end))
		table.insert(current.connections, RunService.Heartbeat:Connect(function()
			if not (CONFIG.RapidFire.HoldToFire and holding) then
				return
			end
			local tool = equippedGun()
			local base = tool and baseCooldown(tool)
			if not base or tool.Ammo.Value <= 0 or tool:GetAttribute("Reloading") == true then
				return
			end
			local now = os.clock()
			if now - lastActivate >= effectiveCooldown(base) then
				lastActivate = now
				tool:Activate()
			end
		end))

		task.spawn(function()
			while rapid == current do
				if canPatch then
					pcall(scanTools)
				end
				task.wait(1)
			end
		end)
		return true
	end

	-- ====== Bullet Teleport ======
	local function reportTeleport(origin, sentOrigin, hitInstance)
		local model = typeof(hitInstance) == "Instance" and hitInstance:FindFirstAncestorOfClass("Model") or nil
		local humanoid = model and model:FindFirstChildOfClass("Humanoid")
		local before = humanoid and humanoid.Health
		task.wait(0.8)
		local after = humanoid and humanoid.Health
		local verdict = (before and after) and (after < before - 0.01 and "damage applied" or "no damage") or "no humanoid"
		print(("[Frost/Rage] bullet tp: origin moved %.1f studs, target %s hp %s -> %s (%s)"):format(
			(sentOrigin - origin).Magnitude,
			model and model.Name or "?",
			before and ("%.1f"):format(before) or "?",
			after and ("%.1f"):format(after) or "?",
			verdict))
	end

	-- Called from the FireServer hook. Must not make colon calls: they would overwrite the pending namecall method.
	local function rewriteShot(args)
		local cfg = CONFIG.BulletTeleport
		local shot = link.shot
		if not (shot and shot.part.Parent and os.clock() - shot.time < 0.25) then
			return false
		end
		if args[1] ~= "ShootGun" or typeof(args[3]) ~= "Vector3" then
			return false
		end
		local hitPosition, hitInstance = args[5], args[6]
		local list = args[4]
		if type(list) == "table" and list[1] then
			hitPosition, hitInstance = list[1].Result1, list[1].Result2
		end
		if typeof(hitPosition) ~= "Vector3" then
			return false
		end
		local origin = args[3]
		local delta = hitPosition - origin
		local distance = delta.Magnitude
		if distance <= cfg.Distance + 1 then
			return false
		end
		local sentOrigin = hitPosition - delta.Unit * math.min(cfg.Distance, distance - 1)
		args[3] = sentOrigin
		if cfg.Debug then
			task.defer(reportTeleport, origin, sentOrigin, hitInstance)
		end
		return true
	end

	-- One __namecall hook for the whole executor session; toggling only swaps env.FrostRageRewrite.
	local function ensureHook()
		if env.FrostRageHookInstalled then
			return true
		end
		if not (hookmetamethod and getnamecallmethod and setnamecallmethod and newcclosure) then
			warn("[Frost/Rage] hookmetamethod/getnamecallmethod/setnamecallmethod/newcclosure missing: bullet teleport is unavailable")
			return false
		end
		local remotes = ReplicatedStorage:FindFirstChild("MainRemotes")
		local remote = remotes and remotes:FindFirstChild("MainRemoteEvent")
		if not remote then
			warn("[Frost/Rage] ReplicatedStorage.MainRemotes.MainRemoteEvent not found: bullet teleport is unavailable")
			return false
		end
		local oldNamecall
		oldNamecall = hookmetamethod(game, "__namecall", newcclosure(function(self, ...)
			local method = getnamecallmethod()
			local rewrite = env.FrostRageRewrite
			if rewrite and self == remote and method == "FireServer" then
				local args = table.pack(...)
				local okRewrite, changed = pcall(rewrite, args)
				if okRewrite and changed then
					setnamecallmethod(method)
					return oldNamecall(self, table.unpack(args, 1, args.n))
				end
			end
			setnamecallmethod(method)
			return oldNamecall(self, ...)
		end))
		env.FrostRageHookInstalled = true
		return true
	end

	local function setTeleport(on)
		if on then
			if ensureHook() then
				env.FrostRageRewrite = rewriteShot
			end
		elseif env.FrostRageRewrite == rewriteShot then
			env.FrostRageRewrite = nil
		end
	end

	-- ====== Auto Use ======
	-- Target list: either the Player List's "Target" status (env.FROST_PLAYER_STATUS, shared with
	-- ui/players/playerlist.lua) or a manual, comma-separated username list typed below.
	local function currentTargets()
		local list = {}
		if CONFIG.AutoUse.UseMarkedStatus then
			local status = env.FROST_PLAYER_STATUS
			if type(status) == "table" then
				for _, plr in ipairs(Players:GetPlayers()) do
					if status[plr.UserId] == "Target" then
						list[#list + 1] = plr
					end
				end
			end
		else
			for _, plr in ipairs(Players:GetPlayers()) do
				if CONFIG.AutoUse.ManualNames[plr.Name:lower()] then
					list[#list + 1] = plr
				end
			end
		end
		return list
	end
	link.getTargets = currentTargets

	-- Must be true at the same moment, whatever bind mode (Hold / Toggle / Always) armed each one.
	local function dependenciesMet()
		return link.aimOn == true and rapid ~= nil and env.FrostRageRewrite == rewriteShot
	end

	local requestedAuto, engagedAuto = false, false

	local function disengageAuto(reason)
		if not engagedAuto then
			return
		end
		engagedAuto, link.autoOn, link.hvhActive = false, false, false
		if reason then
			warn("[Frost/Rage] Auto Use stopped: " .. reason)
		end
	end

	local function engageAuto()
		if engagedAuto then
			return
		end
		engagedAuto, link.autoOn = true, true
		print("[Frost/Rage] Auto Use engaged")
	end

	-- ---- small shared helpers ----
	local function moveLocked()
		return os.clock() < (link.moveLockUntil or 0)
	end
	local function toolLocked()
		return os.clock() < (link.toolLockUntil or 0)
	end
	local function hvhOn()
		return CONFIG.AutoUse.HvH.Enabled
	end
	local function tpOn()
		return CONFIG.AutoUse.Teleport.Enabled or CONFIG.AutoUse.HvH.Enabled
	end
	local function switchInterval()
		return hvhOn() and CONFIG.AutoUse.HvH.SwitchInterval or CONFIG.AutoUse.SwitchInterval
	end

	local function killHeight() -- workspace.FallenPartsDestroyHeight, with a safe fallback
		local ok, value = pcall(function() return workspace.FallenPartsDestroyHeight end)
		if ok and type(value) == "number" and value == value and value > -1e5 then
			return value
		end
		return -500
	end

	local function placeRoot(root, cframe)
		root.CFrame = cframe
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end

	-- distance between you and the target once the teleport has put you in place
	local function teleportReach()
		local cfg = CONFIG.AutoUse.Teleport
		if cfg.Placement == "Above" then
			return math.abs(cfg.Distance + cfg.Height)
		end
		return math.sqrt(cfg.Distance * cfg.Distance + cfg.Height * cfg.Height)
	end

	-- ---- weapon ladder ----
	local ladder = {}
	local function rebuildLadder() -- sorted once, and again whenever a range slider moves
		ladder = table.clone(CONFIG.AutoUse.Weapons)
		table.sort(ladder, function(a, b) return a.range < b.range end)
	end
	rebuildLadder()

	local function maxWeaponRange()
		local value = 0
		for _, weapon in ipairs(CONFIG.AutoUse.Weapons) do
			value = math.max(value, weapon.range)
		end
		return value
	end

	local function findTool(name)
		local character = player.Character
		local tool = character and character:FindFirstChild(name)
		if not (tool and tool:IsA("Tool")) then
			local backpack = player:FindFirstChildOfClass("Backpack")
			tool = backpack and backpack:FindFirstChild(name)
		end
		if tool and tool:IsA("Tool") then
			return tool
		end
		return nil
	end

	local function toolUsable(tool)
		if not tool then
			return false
		end
		local ammo = tool:FindFirstChild("Ammo")
		return ammo ~= nil and ammo.Value > 0 and tool:GetAttribute("Reloading") ~= true
	end

	-- Weapon ladder: smallest configured range that still covers the distance wins; the held gun gets Hysteresis
	-- extra studs so a border distance does not flap. With SkipEmpty, an empty or reloading gun is skipped.
	local function weaponFor(distance, heldName)
		local bonus = CONFIG.AutoUse.Hysteresis
		local skipEmpty = CONFIG.AutoUse.SkipEmpty
		for _, weapon in ipairs(ladder) do
			local reach = weapon.range + (weapon.name == heldName and bonus or 0)
			if distance <= reach and (not skipEmpty or toolUsable(findTool(weapon.name))) then
				return weapon
			end
		end
		return nil
	end

	-- With Teleport the gun is chosen for the distance you will have after the teleport. Without it: choose by the
	-- projected distance, but only if that gun already covers the current distance.
	local function chooseWeapon(root, part, heldName)
		if tpOn() then
			return weaponFor(teleportReach(), heldName)
		end
		local offset = part.Position - root.Position
		local current = offset.Magnitude
		local velocityOf = link.velocityOf
		local targetVelocity = type(velocityOf) == "function" and velocityOf(part) or Vector3.zero
		local relative = targetVelocity - root.AssemblyLinearVelocity -- own velocity is locally simulated, so it is reliable
		local future = (offset + relative * CONFIG.AutoUse.Lookahead).Magnitude
		local bonus = CONFIG.AutoUse.Hysteresis
		local weapon = weaponFor(future, heldName)
		if weapon and current <= weapon.range + (weapon.name == heldName and bonus or 0) then
			return weapon
		end
		return weaponFor(current, heldName)
	end

	local lastSwitch, missingWarned = 0, {}
	-- true once the wanted tool is in the character's hand; otherwise starts equipping it and returns false
	local function ensureEquipped(weapon)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return false
		end
		local held = character:FindFirstChildOfClass("Tool")
		if held and held.Name == weapon.name then
			return true
		end
		local now = os.clock()
		if now - lastSwitch < switchInterval() then
			return false
		end
		local tool = findTool(weapon.name)
		if not tool then
			if not missingWarned[weapon.name] then
				missingWarned[weapon.name] = true
				warn("[Frost/Rage] Auto Use: no tool named " .. weapon.name .. " in your backpack or hands")
			end
			return false
		end
		lastSwitch = now
		humanoid:EquipTool(tool)
		return false -- it is in the hand on a following frame; the loop below fires then
	end

	-- ---- teleport follow ----
	local follow = { who = nil, bearing = 0, flat = Vector3.new(0, 0, -1) }

	local function desiredCFrame(root, part)
		local cfg = CONFIG.AutoUse.Teleport
		local target = part.Position
		local position
		if cfg.Placement == "Above" then
			position = target + Vector3.new(0, cfg.Distance, 0)
		elseif cfg.Placement == "Behind" then
			local look = part.CFrame.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			if flat.Magnitude < 0.05 then
				flat = follow.flat
			else
				flat = flat.Unit
				follow.flat = flat
			end
			position = target - flat * cfg.Distance
		else -- "Side": keep one bearing per target, so a spinning or jittering target does not shake the character
			if follow.who ~= part.Parent then
				follow.who = part.Parent
				local away = root.Position - target
				follow.bearing = (away.X * away.X + away.Z * away.Z > 1) and math.atan2(away.Z, away.X) or 0
			end
			position = target + Vector3.new(math.cos(follow.bearing), 0, math.sin(follow.bearing)) * cfg.Distance
		end
		position += Vector3.new(0, cfg.Height, 0)
		if cfg.Placement == "Above" or (position - target).Magnitude < 0.05 then
			return CFrame.new(position)
		end
		return CFrame.lookAt(position, Vector3.new(target.X, position.Y, target.Z))
	end

	local function followPart(root, part, dt)
		local goal = desiredCFrame(root, part)
		if goal.Position.Y < killHeight() + 60 then
			return -- the target is next to the void: do not follow it there
		end
		local speed = CONFIG.AutoUse.Teleport.Speed
		local here = root.Position
		local delta = goal.Position - here
		local distance = delta.Magnitude
		local step = speed * dt
		if speed <= 0 or distance <= step or distance < 0.05 then
			placeRoot(root, goal)
		else
			placeRoot(root, CFrame.new(here + delta.Unit * step) * goal.Rotation)
		end
	end

	-- ---- roam: fast movement around the map while waiting for a marked player to respawn ----
	local roamKit = (function()
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.IgnoreWater = true
		pcall(function() params.RespectCanCollide = true end)
		local rng = Random.new()
		local R = { goal = nil, safe = nil, bounds = nil, boundsAt = 0, center = nil, ceiling = 0, started = false,
			spawns = nil, scanning = false, filterAt = 0 }

		local function refreshFilter(now)
			if now - R.filterAt < 0.5 then
				return
			end
			R.filterAt = now
			local list = {}
			for _, other in ipairs(Players:GetPlayers()) do
				if other.Character then
					list[#list + 1] = other.Character
				end
			end
			local ignored = workspace:FindFirstChild("Ignored")
			if ignored then
				list[#list + 1] = ignored
			end
			local folder = workspace:FindFirstChild("Players")
			if folder then
				list[#list + 1] = folder
			end
			params.FilterDescendantsInstances = list
		end

		-- ground height under (x, z), or nil when nothing solid is there (void)
		local function groundAt(x, z)
			local floorY = killHeight() + 40
			local top = R.ceiling
			local hit = workspace:Raycast(Vector3.new(x, top, z), Vector3.new(0, floorY - top, 0), params)
			if hit and hit.Position.Y > floorY then
				return hit.Position.Y
			end
			return nil
		end

		local function scanSpawns() -- once, in slices, so a big map does not stall a frame
			if R.spawns or R.scanning then
				return
			end
			R.scanning = true
			task.spawn(function()
				local found, count = {}, 0
				for _, inst in ipairs(workspace:GetDescendants()) do
					count += 1
					if count % 4000 == 0 then
						task.wait()
					end
					if inst:IsA("SpawnLocation") then
						found[#found + 1] = inst.Position
					end
				end
				R.spawns = found
				R.scanning = false
			end)
		end

		local function computeBounds(root)
			local cfg = CONFIG.AutoUse.HvH
			local center = R.center or root.Position
			if cfg.RoamRadius > 0 then
				local r = cfg.RoamRadius
				return center.X - r, center.X + r, center.Z - r, center.Z + r
			end
			local points = { root.Position }
			for _, point in ipairs(R.spawns or {}) do
				points[#points + 1] = point
			end
			local ignored = workspace:FindFirstChild("Ignored")
			local shop = ignored and ignored:FindFirstChild("Shop")
			if shop then
				for _, model in ipairs(shop:GetChildren()) do
					local head = model:IsA("Model") and model:FindFirstChild("Head")
					if head and head:IsA("BasePart") then
						points[#points + 1] = head.Position
					end
				end
			end
			for _, other in ipairs(Players:GetPlayers()) do
				local otherRoot = other.Character and other.Character:FindFirstChild("HumanoidRootPart")
				if otherRoot then
					points[#points + 1] = otherRoot.Position
				end
			end
			local minX, maxX, minZ, maxZ = math.huge, -math.huge, math.huge, -math.huge
			for _, point in ipairs(points) do
				minX, maxX = math.min(minX, point.X), math.max(maxX, point.X)
				minZ, maxZ = math.min(minZ, point.Z), math.max(maxZ, point.Z)
			end
			minX, maxX = minX - cfg.RoamMargin, maxX + cfg.RoamMargin
			minZ, maxZ = minZ - cfg.RoamMargin, maxZ + cfg.RoamMargin
			if maxX - minX < 200 then
				local middle = (minX + maxX) / 2
				minX, maxX = middle - 300, middle + 300
			end
			if maxZ - minZ < 200 then
				local middle = (minZ + maxZ) / 2
				minZ, maxZ = middle - 300, middle + 300
			end
			return minX, maxX, minZ, maxZ
		end

		local function pickGoal(root)
			local cfg = CONFIG.AutoUse.HvH
			local minX, maxX, minZ, maxZ = table.unpack(R.bounds)
			local here = root.Position
			for _ = 1, 16 do
				local x, z = rng:NextNumber(minX, maxX), rng:NextNumber(minZ, maxZ)
				if (Vector2.new(x, z) - Vector2.new(here.X, here.Z)).Magnitude > 60 then
					local y = groundAt(x, z)
					if y then
						return Vector3.new(x, y + cfg.RoamHover, z)
					end
				end
			end
			return nil
		end

		function R.reset()
			R.goal, R.started = nil, false
		end

		function R.step(root, dt)
			local cfg = CONFIG.AutoUse.HvH
			local now = os.clock()
			dt = math.min(dt, 0.1)
			refreshFilter(now)
			scanSpawns()
			if not R.started then
				R.started, R.center, R.ceiling, R.goal = true, root.Position, root.Position.Y + 250, nil
				R.bounds = nil
			end
			if not R.bounds or now - R.boundsAt > 5 then
				R.bounds = { computeBounds(root) }
				R.boundsAt = now
			end
			local here = root.Position
			if not groundAt(here.X, here.Z) then -- standing over the void: go back to the last spot that had ground
				if R.safe then
					placeRoot(root, CFrame.new(R.safe))
				end
				R.goal = nil
				return
			end
			if not R.goal then
				R.goal = pickGoal(root)
				if not R.goal then
					return
				end
			end
			local toGoal = Vector3.new(R.goal.X - here.X, 0, R.goal.Z - here.Z)
			local distance = toGoal.Magnitude
			if distance < 6 then
				R.goal = nil
				return
			end
			local direction = toGoal.Unit
			local stepLength = math.min(cfg.RoamSpeed * dt, distance)
			local nextX, nextZ = here.X + direction.X * stepLength, here.Z + direction.Z * stepLength
			local y = groundAt(nextX, nextZ)
			if not y then -- void ahead: never enter it, choose another goal
				R.goal = nil
				return
			end
			local position = Vector3.new(nextX, y + cfg.RoamHover, nextZ)
			R.safe = position
			placeRoot(root, CFrame.lookAt(position, position + direction))
		end
		return R
	end)()

	-- ---- per-frame brain ----
	-- auto.mode: "off" | "dead" | "none" | "target" | "shielded" | "waiting"
	local auto = { mode = "off", part = nil, loose = nil, weapon = nil, restWeapon = nil, lastTick = nil }

	-- Heavy part, once per Heartbeat: who is the target and which gun fits.
	local function acquire()
		link.hvhActive = engagedAuto and tpOn()
		auto.part, auto.loose, auto.weapon, auto.restWeapon = nil, nil, nil, nil
		if not engagedAuto then
			auto.mode = "off"
			return
		end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not (humanoid and root) or humanoid.Health <= 0 then
			auto.mode = "dead"
			return
		end
		local pickMarked = link.pickMarked
		if type(pickMarked) ~= "function" then
			auto.mode = "none"
			return
		end
		local held = character:FindFirstChildOfClass("Tool")
		local heldName = held and held.Name
		local tp = tpOn()
		local part = pickMarked(root.Position, tp and math.huge or maxWeaponRange())
		if part then
			auto.part, auto.mode = part, "target"
			if CONFIG.AutoUse.SwitchWeapons then
				auto.weapon = chooseWeapon(root, part, heldName)
			end
			return
		end
		if tp and CONFIG.AutoUse.Teleport.PrePosition then
			local loose = pickMarked(root.Position, math.huge, true)
			if loose then
				auto.loose, auto.mode = loose, "shielded"
				if CONFIG.AutoUse.SwitchWeapons then
					auto.restWeapon = weaponFor(teleportReach(), heldName)
				end
				return
			end
		end
		if #currentTargets() > 0 then
			auto.mode = "waiting"
			if tp and CONFIG.AutoUse.SwitchWeapons then
				auto.restWeapon = weaponFor(teleportReach(), heldName)
			end
		else
			auto.mode = "none"
		end
	end

	-- Cheap part, runs on RenderStepped, Stepped and Heartbeat: move, equip, fire. Uses its own clock for dt.
	local function actFast()
		if not engagedAuto then
			return
		end
		local now = os.clock()
		local dt = math.min(now - (auto.lastTick or now), 0.1)
		auto.lastTick = now
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not (humanoid and root) or humanoid.Health <= 0 then
			return
		end
		local mode = auto.mode
		local movable = not moveLocked()
		local tp = tpOn()

		if tp and movable then
			if mode == "target" then
				local part = auto.part
				if part and part.Parent then
					followPart(root, part, dt)
				end
			elseif mode == "shielded" then
				local part = auto.loose
				if part and part.Parent then
					followPart(root, part, dt)
				end
			end
		end
		if mode == "waiting" and hvhOn() and CONFIG.AutoUse.HvH.Roam and movable then
			roamKit.step(root, dt)
		else
			roamKit.reset()
		end

		if (mode == "waiting" or mode == "shielded") and hvhOn() and CONFIG.AutoUse.HvH.PreEquip
			and CONFIG.AutoUse.SwitchWeapons and auto.restWeapon and not toolLocked()
		then
			ensureEquipped(auto.restWeapon)
		end

		if mode ~= "target" or not movable or toolLocked() then
			return
		end
		local tool
		if CONFIG.AutoUse.SwitchWeapons then
			local weapon = auto.weapon
			if not weapon or not ensureEquipped(weapon) then
				return
			end
			tool = equippedGun()
			if not tool or tool.Name ~= weapon.name then
				return
			end
			local part = auto.part
			if not (part and part.Parent) then
				return
			end
			-- never spend ammo while out of reach of the chosen gun (glide still travelling, shop trip just ended, ...)
			if (part.Position - root.Position).Magnitude > weapon.range + CONFIG.AutoUse.Hysteresis + 2 then
				return
			end
		else
			tool = equippedGun()
			if not tool then
				return
			end
		end
		local base = baseCooldown(tool)
		if not base or tool.Ammo.Value <= 0 or tool:GetAttribute("Reloading") == true then
			return
		end
		if now - lastActivate >= effectiveCooldown(base) then
			lastActivate = now
			tool:Activate()
		end
	end

	local autoWarned = false
	local function guarded(fn)
		return function()
			local ok, err = pcall(fn)
			if not ok and not autoWarned then
				autoWarned = true
				warn("[Frost/Rage] Auto Use error (shown once): " .. tostring(err))
			end
		end
	end

	-- Runs continuously (not only while Auto Use is engaged) so it can pick engagement back up the moment all
	-- three dependencies line up.
	local autoConns = {
		RunService.Heartbeat:Connect(guarded(function()
			if requestedAuto and not engagedAuto and dependenciesMet() then
				engageAuto()
			elseif engagedAuto and not dependenciesMet() then
				disengageAuto("Silent Aim, Rapid Fire or Bullet Teleport was turned off")
			end
			acquire()
			actFast()
		end)),
		RunService.Stepped:Connect(guarded(actFast)),
		RunService.RenderStepped:Connect(guarded(actFast)),
	}

	link.stopGun = function()
		uninstallRapid()
		setTeleport(false)
		requestedAuto = false
		disengageAuto()
		for _, connection in ipairs(autoConns) do
			connection:Disconnect()
		end
		table.clear(autoConns)
		roamKit.reset()
		link.hvhActive = false
	end

	-- ====== controls ======
	local panel = ui.panel(page, 2, "Gun Mods")

	-- Menu checkbox bind semantics for a Rage module (the key never touches the checkmark):
	--   checkmark off          -> module off, the key does nothing
	--   checkmark on + Toggle  -> the key switches the module on / off (starts off)
	--   checkmark on + Hold    -> module works while the key is held
	--   checkmark on + Always  -> module works while the checkmark is on (not listed in the Keybinds panel)
	-- The menu's checkbox owns the bind table; it is found through the upvalues of ui.checkbox and its flip / enabled /
	-- setMode entries are replaced so Toggle flips a separate key flag and the Keybinds panel lists only working modules.
	local function findBind(onHoldFn)
		if type(debug.getupvalues) ~= "function" then
			return nil
		end
		local okUp, upvalues = pcall(debug.getupvalues, ui.checkbox)
		if not okUp or type(upvalues) ~= "table" then
			return nil
		end
		for _, value in pairs(upvalues) do
			if type(value) == "table" then
				local last = value[#value]
				if type(last) == "table" and last.onHold == onHoldFn then
					return last
				end
			end
		end
		return nil
	end

	local function keyedModule(target, name, key, apply)
		local armed, keyOn, lastDown = false, false, false
		local bind = nil
		local function active()
			if not armed then return false end
			if not bind then return lastDown end -- fallback: only the menu's own Hold / Always reports reach the module
			if bind.mode == "Toggle" then return keyOn end
			if bind.mode == "Hold" then return bind.held == true end
			return true
		end
		local function refresh()
			apply(active())
		end
		local function onHold(down)
			lastDown = down
			refresh()
		end
		ui.checkbox(target, name, false, function(on)
			armed = on
			if not on then keyOn = false end
			refresh()
		end, { key = key, mode = "Toggle", onHold = onHold })

		bind = findBind(onHold)
		if not bind then
			warn("[Frost/Rage] could not reach the menu's bind table for " .. name
				.. ": set its key mode to Hold or Always (Toggle would flip the checkmark and leave the module idle)")
			return
		end
		bind.flip = function()
			if armed then
				keyOn = not keyOn
				refresh()
			end
		end
		bind.enabled = function() -- also what the Keybinds panel reads: listed only while the module is really working
			if bind.mode == "Toggle" then return armed and keyOn end
			if bind.mode == "Hold" then return armed end -- lets the menu register the held key; the panel also needs held
			return false
		end
		local menuSetMode = bind.setMode
		bind.setMode = function(mode)
			keyOn = false
			menuSetMode(mode)
			refresh()
		end
	end

	keyedModule(panel, "Rapid Fire", Enum.KeyCode.B, function(active)
		if active then installRapid() else uninstallRapid() end
	end)
	ui.slider(panel, "Fire Rate Multiplier", 1, 8, CONFIG.RapidFire.RateMultiplier, function(v)
		CONFIG.RapidFire.RateMultiplier = v
		if rapid then applyCooldowns() end
	end)
	ui.slider(panel, "Min Interval (ms)", 10, 200, math.floor(CONFIG.RapidFire.MinInterval * 1000 + 0.5), function(v)
		CONFIG.RapidFire.MinInterval = v / 1000
		if rapid then applyCooldowns() end
	end)
	ui.checkbox(panel, "Hold To Fire", CONFIG.RapidFire.HoldToFire, function(on) CONFIG.RapidFire.HoldToFire = on end)
	ui.checkbox(panel, "Clear Cooldown Attribute", CONFIG.RapidFire.IgnoreCooldownAttribute, function(on)
		CONFIG.RapidFire.IgnoreCooldownAttribute = on
	end)

	keyedModule(panel, "Bullet Teleport", Enum.KeyCode.N, setTeleport)
	ui.slider(panel, "Teleport Distance", 1, 20, CONFIG.BulletTeleport.Distance, function(v)
		CONFIG.BulletTeleport.Distance = v
	end)
	ui.checkbox(panel, "Teleport Debug Print", CONFIG.BulletTeleport.Debug, function(on)
		CONFIG.BulletTeleport.Debug = on
	end)

	-- Auto Use: a player or several, set as Target, get shot at automatically once Silent Aim, Rapid Fire and
	-- Bullet Teleport are all currently on (whatever bind mode armed each). Turning this checkbox on while a
	-- dependency is still off just arms the request: it engages itself the moment all three line up, and
	-- disengages the instant any one of them drops, without needing to be re-ticked.
	ui.dropdown(panel, "Auto Use Target Source", { "Marked (Player List)", "Manual Usernames" },
		CONFIG.AutoUse.UseMarkedStatus and "Marked (Player List)" or "Manual Usernames", function(v)
			CONFIG.AutoUse.UseMarkedStatus = v == "Marked (Player List)"
		end)
	ui.textbox(panel, "Manual usernames, comma separated", function(text)
		local names = {}
		for name in text:gmatch("[^,]+") do
			local trimmed = name:match("^%s*(.-)%s*$"):lower()
			if trimmed ~= "" then names[trimmed] = true end
		end
		CONFIG.AutoUse.ManualNames = names
	end)
	ui.checkbox(panel, "Auto Use", false, function(on)
		requestedAuto = on
		if on then
			if not dependenciesMet() then
				warn("[Frost/Rage] Auto Use is waiting: turn on Silent Aim, Rapid Fire and Bullet Teleport first (any bind mode)")
			end
		else
			disengageAuto()
		end
	end)
	ui.checkbox(panel, "Auto Switch Weapons", CONFIG.AutoUse.SwitchWeapons, function(on)
		CONFIG.AutoUse.SwitchWeapons = on
	end)
	ui.checkbox(panel, "Skip Empty / Reloading Guns", CONFIG.AutoUse.SkipEmpty, function(on) CONFIG.AutoUse.SkipEmpty = on end)
	ui.slider(panel, "Weapon Lookahead (ms)", 0, 1000, math.floor(CONFIG.AutoUse.Lookahead * 1000 + 0.5), function(v)
		CONFIG.AutoUse.Lookahead = v / 1000
	end)
	ui.slider(panel, "Weapon Switch Hysteresis", 0, 30, CONFIG.AutoUse.Hysteresis, function(v)
		CONFIG.AutoUse.Hysteresis = v
	end)
	ui.slider(panel, "Weapon Switch Interval (ms)", 50, 600, math.floor(CONFIG.AutoUse.SwitchInterval * 1000 + 0.5), function(v)
		CONFIG.AutoUse.SwitchInterval = v / 1000
	end)
	for _, weapon in ipairs(CONFIG.AutoUse.Weapons) do
		ui.slider(panel, weapon.name .. " Range", 10, 500, weapon.range, function(v)
			weapon.range = v
			rebuildLadder()
		end)
	end

	-- Teleport: put the character next to the Auto Use target every tick.
	ui.checkbox(panel, "Auto Use Teleport", CONFIG.AutoUse.Teleport.Enabled, function(on)
		CONFIG.AutoUse.Teleport.Enabled = on
	end)
	local PLACEMENTS = { ["Side (stable)"] = "Side", ["Behind"] = "Behind", ["Above"] = "Above" }
	ui.dropdown(panel, "Teleport Placement", { "Side (stable)", "Behind", "Above" }, "Side (stable)", function(v)
		CONFIG.AutoUse.Teleport.Placement = PLACEMENTS[v] or "Side"
	end)
	ui.slider(panel, "Auto Use TP Distance", 2, 40, CONFIG.AutoUse.Teleport.Distance, function(v)
		CONFIG.AutoUse.Teleport.Distance = v
	end)
	ui.slider(panel, "Auto Use TP Height", -10, 20, CONFIG.AutoUse.Teleport.Height, function(v)
		CONFIG.AutoUse.Teleport.Height = v
	end)
	ui.slider(panel, "Auto Use TP Speed (0 = instant)", 0, 3000, CONFIG.AutoUse.Teleport.Speed, function(v)
		CONFIG.AutoUse.Teleport.Speed = v
	end)
	ui.checkbox(panel, "Pre-Position On Respawn Shield", CONFIG.AutoUse.Teleport.PrePosition, function(on)
		CONFIG.AutoUse.Teleport.PrePosition = on
	end)

	-- HvH: teleport at any distance, faster weapon switches, roam while the targets are down.
	ui.checkbox(panel, "HvH Mode", CONFIG.AutoUse.HvH.Enabled, function(on)
		CONFIG.AutoUse.HvH.Enabled = on
	end)
	ui.checkbox(panel, "HvH Roam While Waiting", CONFIG.AutoUse.HvH.Roam, function(on)
		CONFIG.AutoUse.HvH.Roam = on
	end)
	ui.slider(panel, "HvH Roam Speed", 50, 1500, CONFIG.AutoUse.HvH.RoamSpeed, function(v)
		CONFIG.AutoUse.HvH.RoamSpeed = v
	end)
	ui.slider(panel, "HvH Roam Hover", 2, 40, CONFIG.AutoUse.HvH.RoamHover, function(v)
		CONFIG.AutoUse.HvH.RoamHover = v
	end)
	ui.slider(panel, "HvH Roam Radius (0 = auto)", 0, 3000, CONFIG.AutoUse.HvH.RoamRadius, function(v)
		CONFIG.AutoUse.HvH.RoamRadius = v
	end)
	ui.slider(panel, "HvH Weapon Switch (ms)", 10, 300, math.floor(CONFIG.AutoUse.HvH.SwitchInterval * 1000 + 0.5), function(v)
		CONFIG.AutoUse.HvH.SwitchInterval = v / 1000
	end)
	ui.checkbox(panel, "HvH Pre-Equip While Waiting", CONFIG.AutoUse.HvH.PreEquip, function(on)
		CONFIG.AutoUse.HvH.PreEquip = on
	end)

	-- Several marked players: which one first. Carried out by rage1.lua's pickMarked through link.select.
	ui.dropdown(panel, "Multi-Target Select", { "Nearest", "Lowest Health", "Stick Until Dead", "Rotate" }, "Nearest",
		function(v)
			if type(link.select) == "table" then
				link.select.Mode = v
			end
		end)
	ui.slider(panel, "Rotate Interval (ms)", 500, 10000, 2500, function(v)
		if type(link.select) == "table" then
			link.select.RotateInterval = v / 1000
		end
	end)
end
