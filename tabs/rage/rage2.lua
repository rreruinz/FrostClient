--[[
    Frost Client - Rage tab, RIGHT panel (tabs/rage/rage2.lua)
    Gun mods: Rapid Fire (cooldown upvalue patch + hold-to-fire) and Bullet Teleport (FireServer origin rewrite).
    Bullet Teleport only acts while Silent Aim (rage1.lua) is on, because it needs the shot target that
    rage1.lua publishes as getgenv().FrostRage.shot.

    Game-specific names carried over from the supplied script (not re-measured here):
      GunHandler.GetCanShoot; tool children ShootingCooldown / Ammo; tool attributes "Cooldown" / "Reloading";
      the Activated handler's script source contains "GunClient";
      ReplicatedStorage.MainRemotes.MainRemoteEvent:FireServer("ShootGun", _, origin, list, hitPos, hitInstance)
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
	}

	local canPatch = type(getconnections) == "function"
		and type(debug.getupvalues) == "function"
		and type(debug.setupvalue) == "function"
		and type(debug.info) == "function"

	local rapid = nil -- non-nil while Rapid Fire is installed
	local GunHandler, originalCanShoot
	local patched = {} -- [handler function] = { tool, index, base }
	local scannedTools = setmetatable({}, { __mode = "k" })
	local holding, lastActivate = false, 0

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

	link.stopGun = function()
		uninstallRapid()
		setTeleport(false)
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
end
