--[[
    Frost Client - Rage tab, LEFT panel (tabs/rage/rage1.lua)
    Silent Aim: aim redirection through GunHandler.GetAim / Trace / ViewData, FOV circle, friends mode, ragdoll filter,
    and target movement prediction (velocity measured from position deltas, lead = manual + share of ping).
    The right panel (rage2.lua) reads link.shot, which the GetAim wrapper below publishes.

    Cross-file contract on getgenv().FrostRage (shared with rage2.lua's Auto Use feature):
      link.aimOn        - set here: true while Silent Aim is installed (install() succeeded), false once uninstalled.
                           rage2.lua reads this as one of Auto Use's three "must be on" conditions.
      link.autoOn       - set by rage2.lua: true only while Auto Use is actually engaged (requested AND all three
                           of Silent Aim / Rapid Fire / Bullet Teleport are on). Read here by pickTarget below.
      link.getTargets() - set by rage2.lua: returns an array of Player instances currently marked as Auto Use
                           targets (from the Player List's "Target" status or a manual username list). Read here
                           by pickTarget below. Safe to call even if nil/missing: guarded with type() checks.
      link.pickMarked(origin, range) - set here while Silent Aim is installed (nil otherwise): nearest alive,
                           targetable, in-range player from link.getTargets(), as a part, ignoring FOV. rage2.lua
                           calls it to find the Auto Use target BEFORE any gun is equipped or fired.
      link.predictPosition(part, extraLead) - set here while installed: part position + tracked velocity * lead.
      link.velocityOf(part) - set here while installed: smoothed velocity (Vector3, zero if unknown). rage2.lua reads
                           it to project the target distance for weapon choice.
      link.shot         - { part, time, position }; position is the predicted aim point. Written by the GetAim
                           wrapper, read by the ViewData wrapper and by rage2.lua.
    When link.autoOn is true and link.getTargets() returns at least one targetable, in-range player, Silent Aim
    locks onto the nearest such player regardless of the FOV radius or cursor position (Auto Use's whole point is
    that you don't have to aim). It falls back to the normal FOV-based pick (pickInFov) when no marked target is
    targetable or in range right now, so Silent Aim keeps working as before if Auto Use's target list is empty.

    Prediction: velocity comes from HumanoidRootPart position deltas sampled each Heartbeat and smoothed with a
    frame-rate-independent filter. AssemblyLinearVelocity is NOT used for other players because games commonly
    spoof or zero it. Teleport-sized samples (> ResetSpeed) and stale samples (> 0.5 s gap) reset the track.

    Game-specific names carried over from the supplied script (not re-measured here):
      ReplicatedStorage.Modules.GunHandler (GetAim, Trace, ViewData, CastBullet)
      ReplicatedStorage.MainModule (CheckTeam, Ignored)
      tool children Ammo / Damage / Range, character BodyEffects "K.O" / "Dead"
    Not measured: Stats.Network.ServerStatsItem["Data Ping"] (standard Roblox stat; pcall-guarded, a miss means
    ping adds nothing), and whether the server rejects hit positions far from the hit part.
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
	link.shot = nil -- { part, time, position }; written by the GetAim wrapper, read by the ViewData wrapper and by rage2.lua
	link.aimOn = false -- Auto Use dependency flag; set true/false below as Silent Aim is installed/uninstalled
	link.pickMarked = nil -- set in install(), cleared in uninstall()
	link.predictPosition = nil -- set in install(), cleared in uninstall()
	link.velocityOf = nil -- set in install(), cleared in uninstall()

	local player = Players.LocalPlayer

	local CONFIG = {
		TargetPart = "HumanoidRootPart", -- falls back to LowerTorso / HumanoidRootPart / UpperTorso / Head
		WallCheck = false,               -- false = targets behind walls are picked and reported as hit
		MaxDistance = nil,               -- nil = the equipped gun's Range value
		FriendsMode = false,             -- true = friends are never picked
		IgnoreRagdolled = false,
		FOV = {
			Radius = 200,                -- pixels from the FOV center
			FollowCursor = false,         -- false = center of the screen
			Visible = false,
			OnlyWhenGunEquipped = false,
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
		Prediction = {
			Enabled = true,
			LeadTime = 0.05,        -- seconds added on top of the ping share
			UsePing = true,
			PingFactor = 0.5,       -- share of "Data Ping" added to the lead (one-way estimate)
			MaxLead = 0.35,         -- seconds; total lead never exceeds this
			MaxOffset = 25,         -- studs; predicted offset never exceeds this
			IgnoreVertical = true,  -- a jumping or falling target does not drag the aim point up or down
			SmoothingTime = 0.08,   -- seconds; time constant of the velocity filter
			MinSpeed = 1,           -- studs/s; slower targets are treated as standing still
			ResetSpeed = 150,       -- studs/s; a faster sample is a teleport and resets the track
		},
	}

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

	-- Nearest alive, targetable, in-range player from Auto Use's marked list (rage2.lua's link.getTargets), ignoring
	-- the FOV radius and cursor position. Returns the target part, or nil when no marked player qualifies.
	-- Exposed as link.pickMarked so rage2.lua can find the target before any gun is equipped or fired.
	local function pickMarked(origin, range)
		if type(link.getTargets) ~= "function" then
			return nil
		end
		local ok, marked = pcall(link.getTargets)
		if not (ok and type(marked) == "table") then
			return nil
		end
		local bestPart, bestDistance = nil, math.huge
		for _, other in ipairs(marked) do
			if typeof(other) == "Instance" and other:IsA("Player") and isTargetable(other) then
				local character = other.Character
				local part = targetPartOf(character)
				if part then
					local distance = (part.Position - origin).Magnitude
					if distance <= range and distance < bestDistance
						and (not CONFIG.WallCheck or isVisible(character, part))
					then
						bestPart, bestDistance = part, distance
					end
				end
			end
		end
		return bestPart
	end

	-- Auto Use override: while rage2.lua has Auto Use engaged, shots lock onto the nearest marked player. Falls back
	-- to the normal FOV-based pick when Auto Use is off, or on but no marked player qualifies right now.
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
		link.aimOn = true -- Auto Use (rage2.lua) can now count Silent Aim as "on"
		return true
	end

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

			-- saturation (x) / value (y) square on top of the pure hue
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

			-- hue bar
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

			-- preview, hex, R G B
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

		-- label + swatch row at the end of the panel; clicking the swatch opens the picker. key = remembered across a reload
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

	local function cleanupUi()
		for _, c in ipairs(uiConns) do
			pcall(function() c:Disconnect() end)
		end
		table.clear(uiConns)
	end
	link.stopAim = function()
		uninstall()
		cleanupUi()
	end
	if colorKit and colorKit.menuGui then
		colorKit.menuGui.Destroying:Connect(cleanupUi)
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

	ui.dropdown(panel, "Target Part", { "HumanoidRootPart", "Head", "UpperTorso", "LowerTorso" }, CONFIG.TargetPart,
		function(v) CONFIG.TargetPart = v end)
	ui.checkbox(panel, "Wall Check", CONFIG.WallCheck, function(on) CONFIG.WallCheck = on end)
	ui.checkbox(panel, "Friends Mode", CONFIG.FriendsMode, function(on) CONFIG.FriendsMode = on end)
	ui.checkbox(panel, "Ignore Ragdolled", CONFIG.IgnoreRagdolled, function(on) CONFIG.IgnoreRagdolled = on end)
	ui.slider(panel, "Max Distance (0 = gun range)", 0, 5000, 0, function(v)
		CONFIG.MaxDistance = v > 0 and v or nil
	end)

	ui.checkbox(panel, "Prediction", CONFIG.Prediction.Enabled, function(on) CONFIG.Prediction.Enabled = on end)
	ui.slider(panel, "Prediction Lead (ms)", 0, 300, math.floor(CONFIG.Prediction.LeadTime * 1000 + 0.5), function(v)
		CONFIG.Prediction.LeadTime = v / 1000
	end)
	ui.checkbox(panel, "Prediction Adds Ping", CONFIG.Prediction.UsePing, function(on) CONFIG.Prediction.UsePing = on end)
	ui.checkbox(panel, "Prediction Ignores Vertical", CONFIG.Prediction.IgnoreVertical, function(on)
		CONFIG.Prediction.IgnoreVertical = on
	end)
	ui.slider(panel, "Prediction Max Offset (studs)", 2, 60, CONFIG.Prediction.MaxOffset, function(v)
		CONFIG.Prediction.MaxOffset = v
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
	local function setFovColor(color)
		CONFIG.FOV.Color = color
		restyle()
	end
	if colorKit then -- full picker, appended after the sliders so it must stay the last control
		colorKit.colorRow(panel, "FOV Color", CONFIG.FOV.Color, setFovColor, "rage.fovColor")
	else
		warn("[Frost/Rage] menu Main frame not found: using the swatch color picker instead")
		ui.colorPicker(panel, "FOV Color", CONFIG.FOV.Color, setFovColor)
	end
end
