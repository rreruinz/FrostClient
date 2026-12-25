--[[
	Frost Client - tabs/misc/misc1.lua  (Misc tab, left panel: Movement)
]]

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local player = Players.LocalPlayer

-- Panel builder (combat1 look: section headers, checkbox rows with keybind chip, gear pop-out per feature).
-- B.feature{ id, name, key?, mode?, press?, free?, opts?, toggle?, hb?, st?, rs?, changed? }
--   opts: {"slider",label,min,max,default[,divisor]} {"drop",label,options,default} {"check",label,default}
--         {"color",label,Color3} {"button",label,fn}; value lands in f.v[lowercase label without spaces]
--   hb/st/rs(f, dt, char, hum, hrp) run every frame while the feature is active; f.s is scratch, wiped on switch-off/respawn
--
-- Checkmark / mode behaviour (features that have a key):
--   checkmark off            : nothing runs, the key does nothing
--   checkmark on + Toggle    : key switches the module on/off, starts off (default)
--   checkmark on + Hold      : runs only while the key is held
--   checkmark on + Always    : runs whenever the checkmark is on, the key does nothing
-- Features without a key simply run while the checkmark is on.
local LIB = (function()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")

local player = Players.LocalPlayer
local okEnv, env = pcall(getgenv)
if not okEnv or type(env) ~= "table" then env = nil end

local POP_W, POP_MAXH = 236, 440
local MODE_WORD = { Hold = true, Toggle = true, Always = true }
local openPop -- the one pop-out that may be open; shared by the Movement and Extras panels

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

local function click()
	local snd = SoundService:FindFirstChild("FrostClick")
	if snd then SoundService:PlayLocalSound(snd) end
end

-- char, hum, hrp while alive; only char (maybe nil) while dead or loading
local function getChar()
	local c = player.Character
	local h = c and c:FindFirstChildOfClass("Humanoid")
	local r = c and c:FindFirstChild("HumanoidRootPart")
	if h and r and h.Health > 0 then return c, h, r end
	return c
end

-- the menu's own Settings gear (ring + six teeth), drawn large and scaled down so the edges stay smooth
local function gearArt(color)
	local art = mk("Frame", {
		BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(96, 96),
	})
	mk("UIScale", { Scale = 17 / 96 }, art)
	local function line(x1, y1, x2, y2)
		x1, y1, x2, y2 = x1 * 4, y1 * 4, x2 * 4, y2 * 4
		local dx, dy = x2 - x1, y2 - y1
		local f = mk("Frame", {
			BackgroundColor3 = color, AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
			Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 9, 9), Rotation = math.deg(math.atan2(dy, dx)),
		}, art)
		mk("UICorner", { CornerRadius = UDim.new(1, 0) }, f)
	end
	for i = 0, 15 do
		local a, b = i / 16 * math.pi * 2, (i + 1) / 16 * math.pi * 2
		line(12 + math.cos(a) * 3, 12 + math.sin(a) * 3, 12 + math.cos(b) * 3, 12 + math.sin(b) * 3)
	end
	local pts = {}
	for i = 0, 5 do
		for _, p in ipairs({ { -19, 7.6 }, { -12, 10.5 }, { 12, 10.5 }, { 19, 7.6 } }) do
			local a = math.rad(i * 60 - 90 + p[1])
			pts[#pts + 1] = { 12 + math.cos(a) * p[2], 12 + math.sin(a) * p[2] }
		end
	end
	for i, p in ipairs(pts) do
		local n = pts[i % #pts + 1]
		line(p[1], p[2], n[1], n[2])
	end
	return art
end

local M
M = function(ui, page, side, caption)
	local panel = ui.panel(page, side, caption) -- the existing empty background panel of this side
	local menuGui = panel:FindFirstAncestorOfClass("ScreenGui")
	local mainFrame = panel:FindFirstAncestor("Main") or (menuGui and menuGui:FindFirstChild("Main"))
	if not mainFrame then
		warn("[Frost misc] menu window frame not found: pop-outs need it. Panel disabled.")
		return nil
	end
	local mainScale = mainFrame:FindFirstChildOfClass("UIScale") or { Scale = 1 }
	local mainStroke = mainFrame:FindFirstChildOfClass("UIStroke")
	local strokeColor = mainStroke and mainStroke.Color or Color3.fromRGB(56, 65, 80)
	local title = panel:FindFirstChildOfClass("TextLabel")
	local font = title and title.Font or Enum.Font.Gotham
	local baseOrder = 0
	if title then
		baseOrder = title.LayoutOrder
		title.Visible = false -- the section headers carry the titles
	end

	local B = { F = {}, mk = mk, char = getChar, ray = RaycastParams.new() }
	B.ray.FilterType = Enum.RaycastFilterType.Exclude
	B.ray.IgnoreWater = true
	local order, pops, conns, cleanups = {}, {}, {}, {}
	local running, rows = true, 0
	local function nextRow()
		rows = rows + 1
		return rows
	end

	-- colors are read from the menu itself (live, so theme switching keeps working)
	local grad, knob
	local function muted()
		return title and title.TextColor3 or Color3.fromRGB(139, 149, 165)
	end
	local function sample() -- a real slider carries Accent (gradient end) and Text (knob)
		if grad then return end
		for _, p in ipairs(pops) do
			for _, d in ipairs(p.content:GetDescendants()) do
				if d:IsA("UIGradient") then
					grad = d
					for _, c in ipairs(d.Parent.Parent:GetChildren()) do
						if c:IsA("Frame") and c.ZIndex == 2 then knob = c end
					end
					return
				end
			end
		end
	end
	local function accent()
		sample()
		if grad then
			local k = grad.Color.Keypoints
			return k[#k].Value
		end
		return muted()
	end
	local function bright()
		sample()
		return knob and knob.BackgroundColor3 or muted()
	end
	function B.pal()
		sample()
		local track = grad and grad.Parent.Parent
		return {
			Font = font, Muted = muted(), Text = bright(), Accent = accent(), Panel = panel.BackgroundColor3,
			Background = mainFrame.BackgroundColor3, Stroke = strokeColor,
			SurfaceHi = track and track.BackgroundColor3 or strokeColor,
		}
	end

	---------------------------------------------------------------- helpers for features
	function B.conn(signal, fn)
		conns[#conns + 1] = signal:Connect(function(...)
			if running then fn(...) end
		end)
	end
	function B.onClean(fn) cleanups[#cleanups + 1] = fn end
	function B.alive() return running end
	function B.own(f, inst) -- destroyed when the feature switches off / respawns
		f.own[#f.own + 1] = inst
		return inst
	end
	function B.friendly(p) -- set in the Player List: never touched
		local st = env and env.FROST_PLAYER_STATUS
		return type(st) == "table" and st[p.UserId] == "Friendly"
	end
	function B.effects(char) -- Zee Hood BodyEffects (on the character or in workspace.Players)
		local be = char:FindFirstChild("BodyEffects")
		if be == nil then
			local folder = workspace:FindFirstChild("Players")
			local model = folder and folder:FindFirstChild(char.Name)
			be = model and model:FindFirstChild("BodyEffects")
		end
		return be
	end
	function B.knocked(char)
		local be = B.effects(char)
		local ko = be and be:FindFirstChild("K.O")
		return (ko and ko:IsA("BoolValue") and ko.Value) or false
	end

	---------------------------------------------------------------- pop-outs (a dimmed layer over the window)
	local function newPop(titleText)
		local pop = { isOpen = false }
		local catcher = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = Color3.fromRGB(10, 13, 18), BackgroundTransparency = 1,
			Size = UDim2.fromScale(1, 1), ZIndex = 30, Visible = false, Active = true,
		}, mainFrame)
		mk("UICorner", { CornerRadius = UDim.new(0, 10) }, catcher)
		local card = mk("Frame", {
			BackgroundColor3 = panel.BackgroundColor3, AnchorPoint = Vector2.new(1, 0), ClipsDescendants = true, Active = true,
			Size = UDim2.fromOffset(POP_W, 60),
		}, catcher)
		mk("UICorner", { CornerRadius = UDim.new(0, 10) }, card)
		mk("UIStroke", { Color = strokeColor }, card)
		local popScale = mk("UIScale", { Scale = 1 }, card)
		local scroll = mk("ScrollingFrame", {
			BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y,
			ScrollBarThickness = 2, ScrollBarImageColor3 = strokeColor,
		}, card)
		local content = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y }, scroll)
		content:SetAttribute("Id", page.frame.Name .. "/" .. titleText) -- config ids of the controls inside
		local layout = mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, content)
		mk("UIPadding", {
			PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12),
		}, content)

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
			if not pop.headed then -- built on first open, when the colors can be read from a real slider
				pop.headed = true
				local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 20), LayoutOrder = 0 }, content)
				mk("TextLabel", {
					Text = titleText, Font = font, TextSize = 14, TextColor3 = bright(), BackgroundTransparency = 1,
					TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.fromScale(1, 1),
				}, h)
			end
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
	B.conn(mainFrame:GetPropertyChangedSignal("Visible"), function()
		if not mainFrame.Visible and openPop then openPop.close() end
	end)

	local gearTpl = gearArt(muted()) -- built once, cloned into every row
	local function addGear(row, pop)
		local g = { hover = false, open = false }
		local btn = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(26, 24),
		}, row)
		local art = gearTpl:Clone()
		art.Parent = btn
		local parts = {}
		for _, c in ipairs(art:GetChildren()) do
			if c:IsA("Frame") then parts[#parts + 1] = c end
		end
		function g.refresh()
			local lit = g.hover or g.open
			for _, p in ipairs(parts) do tw(p, { BackgroundColor3 = lit and accent() or muted() }, 0.18) end
			tw(art, { Rotation = g.open and 60 or (g.hover and 30 or 0) }, 0.35, Enum.EasingStyle.Back)
		end
		btn.MouseEnter:Connect(function()
			g.hover = true
			g.refresh()
		end)
		btn.MouseLeave:Connect(function()
			g.hover = false
			g.refresh()
		end)
		btn.MouseButton1Click:Connect(function() pop.toggle(btn) end)
		pop.gear = g
	end

	-- the menu draws its tick as a text glyph (off-centre, thin): give each box a drawn tick that fades with it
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
				BackgroundColor3 = mainFrame.BackgroundColor3, BackgroundTransparency = tick.TextTransparency,
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
				Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 13, 13), Rotation = math.deg(math.atan2(dy, dx)),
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

	---------------------------------------------------------------- panel body
	local body = mk("Frame", {
		BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = baseOrder + 1,
	}, panel)
	mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, body)

	function B.section(name) -- small caps title; extra air above every section but the first
		local top = rows > 0 and 12 or 0
		local f = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 16 + top), LayoutOrder = nextRow() }, body)
		mk("TextLabel", {
			Text = string.upper(name), Font = font, TextSize = 11, TextColor3 = muted(), BackgroundTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(0, top), Size = UDim2.new(1, 0, 0, 16),
		}, f)
	end
	function B.button(name, fn)
		local b = ui.button(body, name, fn)
		b.LayoutOrder = nextRow() -- the menu numbers its own rows globally, which would push this to the end
		return b
	end
	function B.holder() -- an empty row for content some other file builds
		return mk("Frame", {
			BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = nextRow(),
		}, body)
	end

	-- The menu's checkbox owns the bind table; it is found through the upvalues of ui.checkbox (same trick as rage2.lua).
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

	---------------------------------------------------------------- engine
	local function warnOnce(f, err)
		if not f.warned then
			f.warned = true
			warn(("[Frost misc] %s: %s"):format(f.def.name, tostring(err)))
		end
	end
	local function reset(f)
		for _, i in ipairs(f.own) do pcall(i.Destroy, i) end
		f.own, f.s = {}, {}
	end

	-- the mode lives in the chip label ("Z  Toggle"); the menu does not expose it any other way
	local function syncMode(f)
		if f.bind then
			f.mode = f.bind.mode
		elseif f.chip and f.chip.Parent then
			local m = f.chip.Text:match("(%a+)$")
			if MODE_WORD[m] then f.mode = m end
		end
	end

	-- checkmark off          -> never runs (key does nothing)
	-- checkmark on, no key   -> runs while checked
	-- checkmark on + Toggle  -> key flips f.toggled (starts off); runs while flipped on
	-- checkmark on + Hold    -> runs while the key is held
	-- checkmark on + Always  -> runs whenever checked; the key does nothing
	local function isActive(f)
		if not f.on then return false end
		if not f.def.key then return true end
		syncMode(f)
		if f.mode == "Always" then return true end
		if f.mode == "Hold" then return f.held end
		return f.toggled
	end

	local lastChar
	local function run(kind, dt)
		if not running then return end
		local char, hum, hrp = getChar()
		if kind == "hb" then
			if char ~= lastChar then
				lastChar = char
				for _, f in ipairs(order) do
					if not f.def.free then reset(f) end
				end
			end
			for _, f in ipairs(order) do
				local a = isActive(f)
				if a ~= f.active then
					f.active = a
					if f.def.toggle then
						local ok, e = pcall(f.def.toggle, f, a, hum, hrp, char)
						if not ok then warnOnce(f, e) end
					end
					if not a then reset(f) end
				end
			end
		end
		for _, f in ipairs(order) do
			local fn = f.active and f.def[kind]
			if fn and (hum or f.def.free) then
				local ok, e = pcall(fn, f, dt, char, hum, hrp)
				if not ok then warnOnce(f, e) end
			end
		end
	end
	conns[#conns + 1] = RunService.Heartbeat:Connect(function(dt) run("hb", dt) end)
	conns[#conns + 1] = RunService.Stepped:Connect(function(_, dt) run("st", dt) end)
	conns[#conns + 1] = RunService.RenderStepped:Connect(function(dt) run("rs", dt) end)

	---------------------------------------------------------------- features
	local function option(content, f, o)
		local kind, label = o[1], o[2]
		local key = o.key or (label:lower():gsub("%W", ""))
		local function set(v)
			f.v[key] = v
			if f.def.changed then
				local ok, e = pcall(f.def.changed, f, key, v)
				if not ok then warnOnce(f, e) end
			end
		end
		if kind == "slider" then
			local div = o[6] or 1
			f.v[key] = o[5] / div
			ui.slider(content, label, o[3], o[4], o[5], function(x) set(x / div) end)
		elseif kind == "drop" then
			f.v[key] = o[4]
			ui.dropdown(content, label, o[3], o[4], set)
		elseif kind == "check" then
			f.v[key] = o[3]
			ui.checkbox(content, label, o[3], set)
		elseif kind == "color" then
			f.v[key] = o[3]
			ui.colorPicker(content, label, o[3], set)
		elseif kind == "button" then
			ui.button(content, label, function() o[3](f) end)
		end
	end

	function B.feature(d)
		local f = { def = d, on = false, held = false, toggled = false, active = false, mode = "Toggle", v = {}, s = {}, own = {} }
		B.F[d.id] = f
		order[#order + 1] = f

		local pop
		if d.opts then
			pop = newPop(d.name)
			for _, o in ipairs(d.opts) do option(pop.content, f, o) end
			styleChecks(pop.content)
		end

		local row = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24), LayoutOrder = nextRow() }, body)
		local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, pop and -32 or 0, 1, 0) }, row)
		h:SetAttribute("Id", page.frame.Name .. "/" .. d.name)
		local bind, onHold
		local function fire() -- one-shot features (Dash, Click TP)
			local ok, e = pcall(d.press, f, getChar())
			if not ok then warnOnce(f, e) end
		end
		if d.key then
			onHold = function(down)
				f.held = f.on and down
				if down and d.press and f.on and f.mode == "Hold" then fire() end
			end
			bind = { key = d.key, mode = d.mode or "Toggle", onHold = onHold }
		end
		ui.checkbox(h, d.name, false, function(on)
			f.on = on
			if not on then f.toggled, f.held = false, false end -- so Toggle always starts off
		end, bind)
		-- Menu checkbox bind semantics (the key never touches the checkmark):
		--   checkmark off -> nothing runs;  on + Toggle -> the key flips a separate flag;  on + Hold -> while held;
		--   on + Always -> runs while checked. The Keybinds panel lists only modules that are really working.
		local mb = bind and findBind(onHold)
		if bind and not mb then
			warn("[Frost misc] could not reach the menu's bind table for " .. d.name .. ": set its key mode to Hold or Always")
		elseif mb then
			f.bind = mb
			mb.flip = function()
				if not f.on then return end
				if d.press then
					if mb.mode == "Toggle" then fire() end
				elseif mb.mode == "Toggle" then
					f.toggled = not f.toggled
				end
			end
			mb.enabled = function()
				if mb.mode == "Toggle" then return f.on and not d.press and f.toggled end
				if mb.mode == "Hold" then return f.on end -- lets the menu register the held key; the panel also needs held
				return false
			end
			local menuSetMode = mb.setMode
			mb.setMode = function(mode)
				f.toggled = false
				if menuSetMode then menuSetMode(mode) end
			end
		end
		for _, c in ipairs(h:GetDescendants()) do
			if c:IsA("TextButton") and MODE_WORD[c.Text:match("(%a+)$")] then
				f.chip = c
				break
			end
		end
		styleChecks(h)
		if pop then addGear(row, pop) end
		return f
	end

	---------------------------------------------------------------- unload (the menu has no hook for panel files)
	local function cleanup()
		if not running then return end
		local char, hum, hrp = getChar()
		for _, f in ipairs(order) do
			f.on = false
			if f.active then
				f.active = false
				if f.def.toggle then pcall(f.def.toggle, f, false, hum, hrp, char) end
			end
			reset(f)
		end
		running = false
		for _, fn in ipairs(cleanups) do pcall(fn) end
		for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
		table.clear(conns)
	end
	B.unload = cleanup
	if menuGui then conns[#conns + 1] = menuGui.Destroying:Connect(cleanup) end

	return B
end

return M
end)()

local function typing() return UIS:GetFocusedTextBox() ~= nil end
local function flat(v) return Vector3.new(v.X, 0, v.Z) end

return function(ui, page)
	local B = LIB(ui, page, 1, "Movement")
	if not B then return end
	local F = B.F
	local KC = Enum.KeyCode

	B.section("Movement")

	B.feature{ id = "walk", name = "Walk Speed", key = KC.Z,
		opts = { { "slider", "Speed", 16, 250, 50 }, { "drop", "Type", { "Velocity", "Position", "Slippery" }, "Velocity" },
			{ "slider", "Slide", 1, 10, 4 } },
		st = function(f, dt, _, hum, hrp)
			if F.fly.active then return end
			local dir, speed = flat(hum.MoveDirection), f.v.speed
			local vel = hrp.AssemblyLinearVelocity
			if f.v.type == "Position" then
				if dir.Magnitude > 0 then hrp.CFrame += dir * (speed * dt) end
				return
			end
			local want = dir * speed
			if f.v.type == "Slippery" then
				f.s.vel = (f.s.vel or Vector3.zero):Lerp(want, math.clamp(dt * (11 - f.v.slide) * 1.5, 0, 1))
				want = f.s.vel
			elseif dir.Magnitude == 0 then
				return
			end
			f.s.vel = want
			hrp.AssemblyLinearVelocity = Vector3.new(want.X, vel.Y, want.Z)
		end,
		hb = function(f, _, _, _, hrp) -- physics may overwrite the velocity between Stepped and Heartbeat
			if f.s.vel and f.v.type ~= "Position" and not F.fly.active then
				local vel = hrp.AssemblyLinearVelocity
				hrp.AssemblyLinearVelocity = Vector3.new(f.s.vel.X, vel.Y, f.s.vel.Z)
			end
		end }

	B.feature{ id = "jump", name = "Jump Power",
		opts = { { "slider", "Power", 20, 500, 100 } },
		toggle = function(f, on, hum)
			if on and hum then f.orig = { hum.UseJumpPower, hum.JumpPower } end
			if not on and hum and f.orig then
				hum.UseJumpPower, hum.JumpPower = f.orig[1], f.orig[2]
				f.orig = nil
			end
		end,
		hb = function(f, _, _, hum, hrp)
			if not f.orig then f.orig = { hum.UseJumpPower, hum.JumpPower } end
			hum.UseJumpPower, hum.JumpPower = true, f.v.power
			local jumping = hum:GetState() == Enum.HumanoidStateType.Jumping
			if jumping and not f.s.up then
				local vel = hrp.AssemblyLinearVelocity
				hrp.AssemblyLinearVelocity = Vector3.new(vel.X, f.v.power, vel.Z)
			end
			f.s.up = jumping
		end }

	B.feature{ id = "infjump", name = "Inf Jump" }
	B.conn(UIS.JumpRequest, function()
		local _, hum = B.char()
		if F.infjump.active and hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
	end)

	B.feature{ id = "bhop", name = "Bunny Hop",
		opts = { { "slider", "Max Speed", 16, 150, 60 }, { "slider", "Gain", 0, 10, 3 } },
		hb = function(f, dt, _, hum, hrp)
			if not UIS:IsKeyDown(KC.Space) or typing() then return end
			if hum.FloorMaterial ~= Enum.Material.Air then
				hum:ChangeState(Enum.HumanoidStateType.Jumping)
				return
			end
			local dir = flat(hum.MoveDirection)
			if dir.Magnitude == 0 then return end
			local vel = hrp.AssemblyLinearVelocity
			local speed = math.min(f.v.maxspeed, flat(vel).Magnitude + f.v.gain * dt * 10)
			hrp.AssemblyLinearVelocity = Vector3.new(dir.X * speed, vel.Y, dir.Z * speed)
		end }

	-- one-shot: fires on the key while checked (Toggle / Hold); does nothing in Always
	B.feature{ id = "dash", name = "Dash", key = KC.V, opts = { { "slider", "Power", 20, 300, 90 } },
		press = function(f, _, hum, hrp)
			if not hrp or os.clock() - (f.last or 0) < 0.4 then return end
			f.last = os.clock()
			local dir = flat(hum.MoveDirection)
			if dir.Magnitude == 0 then dir = flat(hrp.CFrame.LookVector) end
			local vel = hrp.AssemblyLinearVelocity
			hrp.AssemblyLinearVelocity = dir.Unit * f.v.power + Vector3.new(0, vel.Y, 0)
		end }

	B.feature{ id = "fly", name = "Fly", key = KC.X, opts = { { "slider", "Speed", 10, 300, 60 } },
		toggle = function(_, on, hum)
			if hum and not on then hum.PlatformStand = false end
		end,
		rs = function(f, _, char, hum, hrp)
			local s = f.s
			if not (s.bv and s.bv.Parent) then
				s.bv = B.own(f, Instance.new("BodyVelocity"))
				s.bv.MaxForce = Vector3.one * 1e9
				s.bv.Parent = hrp
				s.bg = B.own(f, Instance.new("BodyGyro"))
				s.bg.MaxTorque = Vector3.one * 1e9
				s.bg.P = 1e4
				s.bg.Parent = hrp
			end
			hum.PlatformStand = true
			local cam = workspace.CurrentCamera
			local dir = Vector3.zero
			if not typing() then
				local function k(c) return UIS:IsKeyDown(c) and 1 or 0 end
				dir = cam.CFrame.LookVector * (k(KC.W) - k(KC.S)) + cam.CFrame.RightVector * (k(KC.D) - k(KC.A))
					+ Vector3.yAxis * (k(KC.Space) - k(KC.LeftControl) - k(KC.Q))
			end
			s.bv.Velocity = dir.Magnitude > 0 and dir.Unit * f.v.speed or Vector3.zero
			s.bg.CFrame = cam.CFrame
		end }

	B.feature{ id = "float", name = "Float", opts = { { "slider", "Height", 0, 30, 6 } },
		hb = function(f, _, char, hum, hrp)
			B.ray.FilterDescendantsInstances = { char }
			local hit = workspace:Raycast(hrp.Position, Vector3.new(0, -80, 0), B.ray)
			if not hit or F.fly.active then return end
			local want = hit.Position.Y + f.v.height + hum.HipHeight + hrp.Size.Y / 2
			local vel = hrp.AssemblyLinearVelocity
			hrp.AssemblyLinearVelocity = Vector3.new(vel.X, math.clamp((want - hrp.Position.Y) * 8, -60, 60), vel.Z)
		end }

	B.feature{ id = "gravity", name = "Gravity", opts = { { "slider", "Gravity", 0, 400, 60 } },
		hb = function(f, _, _, _, hrp)
			local s = f.s
			if not (s.vf and s.vf.Parent) then
				local att = B.own(f, Instance.new("Attachment"))
				att.Parent = hrp
				s.vf = B.own(f, Instance.new("VectorForce"))
				s.vf.Attachment0 = att
				s.vf.RelativeTo = Enum.ActuatorRelativeTo.World
				s.vf.ApplyAtCenterOfMass = true
				s.vf.Parent = hrp
			end
			s.vf.Force = Vector3.new(0, (workspace.Gravity - f.v.gravity) * hrp.AssemblyMass, 0)
		end }

	B.section("World")

	B.feature{ id = "noclip", name = "No Clip", key = KC.N,
		st = function(_, _, char)
			for _, p in ipairs(char:GetDescendants()) do
				if p:IsA("BasePart") then p.CanCollide = false end
			end
		end }

	B.feature{ id = "spider", name = "Spider Man", opts = { { "slider", "Climb Speed", 5, 100, 30 } },
		hb = function(f, _, char, hum, hrp)
			if hum.MoveDirection.Magnitude == 0 then return end
			B.ray.FilterDescendantsInstances = { char }
			if workspace:Raycast(hrp.Position, flat(hrp.CFrame.LookVector).Unit * 3, B.ray) then
				hrp.AssemblyLinearVelocity = Vector3.new(0, f.v.climbspeed, 0)
			end
		end }

	B.feature{ id = "ghost", name = "Ghost Players", free = true,
		st = function()
			for _, p in ipairs(Players:GetPlayers()) do
				local c = p ~= player and p.Character
				if c then
					for _, part in ipairs(c:GetDescendants()) do
						if part:IsA("BasePart") then part.CanCollide = false end
					end
				end
			end
		end }

	-- one-shot: fires on the key while checked (Toggle / Hold); does nothing in Always
	B.feature{ id = "clicktp", name = "Click TP", key = KC.T,
		press = function(_, char, _, hrp)
			if not (char and hrp) or typing() then return end
			local m, cam = UIS:GetMouseLocation(), workspace.CurrentCamera
			local ray = cam:ViewportPointToRay(m.X, m.Y)
			B.ray.FilterDescendantsInstances = { char }
			local hit = workspace:Raycast(ray.Origin, ray.Direction * 3000, B.ray)
			if hit then hrp.CFrame = CFrame.new(hit.Position + Vector3.new(0, 3, 0)) * hrp.CFrame.Rotation end
		end }

	B.feature{ id = "antivoid", name = "Anti Void",
		hb = function(f, _, _, hum, hrp)
			local limit = workspace.FallenPartsDestroyHeight + 120
			if hrp.Position.Y < limit then
				if f.s.safe then
					hrp.CFrame = f.s.safe
					hrp.AssemblyLinearVelocity = Vector3.zero
				end
			elseif hum.FloorMaterial ~= Enum.Material.Air then
				f.s.safe = hrp.CFrame + Vector3.new(0, 2, 0)
			end
		end }

	B.feature{ id = "antiragdoll", name = "Anti Ragdoll",
		toggle = function(_, on, hum)
			if hum and not on then
				hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, true)
				hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, true)
			end
		end,
		hb = function(_, _, _, hum)
			hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
			hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
			local st = hum:GetState()
			if st == Enum.HumanoidStateType.FallingDown or st == Enum.HumanoidStateType.Ragdoll then
				hum:ChangeState(Enum.HumanoidStateType.GettingUp)
			end
		end }

	local waypoint
	B.button("Set Waypoint", function()
		local _, _, hrp = B.char()
		if hrp then waypoint = hrp.CFrame end
	end)
	B.button("Teleport to Waypoint", function()
		local _, _, hrp = B.char()
		if hrp and waypoint then hrp.CFrame = waypoint end
	end)

	B.section("Zee Hood")

	local function movement(char)
		local be = B.effects(char)
		return be and be:FindFirstChild("Movement")
	end

	B.feature{ id = "noslow", name = "No Slowdown", opts = { { "slider", "Speed", 8, 60, 16 } },
		hb = function(f, _, char, hum)
			local mv = movement(char)
			if mv then
				for _, c in ipairs(mv:GetChildren()) do
					if c.Name ~= "NoJumping" then c:Destroy() end
				end
			end
			if not B.knocked(char) and hum.WalkSpeed < f.v.speed then hum.WalkSpeed = f.v.speed end
		end }

	B.feature{ id = "nojumpcd", name = "No Jump Cooldown", opts = { { "slider", "Power", 20, 150, 50 } },
		hb = function(f, _, char, hum)
			local mv = movement(char)
			local lock = mv and mv:FindFirstChild("NoJumping")
			if lock then lock:Destroy() end
			hum.UseJumpPower, hum.JumpPower = true, f.v.power
			hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
		end }
end
