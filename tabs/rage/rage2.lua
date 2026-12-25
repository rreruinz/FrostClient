--[[
    Frost Client - Rage tab, RIGHT panel (tabs/rage/rage2.lua)
    Gun mods: Rapid Fire (cooldown upvalue patch + hold-to-fire), Bullet Teleport (FireServer origin rewrite),
    and Auto Use (auto-fires at marked targets without you having to aim) with Teleport, HvH mode and Void Spam.
    Controls are rows with a gear: the gear opens a pop-out card with that feature's options (same system as combat1.lua).

    Cross-file contract on getgenv().FrostRage (unchanged, shared with rage1.lua's Silent Aim and medic):
      link.shot / link.aimOn / link.pickMarked / link.select / link.velocityOf - set by rage1.lua, read here.
      link.autoOn       - set here: true only while Auto Use is engaged (requested AND Silent Aim, Rapid Fire and
                           Bullet Teleport are all on). rage1.lua reads it to prefer the marked-target pick.
      link.hvhActive    - set here: true while Auto Use is engaged with Teleport or HvH on (this file moves the character).
      link.getTargets() - set here: array of Player instances marked as Auto Use targets (Player List "Target" status from
                           env.FROST_PLAYER_STATUS, or a manual username list).
      link.moveLockUntil - set by rage1.lua during a shop trip: while os.clock() is below it this file does not write
                           the character's CFrame and does not fire.
      link.toolLockUntil - set by rage1.lua during a stim use: while active this file neither equips nor fires.

    Auto Use gating: the checkbox only records what the user wants ("requested"). A Heartbeat monitor engages the real
    effect once Silent Aim, Rapid Fire and Bullet Teleport are all on (any bind mode) and disengages the instant one drops.
    While engaged it shares Rapid Fire's cooldown clock (lastActivate) so holding the mouse and Auto Use never double the rate.

    Speed: acquire() (target pick, weapon choice, mode) runs once per Heartbeat. actFast() (teleport follow, roam, equip,
    fire) runs on RenderStepped, Stepped AND Heartbeat. The game's own per-shot cooldown still limits the fire rate.

    Teleport: while Auto Use has a target the character is placed next to it every tick (Placement / Distance / Height /
    Speed, 0 = instant). HvH mode turns Teleport on and also: picks the marked target at ANY distance, uses the short
    weapon switch interval, Pre-Position (follows a respawn-shielded target without shooting), Roam (moves around the map
    while marked players are down, ground-ray checked, never into the void) and Pre-Equip.

    Void Spam (HvH only; selection in the "Void Spam" gear): Off | Spam | Hold.
      Spam - the character alternates, frame by frame, between a spot in the void and the real teleport spot. Void frames
             and home frames per cycle are sliders. Frames are counted on Heartbeat, so the three per-frame callers agree.
      Hold - the character stays in the void while Auto Use is engaged; shots still go out through Bullet Teleport.
      Void spot: "Below Map" = under the target's X/Z at (FallenPartsDestroyHeight + Depth); "Far Out" = the same height,
      pushed Far studs along +X. The height is never closer than 25 studs to FallenPartsDestroyHeight. On disengage, on
      stop, or whenever Auto Use is not following a target, a character found below the void band is put back on the last
      position that was above it.
      NOT measured: whether the server or an anti-cheat reacts to this, whether hits register while you are in the void,
      whether replication samples the void frames or the home frames, and the map's real kill height. All values untuned.

    Weapon ladder (tools in the Backpack, names include the brackets): the smallest range that still covers the distance wins:
      distance <= 65 -> [TacticalShotgun]   <= 95 -> [Double-Barrel SG]   <= 250 -> [Revolver]
    Predictive choice (without Teleport): the gun is picked for the distance after Lookahead, only if it already covers the
    CURRENT distance; the held gun keeps Hysteresis extra studs. SkipEmpty skips guns with no ammo or mid-reload.

    Game-specific names carried over from the supplied script (not re-measured here):
      GunHandler.GetCanShoot; tool children ShootingCooldown / Ammo; tool attributes "Cooldown" / "Reloading";
      the Activated handler's script source contains "GunClient";
      ReplicatedStorage.MainRemotes.MainRemoteEvent:FireServer("ShootGun", _, origin, list, hitPos, hitInstance)
    Not measured: anti-cheat reaction to teleports (misc2.lua loads spoofers/disabler.lua, not part of this rebuild), the
    map's size and shape (roam bounds are derived at runtime), the guns' own Range values.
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
	link.autoOn = false
	link.hvhActive = false

	local player = Players.LocalPlayer

	local CONFIG = {
		RapidFire = {
			RateMultiplier = 2, MinInterval = 0.04, HoldToFire = false, IgnoreCooldownAttribute = false,
			Burst = 1,      -- Activates per due check (1-4); the game's own handler may still reject extras in the same instant
			Stats = false,  -- print Activates/s and ShootGun FireServer calls/s every 2 s
			TailShots = 4,        -- once Ammo.Value <= this, shots are paced at TailInterval and Burst drops to 1 (0 = off). UNTUNED
			TailInterval = 0.06,  -- seconds between shots inside the tail. UNTUNED
			Trace = false,        -- print every Activate and every Ammo / Reloading / Cooldown change with os.clock() stamps
		},
		BulletTeleport = { Distance = 3, Debug = false },
		AutoUse = {
			UseMarkedStatus = true,
			ManualNames = {},       -- set [lowercased username] = true, filled from the textbox
			SwitchWeapons = true,
			SwitchInterval = 0.15,
			Lookahead = 0.3,
			Hysteresis = 5,
			SkipEmpty = true,
			Weapons = {
				{ name = "[TacticalShotgun]", range = 65 },
				{ name = "[Double-Barrel SG]", range = 95 },
				{ name = "[Revolver]", range = 250 },
			},
			Teleport = {            -- untuned starting values
				Enabled = false, Placement = "Side", Distance = 10, Height = 0, Speed = 0, PrePosition = true,
			},
			HvH = {                 -- untuned starting values
				Enabled = false, SwitchInterval = 0.04, Roam = true, RoamSpeed = 260, RoamHover = 6, RoamRadius = 0,
				RoamMargin = 150, PreEquip = true,
				Void = {
					Mode = "Off",       -- "Off" | "Spam" | "Hold"
					Place = "Below Map",-- "Below Map" | "Far Out"
					Depth = 100,        -- studs above FallenPartsDestroyHeight (never closer than 25)
					Far = 3000,         -- studs along +X for "Far Out"
					VoidFrames = 1,     -- Spam: frames spent in the void per cycle
					HomeFrames = 1,     -- Spam: frames spent at the real spot per cycle
					FireInVoid = true,  -- false = only fire on home frames
				},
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
	local holding, lastActivate = false, 0 -- lastActivate is shared with Auto Use so the two can't double-fire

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

	local stat = { activations = 0, shots = 0 }

	local function inTail(tool) -- the last few rounds of the magazine
		local tail = CONFIG.RapidFire.TailShots
		local ammo = tool:FindFirstChild("Ammo")
		return tail > 0 and ammo ~= nil and ammo.Value <= tail
	end

	-- the interval between two of OUR Activates: the normal rapid interval, stretched inside the tail
	local function shotInterval(tool, base)
		local interval = effectiveCooldown(base)
		if inTail(tool) then
			interval = math.max(interval, CONFIG.RapidFire.TailInterval)
		end
		return interval
	end

	local function traceLine(tool, what, value) -- printed on a deferred thread so the print does not delay the shot
		if CONFIG.RapidFire.Trace then
			task.defer(print, ("[Frost/Rage] trace %.3f %s %s %s"):format(os.clock(), tool.Name, what, tostring(value)))
		end
	end

	local function fireTool(tool) -- one place that fires: Rapid Fire hold-to-fire and Auto Use both use it
		local count = math.clamp(math.floor(CONFIG.RapidFire.Burst), 1, 4)
		if inTail(tool) then
			count = 1 -- a burst in the tail can zero the ammo counter before the server has confirmed the earlier shots
		end
		for _ = 1, count do
			if tool.Ammo.Value <= 0 then
				break
			end
			stat.activations += 1
			if CONFIG.RapidFire.Trace then
				traceLine(tool, "Activate", ("ammo=%s reloading=%s cooldownAttr=%s"):format(
					tostring(tool.Ammo.Value), tostring(tool:GetAttribute("Reloading")), tostring(tool:GetAttribute("Cooldown"))))
			end
			tool:Activate()
		end
	end

	-- Trace only: logs the replicated state changes of every gun, one set of listeners per tool.
	local traced = setmetatable({}, { __mode = "k" })
	local function traceTool(tool)
		local current = rapid
		if not current or traced[tool] or not tool:IsA("Tool") then
			return
		end
		local ammo = tool:FindFirstChild("Ammo")
		if not ammo then
			return
		end
		traced[tool] = true
		table.insert(current.connections, ammo.Changed:Connect(function(value) traceLine(tool, "Ammo", value) end))
		table.insert(current.connections, tool:GetAttributeChangedSignal("Reloading"):Connect(function()
			traceLine(tool, "Reloading", tool:GetAttribute("Reloading"))
		end))
		table.insert(current.connections, tool:GetAttributeChangedSignal("Cooldown"):Connect(function()
			traceLine(tool, "Cooldown", tool:GetAttribute("Cooldown"))
		end))
	end
	local function traceAll()
		for _, container in ipairs({ player:FindFirstChildOfClass("Backpack"), player.Character }) do
			if container then
				for _, child in ipairs(container:GetChildren()) do
					traceTool(child)
				end
			end
		end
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
		table.clear(traced)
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
		local function holdStep()
			if not (CONFIG.RapidFire.HoldToFire and holding) then
				return
			end
			local tool = equippedGun()
			local base = tool and baseCooldown(tool)
			if not base or tool.Ammo.Value <= 0 or tool:GetAttribute("Reloading") == true then
				return
			end
			local now = os.clock()
			if now - lastActivate >= shotInterval(tool, base) then
				lastActivate = now
				fireTool(tool)
			end
		end
		-- three checks per frame instead of one: the next shot waits at most a third of a frame once the cooldown ends
		table.insert(current.connections, RunService.Heartbeat:Connect(holdStep))
		table.insert(current.connections, RunService.Stepped:Connect(holdStep))
		table.insert(current.connections, RunService.RenderStepped:Connect(holdStep))

		task.spawn(function() -- rate readout: Activates/s vs ShootGun calls/s tells you WHERE the cap is
			while rapid == current do
				task.wait(2)
				if CONFIG.RapidFire.Stats then
					print(("[Frost/Rage] rapid: %.1f Activates/s, %.1f ShootGun FireServer/s (needs Bullet Teleport on to count the latter)")
						:format(stat.activations / 2, stat.shots / 2))
				end
				stat.activations, stat.shots = 0, 0
			end
		end)

		task.spawn(function()
			while rapid == current do
				if canPatch then
					pcall(scanTools)
				end
				if CONFIG.RapidFire.Trace then
					pcall(traceAll)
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
		if args[1] == "ShootGun" then
			stat.shots += 1
		end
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

	local function dependenciesMet()
		return link.aimOn == true and rapid ~= nil and env.FrostRageRewrite == rewriteShot
	end

	local requestedAuto, engagedAuto = false, false
	local rescueFromVoid -- defined with the void helpers below

	local function disengageAuto(reason)
		if not engagedAuto then
			return
		end
		engagedAuto, link.autoOn, link.hvhActive = false, false, false
		if rescueFromVoid then
			rescueFromVoid()
		end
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

	-- ---- void spam ----
	local frameNo = 0       -- advanced once per Heartbeat in acquire(), so all three per-frame callers see the same frame
	local lastSafe = nil    -- last CFrame that was above the void band

	local function voidCfg()
		return CONFIG.AutoUse.HvH.Void
	end
	local function voidActive() -- Void Spam only exists inside HvH mode
		return hvhOn() and voidCfg().Mode ~= "Off"
	end
	local function voidY()
		local kill = killHeight()
		return math.max(kill + voidCfg().Depth, kill + 25)
	end
	local function voidBandTop()
		return voidY() + 15
	end
	local function inVoidPhase()
		if not voidActive() then
			return false
		end
		local cfg = voidCfg()
		if cfg.Mode == "Hold" then
			return true
		end
		local voidFrames, homeFrames = math.max(cfg.VoidFrames, 1), math.max(cfg.HomeFrames, 1)
		return frameNo % (voidFrames + homeFrames) < voidFrames
	end
	local function voidPosition(from)
		local cfg = voidCfg()
		local x = from.X + (cfg.Place == "Far Out" and cfg.Far or 0)
		return Vector3.new(x, voidY(), from.Z)
	end

	rescueFromVoid = function()
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if root and lastSafe and root.Position.Y <= voidBandTop() then
			placeRoot(root, lastSafe)
		end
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
	local function rebuildLadder()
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

	local function chooseWeapon(root, part, heldName)
		if tpOn() then
			return weaponFor(teleportReach(), heldName)
		end
		local offset = part.Position - root.Position
		local current = offset.Magnitude
		local velocityOf = link.velocityOf
		local targetVelocity = type(velocityOf) == "function" and velocityOf(part) or Vector3.zero
		local relative = targetVelocity - root.AssemblyLinearVelocity
		local future = (offset + relative * CONFIG.AutoUse.Lookahead).Magnitude
		local bonus = CONFIG.AutoUse.Hysteresis
		local weapon = weaponFor(future, heldName)
		if weapon and current <= weapon.range + (weapon.name == heldName and bonus or 0) then
			return weapon
		end
		return weaponFor(current, heldName)
	end

	local lastSwitch, missingWarned = 0, {}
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
		return false
	end

	-- ---- teleport follow ----
	local follow = { who = nil, bearing = 0, flat = Vector3.new(0, 0, -1), home = nil }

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
		else -- "Side": one bearing per target, so a spinning or jittering target does not shake the character
			if follow.who ~= part.Parent then
				follow.who = part.Parent
				local away = (follow.home or root.Position) - target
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

	-- Returns true when the character was put in the void this call (Void Spam), false otherwise.
	local function followPart(root, part, dt)
		local goal = desiredCFrame(root, part)
		if goal.Position.Y < killHeight() + 60 then
			return false -- the target is next to the void: do not follow it there
		end
		local speed = CONFIG.AutoUse.Teleport.Speed
		local here = (voidActive() and follow.home) or root.Position -- root may be in the void; use the real spot
		local delta = goal.Position - here
		local distance = delta.Magnitude
		local step = speed * dt
		local placed
		if speed <= 0 or distance <= step or distance < 0.05 then
			placed = goal
		else
			placed = CFrame.new(here + delta.Unit * step) * goal.Rotation
		end
		follow.home = placed.Position
		if inVoidPhase() then
			placeRoot(root, CFrame.new(voidPosition(placed.Position)) * placed.Rotation)
			return true
		end
		placeRoot(root, placed)
		return false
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

		local function groundAt(x, z) -- ground height under (x, z), or nil when nothing solid is there (void)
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
		frameNo += 1
		link.hvhActive = engagedAuto and tpOn()
		auto.part, auto.loose, auto.weapon, auto.restWeapon = nil, nil, nil, nil
		if not engagedAuto then
			auto.mode = "off"
			follow.home = nil
			return
		end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local root = character and character:FindFirstChild("HumanoidRootPart")
		if not (humanoid and root) or humanoid.Health <= 0 then
			auto.mode = "dead"
			follow.home, lastSafe = nil, nil
			return
		end
		local pickMarked = link.pickMarked
		if type(pickMarked) ~= "function" then
			auto.mode = "none"
			follow.home = nil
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
		follow.home = nil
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
		if root.Position.Y > voidBandTop() then
			lastSafe = root.CFrame
		end
		local mode = auto.mode
		local movable = not moveLocked()
		local tp = tpOn()
		local inVoid = false

		if tp and movable and (mode == "target" or mode == "shielded") then
			local part = mode == "target" and auto.part or auto.loose
			if part and part.Parent then
				inVoid = followPart(root, part, dt)
			end
		elseif movable and root.Position.Y <= voidBandTop() then
			rescueFromVoid() -- Auto Use is not following anyone: never leave the character down in the void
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
		if inVoid and not voidCfg().FireInVoid then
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
			-- never spend ammo while out of reach of the chosen gun; the real spot is used while in the void
			local from = (inVoid and follow.home) or root.Position
			if (part.Position - from).Magnitude > weapon.range + CONFIG.AutoUse.Hysteresis + 2 then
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
		if now - lastActivate >= shotInterval(tool, base) then
			lastActivate = now
			fireTool(tool)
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
	local menuGuiRef = panelObj:FindFirstAncestorOfClass("ScreenGui")
	if menuGuiRef then
		menuGuiRef.Destroying:Connect(function()
			if link.stopGun then pcall(link.stopGun) end
		end)
	end

	-- ====== gear kit (same pop-out system as combat1.lua; copy kept in rage1.lua and rage2.lua) ======
	-- Rows sit in the panel; every gear opens a pop-out card with that feature's options. Falls back to flat controls
	-- in the panel when the menu's Main frame cannot be found.
	local function buildGearKit(panelRef)
		local TweenService = game:GetService("TweenService")
		local SoundService = game:GetService("SoundService")
		local menuGui = panelRef:FindFirstAncestorOfClass("ScreenGui")
		local mainFrame = panelRef:FindFirstAncestor("Main") or (menuGui and menuGui:FindFirstChild("Main"))
		local kit = { pops = {}, flat = mainFrame == nil }
		local function nextOrder()
			local last = 0
			for _, child in ipairs(panelRef:GetChildren()) do
				if child:IsA("GuiObject") then last = math.max(last, child.LayoutOrder) end
			end
			return last + 1
		end
		if kit.flat then
			warn("[Frost/Rage] menu Main frame not found: gear pop-outs are replaced by flat controls")
			function kit.newPop() local p = { content = panelRef }; kit.pops[#kit.pops + 1] = p; return p end
			function kit.finish() end
			function kit.header() end
			function kit.checkRow(_, name, default, callback, bind) ui.checkbox(panelRef, name, default, callback, bind) end
			function kit.gearRow() end
			function kit.close() end
			return kit
		end
		local mainScale = mainFrame:FindFirstChildOfClass("UIScale") or { Scale = 1 }
		local function tw(obj, props, time, style)
			TweenService:Create(obj, TweenInfo.new(time or 0.16, style or Enum.EasingStyle.Quad), props):Play()
		end
		local function mk(class, props, parent)
			local o = Instance.new(class)
			for k, v in pairs(props) do o[k] = v end
			if o:IsA("GuiObject") and props.BorderSizePixel == nil then o.BorderSizePixel = 0 end
			o.Parent = parent
			return o
		end
		local title = panelRef:FindFirstChildOfClass("TextLabel")
		local mainStroke = mainFrame:FindFirstChildOfClass("UIStroke")
		local Pal = {
			Sidebar = panelRef.BackgroundColor3,
			Stroke = mainStroke and mainStroke.Color or Color3.fromRGB(56, 65, 80),
			Muted = title and title.TextColor3 or Color3.fromRGB(139, 149, 165),
			Font = title and title.Font or Enum.Font.Gotham,
		}
		Pal.Text, Pal.SurfaceHi, Pal.Accent = Pal.Muted, Pal.Stroke, Pal.Muted
		local clickSnd = SoundService:FindFirstChild("FrostClick")
		local function click()
			if clickSnd then SoundService:PlayLocalSound(clickSnd) end
		end

		local POP_W, POP_MAXH = 236, 440
		local openPop = nil

		function kit.newPop(titleText)
			local pop = { isOpen = false }
			local catcher = mk("TextButton", {
				Text = "", AutoButtonColor = false, BackgroundColor3 = Color3.fromRGB(10, 13, 18),
				BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 30, Visible = false, Active = true,
			}, mainFrame)
			mk("UICorner", { CornerRadius = UDim.new(0, 10) }, catcher)
			local card = mk("Frame", {
				BackgroundColor3 = Pal.Sidebar, AnchorPoint = Vector2.new(1, 0), ClipsDescendants = true, Active = true,
				Size = UDim2.fromOffset(POP_W, 60),
			}, catcher)
			mk("UICorner", { CornerRadius = UDim.new(0, 10) }, card)
			mk("UIStroke", { Color = Pal.Stroke }, card)
			local popScale = mk("UIScale", { Scale = 1 }, card)
			local scroll = mk("ScrollingFrame", {
				BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), CanvasSize = UDim2.new(),
				AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y,
				ScrollBarThickness = 2, ScrollBarImageColor3 = Pal.Stroke,
			}, card)
			local content = mk("Frame", {
				BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
			}, scroll)
			content:SetAttribute("Id", page.frame.Name .. "/" .. titleText)
			local layout = mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, content)
			mk("UIPadding", {
				PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10),
				PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12),
			}, content)

			function pop.addHeader() -- built after the palette is sampled
				local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 20), LayoutOrder = 0 }, content)
				mk("TextLabel", {
					Text = titleText, Font = Pal.Font, TextSize = 14, TextColor3 = Pal.Text, BackgroundTransparency = 1,
					TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 1, 0),
				}, h)
			end
			local function place()
				if not pop.anchor then return end
				local ms = mainScale.Scale
				local a = (pop.anchor.AbsolutePosition - mainFrame.AbsolutePosition) / ms
				local sz = pop.anchor.AbsoluteSize / ms
				local mw, mh = mainFrame.Size.X.Offset, mainFrame.Size.Y.Offset
				local right = math.clamp(a.X + sz.X, POP_W + 6, mw - 6)
				local top = a.Y + sz.Y + 4
				local h = card.Size.Y.Offset
				if top + h > mh - 6 then top = math.max(6, mh - 6 - h) end
				card.Position = UDim2.fromOffset(right, top)
			end
			local function fit()
				local eff = card.AbsoluteSize.X / POP_W
				if eff <= 0 then return end
				card.Size = UDim2.fromOffset(POP_W, math.clamp(layout.AbsoluteContentSize.Y / eff + 20, 40, POP_MAXH))
				place()
			end
			layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
				if pop.isOpen then fit() end
			end)
			function pop.open(anchor)
				if openPop and openPop ~= pop then openPop.close() end
				openPop = pop
				pop.anchor, pop.isOpen = anchor, true
				catcher.Visible = true
				catcher.BackgroundTransparency = 1
				tw(catcher, { BackgroundTransparency = 0.55 }, 0.2)
				popScale.Scale = 0.7
				tw(popScale, { Scale = 1 }, 0.32, Enum.EasingStyle.Back)
				fit()
				task.spawn(function() -- layout sizes are only valid a frame after showing
					RunService.RenderStepped:Wait()
					if pop.isOpen then fit() end
				end)
				if pop.gear then pop.gear.open = true; pop.gear.refresh() end
			end
			function pop.close()
				if not pop.isOpen then return end
				pop.isOpen = false
				if openPop == pop then openPop = nil end
				tw(catcher, { BackgroundTransparency = 1 }, 0.16)
				tw(popScale, { Scale = 0.8 }, 0.16)
				task.delay(0.17, function()
					if not pop.isOpen then catcher.Visible = false end
				end)
				if pop.gear then pop.gear.open = false; pop.gear.refresh() end
			end
			function pop.toggle(anchor)
				click()
				if pop.isOpen then pop.close() else pop.open(anchor) end
			end
			catcher.MouseButton1Click:Connect(pop.close)
			catcher.MouseButton2Click:Connect(pop.close)
			pop.content = content
			kit.pops[#kit.pops + 1] = pop
			return pop
		end

		function kit.close()
			if openPop then openPop.close() end
		end
		kit.visibleConn = mainFrame:GetPropertyChangedSignal("Visible"):Connect(function()
			if not mainFrame.Visible then kit.close() end
		end)

		function kit.finish() -- sample palette from the controls the menu just made, then add the pop-out titles
			for _, pop in ipairs(kit.pops) do
				for _, d in ipairs(pop.content:GetDescendants()) do
					if d:IsA("TextButton") and d.BackgroundTransparency == 0 and Pal.Text == Pal.Muted then
						local current = d:FindFirstChildWhichIsA("TextLabel")
						if current and current.Text ~= "\u{2713}" then
							Pal.Text, Pal.SurfaceHi = current.TextColor3, d.BackgroundColor3
						end
					end
				end
			end
			for _, pop in ipairs(kit.pops) do
				for _, d in ipairs(pop.content:GetDescendants()) do
					if d:IsA("UIGradient") and Pal.Accent == Pal.Muted then
						local points = d.Color.Keypoints
						Pal.Accent = points[#points].Value
					end
				end
			end
			for _, pop in ipairs(kit.pops) do pop.addHeader() end
		end

		local function buildGear(parent, clickable) -- the menu's own gear drawing
			local g = { hover = false, open = false }
			local btn = mk(clickable and "TextButton" or "Frame", {
				BackgroundColor3 = Pal.SurfaceHi, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(26, 24),
			}, parent)
			if clickable then btn.Text, btn.AutoButtonColor = "", false end
			mk("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
			local art = mk("Frame", {
				BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(96, 96),
			}, btn)
			mk("UIScale", { Scale = 17 / 96 }, art)
			local parts = {}
			local function line(x1, y1, x2, y2)
				x1, y1, x2, y2 = x1 * 4, y1 * 4, x2 * 4, y2 * 4
				local dx, dy = x2 - x1, y2 - y1
				local f = mk("Frame", {
					BackgroundColor3 = Pal.Muted, AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
					Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 9, 9),
					Rotation = math.deg(math.atan2(dy, dx)),
				}, art)
				mk("UICorner", { CornerRadius = UDim.new(1, 0) }, f)
				parts[#parts + 1] = f
			end
			for i = 0, 15 do
				local a, b = i / 16 * math.pi * 2, (i + 1) / 16 * math.pi * 2
				line(12 + math.cos(a) * 3, 12 + math.sin(a) * 3, 12 + math.cos(b) * 3, 12 + math.sin(b) * 3)
			end
			local points = {}
			for i = 0, 5 do
				for _, p in ipairs({ { -19, 7.6 }, { -12, 10.5 }, { 12, 10.5 }, { 19, 7.6 } }) do
					local a = math.rad(i * 60 - 90 + p[1])
					points[#points + 1] = { 12 + math.cos(a) * p[2], 12 + math.sin(a) * p[2] }
				end
			end
			for i, p in ipairs(points) do
				local n = points[i % #points + 1]
				line(p[1], p[2], n[1], n[2])
			end
			function g.refresh()
				local lit = g.hover or g.open
				for _, p in ipairs(parts) do tw(p, { BackgroundColor3 = lit and Pal.Accent or Pal.Muted }, 0.18) end
				tw(art, { Rotation = g.open and 60 or (g.hover and 30 or 0) }, 0.35, Enum.EasingStyle.Back)
			end
			if clickable then
				btn.MouseEnter:Connect(function() g.hover = true; g.refresh() end)
				btn.MouseLeave:Connect(function() g.hover = false; g.refresh() end)
			end
			g.btn = btn
			return g
		end

		function kit.header(name)
			local f = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24), LayoutOrder = nextOrder() }, panelRef)
			mk("TextLabel", {
				Text = string.upper(name), Font = Pal.Font, TextSize = 11, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
				TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(0, 8), Size = UDim2.new(1, 0, 0, 16),
			}, f)
		end

		-- a menu checkbox with an optional gear to its right
		function kit.checkRow(pop, name, default, callback, bind)
			local r = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24), LayoutOrder = nextOrder() }, panelRef)
			local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, -32, 1, 0) }, r)
			h:SetAttribute("Id", page.frame.Name .. "/" .. name)
			ui.checkbox(h, name, default, callback, bind)
			if pop then
				local g = buildGear(r, true)
				pop.gear = g
				g.btn.MouseButton1Click:Connect(function() pop.toggle(g.btn) end)
			end
			return h
		end

		-- a row-shaped button (label + gear) that opens a pop-out
		function kit.gearRow(name, pop)
			local r = mk("TextButton", {
				Text = "", AutoButtonColor = false, BackgroundColor3 = Pal.SurfaceHi, BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 28), LayoutOrder = nextOrder(),
			}, panelRef)
			mk("UICorner", { CornerRadius = UDim.new(0, 7) }, r)
			local label = mk("TextLabel", {
				Text = name, Font = Pal.Font, TextSize = 13, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
				TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(9, 0), Size = UDim2.new(1, -44, 1, 0),
			}, r)
			local g = buildGear(r, false)
			g.btn.Position = UDim2.new(1, -3, 0.5, 0)
			pop.gear = g
			r.MouseEnter:Connect(function()
				g.hover = true; g.refresh()
				tw(label, { Position = UDim2.fromOffset(12, 0), TextColor3 = Pal.Text })
			end)
			r.MouseLeave:Connect(function()
				g.hover = false; g.refresh()
				tw(label, { Position = UDim2.fromOffset(9, 0), TextColor3 = Pal.Muted })
			end)
			r.MouseButton1Click:Connect(function() pop.toggle(r) end)
		end
		return kit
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
	keyedModule(panel, "Bullet Teleport", Enum.KeyCode.N, setTeleport)

	local kit = buildGearKit(panel)
	local auto_ = CONFIG.AutoUse

	-- pop-outs first (their controls give the kit its colors), rows after
	local rapidPop = kit.newPop("Rapid Fire")
	ui.slider(rapidPop.content, "Fire Rate Multiplier", 1, 20, CONFIG.RapidFire.RateMultiplier, function(v)
		CONFIG.RapidFire.RateMultiplier = v
		if rapid then applyCooldowns() end
	end)
	ui.slider(rapidPop.content, "Min Interval (ms)", 1, 200, math.floor(CONFIG.RapidFire.MinInterval * 1000 + 0.5), function(v)
		CONFIG.RapidFire.MinInterval = v / 1000
		if rapid then applyCooldowns() end
	end)
	ui.slider(rapidPop.content, "Shots Per Check (burst)", 1, 4, CONFIG.RapidFire.Burst, function(v) CONFIG.RapidFire.Burst = v end)
	ui.slider(rapidPop.content, "Tail Shots (0 = off)", 0, 8, CONFIG.RapidFire.TailShots, function(v) CONFIG.RapidFire.TailShots = v end)
	ui.slider(rapidPop.content, "Tail Interval (ms)", 10, 300, math.floor(CONFIG.RapidFire.TailInterval * 1000 + 0.5), function(v)
		CONFIG.RapidFire.TailInterval = v / 1000
	end)
	ui.checkbox(rapidPop.content, "Trace Ammo (print)", CONFIG.RapidFire.Trace, function(on) CONFIG.RapidFire.Trace = on end)
	ui.checkbox(rapidPop.content, "Print Fire Rate (2 s)", CONFIG.RapidFire.Stats, function(on) CONFIG.RapidFire.Stats = on end)
	ui.checkbox(rapidPop.content, "Hold To Fire", CONFIG.RapidFire.HoldToFire, function(on) CONFIG.RapidFire.HoldToFire = on end)
	ui.checkbox(rapidPop.content, "Clear Cooldown Attribute", CONFIG.RapidFire.IgnoreCooldownAttribute, function(on)
		CONFIG.RapidFire.IgnoreCooldownAttribute = on
	end)

	local btPop = kit.newPop("Bullet Teleport")
	ui.slider(btPop.content, "Teleport Distance", 1, 20, CONFIG.BulletTeleport.Distance, function(v)
		CONFIG.BulletTeleport.Distance = v
	end)
	ui.checkbox(btPop.content, "Debug Print", CONFIG.BulletTeleport.Debug, function(on) CONFIG.BulletTeleport.Debug = on end)

	local targetPop = kit.newPop("Auto Use Targets")
	ui.dropdown(targetPop.content, "Target Source", { "Marked (Player List)", "Manual Usernames" },
		auto_.UseMarkedStatus and "Marked (Player List)" or "Manual Usernames", function(v)
			auto_.UseMarkedStatus = v == "Marked (Player List)"
		end)
	ui.textbox(targetPop.content, "Manual usernames, comma separated", function(text)
		local names = {}
		for name in text:gmatch("[^,]+") do
			local trimmed = name:match("^%s*(.-)%s*$"):lower()
			if trimmed ~= "" then names[trimmed] = true end
		end
		auto_.ManualNames = names
	end)
	ui.dropdown(targetPop.content, "Multi-Target Select", { "Nearest", "Lowest Health", "Stick Until Dead", "Rotate" }, "Nearest",
		function(v)
			if type(link.select) == "table" then link.select.Mode = v end
		end)
	ui.slider(targetPop.content, "Rotate Interval (ms)", 500, 10000, 2500, function(v)
		if type(link.select) == "table" then link.select.RotateInterval = v / 1000 end
	end)

	local weaponPop = kit.newPop("Auto Use Weapons")
	ui.checkbox(weaponPop.content, "Auto Switch Weapons", auto_.SwitchWeapons, function(on) auto_.SwitchWeapons = on end)
	ui.checkbox(weaponPop.content, "Skip Empty / Reloading", auto_.SkipEmpty, function(on) auto_.SkipEmpty = on end)
	ui.slider(weaponPop.content, "Lookahead (ms)", 0, 1000, math.floor(auto_.Lookahead * 1000 + 0.5), function(v)
		auto_.Lookahead = v / 1000
	end)
	ui.slider(weaponPop.content, "Switch Hysteresis", 0, 30, auto_.Hysteresis, function(v) auto_.Hysteresis = v end)
	ui.slider(weaponPop.content, "Switch Interval (ms)", 50, 600, math.floor(auto_.SwitchInterval * 1000 + 0.5), function(v)
		auto_.SwitchInterval = v / 1000
	end)
	for _, weapon in ipairs(auto_.Weapons) do
		ui.slider(weaponPop.content, weapon.name .. " Range", 10, 500, weapon.range, function(v)
			weapon.range = v
			rebuildLadder()
		end)
	end

	local tpPop = kit.newPop("Teleport")
	local PLACEMENTS = { ["Side (stable)"] = "Side", ["Behind"] = "Behind", ["Above"] = "Above" }
	ui.dropdown(tpPop.content, "Placement", { "Side (stable)", "Behind", "Above" }, "Side (stable)", function(v)
		auto_.Teleport.Placement = PLACEMENTS[v] or "Side"
	end)
	ui.slider(tpPop.content, "Distance", 2, 40, auto_.Teleport.Distance, function(v) auto_.Teleport.Distance = v end)
	ui.slider(tpPop.content, "Height", -10, 20, auto_.Teleport.Height, function(v) auto_.Teleport.Height = v end)
	ui.slider(tpPop.content, "Speed (0 = instant)", 0, 3000, auto_.Teleport.Speed, function(v) auto_.Teleport.Speed = v end)
	ui.checkbox(tpPop.content, "Pre-Position On Respawn Shield", auto_.Teleport.PrePosition, function(on)
		auto_.Teleport.PrePosition = on
	end)

	local hvhPop = kit.newPop("HvH Options")
	ui.checkbox(hvhPop.content, "Roam While Waiting", auto_.HvH.Roam, function(on) auto_.HvH.Roam = on end)
	ui.slider(hvhPop.content, "Roam Speed", 50, 1500, auto_.HvH.RoamSpeed, function(v) auto_.HvH.RoamSpeed = v end)
	ui.slider(hvhPop.content, "Roam Hover", 2, 40, auto_.HvH.RoamHover, function(v) auto_.HvH.RoamHover = v end)
	ui.slider(hvhPop.content, "Roam Radius (0 = auto)", 0, 3000, auto_.HvH.RoamRadius, function(v) auto_.HvH.RoamRadius = v end)
	ui.slider(hvhPop.content, "Weapon Switch (ms)", 10, 300, math.floor(auto_.HvH.SwitchInterval * 1000 + 0.5), function(v)
		auto_.HvH.SwitchInterval = v / 1000
	end)
	ui.checkbox(hvhPop.content, "Pre-Equip While Waiting", auto_.HvH.PreEquip, function(on) auto_.HvH.PreEquip = on end)

	local voidPop = kit.newPop("Void Spam")
	local V = auto_.HvH.Void
	ui.dropdown(voidPop.content, "Void Mode (HvH only)", { "Off", "Spam", "Hold" }, V.Mode, function(v) V.Mode = v end)
	ui.dropdown(voidPop.content, "Void Place", { "Below Map", "Far Out" }, V.Place, function(v) V.Place = v end)
	ui.slider(voidPop.content, "Depth Above Kill Height", 25, 400, V.Depth, function(v) V.Depth = v end)
	ui.slider(voidPop.content, "Far Out Distance", 200, 6000, V.Far, function(v) V.Far = v end)
	ui.slider(voidPop.content, "Spam: Void Frames", 1, 10, V.VoidFrames, function(v) V.VoidFrames = v end)
	ui.slider(voidPop.content, "Spam: Home Frames", 1, 10, V.HomeFrames, function(v) V.HomeFrames = v end)
	ui.checkbox(voidPop.content, "Fire While In Void", V.FireInVoid, function(on) V.FireInVoid = on end)

	kit.finish()

	kit.gearRow("Rapid Fire Options", rapidPop)
	kit.gearRow("Bullet Teleport Options", btPop)

	kit.header("Auto Use")
	-- the checkbox only records the request; the monitor engages once Silent Aim, Rapid Fire and Bullet Teleport are all on
	kit.checkRow(targetPop, "Auto Use", false, function(on)
		requestedAuto = on
		if on then
			if not dependenciesMet() then
				warn("[Frost/Rage] Auto Use is waiting: turn on Silent Aim, Rapid Fire and Bullet Teleport first (any bind mode)")
			end
		else
			disengageAuto()
		end
	end)
	kit.gearRow("Weapons", weaponPop)
	kit.checkRow(tpPop, "Teleport", auto_.Teleport.Enabled, function(on) auto_.Teleport.Enabled = on end)

	kit.header("HvH")
	kit.checkRow(hvhPop, "HvH Mode", auto_.HvH.Enabled, function(on) auto_.HvH.Enabled = on end)
	kit.gearRow("Void Spam", voidPop)
end
