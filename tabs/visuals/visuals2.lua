--[[
	Frost Client - tabs/visuals/visuals2.lua   (RIGHT column of the Visuals tab)
	Extras drawn with the executor Drawing library: tracers, skeleton, head dot, off-screen arrows, crosshair,
	plus a field-of-view override.

	Same rules as visuals1.lua:
	  * Nothing shows while the Frost UI is open (the FOV override is also released while the UI is open).
	  * Friendly players are calm blue and Target players calm red, overriding every color set here.
	  * Filter, max distance and the override switch come from the Player ESP panel (getgenv().FROST_VIS).
	  * Switching every feature off (or unloading the menu) disconnects the loop, removes every Drawing object
	    and restores the original FOV.
	Requires Drawing. Without it the player features and the crosshair are skipped (FOV still works) and a
	warning is printed once.
]]

return function(ui, page, panel)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local Workspace = game:GetService("Workspace")
	local UIS = game:GetService("UserInputService")
	local player = Players.LocalPlayer
	local genv = getgenv()
	local rgb = Color3.fromRGB
	local WHITE = Color3.new(1, 1, 1)

	---------------------------------------------------------------- shared state (identical block in visuals1.lua)
	local V = genv.FROST_VIS
	if type(V) ~= "table" then
		V = {}
		genv.FROST_VIS = V
	end
	V.Colors = { Target = rgb(212, 112, 118), Friendly = rgb(118, 156, 214) } -- calm red, calm blue
	V.Filter = V.Filter or "All"
	V.MaxDistance = V.MaxDistance or 0
	if V.StatusOverride == nil then V.StatusOverride = true end

	local guiRef
	function V.UiHidden()
		local flag = genv.FROST_UI_VISIBLE
		if type(flag) == "boolean" then return not flag end
		if not (guiRef and guiRef.Parent) then
			local pg = player:FindFirstChildOfClass("PlayerGui")
			guiRef = pg and pg:FindFirstChild("FrostClient") or nil
		end
		local main = guiRef and guiRef:FindFirstChild("Main")
		if not main then return true end
		return not main.Visible
	end
	function V.Status(plr)
		local t = genv.FROST_PLAYER_STATUS
		local st = type(t) == "table" and t[plr.UserId] or nil
		if st == "Target" or st == "Friendly" then return st end
		return nil
	end
	function V.StatusColor(plr, fallback)
		if V.StatusOverride == false then return fallback end
		local st = V.Status(plr)
		if st then return V.Colors[st] end
		return fallback
	end
	function V.Passes(plr)
		local f, st = V.Filter, V.Status(plr)
		if f == "Marked only" then return st ~= nil end
		if f == "Targets only" then return st == "Target" end
		if f == "Hide Friendly" then return st ~= "Friendly" end
		return true
	end

	if type(V.Extras) == "table" and type(V.Extras.Stop) == "function" then pcall(V.Extras.Stop) end

	---------------------------------------------------------------- settings
	local S = {
		Tracers = false, TracerOrigin = "Bottom", TracerTarget = "Root", TracerThickness = 1, TracerColor = rgb(216, 126, 157),
		Skeleton = false, SkeletonThickness = 1, SkeletonColor = WHITE,
		HeadDot = false, HeadDotColor = rgb(216, 126, 157),
		Arrows = false, ArrowRadius = 35, ArrowSize = 14, ArrowColor = rgb(216, 126, 157),
		Crosshair = false, CrosshairSize = 8, CrosshairGap = 4, CrosshairThickness = 1, CrosshairColor = WHITE,
		FOVOn = false, FOV = 90,
	}

	local R15_BONES = {
		{ "Head", "UpperTorso" }, { "UpperTorso", "LowerTorso" },
		{ "UpperTorso", "LeftUpperArm" }, { "LeftUpperArm", "LeftLowerArm" }, { "LeftLowerArm", "LeftHand" },
		{ "UpperTorso", "RightUpperArm" }, { "RightUpperArm", "RightLowerArm" }, { "RightLowerArm", "RightHand" },
		{ "LowerTorso", "LeftUpperLeg" }, { "LeftUpperLeg", "LeftLowerLeg" }, { "LeftLowerLeg", "LeftFoot" },
		{ "LowerTorso", "RightUpperLeg" }, { "RightUpperLeg", "RightLowerLeg" }, { "RightLowerLeg", "RightFoot" },
	}
	local R6_BONES = {
		{ "Head", "Torso" }, { "Torso", "Left Arm" }, { "Torso", "Right Arm" }, { "Torso", "Left Leg" }, { "Torso", "Right Leg" },
	}

	---------------------------------------------------------------- Drawing helpers
	local okD, drawNew = pcall(function() return Drawing.new end)
	local hasDrawing = okD and type(drawNew) == "function"
	local warned = false

	local function newDraw(kind, props)
		if not hasDrawing then return nil end
		local ok, obj = pcall(drawNew, kind)
		if not ok or not obj then return nil end
		for k, v in pairs(props) do obj[k] = v end
		return obj
	end
	local function removeDraw(o)
		if not o then return end
		if not pcall(o.Remove, o) then pcall(o.Destroy, o) end
	end

	local pool, cross = {}, {}
	local conn, fovOrig

	local function hideDraw(d)
		if d.tracer then d.tracer.Visible = false end
		if d.dot then d.dot.Visible = false end
		if d.arrow then d.arrow.Visible = false end
		for _, l in ipairs(d.bones) do l.Visible = false end
	end

	local function destroyDraw(d)
		removeDraw(d.tracer)
		removeDraw(d.dot)
		removeDraw(d.arrow)
		for _, l in ipairs(d.bones) do removeDraw(l) end
	end

	local function buildJoints(char, hum)
		local defs = hum.RigType == Enum.HumanoidRigType.R15 and R15_BONES or R6_BONES
		local joints = {}
		for _, pair in ipairs(defs) do
			local a, b = char:FindFirstChild(pair[1]), char:FindFirstChild(pair[2])
			if a and b and a:IsA("BasePart") and b:IsA("BasePart") then joints[#joints + 1] = { a, b } end
		end
		return joints
	end

	local function tracerOrigin(vp)
		local o = S.TracerOrigin
		if o == "Center" then return Vector2.new(vp.X / 2, vp.Y / 2) end
		if o == "Top" then return Vector2.new(vp.X / 2, 0) end
		if o == "Mouse" then return UIS:GetMouseLocation() end
		return Vector2.new(vp.X / 2, vp.Y)
	end

	local function updatePlayer(plr, d, cam, vp, center, origin)
		local char = plr.Character
		if char ~= d.char then
			d.char, d.hrp, d.hum, d.head, d.joints, d.jointsAt = char, nil, nil, nil, nil, 0
		end
		if not char or not V.Passes(plr) then return hideDraw(d) end
		if not (d.hrp and d.hrp.Parent == char) then d.hrp = char:FindFirstChild("HumanoidRootPart") end
		if not (d.hum and d.hum.Parent == char) then d.hum = char:FindFirstChildOfClass("Humanoid") end
		if not (d.head and d.head.Parent == char) then d.head = char:FindFirstChild("Head") end
		local hrp, hum = d.hrp, d.hum
		if not hrp or not hum or hum.Health <= 0 then return hideDraw(d) end
		local maxD = V.MaxDistance or 0
		if maxD > 0 and (cam.CFrame.Position - hrp.Position).Magnitude > maxD then return hideDraw(d) end

		local target = (S.TracerTarget == "Head" and d.head) or hrp
		local v = cam:WorldToViewportPoint(target.Position)
		local onScreen = v.Z > 0 and v.X >= 0 and v.X <= vp.X and v.Y >= 0 and v.Y <= vp.Y

		-- tracer
		if S.Tracers and v.Z > 0 then
			if not d.tracer then d.tracer = newDraw("Line", { Transparency = 1 }) end
			local l = d.tracer
			if l then
				l.From, l.To = origin, Vector2.new(v.X, v.Y)
				l.Thickness = S.TracerThickness
				l.Color = V.StatusColor(plr, S.TracerColor)
				l.Visible = true
			end
		elseif d.tracer then
			d.tracer.Visible = false
		end

		-- off-screen arrow
		if S.Arrows and not onScreen then
			if not d.arrow then d.arrow = newDraw("Triangle", { Filled = true, Thickness = 1, Transparency = 1 }) end
			local t = d.arrow
			if t then
				local rel = cam.CFrame:PointToObjectSpace(hrp.Position)
				local dir = Vector2.new(rel.X, -rel.Y)
				if dir.Magnitude < 1e-3 then dir = Vector2.new(0, 1) end
				dir = dir.Unit
				local pos = center + dir * (math.min(vp.X, vp.Y) * S.ArrowRadius / 100)
				local perp = Vector2.new(-dir.Y, dir.X)
				local s = S.ArrowSize
				t.PointA = pos + dir * s
				t.PointB = pos - dir * s * 0.5 + perp * s * 0.6
				t.PointC = pos - dir * s * 0.5 - perp * s * 0.6
				t.Color = V.StatusColor(plr, S.ArrowColor)
				t.Visible = true
			end
		elseif d.arrow then
			d.arrow.Visible = false
		end

		-- head dot
		local dotShown = false
		if S.HeadDot and d.head then
			local hv = cam:WorldToViewportPoint(d.head.Position)
			if hv.Z > 0 then
				if not d.dot then d.dot = newDraw("Circle", { NumSides = 24, Thickness = 1, Filled = false, Transparency = 1 }) end
				local c = d.dot
				if c then
					local ppu = vp.Y / (2 * hv.Z * math.tan(math.rad(cam.FieldOfView) / 2))
					c.Position = Vector2.new(hv.X, hv.Y)
					c.Radius = math.clamp(d.head.Size.Y * 0.5 * ppu, 2, 60)
					c.Color = V.StatusColor(plr, S.HeadDotColor)
					c.Visible = true
					dotShown = true
				end
			end
		end
		if not dotShown and d.dot then d.dot.Visible = false end

		-- skeleton
		local used = 0
		if S.Skeleton then
			local now = os.clock()
			if not d.joints or now - d.jointsAt > 1 then
				d.joints = buildJoints(char, hum)
				d.jointsAt = now
			end
			local color = V.StatusColor(plr, S.SkeletonColor)
			for _, j in ipairs(d.joints) do
				local a, b = j[1], j[2]
				if a.Parent and b.Parent then
					local pa, pb = cam:WorldToViewportPoint(a.Position), cam:WorldToViewportPoint(b.Position)
					if pa.Z > 0 and pb.Z > 0 then
						used = used + 1
						local l = d.bones[used]
						if not l then
							l = newDraw("Line", { Transparency = 1 })
							d.bones[used] = l
						end
						if l then
							l.From, l.To = Vector2.new(pa.X, pa.Y), Vector2.new(pb.X, pb.Y)
							l.Thickness = S.SkeletonThickness
							l.Color = color
							l.Visible = true
						end
					end
				end
			end
		end
		for i = used + 1, #d.bones do d.bones[i].Visible = false end
	end

	local function updateCrosshair(vp, show)
		if not show then
			for _, l in ipairs(cross) do l.Visible = false end
			return
		end
		if #cross == 0 then
			for i = 1, 4 do
				local l = newDraw("Line", { Transparency = 1 })
				if l then cross[#cross + 1] = l end
			end
		end
		if #cross < 4 then return end
		local cx, cy, g, s = vp.X / 2, vp.Y / 2, S.CrosshairGap, S.CrosshairSize
		local ends = {
			{ cx - g - s, cy, cx - g, cy }, { cx + g, cy, cx + g + s, cy },
			{ cx, cy - g - s, cx, cy - g }, { cx, cy + g, cx, cy + g + s },
		}
		for i = 1, 4 do
			local l, e = cross[i], ends[i]
			l.From, l.To = Vector2.new(e[1], e[2]), Vector2.new(e[3], e[4])
			l.Thickness = S.CrosshairThickness
			l.Color = S.CrosshairColor
			l.Visible = true
		end
	end

	local function anyOn()
		return S.Tracers or S.Skeleton or S.HeadDot or S.Arrows or S.Crosshair or S.FOVOn
	end

	local function shutdown()
		if conn then
			conn:Disconnect()
			conn = nil
		end
		for plr, d in pairs(pool) do destroyDraw(d) end
		table.clear(pool)
		for _, l in ipairs(cross) do removeDraw(l) end
		table.clear(cross)
		local cam = Workspace.CurrentCamera
		if fovOrig and cam then cam.FieldOfView = fovOrig end
		fovOrig = nil
	end

	local function step()
		local cam = Workspace.CurrentCamera
		if not cam then return end
		local active = V.UiHidden()

		-- FOV override: held only while the UI is hidden, original restored otherwise
		if S.FOVOn and active then
			if not fovOrig then fovOrig = cam.FieldOfView end
			if cam.FieldOfView ~= S.FOV then cam.FieldOfView = S.FOV end
		elseif fovOrig then
			cam.FieldOfView = fovOrig
			fovOrig = nil
		end

		if not hasDrawing then
			if not warned and (S.Tracers or S.Skeleton or S.HeadDot or S.Arrows or S.Crosshair) then
				warned = true
				warn("Frost Visuals: Drawing is not available in this executor, overlay extras are disabled")
			end
			return
		end

		local vp = cam.ViewportSize
		local center = Vector2.new(vp.X / 2, vp.Y / 2)
		updateCrosshair(vp, active and S.Crosshair)

		local wantPlayers = active and (S.Tracers or S.Skeleton or S.HeadDot or S.Arrows)
		local origin = wantPlayers and tracerOrigin(vp) or center
		for plr, d in pairs(pool) do
			if not plr.Parent then
				destroyDraw(d)
				pool[plr] = nil
			elseif not wantPlayers then
				hideDraw(d)
			end
		end
		if not wantPlayers then return end

		for _, plr in ipairs(Players:GetPlayers()) do
			if plr ~= player then
				local d = pool[plr]
				if not d then
					d = { bones = {}, jointsAt = 0 }
					pool[plr] = d
				end
				local ok, err = pcall(updatePlayer, plr, d, cam, vp, center, origin)
				if not ok then
					hideDraw(d)
					if not warned then
						warned = true
						warn("Frost Visuals: " .. tostring(err))
					end
				end
			end
		end
	end

	local function refresh()
		if anyOn() then
			if not conn then conn = RunService.RenderStepped:Connect(step) end
		elseif conn then
			shutdown()
		end
	end

	V.Extras = { Settings = S, Stop = shutdown }

	---------------------------------------------------------------- UI
	local function newPanel(side, title)
		return ui.panel({ frame = page.frame, columns = page.columns }, side, title)
	end
	local function toggle(p, name, key, extra)
		ui.checkbox(p, name, S[key], function(on)
			S[key] = on
			if extra then extra(on) end
			refresh()
		end)
	end

	do
		local p = ui.panel(page, 2, "Tracers")
		toggle(p, "Tracers", "Tracers")
		ui.dropdown(p, "Tracer Origin", { "Bottom", "Center", "Top", "Mouse" }, "Bottom", function(v) S.TracerOrigin = v end)
		ui.dropdown(p, "Tracer Target", { "Root", "Head" }, "Root", function(v) S.TracerTarget = v end)
		ui.slider(p, "Tracer Thickness", 1, 4, 1, function(v) S.TracerThickness = v end)
		ui.colorPicker(p, "Tracer Color", S.TracerColor, function(c) S.TracerColor = c end)
	end

	do
		local p = newPanel(2, "Skeleton and Head")
		toggle(p, "Skeleton", "Skeleton")
		ui.slider(p, "Skeleton Thickness", 1, 4, 1, function(v) S.SkeletonThickness = v end)
		ui.colorPicker(p, "Skeleton Color", S.SkeletonColor, function(c) S.SkeletonColor = c end)
		toggle(p, "Head Dot", "HeadDot")
		ui.colorPicker(p, "Head Dot Color", S.HeadDotColor, function(c) S.HeadDotColor = c end)
	end

	do
		local p = newPanel(2, "Off-screen Arrows")
		toggle(p, "Arrows", "Arrows")
		ui.slider(p, "Arrow Radius", 10, 48, S.ArrowRadius, function(v) S.ArrowRadius = v end)
		ui.slider(p, "Arrow Size", 8, 30, S.ArrowSize, function(v) S.ArrowSize = v end)
		ui.colorPicker(p, "Arrow Color", S.ArrowColor, function(c) S.ArrowColor = c end)
	end

	do
		local p = newPanel(2, "Screen")
		toggle(p, "Crosshair", "Crosshair")
		ui.slider(p, "Crosshair Size", 2, 30, S.CrosshairSize, function(v) S.CrosshairSize = v end)
		ui.slider(p, "Crosshair Gap", 0, 20, S.CrosshairGap, function(v) S.CrosshairGap = v end)
		ui.slider(p, "Crosshair Thickness", 1, 4, 1, function(v) S.CrosshairThickness = v end)
		ui.colorPicker(p, "Crosshair Color", S.CrosshairColor, function(c) S.CrosshairColor = c end)
		toggle(p, "Custom FOV", "FOVOn")
		ui.slider(p, "Field of View", 30, 120, S.FOV, function(v) S.FOV = v end)
	end
end
