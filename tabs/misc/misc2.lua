--[[
	Frost Client - tabs/misc/misc2.lua  (Misc tab, right panel: Extras)
]]
-- spoofers/spoofer1.lua, spoofers/spoofer2.lua and spoofers/disabler.lua still live in the old hub repo.
-- Point this at wherever you keep them now. (Not verified: those three files were not part of this rebuild.)
local SPOOF_BASE = "https://raw.githubusercontent.com/rreruinz/why148modulesset/main/"

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UIS = game:GetService("UserInputService")
local Debris = game:GetService("Debris")
local SoundService = game:GetService("SoundService")
local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer
local genv = getgenv()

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

local function loadRepo(path)
	local ok, body = pcall(game.HttpGet, game, SPOOF_BASE .. path .. "?t=" .. os.time(), true)
	if not ok or type(body) ~= "string" or #body == 0 then return nil, "download failed: " .. tostring(body) end
	local fn, err = loadstring(body)
	if not fn then return nil, err end
	local okRun, res = pcall(fn)
	if not okRun then return nil, res end
	return res
end

local SOUNDS = {
	{ "Minecraft Bow", "135478009117226" }, { "Undertale", "140721035016341" }, { "Critical", "137392628136734" },
	{ "Punch", "138208560796742" }, { "Rock", "82708037443413" }, { "DANG", "135602581462761" },
	{ "Retro", "109681634329245" }, { "Spear", "135278368445325" }, { "Doom", "137176923000279" },
}
local SOUND_NAMES, SOUND_ID = {}, {}
for i, s in ipairs(SOUNDS) do
	SOUND_NAMES[i], SOUND_ID[s[1]] = s[1], s[2]
end

-- asset ids from the old file (Roblox animation bundle table)
local PACKS = {
	{ name = "Rthro", idle1 = "2510197257", idle2 = "2510196951", walk = "2510202577", run = "2510198475", jump = "2510197830", fall = "2510195892", climb = "2510192778", swim = "2510199791", swimidle = "2510201162" },
	{ name = "Mage", idle1 = "707742142", idle2 = "707855907", walk = "707897309", run = "707861613", jump = "707853694", fall = "707829716", climb = "707826056", swim = "707876443", swimidle = "707894699" },
	{ name = "Zombie", idle1 = "616158929", idle2 = "616160636", walk = "616168032", run = "616163682", jump = "616161997", fall = "616157476", climb = "616156119", swim = "616165109", swimidle = "616166655" },
	{ name = "Elder", idle1 = "845397899", idle2 = "845400520", walk = "845403856", run = "845386501", jump = "845398858", fall = "845396048", climb = "845392038", swim = "845401742", swimidle = "845403127" },
	{ name = "Ninja", idle1 = "656117400", idle2 = "656118341", walk = "656121766", run = "656118852", jump = "656117878", fall = "656115606", climb = "656114359", swim = "656119721", swimidle = "656121397" },
	{ name = "Vampire", idle1 = "1083445855", idle2 = "1083450166", walk = "1083473930", run = "1083462077", jump = "1083455352", fall = "1083443587", climb = "1083439238", swim = "1083464683", swimidle = "1083467779" },
	{ name = "Werewolf", idle1 = "1083195517", idle2 = "1083214717", walk = "1083178339", run = "1083216690", jump = "1083218792", fall = "1083189019", climb = "1083182000", swim = "1083222527", swimidle = "1083225406" },
	{ name = "Levitation", idle1 = "616006778", idle2 = "616008087", walk = "616013216", run = "616010382", jump = "616008936", fall = "616005863", climb = "616003713", swim = "616011509", swimidle = "616012453" },
	{ name = "Astronaut", idle1 = "891621366", idle2 = "891633237", walk = "891636393", run = "891636393", jump = "891627522", fall = "891617961", climb = "891609353", swim = "891639666", swimidle = "891663592" },
	{ name = "Knight", idle1 = "657595757", idle2 = "657568135", walk = "657552124", run = "657564596", jump = "658409194", fall = "657600338", climb = "658360781", swim = "657560551", swimidle = "657557095" },
	{ name = "Pirate", idle1 = "750781874", idle2 = "750782770", walk = "750785693", run = "750783738", jump = "750782230", fall = "750780242", climb = "750779899", swim = "750784579", swimidle = "750785176" },
}
local PACK_NAMES = { "Default" }
for i, p in ipairs(PACKS) do PACK_NAMES[i + 1] = p.name end


local function effectsParent()
	local ign = workspace:FindFirstChild("Ignored")
	if not ign then return workspace end
	local fx = ign:FindFirstChild("BulletEffects")
	if not fx then
		fx = Instance.new("Folder")
		fx.Name = "BulletEffects"
		fx.Parent = ign
	end
	return fx
end

return function(ui, page)
	local B = LIB(ui, page, 2, "Extras")
	if not B then return end
	local F, KC = B.F, Enum.KeyCode

	-- spoofers/disabler.lua starts with the panel (skipped when the main script already ran it)
	task.spawn(function()
		if genv.Y1_DISABLER_RAN then return end
		local _, err = loadRepo("spoofers/disabler.lua")
		if err ~= nil then warn("[Frost misc] spoofers/disabler.lua failed: " .. tostring(err))
		else genv.Y1_DISABLER_RAN = true end
	end)

	------------------------------------------------------------------ shots: tracer / hit sounds / hit markers
	local OWN_RANGE, MAX_TRACERS = 15, 100
	local tracers, hooked, lastPlay = {}, false, 0
	local pending = setmetatable({}, { __mode = "k" })
	local hookGH, hookOrig, hookFn, gspT, gspOrig, gspFn

	local function playSound(preview)
		local now = os.clock()
		if not preview and now - lastPlay < 0.05 then return end
		lastPlay = now
		local snd = Instance.new("Sound")
		snd.SoundId = "rbxassetid://" .. (SOUND_ID[F.sounds.v.sound] or SOUNDS[1][2])
		snd.Volume = F.sounds.v.volume
		snd.Parent = SoundService
		snd.Ended:Connect(function() snd:Destroy() end)
		snd:Play()
		Debris:AddItem(snd, 15)
	end
	local function preload()
		task.spawn(function()
			local snd = Instance.new("Sound")
			snd.SoundId = "rbxassetid://" .. (SOUND_ID[F.sounds.v.sound] or SOUNDS[1][2])
			pcall(ContentProvider.PreloadAsync, ContentProvider, { snd })
			snd:Destroy()
		end)
	end

	local function enemyHum(inst) -- Humanoid of the living character `inst` belongs to (not you), or nil
		if typeof(inst) ~= "Instance" then return nil end
		local mine = player.Character
		if mine and inst:IsDescendantOf(mine) then return nil end
		local m = inst
		while m and m ~= workspace and m ~= game do
			if m:IsA("Model") then
				local hum = m:FindFirstChildOfClass("Humanoid")
				if hum then return hum.Health > 0 and hum or nil end
			end
			m = m.Parent
		end
		return nil
	end

	local function marker(target, dmg)
		local cam = workspace.CurrentCamera
		local start = target.Position + cam.CFrame.RightVector * (2.6 + (math.random() - 0.5) * 0.8)
			+ Vector3.new(0, 1.4 + math.random() * 0.7, 0)
		local dur = 3 / math.max(1, F.markers.v.fadespeed)
		local anchor = B.mk("Part", {
			Name = "HitMarker", Anchored = true, CanCollide = false, CanTouch = false, CanQuery = false, CastShadow = false,
			Transparency = 1, Size = Vector3.one * 0.2, Position = start,
		}, effectsParent())
		local gui = B.mk("BillboardGui", { Adornee = anchor, Size = UDim2.fromScale(5, 2.2), AlwaysOnTop = true, LightInfluence = 0 }, anchor)
		local txt = B.mk("TextLabel", {
			BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Font = Enum.Font.GothamBlack, TextScaled = true,
			Text = "-" .. math.floor(dmg + 0.5), TextColor3 = Color3.fromRGB(255, 50, 50),
			TextStrokeColor3 = Color3.fromRGB(20, 0, 0), TextStrokeTransparency = 0.25,
		}, gui)
		TweenService:Create(txt, TweenInfo.new(dur, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		TweenService:Create(anchor, TweenInfo.new(dur, Enum.EasingStyle.Linear), { Position = start + Vector3.new(0, 1.5, 0) }):Play()
		Debris:AddItem(anchor, dur + 0.2)
	end

	-- one number per health drop for a moment after your shot lands (shotgun pellets each get their own)
	local function trackHit(hum, part)
		if not F.markers.active then return end
		local hrp = hum.Parent and hum.Parent:FindFirstChild("HumanoidRootPart")
		local target = hrp and hrp:IsA("BasePart") and hrp or part
		if not (target and target:IsA("BasePart")) then return end
		local rec = pending[hum]
		if rec then
			rec.expire, rec.target = os.clock() + 0.8, target
			return
		end
		rec = { last = hum.Health, expire = os.clock() + 0.8, target = target }
		pending[hum] = rec
		local c = hum.HealthChanged:Connect(function(h)
			local dmg = rec.last - h
			rec.last = h
			if B.alive() and F.markers.active and dmg >= 1 and os.clock() <= rec.expire then pcall(marker, rec.target, dmg) end
		end)
		task.spawn(function()
			while B.alive() and hum.Parent and os.clock() < rec.expire do task.wait(0.05) end
			c:Disconnect()
			pending[hum] = nil
		end)
	end

	local function myShotHit(hum, part)
		if not hum then return end
		if F.sounds.active and F.sounds.v.playon == "On Hit" then pcall(playSound, false) end
		if F.markers.active then pcall(trackHit, hum, part) end
	end

	-- GunHandler.Shoot wrap: returns hit position, hit instance, normal
	task.spawn(function()
		local ok, gh = pcall(function()
			return require(ReplicatedStorage:WaitForChild("Modules", 10):WaitForChild("GunHandler", 10))
		end)
		if not B.alive() or not ok or type(gh) ~= "table" or type(gh.Shoot) ~= "function" then return end
		local orig = gh.Shoot
		local function hook(...)
			local params
			for i = 1, select("#", ...) do
				local v = select(i, ...)
				if type(v) == "table" and v.Shooter ~= nil then params = v break end
			end
			local mine = B.alive() and (F.sounds.active or F.markers.active) and params ~= nil
				and params.Shooter == player.Character and params.Replay ~= true and not params.IsReflecting
			if mine and F.sounds.active and F.sounds.v.playon == "On Shot" then pcall(playSound, false) end
			local r1, r2, r3 = orig(...)
			if mine then myShotHit(enemyHum(r2), r2) end
			return r1, r2, r3
		end
		hookGH, hookOrig, hookFn, hooked = gh, orig, hook, true
		gh.Shoot = hook
	end)

	-- Mute Gun Sounds: GunSoundPlay.SoundPlay for your own gun
	task.spawn(function()
		local ok, gsp = pcall(function() return require(ReplicatedStorage:WaitForChild("GunSoundPlay", 10)) end)
		if not B.alive() or not ok or type(gsp) ~= "table" or type(gsp.SoundPlay) ~= "function" then return end
		local orig = gsp.SoundPlay
		local function muted(handle, ...)
			if B.alive() and F.sounds.active and F.sounds.v.mutegunsounds and typeof(handle) == "Instance" then
				local c = player.Character
				if c and handle:IsDescendantOf(c) then return end
			end
			return orig(handle, ...)
		end
		gspT, gspOrig, gspFn = gsp, orig, muted
		gsp.SoundPlay = muted
	end)

	local function bulletLength(part)
		local d = 0
		for _, k in ipairs(part:GetChildren()) do
			if k:IsA("Attachment") then d = math.max(d, math.abs(k.Position.Z)) end
		end
		return d
	end

	local function onBullet(part) -- BULLET_RAYS part of a shot: tracer, and the sound / marker fallback
		task.wait() -- the gun script adds its attachments after creating the part
		if not B.alive() or not part.Parent then return end
		local char = player.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not hrp then return end
		local owner = part:GetAttribute("OwnerCharacter")
		local mine = if owner ~= nil then owner == char.Name else (hrp.Position - part.Position).Magnitude <= OWN_RANGE
		if not mine then return end
		local len = bulletLength(part)
		if len < 1 then return end

		if F.tracer.active and (hrp.Position - part.Position).Magnitude <= OWN_RANGE then
			local v = F.tracer.v
			local t = B.mk("Part", {
				Name = "BulletTracer", Anchored = true, CanCollide = false, CanTouch = false, CanQuery = false, CastShadow = false,
				Material = Enum.Material[v.material], Transparency = 1 - v.opacity / 100,
				Color = v.rainbow and Color3.fromHSV((os.clock() * v.rainbowspeed * 0.1) % 1, 1, 1) or v.color,
				Size = Vector3.new(v.thickness, v.thickness, len), CFrame = part.CFrame * CFrame.new(0, 0, -len / 2),
			}, effectsParent())
			tracers[#tracers + 1] = t
			while #tracers > MAX_TRACERS do
				local old = table.remove(tracers, 1)
				if old and old.Parent then old:Destroy() end
			end
			TweenService:Create(t, TweenInfo.new(v.duration, Enum.EasingStyle[v.fadestyle], Enum.EasingDirection.Out), { Transparency = 1 }):Play()
			Debris:AddItem(t, v.duration + 0.1)
		end

		if hooked or not (F.sounds.active or F.markers.active) then return end -- GunHandler wrap does this when present
		if F.sounds.active and F.sounds.v.playon == "On Shot" then playSound(false) end
		B.ray.FilterDescendantsInstances = { char, workspace:FindFirstChild("Ignored") }
		local res = workspace:Raycast(part.Position, part.CFrame.LookVector * (len + 1), B.ray)
		if res then myShotHit(enemyHum(res.Instance), res.Instance) end
	end
	B.conn(workspace.DescendantAdded, function(d)
		if d.Name == "BULLET_RAYS" and d:IsA("BasePart") and (F.tracer.active or F.sounds.active or F.markers.active) then
			task.spawn(onBullet, d)
		end
	end)
	B.onClean(function()
		if hookGH and hookGH.Shoot == hookFn then pcall(function() hookGH.Shoot = hookOrig end) end
		if gspT and gspT.SoundPlay == gspFn then pcall(function() gspT.SoundPlay = gspOrig end) end
		for _, t in ipairs(tracers) do pcall(t.Destroy, t) end
	end)

	B.section("Zee Hood Extras")

	B.feature{ id = "tracer", name = "Bullet Tracer",
		opts = { { "color", "Color", Color3.fromRGB(255, 220, 120) }, { "slider", "Opacity", 5, 100, 80 },
			{ "slider", "Thickness", 1, 100, 8, 100 }, { "slider", "Duration", 1, 100, 25, 10 },
			{ "drop", "Material", { "Neon", "Glass", "SmoothPlastic", "ForceField" }, "Neon" },
			{ "drop", "Fade Style", { "Linear", "Quad", "Sine", "Exponential" }, "Linear" },
			{ "check", "Rainbow", false }, { "slider", "Rainbow Speed", 1, 20, 5 } } }

	B.feature{ id = "sounds", name = "Hit Sounds",
		opts = { { "drop", "Sound", SOUND_NAMES, SOUND_NAMES[1] }, { "drop", "Play On", { "On Shot", "On Hit" }, "On Hit" },
			{ "slider", "Volume", 1, 30, 10, 10 }, { "check", "Mute Gun Sounds", false },
			{ "button", "Preview Sound", function() preload() playSound(true) end } },
		toggle = function(_, on) if on then preload() end end,
		changed = function(_, key) if key == "sound" then preload() playSound(true) end end }

	B.feature{ id = "markers", name = "Hit Markers", opts = { { "slider", "Fade Speed", 1, 10, 3 } } }

	-- Auto Buy: left-clicks the Head of every shop model in range (workspace.Ignored.Shop)
	local hasClick = type(fireclickdetector) == "function"
	local function armorValue()
		local folder = workspace:FindFirstChild("Players")
		local me = (folder and folder:FindFirstChild(player.Name)) or player.Character
		local be = me and me:FindFirstChild("BodyEffects")
		local a = be and be:FindFirstChild("Armor")
		return a and type(a.Value) == "number" and a.Value or 0
	end
	local function kindOf(name)
		if name:sub(1, 12) == "[Full Armor]" then return "armor" end
		if name:sub(1, 6) == "[Stim]" then return "stim" end
		return "food"
	end
	for _, kind in ipairs({ "armor", "stim", "food" }) do
		local opts = { { "slider", "Range", 3, 15, 12 } }
		if kind == "armor" then opts[2] = { "slider", "Armor Limit", 10, 200, 150 } end -- pauses at or above it
		B.feature{ id = "buy" .. kind, name = "Auto Buy " .. kind:sub(1, 1):upper() .. kind:sub(2), opts = opts,
			hb = function(f, _, _, _, hrp)
				local ign = workspace:FindFirstChild("Ignored")
				local shop = ign and ign:FindFirstChild("Shop")
				if not (hasClick and shop) then return end
				if kind == "armor" and armorValue() >= f.v.armorlimit then return end
				for _, model in ipairs(shop:GetChildren()) do
					local head = model:IsA("Model") and kindOf(model.Name) == kind and model:FindFirstChild("Head")
					if head and head:IsA("BasePart") and (head.Position - hrp.Position).Magnitude <= f.v.range then
						local cd = head:FindFirstChildOfClass("ClickDetector") or model:FindFirstChildWhichIsA("ClickDetector", true)
						if cd then pcall(fireclickdetector, cd) end
					end
				end
			end }
	end

	------------------------------------------------------------------ extra needs
	B.section("Extra Needs")

	-- Orbit: circles the player closest to your mouse (else the nearest one)
	local function orbitSkip(f, p)
		if B.friendly(p) then return true end
		if f.v.teamcheck and p.Team ~= nil and p.Team == player.Team then return true end
		return f.v.knockedcheck and p.Character ~= nil and B.knocked(p.Character)
	end
	local function liveRoot(p)
		local c = p.Character
		local h, r = c and c:FindFirstChildOfClass("Humanoid"), c and c:FindFirstChild("HumanoidRootPart")
		return h and r and h.Health > 0 and r or nil
	end
	local function pickTarget(f, myRoot)
		local cam, mouse = workspace.CurrentCamera, UIS:GetMouseLocation()
		local bestScreen, bestScreenD, bestWorld, bestWorldD = nil, math.huge, nil, math.huge
		for _, p in ipairs(Players:GetPlayers()) do
			local r = p ~= player and not orbitSkip(f, p) and liveRoot(p)
			if r then
				local wd = (r.Position - myRoot.Position).Magnitude
				if wd < bestWorldD then bestWorld, bestWorldD = p, wd end
				local vp, on = cam:WorldToViewportPoint(r.Position)
				if on then
					local sd = (Vector2.new(vp.X, vp.Y) - mouse).Magnitude
					if sd < bestScreenD then bestScreen, bestScreenD = p, sd end
				end
			end
		end
		return bestScreen or bestWorld
	end
	local function orbitRing(f, center) -- dashed circle of thin neon parts at hip height
		local s = f.s
		if not (f.v.visualize and center) then
			if s.ring then s.ring:Destroy() s.ring, s.dashes = nil, nil end
			return
		end
		local r = f.v.distance
		if not (s.ring and s.ring.Parent) or s.radius ~= r then
			if s.ring then s.ring:Destroy() end
			s.radius, s.dashes = r, {}
			s.ring = B.own(f, B.mk("Folder", { Name = "OrbitRing" }, workspace))
			local count = math.clamp(math.floor(r * 1.6), 20, 140)
			for i = 1, count do
				s.dashes[i] = B.mk("Part", {
					Anchored = true, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false,
					Material = Enum.Material.Neon, Color = B.pal().Accent, Transparency = 0.15,
					Size = Vector3.new(0.3, 0.3, math.max(math.pi * 2 * r / count * 0.55, 0.6)),
				}, s.ring)
			end
		end
		local n = #s.dashes
		for i, d in ipairs(s.dashes) do
			local a = (i - 1) / n * math.pi * 2
			local pos = center + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
			d.CFrame = CFrame.lookAt(pos, pos + Vector3.new(-math.sin(a), 0, math.cos(a)))
		end
	end
	B.feature{ id = "orbit", name = "Orbit", key = KC.B,
		opts = { { "slider", "Speed", 1, 100, 6 }, { "slider", "Distance", 3, 200, 12 }, { "check", "Visualize", false },
			{ "check", "Team Check", false }, { "check", "Knocked Check", false } },
		hb = function(f, dt, _, _, hrp)
			local s = f.s
			if s.target and (not liveRoot(s.target) or orbitSkip(f, s.target)) then
				s.target, s.nextPick = nil, os.clock() + 0.3
			end
			if not s.target and os.clock() >= (s.nextPick or 0) then
				s.nextPick = os.clock() + 0.3
				s.target = pickTarget(f, hrp)
				local tr = s.target and liveRoot(s.target)
				if tr then
					local d = hrp.Position - tr.Position
					s.angle = math.atan2(d.Z, d.X)
				else
					s.target = nil
				end
			end
			local tr = s.target and liveRoot(s.target)
			if not tr then return orbitRing(f, nil) end
			s.angle += f.v.speed * 0.5 * dt
			local tp = tr.Position
			local pos = Vector3.new(tp.X + math.cos(s.angle) * f.v.distance, tp.Y, tp.Z + math.sin(s.angle) * f.v.distance)
			hrp.CFrame = CFrame.lookAt(pos, Vector3.new(tp.X, pos.Y, tp.Z))
			hrp.AssemblyLinearVelocity, hrp.AssemblyAngularVelocity = Vector3.zero, Vector3.zero
			orbitRing(f, tp - Vector3.new(0, 1, 0))
		end }

	-- Spin Bot: turns only your character (the camera is untouched). Ticks on all three signals like the old one.
	local SPIN_STATES = { Enum.HumanoidStateType.FallingDown, Enum.HumanoidStateType.Ragdoll,
		Enum.HumanoidStateType.GettingUp, Enum.HumanoidStateType.PlatformStanding }
	local function spinRestore(s, hum, hrp)
		if hum and s.auto ~= nil then hum.AutoRotate = s.auto end
		if hum and s.states then
			for i, st in ipairs(SPIN_STATES) do
				if s.states[i] ~= nil then pcall(hum.SetStateEnabled, hum, st, s.states[i]) end
			end
		end
		s.auto, s.states = nil, nil
		if hrp then -- stand back up facing the same way
			local look = hrp.CFrame.LookVector
			hrp.CFrame = CFrame.new(hrp.Position) * CFrame.Angles(0, math.atan2(-look.X, -look.Z), 0)
			hrp.AssemblyAngularVelocity = Vector3.zero
		end
	end
	local function spin(f, dt, _, hum, hrp)
		local s = f.s
		if s.auto == nil then s.auto = hum.AutoRotate end
		hum.AutoRotate = false
		if not s.states then -- tipped-over styles would make the Humanoid fall down and stand itself up again
			s.states = {}
			for i, st in ipairs(SPIN_STATES) do
				s.states[i] = hum:GetStateEnabled(st)
				hum:SetStateEnabled(st, false)
			end
		end
		local look = workspace.CurrentCamera.CFrame.LookVector
		local yaw = math.atan2(-look.X, -look.Z)
		s.angle = ((s.angle or 0) + f.v.speed * 36 * math.rad(1) * dt) % (math.pi * 2)
		local style, rot = f.v.style
		if style == "Normal" then rot = CFrame.Angles(0, s.angle, 0)
		elseif style == "Upside" then rot = CFrame.Angles(0, yaw, 0) * CFrame.Angles(-s.angle, 0, 0)
		elseif style == "Side" then rot = CFrame.Angles(0, yaw, 0) * CFrame.Angles(0, 0, s.angle)
		else rot = CFrame.Angles(0, yaw + math.pi, 0) end
		hrp.CFrame = CFrame.new(hrp.Position) * rot
		hrp.AssemblyAngularVelocity = Vector3.zero
	end
	B.feature{ id = "spin", name = "Spin Bot",
		opts = { { "slider", "Speed", 1, 100, 10 }, { "drop", "Style", { "Normal", "Upside", "Side", "Backwards" }, "Normal" } },
		toggle = function(f, on, hum, hrp) if not on then spinRestore(f.s, hum, hrp) end end,
		hb = spin, st = spin, rs = spin }

	-- Hitbox Expander: other players' HumanoidRootPart, on your client only. Everything it changes is put back.
	local function hbRelease(f, p)
		local r = f.s.rec and f.s.rec[p]
		if not r then return end
		f.s.rec[p] = nil
		for _, i in ipairs({ r.fill, r.line }) do pcall(i.Destroy, i) end
		if r.part.Parent then
			r.part.Size, r.part.Transparency, r.part.CanCollide = r.size, r.transparency, r.canCollide
		end
	end
	local function hbSize(v, d)
		if not v.dynamic then return v.size end
		local lo, far = math.min(v.minsize, v.size), math.max(v.fullat, 5)
		if d >= far then return v.size end
		if d <= 4 then return lo end
		return math.floor((lo + (v.size - lo) * (d - 4) / (far - 4)) * 10 + 0.5) / 10
	end
	local function hbApply(f, p, origin)
		local c, v = p.Character, f.v
		local part = c and c:FindFirstChild("HumanoidRootPart")
		local hum = c and c:FindFirstChildOfClass("Humanoid")
		if not (part and part:IsA("BasePart") and hum and hum.Health > 0) or B.friendly(p)
			or (v.teamcheck and p.Team ~= nil and p.Team == player.Team) or (v.knockedcheck and B.knocked(c)) then
			return hbRelease(f, p)
		end
		local rec = f.s.rec
		local r = rec[p]
		if r and r.part ~= part then hbRelease(f, p) r = nil end
		if not r then
			r = { part = part, size = part.Size, transparency = part.Transparency, canCollide = part.CanCollide }
			rec[p] = r
		end
		local sz = hbSize(v, (part.Position - origin).Magnitude)
		local want = Vector3.one * sz
		if (part.Size - want).Magnitude > 0.05 then part.Size = want end
		part.CanCollide = false
		if v.visualize then
			if not (r.fill and r.fill.Parent == part) then
				for _, i in ipairs({ r.fill, r.line }) do if i then i:Destroy() end end
				local col = B.pal().Accent
				r.fill = B.mk("BoxHandleAdornment", { Adornee = part, AlwaysOnTop = true, ZIndex = 1, Color3 = col, Transparency = 0.86, Size = want }, part)
				r.line = B.mk("SelectionBox", { Adornee = part, Color3 = col, LineThickness = 0.03, SurfaceTransparency = 1 }, part)
			end
			r.fill.Size = want
		elseif r.fill then
			r.fill:Destroy() r.line:Destroy()
			r.fill, r.line = nil, nil
		end
	end
	local function hbNoCollide(f) -- the game turns CanCollide back on during physics
		for _, r in pairs(f.s.rec or {}) do
			if r.part.Parent and r.part.CanCollide then r.part.CanCollide = false end
		end
	end
	B.feature{ id = "hitbox", name = "Hitbox Expander", free = true,
		opts = { { "slider", "Size", 1, 100, 8 }, { "slider", "Min Size", 1, 50, 2 }, { "slider", "Full At", 10, 300, 60 },
			{ "check", "Visualize", false }, { "check", "Team Check", false }, { "check", "Knocked Check", false },
			{ "check", "Dynamic", false } },
		toggle = function(f, on)
			if on then return end
			for p in pairs(f.s.rec or {}) do hbRelease(f, p) end
		end,
		hb = function(f)
			f.s.rec = f.s.rec or {}
			local c = player.Character
			local root = c and c:FindFirstChild("HumanoidRootPart")
			local origin = root and root.Position or workspace.CurrentCamera.CFrame.Position
			for _, p in ipairs(Players:GetPlayers()) do
				if p ~= player then pcall(hbApply, f, p, origin) end
			end
		end,
		st = hbNoCollide, rs = hbNoCollide }
	B.conn(Players.PlayerRemoving, function(p) hbRelease(F.hitbox, p) end)

	local function spoofer(name, file) -- built into an empty row (old build(holder, ctx) / build(holder, T, H, ctx))
		local holder = B.holder()
		local pal = B.pal()
		B.mk("TextLabel", {
			Text = name .. " (loading)", Font = pal.Font, TextSize = 12, TextColor3 = pal.Muted, BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 20), TextXAlignment = Enum.TextXAlignment.Left,
		}, holder)
		task.spawn(function()
			local mod, err = loadRepo(file)
			for _, c in ipairs(holder:GetChildren()) do c:Destroy() end
			if not B.alive() then return end
			if type(mod) ~= "table" or type(mod.build) ~= "function" then
				warn(("[Frost misc] %s not loaded: %s"):format(file, tostring(err or "no build function")))
				B.mk("TextLabel", {
					Text = name .. " (not loaded)", Font = pal.Font, TextSize = 12, TextColor3 = pal.Muted,
					BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 20), TextXAlignment = Enum.TextXAlignment.Left,
				}, holder)
				return
			end
			pal = B.pal()
			local T = { ACCENT = pal.Text, SIDEBAR_BG = pal.Panel, BORDER = pal.Stroke, CLUSTER_BG = pal.Panel, TEXT_COLOR = pal.Text,
				ICON = pal.Muted, ICON_HOVER = pal.Text, DIM_TEXT = pal.Muted, HOVER_GREY = pal.SurfaceHi, JOIN_BG = pal.Text,
				BLACK = Color3.new(), WELL = pal.Background, WARN = Color3.fromRGB(230, 170, 90),
				FAST = TweenInfo.new(0.12, Enum.EasingStyle.Quad), SMOOTH = TweenInfo.new(0.2, Enum.EasingStyle.Quint),
				TEXT_ACTIVE = pal.Text, TEXT_IDLE = pal.Muted, TEXT_HOVER = pal.Text, FACE_TOP = pal.SurfaceHi,
				FACE_BOTTOM = pal.Panel, OUTLINE = pal.Stroke, INNER_LINE = pal.Stroke, PANEL_BG = pal.Panel }
			local H = {
				new = B.mk,
				corner = function(parent, radius) return B.mk("UICorner", { CornerRadius = UDim.new(0, 6) }, parent) end,
				stroke = function(parent, color, thickness, transparency)
					return B.mk("UIStroke", { Color = color or pal.Stroke, Thickness = thickness or 1, Transparency = transparency or 0,
						ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, parent)
				end,
				label = function(parent, str, pos, size, font, ts, color, align)
					return B.mk("TextLabel", { BackgroundTransparency = 1, Position = pos, Size = size, Font = font, Text = str,
						TextSize = ts, TextColor3 = color, TextXAlignment = align or Enum.TextXAlignment.Left,
						TextTruncate = Enum.TextTruncate.AtEnd }, parent)
				end,
			}
			local ctx = { Make = B.mk, Theme = T, NoDragTag = "HubNoDrag", Load = loadRepo }
			local nparams
			pcall(function() nparams = debug.info(mod.build, "a") end)
			local ok, res
			if type(nparams) == "number" and nparams >= 4 then
				ok, res = pcall(mod.build, holder, T, H, ctx)
			else
				ok, res = pcall(mod.build, holder, ctx)
				if not ok then
					for _, c in ipairs(holder:GetChildren()) do c:Destroy() end
					ok, res = pcall(mod.build, holder, T, H, ctx)
				end
			end
			if not ok then
				warn(("[Frost misc] %s build failed: %s"):format(file, tostring(res)))
			elseif type(res) == "table" and type(res.Unload) == "function" then
				B.onClean(res.Unload)
			end
		end)
	end
	spoofer("Hitbox Spoofer", "spoofers/spoofer1.lua")

	------------------------------------------------------------------ quality of life
	B.section("Quality of Life")

	-- Animations: swaps Idle / Walk / Run / Jump / Fall / Swim / Climb for an R15 package (Animate script ids)
	local TARGETS = {
		{ "idle1", "idle", "idle", "Animation1", true }, { "idle2", "idle", "idle", "Animation2", true },
		{ "walk", "walk", "walk", "WalkAnim" }, { "run", "run", "run", "RunAnim" }, { "jump", "jump", "jump", "JumpAnim" },
		{ "fall", "fall", "fall", "FallAnim" }, { "climb", "climb", "climb", "ClimbAnim" },
		{ "swim", "swim", "swim", "Swim" }, { "swimidle", "swim", "swimidle", "SwimIdle" },
	} -- { field, option key, folder, animation name, exact name only }
	local KNOWN, defaults, defaultNums, hasDefaults = {}, {}, {}, false
	for _, p in ipairs(PACKS) do
		for k, id in pairs(p) do
			if k ~= "name" then KNOWN[id] = true end
		end
	end
	local function idOf(s) return tostring(s or ""):match("(%d+)%s*$") end
	local function findAnim(animate, folder, name, exact)
		local fo = animate:FindFirstChild(folder)
		local a = fo and fo:FindFirstChild(name)
		if a and a:IsA("Animation") then return a end
		return not exact and fo and fo:FindFirstChildWhichIsA("Animation") or nil
	end
	local function stopTracks(char)
		local hum = char:FindFirstChildOfClass("Humanoid")
		local animator = hum and hum:FindFirstChildOfClass("Animator")
		if not animator then return end
		for _, t in ipairs(animator:GetPlayingAnimationTracks()) do
			local n = t.Animation and idOf(t.Animation.AnimationId)
			if n and (KNOWN[n] or defaultNums[n]) then pcall(t.Stop, t, 0) end
		end
	end
	local function doApply(forceDefault)
		local char = player.Character
		local animate = char and char:FindFirstChild("Animate")
		if not (animate and hasDefaults) then return end
		local changes = {}
		for _, t in ipairs(TARGETS) do
			local a, want = findAnim(animate, t[3], t[4], t[5]), defaults[t[1]]
			if a and want then
				if F.anim.active and not forceDefault then
					local pick = F.anim.v[t[2]]
					for _, p in ipairs(PACKS) do
						if p.name == pick then want = "rbxassetid://" .. p[t[1]] end
					end
				end
				if a.AnimationId ~= want then changes[#changes + 1] = { a, want } end
			end
		end
		if #changes == 0 then return end
		animate.Disabled = true -- off -> stop old tracks -> write ids -> on, so old and new never blend
		stopTracks(char)
		for _, c in ipairs(changes) do c[1].AnimationId = c[2] end
		task.wait(0.1)
		stopTracks(char)
		animate.Disabled = false
	end
	local working, again, forceNext = false, false, false
	local function runApply(forceDefault)
		forceNext = forceNext or forceDefault
		if working then again = true return end
		working = true
		task.spawn(function()
			repeat
				again = false
				local fd = forceNext
				forceNext = false
				pcall(doApply, fd)
			until not again
			working = false
		end)
	end
	local token = 0
	local function schedule() -- several quick changes become one
		token += 1
		local tk = token
		task.delay(0.15, function()
			if tk == token and B.alive() then runApply(false) end
		end)
	end
	local function onCharacter(char)
		hasDefaults, defaults, defaultNums = false, {}, {}
		task.spawn(function()
			local animate = char:WaitForChild("Animate", 10)
			if not (B.alive() and animate) then return end
			task.wait(0.6)
			if not B.alive() or player.Character ~= char then return end
			for _, t in ipairs(TARGETS) do
				local a = findAnim(animate, t[3], t[4], t[5])
				if a then
					defaults[t[1]] = a.AnimationId
					local n = idOf(a.AnimationId)
					if n then defaultNums[n] = true end
				end
			end
			hasDefaults = true
			if F.anim.active then runApply(false) end
		end)
	end
	B.conn(player.CharacterAdded, onCharacter)
	if player.Character then onCharacter(player.Character) end
	B.onClean(function() token += 1 runApply(true) end)
	local animOpts = {}
	for i, label in ipairs({ "Idle", "Walk", "Run", "Jump", "Fall", "Swim", "Climb" }) do
		animOpts[i] = { "drop", label, PACK_NAMES, "Default" }
	end
	B.feature{ id = "anim", name = "Animations", opts = animOpts, changed = schedule, toggle = schedule }

	B.feature{ id = "afk", name = "Anti AFK" }
	B.conn(player.Idled, function()
		if not F.afk.active then return end
		pcall(function()
			local vu = game:GetService("VirtualUser")
			vu:CaptureController()
			vu:ClickButton2(Vector2.zero)
		end)
	end)

	B.feature{ id = "fps", name = "FPS Cap", free = true, opts = { { "slider", "FPS", 30, 360, 144 } },
		toggle = function(f, on)
			if type(setfpscap) ~= "function" then return end
			if on then
				f.orig = f.orig or (type(getfpscap) == "function" and getfpscap()) or 60
				setfpscap(f.v.fps)
			elseif f.orig then
				setfpscap(f.orig)
				f.orig = nil
			end
		end,
		changed = function(f, _, v) if f.active and type(setfpscap) == "function" then setfpscap(v) end end }

	B.feature{ id = "zoom", name = "Max Zoom", free = true,
		opts = { { "slider", "Distance", 10, 2000, 400 }, { "check", "No Camera Occlusion", false } },
		toggle = function(f, on)
			if on then
				f.orig = { player.CameraMaxZoomDistance, player.DevCameraOcclusionMode }
			elseif f.orig then
				player.CameraMaxZoomDistance, player.DevCameraOcclusionMode = f.orig[1], f.orig[2]
				f.orig = nil
			end
		end,
		hb = function(f)
			player.CameraMaxZoomDistance = f.v.distance
			if f.v.nocameraocclusion then player.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Invisicam end
		end }

	spoofer("Ping Spoofer", "spoofers/spoofer2.lua")

	B.section("Server")
	B.button("Rejoin", function()
		if #Players:GetPlayers() <= 1 then
			player:Kick("\nRejoining...")
			task.wait()
			TeleportService:Teleport(game.PlaceId, player)
		else
			TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, player)
		end
	end)
	B.button("Server Hop", function()
		task.spawn(function()
			local ok, data = pcall(function()
				return HttpService:JSONDecode(game:HttpGet(
					("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100"):format(game.PlaceId)))
			end)
			local pool = {}
			for _, sv in ipairs(ok and type(data) == "table" and data.data or {}) do
				if sv.id ~= game.JobId and sv.playing < sv.maxPlayers then pool[#pool + 1] = sv.id end
			end
			if #pool == 0 then return warn("[Frost misc] Server Hop: no other server found") end
			TeleportService:TeleportToPlaceInstance(game.PlaceId, pool[math.random(#pool)], player)
		end)
	end)
end
