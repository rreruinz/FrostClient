--[[
    Frost Client - Rage tab, LEFT panel (tabs/rage/rage1.lua)
    Silent Aim: aim redirection through GunHandler.GetAim / Trace / ViewData, FOV circle, friends mode, ragdoll filter,
    and target movement prediction (velocity measured from position deltas, lead = manual + share of ping).
    Also: Auto Use Stims, Auto Buy Armor and Auto Buy Stims (teleport to the nearest shop item, click it, go back),
    each with a DYNAMIC trigger number that grows with the damage you are taking right now.
    Controls are rows with a gear: the gear opens a pop-out card with that feature's options (same system as combat1.lua).
    The right panel (rage2.lua) reads link.shot, which the GetAim wrapper below publishes.

    Cross-file contract on getgenv().FrostRage (unchanged, shared with rage2.lua's Auto Use / HvH feature):
      link.aimOn        - set here: true while Silent Aim is installed (install() succeeded), false once uninstalled.
      link.autoOn       - set by rage2.lua: true only while Auto Use is actually engaged. Read here by pickTarget.
      link.hvhActive    - set by rage2.lua: true while Auto Use is engaged with Teleport or HvH on (rage2 is moving the
                           character). Read here: a shop trip does not walk back home when it is true.
      link.getTargets() - set by rage2.lua: array of Player instances marked as Auto Use targets. Guarded with type().
      link.pickMarked(origin, range, ignoreShield) - set here while Silent Aim is installed (nil otherwise).
      link.select       - set here at load: the live { Mode, RotateInterval } table (rage2's Multi-Target controls write to it).
      link.moveLockUntil / link.moveOwner - set here during a shop trip (read by rage2): while os.clock() is below
                           moveLockUntil nobody else may write the character's CFrame.
      link.toolLockUntil - set here during a stim use (read by rage2): rage2 neither equips nor fires guns.
      link.predictPosition(part, extraLead) / link.velocityOf(part) - set here while installed.
      link.shot         - { part, time, position }; written by the GetAim wrapper, read by the ViewData wrapper and rage2.

    Game-specific names carried over from the supplied script (not re-measured here):
      ReplicatedStorage.Modules.GunHandler (GetAim, Trace, ViewData, CastBullet)
      ReplicatedStorage.MainModule (CheckTeam, Ignored)
      tool children Ammo / Damage / Range, character BodyEffects "K.O" / "Dead"
      workspace.Ignored.Shop models "[Full Armor]..." / "[Stim]..." with a Head part and a ClickDetector
      BodyEffects.Armor (NumberValue) on the character or on workspace.Players[<name>]
    Not measured: Stats.Network.ServerStatsItem["Data Ping"] (pcall-guarded), whether the server rejects hit positions far
    from the hit part, the stim tool name (CONFIG.Medic.UseStims.ToolMatch or the word "stim"), how a stim is used
    (assumed: equip + Activate), the maximum armor value, whether the server accepts a shop click from StandDistance.
    All Medic numbers are untuned starting values.
]]
return function(ui, page, panelObj)
	local Players = game:GetService("Players")
	local UserInputService = game:GetService("UserInputService")
	local ReplicatedStorage = game:GetService("ReplicatedStorage")
	local RunService = game:GetService("RunService")
	local Stats = game:GetService("Stats")

	local env = getgenv()
	local link = env.FrostRage
	if type(link) ~= "table" then
		link = {}
		env.FrostRage = link
	end
	if link.stopAim then
		pcall(link.stopAim)
	end
	link.shot = nil
	link.aimOn = false
	link.pickMarked = nil
	link.predictPosition = nil
	link.velocityOf = nil
	link.moveLockUntil, link.toolLockUntil = 0, 0

	local player = Players.LocalPlayer

	local CONFIG = {
		TargetPart = "HumanoidRootPart", -- falls back to LowerTorso / HumanoidRootPart / UpperTorso / Head
		WallCheck = false,
		MaxDistance = nil,               -- nil = the equipped gun's Range value
		FriendsMode = false,
		IgnoreRagdolled = false,
		FOV = {
			Radius = 200, FollowCursor = false, Visible = false, OnlyWhenGunEquipped = false,
			Opacity = 0.45, Thickness = 1.5, Filled = false, FillOpacity = 0.08, Color = Color3.new(0, 0, 0),
		},
		Ragdoll = {
			HumanoidStates = true,
			BallSocketConstraints = true,
			AttributeNames = {},         -- unknown for this game, unset
			BodyEffectNames = {},        -- unknown for this game, unset
		},
		Prediction = {
			Enabled = true, LeadTime = 0.05, UsePing = true, PingFactor = 0.5, MaxLead = 0.35, MaxOffset = 25,
			IgnoreVertical = true, SmoothingTime = 0.08, MinSpeed = 1, ResetSpeed = 150,
		},
		Select = { Mode = "Nearest", RotateInterval = 2.5 }, -- published as link.select
		Medic = {                   -- every number is an UNTUNED starting value, not measured in this game
			Dynamic = { Window = 1.5, BurstFactor = 1.0 },
			UseStims = {
				Enabled = false, Base = 35, Reaction = 0.7, MaxThreshold = 80, Cooldown = 1.2, UseTime = 0.25,
				EquipTimeout = 0.4, ToolMatch = "[Stim]",
			},
			BuyArmor = {
				Enabled = false, Base = 40, Reaction = 1.0, MaxThreshold = 100, Limit = 150, MaxClicks = 2, Cooldown = 2.5,
			},
			BuyStims = {
				Enabled = false, MinStock = 1, MaxStock = 5, DpsPerExtra = 30, MaxClicks = 3, Cooldown = 2.5,
			},
			Shop = { StandDistance = 3, Settle = 0.1, ClickGap = 0.2, ReturnHome = true, FailPause = 30 },
		},
	}
	link.select = CONFIG.Select

	local session = nil -- non-nil while the hooks are installed
	local GunHandler, MainModule, original
	local friendCache, friendPending = {}, {}

	-- ====== target velocity tracking (position deltas, not AssemblyLinearVelocity) ======
	local tracks = setmetatable({}, { __mode = "k" }) -- [character] = { part, pos, t, vel }
	local pingSeconds, pingStamp = 0, 0

	local function refreshPing(now)
		if now - pingStamp < 0.5 then
			return
		end
		pingStamp = now
		local ok, value = pcall(function()
			return Stats.Network.ServerStatsItem["Data Ping"]:GetValue()
		end)
		if ok and type(value) == "number" and value == value and value >= 0 then
			pingSeconds = value / 1000
		end
	end

	local function updateTracks(now)
		refreshPing(now)
		local cfg = CONFIG.Prediction
		local tau = math.max(cfg.SmoothingTime, 0.001)
		for _, other in ipairs(Players:GetPlayers()) do
			local character = other ~= player and other.Character or nil
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if root then
				local position = root.Position
				local track = tracks[character]
				if track and track.part == root then
					local dt = now - track.t
					if dt > 1e-4 then
						if dt > 0.5 then
							track.vel = Vector3.zero
						else
							local sample = (position - track.pos) / dt
							if sample.Magnitude > cfg.ResetSpeed then
								track.vel = Vector3.zero
							else
								track.vel = track.vel:Lerp(sample, 1 - math.exp(-dt / tau))
							end
						end
						track.pos, track.t = position, now
					end
				else
					tracks[character] = { part = root, pos = position, t = now, vel = Vector3.zero }
				end
			end
		end
	end

	local function velocityOf(part)
		local track = part and tracks[part.Parent]
		return track and track.vel or Vector3.zero
	end

	local function predictPosition(part, extraLead)
		local position = part.Position
		local cfg = CONFIG.Prediction
		if not cfg.Enabled then
			return position
		end
		local velocity = velocityOf(part)
		if cfg.IgnoreVertical then
			velocity = Vector3.new(velocity.X, 0, velocity.Z)
		end
		if velocity.Magnitude < cfg.MinSpeed then
			return position
		end
		local lead = cfg.LeadTime + (extraLead or 0)
		if cfg.UsePing then
			lead += pingSeconds * cfg.PingFactor
		end
		lead = math.clamp(lead, 0, cfg.MaxLead)
		local offset = velocity * lead
		if offset.Magnitude > cfg.MaxOffset then
			offset = offset.Unit * cfg.MaxOffset
		end
		return position + offset
	end

	-- ====== game queries ======
	local function equippedGun()
		local character = player.Character
		local tool = character and character:FindFirstChildOfClass("Tool")
		if tool and tool:FindFirstChild("Ammo") and tool:FindFirstChild("Damage") and tool:FindFirstChild("Range") then
			return tool
		end
		return nil
	end

	local function weaponRange(tool)
		if CONFIG.MaxDistance then
			return CONFIG.MaxDistance
		end
		local range = tool and tool:FindFirstChild("Range")
		local value = range and tonumber(range.Value) or 200
		if player:GetAttribute("AimbotInfRange") == true then
			value = math.max(value, 5000)
		end
		return value
	end

	local function queryFriend(other) -- IsFriendsWith yields: own thread, cached per userId
		local userId = other.UserId
		if friendCache[userId] ~= nil or friendPending[userId] then
			return
		end
		friendPending[userId] = true
		task.spawn(function()
			local ok, result = pcall(player.IsFriendsWith, player, userId)
			if ok then
				friendCache[userId] = result == true
			end
			friendPending[userId] = nil
		end)
	end

	local function isRagdolled(character, humanoid)
		local ragdoll = CONFIG.Ragdoll
		if ragdoll.HumanoidStates then
			local state = humanoid:GetState()
			if state == Enum.HumanoidStateType.Ragdoll
				or state == Enum.HumanoidStateType.Physics
				or state == Enum.HumanoidStateType.FallingDown
				or humanoid.PlatformStand
			then
				return true
			end
		end
		if ragdoll.BallSocketConstraints and character:FindFirstChildWhichIsA("BallSocketConstraint", true) then
			return true
		end
		for _, name in ipairs(ragdoll.AttributeNames) do
			if character:GetAttribute(name) == true then
				return true
			end
		end
		local effects = character:FindFirstChild("BodyEffects")
		if effects then
			for _, name in ipairs(ragdoll.BodyEffectNames) do
				local value = effects:FindFirstChild(name)
				if value and value.Value == true then
					return true
				end
			end
		end
		return false
	end

	-- ignoreShield: skip only the ForceField / shield-attribute check (a respawn shield), every other check stays.
	local function isTargetable(other, ignoreShield)
		if other == player then
			return false
		end
		if CONFIG.FriendsMode then
			local isFriend = friendCache[other.UserId]
			if isFriend == nil then
				queryFriend(other)
				return false -- status not known yet: do not risk shooting a friend
			end
			if isFriend then
				return false
			end
		end
		local character = other.Character
		if not character then
			return false
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid or humanoid.Health <= 0 then
			return false
		end
		local effects = character:FindFirstChild("BodyEffects")
		local knockedOut = effects and effects:FindFirstChild("K.O")
		local dead = effects and effects:FindFirstChild("Dead")
		if (knockedOut and knockedOut.Value) or (dead and dead.Value) then
			return false
		end
		if CONFIG.IgnoreRagdolled and isRagdolled(character, humanoid) then
			return false
		end
		if not ignoreShield and (
			character:FindFirstChildOfClass("ForceField")
			or character:GetAttribute("ShazamActive")
			or character:GetAttribute("Intangible")
			or character:GetAttribute("GhostPhased")
		) then
			return false
		end
		local okTeam, sameTeam = pcall(MainModule.CheckTeam, player, other)
		if okTeam and sameTeam then
			return false
		end
		return true
	end

	local function targetPartOf(character)
		return character:FindFirstChild(CONFIG.TargetPart)
			or character:FindFirstChild("LowerTorso")
			or character:FindFirstChild("HumanoidRootPart")
			or character:FindFirstChild("UpperTorso")
			or character:FindFirstChild("Head")
	end

	local function isVisible(character, part)
		local camera = workspace.CurrentCamera
		if not camera then
			return true
		end
		local origin = camera.CFrame.Position
		local ignore = { player.Character }
		for _, instance in ipairs(MainModule.Ignored or {}) do
			table.insert(ignore, instance)
		end
		local ok, result = pcall(GunHandler.CastBullet, origin, part.Position - origin, ignore)
		if not ok then
			return true
		end
		return result == nil or result.Instance:IsDescendantOf(character)
	end

	local function fovCenter(camera)
		local viewport = camera.ViewportSize
		if CONFIG.FOV.FollowCursor then
			local ok, mouse = pcall(UserInputService.GetMouseLocation, UserInputService)
			if ok and typeof(mouse) == "Vector2"
				and mouse.X >= 0 and mouse.Y >= 0
				and mouse.X <= viewport.X and mouse.Y <= viewport.Y
			then
				return mouse
			end
		end
		return Vector2.new(viewport.X / 2, viewport.Y / 2)
	end

	local function pickInFov(origin, range)
		local camera = workspace.CurrentCamera
		if not camera then
			return nil
		end
		local center = fovCenter(camera)
		local radius = CONFIG.FOV.Radius
		local bestPart, bestDistance = nil, math.huge
		for _, other in ipairs(Players:GetPlayers()) do
			if isTargetable(other) then
				local character = other.Character
				local part = targetPartOf(character)
				if part and (part.Position - origin).Magnitude <= range then
					local screen = camera:WorldToViewportPoint(part.Position)
					if screen.Z > 0 then
						local distance = (Vector2.new(screen.X, screen.Y) - center).Magnitude
						if distance <= radius and distance < bestDistance
							and (not CONFIG.WallCheck or isVisible(character, part))
						then
							bestPart, bestDistance = part, distance
						end
					end
				end
			end
		end
		return bestPart
	end

	local function gatherMarked(origin, range, ignoreShield)
		local out = {}
		if type(link.getTargets) ~= "function" then
			return out
		end
		local ok, marked = pcall(link.getTargets)
		if not (ok and type(marked) == "table") then
			return out
		end
		for _, other in ipairs(marked) do
			if typeof(other) == "Instance" and other:IsA("Player") and isTargetable(other, ignoreShield) then
				local character = other.Character
				local part = targetPartOf(character)
				if part then
					local distance = (part.Position - origin).Magnitude
					if distance <= range and (not CONFIG.WallCheck or isVisible(character, part)) then
						local humanoid = character:FindFirstChildOfClass("Humanoid")
						out[#out + 1] = {
							player = other, part = part, distance = distance,
							health = humanoid and humanoid.Health or math.huge,
						}
					end
				end
			end
		end
		return out
	end

	-- The stateful modes share one `selected` record, so rage2 and the GetAim wrapper agree on the same player.
	local selected = { player = nil, since = 0, mode = nil }
	local function pickMarked(origin, range, ignoreShield)
		local list = gatherMarked(origin, range, ignoreShield)
		if #list == 0 then
			selected.player = nil
			return nil
		end
		local mode = CONFIG.Select.Mode
		if selected.mode ~= mode then
			selected.player, selected.since, selected.mode = nil, 0, mode
		end
		local now = os.clock()
		local best = nil
		if mode == "Lowest Health" then
			for _, entry in ipairs(list) do
				if not best or entry.health < best.health
					or (entry.health == best.health and entry.distance < best.distance)
				then
					best = entry
				end
			end
		elseif mode == "Stick Until Dead" or mode == "Rotate" then
			local current = nil
			for _, entry in ipairs(list) do
				if entry.player == selected.player then
					current = entry
					break
				end
			end
			local expired = mode == "Rotate" and current ~= nil and now - selected.since >= CONFIG.Select.RotateInterval
			if current and not expired then
				best = current
			else
				if mode == "Rotate" and selected.player then
					table.sort(list, function(a, b) return a.player.UserId < b.player.UserId end)
					for _, entry in ipairs(list) do
						if entry.player.UserId > selected.player.UserId then
							best = entry
							break
						end
					end
					best = best or list[1]
				else
					for _, entry in ipairs(list) do
						if not best or entry.distance < best.distance then
							best = entry
						end
					end
				end
				selected.player, selected.since = best.player, now
			end
		else -- "Nearest"
			for _, entry in ipairs(list) do
				if not best or entry.distance < best.distance then
					best = entry
				end
			end
		end
		return best and best.part or nil
	end

	local function pickTarget(origin, range)
		if link.autoOn then
			local part = pickMarked(origin, range)
			if part then
				return part
			end
		end
		return pickInFov(origin, range)
	end

	-- ====== wrappers (each falls through to the original once the session is gone) ======
	local function wrappedGetAim(origin, ...)
		local direction, magnitude = original.GetAim(origin, ...)
		if not session then
			return direction, magnitude
		end
		local tool = equippedGun()
		if tool and typeof(origin) == "Vector3" then
			local part = pickTarget(origin, weaponRange(tool))
			if part then
				local aim = predictPosition(part)
				local delta = aim - origin
				if delta.Magnitude > 0.001 then
					link.shot = { part = part, time = os.clock(), position = aim }
					return delta.Unit, delta.Magnitude
				end
			end
		end
		link.shot = nil
		return direction, magnitude
	end

	local function wrappedTrace(self, ...)
		if session and type(self) == "table" and equippedGun() and self.Shooter == player.Character then
			local origin = self.ForcedOrigin
			if typeof(origin) == "Vector3" then
				local part = pickTarget(origin, CONFIG.MaxDistance or tonumber(self.Range) or 200)
				if part then
					local aim = predictPosition(part)
					local normal = Vector3.new(0, 1, 0)
					self.AimPosition, self.Hit, self.Normal, self.AimLockPart = aim, part, normal, nil
					return aim, part, normal
				end
			end
		end
		return original.Trace(self, ...)
	end

	local function wrappedViewData(...)
		local data = original.ViewData(...)
		local shot = link.shot
		if session and data and shot and shot.part.Parent and os.clock() - shot.time < 0.25 then
			local rayOrigin = data[2]
			local aim = shot.position or shot.part.Position
			local delta = aim - rayOrigin
			if delta.Magnitude > 0.001 then
				return { data[1], rayOrigin, delta.Unit, aim }
			end
		end
		return data
	end

	-- ====== FOV circle: Drawing library when present, otherwise a ScreenGui ring ======
	local function createCircle()
		if type(Drawing) == "table" and type(Drawing.new) == "function" then
			local okDraw, circle = pcall(Drawing.new, "Circle")
			if okDraw and circle then
				circle.NumSides = 64
				circle.Visible = false
				return {
					style = function(fov)
						circle.Color = fov.Color
						circle.Thickness = fov.Thickness
						circle.Filled = fov.Filled
						circle.Transparency = fov.Filled and fov.FillOpacity or fov.Opacity
					end,
					update = function(center, radius, visible)
						circle.Position = center
						circle.Radius = radius
						circle.Visible = visible
					end,
					destroy = function()
						pcall(function() circle:Remove() end)
					end,
				}
			end
		end
		local gui = Instance.new("ScreenGui")
		gui.Name = "FrostRageFov"
		gui.IgnoreGuiInset = true
		gui.ResetOnSpawn = false
		local frame = Instance.new("Frame")
		frame.AnchorPoint = Vector2.new(0.5, 0.5)
		frame.BorderSizePixel = 0
		frame.Visible = false
		frame.Parent = gui
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(1, 0)
		corner.Parent = frame
		local stroke = Instance.new("UIStroke")
		stroke.Parent = frame
		local parent = (type(gethui) == "function" and gethui()) or game:GetService("CoreGui")
		if not pcall(function() gui.Parent = parent end) then
			gui.Parent = player:WaitForChild("PlayerGui")
		end
		return {
			style = function(fov)
				frame.BackgroundColor3 = fov.Color
				frame.BackgroundTransparency = fov.Filled and (1 - fov.FillOpacity) or 1
				stroke.Color = fov.Color
				stroke.Thickness = fov.Thickness
				stroke.Transparency = 1 - fov.Opacity
				stroke.Enabled = not fov.Filled
			end,
			update = function(center, radius, visible)
				frame.Position = UDim2.fromOffset(center.X, center.Y)
				frame.Size = UDim2.fromOffset(radius * 2, radius * 2)
				frame.Visible = visible
			end,
			destroy = function()
				gui:Destroy()
			end,
		}
	end

	local function restyle()
		if session then
			session.circle.style(CONFIG.FOV)
		end
	end

	-- ====== install / uninstall ======
	local function loadModules()
		local modules = ReplicatedStorage:FindFirstChild("Modules")
		local gunScript = modules and modules:FindFirstChild("GunHandler")
		local mainScript = ReplicatedStorage:FindFirstChild("MainModule")
		if not (gunScript and mainScript) then
			return nil
		end
		local okGun, gun = pcall(require, gunScript)
		local okMain, main = pcall(require, mainScript)
		if okGun and okMain and type(gun) == "table" and type(main) == "table" then
			return gun, main
		end
		return nil
	end

	local function uninstall()
		local current = session
		if not current then
			return
		end
		session = nil
		link.aimOn = false -- Auto Use (rage2.lua) depends on this; must drop the moment Silent Aim stops
		link.pickMarked = nil
		link.predictPosition = nil
		link.velocityOf = nil
		for _, connection in ipairs(current.connections) do
			connection:Disconnect()
		end
		current.circle.destroy()
		if GunHandler.GetAim == wrappedGetAim then GunHandler.GetAim = original.GetAim end
		if GunHandler.Trace == wrappedTrace then GunHandler.Trace = original.Trace end
		if GunHandler.ViewData == wrappedViewData then GunHandler.ViewData = original.ViewData end
		link.shot = nil
		table.clear(tracks)
	end

	local function install()
		if session then
			return true
		end
		local gun, main = loadModules()
		if not gun then
			warn("[Frost/Rage] could not load GunHandler/MainModule; silent aim was not installed")
			return false
		end
		if type(gun.GetAim) ~= "function" or type(gun.Trace) ~= "function" or type(gun.ViewData) ~= "function" then
			warn("[Frost/Rage] GunHandler.GetAim/Trace/ViewData are not all functions; silent aim was not installed")
			return false
		end
		GunHandler, MainModule = gun, main
		original = { GetAim = gun.GetAim, Trace = gun.Trace, ViewData = gun.ViewData }

		local current = { connections = {}, circle = createCircle() }
		session = current
		current.circle.style(CONFIG.FOV)
		GunHandler.GetAim = wrappedGetAim
		GunHandler.Trace = wrappedTrace
		GunHandler.ViewData = wrappedViewData

		table.insert(current.connections, RunService.RenderStepped:Connect(function()
			local camera = workspace.CurrentCamera
			local fov = CONFIG.FOV
			if not camera then
				current.circle.update(Vector2.zero, fov.Radius, false)
				return
			end
			local visible = fov.Visible and (not fov.OnlyWhenGunEquipped or equippedGun() ~= nil)
			current.circle.update(fovCenter(camera), fov.Radius, visible)
		end))

		table.insert(current.connections, RunService.Heartbeat:Connect(function()
			updateTracks(os.clock())
		end))

		task.spawn(function()
			while session == current do
				if CONFIG.FriendsMode then
					for _, other in ipairs(Players:GetPlayers()) do
						if other ~= player then
							queryFriend(other)
						end
					end
				end
				task.wait(1)
			end
		end)
		link.pickMarked = pickMarked
		link.predictPosition = predictPosition
		link.velocityOf = velocityOf
		link.aimOn = true
		return true
	end

	-- ====== medic: Auto Use Stims / Auto Buy Armor / Auto Buy Stims (works without Silent Aim) ======
	-- Priority when several are due at once: use a stim > buy armor > buy stims. Only one action runs at a time.
	local medicKit = (function()
		local D = CONFIG.Medic.Dynamic
		local state = {
			busy = false,
			nextAt = { stim = 0, armor = 0, buystim = 0 },
			fails = {},
			pausedUntil = {},
			warned = {},
		}

		local function warnOnce(key, message)
			if not state.warned[key] then
				state.warned[key] = true
				warn("[Frost/Rage] " .. message)
			end
		end

		local function newTracker() -- every drop of the value is one sample { time, amount }
			local tracker = { samples = {}, last = nil }
			function tracker.push(now, value)
				local last = tracker.last
				if last ~= nil and value < last then
					tracker.samples[#tracker.samples + 1] = { now, last - value }
				end
				tracker.last = value
				while tracker.samples[1] and now - tracker.samples[1][1] > D.Window do
					table.remove(tracker.samples, 1)
				end
			end
			function tracker.rate()
				local sum = 0
				for _, sample in ipairs(tracker.samples) do
					sum += sample[2]
				end
				return sum / math.max(D.Window, 0.1)
			end
			function tracker.peak()
				local peak = 0
				for _, sample in ipairs(tracker.samples) do
					peak = math.max(peak, sample[2])
				end
				return peak
			end
			function tracker.reset()
				tracker.samples, tracker.last = {}, nil
			end
			return tracker
		end
		local hpTracker, armorTracker = newTracker(), newTracker()

		-- the dynamic number: Base + what you are about to lose while the action completes
		local function threshold(tracker, cfg)
			local expected = math.max(tracker.rate() * cfg.Reaction, tracker.peak() * D.BurstFactor)
			return math.clamp(cfg.Base + expected, cfg.Base, math.max(cfg.Base, cfg.MaxThreshold))
		end

		local function bodyEffectsOf(character)
			local effects = character and character:FindFirstChild("BodyEffects")
			if effects then
				return effects
			end
			local folder = workspace:FindFirstChild("Players")
			local model = folder and folder:FindFirstChild(player.Name)
			return model and model:FindFirstChild("BodyEffects")
		end

		local function armorValue() -- nil when BodyEffects.Armor does not exist
			local effects = bodyEffectsOf(player.Character)
			local armor = effects and effects:FindFirstChild("Armor")
			return armor and tonumber(armor.Value) or nil
		end

		local function knocked(character)
			local effects = bodyEffectsOf(character)
			local knockedOut = effects and effects:FindFirstChild("K.O")
			return knockedOut ~= nil and knockedOut.Value == true
		end

		local function isStimTool(tool)
			if not tool:IsA("Tool") then
				return false
			end
			local match = CONFIG.Medic.UseStims.ToolMatch
			return tool.Name:sub(1, #match) == match or tool.Name:lower():find("stim", 1, true) ~= nil
		end

		local function collectStims(container, into)
			if container then
				for _, child in ipairs(container:GetChildren()) do
					if isStimTool(child) then
						into[#into + 1] = child
					end
				end
			end
		end

		local function stimTools()
			local found = {}
			collectStims(player:FindFirstChildOfClass("Backpack"), found)
			collectStims(player.Character, found)
			return found
		end

		local function stimCount()
			return #stimTools()
		end

		local function shopKind(name)
			if name:sub(1, 12) == "[Full Armor]" then
				return "armor"
			end
			if name:sub(1, 6) == "[Stim]" then
				return "stim"
			end
			return "food"
		end

		local function nearestShopItem(kind, from)
			local ignored = workspace:FindFirstChild("Ignored")
			local shop = ignored and ignored:FindFirstChild("Shop")
			if not shop then
				return nil
			end
			local bestHead, bestDetector, bestDistance = nil, nil, math.huge
			for _, model in ipairs(shop:GetChildren()) do
				if model:IsA("Model") and shopKind(model.Name) == kind then
					local head = model:FindFirstChild("Head")
					if head and head:IsA("BasePart") then
						local distance = (head.Position - from).Magnitude
						if distance < bestDistance then
							local detector = head:FindFirstChildOfClass("ClickDetector")
								or model:FindFirstChildWhichIsA("ClickDetector", true)
							if detector then
								bestHead, bestDetector, bestDistance = head, detector, distance
							end
						end
					end
				end
			end
			return bestHead, bestDetector
		end

		local function useStim() -- equip, Activate, put the gun back. rage2 stays off the tools while toolLockUntil is ahead.
			local cfg = CONFIG.Medic.UseStims
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local tools = stimTools()
			local stim = character and character:FindFirstChildOfClass("Tool")
			if not (stim and isStimTool(stim)) then
				stim = tools[1]
			end
			if not (humanoid and stim) then
				return
			end
			local previous = character:FindFirstChildOfClass("Tool")
			if previous == stim then
				previous = nil
			end
			link.toolLockUntil = os.clock() + cfg.EquipTimeout + cfg.UseTime + 0.5
			if stim.Parent ~= character then
				pcall(humanoid.EquipTool, humanoid, stim)
				local deadline = os.clock() + cfg.EquipTimeout
				while stim.Parent ~= character and os.clock() < deadline do
					RunService.Heartbeat:Wait()
				end
			end
			if stim.Parent == character then
				pcall(stim.Activate, stim)
				local untilTime = os.clock() + cfg.UseTime
				while os.clock() < untilTime do
					link.toolLockUntil = os.clock() + 0.3
					RunService.Heartbeat:Wait()
				end
			end
			if previous and previous.Parent and humanoid.Health > 0 then
				pcall(humanoid.EquipTool, humanoid, previous)
			end
		end

		-- One shop trip. Returns true (bought something), false (clicked, nothing arrived) or nil (could not start).
		local function shopTrip(kind, cfg)
			local shopCfg = CONFIG.Medic.Shop
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if not (humanoid and root and humanoid.Health > 0) then
				return nil
			end
			if type(fireclickdetector) ~= "function" then
				warnOnce("click", "fireclickdetector is missing: Auto Buy cannot click shop items")
				return nil
			end
			local head, detector = nearestShopItem(kind, root.Position)
			if not (head and detector) then
				warnOnce("shop" .. kind, "no '" .. kind .. "' item with a ClickDetector under workspace.Ignored.Shop")
				return nil
			end
			local away = Vector3.new(root.Position.X - head.Position.X, 0, root.Position.Z - head.Position.Z)
			local direction = away.Magnitude > 0.1 and away.Unit or Vector3.new(0, 0, 1)
			local spotPosition = head.Position + direction * shopCfg.StandDistance
			local spot = CFrame.lookAt(spotPosition, Vector3.new(head.Position.X, spotPosition.Y, head.Position.Z))
			local home = root.CFrame

			local function stay(seconds) -- keeps the move lock alive and the character on the spot
				local untilTime = os.clock() + seconds
				repeat
					link.moveLockUntil, link.moveOwner = os.clock() + 0.5, "shop"
					if root.Parent then
						root.CFrame = spot
						root.AssemblyLinearVelocity = Vector3.zero
					end
					RunService.Heartbeat:Wait()
				until os.clock() >= untilTime
			end
			local function measure()
				if kind == "armor" then
					return armorValue() or 0
				end
				return stimCount()
			end

			local bought = false
			stay(shopCfg.Settle + pingSeconds)
			for _ = 1, cfg.MaxClicks do
				local before = measure()
				pcall(fireclickdetector, detector)
				stay(shopCfg.ClickGap + pingSeconds * 2)
				local after = measure()
				if after <= before then
					break
				end
				bought = true
				if kind == "armor" and after >= cfg.Limit then
					break
				end
			end
			if shopCfg.ReturnHome and root.Parent and not link.hvhActive then
				root.CFrame = home
				root.AssemblyLinearVelocity = Vector3.zero
			end
			link.moveLockUntil = 0
			return bought
		end

		local function buyTrip(kind, cfg)
			local key = kind == "armor" and "armor" or "buystim"
			local bought = shopTrip(kind, cfg)
			state.nextAt[key] = os.clock() + cfg.Cooldown
			if bought then
				state.fails[key] = 0
			elseif bought == false then
				state.fails[key] = (state.fails[key] or 0) + 1
				if state.fails[key] >= 3 then
					state.fails[key] = 0
					state.pausedUntil[key] = os.clock() + CONFIG.Medic.Shop.FailPause
					warn(("[Frost/Rage] Auto Buy (%s): 3 trips in a row bought nothing (no cash, wrong item, or the server " ..
						"refused the click). Paused for %d s."):format(kind, CONFIG.Medic.Shop.FailPause))
				end
			end
		end

		local function exclusive(fn, ...)
			state.busy = true
			task.spawn(function(...)
				local ok, err = pcall(fn, ...)
				if not ok then
					warn("[Frost/Rage] medic action failed: " .. tostring(err))
				end
				state.busy = false
				if link.moveOwner == "shop" then
					link.moveLockUntil = 0
				end
				link.toolLockUntil = 0
			end, ...)
		end

		local function tick()
			local medic = CONFIG.Medic
			if not (medic.UseStims.Enabled or medic.BuyArmor.Enabled or medic.BuyStims.Enabled) then
				hpTracker.reset()
				armorTracker.reset()
				return
			end
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local root = character and character:FindFirstChild("HumanoidRootPart")
			if not (humanoid and root) or humanoid.Health <= 0 then
				hpTracker.reset()
				armorTracker.reset()
				return
			end
			local now = os.clock()
			refreshPing(now)
			hpTracker.push(now, humanoid.Health)
			local armor = armorValue()
			if armor then
				armorTracker.push(now, armor)
			end
			if state.busy or knocked(character) then
				return
			end

			local useCfg = medic.UseStims
			if useCfg.Enabled and now >= state.nextAt.stim and humanoid.Health < humanoid.MaxHealth - 0.5
				and humanoid.Health <= threshold(hpTracker, useCfg) and #stimTools() > 0
			then
				state.nextAt.stim = now + useCfg.Cooldown
				exclusive(useStim)
				return
			end

			local armorCfg = medic.BuyArmor
			if armorCfg.Enabled and now >= state.nextAt.armor and now >= (state.pausedUntil.armor or 0) then
				if armor == nil then
					warnOnce("armor", "BodyEffects.Armor not found: Auto Buy Armor needs it to know when to buy")
				elseif armor < armorCfg.Limit and armor <= threshold(armorTracker, armorCfg) then
					exclusive(buyTrip, "armor", armorCfg)
					return
				end
			end

			local stimCfg = medic.BuyStims
			if stimCfg.Enabled and now >= state.nextAt.buystim and now >= (state.pausedUntil.buystim or 0) then
				local extra = math.floor(hpTracker.rate() / math.max(stimCfg.DpsPerExtra, 1))
				local wanted = math.clamp(stimCfg.MinStock + extra, stimCfg.MinStock, math.max(stimCfg.MinStock, stimCfg.MaxStock))
				if stimCount() < wanted then
					exclusive(buyTrip, "stim", stimCfg)
					return
				end
			end
		end

		local connection = RunService.Heartbeat:Connect(function()
			local ok, err = pcall(tick)
			if not ok then
				warnOnce("tick", "medic tick failed: " .. tostring(err))
			end
		end)
		return {
			stop = function()
				connection:Disconnect()
				state.busy = false
				if link.moveOwner == "shop" then
					link.moveLockUntil = 0
				end
				link.toolLockUntil = 0
			end,
		}
	end)()

	-- ====== color picker (same picker as visuals1.lua: saturation/value square, hue bar, hex + RGB fields) ======
	-- Palette is re-sampled from the live menu on every open, so theme switches are picked up.
	link.saved = type(link.saved) == "table" and link.saved or {}
	local uiConns = {}
	local colorKit = (function()
		local TweenService = game:GetService("TweenService")
		local SoundService = game:GetService("SoundService")
		local GuiService = game:GetService("GuiService")
		local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)

		local menuGui = panelObj:FindFirstAncestorOfClass("ScreenGui")
		local mainFrame = panelObj:FindFirstAncestor("Main") or (menuGui and menuGui:FindFirstChild("Main"))
		if not mainFrame then
			return nil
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

		local Pal = {}
		local function samplePal()
			local title = panelObj:FindFirstChildOfClass("TextLabel")
			local stroke = mainFrame:FindFirstChildOfClass("UIStroke")
			Pal.Sidebar = panelObj.BackgroundColor3
			Pal.Background = mainFrame.BackgroundColor3
			Pal.Stroke = stroke and stroke.Color or Color3.fromRGB(56, 65, 80)
			Pal.Muted = title and title.TextColor3 or Color3.fromRGB(139, 149, 165)
			Pal.Font = title and title.Font or Enum.Font.Gotham
			Pal.Text, Pal.SurfaceHi, Pal.Accent = Pal.Muted, Pal.Stroke, Pal.Muted
			for _, d in ipairs(panelObj:GetDescendants()) do -- the menu's own dropdown head carries Text / SurfaceHi
				if d:IsA("TextButton") and d.BackgroundTransparency == 0 then
					local current = d:FindFirstChildWhichIsA("TextLabel")
					if current and current.Text ~= "\u{2713}" then
						Pal.Text, Pal.SurfaceHi = current.TextColor3, d.BackgroundColor3
						break
					end
				end
			end
			for _, d in ipairs(panelObj:GetDescendants()) do -- a slider bar's gradient end is the Accent
				if d:IsA("UIGradient") then
					local points = d.Color.Keypoints
					Pal.Accent = points[#points].Value
					break
				end
			end
		end

		local clickSnd = SoundService:FindFirstChild("FrostClick")
		local function click()
			if clickSnd then SoundService:PlayLocalSound(clickSnd) end
		end

		local PICK_W, PICK_H = 196, 226
		local picker = { isOpen = false, h = 0, s = 0, v = 1, drag = nil, cb = nil, default = nil }
		local pc = nil
		local hooked = false

		local function to255(c)
			return math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5)
		end
		local function toHex(c)
			local r, g, b = to255(c)
			return string.format("#%02X%02X%02X", r, g, b)
		end
		local function parseHex(text)
			local str = text:gsub("[#%s]", "")
			if #str == 3 then str = str:gsub(".", "%0%0") end
			if #str ~= 6 or not str:match("^%x+$") then return nil end
			return Color3.fromRGB(tonumber(str:sub(1, 2), 16), tonumber(str:sub(3, 4), 16), tonumber(str:sub(5, 6), 16))
		end

		-- GetMouseLocation vs AbsolutePosition can differ by the top-bar inset; the offset is measured from a real click
		-- inside the swatch instead of assumed.
		local mouseOff = nil
		local function calibrate(obj)
			local m = UserInputService:GetMouseLocation()
			local ins = GuiService:GetGuiInset()
			local candidates = {
				Vector2.zero, -ins, ins, Vector2.new(0, -36), Vector2.new(0, 36), Vector2.new(0, -58), Vector2.new(0, 58),
				Vector2.new(0, -22), Vector2.new(0, 22),
			}
			local ap, as = obj.AbsolutePosition, obj.AbsoluteSize
			for _, c in ipairs(candidates) do
				local p = m + c
				if p.X >= ap.X - 1 and p.X <= ap.X + as.X + 1 and p.Y >= ap.Y - 1 and p.Y <= ap.Y + as.Y + 1 then
					mouseOff = c
					return
				end
			end
		end
		local function mouseGui()
			local v = UserInputService:GetMouseLocation()
			if mouseOff then return v + mouseOff end
			if menuGui and not menuGui.IgnoreGuiInset then v = v - GuiService:GetGuiInset() end
			return v
		end

		local function refresh(notify)
			if not pc then return end
			local c = Color3.fromHSV(picker.h, picker.s, picker.v)
			pc.sv.BackgroundColor3 = Color3.fromHSV(picker.h, 1, 1)
			pc.svCur.Position = UDim2.fromScale(picker.s, 1 - picker.v)
			pc.hueCur.Position = UDim2.new(picker.h, 0, 0.5, 0)
			pc.preview.BackgroundColor3 = c
			if not pc.hex:IsFocused() then pc.hex.Text = toHex(c) end
			local r, g, b = to255(c)
			local vals = { r, g, b }
			for i = 1, 3 do
				if not pc.rgb[i]:IsFocused() then pc.rgb[i].Text = tostring(vals[i]) end
			end
			if notify and picker.cb then picker.cb(c) end
		end

		local function setColor(c, notify, keepHue)
			local h, s, v = c:ToHSV()
			if keepHue and (s < 0.002 or v < 0.002) then h = picker.h end -- greys and black have no hue of their own
			picker.h, picker.s, picker.v = h, s, v
			refresh(notify)
		end

		local function commitRGB()
			local r, g, b = to255(Color3.fromHSV(picker.h, picker.s, picker.v))
			local vals = { r, g, b }
			for i = 1, 3 do
				local n = tonumber(pc.rgb[i].Text)
				if n then vals[i] = math.clamp(math.floor(n + 0.5), 0, 255) end
			end
			setColor(Color3.fromRGB(vals[1], vals[2], vals[3]), true, true)
		end

		local function dragStep()
			if not (pc and picker.drag) then return end
			if not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
				picker.drag = nil
				return
			end
			local m = mouseGui()
			if picker.drag == "sv" then
				local ap, as = pc.sv.AbsolutePosition, pc.sv.AbsoluteSize
				picker.s = math.clamp((m.X - ap.X) / math.max(as.X, 1), 0, 1)
				picker.v = 1 - math.clamp((m.Y - ap.Y) / math.max(as.Y, 1), 0, 1)
			else
				local ap, as = pc.hue.AbsolutePosition, pc.hue.AbsoluteSize
				picker.h = math.clamp((m.X - ap.X) / math.max(as.X, 1), 0, 1)
			end
			refresh(true)
		end

		local function buildPicker()
			samplePal()
			pc = { rgb = {} }
			pc.catcher = mk("TextButton", {
				Text = "", AutoButtonColor = false, BackgroundColor3 = Color3.fromRGB(10, 13, 18), BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1), ZIndex = 40, Visible = false, Active = true,
			}, mainFrame)
			mk("UICorner", { CornerRadius = UDim.new(0, 10) }, pc.catcher)
			local card = mk("Frame", {
				BackgroundColor3 = Pal.Sidebar, AnchorPoint = Vector2.new(1, 0), Active = true,
				Size = UDim2.fromOffset(PICK_W, PICK_H),
			}, pc.catcher)
			pc.card = card
			mk("UICorner", { CornerRadius = UDim.new(0, 10) }, card)
			mk("UIStroke", { Color = Pal.Stroke }, card)
			pc.scale = mk("UIScale", { Scale = 1 }, card)

			pc.title = mk("TextLabel", {
				Text = "", Font = Pal.Font, TextSize = 14, TextColor3 = Pal.Text, BackgroundTransparency = 1,
				TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(10, 6), Size = UDim2.fromOffset(130, 18),
			}, card)
			local reset = mk("TextButton", {
				Text = "Reset", Font = Pal.Font, TextSize = 12, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
				AutoButtonColor = false, AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromOffset(PICK_W - 10, 6),
				Size = UDim2.fromOffset(40, 18),
			}, card)
			reset.MouseEnter:Connect(function() tw(reset, { TextColor3 = Pal.Accent }, 0.12) end)
			reset.MouseLeave:Connect(function() tw(reset, { TextColor3 = Pal.Muted }, 0.12) end)
			reset.MouseButton1Click:Connect(function()
				if picker.default then
					local h, s, v = picker.default:ToHSV()
					picker.h, picker.s, picker.v = h, s, v
					refresh(true)
				end
			end)

			pc.sv = mk("Frame", {
				BackgroundColor3 = Color3.new(1, 0, 0), Position = UDim2.fromOffset(10, 28), Size = UDim2.fromOffset(176, 110),
			}, card)
			mk("UICorner", { CornerRadius = UDim.new(0, 6) }, pc.sv)
			local white = mk("Frame", { BackgroundColor3 = WHITE, Size = UDim2.fromScale(1, 1) }, pc.sv)
			mk("UICorner", { CornerRadius = UDim.new(0, 6) }, white)
			mk("UIGradient", { Transparency = NumberSequence.new(0, 1) }, white)
			local black = mk("Frame", { BackgroundColor3 = BLACK, Size = UDim2.fromScale(1, 1) }, pc.sv)
			mk("UICorner", { CornerRadius = UDim.new(0, 6) }, black)
			mk("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(1, 0) }, black)
			pc.svCur = mk("Frame", {
				BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(10, 10),
			}, pc.sv)
			mk("UICorner", { CornerRadius = UDim.new(1, 0) }, pc.svCur)
			mk("UIStroke", { Color = WHITE, Thickness = 2 }, pc.svCur)
			local ring = mk("Frame", {
				BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.new(1, 5, 1, 5),
			}, pc.svCur)
			mk("UICorner", { CornerRadius = UDim.new(1, 0) }, ring)
			mk("UIStroke", { Color = BLACK, Thickness = 1, Transparency = 0.3 }, ring)
			local svHit = mk("TextButton", { Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }, pc.sv)
			svHit.InputBegan:Connect(function(input)
				if input.UserInputType == Enum.UserInputType.MouseButton1 then
					picker.drag = "sv"
					dragStep()
				end
			end)

			pc.hue = mk("Frame", { BackgroundColor3 = WHITE, Position = UDim2.fromOffset(10, 146), Size = UDim2.fromOffset(176, 12) }, card)
			mk("UICorner", { CornerRadius = UDim.new(1, 0) }, pc.hue)
			local keys = {}
			for i = 0, 6 do keys[#keys + 1] = ColorSequenceKeypoint.new(i / 6, Color3.fromHSV((i / 6) % 1, 1, 1)) end
			mk("UIGradient", { Color = ColorSequence.new(keys) }, pc.hue)
			pc.hueCur = mk("Frame", {
				BackgroundColor3 = WHITE, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0, 0.5),
				Size = UDim2.fromOffset(4, 18),
			}, pc.hue)
			mk("UICorner", { CornerRadius = UDim.new(0, 2) }, pc.hueCur)
			mk("UIStroke", { Color = BLACK, Thickness = 1, Transparency = 0.3 }, pc.hueCur)
			local hueHit = mk("TextButton", { Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }, pc.hue)
			hueHit.InputBegan:Connect(function(input)
				if input.UserInputType == Enum.UserInputType.MouseButton1 then
					picker.drag = "hue"
					dragStep()
				end
			end)

			pc.preview = mk("Frame", { BackgroundColor3 = WHITE, Position = UDim2.fromOffset(10, 166), Size = UDim2.fromOffset(36, 22) }, card)
			mk("UICorner", { CornerRadius = UDim.new(0, 5) }, pc.preview)
			mk("UIStroke", { Color = Pal.Stroke }, pc.preview)
			pc.hex = mk("TextBox", {
				BackgroundColor3 = Pal.SurfaceHi, Text = "", PlaceholderText = "#RRGGBB", Font = Pal.Font, TextSize = 13,
				TextColor3 = Pal.Text, PlaceholderColor3 = Pal.Muted, ClearTextOnFocus = false,
				Position = UDim2.fromOffset(54, 166), Size = UDim2.fromOffset(132, 22),
			}, card)
			mk("UICorner", { CornerRadius = UDim.new(0, 5) }, pc.hex)
			pc.hex.FocusLost:Connect(function()
				local c = parseHex(pc.hex.Text)
				if c then setColor(c, true, true) else refresh(false) end
			end)
			local letters = { "R", "G", "B" }
			for i = 1, 3 do
				local cell = mk("Frame", {
					BackgroundColor3 = Pal.SurfaceHi, Position = UDim2.fromOffset(10 + (i - 1) * 62, 194), Size = UDim2.fromOffset(52, 22),
				}, card)
				mk("UICorner", { CornerRadius = UDim.new(0, 5) }, cell)
				mk("TextLabel", {
					Text = letters[i], Font = Pal.Font, TextSize = 12, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
					Size = UDim2.fromOffset(16, 22),
				}, cell)
				local tb = mk("TextBox", {
					BackgroundTransparency = 1, Text = "", Font = Pal.Font, TextSize = 13, TextColor3 = Pal.Text,
					ClearTextOnFocus = false, Position = UDim2.fromOffset(16, 0), Size = UDim2.fromOffset(34, 22),
				}, cell)
				pc.rgb[i] = tb
				tb.FocusLost:Connect(commitRGB)
			end

			pc.catcher.MouseButton1Click:Connect(function() picker.close() end)
			pc.catcher.MouseButton2Click:Connect(function() picker.close() end)
		end

		function picker.close()
			if not (picker.isOpen and pc) then return end
			picker.isOpen, picker.drag, picker.cb = false, nil, nil
			local closing = pc
			tw(closing.catcher, { BackgroundTransparency = 1 }, 0.16)
			tw(closing.scale, { Scale = 0.8 }, 0.16)
			task.delay(0.17, function()
				if closing.catcher.Parent and not picker.isOpen then closing.catcher.Visible = false end
			end)
		end

		local function placePicker(anchor)
			local ms = mainScale.Scale
			local a = (anchor.AbsolutePosition - mainFrame.AbsolutePosition) / ms
			local sz = anchor.AbsoluteSize / ms
			local mw, mh = mainFrame.Size.X.Offset, mainFrame.Size.Y.Offset
			local right = math.clamp(a.X + sz.X, math.min(PICK_W + 6, mw - 6), math.max(PICK_W + 6, mw - 6))
			local top = a.Y + sz.Y + 4
			if top + PICK_H > mh - 6 then top = math.max(6, mh - 6 - PICK_H) end
			pc.card.Position = UDim2.fromOffset(right, top)
		end

		local function openPicker(anchor, titleText, color, cb, default)
			if pc then pc.catcher:Destroy() end -- rebuilt each time so the current theme is used
			buildPicker()
			if not hooked then
				hooked = true
				table.insert(uiConns, RunService.RenderStepped:Connect(dragStep))
				table.insert(uiConns, mainFrame:GetPropertyChangedSignal("Visible"):Connect(function()
					if not mainFrame.Visible then picker.close() end
				end))
			end
			picker.cb = nil -- no callbacks while the new color loads
			picker.default = default
			pc.title.Text = titleText
			setColor(color, false)
			picker.cb = cb
			picker.isOpen = true
			pc.catcher.Visible = true
			pc.catcher.BackgroundTransparency = 1
			tw(pc.catcher, { BackgroundTransparency = 0.6 }, 0.2)
			placePicker(anchor)
			pc.scale.Scale = 0.7
			tw(pc.scale, { Scale = 1 }, 0.3, Enum.EasingStyle.Back)
		end

		-- label + swatch row at the end of the parent; clicking the swatch opens the picker. key = remembered across a reload
		local kit = { menuGui = menuGui }
		function kit.colorRow(parent, name, initial, callback, key)
			samplePal()
			local color = initial
			if key and link.saved[key] ~= nil then
				color = link.saved[key]
				callback(color)
			end
			local last = 0
			for _, child in ipairs(parent:GetChildren()) do
				if child:IsA("GuiObject") then last = math.max(last, child.LayoutOrder) end
			end
			local row = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22), LayoutOrder = last + 1 }, parent)
			mk("TextLabel", {
				Text = name, Font = Pal.Font, TextSize = 13, TextColor3 = Pal.Text, BackgroundTransparency = 1,
				TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, -46, 1, 0),
			}, row)
			local sw = mk("TextButton", {
				Text = "", AutoButtonColor = false, BackgroundColor3 = color, AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(38, 16),
			}, row)
			sw:SetAttribute("Fixed", true) -- theme changes leave the picked color alone
			mk("UICorner", { CornerRadius = UDim.new(0, 4) }, sw)
			local stroke = mk("UIStroke", { Color = Pal.Stroke, Thickness = 1 }, sw)
			sw.MouseEnter:Connect(function() tw(stroke, { Color = Pal.Accent }, 0.12) end)
			sw.MouseLeave:Connect(function() tw(stroke, { Color = Pal.Stroke }, 0.12) end)
			sw.MouseButton1Click:Connect(function()
				click()
				calibrate(sw)
				openPicker(sw, name, color, function(c)
					color = c
					sw.BackgroundColor3 = c
					if key then link.saved[key] = c end
					callback(c)
				end, initial)
			end)
			return row
		end
		return kit
	end)()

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

	local function cleanupUi()
		for _, c in ipairs(uiConns) do
			pcall(function() c:Disconnect() end)
		end
		table.clear(uiConns)
		medicKit.stop()
	end
	link.stopAim = function()
		uninstall()
		cleanupUi()
	end
	local menuGuiRef = panelObj:FindFirstAncestorOfClass("ScreenGui")
	if menuGuiRef then
		menuGuiRef.Destroying:Connect(cleanupUi)
	end

	-- ====== controls ======
	local panel = ui.panel(page, 1, "Silent Aim")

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

	keyedModule(panel, "Silent Aim", Enum.KeyCode.V, function(active)
		if active then install() else uninstall() end
	end)

	local kit = buildGearKit(panel)
	local medicCfg = CONFIG.Medic

	-- pop-outs first (their controls give the kit its colors), rows after
	local aimPop = kit.newPop("Targeting")
	ui.dropdown(aimPop.content, "Target Part", { "HumanoidRootPart", "Head", "UpperTorso", "LowerTorso" }, CONFIG.TargetPart,
		function(v) CONFIG.TargetPart = v end)
	ui.checkbox(aimPop.content, "Wall Check", CONFIG.WallCheck, function(on) CONFIG.WallCheck = on end)
	ui.checkbox(aimPop.content, "Friends Mode", CONFIG.FriendsMode, function(on) CONFIG.FriendsMode = on end)
	ui.checkbox(aimPop.content, "Ignore Ragdolled", CONFIG.IgnoreRagdolled, function(on) CONFIG.IgnoreRagdolled = on end)
	ui.slider(aimPop.content, "Max Distance (0 = gun range)", 0, 5000, 0, function(v)
		CONFIG.MaxDistance = v > 0 and v or nil
	end)

	local predPop = kit.newPop("Prediction")
	ui.slider(predPop.content, "Lead (ms)", 0, 300, math.floor(CONFIG.Prediction.LeadTime * 1000 + 0.5), function(v)
		CONFIG.Prediction.LeadTime = v / 1000
	end)
	ui.checkbox(predPop.content, "Adds Ping", CONFIG.Prediction.UsePing, function(on) CONFIG.Prediction.UsePing = on end)
	ui.checkbox(predPop.content, "Ignores Vertical", CONFIG.Prediction.IgnoreVertical, function(on)
		CONFIG.Prediction.IgnoreVertical = on
	end)
	ui.slider(predPop.content, "Max Offset (studs)", 2, 60, CONFIG.Prediction.MaxOffset, function(v)
		CONFIG.Prediction.MaxOffset = v
	end)

	local fovPop = kit.newPop("FOV Options")
	ui.slider(fovPop.content, "Radius", 20, 600, CONFIG.FOV.Radius, function(v) CONFIG.FOV.Radius = v end)
	ui.checkbox(fovPop.content, "Follows Cursor", CONFIG.FOV.FollowCursor, function(on) CONFIG.FOV.FollowCursor = on end)
	ui.checkbox(fovPop.content, "Only With Gun", CONFIG.FOV.OnlyWhenGunEquipped, function(on)
		CONFIG.FOV.OnlyWhenGunEquipped = on
	end)
	ui.checkbox(fovPop.content, "Filled", CONFIG.FOV.Filled, function(on)
		CONFIG.FOV.Filled = on
		restyle()
	end)
	ui.slider(fovPop.content, "Opacity", 5, 100, math.floor(CONFIG.FOV.Opacity * 100 + 0.5), function(v)
		CONFIG.FOV.Opacity = v / 100
		restyle()
	end)
	local function setFovColor(color)
		CONFIG.FOV.Color = color
		restyle()
	end
	if colorKit then -- full picker, appended after the sliders so it must stay the last control in the pop-out
		colorKit.colorRow(fovPop.content, "FOV Color", CONFIG.FOV.Color, setFovColor, "rage.fovColor")
	else
		warn("[Frost/Rage] menu Main frame not found: using the swatch color picker instead")
		ui.colorPicker(fovPop.content, "FOV Color", CONFIG.FOV.Color, setFovColor)
	end

	local stimPop = kit.newPop("Auto Use Stims")
	ui.slider(stimPop.content, "Below HP (base)", 5, 95, medicCfg.UseStims.Base, function(v) medicCfg.UseStims.Base = v end)
	ui.slider(stimPop.content, "Reaction (ms)", 100, 2000, math.floor(medicCfg.UseStims.Reaction * 1000 + 0.5), function(v)
		medicCfg.UseStims.Reaction = v / 1000
	end)
	ui.slider(stimPop.content, "Max Threshold", 10, 200, medicCfg.UseStims.MaxThreshold, function(v)
		medicCfg.UseStims.MaxThreshold = v
	end)
	ui.slider(stimPop.content, "Cooldown (ms)", 300, 5000, math.floor(medicCfg.UseStims.Cooldown * 1000 + 0.5), function(v)
		medicCfg.UseStims.Cooldown = v / 1000
	end)

	local armorPop = kit.newPop("Auto Buy Armor")
	ui.slider(armorPop.content, "Buy Below (base)", 0, 200, medicCfg.BuyArmor.Base, function(v) medicCfg.BuyArmor.Base = v end)
	ui.slider(armorPop.content, "Reaction (ms)", 200, 3000, math.floor(medicCfg.BuyArmor.Reaction * 1000 + 0.5), function(v)
		medicCfg.BuyArmor.Reaction = v / 1000
	end)
	ui.slider(armorPop.content, "Max Threshold", 10, 200, medicCfg.BuyArmor.MaxThreshold, function(v)
		medicCfg.BuyArmor.MaxThreshold = v
	end)
	ui.slider(armorPop.content, "Armor Limit", 10, 300, medicCfg.BuyArmor.Limit, function(v) medicCfg.BuyArmor.Limit = v end)

	local buyStimPop = kit.newPop("Auto Buy Stims")
	ui.slider(buyStimPop.content, "Stock Min", 0, 10, medicCfg.BuyStims.MinStock, function(v) medicCfg.BuyStims.MinStock = v end)
	ui.slider(buyStimPop.content, "Stock Max", 1, 15, medicCfg.BuyStims.MaxStock, function(v) medicCfg.BuyStims.MaxStock = v end)
	ui.slider(buyStimPop.content, "Damage Per Extra Stim", 10, 200, medicCfg.BuyStims.DpsPerExtra, function(v)
		medicCfg.BuyStims.DpsPerExtra = v
	end)

	local tunePop = kit.newPop("Medic Tuning")
	ui.slider(tunePop.content, "Damage Window (ms)", 500, 5000, math.floor(medicCfg.Dynamic.Window * 1000 + 0.5), function(v)
		medicCfg.Dynamic.Window = v / 1000
	end)
	ui.slider(tunePop.content, "Burst Reserve (x10)", 0, 30, math.floor(medicCfg.Dynamic.BurstFactor * 10 + 0.5), function(v)
		medicCfg.Dynamic.BurstFactor = v / 10
	end)
	ui.slider(tunePop.content, "Shop Stand Distance", 1, 8, medicCfg.Shop.StandDistance, function(v) medicCfg.Shop.StandDistance = v end)
	ui.checkbox(tunePop.content, "Return After Buying", medicCfg.Shop.ReturnHome, function(on) medicCfg.Shop.ReturnHome = on end)

	kit.finish()

	kit.header("Aim")
	kit.gearRow("Targeting", aimPop)
	kit.checkRow(predPop, "Prediction", CONFIG.Prediction.Enabled, function(on) CONFIG.Prediction.Enabled = on end)
	kit.checkRow(fovPop, "Show FOV", CONFIG.FOV.Visible, function(on) CONFIG.FOV.Visible = on end)

	kit.header("Medic")
	kit.checkRow(stimPop, "Auto Use Stims", medicCfg.UseStims.Enabled, function(on) medicCfg.UseStims.Enabled = on end)
	kit.checkRow(armorPop, "Auto Buy Armor", medicCfg.BuyArmor.Enabled, function(on) medicCfg.BuyArmor.Enabled = on end)
	kit.checkRow(buyStimPop, "Auto Buy Stims", medicCfg.BuyStims.Enabled, function(on) medicCfg.BuyStims.Enabled = on end)
	kit.gearRow("Medic Tuning", tunePop)
end
