--[[
	Frost Client - tabs/visuals/visuals1.lua   (LEFT column of the Visuals tab)
	Player ESP in ONE compact panel. Rows with a gear open a pop-out with that feature's options, so the page
	barely scrolls. Every color is picked with the pop-out color picker (square + hue bar + hex / RGB).

	ESP: 2D / corner box (outline, gradient fill), health bar + text (own low / high colors), armor bar, name (+ team
	tag), distance (studs / meters), weapon, flags, chams, color modes (custom / team / rainbow), visibility colors.

	Rules this file follows:
	  * Nothing is drawn while the Frost UI is open. It only shows while the UI is hidden (see V.UiHidden).
	  * Status override: players marked "Friendly" in the Player List are drawn calm blue, "Target" calm red.
	    The override replaces every ESP color of that player (box, fill, bars, text, chams).
	  * Turning "ESP Enabled" off (or unloading the menu, which switches every checkbox off) destroys every
	    instance this file made.

	Anti-flicker (far players): boxes are clamped to a 4px minimum instead of being dropped, 1px jitter on small
	boxes is ignored, entries are held for 0.25s when limbs stream out, the max-distance cutoff and the visibility
	color have hysteresis, and the loop runs right after the camera updates (BindToRenderStep).

	Shared state (getgenv().FROST_VIS) is also read by visuals2.lua:
	  Colors, Filter, MaxDistance, StatusOverride, TeamCheck, ColorMode, RainbowSpeed, Saved, MainFrame,
	  UiHidden(), Status(plr), StatusColor(plr, fallback), PlayerColor(plr, base), Passes(plr)
]]

-- Values below were NOT measured from any specific game. Change them per game.
local CFG = {
	ArmorNames = { "Armor", "Shield" },          -- attribute or NumberValue/IntValue names on Humanoid or Character
	ArmorMaxNames = { "MaxArmor", "MaxShield" },
	ArmorMaxFallback = 100,                      -- used when a current armor value exists but no max does
	StaticTop = 2.9,                             -- studs above HumanoidRootPart for "Static" box size (R6/R15 average)
	StaticBottom = 3.2,                          -- studs below HumanoidRootPart
	PartRefresh = 0.5,                           -- seconds between rebuilding the part list used by "Dynamic" boxes
	VisInterval = 0.1,                           -- seconds between line-of-sight checks per player (visibility colors)
	MetersPerStud = 0.28,                        -- Roblox convention, only used by the "Meters" distance unit
}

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

	-- the menu's accent color (end of a real slider's gradient). Needs a slider inside samplePop already, so call it
	-- right after that pop's slider is created; the result is the "theme" default for every color that used to be pink
	function K.sampleTheme(samplePop)
		for _, d in ipairs(samplePop.content:GetDescendants()) do
			if d:IsA("UIGradient") then
				local points = d.Color.Keypoints
				Pal.Accent = points[#points].Value
				break
			end
		end
		return Pal.Accent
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
	local player = Players.LocalPlayer
	local genv = getgenv()
	local rgb = Color3.fromRGB
	local BLACK, WHITE = Color3.new(0, 0, 0), Color3.new(1, 1, 1)
	local RED, GREEN = rgb(252, 71, 77), rgb(131, 245, 78)
	local uiConns = {} -- menu-side connections; kept apart from the ESP loop so toggling ESP never cuts the UI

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

	if type(V.ESP) == "table" then pcall(V.ESP.Unload or V.ESP.Stop) end -- replace an older copy

	---------------------------------------------------------------- settings
	local S = {
		Enabled = false, LocalPlayer = false, MaxDistance = 2000,
		Box = false, BoxType = "2D", BoxSize = "Dynamic", IncludeAccessories = false, BoxOutline = true,
		BoxColor = rgb(216, 126, 157),
		BoxFill = false, FillT = 0.75, FillColor = rgb(216, 126, 157), FillGradient = false, FillColor2 = rgb(110, 130, 216),
		HealthBar = false, HealthText = true, HealthTextAlways = false, HealthTextFormat = "Number", HealthSide = "Left",
		HealthLow = RED, HealthHigh = GREEN,
		ArmorBar = false, ArmorColor = rgb(52, 131, 235),
		Name = false, UseDisplay = true, TeamTag = false, NameColor = WHITE,
		Distance = false, DistUnit = "Studs", DistColor = WHITE,
		Weapon = false, WeaponHideNone = false, WeaponColor = WHITE,
		Flags = false, FlagStatus = true, FlagMoving = true, FlagAir = true, FlagSit = true, FlagTeam = false,
		FlagColor = WHITE,
		Font = "Code", TextSize = 13, TextCase = "lowercase", TextOutline = true,
		Chams = false, ChamsDepth = "AlwaysOnTop", ChamsFillT = 0.5, ChamsOutlineT = 0,
		ChamsFill = rgb(216, 126, 157), ChamsOutline = BLACK,
		VisColors = false, VisibleColor = rgb(120, 220, 140), HiddenColor = rgb(232, 168, 80),
	}
	-- the menu controls below start at these values, so the shared state is set to match
	V.MaxDistance, V.Filter, V.StatusOverride, V.ColorMode, V.TeamCheck, V.RainbowSpeed = S.MaxDistance, "All", true, "Custom", false, 0.25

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

	-- line of sight from the camera to a point: solid parts block, other characters and see-through parts do not
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = true
	local exBuf = {}
	local function lineOfSight(origin, point, char)
		local d = point - origin
		local m = d.Magnitude
		if m < 0.1 then return true end
		local dir = d.Unit * (m + 1.5)
		table.clear(exBuf)
		if player.Character then exBuf[1] = player.Character end
		for _ = 1, 8 do
			rayParams.FilterDescendantsInstances = exBuf
			local res = Workspace:Raycast(origin, dir, rayParams)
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
			Size = UDim2.fromOffset(0, 0), TextStrokeTransparency = S.TextOutline and 0 or 1, TextStrokeColor3 = BLACK,
			Font = Enum.Font[S.Font], TextSize = S.TextSize, TextColor3 = WHITE,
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
				l.TextStrokeTransparency = S.TextOutline and 0 or 1
			end
			e.hpText.Font = Enum.Font[S.Font]
			e.hpText.TextSize = math.max(9, S.TextSize - 2)
			e.hpText.TextStrokeTransparency = S.TextOutline and 0 or 1
		end
	end

	local function newEntry(plr)
		local e = { plr = plr, visible = false, nextParts = 0, vis = false, visAt = 0, visFlip = 0, seenAt = 0 }
		e.root = new("Frame", { Name = plr.Name, BackgroundTransparency = 1, BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1), Visible = false }, holder)
		local r = e.root
		e.fill = newRect(r)
		e.fillGrad = new("UIGradient", { Rotation = 90 }, e.fill)
		e.boxOuter = newOutline(r)
		e.boxMain, e.boxMainStroke = newOutline(r)
		e.boxMainStroke.Color = S.BoxColor
		e.boxInner = newOutline(r)
		e.corners, e.cornerStrokes = {}, {}
		for i = 1, 8 do
			local f = newRect(r)
			e.cornerStrokes[i] = new("UIStroke", { Thickness = 1, Color = BLACK, LineJoinMode = Enum.LineJoinMode.Miter }, f)
			e.corners[i] = f
		end
		e.hpBack, e.hpFill = newRect(r), newRect(r)
		e.hpBack.BackgroundColor3 = BLACK
		e.arBack, e.arFill = newRect(r), newRect(r)
		e.arBack.BackgroundColor3 = BLACK
		e.nameL, e.distL, e.wepL, e.flagL = newLabel(r), newLabel(r), newLabel(r), newLabel(r)
		e.hpText = newLabel(r)
		e.labels = { e.nameL, e.distL, e.wepL, e.flagL }
		e.hpText.TextSize = math.max(9, S.TextSize - 2)
		e.distL.TextYAlignment = Enum.TextYAlignment.Top
		e.wepL.TextYAlignment = Enum.TextYAlignment.Top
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
		e.rect = nil
		e.root.Visible = false
		if e.hl then e.hl.Enabled = false end
	end

	-- brief gaps (limbs streaming out at range, box too small to project) keep the last frame for a moment
	-- instead of blinking the whole entry off and on
	local function soft(e)
		if e.visible and os.clock() - (e.seenAt or 0) < 0.25 then return end
		hideEntry(e)
	end

	local function bindCharacter(e, char)
		e.char, e.hrp, e.hum, e.head, e.parts, e.nextParts = char, nil, nil, nil, nil, 0
		e.vis, e.visAt, e.visFlip, e.rect = false, 0, 0, nil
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

	-- screen rectangle (x, y, w, h) of a player, or nil when it cannot be projected.
	-- Small (far) boxes are clamped to 4px instead of being dropped, so they do not blink in and out.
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
				return math.floor(minX + 0.5), math.floor(minY + 0.5),
					math.max(math.floor(w + 0.5), 4), math.max(math.floor(h + 0.5), 4)
			end
		end
		local top = cam:WorldToViewportPoint(rootPos + Vector3.new(0, CFG.StaticTop, 0))
		local bot = cam:WorldToViewportPoint(rootPos - Vector3.new(0, CFG.StaticBottom, 0))
		if top.Z <= 0 or bot.Z <= 0 then return nil end
		local h = math.max(math.abs(bot.Y - top.Y), 4)
		local w = math.max(h * 0.55, 4)
		return math.floor(rp.X - w / 2 + 0.5), math.floor(math.min(top.Y, bot.Y) + 0.5), math.floor(w + 0.5), math.floor(h + 0.5)
	end

	local function layoutCorners(e, x, y, w, h, color)
		local c = e.corners
		local lw = math.floor(math.clamp(w * 0.25, 4, 40))
		local lh = math.floor(math.clamp(h * 0.25, 4, 40))
		rect(c[1], x, y, lw, 1);               rect(c[2], x, y, 1, lh)
		rect(c[3], x + w - lw, y, lw, 1);      rect(c[4], x + w - 1, y, 1, lh)
		rect(c[5], x, y + h - 1, lw, 1);       rect(c[6], x, y + h - lh, 1, lh)
		rect(c[7], x + w - lw, y + h - 1, lw, 1); rect(c[8], x + w - 1, y + h - lh, 1, lh)
		for i = 1, 8 do
			c[i].BackgroundColor3 = color
			c[i].Visible = true
			e.cornerStrokes[i].Enabled = S.BoxOutline
		end
	end

	-- element color: status override > visibility colors > color mode (custom / team / rainbow) > own color
	local function pick(e, plr, base)
		local st = V.StatusColor(plr, nil)
		if st then return st end
		if S.VisColors then return e.vis and S.VisibleColor or S.HiddenColor end
		return V.PlayerColor(plr, base)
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
		if not hrp or not hum then return soft(e) end
		if hum.Health <= 0 then return hideEntry(e) end

		local rootPos = hrp.Position
		local dist = (camPos - rootPos).Magnitude
		if S.MaxDistance > 0 then
			local lim = e.visible and S.MaxDistance + 10 or S.MaxDistance -- hysteresis at the cutoff
			if dist > lim then return hideEntry(e) end
		end
		local x, y, w, h = computeBox(e, cam, rootPos)
		if not x then return soft(e) end
		if x + w < 0 or y + h < 0 or x > vp.X or y > vp.Y then return hideEntry(e) end

		-- ignore 1px jitter on small (far) boxes
		local p = e.rect
		if p and h < 80 and math.abs(x - p[1]) <= 1 and math.abs(y - p[2]) <= 1
			and math.abs(w - p[3]) <= 1 and math.abs(h - p[4]) <= 1 then
			x, y, w, h = p[1], p[2], p[3], p[4]
		else
			e.rect = { x, y, w, h }
		end
		e.seenAt = os.clock()

		e.visible = true
		e.root.Visible = true
		local override = V.StatusColor(plr, nil) -- nil unless Friendly / Target (and override is on)

		-- visibility (throttled): head or root in line of sight; a change must repeat 3 checks to count
		if S.VisColors and os.clock() >= e.visAt then
			e.visAt = os.clock() + CFG.VisInterval
			if not (e.head and e.head.Parent == char) then e.head = char:FindFirstChild("Head") end
			local now = (e.head ~= nil and lineOfSight(camPos, e.head.Position, char)) or lineOfSight(camPos, rootPos, char)
			if now == e.vis then
				e.visFlip = 0
			else
				e.visFlip = (e.visFlip or 0) + 1
				if e.visFlip >= 3 then e.vis, e.visFlip = now, 0 end
			end
		end

		-- box + fill
		local boxColor = pick(e, plr, S.BoxColor)
		local twoD = S.Box and S.BoxType == "2D"
		e.boxOuter.Visible = twoD and S.BoxOutline
		e.boxMain.Visible = twoD
		e.boxInner.Visible = twoD and S.BoxOutline
		if twoD then
			rect(e.boxOuter, x - 1, y - 1, w + 2, h + 2)
			rect(e.boxMain, x, y, w, h)
			rect(e.boxInner, x + 1, y + 1, math.max(w - 2, 1), math.max(h - 2, 1))
			e.boxMainStroke.Color = boxColor
		end
		if S.Box and S.BoxType == "Corner" then
			layoutCorners(e, x, y, w, h, boxColor)
		else
			for i = 1, 8 do e.corners[i].Visible = false end
		end
		e.fill.Visible = S.BoxFill
		if S.BoxFill then
			rect(e.fill, x, y, w, h)
			local c1 = pick(e, plr, S.FillColor)
			local c2 = S.FillGradient and pick(e, plr, S.FillColor2) or c1
			if c1 ~= e.fc1 or c2 ~= e.fc2 then
				e.fc1, e.fc2 = c1, c2
				e.fillGrad.Color = ColorSequence.new(c1, c2)
			end
			e.fill.BackgroundColor3 = WHITE -- the gradient carries the color
			e.fill.BackgroundTransparency = S.FillT
		end

		-- health bar + text
		local rightBar = S.HealthSide == "Right"
		local hpRatio = math.clamp(hum.Health / math.max(hum.MaxHealth, 1), 0, 1)
		local hpColor = override or S.HealthLow:Lerp(S.HealthHigh, hpRatio)
		local bx = rightBar and (x + w + 3) or (x - 6)
		local fh = math.floor(h * hpRatio + 0.5)
		e.hpBack.Visible, e.hpFill.Visible = S.HealthBar, S.HealthBar
		if S.HealthBar then
			rect(e.hpBack, bx, y - 1, 4, h + 2)
			rect(e.hpFill, bx + 1, y + h - fh, 2, fh)
			e.hpFill.BackgroundColor3 = hpColor
		end
		local showHpText = false
		if S.HealthText and (S.HealthTextAlways or hum.Health < hum.MaxHealth) then
			showHpText = true
			local t = e.hpText
			if S.HealthTextFormat == "Percent" then
				t.Text = tostring(math.floor(hpRatio * 100 + 0.5)) .. "%"
			else
				t.Text = tostring(math.floor(hum.Health))
			end
			t.AnchorPoint = Vector2.new(rightBar and 0 or 1, 0.5)
			t.Position = UDim2.fromOffset(rightBar and (bx + 7) or (bx - 2), S.HealthBar and (y + h - fh) or (y + h / 2))
			t.TextColor3 = hpColor
		end
		e.hpText.Visible = showHpText

		-- armor bar (bottom)
		local bottomY = y + h + 3
		local armor = S.ArmorBar and readArmor(char, hum) or nil
		e.arBack.Visible, e.arFill.Visible = armor ~= nil, armor ~= nil
		if armor then
			rect(e.arBack, x - 1, y + h + 3, w + 2, 4)
			rect(e.arFill, x, y + h + 4, math.floor(w * armor + 0.5), 2)
			e.arFill.BackgroundColor3 = override or S.ArmorColor
			bottomY = y + h + 9
		end

		-- name
		e.nameL.Visible = S.Name
		if S.Name then
			local n = S.UseDisplay and plr.DisplayName or plr.Name
			if S.TeamTag and plr.Team ~= nil then n = n .. " [" .. plr.Team.Name .. "]" end
			e.nameL.Text = cased(n)
			e.nameL.AnchorPoint = Vector2.new(0.5, 1)
			e.nameL.Position = UDim2.fromOffset(x + w / 2, y - 3)
			e.nameL.TextColor3 = override or S.NameColor
		end

		-- bottom lines: distance, weapon (one label each, so each has its own color)
		local lineY = bottomY
		e.distL.Visible = S.Distance
		if S.Distance then
			local val, unit = dist, "st"
			if S.DistUnit == "Meters" then val, unit = dist * CFG.MetersPerStud, "m" end
			e.distL.Text = cased(tostring(math.floor(val)) .. unit)
			e.distL.AnchorPoint = Vector2.new(0.5, 0)
			e.distL.Position = UDim2.fromOffset(x + w / 2, lineY)
			e.distL.TextColor3 = override or S.DistColor
			lineY = lineY + S.TextSize
		end
		local wepName = nil
		if S.Weapon then
			local tool = char:FindFirstChildOfClass("Tool")
			if tool then wepName = tool.Name elseif not S.WeaponHideNone then wepName = "none" end
		end
		e.wepL.Visible = wepName ~= nil
		if wepName then
			e.wepL.Text = cased(wepName)
			e.wepL.AnchorPoint = Vector2.new(0.5, 0)
			e.wepL.Position = UDim2.fromOffset(x + w / 2, lineY)
			e.wepL.TextColor3 = override or S.WeaponColor
		end

		-- flags (right)
		local flags = {}
		if S.Flags then
			if S.FlagStatus then
				local st = V.Status(plr)
				if st then flags[#flags + 1] = st:lower() end
			end
			if S.FlagTeam and plr.Team ~= nil then flags[#flags + 1] = plr.Team.Name end
			if S.FlagMoving and hum.MoveDirection.Magnitude > 0 then flags[#flags + 1] = "moving" end
			if S.FlagAir and hum.FloorMaterial == Enum.Material.Air then flags[#flags + 1] = "airborne" end
			if S.FlagSit and hum.Sit then flags[#flags + 1] = "sitting" end
		end
		e.flagL.Visible = #flags > 0
		if #flags > 0 then
			e.flagL.Text = cased(table.concat(flags, "\n"))
			e.flagL.AnchorPoint = Vector2.new(0, 0)
			local off = 4
			if rightBar and (S.HealthBar or showHpText) then
				off = showHpText and (S.HealthTextFormat == "Percent" and 34 or 28) or 10
			end
			e.flagL.Position = UDim2.fromOffset(x + w + off, y)
			e.flagL.TextColor3 = override or S.FlagColor
		end

		-- chams (Roblox draws at most 31 Highlights at once)
		if S.Chams then
			if not e.hl then
				e.hl = new("Highlight", { Adornee = char }, holder)
			end
			local hl = e.hl
			hl.Enabled = true
			hl.DepthMode = Enum.HighlightDepthMode[S.ChamsDepth]
			hl.FillColor = pick(e, plr, S.ChamsFill)
			hl.FillTransparency = S.ChamsFillT
			hl.OutlineColor = override or S.ChamsOutline
			hl.OutlineTransparency = S.ChamsOutlineT
		elseif e.hl then
			e.hl.Enabled = false
		end
	end

	local function step()
		local cam = Workspace.CurrentCamera
		if not cam or not holder then return end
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
		-- runs right after the camera has updated for the frame, so boxes do not lag a frame behind
		RunService:BindToRenderStep("FrostESP", Enum.RenderPriority.Camera.Value + 1, step)
	end

	local function stop()
		pcall(RunService.UnbindFromRenderStep, RunService, "FrostESP")
		running = false
		for _, c in ipairs(conns) do c:Disconnect() end
		table.clear(conns)
		for _, e in pairs(entries) do destroyEntry(e) end
		table.clear(entries)
		if holder then
			holder:Destroy()
			holder = nil
		end
	end

	local function unload()
		stop()
		for _, c in ipairs(uiConns) do pcall(function() c:Disconnect() end) end
		table.clear(uiConns)
	end

	V.ESP = { Settings = S, Start = start, Stop = stop, Unload = unload }

	---------------------------------------------------------------- UI
	local main = ui.panel(page, 1, "Player ESP") -- the pre-made left panel: the one background
	local K = buildKit(ui, page, main, "Player ESP", uiConns, V.Saved)
	if not K then
		warn("[Frost ESP] menu window frame not found: gear pop-outs need it. ESP menu not built.")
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

	-------- pop-out contents (built once; the menu's own controls, so config save/load covers them)
	local genPop = K.pop("ESP Options") -- first control must be a dropdown, then a slider: the palette is sampled here
	ui.dropdown(genPop.content, "Player Filter", { "All", "Marked only", "Targets only", "Hide Friendly" }, "All", function(v)
		V.Filter = v
	end)
	ui.slider(genPop.content, "Max Distance (0 = off)", 0, 5000, S.MaxDistance, function(v)
		S.MaxDistance = v
		V.MaxDistance = v
	end)
	-- default colors follow the menu theme (a slider now exists, so the accent can be read)
	local ACCENT = K.sampleTheme(genPop)
	S.BoxColor, S.FillColor, S.ChamsFill = ACCENT, ACCENT, ACCENT
	ui.checkbox(genPop.content, "Include Local Player", false, set("LocalPlayer"))
	ui.checkbox(genPop.content, "Team Check (hide teammates)", false, function(on) V.TeamCheck = on end)
	ui.checkbox(genPop.content, "Status Color Override", true, function(on) V.StatusOverride = on end)

	local boxPop = K.pop("Box")
	ui.dropdown(boxPop.content, "Box Type", { "2D", "Corner" }, "2D", set("BoxType"))
	ui.dropdown(boxPop.content, "Box Size", { "Dynamic", "Static" }, "Dynamic", set("BoxSize"))
	ui.checkbox(boxPop.content, "Include Accessories", false, set("IncludeAccessories"))
	ui.checkbox(boxPop.content, "Black Outline", true, set("BoxOutline"))
	color(boxPop.content, "Box Color", "BoxColor", "esp.box")

	local fillPop = K.pop("Box Fill")
	ui.slider(fillPop.content, "Fill Transparency", 0, 100, 75, function(v) S.FillT = v / 100 end)
	color(fillPop.content, "Fill Color", "FillColor", "esp.fill")
	ui.checkbox(fillPop.content, "Gradient (top to bottom)", false, set("FillGradient"))
	color(fillPop.content, "Gradient Color", "FillColor2", "esp.fill2")

	local hpPop = K.pop("Health Bar")
	ui.dropdown(hpPop.content, "Bar Side", { "Left", "Right" }, "Left", set("HealthSide"))
	ui.checkbox(hpPop.content, "Health Text", true, set("HealthText"))
	ui.checkbox(hpPop.content, "Always Show Text", false, set("HealthTextAlways"))
	ui.dropdown(hpPop.content, "Text Format", { "Number", "Percent" }, "Number", set("HealthTextFormat"))
	color(hpPop.content, "Low Health Color", "HealthLow", "esp.hpLow")
	color(hpPop.content, "Full Health Color", "HealthHigh", "esp.hpHigh")
	color(hpPop.content, "Armor Bar Color", "ArmorColor", "esp.armor")

	local namePop = K.pop("Name")
	ui.checkbox(namePop.content, "Use Display Name", true, set("UseDisplay"))
	ui.checkbox(namePop.content, "Team Tag", false, set("TeamTag"))
	color(namePop.content, "Name Color", "NameColor", "esp.name")

	local distPop = K.pop("Distance")
	ui.dropdown(distPop.content, "Unit", { "Studs", "Meters" }, "Studs", set("DistUnit"))
	color(distPop.content, "Distance Color", "DistColor", "esp.dist")

	local wepPop = K.pop("Weapon")
	ui.checkbox(wepPop.content, "Hide When Empty-Handed", false, set("WeaponHideNone"))
	color(wepPop.content, "Weapon Color", "WeaponColor", "esp.weapon")

	local flagPop = K.pop("Flags")
	ui.checkbox(flagPop.content, "Marked Status", true, set("FlagStatus"))
	ui.checkbox(flagPop.content, "Team Name", false, set("FlagTeam"))
	ui.checkbox(flagPop.content, "Moving", true, set("FlagMoving"))
	ui.checkbox(flagPop.content, "Airborne", true, set("FlagAir"))
	ui.checkbox(flagPop.content, "Sitting", true, set("FlagSit"))
	color(flagPop.content, "Flags Color", "FlagColor", "esp.flags")

	local textPop = K.pop("Text Style")
	ui.dropdown(textPop.content, "ESP Font",
		{ "Code", "RobotoMono", "Gotham", "GothamMedium", "SourceSans", "Ubuntu", "Nunito", "Jura", "Arcade" }, "Code",
		function(v)
			S.Font = v
			restyle()
		end)
	ui.dropdown(textPop.content, "Text Case", { "lowercase", "UPPERCASE", "Normal" }, "lowercase", set("TextCase"))
	ui.slider(textPop.content, "Text Size", 9, 20, S.TextSize, function(v)
		S.TextSize = v
		restyle()
	end)
	ui.checkbox(textPop.content, "Text Outline", true, function(on)
		S.TextOutline = on
		restyle()
	end)

	local chamPop = K.pop("Chams")
	ui.dropdown(chamPop.content, "Depth", { "AlwaysOnTop", "Occluded" }, "AlwaysOnTop", set("ChamsDepth"))
	ui.slider(chamPop.content, "Fill Transparency", 0, 100, 50, function(v) S.ChamsFillT = v / 100 end)
	ui.slider(chamPop.content, "Outline Transparency", 0, 100, 0, function(v) S.ChamsOutlineT = v / 100 end)
	color(chamPop.content, "Fill Color", "ChamsFill", "esp.chamsFill")
	color(chamPop.content, "Outline Color", "ChamsOutline", "esp.chamsOutline")

	local colPop = K.pop("Color Mode")
	ui.dropdown(colPop.content, "Mode", { "Custom", "Team Color", "Rainbow" }, "Custom", function(v) V.ColorMode = v end)
	ui.slider(colPop.content, "Rainbow Speed", 1, 20, 5, function(v) V.RainbowSpeed = v / 20 end)
	ui.checkbox(colPop.content, "Visibility Colors", false, set("VisColors"))
	color(colPop.content, "Visible Color", "VisibleColor", "esp.visible")
	color(colPop.content, "Hidden Color", "HiddenColor", "esp.hidden")

	K.finish(genPop)

	-------- rows: one compact column
	K.header("Player ESP")
	K.checkRow("ESP Enabled", false, function(on)
		S.Enabled = on
		if on then start() else stop() end
	end, nil, genPop)

	K.header("Boxes and Bars")
	K.checkRow("Box", false, set("Box"), nil, boxPop)
	K.checkRow("Box Fill", false, set("BoxFill"), nil, fillPop)
	K.checkRow("Health Bar", false, set("HealthBar"), nil, hpPop)
	K.checkRow("Armor Bar (game specific)", false, set("ArmorBar"))

	K.header("Text")
	K.checkRow("Name", false, set("Name"), nil, namePop)
	K.checkRow("Distance", false, set("Distance"), nil, distPop)
	K.checkRow("Weapon", false, set("Weapon"), nil, wepPop)
	K.checkRow("Flags", false, set("Flags"), nil, flagPop)
	K.gearRow("Text Style", textPop)

	K.header("Chams and Color")
	K.checkRow("Chams", false, set("Chams"), nil, chamPop)
	K.gearRow("Color Mode", colPop)

	K.done()
end
