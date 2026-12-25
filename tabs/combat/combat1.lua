--[[
	Frost Client - tabs/combat/combat1.lua  (left panel of the Combat tab)
	Aim assist in ONE panel. Rows have a gear that opens a pop-out with that feature's options, so the page
	barely scrolls. The aim loop and the FOV circle only run while the menu is HIDDEN.

	Loaded by the menu as: chunk(ui, page, panel) -> returns function(ui, page, panel)
	Dropped relative to the standalone script: mouse side-button keybinds (Frost's key capture only accepts
	keyboard keys and MouseButton1-3).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")

local player = Players.LocalPlayer

local PRED_SEC = 0.015 -- seconds of target movement per step of the 1..20 prediction slider

local S = {
	Enabled = false, AimMethod = "Camera", AimPart = "Head", TargetBy = "Closest to Cursor", CrosshairMode = "Auto",
	RequireTool = false, Sticky = false,
	MinDist = 0, MaxDist = 1000, FovPx = 150, ShowFov = false,
	FovColor = Color3.fromRGB(255, 255, 255), FovTransparency = 50,
	FovFillColor = Color3.fromRGB(255, 255, 255), FovFill = 0,
	SmoothXOn = false, SmoothX = 7, SmoothYOn = false, SmoothY = 7,
	PredXOn = false, PredX = 10, PredYOn = false, PredY = 10,
	VisibleCheck = false, TeamCheck = false, ForceFieldCheck = false, HealthCheck = false, MinHealth = 20,
	KnockedCheck = false, LeadMs = 0, MaxLeadStuds = 40,
}

local PART_NAMES = { -- R15 and R6 names; first one found on the character wins
	["Head"] = { "Head" },
	["Torso"] = { "UpperTorso", "Torso", "HumanoidRootPart" },
	["Right Arm"] = { "RightUpperArm", "Right Arm", "RightLowerArm", "RightHand" },
	["Left Arm"] = { "LeftUpperArm", "Left Arm", "LeftLowerArm", "LeftHand" },
	["Right Leg"] = { "RightUpperLeg", "Right Leg", "RightLowerLeg", "RightFoot" },
	["Left Leg"] = { "LeftUpperLeg", "Left Leg", "LeftLowerLeg", "LeftFoot" },
}
local BODY_KEYS = { "Head", "Torso", "Right Arm", "Left Arm", "Right Leg", "Left Leg" }

local function optional(name)
	local ok, fn = pcall(function() return getfenv()[name] end)
	if ok and type(fn) == "function" then return fn end
	local ok2, fn2 = pcall(function() return getgenv()[name] end)
	if ok2 and type(fn2) == "function" then return fn2 end
	return nil
end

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

-- Friendly players (set in the Player List) are never targeted. Read live on every call: the Player List may load
-- after this module and may replace the table, so do not cache it.
local function isFriendly(plr)
	local okE, genv = pcall(getgenv)
	local st = okE and type(genv) == "table" and genv.FROST_PLAYER_STATUS
	return type(st) == "table" and st[plr.UserId] == "Friendly"
end

return function(ui, page, panel)
	local running = true
	local held = false -- set by the keybind's onHold
	local aimBind, aimKeyOn = nil, false
	-- The menu's checkbox owns the bind table; it is found through the upvalues of ui.checkbox (same as rage2.lua).
	-- Toggle then flips a separate key flag (the checkmark stays put) and the Keybinds panel lists only working modules.
	local function findBind(onHoldFn)
		if type(debug.getupvalues) ~= "function" then return nil end
		local okUp, upvalues = pcall(debug.getupvalues, ui.checkbox)
		if not okUp or type(upvalues) ~= "table" then return nil end
		for _, value in pairs(upvalues) do
			if type(value) == "table" then
				local last = value[#value]
				if type(last) == "table" and last.onHold == onHoldFn then return last end
			end
		end
		return nil
	end
	local function takeOver(onHoldFn, name, getOn, getKey, setKey)
		local b = findBind(onHoldFn)
		if not b then
			warn("[Frost] could not reach the menu's bind table for " .. name .. ": set its key mode to Hold or Always")
			return nil
		end
		b.flip = function()
			if getOn() then setKey(not getKey()) end
		end
		b.enabled = function() -- also what the Keybinds panel reads
			if b.mode == "Toggle" then return getOn() and getKey() end
			if b.mode == "Hold" then return getOn() end -- lets the menu register the held key; the panel also needs held
			return false
		end
		local menuSetMode = b.setMode
		b.setMode = function(m)
			setKey(false)
			if menuSetMode then menuSetMode(m) end
		end
		return b
	end
	local armed = false
	local target, lockPlr = nil, nil
	local resX, resY = 0, 0
	local conns = {}
	local mainFrame, menuGui -- the menu's "Main" window frame and ScreenGui, found below

	-- the menu counts as hidden once its window is not visible (set false 0.16 s after Insert)
	local function uiHidden() return not (mainFrame and mainFrame.Visible) end

	local moveRel = optional("mousemoverel")
	if not moveRel then
		warn("[Frost aim] no mousemoverel on this executor: the Mouse aim method falls back to Camera.")
	end

	-- replace any earlier copy of this module
	local okEnv, env = pcall(getgenv)
	if not okEnv or type(env) ~= "table" then env = nil end
	if env and type(env.FROST_AIM_UNLOAD) == "function" then pcall(env.FROST_AIM_UNLOAD) end

	---------------------------------------------------------------- checks
	local clsCache = {}

	local function isKnocked(char)
		local be = char:FindFirstChild("BodyEffects")
		if be == nil then
			local folder = workspace:FindFirstChild("Players")
			local model = folder and folder:FindFirstChild(char.Name)
			be = model and model:FindFirstChild("BodyEffects")
		end
		local ko = be and be:FindFirstChild("K.O")
		return (ko and ko:IsA("BoolValue") and ko.Value) or false
	end

	local function classify(plr, char, hum) -- "ok" = can be aimed at
		local c = clsCache[char]
		if c ~= nil then return c end
		local result = "ok"
		if hum.Health <= 0 or (S.KnockedCheck and isKnocked(char)) then
			result = "skip"
		elseif isFriendly(plr) then
			result = "block"
		elseif S.TeamCheck and plr.Team ~= nil and plr.Team == player.Team then
			result = "block"
		elseif S.ForceFieldCheck and char:FindFirstChildOfClass("ForceField") then
			result = "block"
		elseif S.HealthCheck then
			local maxHp = hum.MaxHealth
			if maxHp <= 0 then maxHp = 100 end
			if hum.Health / maxHp * 100 < S.MinHealth then result = "block" end
		end
		clsCache[char] = result
		return result
	end

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = true
	local exBuf = {}

	local function visible(origin, point, char) -- true when nothing solid is in between
		local d = point - origin
		local m = d.Magnitude
		if m < 0.1 then return true end
		local dir = d.Unit * (m + 1.5)
		table.clear(exBuf)
		if player.Character then exBuf[1] = player.Character end
		for _ = 1, 10 do
			rayParams.FilterDescendantsInstances = exBuf
			local res = workspace:Raycast(origin, dir, rayParams)
			if res == nil then return true end
			local inst = res.Instance
			if inst:IsDescendantOf(char) then return true end
			local model = inst:FindFirstAncestorOfClass("Model")
			local hum = model and model:FindFirstChildOfClass("Humanoid")
			if hum then
				exBuf[#exBuf + 1] = model
			elseif inst.Transparency >= 0.95 and not inst.CanCollide then
				exBuf[#exBuf + 1] = inst
			else
				return false
			end
		end
		return false
	end

	local function refPoint(cam)
		local m = S.CrosshairMode
		if m == "Center" or (m == "Auto" and UIS.MouseBehavior == Enum.MouseBehavior.LockCenter) then
			local vs = cam.ViewportSize
			return Vector2.new(vs.X / 2, vs.Y / 2)
		end
		return UIS:GetMouseLocation()
	end

	local function originPos(cam)
		local char = player.Character
		local rootPart = char and char:FindFirstChild("HumanoidRootPart")
		return rootPart and rootPart.Position or cam.CFrame.Position
	end

	local function leadVector(info, lead, cam)
		local stamp = os.clock()
		if info.sv == nil or stamp - info.svAt > 0.25 then
			info.sv, info.svAt = info.root.AssemblyLinearVelocity, stamp
		elseif stamp - info.svAt > 0.001 then
			info.sv = info.sv:Lerp(info.root.AssemblyLinearVelocity, 0.25)
			info.svAt = stamp
		end
		local vel = info.sv
		if vel.Magnitude < 1 then return Vector3.zero end
		local tx = S.PredXOn and (S.PredX * PRED_SEC + lead) or 0
		local ty = S.PredYOn and (S.PredY * PRED_SEC + lead) or 0
		local tz = math.max(tx, ty)
		if tx <= 0 and ty <= 0 then return Vector3.zero end
		local right, up, look = cam.CFrame.RightVector, cam.CFrame.UpVector, cam.CFrame.LookVector
		local a = right * (vel:Dot(right) * tx) + up * (vel:Dot(up) * ty) + look * (vel:Dot(look) * tz)
		if a.Magnitude > S.MaxLeadStuds then a = a.Unit * S.MaxLeadStuds end
		return a
	end

	local infoCache = {}
	local function getInfo(plr)
		local char = plr.Character
		if not char then return nil end
		local c = infoCache[plr]
		if c and c.char == char and c.hum.Parent == char and c.root.Parent == char then return c end
		local hum, root = char:FindFirstChildOfClass("Humanoid"), char:FindFirstChild("HumanoidRootPart")
		if not hum or not root then return nil end
		c = { plr = plr, char = char, hum = hum, root = root }
		infoCache[plr] = c
		return c
	end
	conns[#conns + 1] = Players.PlayerRemoving:Connect(function(plr) infoCache[plr] = nil end)

	local function getPart(info, key)
		local cache = info.parts
		if cache == nil then
			cache = {}
			info.parts = cache
		end
		local p = cache[key]
		if p ~= nil and p.Parent == info.char then return p end
		local names = PART_NAMES[key]
		for i = 1, #names do
			local found = info.char:FindFirstChild(names[i])
			if found and found:IsA("BasePart") then
				cache[key] = found
				return found
			end
		end
		return nil
	end

	local function pickPart(cam, info, ref, keep)
		local want = S.AimPart
		if PART_NAMES[want] then
			return getPart(info, want) or getPart(info, "Torso") or getPart(info, "Head")
		end
		if want == "Randomized" then -- re-rolled every 0.6-1.4 s, not every frame
			local stamp = os.clock()
			if info.rndKey == nil or info.rndUntil == nil or stamp >= info.rndUntil then
				info.rndKey = BODY_KEYS[math.random(1, #BODY_KEYS)]
				info.rndUntil = stamp + 0.6 + math.random() * 0.8
			end
			return getPart(info, info.rndKey) or getPart(info, "Torso") or getPart(info, "Head")
		end
		-- Closest: the body part nearest the crosshair on screen
		local best, bestOff = nil, nil
		for i = 1, #BODY_KEYS do
			local p = getPart(info, BODY_KEYS[i])
			if p then
				local v = cam:WorldToViewportPoint(p.Position)
				local off = (Vector2.new(v.X, v.Y) - ref).Magnitude
				if bestOff == nil or off < bestOff then best, bestOff = p, off end
			end
		end
		if keep and best and keep ~= best and keep.Parent == info.char then -- no flip-flopping
			local kv = cam:WorldToViewportPoint(keep.Position)
			if (Vector2.new(kv.X, kv.Y) - ref).Magnitude <= bestOff + 12 then return keep end
		end
		return best
	end

	-- relaxed = sticky lock: no FOV circle and no distance limit
	local function evaluate(cam, plr, info, ref, myPos, camPos, lead, relaxed)
		if classify(plr, info.char, info.hum) ~= "ok" then return nil end
		local d = (info.root.Position - myPos).Magnitude
		if not relaxed and (d < S.MinDist or d > S.MaxDist) then return nil end
		local part = pickPart(cam, info, ref, target and target.plr == plr and target.part or nil)
		if not part then return nil end
		local point = part.Position + leadVector(info, lead, cam)
		local v = cam:WorldToViewportPoint(point)
		local useMouse = S.AimMethod == "Mouse" and moveRel ~= nil
		if v.Z <= 0 and not (relaxed and not useMouse) then return nil end
		local screen = Vector2.new(v.X, v.Y)
		local off = (screen - ref).Magnitude
		if not relaxed and off > S.FovPx then return nil end
		if S.VisibleCheck and not visible(camPos, point, info.char) then return nil end
		return { plr = plr, info = info, part = part, point = point, screen = screen, off = off, dist = d,
			health = info.hum.Health }
	end

	local function score(t) -- lower is better
		local by = S.TargetBy
		if by == "Distance" then return t.dist end
		if by == "Health" then return t.health end
		return t.off
	end

	local function smoothShare(on, amount, dt) -- share of the remaining gap closed this frame
		local sm = on and (amount * 0.045) or 0
		return 1 - sm ^ (dt * 60)
	end

	local function applyAim(cam, t, ref, dt)
		local ax = smoothShare(S.SmoothXOn, S.SmoothX, dt)
		local ay = smoothShare(S.SmoothYOn, S.SmoothY, dt)
		if S.AimMethod == "Mouse" and moveRel ~= nil then
			local dx, dy = t.screen.X - ref.X, t.screen.Y - ref.Y
			if math.sqrt(dx * dx + dy * dy) < 2 then
				resX, resY = 0, 0
				return
			end
			local sx, sy = dx * math.min(ax, 0.4), dy * math.min(ay, 0.4)
			local len = math.sqrt(sx * sx + sy * sy)
			if len > 80 then sx, sy = sx * 80 / len, sy * 80 / len end
			resX += sx
			resY += sy
			local mx = resX >= 0 and math.floor(resX) or math.ceil(resX)
			local my = resY >= 0 and math.floor(resY) or math.ceil(resY)
			resX, resY = resX - mx, resY - my
			if mx ~= 0 or my ~= 0 then pcall(moveRel, mx, my) end
		else
			local cf = cam.CFrame
			local want = t.point - cf.Position
			if want.Magnitude < 0.001 then return end
			local wl, cl = want.Unit, cf.LookVector
			local cy, cp = math.atan2(-cl.X, -cl.Z), math.asin(math.clamp(cl.Y, -1, 1))
			local wy, wp = math.atan2(-wl.X, -wl.Z), math.asin(math.clamp(wl.Y, -1, 1))
			local dyaw = (wy - cy + math.pi) % (2 * math.pi) - math.pi
			local yaw = cy + dyaw * ax
			local pitch = math.clamp(cp + (wp - cp) * ay, -1.5, 1.5)
			cam.CFrame = CFrame.new(cf.Position) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
		end
	end

	---------------------------------------------------------------- keybind mode
	-- The menu's checkbox owns the keybind and does not expose its mode, so the mode is read from the
	-- key chip's label ("Mouse 2  Hold"). Hold: aim only while the key is down. Toggle / Always: aim while on.
	local chip, mode = nil, "Hold"
	local function currentMode()
		if chip and chip.Parent then
			local m = chip.Text:match("(%a+)$")
			if m == "Hold" or m == "Toggle" or m == "Always" then mode = m end
		end
		return mode
	end
	-- Hold: while the key is down. Toggle: while the key flag is on (checkmark must be on). Always: while checked.
	local function aimOn()
		local m = aimBind and aimBind.mode or currentMode()
		if m == "Hold" then return held end
		if aimBind and m == "Toggle" then return aimKeyOn end
		return true
	end

	---------------------------------------------------------------- main step
	local function resetLock()
		target, lockPlr = nil, nil
		resX, resY = 0, 0
	end

	local function step(dt)
		if not running then return end
		-- nothing happens while the menu is on screen
		armed = S.Enabled and uiHidden() and aimOn()
		if not armed then
			if target ~= nil or lockPlr ~= nil then resetLock() end
			return
		end
		local cam = workspace.CurrentCamera
		if not cam then return end
		if S.RequireTool then
			local char = player.Character
			if not (char and char:FindFirstChildOfClass("Tool")) then
				resetLock()
				return
			end
		end
		table.clear(clsCache)
		local ref, myPos, camPos, lead = refPoint(cam), originPos(cam), cam.CFrame.Position, S.LeadMs / 1000

		local best, locked = nil, false
		if S.Sticky and lockPlr then
			local info = lockPlr.Parent and getInfo(lockPlr)
			if info and classify(lockPlr, info.char, info.hum) == "ok" then
				locked = true
				best = evaluate(cam, lockPlr, info, ref, myPos, camPos, lead, true)
			else
				lockPlr = nil
			end
		elseif not S.Sticky then
			lockPlr = nil
		end

		if not locked then
			local bestScore = nil
			local all = Players:GetPlayers()
			for i = 1, #all do
				local plr = all[i]
				local info = plr ~= player and getInfo(plr)
				if info then
					local t = evaluate(cam, plr, info, ref, myPos, camPos, lead)
					if t then
						local sc = score(t)
						if bestScore == nil or sc < bestScore then best, bestScore = t, sc end
					end
				end
			end
			-- do not hop between two similar targets
			if best and target and target.plr ~= best.plr and target.plr.Parent then
				local curInfo = getInfo(target.plr)
				local cur = curInfo and evaluate(cam, target.plr, curInfo, ref, myPos, camPos, lead)
				if cur and score(best) > score(cur) * 0.75 then best = cur end
			end
			if S.Sticky and best then lockPlr = best.plr end
		end

		target = best
		if best then applyAim(cam, best, ref, dt) else resX, resY = 0, 0 end
	end

	local STEP_NAME = string.format("FrostAimStep_%d_%d", math.floor(os.clock() * 1000), math.random(1, 1000000))
	pcall(function() RunService:UnbindFromRenderStep(STEP_NAME) end)
	-- right after the game's camera script, so this is the last word on the camera
	RunService:BindToRenderStep(STEP_NAME, Enum.RenderPriority.Camera.Value + 1, step)

	---------------------------------------------------------------- FOV circle (own ScreenGui)
	local fovGui = Instance.new("ScreenGui")
	fovGui.Name = "FrostAimFov"
	fovGui.ResetOnSpawn = false
	fovGui.IgnoreGuiInset = true
	fovGui.DisplayOrder = 1000
	fovGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local gethuiFn = optional("gethui")
	local okH, hui = false, nil
	if gethuiFn then okH, hui = pcall(gethuiFn) end
	fovGui.Parent = (okH and typeof(hui) == "Instance") and hui or player:WaitForChild("PlayerGui")

	local fov = mk("Frame", {
		Name = "AimFov", AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1,
		Size = UDim2.fromOffset(0, 0), Visible = false, Active = false, ZIndex = 60,
	}, fovGui)
	mk("UICorner", { CornerRadius = UDim.new(1, 0) }, fov)
	local fovLine = mk("UIStroke", { Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, fov)

	conns[#conns + 1] = RunService.Heartbeat:Connect(function()
		if not running then return end
		local cam = workspace.CurrentCamera
		if not (S.ShowFov and S.Enabled and uiHidden() and cam) then
			fov.Visible = false
			return
		end
		local ref = refPoint(cam)
		fov.Size = UDim2.fromOffset(S.FovPx * 2, S.FovPx * 2)
		fov.Position = UDim2.fromOffset(ref.X, ref.Y)
		fovLine.Color = S.FovColor
		fovLine.Transparency = S.FovTransparency / 100
		fov.BackgroundColor3 = S.FovFillColor
		fov.BackgroundTransparency = 1 - S.FovFill / 100 -- 0 = no fill, 100 = solid
		fov.Visible = true
	end)

	---------------------------------------------------------------- unload
	-- the menu has no unload hook for panel files: clean up when its ScreenGui is destroyed
	local function cleanup()
		if not running then return end
		running = false
		S.Enabled, held, armed = false, false, false
		resetLock()
		pcall(function() RunService:UnbindFromRenderStep(STEP_NAME) end)
		for i = 1, #conns do pcall(function() conns[i]:Disconnect() end) end
		table.clear(conns)
		pcall(function() fovGui:Destroy() end)
		if env and env.FROST_AIM_UNLOAD == cleanup then env.FROST_AIM_UNLOAD = nil end
	end
	if env then env.FROST_AIM_UNLOAD = cleanup end

	---------------------------------------------------------------- UI
	local function set(key)
		return function(v) S[key] = v end
	end

	local main = ui.panel(page, 1, "Aim Assist") -- the existing empty left panel: the ONE background
	menuGui = main:FindFirstAncestorOfClass("ScreenGui")
	mainFrame = main:FindFirstAncestor("Main") or (menuGui and menuGui:FindFirstChild("Main"))
	if not mainFrame then
		warn("[Frost aim] menu window frame not found: gear pop-outs and hide-gating need it. Aim disabled.")
		cleanup()
		return
	end
	conns[#conns + 1] = menuGui.Destroying:Connect(cleanup)
	local mainScale = mainFrame:FindFirstChildOfClass("UIScale") or { Scale = 1 }

	-- colors and font are sampled from the menu itself, so theme / font switching keeps working on everything here
	local title = main:FindFirstChildOfClass("TextLabel")
	local mainStroke = mainFrame:FindFirstChildOfClass("UIStroke")
	local Pal = {
		Sidebar = main.BackgroundColor3,
		Background = mainFrame.BackgroundColor3,
		Stroke = mainStroke and mainStroke.Color or Color3.fromRGB(56, 65, 80),
		Muted = title and title.TextColor3 or Color3.fromRGB(139, 149, 165),
		Font = title and title.Font or Enum.Font.Gotham,
	}
	Pal.Text, Pal.SurfaceHi, Pal.Accent = Pal.Muted, Pal.Stroke, Pal.Muted -- replaced from real controls below
	local baseOrder = 0
	if title then
		baseOrder = title.LayoutOrder
		title.Visible = false -- no "Main" / "Aim Assist" caption; the sections carry the titles
	end

	local clickSnd = SoundService:FindFirstChild("FrostClick")
	local function click()
		if clickSnd then SoundService:PlayLocalSound(clickSnd) end
	end

	-------- pop-outs: a dimmed layer over the window with a card that grows out of its gear
	local POP_W, POP_MAXH = 236, 440
	local openPop = nil
	local pops = {}

	local function newPop(titleText)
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
				TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(0, 0),
				Size = UDim2.new(1, 0, 1, 0),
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
		local function fit() -- height follows the content, capped (then it scrolls)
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
			if pop.gear then
				pop.gear.open = true
				pop.gear.refresh()
			end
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
			if pop.gear then
				pop.gear.open = false
				pop.gear.refresh()
			end
		end
		function pop.toggle(anchor)
			click()
			if pop.isOpen then pop.close() else pop.open(anchor) end
		end
		catcher.MouseButton1Click:Connect(pop.close)
		catcher.MouseButton2Click:Connect(pop.close)

		pop.content = content
		pops[#pops + 1] = pop
		return pop
	end

	conns[#conns + 1] = mainFrame:GetPropertyChangedSignal("Visible"):Connect(function()
		if not mainFrame.Visible and openPop then openPop.close() end
	end)

	-------- pop-out contents (built once; the menu's own controls, so config save/load covers them)
	local aimPop = newPop("Aim Options")
	ui.checkbox(aimPop.content, "Require Tool", false, set("RequireTool"))
	ui.dropdown(aimPop.content, "Aim Method", { "Camera", "Mouse" }, "Camera", set("AimMethod"))
	ui.dropdown(aimPop.content, "Target By", { "Closest to Cursor", "Distance", "Health" }, "Closest to Cursor",
		set("TargetBy"))
	ui.dropdown(aimPop.content, "Crosshair", { "Auto", "Cursor", "Center" }, "Auto", set("CrosshairMode"))
	ui.dropdown(aimPop.content, "Aim Part",
		{ "Head", "Torso", "Right Arm", "Left Arm", "Right Leg", "Left Leg", "Closest", "Randomized" }, "Head",
		set("AimPart"))

	local fovPop = newPop("FOV Options")
	ui.slider(fovPop.content, "Radius", 10, 800, S.FovPx, set("FovPx"))
	ui.colorPicker(fovPop.content, "Outline Color", S.FovColor, set("FovColor"))
	ui.slider(fovPop.content, "Outline Transparency", 0, 100, S.FovTransparency, set("FovTransparency"))
	ui.colorPicker(fovPop.content, "Fill Color", S.FovFillColor, set("FovFillColor"))
	ui.slider(fovPop.content, "Fill", 0, 100, S.FovFill, set("FovFill"))

	local healthPop = newPop("Health Check")
	ui.slider(healthPop.content, "Min Health", 0, 100, S.MinHealth, set("MinHealth"))

	local predPop = newPop("Prediction")
	ui.checkbox(predPop.content, "Prediction X-Axis", false, set("PredXOn"))
	ui.slider(predPop.content, "X Amount", 1, 20, S.PredX, set("PredX"))
	ui.checkbox(predPop.content, "Prediction Y-Axis", false, set("PredYOn"))
	ui.slider(predPop.content, "Y Amount", 1, 20, S.PredY, set("PredY"))

	local smoothPop = newPop("Smoothness")
	ui.checkbox(smoothPop.content, "Smoothness X-Axis", false, set("SmoothXOn"))
	ui.slider(smoothPop.content, "X Amount", 1, 20, S.SmoothX, set("SmoothX"))
	ui.checkbox(smoothPop.content, "Smoothness Y-Axis", false, set("SmoothYOn"))
	ui.slider(smoothPop.content, "Y Amount", 1, 20, S.SmoothY, set("SmoothY"))

	local distPop = newPop("Distance")
	ui.slider(distPop.content, "Min Distance", 0, 5000, S.MinDist, set("MinDist"))
	ui.slider(distPop.content, "Max Distance", 0, 5000, S.MaxDist, set("MaxDist"))

	-- Text and SurfaceHi from a dropdown the menu just made; Accent from a slider bar's gradient
	for _, d in ipairs(aimPop.content:GetDescendants()) do
		if d:IsA("TextButton") and d.BackgroundTransparency == 0 then
			local current = d:FindFirstChildWhichIsA("TextLabel")
			if current then
				Pal.Text, Pal.SurfaceHi = current.TextColor3, d.BackgroundColor3
				break
			end
		end
	end
	for _, d in ipairs(fovPop.content:GetDescendants()) do
		if d:IsA("UIGradient") then
			local points = d.Color.Keypoints
			Pal.Accent = points[#points].Value
			break
		end
	end
	for _, p in ipairs(pops) do p.addHeader() end

	-------- the gear: the same drawing as the menu's own Settings icon (gear outline + ring), so it matches
	local function buildGear(parent, clickable)
		local g = { hover = false, open = false, clickable = clickable }
		local btn = mk(clickable and "TextButton" or "Frame", {
			BackgroundColor3 = Pal.SurfaceHi, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(26, 24),
		}, parent)
		if clickable then
			btn.Text, btn.AutoButtonColor = "", false
		end
		mk("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
		local art = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(96, 96),
		}, btn)
		mk("UIScale", { Scale = 17 / 96 }, art) -- drawn large, scaled down, so the edges stay smooth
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
		for i = 0, 15 do -- ring
			local a, b = i / 16 * math.pi * 2, (i + 1) / 16 * math.pi * 2
			line(12 + math.cos(a) * 3, 12 + math.sin(a) * 3, 12 + math.cos(b) * 3, 12 + math.sin(b) * 3)
		end
		local points = {} -- six teeth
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
			btn.MouseEnter:Connect(function()
				g.hover = true
				g.refresh()
			end)
			btn.MouseLeave:Connect(function()
				g.hover = false
				g.refresh()
			end)
		end
		g.btn = btn
		return g
	end

	-------- layout: ONE panel, two inner columns when the page is free, one column when the right panel is used
	local body = mk("Frame", {
		BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = baseOrder + 1,
	}, main)
	local bodyLayout = mk("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 16), SortOrder = Enum.SortOrder.LayoutOrder,
	}, body)
	local function newCol(index)
		local c = mk("Frame", {
			BackgroundTransparency = 1, Size = UDim2.new(0.5, -8, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = index,
		}, body)
		mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, c)
		return c
	end
	local colA, colB = newCol(1), newCol(2)

	local function relayout(wide)
		bodyLayout.FillDirection = wide and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical
		bodyLayout.Padding = UDim.new(0, wide and 16 or 4)
		for _, c in ipairs({ colA, colB }) do
			c.Size = wide and UDim2.new(0.5, -8, 0, 0) or UDim2.new(1, 0, 0, 0)
		end
	end

	-- the tab's right panel ("Extra") is hidden while nothing has been put in it, and the aim panel takes the full
	-- width; if another file fills it later, everything goes back to two panels automatically
	local leftCol, rightCol = page.columns[1], page.columns[2]
	local function rightEmpty()
		for _, p in ipairs(rightCol:GetChildren()) do
			if p:IsA("GuiObject") then
				local n = 0
				for _, c in ipairs(p:GetChildren()) do
					if c:IsA("GuiObject") then n += 1 end
				end
				if n > 1 then return false end -- more than just its caption
			end
		end
		return true
	end
	local function layoutColumns()
		if not running then return end
		local empty = rightEmpty()
		rightCol.Visible = not empty
		leftCol.Size = empty and UDim2.new(1, 0, 0, 0) or UDim2.new(0.5, -3, 0, 0)
		relayout(empty)
	end
	layoutColumns()
	conns[#conns + 1] = rightCol.DescendantAdded:Connect(function()
		task.defer(layoutColumns)
	end)

	-------- rows
	local order = baseOrder
	local function nextRow()
		order += 1
		return order
	end

	local started = {}
	local function header(col, name) -- accent tick + small caps title; extra air above every section but the first
		local top = started[col] and 12 or 0
		started[col] = true
		local f = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 16 + top), LayoutOrder = nextRow() }, col)
		mk("TextLabel", {
			Text = string.upper(name), Font = Pal.Font, TextSize = 11, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(0, top),
			Size = UDim2.new(1, 0, 0, 16),
		}, f)
	end

	-- a menu checkbox with an optional gear to its right
	local function checkRow(col, name, default, callback, bind, pop)
		local r = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24), LayoutOrder = nextRow() }, col)
		local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, -32, 1, 0) }, r)
		h:SetAttribute("Id", page.frame.Name .. "/Aim Assist")
		ui.checkbox(h, name, default, callback, bind)
		if pop then
			local g = buildGear(r, true)
			pop.gear = g
			g.btn.MouseButton1Click:Connect(function() pop.toggle(g.btn) end)
		end
		return h
	end

	-- a row-shaped button (label + gear) that opens a pop-out
	local function gearRow(col, name, pop)
		local r = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = Pal.SurfaceHi, BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 28), LayoutOrder = nextRow(),
		}, col)
		mk("UICorner", { CornerRadius = UDim.new(0, 7) }, r)
		local label = mk("TextLabel", {
			Text = name, Font = Pal.Font, TextSize = 13, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(9, 0), Size = UDim2.new(1, -44, 1, 0),
		}, r)
		local g = buildGear(r, false)
		g.btn.Position = UDim2.new(1, -3, 0.5, 0)
		pop.gear = g
		r.MouseEnter:Connect(function()
			g.hover = true
			g.refresh()
			tw(label, { Position = UDim2.fromOffset(12, 0), TextColor3 = Pal.Text })
		end)
		r.MouseLeave:Connect(function()
			g.hover = false
			g.refresh()
			tw(label, { Position = UDim2.fromOffset(9, 0), TextColor3 = Pal.Muted })
		end)
		r.MouseButton1Click:Connect(function() pop.toggle(r) end)
	end

	header(colA, "Aim")
	local function aimOnHold(down) held = down end
	local aimHolder = checkRow(colA, "Aim Assist", false, function(on)
		S.Enabled = on
		if not on then
			aimKeyOn = false
			resetLock()
		end
	end, {
		key = Enum.UserInputType.MouseButton2, mode = "Hold",
		onHold = aimOnHold,
	}, aimPop)
	aimBind = takeOver(aimOnHold, "Aim Assist", function() return S.Enabled end,
		function() return aimKeyOn end, function(v) aimKeyOn = v end)
	for _, d in ipairs(aimHolder:GetDescendants()) do
		if d:IsA("TextButton") then
			local m = d.Text:match("(%a+)$")
			if m == "Hold" or m == "Toggle" or m == "Always" then
				chip = d
				break
			end
		end
	end
	if not chip then warn("[Frost aim] keybind chip not found; assuming Hold mode.") end

	checkRow(colA, "Sticky Aim", false, function(on)
		S.Sticky = on
		if not on then lockPlr = nil end
	end)

	header(colA, "Tuning")
	gearRow(colA, "Prediction", predPop)
	gearRow(colA, "Smoothness", smoothPop)
	gearRow(colA, "Distance", distPop)

	header(colB, "FOV")
	checkRow(colB, "Show FOV", false, set("ShowFov"), nil, fovPop)

	header(colB, "Checks")
	checkRow(colB, "Visible Check", false, set("VisibleCheck"))
	checkRow(colB, "Team Check", false, set("TeamCheck"))
	checkRow(colB, "Forcefield Check", false, set("ForceFieldCheck"))
	checkRow(colB, "Knocked Check (Zee Hood)", false, set("KnockedCheck"))
	checkRow(colB, "Health Check", false, set("HealthCheck"), nil, healthPop)

	-------- check marks: the menu draws its tick as a text glyph (off-centre, thin). Each box here gets a drawn
	-- tick instead, in the menu's Background color, that fades with the original glyph so every animation is kept
	local function drawCheck(box, tick)
		local art = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(96, 96),
		}, box)
		mk("UIScale", { Scale = 18 / 96 }, art)
		local parts = {}
		local function line(x1, y1, x2, y2)
			x1, y1, x2, y2 = x1 * 4, y1 * 4, x2 * 4, y2 * 4
			local dx, dy = x2 - x1, y2 - y1
			local f = mk("Frame", {
				BackgroundColor3 = Pal.Background, BackgroundTransparency = tick.TextTransparency,
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
				Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 13, 13),
				Rotation = math.deg(math.atan2(dy, dx)),
			}, art)
			mk("UICorner", { CornerRadius = UDim.new(1, 0) }, f)
			parts[#parts + 1] = f
		end
		line(5.5, 12.5, 10, 17)
		line(10, 17, 18.5, 7)
		tick:GetPropertyChangedSignal("TextTransparency"):Connect(function()
			for _, p in ipairs(parts) do p.BackgroundTransparency = tick.TextTransparency end
		end)
	end
	local function styleChecks(root)
		for _, d in ipairs(root:GetDescendants()) do
			if d:IsA("TextLabel") and d.Text == "\u{2713}" and not d:GetAttribute("Drawn") then
				d:SetAttribute("Drawn", true)
				d.Visible = false
				drawCheck(d.Parent, d)
			end
		end
	end
	styleChecks(body)
	for _, p in ipairs(pops) do styleChecks(p.content) end
end
