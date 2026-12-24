--[[
	Frost Client - ui/watermark.lua
	A small draggable card, top right:  Frost Client [STD]                 username
	                                    FPS  |  ping  |  session time  |  location
	Usage:
		local mark = factory({ Theme = Theme, Gui = gui })
		mark:Show(interactive)   mark:Hide()   mark:IsVisible()   mark:Unload()
	Show(false) keeps it on screen but not draggable (menu hidden).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local Stats = game:GetService("Stats")
local HttpService = game:GetService("HttpService")
local LocalizationService = game:GetService("LocalizationService")
local player = Players.LocalPlayer

local TITLE, BADGE = "Frost Client", "STD"
-- true: "City, CC", looked up from your IP address through ipwho.is. false: country code only, no outside lookup.
local SHOW_CITY = true

local rgb = Color3.fromRGB
local DEFAULT_THEME = {
	Background = rgb(24, 28, 36), SurfaceHi = rgb(43, 50, 63), Stroke = rgb(56, 65, 80),
	Text = rgb(222, 228, 235), Muted = rgb(139, 149, 165),
	Font = Enum.Font.Gotham, FontBold = Enum.Font.GothamMedium,
}

local PAD, ROW_H, ICON = 12, 18, 14

local function mk(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do
		o[k] = v
	end
	if o:IsA("GuiObject") then o.BorderSizePixel = 0 end
	o.Parent = parent
	return o
end

local function round(obj, r)
	mk("UICorner", { CornerRadius = r and UDim.new(0, r) or UDim.new(1, 0) }, obj)
end

return function(ctx)
	ctx = type(ctx) == "table" and ctx or {}
	local T = type(ctx.Theme) == "table" and ctx.Theme or DEFAULT_THEME
	local running, interactive = true, true
	local conns = {}

	-- replace an earlier copy
	local okEnv, env = pcall(function() return getgenv() end)
	if not okEnv or type(env) ~= "table" then env = nil end
	if env and env.FROST_WATERMARK then pcall(function() env.FROST_WATERMARK:Unload() end) end

	local gui, ownGui = ctx.Gui, false
	if typeof(gui) ~= "Instance" or not gui.Parent then
		gui, ownGui = Instance.new("ScreenGui"), true
		gui.Name, gui.ResetOnSpawn, gui.IgnoreGuiInset, gui.DisplayOrder = "FrostWatermark", false, true, 50
		gui.Parent = player:WaitForChild("PlayerGui")
	end

	local win = mk("Frame", {
		Name = "Watermark", BackgroundColor3 = T.Background, AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 12), Size = UDim2.fromOffset(300, 62), Active = true,
		Visible = false, ZIndex = 6,
	}, gui)
	round(win, 10)
	mk("UIStroke", { Color = T.Stroke, Transparency = 0.3, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, win)

	local function label(value, bold, size, color)
		return mk("TextLabel", {
			BackgroundTransparency = 1, Text = value, Font = bold and T.FontBold or T.Font, TextSize = size or 12,
			TextColor3 = color or T.Text, TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.fromOffset(200, ROW_H),
		}, win)
	end

	---------------------------------------------------------------- icons (14 x 14)
	local function icon(kind)
		local box = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(ICON, ICON) }, win)
		local function shape(x, y, w, h, radius, color, outline)
			local f = mk("Frame", {
				BackgroundColor3 = color or T.Muted, BackgroundTransparency = outline and 1 or 0,
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h),
			}, box)
			if radius ~= 0 then round(f, radius) end
			if outline then mk("UIStroke", { Color = T.Muted, Thickness = 1.2 }, f) end
			return f
		end
		if kind == "user" then
			shape(7, 4, 6, 6)
			shape(7, 11, 11, 5, 3)
		elseif kind == "fps" then
			shape(9, 5, 7, 7, 2, nil, true)
			shape(5, 9, 7, 7, 2, nil, true)
		elseif kind == "ping" then
			shape(4, 8, 6, 6)
			shape(7, 6, 8, 8)
			shape(11, 8, 6, 6)
			shape(7, 9, 9, 4, 2)
		elseif kind == "time" then
			shape(7, 7, 11, 11, nil, nil, true)
			shape(7, 5, 1, 4, 0)
			shape(8, 7, 3, 1, 0)
		else -- location pin
			shape(7, 9, 6, 6, 1).Rotation = 45
			shape(7, 6, 9, 9)
			shape(7, 6, 3, 3, nil, T.Background)
		end
		return box
	end

	---------------------------------------------------------------- content
	local title = label(TITLE, true, 13)
	local badge = mk("TextLabel", {
		BackgroundColor3 = T.SurfaceHi, Text = BADGE, Font = T.FontBold, TextSize = 9, TextColor3 = T.Text,
		Size = UDim2.fromOffset(28, 14),
	}, win)
	round(badge)
	local userIcon, userName = icon("user"), label(player.Name, true, 12, T.Muted)

	local stats = {}
	for i, info in ipairs({ { "fps", "fps" }, { "ping", "ms" }, { "time" }, { "location" } }) do
		stats[info[1]] = {
			icon = icon(info[1]),
			value = label("...", true),
			unit = info[2] and label(info[2], false, 12, T.Muted) or nil,
			divider = i > 1 and mk("Frame", { BackgroundColor3 = T.Stroke, Size = UDim2.fromOffset(1, 12) }, win) or nil,
		}
	end

	local function place(obj, x, row)
		local y = row == 1 and 10 or 36
		obj.Position = UDim2.fromOffset(x, y + math.floor((ROW_H - obj.Size.Y.Offset) / 2))
	end
	local function textWidth(l)
		local w = math.ceil(l.TextBounds.X)
		l.Size = UDim2.fromOffset(w, ROW_H)
		return w
	end

	-- sized from the real text widths, so it follows the menu's font switches
	local function layout()
		local x = PAD
		for _, key in ipairs({ "fps", "ping", "time", "location" }) do
			local s = stats[key]
			if s.divider then
				place(s.divider, x + 8, 2)
				x = x + 17
			end
			place(s.icon, x, 2)
			x = x + ICON + 6
			place(s.value, x, 2)
			x = x + textWidth(s.value)
			if s.unit then
				place(s.unit, x + 3, 2)
				x = x + 3 + textWidth(s.unit)
			end
		end
		local titleW, nameW = textWidth(title), textWidth(userName)
		local width = math.max(x + PAD, PAD * 2 + titleW + 8 + 28 + 30 + ICON + 6 + nameW)
		win.Size = UDim2.fromOffset(width, 62)
		place(title, PAD, 1)
		place(badge, PAD + titleW + 8, 1)
		place(userName, width - PAD - nameW, 1)
		place(userIcon, width - PAD - nameW - 6 - ICON, 1)
	end

	---------------------------------------------------------------- live values
	local started, frames, since = os.clock(), 0, os.clock()
	local function refresh(fps)
		if fps then stats.fps.value.Text = tostring(fps) end
		local ok, ping = pcall(function() return Stats.Network.ServerStatsItem["Data Ping"]:GetValue() end)
		if not ok then ok, ping = pcall(function() return player:GetNetworkPing() * 1000 end) end
		stats.ping.value.Text = ok and tostring(math.floor(ping + 0.5)) or "?"
		local t = math.floor(os.clock() - started)
		stats.time.value.Text = string.format("%02d:%02d:%02d", t // 3600, t // 60 % 60, t % 60)
		layout()
	end

	conns[#conns + 1] = RunService.RenderStepped:Connect(function()
		frames = frames + 1
		local passed = os.clock() - since
		if passed < 0.5 then return end
		local fps = math.floor(frames / passed + 0.5)
		frames, since = 0, os.clock()
		if win.Visible then refresh(fps) end
	end)

	task.spawn(function()
		local place_
		if SHOW_CITY then
			local ok, data = pcall(function() return HttpService:JSONDecode(game:HttpGet("https://ipwho.is/")) end)
			if ok and type(data) == "table" and type(data.city) == "string" and type(data.country_code) == "string" then
				place_ = data.city .. ", " .. data.country_code
			end
		end
		if not place_ then
			local ok, code = pcall(LocalizationService.GetCountryRegionForPlayerAsync, LocalizationService, player)
			place_ = ok and code or "Unknown"
		end
		if running then stats.location.value.Text = place_ end
	end)

	---------------------------------------------------------------- dragging
	local dragging, startMouse, startPos = false, nil, nil
	local function isPress(input)
		return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
	end
	win.InputBegan:Connect(function(input)
		if interactive and isPress(input) then
			dragging, startMouse, startPos = true, input.Position, win.Position
		end
	end)
	conns[#conns + 1] = UIS.InputChanged:Connect(function(input)
		if not dragging then return end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local cam = workspace.CurrentCamera
		if not cam then return end
		local v, size, d = cam.ViewportSize, win.AbsoluteSize, input.Position - startMouse
		local x = math.clamp(startPos.X.Offset + d.X, math.min(0, size.X - v.X), 0)
		local y = math.clamp(startPos.Y.Offset + d.Y, 0, math.max(0, v.Y - size.Y))
		win.Position = UDim2.new(1, x, 0, y)
	end)
	conns[#conns + 1] = UIS.InputEnded:Connect(function(input)
		if isPress(input) then dragging = false end
	end)

	---------------------------------------------------------------- api
	local api = {}

	function api:Show(isInteractive)
		if not running then return end
		interactive = isInteractive ~= false
		win.Active = interactive
		if not interactive then dragging = false end
		if not win.Visible then
			win.Visible = true
			refresh()
		end
	end

	function api:Hide()
		if not running then return end
		dragging = false
		win.Visible = false
	end

	function api:IsVisible()
		return running and win.Visible
	end

	function api:Unload()
		if not running then return end
		running = false
		for _, c in ipairs(conns) do c:Disconnect() end
		table.clear(conns)
		pcall(function() (ownGui and gui or win):Destroy() end)
		if env and env.FROST_WATERMARK == api then env.FROST_WATERMARK = nil end
	end

	if not ownGui then
		conns[#conns + 1] = gui.Destroying:Connect(function() api:Unload() end)
	end
	if env then env.FROST_WATERMARK = api end
	return api
end
