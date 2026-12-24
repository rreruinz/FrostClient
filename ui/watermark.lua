--[[
	Frost Client - ui/watermark.lua
	A small draggable card:             Frost Client                        username
	                                    FPS  |  ping  |  session time  |  server location
	Usage:
		local mark = factory({ Theme = Theme, Gui = gui })
		mark:Show(interactive)   mark:Hide()   mark:IsVisible()   mark:Unload()
	It starts just above the menu and follows it until you drag it; then it stays where you put it.
	Show(true) lets it be dragged; Show(false) keeps it in place (menu hidden).
	Server location: the "ServerRegion" attribute on ReplicatedStorage if a server script sets it, otherwise a
	lookup of the server's address if the client log has it, otherwise that part of the card is left out.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local Stats = game:GetService("Stats")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LogService = game:GetService("LogService")
local player = Players.LocalPlayer

local TITLE = "Frost Client"
local GAP = 6 -- space between the card and the menu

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
	local moved, hasLocation = false, false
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
		Name = "Watermark", BackgroundColor3 = T.Background, AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromOffset(400, 74), Active = true, Size = UDim2.fromOffset(300, 62),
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
			local used = key ~= "location" or hasLocation
			s.icon.Visible, s.value.Visible = used, used
			if s.divider then s.divider.Visible = used end
			if not used then continue end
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
		local width = math.max(x + PAD, PAD * 2 + titleW + 30 + ICON + 6 + nameW)
		win.Size = UDim2.fromOffset(width, 62)
		place(title, PAD, 1)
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

	-- default spot: centred just above the menu
	local function follow()
		if moved then return end
		local menu = gui:FindFirstChild("Main")
		if not menu or not menu.Visible then return end
		local at = menu.AbsolutePosition - gui.AbsolutePosition
		local x = at.X + menu.AbsoluteSize.X / 2
		local y = math.max(at.Y - GAP, win.AbsoluteSize.Y + 4) -- never off the top of the screen
		win.Position = UDim2.fromOffset(math.floor(x + 0.5), math.floor(y + 0.5))
	end

	conns[#conns + 1] = RunService.RenderStepped:Connect(function()
		frames = frames + 1
		if interactive and win.Visible then follow() end
		local passed = os.clock() - since
		if passed < 0.5 then return end
		local fps = math.floor(frames / passed + 0.5)
		frames, since = 0, os.clock()
		if win.Visible then refresh(fps) end
	end)

	---------------------------------------------------------------- server location
	-- the address of the server this client joined, if the client log has it
	local function serverAddress()
		local ok, history = pcall(function() return LogService:GetLogHistory() end)
		if not ok then return nil end
		for _, entry in ipairs(history) do
			local ip = entry.message:match("UDMUX server (%d+%.%d+%.%d+%.%d+)")
				or entry.message:match("Connection accepted from (%d+%.%d+%.%d+%.%d+)")
			if ip and not ip:match("^10%.") then return ip end
		end
		return nil
	end

	task.spawn(function()
		local where = ReplicatedStorage:GetAttribute("ServerRegion")
		if type(where) ~= "string" or where == "" then
			where = nil
			local ip = serverAddress()
			if ip then
				local ok, data = pcall(function()
					return HttpService:JSONDecode(game:HttpGet("https://ipwho.is/" .. ip))
				end)
				if ok and type(data) == "table" and type(data.city) == "string" and type(data.country_code) == "string" then
					where = data.city .. ", " .. data.country_code
				end
			end
		end
		if running and where then
			stats.location.value.Text, hasLocation = where, true
		end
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
		if d.Magnitude == 0 then return end
		moved = true
		-- the card is anchored at its bottom centre
		local x = math.clamp(startPos.X.Offset + d.X, size.X / 2, math.max(size.X / 2, v.X - size.X / 2))
		local y = math.clamp(startPos.Y.Offset + d.Y, size.Y, math.max(size.Y, v.Y))
		win.Position = UDim2.fromOffset(x, y)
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
		if interactive then follow() end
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
