--[[
	Frost Client - tabs/visuals/visuals1.lua   (LEFT column of the Visuals tab)
	Player ESP: 2D / corner box, fill, health bar + text, armor bar, name, distance, weapon, flags, chams.

	Rules this file follows:
	  * Nothing is drawn while the Frost UI is open. It only shows while the UI is hidden (see V.UiHidden).
	  * Status override: players marked "Friendly" in the Player List are drawn calm blue, "Target" calm red.
	    The override replaces every ESP color of that player (box, fill, bars, text, chams).
	  * Turning "ESP Enabled" off (or unloading the menu, which switches every checkbox off) destroys every
	    instance this file made.

	Shared state (getgenv().FROST_VIS) is also read by visuals2.lua:
	  Colors, Filter, MaxDistance, StatusOverride, UiHidden(), Status(plr), StatusColor(plr, fallback), Passes(plr)
]]

-- Values below were NOT measured from any specific game. Change them per game.
local CFG = {
	ArmorNames = { "Armor", "Shield" },          -- attribute or NumberValue/IntValue names on Humanoid or Character
	ArmorMaxNames = { "MaxArmor", "MaxShield" },
	ArmorMaxFallback = 100,                      -- used when a current armor value exists but no max does
	StaticTop = 2.9,                             -- studs above HumanoidRootPart for "Static" box size (R6/R15 average)
	StaticBottom = 3.2,                          -- studs below HumanoidRootPart
	PartRefresh = 0.5,                           -- seconds between rebuilding the part list used by "Dynamic" boxes
}

return function(ui, page, panel)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local Workspace = game:GetService("Workspace")
	local player = Players.LocalPlayer
	local genv = getgenv()
	local rgb = Color3.fromRGB
	local BLACK, WHITE = Color3.new(0, 0, 0), Color3.new(1, 1, 1)
	local RED, GREEN = rgb(252, 71, 77), rgb(131, 245, 78)

	---------------------------------------------------------------- shared state (identical block in visuals2.lua)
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
		-- exact when the menu publishes the flag (see patch notes); otherwise falls back to the Main window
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

	if type(V.ESP) == "table" and type(V.ESP.Stop) == "function" then pcall(V.ESP.Stop) end -- replace an older copy

	---------------------------------------------------------------- settings
	local S = {
		Enabled = false, LocalPlayer = false, MaxDistance = 2000,
		Box = true, BoxType = "2D", BoxSize = "Dynamic", IncludeAccessories = false,
		BoxFill = true, FillT = 0.75, BoxColor = rgb(216, 126, 157), FillColor = rgb(216, 126, 157),
		HealthBar = true, HealthText = true, HealthSide = "Left", ArmorBar = false,
		Name = true, UseDisplay = true, Distance = true, Weapon = true, Flags = false,
		Font = "Code", TextSize = 13, TextCase = "lowercase", TextColor = WHITE,
		Chams = false, ChamsDepth = "AlwaysOnTop", ChamsFillT = 0.5, ChamsOutlineT = 0,
		ChamsFill = rgb(216, 126, 157), ChamsOutline = BLACK,
	}
	V.MaxDistance = S.MaxDistance

	---------------------------------------------------------------- helpers
	local SIGNS = {
		Vector3.new(1, 1, 1), Vector3.new(-1, 1, 1), Vector3.new(1, -1, 1), Vector3.new(-1, -1, 1),
		Vector3.new(1, 1, -1), Vector3.new(-1, 1, -1), Vector3.new(1, -1, -1), Vector3.new(-1, -1, -1),
	}

	local function new(class, props, parent)
		local o = Instance.new(class)
		for k, v in pairs(props) do o[k] = v end
		o.Parent = parent
		return o
	end

	local function rect(f, x, y, w, h)
		f.Position = UDim2.fromOffset(x, y)
		f.Size = UDim2.fromOffset(w, h)
	end

	local function cased(str)
		if S.TextCase == "lowercase" then return str:lower() end
		if S.TextCase == "UPPERCASE" then return str:upper() end
		return str
	end

	local function readNumber(inst, names)
		for _, n in ipairs(names) do
			local a = inst:GetAttribute(n)
			if type(a) == "number" then return a end
			local c = inst:FindFirstChild(n)
			if c and (c:IsA("NumberValue") or c:IsA("IntValue")) then return c.Value end
		end
		return nil
	end

	-- nil = this game exposes no armor value under the configured names (not the same as 0)
	local function readArmor(char, hum)
		local cur = readNumber(hum, CFG.ArmorNames) or readNumber(char, CFG.ArmorNames)
		if not cur then return nil end
		local max = readNumber(hum, CFG.ArmorMaxNames) or readNumber(char, CFG.ArmorMaxNames) or CFG.ArmorMaxFallback
		if max <= 0 then return nil end
		return math.clamp(cur / max, 0, 1)
	end

	---------------------------------------------------------------- engine
	local entries, conns = {}, {}
	local holder, running, warned = nil, false, false

	local function makeHolder()
		local g = Instance.new("ScreenGui")
		g.Name = "FrostVisuals"
		g.ResetOnSpawn = false
		g.IgnoreGuiInset = true
		g.DisplayOrder = 10000
		g.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		local okH, hui = pcall(function() return gethui() end)
		g.Parent = (okH and typeof(hui) == "Instance") and hui or player:WaitForChild("PlayerGui")
		return g
	end

	local function newLabel(parent)
		return new("TextLabel", {
			BackgroundTransparency = 1, Text = "", Visible = false, AutomaticSize = Enum.AutomaticSize.XY,
			Size = UDim2.fromOffset(0, 0), TextStrokeTransparency = 0, TextStrokeColor3 = BLACK,
			Font = Enum.Font[S.Font], TextSize = S.TextSize, TextColor3 = S.TextColor,
		}, parent)
	end

	local function newRect(parent)
		return new("Frame", { BackgroundColor3 = WHITE, BorderSizePixel = 0, Visible = false }, parent)
	end

	local function newOutline(parent)
		local f = new("Frame", { BackgroundTransparency = 1, BorderSizePixel = 0, Visible = false }, parent)
		local s = new("UIStroke", { Thickness = 1, Color = BLACK, LineJoinMode = Enum.LineJoinMode.Miter }, f)
		return f, s
	end

	local function restyle()
		for _, e in pairs(entries) do
			for _, l in ipairs(e.labels) do
				l.Font = Enum.Font[S.Font]
				l.TextSize = S.TextSize
			end
			e.hpText.TextSize = math.max(9, S.TextSize - 2)
		end
	end

	local function newEntry(plr)
		local e = { plr = plr, visible = false, nextParts = 0 }
		e.root = new("Frame", { Name = plr.Name, BackgroundTransparency = 1, BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1), Visible = false }, holder)
		local r = e.root
		e.fill = newRect(r)
		e.boxOuter = newOutline(r)
		e.boxMain, e.boxMainStroke = newOutline(r)
		e.boxMainStroke.Color = S.BoxColor
		e.boxInner = newOutline(r)
		e.corners = {}
		for i = 1, 8 do
			local f = newRect(r)
			new("UIStroke", { Thickness = 1, Color = BLACK, LineJoinMode = Enum.LineJoinMode.Miter }, f)
			e.corners[i] = f
		end
		e.hpBack, e.hpFill = newRect(r), newRect(r)
		e.hpBack.BackgroundColor3 = BLACK
		e.arBack, e.arFill = newRect(r), newRect(r)
		e.arBack.BackgroundColor3 = BLACK
		e.nameL, e.botL, e.flagL, e.hpText = newLabel(r), newLabel(r), newLabel(r), newLabel(r)
		e.labels = { e.nameL, e.botL, e.flagL }
		e.hpText.TextSize = math.max(9, S.TextSize - 2)
		e.botL.TextYAlignment = Enum.TextYAlignment.Top
		e.flagL.TextXAlignment = Enum.TextXAlignment.Left
		return e
	end

	local function destroyEntry(e)
		if e.root then e.root:Destroy() end
		if e.hl then e.hl:Destroy() end
	end

	local function hideEntry(e)
		if not e.visible then return end
		e.visible = false
		e.root.Visible = false
		if e.hl then e.hl.Enabled = false end
	end

	local function bindCharacter(e, char)
		e.char, e.hrp, e.hum, e.parts, e.nextParts = char, nil, nil, nil, 0
		if e.hl then e.hl.Adornee = char end
	end

	local function refreshParts(e)
		local list = {}
		local src = S.IncludeAccessories and e.char:GetDescendants() or e.char:GetChildren()
		for _, inst in ipairs(src) do
			if inst:IsA("BasePart") and inst ~= e.hrp and inst.Transparency < 1 then list[#list + 1] = inst end
		end
		e.parts = list
		e.partsAcc = S.IncludeAccessories
		e.nextParts = os.clock() + CFG.PartRefresh
	end

	-- screen rectangle (x, y, w, h) of a player, or nil when it cannot be projected
	local function computeBox(e, cam, rootPos)
		local rp = cam:WorldToViewportPoint(rootPos)
		if rp.Z <= 0 then return nil end
		if S.BoxSize == "Dynamic" then
			if not e.parts or e.partsAcc ~= S.IncludeAccessories or os.clock() >= e.nextParts then refreshParts(e) end
			local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
			local count = 0
			for _, part in ipairs(e.parts) do
				if part.Parent then
					local cf, half = part.CFrame, part.Size * 0.5
					for i = 1, 8 do
						local p = cam:WorldToViewportPoint(cf * (SIGNS[i] * half))
						if p.Z > 0 then
							count = count + 1
							if p.X < minX then minX = p.X end
							if p.Y < minY then minY = p.Y end
							if p.X > maxX then maxX = p.X end
							if p.Y > maxY then maxY = p.Y end
						end
					end
				end
			end
			if count > 0 then
				local w, h = maxX - minX, maxY - minY
				if w < 2 or h < 2 then return nil end
				return math.floor(minX + 0.5), math.floor(minY + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
			end
		end
		local top = cam:WorldToViewportPoint(rootPos + Vector3.new(0, CFG.StaticTop, 0))
		local bot = cam:WorldToViewportPoint(rootPos - Vector3.new(0, CFG.StaticBottom, 0))
		if top.Z <= 0 or bot.Z <= 0 then return nil end
		local h = math.abs(bot.Y - top.Y)
		local w = h * 0.55
		if w < 2 or h < 2 then return nil end
		return math.floor(rp.X - w / 2 + 0.5), math.floor(math.min(top.Y, bot.Y) + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
	end

	local function layoutCorners(c, x, y, w, h, color)
		local lw = math.floor(math.clamp(w * 0.25, 4, 40))
		local lh = math.floor(math.clamp(h * 0.25, 4, 40))
		rect(c[1], x, y, lw, 1);               rect(c[2], x, y, 1, lh)
		rect(c[3], x + w - lw, y, lw, 1);      rect(c[4], x + w - 1, y, 1, lh)
		rect(c[5], x, y + h - 1, lw, 1);       rect(c[6], x, y + h - lh, 1, lh)
		rect(c[7], x + w - lw, y + h - 1, lw, 1); rect(c[8], x + w - 1, y + h - lh, 1, lh)
		for i = 1, 8 do
			c[i].BackgroundColor3 = color
			c[i].Visible = true
		end
	end

	local function updateEntry(e, cam, camPos, vp)
		local plr = e.plr
		local char = plr.Character
		if char ~= e.char then bindCharacter(e, char) end
		if not char then return hideEntry(e) end
		if plr == player and not S.LocalPlayer then return hideEntry(e) end
		if not V.Passes(plr) then return hideEntry(e) end
		if not (e.hrp and e.hrp.Parent == char) then e.hrp = char:FindFirstChild("HumanoidRootPart") end
		if not (e.hum and e.hum.Parent == char) then e.hum = char:FindFirstChildOfClass("Humanoid") end
		local hrp, hum = e.hrp, e.hum
		if not hrp or not hum or hum.Health <= 0 then return hideEntry(e) end

		local rootPos = hrp.Position
		local dist = (camPos - rootPos).Magnitude
		if S.MaxDistance > 0 and dist > S.MaxDistance then return hideEntry(e) end
		local x, y, w, h = computeBox(e, cam, rootPos)
		if not x then return hideEntry(e) end
		if x + w < 0 or y + h < 0 or x > vp.X or y > vp.Y then return hideEntry(e) end

		e.visible = true
		e.root.Visible = true
		local override = V.StatusColor(plr, nil) -- nil unless Friendly / Target (and override is on)

		-- box + fill
		local boxColor = override or S.BoxColor
		local twoD = S.Box and S.BoxType == "2D"
		e.boxOuter.Visible, e.boxMain.Visible, e.boxInner.Visible = twoD, twoD, twoD
		if twoD then
			rect(e.boxOuter, x - 1, y - 1, w + 2, h + 2)
			rect(e.boxMain, x, y, w, h)
			rect(e.boxInner, x + 1, y + 1, math.max(w - 2, 1), math.max(h - 2, 1))
			e.boxMainStroke.Color = boxColor
		end
		if S.Box and S.BoxType == "Corner" then
			layoutCorners(e.corners, x, y, w, h, boxColor)
		else
			for i = 1, 8 do e.corners[i].Visible = false end
		end
		e.fill.Visible = S.BoxFill
		if S.BoxFill then
			rect(e.fill, x, y, w, h)
			e.fill.BackgroundColor3 = override or S.FillColor
			e.fill.BackgroundTransparency = S.FillT
		end

		-- health bar + text
		local rightBar = S.HealthSide == "Right"
		local textColor = override or S.TextColor
		local hpRatio = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
		local showHpText = false
		e.hpBack.Visible, e.hpFill.Visible = S.HealthBar, S.HealthBar
		if S.HealthBar then
			local bx = rightBar and (x + w + 3) or (x - 6)
			local fh = math.floor(h * hpRatio + 0.5)
			rect(e.hpBack, bx, y - 1, 4, h + 2)
			rect(e.hpFill, bx + 1, y + h - fh, 2, fh)
			e.hpFill.BackgroundColor3 = override or RED:Lerp(GREEN, hpRatio)
			if S.HealthText and hum.Health < hum.MaxHealth then
				showHpText = true
				local t = e.hpText
				t.Text = tostring(math.floor(hum.Health))
				t.AnchorPoint = Vector2.new(rightBar and 0 or 1, 0.5)
				t.Position = UDim2.fromOffset(rightBar and (bx + 7) or (bx - 2), y + h - fh)
				t.TextColor3 = textColor
			end
		end
		e.hpText.Visible = showHpText

		-- armor bar (bottom)
		local bottomY = y + h + 3
		local armor = S.ArmorBar and readArmor(char, hum) or nil
		e.arBack.Visible, e.arFill.Visible = armor ~= nil, armor ~= nil
		if armor then
			rect(e.arBack, x - 1, y + h + 3, w + 2, 4)
			rect(e.arFill, x, y + h + 4, math.floor(w * armor + 0.5), 2)
			e.arFill.BackgroundColor3 = override or rgb(52, 131, 235)
			bottomY = y + h + 9
		end

		-- name
		e.nameL.Visible = S.Name
		if S.Name then
			local n = S.UseDisplay and plr.DisplayName or plr.Name
			e.nameL.Text = cased(n)
			e.nameL.AnchorPoint = Vector2.new(0.5, 1)
			e.nameL.Position = UDim2.fromOffset(x + w / 2, y - 3)
			e.nameL.TextColor3 = textColor
		end

		-- bottom lines: distance, weapon
		local lines = {}
		if S.Distance then lines[#lines + 1] = tostring(math.floor(dist)) .. "st" end
		if S.Weapon then
			local tool = char:FindFirstChildOfClass("Tool")
			lines[#lines + 1] = tool and tool.Name or "none"
		end
		e.botL.Visible = #lines > 0
		if #lines > 0 then
			e.botL.Text = cased(table.concat(lines, "\n"))
			e.botL.AnchorPoint = Vector2.new(0.5, 0)
			e.botL.Position = UDim2.fromOffset(x + w / 2, bottomY)
			e.botL.TextColor3 = textColor
		end

		-- flags (right)
		local flags = {}
		if S.Flags then
			local st = V.Status(plr)
			if st then flags[#flags + 1] = st:lower() end
			if hum.MoveDirection.Magnitude > 0 then flags[#flags + 1] = "moving" end
			if hum.FloorMaterial == Enum.Material.Air then flags[#flags + 1] = "airborne" end
			if hum.Sit then flags[#flags + 1] = "sitting" end
		end
		e.flagL.Visible = #flags > 0
		if #flags > 0 then
			e.flagL.Text = cased(table.concat(flags, "\n"))
			e.flagL.AnchorPoint = Vector2.new(0, 0)
			local off = 4
			if S.HealthBar and rightBar then off = showHpText and 28 or 10 end
			e.flagL.Position = UDim2.fromOffset(x + w + off, y)
			e.flagL.TextColor3 = textColor
		end

		-- chams (Roblox draws at most 31 Highlights at once)
		if S.Chams then
			if not e.hl then
				e.hl = new("Highlight", { Adornee = char }, holder)
			end
			local hl = e.hl
			hl.Enabled = true
			hl.DepthMode = Enum.HighlightDepthMode[S.ChamsDepth]
			hl.FillColor = override or S.ChamsFill
			hl.FillTransparency = S.ChamsFillT
			hl.OutlineColor = override or S.ChamsOutline
			hl.OutlineTransparency = S.ChamsOutlineT
		elseif e.hl then
			e.hl.Enabled = false
		end
	end

	local function step()
		local cam = Workspace.CurrentCamera
		if not cam then return end
		if not (S.Enabled and V.UiHidden()) then
			if holder.Enabled then
				holder.Enabled = false
				for _, e in pairs(entries) do hideEntry(e) end
			end
			return
		end
		holder.Enabled = true
		local camPos, vp = cam.CFrame.Position, cam.ViewportSize
		for _, e in pairs(entries) do
			local ok, err = pcall(updateEntry, e, cam, camPos, vp)
			if not ok then
				hideEntry(e)
				if not warned then
					warned = true
					warn("Frost ESP: " .. tostring(err))
				end
			end
		end
	end

	local function addEntry(plr)
		if entries[plr] then return end
		entries[plr] = newEntry(plr)
	end
	local function removeEntry(plr)
		local e = entries[plr]
		if not e then return end
		entries[plr] = nil
		destroyEntry(e)
	end

	local function start()
		if running then return end
		running = true
		holder = makeHolder()
		for _, plr in ipairs(Players:GetPlayers()) do addEntry(plr) end
		conns[#conns + 1] = Players.PlayerAdded:Connect(addEntry)
		conns[#conns + 1] = Players.PlayerRemoving:Connect(removeEntry)
		conns[#conns + 1] = RunService.RenderStepped:Connect(step)
	end

	local function stop()
		running = false
		for _, c in ipairs(conns) do c:Disconnect() end
		table.clear(conns)
		for plr, e in pairs(entries) do destroyEntry(e) end
		table.clear(entries)
		if holder then
			holder:Destroy()
			holder = nil
		end
	end

	V.ESP = { Settings = S, Start = start, Stop = stop }

	---------------------------------------------------------------- UI
	local function newPanel(side, title)
		-- a copy of `page` makes ui.panel build a fresh panel instead of returning the pre-made one
		return ui.panel({ frame = page.frame, columns = page.columns }, side, title)
	end

	do
		local p = ui.panel(page, 1, "Player ESP")
		ui.checkbox(p, "ESP Enabled", false, function(on)
			S.Enabled = on
			if on then start() else stop() end
		end)
		ui.checkbox(p, "Include Local Player", false, function(on) S.LocalPlayer = on end)
		ui.checkbox(p, "Status Color Override", true, function(on) V.StatusOverride = on end)
		ui.dropdown(p, "Player Filter", { "All", "Marked only", "Targets only", "Hide Friendly" }, "All", function(v)
			V.Filter = v
		end)
		ui.slider(p, "Max Distance (0 = off)", 0, 5000, S.MaxDistance, function(v)
			S.MaxDistance = v
			V.MaxDistance = v
		end)
	end

	do
		local p = newPanel(1, "Boxes")
		ui.checkbox(p, "Box", true, function(on) S.Box = on end)
		ui.dropdown(p, "Box Type", { "2D", "Corner" }, "2D", function(v) S.BoxType = v end)
		ui.dropdown(p, "Box Size", { "Dynamic", "Static" }, "Dynamic", function(v) S.BoxSize = v end)
		ui.checkbox(p, "Include Accessories", false, function(on) S.IncludeAccessories = on end)
		ui.checkbox(p, "Box Fill", true, function(on) S.BoxFill = on end)
		ui.slider(p, "Fill Transparency", 0, 100, 75, function(v) S.FillT = v / 100 end)
		ui.colorPicker(p, "Box Color", S.BoxColor, function(c) S.BoxColor = c end)
		ui.colorPicker(p, "Fill Color", S.FillColor, function(c) S.FillColor = c end)
	end

	do
		local p = newPanel(1, "Bars")
		ui.checkbox(p, "Health Bar", true, function(on) S.HealthBar = on end)
		ui.checkbox(p, "Health Text", true, function(on) S.HealthText = on end)
		ui.dropdown(p, "Health Bar Side", { "Left", "Right" }, "Left", function(v) S.HealthSide = v end)
		ui.checkbox(p, "Armor Bar (game specific)", false, function(on) S.ArmorBar = on end)
	end

	do
		local p = newPanel(1, "Text")
		ui.checkbox(p, "Name", true, function(on) S.Name = on end)
		ui.checkbox(p, "Use Display Name", true, function(on) S.UseDisplay = on end)
		ui.checkbox(p, "Distance", true, function(on) S.Distance = on end)
		ui.checkbox(p, "Weapon", true, function(on) S.Weapon = on end)
		ui.checkbox(p, "Flags", false, function(on) S.Flags = on end)
		ui.dropdown(p, "ESP Font", { "Code", "RobotoMono", "Gotham", "GothamMedium", "SourceSans", "Ubuntu", "Nunito", "Jura", "Arcade" },
			"Code", function(v)
				S.Font = v
				restyle()
			end)
		ui.dropdown(p, "Text Case", { "lowercase", "UPPERCASE", "Normal" }, "lowercase", function(v) S.TextCase = v end)
		ui.slider(p, "Text Size", 9, 20, S.TextSize, function(v)
			S.TextSize = v
			restyle()
		end)
		ui.colorPicker(p, "Text Color", S.TextColor, function(c) S.TextColor = c end)
	end

	do
		local p = newPanel(1, "Chams")
		ui.checkbox(p, "Chams", false, function(on) S.Chams = on end)
		ui.dropdown(p, "Chams Depth", { "AlwaysOnTop", "Occluded" }, "AlwaysOnTop", function(v) S.ChamsDepth = v end)
		ui.slider(p, "Chams Fill Transparency", 0, 100, 50, function(v) S.ChamsFillT = v / 100 end)
		ui.slider(p, "Chams Outline Transparency", 0, 100, 0, function(v) S.ChamsOutlineT = v / 100 end)
		ui.colorPicker(p, "Chams Fill Color", S.ChamsFill, function(c) S.ChamsFill = c end)
		ui.colorPicker(p, "Chams Outline Color", S.ChamsOutline, function(c) S.ChamsOutline = c end)
	end
end
