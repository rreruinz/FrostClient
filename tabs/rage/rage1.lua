--[[
    Frost Client - Rage tab, LEFT panel (tabs/rage/rage1.lua)
    Silent Aim: aim redirection through GunHandler.GetAim / Trace / ViewData, FOV circle, friends mode, ragdoll filter.
    The right panel (rage2.lua) reads link.shot, which the GetAim wrapper below publishes.

    Game-specific names carried over from the supplied script (not re-measured here):
      ReplicatedStorage.Modules.GunHandler (GetAim, Trace, ViewData, CastBullet)
      ReplicatedStorage.MainModule (CheckTeam, Ignored)
      tool children Ammo / Damage / Range, character BodyEffects "K.O" / "Dead"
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
	if link.stopAim then
		pcall(link.stopAim)
	end
	link.shot = nil -- { part, time }; written by the GetAim wrapper, read by the ViewData wrapper and by rage2.lua

	local player = Players.LocalPlayer

	local CONFIG = {
		TargetPart = "HumanoidRootPart", -- falls back to LowerTorso / HumanoidRootPart / UpperTorso / Head
		WallCheck = false,               -- false = targets behind walls are picked and reported as hit
		MaxDistance = nil,               -- nil = the equipped gun's Range value
		FriendsMode = false,             -- true = friends are never picked
		IgnoreRagdolled = true,
		FOV = {
			Radius = 200,                -- pixels from the FOV center
			FollowCursor = true,         -- false = center of the screen
			Visible = true,
			OnlyWhenGunEquipped = true,
			Opacity = 0.45,              -- 1 = solid, 0 = invisible
			Thickness = 1.5,
			Filled = false,
			FillOpacity = 0.08,
			Color = Color3.new(0, 0, 0),
		},
		Ragdoll = {
			HumanoidStates = true,
			BallSocketConstraints = true,
			AttributeNames = {},         -- unknown for this game, unset: character attributes that are true while ragdolled
			BodyEffectNames = {},        -- unknown for this game, unset: BoolValues under BodyEffects that are true while ragdolled
		},
	}

	local session = nil -- non-nil while the hooks are installed
	local GunHandler, MainModule, original
	local friendCache, friendPending = {}, {}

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

	local function isTargetable(other)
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
		if character:FindFirstChildOfClass("ForceField")
			or character:GetAttribute("ShazamActive")
			or character:GetAttribute("Intangible")
			or character:GetAttribute("GhostPhased")
		then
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

	-- Viewport pixels (same space as WorldToViewportPoint and the Drawing circle).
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

	-- Targetable player whose target part projects closest to the FOV center, inside the radius. Points behind the camera are skipped.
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

	-- ====== wrappers (each falls through to the original once the session is gone) ======
	local function wrappedGetAim(origin, ...)
		local direction, magnitude = original.GetAim(origin, ...)
		if not session then
			return direction, magnitude
		end
		local tool = equippedGun()
		if tool and typeof(origin) == "Vector3" then
			local part = pickInFov(origin, weaponRange(tool))
			if part then
				local delta = part.Position - origin
				if delta.Magnitude > 0.001 then
					link.shot = { part = part, time = os.clock() }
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
				local part = pickInFov(origin, CONFIG.MaxDistance or tonumber(self.Range) or 200)
				if part then
					local normal = Vector3.new(0, 1, 0)
					self.AimPosition, self.Hit, self.Normal, self.AimLockPart = part.Position, part, normal, nil
					return part.Position, part, normal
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
			local delta = shot.part.Position - rayOrigin
			if delta.Magnitude > 0.001 then
				return { data[1], rayOrigin, delta.Unit, shot.part.Position }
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
		for _, connection in ipairs(current.connections) do
			connection:Disconnect()
		end
		current.circle.destroy()
		if GunHandler.GetAim == wrappedGetAim then GunHandler.GetAim = original.GetAim end
		if GunHandler.Trace == wrappedTrace then GunHandler.Trace = original.Trace end
		if GunHandler.ViewData == wrappedViewData then GunHandler.ViewData = original.ViewData end
		link.shot = nil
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
		return true
	end
	link.stopAim = uninstall

	-- ====== controls ======
	local panel = ui.panel(page, 1, "Silent Aim")

	ui.checkbox(panel, "Silent Aim", false, function(on)
		if on then install() else uninstall() end
	end, { key = Enum.KeyCode.V, mode = "Toggle", onHold = function() end })

	ui.dropdown(panel, "Target Part", { "HumanoidRootPart", "Head", "UpperTorso", "LowerTorso" }, CONFIG.TargetPart,
		function(v) CONFIG.TargetPart = v end)
	ui.checkbox(panel, "Wall Check", CONFIG.WallCheck, function(on) CONFIG.WallCheck = on end)
	ui.checkbox(panel, "Friends Mode", CONFIG.FriendsMode, function(on) CONFIG.FriendsMode = on end,
		{ key = Enum.KeyCode.Z, mode = "Toggle", onHold = function() end })
	ui.checkbox(panel, "Ignore Ragdolled", CONFIG.IgnoreRagdolled, function(on) CONFIG.IgnoreRagdolled = on end)
	ui.slider(panel, "Max Distance (0 = gun range)", 0, 5000, 0, function(v)
		CONFIG.MaxDistance = v > 0 and v or nil
	end)

	ui.slider(panel, "FOV Radius", 20, 600, CONFIG.FOV.Radius, function(v) CONFIG.FOV.Radius = v end)
	ui.checkbox(panel, "Show FOV", CONFIG.FOV.Visible, function(on) CONFIG.FOV.Visible = on end)
	ui.checkbox(panel, "FOV Follows Cursor", CONFIG.FOV.FollowCursor, function(on) CONFIG.FOV.FollowCursor = on end)
	ui.checkbox(panel, "FOV Only With Gun", CONFIG.FOV.OnlyWhenGunEquipped, function(on)
		CONFIG.FOV.OnlyWhenGunEquipped = on
	end)
	ui.checkbox(panel, "FOV Filled", CONFIG.FOV.Filled, function(on)
		CONFIG.FOV.Filled = on
		restyle()
	end)
	ui.slider(panel, "FOV Opacity", 5, 100, math.floor(CONFIG.FOV.Opacity * 100 + 0.5), function(v)
		CONFIG.FOV.Opacity = v / 100
		restyle()
	end)
	ui.colorPicker(panel, "FOV Color", CONFIG.FOV.Color, function(color)
		CONFIG.FOV.Color = color
		restyle()
	end)
end
