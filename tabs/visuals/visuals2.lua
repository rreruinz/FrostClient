--[[
	Frost Client - tabs/visuals/visuals2.lua   (RIGHT column of the Visuals tab)
	Extras in ONE compact panel with gear pop-outs (same layout as visuals1.lua / combat1.lua).
	  Overlay (executor Drawing library): tracers, skeleton, head dot, look lines, off-screen arrows, radar.
	  Screen: crosshair (+ center dot), field-of-view override, hold-to-zoom.
	  World (Lighting): fullbright with your own ambient color, no fog, forced time of day.

	Same rules as visuals1.lua:
	  * Overlay features show only while the Frost UI is hidden. The FOV override and zoom are also released while
	    the UI is open. The world features (Lighting) stay applied while the UI is open so the change is visible.
	  * Friendly players are calm blue and Target players calm red, overriding every color set here.
	  * Filter, team check, color mode, max distance and the override switch come from the Player ESP panel
	    (getgenv().FROST_VIS).
	  * Switching every feature off (or unloading the menu) disconnects the loop, removes every Drawing object,
	    restores the original FOV and puts every Lighting property back.
	Requires Drawing for the overlay features. Without it they are skipped (FOV, zoom and world still work) and a
	warning is printed once.
]]

---------------------------------------------------------------- UI kit (identical block in visuals1.lua and visuals2.lua)
-- Gear pop-outs, compact rows and a real color picker (saturation/value square, hue bar, hex and RGB fields).
-- Everything it creates lives inside the menu's Main window frame and goes away with it.
local function buildKit(ui, page, main, panelTitle, uiConns, saved)
	local TweenService = game:GetService("TweenService")
	local SoundService = game:GetService("SoundService")
	local UIS = game:GetService("UserInputService")
	local RunService = game:GetService("RunService")
	local GuiService = game:GetService("GuiService")
	local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)

	local menuGui = main:FindFirstAncestorOfClass("ScreenGui")
	local mainFrame = main:FindFirstAncestor("Main") or (menuGui and menuGui:FindFirstChild("Main"))
	if not mainFrame then return nil end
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

	-- colors and font are sampled from the menu itself, so theme / font switching keeps working
	local title = main:FindFirstChildOfClass("TextLabel")
	local mainStroke = mainFrame:FindFirstChildOfClass("UIStroke")
	local Pal = {
		Sidebar = main.BackgroundColor3,
		Background = mainFrame.BackgroundColor3,
		Stroke = mainStroke and mainStroke.Color or Color3.fromRGB(56, 65, 80),
		Muted = title and title.TextColor3 or Color3.fromRGB(139, 149, 165),
		Font = title and title.Font or Enum.Font.Gotham,
	}
	Pal.Text, Pal.SurfaceHi, Pal.Accent = Pal.Muted, Pal.Stroke, Pal.Muted -- replaced from real controls in K.finish
	local baseOrder = 0
	if title then
		baseOrder = title.LayoutOrder
		title.Visible = false -- the section headers carry the titles
	end

	local K = { Pal = Pal, mainFrame = mainFrame, menuGui = menuGui }
	local themed, pops = {}, {}
	local openPop = nil

	local clickSnd = SoundService:FindFirstChild("FrostClick")
	local function click()
		if clickSnd then SoundService:PlayLocalSound(clickSnd) end
	end

	---------------------------------------------------------------- color picker (pure helpers first)
	local PICK_W, PICK_H = 196, 226
	local picker = { isOpen = false, h = 0, s = 0, v = 1, drag = nil, cb = nil, default = nil }
	local pc = nil -- picker controls, built on first open

	local function to255(c)
		return math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5)
	end
	local function toHex(c)
		local r, g, b = to255(c)
		return string.format("#%02X%02X%02X", r, g, b)
	end
	local function parseHex(text)
		local s = text:gsub("[#%s]", "")
		if #s == 3 then s = s:gsub(".", "%0%0") end
		if #s ~= 6 or not s:match("^%x+$") then return nil end
		return Color3.fromRGB(tonumber(s:sub(1, 2), 16), tonumber(s:sub(3, 4), 16), tonumber(s:sub(5, 6), 16))
	end
	-- GetMouseLocation includes the top-bar inset; AbsolutePosition does not when the gui respects the inset
	local function mouseGui()
		local v = UIS:GetMouseLocation()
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
		if not UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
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
	uiConns[#uiConns + 1] = RunService.RenderStepped:Connect(dragStep)

	local function buildPicker()
		if pc then return end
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
		if not picker.isOpen then return end
		picker.isOpen, picker.drag, picker.cb = false, nil, nil
		tw(pc.catcher, { BackgroundTransparency = 1 }, 0.16)
		tw(pc.scale, { Scale = 0.8 }, 0.16)
		task.delay(0.17, function()
			if not picker.isOpen and pc then pc.catcher.Visible = false end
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

	function K.openPicker(anchor, titleText, color, cb, default)
		buildPicker()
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

	-- a label + swatch row; clicking the swatch opens the picker. key = remembered across a menu reload
	function K.colorRow(parent, name, initial, callback, key)
		local color = initial
		if key and saved[key] ~= nil then
			color = saved[key]
			callback(color)
		end
		local row = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 22) }, parent)
		local label = mk("TextLabel", {
			Text = name, Font = Pal.Font, TextSize = 13, TextColor3 = Pal.Text, BackgroundTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Left, Size = UDim2.new(1, -46, 1, 0),
		}, row)
		local sw = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = color, AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(38, 16),
		}, row)
		mk("UICorner", { CornerRadius = UDim.new(0, 4) }, sw)
		local stroke = mk("UIStroke", { Color = Pal.Stroke, Thickness = 1 }, sw)
		themed[#themed + 1] = function()
			label.TextColor3, label.Font, stroke.Color = Pal.Text, Pal.Font, Pal.Stroke
		end
		sw.MouseEnter:Connect(function() tw(stroke, { Color = Pal.Accent }, 0.12) end)
		sw.MouseLeave:Connect(function() tw(stroke, { Color = Pal.Stroke }, 0.12) end)
		sw.MouseButton1Click:Connect(function()
			click()
			K.openPicker(sw, name, color, function(c)
				color = c
				sw.BackgroundColor3 = c
				if key then saved[key] = c end
				callback(c)
			end, initial)
		end)
		return row
	end

	---------------------------------------------------------------- pop-outs: a dimmed layer over the window with a card that grows out of its gear
	local POP_W, POP_MAXH = 236, 440

	function K.pop(titleText)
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
			pop.headerFrame = h
		end

		local function place()
			if not pop.anchor then return end
			local ms = mainScale.Scale
			local a = (pop.anchor.AbsolutePosition - mainFrame.AbsolutePosition) / ms
			local sz = pop.anchor.AbsoluteSize / ms
			local mw, mh = mainFrame.Size.X.Offset, mainFrame.Size.Y.Offset
			local right = math.clamp(a.X + sz.X, math.min(POP_W + 6, mw - 6), math.max(POP_W + 6, mw - 6))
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

	uiConns[#uiConns + 1] = mainFrame:GetPropertyChangedSignal("Visible"):Connect(function()
		if not mainFrame.Visible then
			if openPop then openPop.close() end
			if picker.isOpen then picker.close() end
		end
	end)

	---------------------------------------------------------------- gear (same drawing as the menu's Settings icon)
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

	---------------------------------------------------------------- rows (one compact column inside the panel)
	local body = mk("Frame", {
		BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		LayoutOrder = baseOrder + 1,
	}, main)
	mk("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, body)
	K.body = body

	local order, started = 0, false
	local function nextRow()
		order = order + 1
		return order
	end

	function K.header(name) -- small caps title; extra air above every section but the first
		local top = started and 10 or 0
		started = true
		local f = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 16 + top), LayoutOrder = nextRow() }, body)
		mk("TextLabel", {
			Text = string.upper(name), Font = Pal.Font, TextSize = 11, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(0, top), Size = UDim2.new(1, 0, 0, 16),
		}, f)
	end

	-- a menu checkbox with an optional gear to its right; returns the holder (its key chip lives inside)
	function K.checkRow(name, default, callback, bind, pop)
		local r = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24), LayoutOrder = nextRow() }, body)
		local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, -32, 1, 0) }, r)
		h:SetAttribute("Id", page.frame.Name .. "/" .. panelTitle)
		ui.checkbox(h, name, default, callback, bind)
		if pop then
			local g = buildGear(r, true)
			pop.gear = g
			g.btn.MouseButton1Click:Connect(function() pop.toggle(g.btn) end)
		end
		return h
	end

	-- a row-shaped button (label + gear) that opens a pop-out
	function K.gearRow(name, pop)
		local r = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = Pal.SurfaceHi, BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 26), LayoutOrder = nextRow(),
		}, body)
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

	-- the key chip of a bound checkbox ("Z  Hold"); its label tells the keybind mode
	function K.findChip(holder)
		for _, d in ipairs(holder:GetDescendants()) do
			if d:IsA("TextButton") then
				local m = d.Text:match("(%a+)$")
				if m == "Hold" or m == "Toggle" or m == "Always" then return d end
			end
		end
		return nil
	end

	---------------------------------------------------------------- finishing passes
	-- call after every pop-out is filled and BEFORE the rows: samples Text / SurfaceHi / Accent from the menu's own
	-- dropdown and slider (samplePop must contain at least one of each, the dropdown before any checkbox)
	function K.finish(samplePop)
		for _, d in ipairs(samplePop.content:GetDescendants()) do
			if d:IsA("TextButton") and d.BackgroundTransparency == 0 then
				local current = d:FindFirstChildWhichIsA("TextLabel")
				if current and current.Text ~= "\u{2713}" then
					Pal.Text, Pal.SurfaceHi = current.TextColor3, d.BackgroundColor3
					break
				end
			end
		end
		for _, d in ipairs(samplePop.content:GetDescendants()) do
			if d:IsA("UIGradient") then
				local points = d.Color.Keypoints
				Pal.Accent = points[#points].Value
				break
			end
		end
		for _, p in ipairs(pops) do p.addHeader() end
		for _, p in ipairs(pops) do -- explicit order = creation order, so custom rows sit exactly where they were made
			local i = 0
			for _, c in ipairs(p.content:GetChildren()) do
				if c:IsA("GuiObject") then
					if c == p.headerFrame then
						c.LayoutOrder = 0
					else
						i = i + 1
						c.LayoutOrder = i
					end
				end
			end
		end
		for _, fn in ipairs(themed) do fn() end
	end

	-- check marks: the menu draws its tick as a text glyph (off-centre, thin). Each box gets a drawn tick instead,
	-- in the menu's Background color, that fades with the original glyph so every animation is kept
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
	function K.done() -- after the last row
		styleChecks(body)
		for _, p in ipairs(pops) do styleChecks(p.content) end
	end

	return K
end

return function(ui, page, panel)
	local Players = game:GetService("Players")
	local RunService = game:GetService("RunService")
	local Workspace = game:GetService("Workspace")
	local Lighting = game:GetService("Lighting")
	local UIS = game:GetService("UserInputService")
	local player = Players.LocalPlayer
	local genv = getgenv()
	local rgb = Color3.fromRGB
	local WHITE = Color3.new(1, 1, 1)
	local uiConns = {}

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
	V.ColorMode = V.ColorMode or "Custom"
	V.RainbowSpeed = V.RainbowSpeed or 0.25
	if type(V.Saved) ~= "table" then V.Saved = {} end -- picked colors, kept while the game session lives

	local guiRef
	function V.UiHidden()
		-- exact when the menu publishes the flag; otherwise the Main window frame found by the panel code
		local flag = genv.FROST_UI_VISIBLE
		if type(flag) == "boolean" then return not flag end
		local mf = V.MainFrame
		if typeof(mf) == "Instance" and mf.Parent then return not mf.Visible end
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
	function V.Rainbow()
		return Color3.fromHSV((os.clock() * V.RainbowSpeed) % 1, 0.75, 1)
	end
	-- status override first, then the shared color mode (custom / team / rainbow), then the element's own color
	function V.PlayerColor(plr, base)
		local st = V.StatusColor(plr, nil)
		if st then return st end
		local m = V.ColorMode
		if m == "Rainbow" then return V.Rainbow() end
		if m == "Team Color" and plr.Team ~= nil then return plr.TeamColor.Color end
		return base
	end
	function V.Passes(plr)
		if V.TeamCheck and plr ~= player and plr.Team ~= nil and plr.Team == player.Team then return false end
		local f, st = V.Filter, V.Status(plr)
		if f == "Marked only" then return st ~= nil end
		if f == "Targets only" then return st == "Target" end
		if f == "Hide Friendly" then return st ~= "Friendly" end
		return true
	end

	if type(V.Extras) == "table" then pcall(V.Extras.Unload or V.Extras.Stop) end -- replace an older copy

	---------------------------------------------------------------- settings
	local S = {
		Tracers = false, TracerOrigin = "Bottom", TracerTarget = "Root", TracerThickness = 1, TracerColor = rgb(216, 126, 157),
		Skeleton = false, SkeletonThickness = 1, SkeletonColor = WHITE,
		HeadDot = false, HeadDotFilled = false, HeadDotColor = rgb(216, 126, 157),
		LookLines = false, LookLength = 8, LookThickness = 1, LookColor = rgb(216, 126, 157),
		Arrows = false, ArrowRadius = 35, ArrowSize = 14, ArrowFilled = true, ArrowColor = rgb(216, 126, 157),
		Radar = false, RadarSize = 70, RadarRange = 300, RadarX = 11, RadarY = 24, RadarRotate = true,
		RadarBgAlpha = 55, RadarBg = rgb(18, 22, 30), RadarBorder = rgb(216, 126, 157), RadarDot = rgb(216, 126, 157),
		Crosshair = false, CrosshairSize = 8, CrosshairGap = 4, CrosshairThickness = 1, CrosshairDot = false,
		CrosshairColor = WHITE,
		FOVOn = false, FOV = 90,
		ZoomOn = false, ZoomFOV = 30, ZoomSmooth = true,
		Fullbright = false, Brightness = 2, Ambient = rgb(150, 150, 150),
		NoFog = false, TimeOn = false, ClockTime = 14,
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

	local pool, cross, radar = {}, {}, {}
	local crossDot = nil
	local conn, fovOrig, fovCur
	local zoomHeld, zoomChip, zoomModeName = false, nil, "Hold"

	local function hideDraw(d) -- everything except the radar dot
		if d.tracer then d.tracer.Visible = false end
		if d.dot then d.dot.Visible = false end
		if d.arrow then d.arrow.Visible = false end
		if d.look then d.look.Visible = false end
		for _, l in ipairs(d.bones) do l.Visible = false end
	end
	local function hideAll(d)
		hideDraw(d)
		if d.rdot then d.rdot.Visible = false end
	end

	local function destroyDraw(d)
		removeDraw(d.tracer)
		removeDraw(d.dot)
		removeDraw(d.arrow)
		removeDraw(d.look)
		removeDraw(d.rdot)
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

	local function clampSafe(v, lo, hi)
		if hi < lo then return lo end
		return math.clamp(v, lo, hi)
	end

	-- radar frame (background, border, own marker, heading tick). Returns the geometry the players are drawn with.
	local function updateRadar(cam, vp, show)
		if not show then
			for _, o in pairs(radar) do o.Visible = false end
			return nil
		end
		radar.bg = radar.bg or newDraw("Circle", { NumSides = 48, Filled = true, Thickness = 1 })
		radar.border = radar.border or newDraw("Circle", { NumSides = 48, Filled = false, Thickness = 1, Transparency = 1 })
		radar.me = radar.me or newDraw("Circle", { NumSides = 12, Filled = true, Radius = 3, Thickness = 1, Transparency = 1 })
		radar.tick = radar.tick or newDraw("Line", { Thickness = 1, Transparency = 1 })
		if not (radar.bg and radar.border and radar.me and radar.tick) then return nil end

		local radius = S.RadarSize
		local center = Vector2.new(
			clampSafe(vp.X * S.RadarX / 100, radius + 4, vp.X - radius - 4),
			clampSafe(vp.Y * S.RadarY / 100, radius + 4, vp.Y - radius - 4)
		)
		-- camera heading on the ground plane
		local look = cam.CFrame.LookVector
		local f = Vector3.new(look.X, 0, look.Z)
		if f.Magnitude < 1e-3 then
			local up = cam.CFrame.UpVector
			f = Vector3.new(up.X, 0, up.Z)
		end
		if f.Magnitude < 1e-3 then f = Vector3.new(0, 0, -1) end
		f = f.Unit
		local fwd, right, tick
		if S.RadarRotate then -- heading always points up; right = forward x up on the ground plane
			fwd, right = f, Vector3.new(-f.Z, 0, f.X)
			tick = Vector2.new(0, -1)
		else -- north (-Z) up, east (+X) right
			fwd, right = Vector3.new(0, 0, -1), Vector3.new(1, 0, 0)
			tick = Vector2.new(f.X, f.Z)
		end

		radar.bg.Position, radar.bg.Radius, radar.bg.Color = center, radius, S.RadarBg
		radar.bg.Transparency = S.RadarBgAlpha / 100
		radar.border.Position, radar.border.Radius, radar.border.Color = center, radius, S.RadarBorder
		radar.me.Position, radar.me.Color = center, WHITE
		radar.tick.From, radar.tick.To, radar.tick.Color = center, center + tick * (radius * 0.4), WHITE
		for _, o in pairs(radar) do o.Visible = true end

		local lchar = player.Character
		local lroot = lchar and lchar:FindFirstChild("HumanoidRootPart")
		return {
			center = center, radius = radius, scale = radius / math.max(S.RadarRange, 1),
			origin = lroot and lroot.Position or cam.CFrame.Position, fwd = fwd, right = right,
		}
	end

	local function updatePlayer(plr, d, cam, vp, center, origin, rd)
		local char = plr.Character
		if char ~= d.char then
			d.char, d.hrp, d.hum, d.head, d.joints, d.jointsAt = char, nil, nil, nil, nil, 0
		end
		if not char or not V.Passes(plr) then return hideAll(d) end
		if not (d.hrp and d.hrp.Parent == char) then d.hrp = char:FindFirstChild("HumanoidRootPart") end
		if not (d.hum and d.hum.Parent == char) then d.hum = char:FindFirstChildOfClass("Humanoid") end
		if not (d.head and d.head.Parent == char) then d.head = char:FindFirstChild("Head") end
		local hrp, hum = d.hrp, d.hum
		if not hrp or not hum or hum.Health <= 0 then return hideAll(d) end

		-- radar dot: has its own range, so it ignores the shared max distance
		if rd then
			local rel = hrp.Position - rd.origin
			local v2 = Vector2.new(rel:Dot(rd.right), -rel:Dot(rd.fwd)) * rd.scale
			local lim = rd.radius - 4
			if v2.Magnitude > lim then v2 = v2.Unit * lim end -- farther players sit on the edge
			if not d.rdot then
				d.rdot = newDraw("Circle", { NumSides = 12, Filled = true, Radius = 3, Thickness = 1, Transparency = 1 })
			end
			local c = d.rdot
			if c then
				c.Position = rd.center + v2
				c.Color = V.PlayerColor(plr, S.RadarDot)
				c.Visible = true
			end
		elseif d.rdot then
			d.rdot.Visible = false
		end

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
				l.Color = V.PlayerColor(plr, S.TracerColor)
				l.Visible = true
			end
		elseif d.tracer then
			d.tracer.Visible = false
		end

		-- off-screen arrow
		if S.Arrows and not onScreen then
			if not d.arrow then d.arrow = newDraw("Triangle", { Thickness = 1, Transparency = 1 }) end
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
				t.Filled = S.ArrowFilled
				t.Color = V.PlayerColor(plr, S.ArrowColor)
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
				if not d.dot then d.dot = newDraw("Circle", { NumSides = 24, Thickness = 1, Transparency = 1 }) end
				local c = d.dot
				if c then
					local ppu = vp.Y / (2 * hv.Z * math.tan(math.rad(cam.FieldOfView) / 2))
					c.Position = Vector2.new(hv.X, hv.Y)
					c.Radius = math.clamp(d.head.Size.Y * 0.5 * ppu, 2, 60)
					c.Filled = S.HeadDotFilled
					c.Color = V.PlayerColor(plr, S.HeadDotColor)
					c.Visible = true
					dotShown = true
				end
			end
		end
		if not dotShown and d.dot then d.dot.Visible = false end

		-- look line: from the head, forward
		local lookShown = false
		if S.LookLines and d.head then
			local a = d.head.Position
			local b = a + d.head.CFrame.LookVector * S.LookLength
			local va, vb = cam:WorldToViewportPoint(a), cam:WorldToViewportPoint(b)
			if va.Z > 0 and vb.Z > 0 then
				if not d.look then d.look = newDraw("Line", { Transparency = 1 }) end
				local l = d.look
				if l then
					l.From, l.To = Vector2.new(va.X, va.Y), Vector2.new(vb.X, vb.Y)
					l.Thickness = S.LookThickness
					l.Color = V.PlayerColor(plr, S.LookColor)
					l.Visible = true
					lookShown = true
				end
			end
		end
		if not lookShown and d.look then d.look.Visible = false end

		-- skeleton
		local used = 0
		if S.Skeleton then
			local now = os.clock()
			if not d.joints or now - d.jointsAt > 1 then
				d.joints = buildJoints(char, hum)
				d.jointsAt = now
			end
			local color = V.PlayerColor(plr, S.SkeletonColor)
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
			if crossDot then crossDot.Visible = false end
			return
		end
		if #cross == 0 then
			for _ = 1, 4 do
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
		if S.CrosshairDot then
			crossDot = crossDot or newDraw("Circle", { NumSides = 12, Filled = true, Radius = 1.5, Thickness = 1, Transparency = 1 })
			if crossDot then
				crossDot.Position = Vector2.new(cx, cy)
				crossDot.Color = S.CrosshairColor
				crossDot.Visible = true
			end
		elseif crossDot then
			crossDot.Visible = false
		end
	end

	---------------------------------------------------------------- field of view + zoom
	local function zoomMode() -- the checkbox owns the keybind; its mode is read from the key chip's label ("Z  Hold")
		if zoomChip and zoomChip.Parent then
			local m = zoomChip.Text:match("(%a+)$")
			if m == "Hold" or m == "Toggle" or m == "Always" then zoomModeName = m end
		end
		return zoomModeName
	end

	-- FOV override / zoom: held only while the UI is hidden, original restored otherwise. Smoothing runs on our own
	-- value (fovCur) because games that reset FieldOfView every frame would otherwise restart the ease each frame.
	local function applyFov(cam, active, dt)
		local zoomActive = S.ZoomOn and active and (zoomMode() ~= "Hold" or zoomHeld)
		local want = nil
		if zoomActive then
			want = S.ZoomFOV
		elseif S.FOVOn and active then
			want = S.FOV
		end
		local restoring = false
		if not want and fovOrig and active and S.ZoomSmooth and fovCur and math.abs(fovCur - fovOrig) > 0.05 then
			want, restoring = fovOrig, true -- ease back to the original instead of snapping
		end
		if want then
			if not fovOrig then
				fovOrig = cam.FieldOfView
				fovCur = fovOrig
			end
			if S.ZoomSmooth then
				fovCur = fovCur + (want - fovCur) * math.min(1, dt * 14)
				if math.abs(want - fovCur) < 0.05 then fovCur = want end
			else
				fovCur = want
			end
			if cam.FieldOfView ~= fovCur then cam.FieldOfView = fovCur end
			if restoring and fovCur == fovOrig then
				fovOrig, fovCur = nil, nil
			end
		elseif fovOrig then
			cam.FieldOfView = fovOrig
			fovOrig, fovCur = nil, nil
		end
	end

	---------------------------------------------------------------- world (Lighting)
	-- every property is saved the first time a feature touches it and put back when that feature turns off
	local worldSaved = {}
	local atmos, atmosAt = {}, 0
	local function worldSet(feature, inst, prop, value)
		local bucket = worldSaved[feature]
		if not bucket then
			bucket = {}
			worldSaved[feature] = bucket
		end
		local per = bucket[inst]
		if not per then
			per = {}
			bucket[inst] = per
		end
		if per[prop] == nil then per[prop] = inst[prop] end
		inst[prop] = value
	end
	local function worldRestore(feature)
		local bucket = worldSaved[feature]
		if not bucket then return end
		worldSaved[feature] = nil
		for inst, per in pairs(bucket) do
			for prop, value in pairs(per) do
				pcall(function() inst[prop] = value end)
			end
		end
	end

	local function applyWorld()
		if S.Fullbright then
			worldSet("fb", Lighting, "Brightness", S.Brightness)
			worldSet("fb", Lighting, "GlobalShadows", false)
			worldSet("fb", Lighting, "Ambient", S.Ambient)
			worldSet("fb", Lighting, "OutdoorAmbient", S.Ambient)
		else
			worldRestore("fb")
		end
		if S.NoFog then
			if os.clock() >= atmosAt then
				atmosAt = os.clock() + 1
				table.clear(atmos)
				for _, c in ipairs(Lighting:GetChildren()) do
					if c:IsA("Atmosphere") then atmos[#atmos + 1] = c end
				end
			end
			worldSet("fog", Lighting, "FogEnd", 1e6)
			for _, a in ipairs(atmos) do
				if a.Parent then
					worldSet("fog", a, "Density", 0)
					worldSet("fog", a, "Haze", 0)
				end
			end
		else
			worldRestore("fog")
		end
		if S.TimeOn then
			worldSet("time", Lighting, "ClockTime", S.ClockTime)
		else
			worldRestore("time")
		end
	end

	---------------------------------------------------------------- loop
	local function anyOn()
		return S.Tracers or S.Skeleton or S.HeadDot or S.LookLines or S.Arrows or S.Radar or S.Crosshair
			or S.FOVOn or S.ZoomOn or S.Fullbright or S.NoFog or S.TimeOn
	end

	local function shutdown()
		if conn then
			conn:Disconnect()
			conn = nil
		end
		for _, d in pairs(pool) do destroyDraw(d) end
		table.clear(pool)
		for _, l in ipairs(cross) do removeDraw(l) end
		table.clear(cross)
		removeDraw(crossDot)
		crossDot = nil
		for k, o in pairs(radar) do
			removeDraw(o)
			radar[k] = nil
		end
		zoomHeld = false
		local cam = Workspace.CurrentCamera
		if fovOrig and cam then cam.FieldOfView = fovOrig end
		fovOrig, fovCur = nil, nil
		for feature in pairs(worldSaved) do worldRestore(feature) end
	end

	local function step(dt)
		local cam = Workspace.CurrentCamera
		if not cam then return end
		local active = V.UiHidden()

		applyFov(cam, active, dt)
		applyWorld()

		if not hasDrawing then
			if not warned and (S.Tracers or S.Skeleton or S.HeadDot or S.LookLines or S.Arrows or S.Radar or S.Crosshair) then
				warned = true
				warn("Frost Visuals: Drawing is not available in this executor, overlay extras are disabled")
			end
			return
		end

		local vp = cam.ViewportSize
		local center = Vector2.new(vp.X / 2, vp.Y / 2)
		updateCrosshair(vp, active and S.Crosshair)
		local rd = updateRadar(cam, vp, active and S.Radar)

		local wantPlayers = active and (S.Tracers or S.Skeleton or S.HeadDot or S.LookLines or S.Arrows or S.Radar)
		local origin = wantPlayers and tracerOrigin(vp) or center
		for plr, d in pairs(pool) do
			if not plr.Parent then
				destroyDraw(d)
				pool[plr] = nil
			elseif not wantPlayers then
				hideAll(d)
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
				local ok, err = pcall(updatePlayer, plr, d, cam, vp, center, origin, rd)
				if not ok then
					hideAll(d)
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

	local function unload()
		shutdown()
		for _, c in ipairs(uiConns) do pcall(function() c:Disconnect() end) end
		table.clear(uiConns)
	end

	V.Extras = { Settings = S, Stop = shutdown, Unload = unload }

	---------------------------------------------------------------- UI
	local main = ui.panel(page, 2, "Extras") -- the pre-made right panel: the one background
	local K = buildKit(ui, page, main, "Extras", uiConns, V.Saved)
	if not K then
		warn("[Frost Visuals] menu window frame not found: gear pop-outs need it. Extras menu not built.")
		return
	end
	V.MainFrame = K.mainFrame
	if K.menuGui then uiConns[#uiConns + 1] = K.menuGui.Destroying:Connect(unload) end

	local function set(key)
		return function(v) S[key] = v end
	end
	local function color(parent, name, key, savedKey)
		K.colorRow(parent, name, S[key], set(key), savedKey)
	end
	local function toggleRow(name, key, pop, bind)
		return K.checkRow(name, S[key], function(on)
			S[key] = on
			refresh()
		end, bind, pop)
	end

	-------- pop-out contents (built once; the menu's own controls, so config save/load covers them)
	local tracerPop = K.pop("Tracers") -- first control must be a dropdown, then a slider: the palette is sampled here
	ui.dropdown(tracerPop.content, "Origin", { "Bottom", "Center", "Top", "Mouse" }, "Bottom", set("TracerOrigin"))
	ui.dropdown(tracerPop.content, "Target", { "Root", "Head" }, "Root", set("TracerTarget"))
	ui.slider(tracerPop.content, "Thickness", 1, 4, 1, set("TracerThickness"))
	color(tracerPop.content, "Tracer Color", "TracerColor", "ext.tracer")

	local skelPop = K.pop("Skeleton")
	ui.slider(skelPop.content, "Thickness", 1, 4, 1, set("SkeletonThickness"))
	color(skelPop.content, "Skeleton Color", "SkeletonColor", "ext.skeleton")

	local dotPop = K.pop("Head Dot")
	ui.checkbox(dotPop.content, "Filled", false, set("HeadDotFilled"))
	color(dotPop.content, "Dot Color", "HeadDotColor", "ext.headdot")

	local lookPop = K.pop("Look Lines")
	ui.slider(lookPop.content, "Length (studs)", 2, 30, S.LookLength, set("LookLength"))
	ui.slider(lookPop.content, "Thickness", 1, 4, 1, set("LookThickness"))
	color(lookPop.content, "Line Color", "LookColor", "ext.look")

	local arrowPop = K.pop("Off-screen Arrows")
	ui.slider(arrowPop.content, "Radius", 10, 48, S.ArrowRadius, set("ArrowRadius"))
	ui.slider(arrowPop.content, "Size", 8, 30, S.ArrowSize, set("ArrowSize"))
	ui.checkbox(arrowPop.content, "Filled", true, set("ArrowFilled"))
	color(arrowPop.content, "Arrow Color", "ArrowColor", "ext.arrow")

	local radarPop = K.pop("Radar")
	ui.slider(radarPop.content, "Size", 40, 140, S.RadarSize, set("RadarSize"))
	ui.slider(radarPop.content, "Range (studs)", 50, 1000, S.RadarRange, set("RadarRange"))
	ui.slider(radarPop.content, "Position X (%)", 0, 100, S.RadarX, set("RadarX"))
	ui.slider(radarPop.content, "Position Y (%)", 0, 100, S.RadarY, set("RadarY"))
	ui.slider(radarPop.content, "Background Opacity", 0, 100, S.RadarBgAlpha, set("RadarBgAlpha"))
	ui.checkbox(radarPop.content, "Rotate With Camera", true, set("RadarRotate"))
	color(radarPop.content, "Dot Color", "RadarDot", "ext.radarDot")
	color(radarPop.content, "Background Color", "RadarBg", "ext.radarBg")
	color(radarPop.content, "Border Color", "RadarBorder", "ext.radarBorder")

	local crossPop = K.pop("Crosshair")
	ui.slider(crossPop.content, "Size", 2, 30, S.CrosshairSize, set("CrosshairSize"))
	ui.slider(crossPop.content, "Gap", 0, 20, S.CrosshairGap, set("CrosshairGap"))
	ui.slider(crossPop.content, "Thickness", 1, 4, 1, set("CrosshairThickness"))
	ui.checkbox(crossPop.content, "Center Dot", false, set("CrosshairDot"))
	color(crossPop.content, "Crosshair Color", "CrosshairColor", "ext.cross")

	local fovPop = K.pop("Field of View")
	ui.slider(fovPop.content, "Field of View", 30, 120, S.FOV, set("FOV"))

	local zoomPop = K.pop("Zoom")
	ui.slider(zoomPop.content, "Zoom Field of View", 5, 70, S.ZoomFOV, set("ZoomFOV"))
	ui.checkbox(zoomPop.content, "Smooth Zoom", true, set("ZoomSmooth"))

	local fullPop = K.pop("Fullbright")
	ui.slider(fullPop.content, "Brightness", 1, 10, S.Brightness, set("Brightness"))
	color(fullPop.content, "Ambient Color", "Ambient", "ext.ambient")

	local timePop = K.pop("Time of Day")
	ui.slider(timePop.content, "Clock Time", 0, 24, S.ClockTime, set("ClockTime"))

	K.finish(tracerPop)

	-------- rows: one compact column
	K.header("Overlay")
	toggleRow("Tracers", "Tracers", tracerPop)
	toggleRow("Skeleton", "Skeleton", skelPop)
	toggleRow("Head Dot", "HeadDot", dotPop)
	toggleRow("Look Lines", "LookLines", lookPop)
	toggleRow("Off-screen Arrows", "Arrows", arrowPop)
	toggleRow("Radar", "Radar", radarPop)

	K.header("Screen")
	toggleRow("Crosshair", "Crosshair", crossPop)
	toggleRow("Custom FOV", "FOVOn", fovPop)
	local zoomHolder = toggleRow("Zoom", "ZoomOn", zoomPop, {
		key = Enum.KeyCode.Z, mode = "Hold",
		onHold = function(down) zoomHeld = down end,
	})
	zoomChip = K.findChip(zoomHolder)
	if not zoomChip then warn("[Frost Visuals] zoom keybind chip not found; assuming Hold mode.") end

	K.header("World")
	toggleRow("Fullbright", "Fullbright", fullPop)
	toggleRow("No Fog", "NoFog")
	toggleRow("Force Time", "TimeOn", timePop)

	K.done()
end
