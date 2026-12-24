--[[
	Frost Client - tabs/misc/misckit.lua
	Shared kit for misc1.lua and misc2.lua. Gives a panel the same look as combat1.lua: one panel, section headers,
	checkbox rows with the menu's own keybind chip, and a gear on the right that opens a pop-out with that feature's
	options. Loaded by misc1/misc2 through getgenv().FROST_MISCKIT (downloaded once).

	Usage:  local kit = Kit(ui, page, ui.panel(page, side, title), tag)
	        kit.section("Name")
	        local f = kit.feature{ name, key?, mode?, opts?, toggle?, step?, pre?, changed? }
	        kit.button(name, fn)   kit.holder()   kit.connect(signal, fn)   kit.onCleanup(fn)   kit.done()

	feature spec
	  key / mode   default keybind (Enum.KeyCode) and "Toggle" | "Hold" | "Always". No key = plain checkbox.
	  opts         pop-out controls, each { t = "slider"|"drop"|"check"|"color", key, name, def, ... }
	               slider: min, max (integers), optional div (value = slider / div)     drop: list
	  toggle(f,on) called when the feature turns on or off (mode and key rules already applied)
	  step(f,dt)   every Heartbeat while active          pre(f,dt)  every Stepped (before physics) while active
	  changed(f,key) after one of its options changed
	f.o = current option values, f.active, f.enabled. kit.set(f,obj,prop,v) overrides a property and puts the original
	back when the feature turns off (kit.unset(f,obj) puts one object back early).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local player = Players.LocalPlayer

local MODES = { Hold = true, Toggle = true, Always = true }
local POP_W, POP_MAXH = 236, 440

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

return function(ui, page, p, tag)
	local okE, env = pcall(getgenv)
	if not okE or type(env) ~= "table" then env = nil end
	local unloadKey = "FROST_UNLOAD_" .. tag
	if env and type(env[unloadKey]) == "function" then pcall(env[unloadKey]) end -- replace an earlier copy

	local mainFrame = p:FindFirstAncestor("Main")
	local gui = p:FindFirstAncestorOfClass("ScreenGui")
	if not (mainFrame and gui) then
		warn("[Frost misc] menu window not found")
		return nil
	end

	local kit = { mk = mk, tw = tw, ui = ui, player = player }
	local running, conns, feats, cleanups, pops = true, {}, {}, {}, {}
	local openPop

	-- colors and font are sampled from the menu, so theme and font switching keep working
	local title = p:FindFirstChildOfClass("TextLabel")
	local idPrefix = page.frame.Name .. "/" .. (title and title.Text or tag)
	local mStroke = mainFrame:FindFirstChildOfClass("UIStroke")
	local Pal = {
		Sidebar = p.BackgroundColor3, Background = mainFrame.BackgroundColor3,
		Stroke = mStroke and mStroke.Color or Color3.fromRGB(56, 65, 80),
		Muted = title and title.TextColor3 or Color3.fromRGB(139, 149, 165),
		Font = title and title.Font or Enum.Font.Gotham,
	}
	local order = 0
	if title then
		order = title.LayoutOrder
		title.Visible = false -- the section headers carry the titles
	end
	local function nextRow()
		order = order + 1
		return order
	end

	local mainScale = mainFrame:FindFirstChildOfClass("UIScale") or { Scale = 1 }
	local clickSnd = SoundService:FindFirstChild("FrostClick")
	local function click()
		if clickSnd then SoundService:PlayLocalSound(clickSnd) end
	end

	---------------------------------------------------------------- small helpers
	function kit.alive() return running end
	function kit.connect(signal, fn) conns[#conns + 1] = signal:Connect(fn) end
	function kit.onCleanup(fn) cleanups[#cleanups + 1] = fn end

	function kit.char() -- character, humanoid, root; nothing while dead or missing
		local c = player.Character
		if not c then return end
		local hum, hrp = c:FindFirstChildOfClass("Humanoid"), c:FindFirstChild("HumanoidRootPart")
		if hum and hrp and hum.Health > 0 then return c, hum, hrp end
	end

	function kit.isKnocked(char) -- Zee Hood: <char>.BodyEffects["K.O"]
		local be = char:FindFirstChild("BodyEffects")
		if not be then
			local folder = workspace:FindFirstChild("Players")
			local m = folder and folder:FindFirstChild(char.Name)
			be = m and m:FindFirstChild("BodyEffects")
		end
		local ko = be and be:FindFirstChild("K.O")
		return (ko and ko:IsA("BoolValue") and ko.Value) or false
	end

	function kit.set(f, obj, prop, val) -- override a property; the original comes back when f turns off
		f.ov = f.ov or {}
		local rec = f.ov[obj]
		if not rec then
			rec = {}
			f.ov[obj] = rec
		end
		if rec[prop] == nil then rec[prop] = { obj[prop] } end
		obj[prop] = val
	end
	function kit.unset(f, obj)
		local rec = f.ov and f.ov[obj]
		if not rec then return end
		for prop, w in pairs(rec) do pcall(function() obj[prop] = w[1] end) end
		f.ov[obj] = nil
	end
	local function restore(f)
		if not f.ov then return end
		local all = {}
		for obj in pairs(f.ov) do all[#all + 1] = obj end
		for _, obj in ipairs(all) do kit.unset(f, obj) end
		f.ov = nil
	end

	---------------------------------------------------------------- pop-outs (a dimmed layer with a card)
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
		content:SetAttribute("Id", idPrefix .. "/" .. titleText)
		local layout = mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, content)
		mk("UIPadding", {
			PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12),
		}, content)
		mk("TextLabel", {
			Text = titleText, Font = Pal.Font, TextSize = 14, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, 0, 0, 20), LayoutOrder = 0,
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
			catcher.Visible, catcher.BackgroundTransparency = true, 1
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

	kit.connect(mainFrame:GetPropertyChangedSignal("Visible"), function()
		if not mainFrame.Visible and openPop then openPop.close() end
	end)

	-- the gear: a ring over four spokes (cheap: 6 instances instead of a traced outline)
	local function buildGear(parent)
		local g = { hover = false, open = false }
		local btn = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(26, 24),
		}, parent)
		local art = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(16, 16),
		}, btn)
		local parts = {}
		for i = 0, 3 do
			parts[i + 1] = mk("Frame", {
				BackgroundColor3 = Pal.Muted, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(20, 3), Rotation = i * 45, BackgroundTransparency = 0.45,
			}, art)
		end
		local ring = mk("Frame", {
			BackgroundColor3 = Pal.Sidebar, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(10, 10), ZIndex = 2,
		}, art)
		mk("UICorner", { CornerRadius = UDim.new(1, 0) }, ring)
		local line = mk("UIStroke", { Color = Pal.Muted, Thickness = 2, Transparency = 0.45 }, ring)
		function g.refresh()
			local lit = g.hover or g.open
			for i = 1, 4 do tw(parts[i], { BackgroundTransparency = lit and 0 or 0.45 }, 0.18) end
			tw(line, { Transparency = lit and 0 or 0.45 }, 0.18)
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
		g.btn = btn
		return g
	end

	---------------------------------------------------------------- rows
	local started = false
	function kit.section(name)
		local top = started and 12 or 0
		started = true
		local f = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 16 + top), LayoutOrder = nextRow() }, p)
		mk("TextLabel", {
			Text = string.upper(name), Font = Pal.Font, TextSize = 11, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(0, top), Size = UDim2.new(1, 0, 0, 16),
		}, f)
	end

	function kit.holder() -- an empty auto-sized frame in the panel (for files that build their own UI)
		return mk("Frame", {
			BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
			LayoutOrder = nextRow(),
		}, p)
	end

	function kit.button(name, fn)
		local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 30), LayoutOrder = nextRow() }, p)
		ui.button(h, name, fn)
	end

	function kit.feature(spec)
		local f = { spec = spec, o = {}, enabled = false, held = false, active = false, mode = "Always" }
		local pop
		if spec.opts then
			pop = newPop(spec.name)
			for _, op in ipairs(spec.opts) do
				local d, c = op.div or 1, pop.content
				f.o[op.key] = op.def
				local function cb(v)
					if op.t == "slider" then v = v / d end
					f.o[op.key] = v
					if spec.changed then pcall(spec.changed, f, op.key) end
				end
				if op.t == "slider" then
					ui.slider(c, op.name, op.min, op.max, math.floor(op.def * d + 0.5), cb)
				elseif op.t == "drop" then
					ui.dropdown(c, op.name, op.list, op.def, cb)
				elseif op.t == "check" then
					ui.checkbox(c, op.name, op.def, cb)
				elseif op.t == "color" then
					ui.colorPicker(c, op.name, op.def, cb)
				end
			end
		end

		local r = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24), LayoutOrder = nextRow() }, p)
		local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, pop and -32 or 0, 1, 0) }, r)
		h:SetAttribute("Id", idPrefix)
		local bind = spec.key and {
			key = spec.key, mode = spec.mode or "Toggle", onHold = function(down) f.held = down end,
		} or nil
		ui.checkbox(h, spec.name, false, function(on) f.enabled = on end, bind)

		if bind then -- the menu owns the keybind and does not expose its mode: read it from the key chip's label
			local chip
			for _, d in ipairs(h:GetDescendants()) do
				if d:IsA("TextButton") and MODES[d.Text:match("(%a+)$") or ""] then
					chip = d
					break
				end
			end
			if chip then
				local function read()
					local m = chip.Text:match("(%a+)$")
					if MODES[m or ""] then f.mode = m end
				end
				chip:GetPropertyChangedSignal("Text"):Connect(read)
				read()
			else
				warn("[Frost misc] keybind chip not found for " .. spec.name .. "; treating it as Always")
			end
		end

		if pop then
			local g = buildGear(r)
			pop.gear = g
			g.btn.MouseButton1Click:Connect(function() pop.toggle(g.btn) end)
		end
		feats[#feats + 1] = f
		return f
	end

	---------------------------------------------------------------- dispatcher
	local function setActive(f, on)
		f.active = on
		if not on then restore(f) end
		if f.spec.toggle then pcall(f.spec.toggle, f, on) end
	end
	local function run(kind, ...)
		for _, f in ipairs(feats) do
			local fn = f.active and f.spec[kind]
			if fn then
				local ok, err = pcall(fn, f, ...)
				if not ok and not f.warned then
					f.warned = true
					warn("[Frost misc] " .. f.spec.name .. ": " .. tostring(err))
				end
			end
		end
	end
	kit.connect(RunService.Heartbeat, function(dt)
		for _, f in ipairs(feats) do
			local on = f.enabled and (f.mode ~= "Hold" or f.held)
			if on ~= f.active then setActive(f, on) end
		end
		run("step", dt)
	end)
	kit.connect(RunService.Stepped, function(_, dt) run("pre", dt) end)

	---------------------------------------------------------------- check marks + cleanup
	-- the menu draws its tick as a text glyph; draw a centered one instead and fade it with the glyph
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
			local fr = mk("Frame", {
				BackgroundColor3 = Pal.Background, BackgroundTransparency = tick.TextTransparency,
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
				Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 13, 13), Rotation = math.deg(math.atan2(dy, dx)),
			}, art)
			mk("UICorner", { CornerRadius = UDim.new(1, 0) }, fr)
			parts[#parts + 1] = fr
		end
		line(5.5, 12.5, 10, 17)
		line(10, 17, 18.5, 7)
		tick:GetPropertyChangedSignal("TextTransparency"):Connect(function()
			for _, part in ipairs(parts) do part.BackgroundTransparency = tick.TextTransparency end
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
	function kit.done() -- call once after every row is built
		styleChecks(p)
		for _, pop in ipairs(pops) do styleChecks(pop.content) end
	end

	local function cleanup()
		if not running then return end
		running = false
		for _, f in ipairs(feats) do
			f.enabled = false
			if f.active then setActive(f, false) end
		end
		for _, fn in ipairs(cleanups) do pcall(fn) end
		for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
		table.clear(conns)
		for _, pop in ipairs(pops) do pcall(function() pop.content:FindFirstAncestorOfClass("TextButton"):Destroy() end) end
		if env and env[unloadKey] == cleanup then env[unloadKey] = nil end
	end
	if env then env[unloadKey] = cleanup end
	conns[#conns + 1] = gui.Destroying:Connect(cleanup) -- the menu has no unload hook for panel files

	return kit
end
