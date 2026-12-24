--[[
	Frost Client - ui/keybind.lua
	A small draggable "Keybinds" panel: one row (name, key, mode) for each keybind that is ACTIVE right now.
	  Toggle - listed while the feature is switched on
	  Always - listed while the feature is switched on
	  Hold   - listed only while the feature is switched on AND its key is being held
	It reads the menu's own bind list, so every module that adds a checkbox with a bind (combat1, combat2, and any
	later visuals1 / visuals2 ...) shows up here with no change to this file.

	Usage (the menu does this for you, see the patch notes):
		local factory = loadstring(game:HttpGet(URL), "=keybind")()
		local panel = factory({ Theme = Theme, Gui = gui, Binds = binds })
		panel:Show(interactive)   panel:Hide()   panel:Refresh()   panel:Unload()
		panel:PlaceLeftOf(rightEdgePx, topPx, scale)   -- default spot; ignored once the player has dragged the panel
	  Theme = the menu's live Theme table (colors + Font / FontBold). Without it a built-in dark palette is used.
	  Gui   = the menu's ScreenGui, so the menu's theme and font switches recolor this panel and unloading removes it.
	  Binds = the menu's live bind list. Each entry needs name, key (Enum.KeyCode or Enum.UserInputType), mode,
	          enabled() -> boolean, and held (true while a Hold key is down). Entries with a `press` field
	          (the Menu Hotkey) are not listed.
	  Show(false) keeps the panel on screen but click-through (menu hidden, game in control); Show(true) lets it be dragged.
]]

local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local Players = game:GetService("Players")

local player = Players.LocalPlayer
local rgb = Color3.fromRGB

local DEFAULT_THEME = {
	Background = rgb(24, 28, 36), Sidebar = rgb(29, 34, 43), Surface = rgb(34, 40, 50), SurfaceHi = rgb(43, 50, 63),
	Stroke = rgb(56, 65, 80), Text = rgb(222, 228, 235), Muted = rgb(139, 149, 165),
	Accent = rgb(132, 177, 168), AccentDim = rgb(70, 108, 106),
	Font = Enum.Font.Gotham, FontBold = Enum.Font.GothamMedium,
}

local WIDTH, HEADER_H, ROW_H = 220, 36, 24
local POLL = 0.05 -- seconds between checks of the menu's bind list (short, so Hold binds appear right away)

-- BEGIN PURE
-- "Mouse 2", "X", "Insert"; nil key reads "None"
local function keyLabel(key)
	if key == nil then
		return "None"
	end
	local name = key.Name
	local mouse = name:match("^MouseButton(%d)")
	if mouse then
		return "Mouse " .. mouse
	end
	return name
end

-- true only while the feature is really in use
local function isActive(b)
	if type(b.enabled) ~= "function" then
		return false
	end
	local ok, on = pcall(b.enabled)
	if not ok or on ~= true then
		return false
	end
	if b.mode == "Hold" then
		return b.held == true
	end
	return true
end

-- the active binds, sorted by name (ties keep registration order)
local function listBinds(binds)
	local out = {}
	if type(binds) ~= "table" then
		return out
	end
	for i, b in ipairs(binds) do
		if type(b) == "table" and not b.press and type(b.name) == "string" and b.key ~= nil and isActive(b) then
			out[#out + 1] = { bind = b, index = i, sortName = b.name:lower() }
		end
	end
	table.sort(out, function(a, c)
		if a.sortName ~= c.sortName then
			return a.sortName < c.sortName
		end
		return a.index < c.index
	end)
	return out
end
-- END PURE

local function tw(obj, props, time, style)
	TweenService:Create(obj, TweenInfo.new(time or 0.16, style or Enum.EasingStyle.Quad), props):Play()
end

local function mk(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do
		o[k] = v
	end
	if o:IsA("GuiObject") and props.BorderSizePixel == nil then
		o.BorderSizePixel = 0
	end
	o.Parent = parent
	return o
end

local function optional(name)
	local ok, fn = pcall(function() return getfenv()[name] end)
	if ok and type(fn) == "function" then return fn end
	local ok2, fn2 = pcall(function() return getgenv()[name] end)
	if ok2 and type(fn2) == "function" then return fn2 end
	return nil
end

-- a solid keyboard with cut-out keys and a space bar, drawn at 96x96 and scaled down so edges stay smooth
local function drawKeyboard(parent, size, color, keyColor, position)
	local holder = mk("Frame", {
		BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = position,
		Size = UDim2.fromOffset(size, size),
	}, parent)
	local art = mk("Frame", {
		BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(96, 96),
	}, holder)
	mk("UIScale", { Scale = size / 96 }, art)
	local function shape(x, y, w, h, radius, fill)
		local f = mk("Frame", {
			BackgroundColor3 = fill, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(w, h),
		}, art)
		mk("UICorner", { CornerRadius = UDim.new(0, radius) }, f)
		return f
	end
	shape(48, 48, 92, 62, 14, color) -- body
	for i = 0, 4 do -- top row
		shape(18 + i * 15, 31, 11, 11, 3, keyColor)
	end
	for i = 0, 3 do -- middle row, staggered
		shape(25.5 + i * 15, 47, 11, 11, 3, keyColor)
	end
	shape(18, 64, 11, 10, 3, keyColor)
	shape(48, 64, 44, 10, 3, keyColor) -- space bar
	shape(78, 64, 11, 10, 3, keyColor)
	return holder
end

return function(ctx)
	ctx = type(ctx) == "table" and ctx or {}
	local T = type(ctx.Theme) == "table" and ctx.Theme or DEFAULT_THEME
	local binds = ctx.Binds
	local running, shown, interactive = true, false, true
	local userMoved, placedScale = false, nil
	local conns = {}

	-- replace an earlier copy
	local okEnv, env = pcall(getgenv)
	if not okEnv or type(env) ~= "table" then env = nil end
	if env and type(env.FROST_KEYBINDS) == "table" and type(env.FROST_KEYBINDS.Unload) == "function" then
		pcall(env.FROST_KEYBINDS.Unload, env.FROST_KEYBINDS)
	end

	local gui, ownGui = ctx.Gui, false
	if typeof(gui) ~= "Instance" or not gui.Parent then
		gui, ownGui = Instance.new("ScreenGui"), true
		gui.Name = "FrostKeybinds"
		gui.ResetOnSpawn = false
		gui.IgnoreGuiInset = true
		gui.DisplayOrder = 50
		gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		local gethuiFn = optional("gethui")
		local okH, hui = false, nil
		if gethuiFn then okH, hui = pcall(gethuiFn) end
		gui.Parent = (okH and typeof(hui) == "Instance") and hui or player:WaitForChild("PlayerGui")
	end

	---------------------------------------------------------------- window
	local win = mk("Frame", {
		Name = "KeybindList", BackgroundColor3 = T.Sidebar, AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromOffset(240, 70), Size = UDim2.fromOffset(WIDTH, 0),
		AutomaticSize = Enum.AutomaticSize.Y, Visible = false, ZIndex = 6,
	}, gui)
	mk("UICorner", { CornerRadius = UDim.new(0, 10) }, win)
	mk("UIStroke", { Color = T.Stroke, Transparency = 0.3, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, win)
	local winScale = mk("UIScale", { Scale = 1 }, win)
	mk("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder }, win)

	local header = mk("Frame", {
		BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, HEADER_H), LayoutOrder = 1, Active = true,
	}, win)
	drawKeyboard(header, 22, T.Accent, T.Sidebar, UDim2.fromOffset(23, HEADER_H / 2))
	mk("TextLabel", {
		BackgroundTransparency = 1, Text = "Keybinds", Font = T.FontBold, TextSize = 13, TextColor3 = T.Text,
		TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(40, 0), Size = UDim2.new(1, -52, 1, 0),
	}, header)

	local divider = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 1), LayoutOrder = 2 }, win)
	mk("Frame", {
		BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.4, Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 1, 0),
	}, divider)

	local body = mk("Frame", {
		BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 3,
	}, win)
	mk("UIPadding", {
		PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 8),
		PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12),
	}, body)
	mk("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }, body)

	local empty = mk("TextLabel", {
		BackgroundTransparency = 1, Text = "Nothing active", Font = T.Font, TextSize = 12, TextColor3 = T.Muted,
		Size = UDim2.new(1, 0, 0, ROW_H), LayoutOrder = 0,
	}, body)

	---------------------------------------------------------------- rows
	local rows = {} -- [bind] = row, only for active binds

	local function newRow()
		local f = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, ROW_H) }, body)
		local pop = mk("UIScale", { Scale = 0.9 }, f)
		tw(pop, { Scale = 1 }, 0.3, Enum.EasingStyle.Back)
		local nameLbl = mk("TextLabel", {
			BackgroundTransparency = 1, Text = "", Font = T.Font, TextSize = 12, TextColor3 = T.Text,
			TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
			Size = UDim2.new(0.5, 0, 1, 0),
		}, f)
		local right = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, 0, 0.5, 0),
			Size = UDim2.fromOffset(0, 18), AutomaticSize = Enum.AutomaticSize.X,
		}, f)
		mk("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6),
			VerticalAlignment = Enum.VerticalAlignment.Center, SortOrder = Enum.SortOrder.LayoutOrder,
		}, right)
		local keyLbl = mk("TextLabel", {
			BackgroundTransparency = 1, Text = "", Font = T.FontBold, TextSize = 12, TextColor3 = T.Text,
			AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), LayoutOrder = 1,
		}, right)
		local modeLbl = mk("TextLabel", {
			BackgroundTransparency = 1, Text = "", Font = T.Font, TextSize = 12, TextColor3 = T.Muted,
			AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), LayoutOrder = 2,
		}, right)
		return { frame = f, name = nameLbl, key = keyLbl, mode = modeLbl }
	end

	local function sync()
		local list = listBinds(binds)
		local seen = {}
		for i, item in ipairs(list) do
			local b = item.bind
			seen[b] = true
			local r = rows[b]
			if not r then
				r = newRow()
				rows[b] = r
			end
			r.frame.LayoutOrder = i
			local nameText, keyText, modeText = b.name, keyLabel(b.key), tostring(b.mode or "Toggle")
			if r.name.Text ~= nameText then r.name.Text = nameText end
			if r.key.Text ~= keyText then r.key.Text = keyText end
			if r.mode.Text ~= modeText then r.mode.Text = modeText end
		end
		for b, r in pairs(rows) do
			if not seen[b] then
				r.frame:Destroy()
				rows[b] = nil
			end
		end
		empty.Visible = #list == 0
	end

	local acc, warned = 0, false
	conns[#conns + 1] = RunService.Heartbeat:Connect(function(dt)
		if not running or not shown then return end
		acc = acc + dt
		if acc < POLL then return end
		acc = 0
		local ok, err = pcall(sync)
		if not ok and not warned then
			warned = true
			warn("[Frost keybinds] could not refresh the list: " .. tostring(err))
		end
	end)

	---------------------------------------------------------------- placement + dragging
	local function viewport()
		local cam = workspace.CurrentCamera
		return cam and cam.ViewportSize or Vector2.new(1280, 720)
	end

	-- keeps the whole panel on screen (window resize, or a saved spot from a bigger screen)
	local function clampIntoView()
		if not win.Visible then return end
		local v = viewport()
		local w, h = win.AbsoluteSize.X, win.AbsoluteSize.Y
		local right, top = win.Position.X.Offset, win.Position.Y.Offset
		local nx = math.clamp(right, math.min(w, v.X), v.X)
		local ny = math.clamp(top, 0, math.max(0, v.Y - math.min(h, v.Y)))
		if nx ~= right or ny ~= top then
			win.Position = UDim2.fromOffset(nx, ny)
		end
	end

	local dragging, dragMouse, dragRight, dragTop = false, Vector2.zero, 0, 0
	header.InputBegan:Connect(function(input)
		if not interactive then return end
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragMouse = Vector2.new(input.Position.X, input.Position.Y)
			-- read Position, not AbsolutePosition: the latter leaves out the top bar inset, so the panel jumped up
			dragRight = win.Position.X.Offset
			dragTop = win.Position.Y.Offset
		end
	end)
	conns[#conns + 1] = UIS.InputChanged:Connect(function(input)
		if not dragging then return end
		if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
			local d = Vector2.new(input.Position.X, input.Position.Y) - dragMouse
			local v = viewport()
			local w, h = win.AbsoluteSize.X, win.AbsoluteSize.Y
			local nx = math.clamp(dragRight + d.X, math.min(w, v.X), v.X)
			local ny = math.clamp(dragTop + d.Y, 0, math.max(0, v.Y - math.min(h, v.Y)))
			win.Position = UDim2.fromOffset(nx, ny)
			userMoved = true
		end
	end)
	conns[#conns + 1] = UIS.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)

	local function setInteractive(on)
		interactive = on
		header.Active = on
		win.Active = on
		if not on then dragging = false end
	end

	---------------------------------------------------------------- show / hide / unload
	local api = {}

	function api:Show(isInteractive)
		if not running then return end
		setInteractive(isInteractive ~= false)
		if shown then return end
		shown = true
		win.Visible = true
		local goal = placedScale or 1
		winScale.Scale = goal * 0.92
		tw(winScale, { Scale = goal }, 0.28, Enum.EasingStyle.Back)
		sync()
		task.defer(clampIntoView)
	end

	function api:Hide()
		if not running or not shown then return end
		shown = false
		dragging = false
		tw(winScale, { Scale = winScale.Scale * 0.94 }, 0.14)
		task.delay(0.15, function()
			if not shown and win.Parent then win.Visible = false end
		end)
	end

	-- default spot: its right edge at rightEdge and its top at top (screen pixels). Skipped once the player moved it.
	function api:PlaceLeftOf(rightEdge, top, scale)
		if not running then return end
		placedScale = scale
		if shown then winScale.Scale = scale or 1 end
		if not userMoved then
			local w = WIDTH * (scale or 1)
			win.Position = UDim2.fromOffset(math.max(rightEdge, w + 10), math.max(top, 10))
		else
			task.defer(clampIntoView)
		end
	end

	function api:Refresh()
		if running then sync() end
	end

	function api:IsVisible()
		return shown
	end

	function api:Unload()
		if not running then return end
		running = false
		shown = false
		for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
		table.clear(conns)
		if ownGui then
			pcall(function() gui:Destroy() end)
		else
			pcall(function() win:Destroy() end)
		end
		if env and env.FROST_KEYBINDS == api then env.FROST_KEYBINDS = nil end
	end

	if not ownGui then
		conns[#conns + 1] = gui.Destroying:Connect(function() api:Unload() end)
	end

	if env then env.FROST_KEYBINDS = api end
	return api
end
