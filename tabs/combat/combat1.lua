--[[
	Frost Client - tabs/combat/combat1.lua  (left panel of the Combat tab)
	Aim assist, ported to the menu's own ui.* components so it inherits the Frost look, animations,
	theme switching, config save/load and unload handling.

	Loaded by the menu as: chunk(ui, page, panel) -> returns function(ui, page, panel)
	Dropped relative to the standalone script: mouse side-button keybinds (Frost's key capture only
	accepts keyboard keys and MouseButton1-3).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")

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

return function(ui, page, panel)
	local running = true
	local held = false -- set by the keybind's onHold
	local armed = false
	local target, lockPlr = nil, nil
	local resX, resY = 0, 0
	local conns = {}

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

	---------------------------------------------------------------- main step
	local function resetLock()
		target, lockPlr = nil, nil
		resX, resY = 0, 0
	end

	local function step(dt)
		if not running then return end
		armed = S.Enabled and (currentMode() ~= "Hold" or held)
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

	---------------------------------------------------------------- FOV circle (own ScreenGui: shows with the menu hidden)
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

	local fov = Instance.new("Frame")
	fov.Name = "AimFov"
	fov.AnchorPoint = Vector2.new(0.5, 0.5)
	fov.BackgroundTransparency = 1
	fov.BorderSizePixel = 0
	fov.Size = UDim2.fromOffset(0, 0)
	fov.Visible = false
	fov.Active = false
	fov.ZIndex = 60
	fov.Parent = fovGui
	local fovCorner = Instance.new("UICorner")
	fovCorner.CornerRadius = UDim.new(1, 0)
	fovCorner.Parent = fov
	local fovLine = Instance.new("UIStroke")
	fovLine.Thickness = 1
	fovLine.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	fovLine.Parent = fov

	conns[#conns + 1] = RunService.Heartbeat:Connect(function()
		if not running then return end
		local cam = workspace.CurrentCamera
		if not (S.ShowFov and S.Enabled and cam) then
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

	---------------------------------------------------------------- UI
	local function set(key)
		return function(v) S[key] = v end
	end
	local function section(title) -- an extra panel stacked in this tab's left column
		return ui.panel({ frame = page.frame, columns = page.columns }, 1, title)
	end

	local main = ui.panel(page, 1, "Aim Assist") -- the existing empty panel, retitled
	ui.checkbox(main, "Aim Assist", false, function(on)
		S.Enabled = on
		if not on then resetLock() end
	end, {
		key = Enum.UserInputType.MouseButton2, mode = "Hold",
		onHold = function(down) held = down end,
	})
	for _, d in ipairs(main:GetDescendants()) do
		if d:IsA("TextButton") and d.Text:match("%s(%a+)$") then
			local m = d.Text:match("(%a+)$")
			if m == "Hold" or m == "Toggle" or m == "Always" then
				chip = d
				break
			end
		end
	end
	if not chip then warn("[Frost aim] keybind chip not found; assuming Hold mode.") end

	ui.checkbox(main, "Require Tool", false, set("RequireTool"))
	ui.checkbox(main, "Sticky Target", false, function(on)
		S.Sticky = on
		if not on then lockPlr = nil end
	end)
	ui.dropdown(main, "Aim Method", { "Camera", "Mouse" }, "Camera", set("AimMethod"))
	ui.dropdown(main, "Aim Part",
		{ "Head", "Torso", "Right Arm", "Left Arm", "Right Leg", "Left Leg", "Closest", "Randomized" }, "Head",
		set("AimPart"))
	ui.dropdown(main, "Target By", { "Closest to Cursor", "Distance", "Health" }, "Closest to Cursor",
		set("TargetBy"))
	ui.dropdown(main, "Crosshair", { "Auto", "Cursor", "Center" }, "Auto", set("CrosshairMode"))

	local fovPanel = section("FOV")
	ui.checkbox(fovPanel, "Show FOV", false, set("ShowFov"))
	ui.slider(fovPanel, "Radius", 10, 800, S.FovPx, set("FovPx"))
	ui.colorPicker(fovPanel, "Outline Color", S.FovColor, set("FovColor"))
	ui.slider(fovPanel, "Outline Transparency", 0, 100, S.FovTransparency, set("FovTransparency"))
	ui.colorPicker(fovPanel, "Fill Color", S.FovFillColor, set("FovFillColor"))
	ui.slider(fovPanel, "Fill", 0, 100, S.FovFill, set("FovFill"))

	local checks = section("Checks")
	ui.checkbox(checks, "Visible Check", false, set("VisibleCheck"))
	ui.checkbox(checks, "Team Check", false, set("TeamCheck"))
	ui.checkbox(checks, "Forcefield Check", false, set("ForceFieldCheck"))
	ui.checkbox(checks, "Knocked Check (Zee Hood)", false, set("KnockedCheck"))
	ui.checkbox(checks, "Health Check", false, set("HealthCheck"))
	ui.slider(checks, "Min Health", 0, 100, S.MinHealth, set("MinHealth"))

	local tuning = section("Tuning")
	ui.checkbox(tuning, "Prediction X-Axis", false, set("PredXOn"))
	ui.slider(tuning, "Prediction X Amount", 1, 20, S.PredX, set("PredX"))
	ui.checkbox(tuning, "Prediction Y-Axis", false, set("PredYOn"))
	ui.slider(tuning, "Prediction Y Amount", 1, 20, S.PredY, set("PredY"))
	ui.checkbox(tuning, "Smoothness X-Axis", false, set("SmoothXOn"))
	ui.slider(tuning, "Smoothness X Amount", 1, 20, S.SmoothX, set("SmoothX"))
	ui.checkbox(tuning, "Smoothness Y-Axis", false, set("SmoothYOn"))
	ui.slider(tuning, "Smoothness Y Amount", 1, 20, S.SmoothY, set("SmoothY"))
	ui.slider(tuning, "Min Distance", 0, 5000, S.MinDist, set("MinDist"))
	ui.slider(tuning, "Max Distance", 0, 5000, S.MaxDist, set("MaxDist"))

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
	local menuGui = main:FindFirstAncestorOfClass("ScreenGui")
	if menuGui then
		conns[#conns + 1] = menuGui.Destroying:Connect(cleanup)
	else
		warn("[Frost aim] menu ScreenGui not found: the aim loop will not stop on Unload UI.")
	end
end
