-- tabs/world/world2.lua : weather, skybox, clouds, water, map look and sound
local ui, page = ...
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local rgb = Color3.fromRGB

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
	-- GetMouseLocation and AbsolutePosition can differ by the top-bar inset, and which way depends on the gui parent and
	-- executor. So the offset is measured instead of assumed: every swatch click happens inside the swatch's rectangle,
	-- and the one candidate offset that puts the cursor inside that rectangle is the right one.
	local mouseOff = nil
	local function calibrate(obj)
		local m = UIS:GetMouseLocation()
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
		local v = UIS:GetMouseLocation()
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
			calibrate(sw)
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

-- Each frame the active features say what they want. Anything no longer wanted goes back to its old value.
local features, saved, made = {}, {}, {}
local want, used, loop

local function write(inst, prop, value)
	if not inst then return end
	want[inst] = want[inst] or {}
	want[inst][prop] = value
end
local function own(class, parent) -- an object this file creates, removed when unused
	used[class] = true
	local obj = made[class]
	if not obj or obj.Parent ~= parent then
		if obj then obj:Destroy() end
		obj = Instance.new(class)
		obj.Name = "FrostFx"
		obj.Parent = parent
		made[class] = obj
	end
	return obj
end
local function target(class, parent) -- the game's own object if it has one, otherwise ours
	for _, child in ipairs(parent:GetChildren()) do
		if child.ClassName == class and child.Name ~= "FrostFx" then return child end
	end
	return own(class, parent)
end

local function step(dt)
	want, used = {}, {}
	for _, f in ipairs(features) do
		if f.on then f.run(dt) end
	end
	for inst, props in pairs(saved) do
		for prop, old in pairs(props) do
			if not (want[inst] and want[inst][prop] ~= nil) then
				pcall(function() inst[prop] = old end)
				props[prop] = nil
			end
		end
	end
	for inst, props in pairs(want) do
		saved[inst] = saved[inst] or {}
		for prop, value in pairs(props) do
			pcall(function()
				if saved[inst][prop] == nil then saved[inst][prop] = inst[prop] end
				if inst[prop] ~= value then inst[prop] = value end
			end)
		end
	end
	for class, obj in pairs(made) do
		if not used[class] then
			saved[obj] = nil
			obj:Destroy()
			made[class] = nil
		end
	end
end


local genv = getgenv()
if type(genv.FROST_VIS) ~= "table" then genv.FROST_VIS = {} end
if type(genv.FROST_VIS.Saved) ~= "table" then genv.FROST_VIS.Saved = {} end
local uiConns = {}
local main = ui.panel(page, 2, "Environment")
local K = buildKit(ui, page, main, "Environment", uiConns, genv.FROST_VIS.Saved)
if not K then return warn("[Frost World] menu window frame not found") end
if K.menuGui then
	uiConns[#uiConns + 1] = K.menuGui.Destroying:Connect(function()
		for _, c in ipairs(uiConns) do c:Disconnect() end
	end)
end

local v = {} -- current slider / color / dropdown values
local function slider(pop, key, name, min, max, default)
	v[key] = default
	ui.slider(pop.content, name, min, max, default, function(x) v[key] = x end)
end
local function choice(pop, key, name, options, default, changed)
	v[key] = default
	ui.dropdown(pop.content, name, options, default, function(x)
		v[key] = x
		if changed then changed() end
	end)
end
local function color(pop, key, name, default, changed)
	v[key] = default
	K.colorRow(pop.content, name, default, function(x)
		v[key] = x
		if changed then changed() end
	end, "world." .. key)
end

local function toggle(name, run, pop)
	local f = { on = false, run = run }
	table.insert(features, f) -- later rows win over earlier ones
	K.checkRow(name, false, function(on)
		f.on = on
		local any = false
		for _, other in ipairs(features) do any = any or other.on end
		if any and not loop then
			loop = RunService.RenderStepped:Connect(step)
		elseif not any and loop then
			loop:Disconnect()
			loop = nil
		end
		step(0)
	end, nil, pop)
end

local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local terrain = workspace.Terrain
local WEATHER = { -- texture, size, speed, lifetime, rate multiplier, color, stretch
	Snow = { "sparkles_main", 0.35, 9, 7, 1, rgb(255, 255, 255), 0 },
	Rain = { "sparkles_main", 0.6, 70, 1.4, 4, rgb(175, 200, 235), 2.5 },
	Ash = { "smoke_main", 0.25, 5, 10, 0.6, rgb(90, 90, 95), 0 },
	Fireflies = { "sparkles_main", 0.3, 2, 12, 0.2, rgb(215, 255, 120), 0 },
	Embers = { "fire_main", 0.3, 4, 10, 0.5, rgb(255, 150, 60), 0 },
}
v.skyId = ""
local refreshMaterial, refreshMapColor

local weatherPop = K.pop("Weather")
choice(weatherPop, "weather", "Weather Type", { "Snow", "Rain", "Ash", "Fireflies", "Embers" }, "Snow")
slider(weatherPop, "amount", "Amount", 10, 500, 150)
slider(weatherPop, "wind", "Wind", -30, 30, 0)
local skyPop = K.pop("Sky")
slider(skyPop, "stars", "Stars", 0, 5000, 3000)
slider(skyPop, "sun", "Sun Size", 0, 60, 21)
slider(skyPop, "moon", "Moon Size", 0, 60, 11)
ui.checkbox(skyPop.content, "Hide Sun and Moon", false, function(on) v.hideBodies = on end)
ui.textbox(skyPop.content, "Sky image ID, then Enter", function(text) v.skyId = text:match("%d+") or "" end)
local cloudPop = K.pop("Clouds")
slider(cloudPop, "cover", "Cloud Cover", 0, 100, 60)
slider(cloudPop, "thick", "Cloud Density", 0, 100, 30)
color(cloudPop, "cloudColor", "Cloud Color", rgb(222, 228, 235))
local waterPop = K.pop("Water")
color(waterPop, "water", "Water Color", rgb(120, 160, 220))
slider(waterPop, "waveSize", "Wave Size", 0, 100, 15)
slider(waterPop, "waveSpeed", "Wave Speed", 0, 100, 10)
slider(waterPop, "clear", "Water Clarity", 0, 100, 30)
slider(waterPop, "reflect", "Reflection", 0, 100, 100)
local matPop = K.pop("Map Material")
choice(matPop, "material", "Material", { "SmoothPlastic", "Neon", "Ice", "Glass", "ForceField", "Wood" }, "SmoothPlastic",
	function() if refreshMaterial then refreshMaterial() end end)
local mapPop = K.pop("Map Color")
color(mapPop, "mapColor", "Map Color", rgb(132, 177, 168), function() if refreshMapColor then refreshMapColor() end end)
K.finish(weatherPop)

K.header("Sky and Weather")
toggle("Weather", function()
	local camera = workspace.CurrentCamera
	local part = own("Part", camera)
	part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch = true, false, false, false
	part.Transparency, part.Size = 1, Vector3.new(100, 1, 100)
	part.CFrame = CFrame.new(camera.CFrame.Position + Vector3.new(0, 35, 0))
	local e = part:FindFirstChildOfClass("ParticleEmitter") or Instance.new("ParticleEmitter", part)
	local w = WEATHER[v.weather]
	e.Texture = "rbxasset://textures/particles/" .. w[1] .. ".dds"
	e.Size = NumberSequence.new(w[2])
	e.Speed = NumberRange.new(w[3] * 0.8, w[3] * 1.2)
	e.Lifetime = NumberRange.new(w[4])
	e.Rate = v.amount * w[5]
	e.Color = ColorSequence.new(w[6])
	e.Squash = NumberSequence.new(w[7])
	e.Orientation = w[7] > 0 and Enum.ParticleOrientation.VelocityParallel or Enum.ParticleOrientation.FacingCamera
	e.EmissionDirection = Enum.NormalId.Bottom
	e.LightEmission = 0.6
	e.Acceleration = Vector3.new(v.wind, 0, 0)
end, weatherPop)
toggle("Custom Sky", function()
	local sky = target("Sky", Lighting)
	write(sky, "StarCount", v.stars)
	write(sky, "SunAngularSize", v.sun)
	write(sky, "MoonAngularSize", v.moon)
	write(sky, "CelestialBodiesShown", not v.hideBodies)
	if v.skyId ~= "" then
		for _, face in ipairs({ "Bk", "Dn", "Ft", "Lf", "Rt", "Up" }) do
			write(sky, "Skybox" .. face, "rbxassetid://" .. v.skyId)
		end
	end
end, skyPop)
toggle("Clouds", function()
	local c = target("Clouds", terrain)
	write(c, "Enabled", true)
	write(c, "Cover", v.cover / 100)
	write(c, "Density", v.thick / 100)
	write(c, "Color", v.cloudColor)
end, cloudPop)

K.header("Terrain")
toggle("Custom Water", function()
	write(terrain, "WaterColor", v.water)
	write(terrain, "WaterWaveSize", v.waveSize / 100)
	write(terrain, "WaterWaveSpeed", v.waveSpeed)
	write(terrain, "WaterTransparency", v.clear / 100)
	write(terrain, "WaterReflectance", v.reflect / 100)
end, waterPop)

-- Sweeps change many objects once, remember the old values, and undo them when switched off
local function sweep(name, roots, change, pop)
	local old, links = {}, {}
	local function set(obj, prop, value)
		old[obj] = old[obj] or {}
		if old[obj][prop] == nil then old[obj][prop] = obj[prop] end
		obj[prop] = value
	end
	local function visit(obj)
		if obj.Name:match("^Frost") or (obj.Parent and obj.Parent.Name == "FrostFx") then return end
		local model = obj:FindFirstAncestorOfClass("Model")
		if model and model:FindFirstChildOfClass("Humanoid") then return end -- leave players and NPCs alone
		pcall(change, obj, set)
	end
	local active = false
	K.checkRow(name, false, function(on)
		active = on
		if on then
			for _, root in ipairs(roots) do
				for _, obj in ipairs(root:GetDescendants()) do visit(obj) end
				table.insert(links, root.DescendantAdded:Connect(visit))
			end
		else
			for _, link in ipairs(links) do link:Disconnect() end
			for obj, props in pairs(old) do
				for prop, value in pairs(props) do pcall(function() obj[prop] = value end) end
			end
			table.clear(links)
			table.clear(old)
		end
	end, nil, pop)
	return function() -- re-apply after a pop-out value changes
		if not active then return end
		for obj in pairs(old) do pcall(change, obj, set) end
	end
end

K.header("Map")
refreshMaterial = sweep("Override Material", { workspace }, function(obj, set)
	if obj:IsA("BasePart") and not obj:IsA("Terrain") then set(obj, "Material", Enum.Material[v.material]) end
end, matPop)
refreshMapColor = sweep("Override Map Color", { workspace }, function(obj, set)
	if obj:IsA("BasePart") and not obj:IsA("Terrain") then set(obj, "Color", v.mapColor) end
end, mapPop)
sweep("Hide Textures", { workspace }, function(obj, set)
	if obj:IsA("Texture") then set(obj, "Transparency", 1) end
end)
sweep("Hide Particles", { workspace }, function(obj, set)
	if obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Smoke") or obj:IsA("Fire")
		or obj:IsA("Sparkles") then
		set(obj, "Enabled", false)
	end
end)
sweep("Disable Game Effects", { Lighting, workspace }, function(obj, set)
	if obj:IsA("PostEffect") and obj.Name ~= "FrostFx" then set(obj, "Enabled", false) end
end)
sweep("Mute Game Sounds", { workspace, SoundService }, function(obj, set)
	if obj:IsA("Sound") then set(obj, "Volume", 0) end
end)
K.done()
