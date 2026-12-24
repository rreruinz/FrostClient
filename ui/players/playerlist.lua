--[[
	Frost Client - ui/players/playerlist.lua
	A separate, draggable Player List window in the Frost theme: search, List / Grid view, a row per player with a
	status badge, and a detail card (avatar, name, User ID, Team, Status, Teleport / Spectate / Unspectate / Fling)
	for the selected player.

	Usage (the menu does this for you, see the patch notes):
		local factory = loadstring(game:HttpGet(URL), "=playerlist")()
		local list = factory({ Theme = Theme, Gui = gui, OnClose = fn })   -- all optional
		list:Show()   list:Hide()   list:Toggle()   list:Place(position, scale)   list:Unload()
	  Theme = the menu's live Theme table (colors + Font / FontBold). Without it a built-in dark palette is used.
	  Gui   = the menu's ScreenGui. When given, the window lives inside it, so the menu's theme switch and font
	          switch recolor this window too, and unloading the menu removes it. Without it the window makes its own.

	Statuses (None / Friend / Enemy / Priority) are kept per UserId in getgenv().FROST_PLAYER_STATUS, so other
	modules can read them, e.g. getgenv().FROST_PLAYER_STATUS[player.UserId] == "Friend".
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")

local player = Players.LocalPlayer
local rgb = Color3.fromRGB

local DEFAULT_THEME = {
	Background = rgb(24, 28, 36), Sidebar = rgb(29, 34, 43), Surface = rgb(34, 40, 50), SurfaceHi = rgb(43, 50, 63),
	Stroke = rgb(56, 65, 80), Text = rgb(222, 228, 235), Muted = rgb(139, 149, 165),
	Accent = rgb(132, 177, 168), AccentDim = rgb(70, 108, 106),
	Font = Enum.Font.Gotham, FontBold = Enum.Font.GothamMedium,
}

local WINDOW = Vector2.new(740, 480)
local STATUS_COLOR = { Friend = rgb(120, 196, 140), Enemy = rgb(228, 122, 122), Priority = rgb(222, 166, 92) }
local FLING_MAX = 3 -- seconds before a fling gives up
local FLING_DONE_SPEED = 150 -- studs/s: once the target moves this fast the fling counts as done

-- BEGIN PURE
local STATUSES = { "None", "Friend", "Enemy", "Priority" }

local function trim(s)
	return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- true when the search text is empty or appears in the display name or the username (case-insensitive)
local function matchesFilter(query, display, user)
	local q = trim(query):lower()
	if q == "" then
		return true
	end
	return display:lower():find(q, 1, true) ~= nil or user:lower():find(q, 1, true) ~= nil
end

local function badgeText(status)
	if status == nil or status == "None" then
		return "Neutral"
	end
	return status
end

-- you first, then by display name, then by username
local function sortKey(isSelf, display, user)
	return (isSelf and "0" or "1") .. display:lower() .. "\1" .. user:lower()
end
-- END PURE

local function tw(obj, props, time, style)
	TweenService:Create(obj, TweenInfo.new(time or 0.14, style or Enum.EasingStyle.Quad), props):Play()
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

local function rootOf(plr)
	local c = plr.Character
	return c and c:FindFirstChild("HumanoidRootPart") or nil
end

local function humanoidOf(plr)
	local c = plr.Character
	return c and c:FindFirstChildOfClass("Humanoid") or nil
end

-- ====== ICONS (24x24 grid, rounded strokes) ======
local function arc(cx, cy, r, from, to) -- degrees, clockwise from the right
	local points, steps = {}, math.max(4, math.ceil(math.abs(to - from) / 15))
	for i = 0, steps do
		local a = math.rad(from + (to - from) * i / steps)
		points[#points + 1] = cx + math.cos(a) * r
		points[#points + 1] = cy + math.sin(a) * r
	end
	return points
end

local function box(x, y, w) -- small rounded square
	return { x + 1.5, y, x + w - 1.5, y, x + w, y + 1.5, x + w, y + w - 1.5, x + w - 1.5, y + w, x + 1.5, y + w,
		x, y + w - 1.5, x, y + 1.5, x + 1.5, y }
end

local EYE_TOP, EYE_BOTTOM = arc(12, 15.64, 10.64, 200, 340), arc(12, 8.36, 10.64, 20, 160)
local ICONS = {
	users = { arc(9, 8, 3.5, 0, 360), arc(9, 20, 6, 180, 360), arc(15.5, 8, 3.5, -75, 75), arc(15.5, 20, 6, 295, 360) },
	user = { arc(12, 8, 4.5, 0, 360), arc(12, 22, 8, 180, 360) },
	search = { arc(10.5, 10.5, 6.5, 0, 360), { 15.5, 15.5, 20.5, 20.5 } },
	close = { { 6, 6, 18, 18 }, { 18, 6, 6, 18 } },
	list = { { 9, 6, 20, 6 }, { 9, 12, 20, 12 }, { 9, 18, 20, 18 }, { 4, 6, 4.1, 6 }, { 4, 12, 4.1, 12 }, { 4, 18, 4.1, 18 } },
	grid = { box(3, 3, 7), box(14, 3, 7), box(3, 14, 7), box(14, 14, 7) },
	chevron = { { 6, 9, 12, 15, 18, 9 } },
	teleport = { arc(12, 10, 7, 150, 390), { 5.94, 13.5, 12, 21.5, 18.06, 13.5 }, arc(12, 10, 2.5, 0, 360) },
	spectate = { EYE_TOP, EYE_BOTTOM, arc(12, 12, 3, 0, 360) },
	unspectate = { EYE_TOP, EYE_BOTTOM, arc(12, 12, 3, 0, 360), { 4, 4, 20, 20 } },
	fling = { { 13, 2, 4, 14, 11, 14, 10, 22, 20, 10, 13, 10, 13, 2 } },
	id = { { 9, 4, 7, 20 }, { 17, 4, 15, 20 }, { 4, 9, 20, 9 }, { 4, 15, 20, 15 } },
	team = { { 5, 21, 5, 4, 18, 4, 15, 9, 18, 14, 5, 14 } },
}

return function(ctx)
	ctx = type(ctx) == "table" and ctx or {}
	local T = type(ctx.Theme) == "table" and ctx.Theme or DEFAULT_THEME
	local running = true
	local conns = {}

	-- replace an earlier copy
	local okEnv, env = pcall(getgenv)
	if not okEnv or type(env) ~= "table" then env = nil end
	if env and type(env.FROST_PLAYERLIST) == "table" and type(env.FROST_PLAYERLIST.Unload) == "function" then
		pcall(env.FROST_PLAYERLIST.Unload, env.FROST_PLAYERLIST)
	end
	local statusOf = (env and type(env.FROST_PLAYER_STATUS) == "table") and env.FROST_PLAYER_STATUS or {}
	if env then env.FROST_PLAYER_STATUS = statusOf end

	local gui, ownGui = ctx.Gui, false
	if typeof(gui) ~= "Instance" or not gui.Parent then
		gui, ownGui = Instance.new("ScreenGui"), true
		gui.Name = "FrostPlayerList"
		gui.ResetOnSpawn = false
		gui.IgnoreGuiInset = true
		gui.DisplayOrder = 50
		gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
		local gethuiFn = optional("gethui")
		local okH, hui = false, nil
		if gethuiFn then okH, hui = pcall(gethuiFn) end
		gui.Parent = (okH and typeof(hui) == "Instance") and hui or player:WaitForChild("PlayerGui")
	end

	local clickSnd = SoundService:FindFirstChild("FrostClick")
	local function click()
		if clickSnd then SoundService:PlayLocalSound(clickSnd) end
	end

	local function stroke(parent, color, transparency)
		return mk("UIStroke", {
			Color = color or T.Stroke, Transparency = transparency or 0.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}, parent)
	end

	local function label(parent, str, pos, size, font, ts, color, align)
		return mk("TextLabel", {
			BackgroundTransparency = 1, Text = str, Position = pos, Size = size, Font = font, TextSize = ts,
			TextColor3 = color, TextXAlignment = align or Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, parent)
	end

	-- centered on (position); drawn at 4x then scaled down so edges stay smooth
	local function icon(parent, name, size, color, position, z)
		local holder = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = position,
			Size = UDim2.fromOffset(size, size), ZIndex = z or 1,
		}, parent)
		local art = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(96, 96),
		}, holder)
		mk("UIScale", { Scale = size / 96 }, art)
		local parts = {}
		for _, p in ipairs(ICONS[name]) do
			for i = 1, #p - 3, 2 do
				local x1, y1, x2, y2 = p[i] * 4, p[i + 1] * 4, p[i + 2] * 4, p[i + 3] * 4
				local dx, dy = x2 - x1, y2 - y1
				local line = mk("Frame", {
					BackgroundColor3 = color, AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
					Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 8, 8), Rotation = math.deg(math.atan2(dy, dx)),
				}, art)
				mk("UICorner", { CornerRadius = UDim.new(1, 0) }, line)
				parts[#parts + 1] = line
			end
		end
		return {
			holder = holder,
			color = function(c)
				for _, part in ipairs(parts) do tw(part, { BackgroundColor3 = c }) end
			end,
			fade = function(t)
				for _, part in ipairs(parts) do part.BackgroundTransparency = t end
			end,
		}
	end

	---------------------------------------------------------------- window
	local win = mk("Frame", {
		Name = "PlayerList", BackgroundColor3 = T.Background, AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(WINDOW.X, WINDOW.Y), ClipsDescendants = true,
		Visible = false, ZIndex = 5, Active = true,
	}, gui)
	mk("UICorner", { CornerRadius = UDim.new(0, 10) }, win)
	stroke(win, T.Stroke, 0.3)
	local winScale = mk("UIScale", { Scale = 1 }, win)

	local shown = false
	local placedScale = nil -- set by Place
	local function fitScale()
		if placedScale then return placedScale end
		local cam = workspace.CurrentCamera
		if not cam then return 1 end
		local v = cam.ViewportSize
		return math.min(1, (v.X - 20) / WINDOW.X, (v.Y - 20) / WINDOW.Y)
	end

	-- header: icon, title, count, close
	local header = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 44), Active = true }, win)
	local headTile = mk("Frame", {
		BackgroundColor3 = T.SurfaceHi, Position = UDim2.fromOffset(12, 8), Size = UDim2.fromOffset(28, 28),
	}, header)
	mk("UICorner", { CornerRadius = UDim.new(0, 8) }, headTile)
	icon(headTile, "users", 18, T.Accent, UDim2.fromScale(0.5, 0.5))

	local titleRow = mk("Frame", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(50, 0), Size = UDim2.new(1, -100, 1, 0),
	}, header)
	mk("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 8), VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, titleRow)
	local titleLbl = mk("TextLabel", {
		BackgroundTransparency = 1, Text = "Frost Client", Font = T.FontBold, TextSize = 13, TextColor3 = T.Text,
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), LayoutOrder = 1,
	}, titleRow)
	local subLbl = mk("TextLabel", {
		BackgroundTransparency = 1, Text = "Player List", Font = T.Font, TextSize = 12, TextColor3 = T.Muted,
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), LayoutOrder = 2,
	}, titleRow)
	local countPill = mk("TextLabel", {
		BackgroundTransparency = 1, Text = "0", Font = T.FontBold, TextSize = 11, TextColor3 = T.Muted,
		AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), LayoutOrder = 3,
	}, titleRow)
	mk("UICorner", { CornerRadius = UDim.new(1, 0) }, countPill)
	mk("UIPadding", { PaddingLeft = UDim.new(0, 7), PaddingRight = UDim.new(0, 7) }, countPill)
	stroke(countPill, T.Stroke, 0.2)

	local closeBtn = mk("TextButton", {
		Text = "", AutoButtonColor = false, BackgroundTransparency = 1, Font = T.FontBold, TextSize = 12,
		TextColor3 = T.Muted, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(28, 28),
	}, header)
	local closeIcon = icon(closeBtn, "close", 16, T.Muted, UDim2.fromScale(0.5, 0.5))
	closeBtn.MouseEnter:Connect(function() closeIcon.color(T.Text) end)
	closeBtn.MouseLeave:Connect(function() closeIcon.color(T.Muted) end)

	mk("Frame", {
		BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.5, Position = UDim2.fromOffset(0, 44), Size = UDim2.new(1, 0, 0, 1),
	}, win)

	-- dragging by the header
	local dragging, dragStart, startPos = false, Vector2.zero, win.Position
	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = Vector2.new(input.Position.X, input.Position.Y)
			startPos = win.Position
		end
	end)
	conns[#conns + 1] = UIS.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local d = (Vector2.new(input.Position.X, input.Position.Y) - dragStart) / winScale.Scale
			win.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + d.X, startPos.Y.Scale, startPos.Y.Offset + d.Y)
		end
	end)
	conns[#conns + 1] = UIS.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
		end
	end)

	---------------------------------------------------------------- body: two cards
	local body = mk("Frame", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(0, 45), Size = UDim2.new(1, 0, 1, -45),
	}, win)
	mk("UIPadding", {
		PaddingTop = UDim.new(0, 12), PaddingBottom = UDim.new(0, 12), PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12),
	}, body)
	mk("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 10), SortOrder = Enum.SortOrder.LayoutOrder,
	}, body)

	local function card(order, w, off)
		local c = mk("Frame", {
			BackgroundColor3 = T.Sidebar, Size = UDim2.new(w, off, 1, 0), LayoutOrder = order,
		}, body)
		mk("UICorner", { CornerRadius = UDim.new(0, 8) }, c)
		stroke(c, T.Stroke, 0.5)
		return c
	end
	local leftCard = card(1, 0.6, -5)
	local rightCard = card(2, 0.4, -5)

	-- left top bar: search + List / Grid
	local topBar = mk("Frame", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 10), Size = UDim2.new(1, -20, 0, 30),
	}, leftCard)
	local search = mk("TextBox", {
		PlaceholderText = "Search player...", PlaceholderColor3 = T.Muted, Text = "", ClearTextOnFocus = false,
		Font = T.Font, TextSize = 12, TextColor3 = T.Text, TextXAlignment = Enum.TextXAlignment.Left,
		BackgroundColor3 = T.Surface, Size = UDim2.new(1, -116, 1, 0),
	}, topBar)
	mk("UICorner", { CornerRadius = UDim.new(0, 6) }, search)
	mk("UIPadding", { PaddingLeft = UDim.new(0, 32), PaddingRight = UDim.new(0, 10) }, search)
	icon(topBar, "search", 14, T.Muted, UDim2.fromOffset(17, 15), 3)
	stroke(search, T.Stroke, 0.6)

	local seg = mk("Frame", {
		BackgroundColor3 = T.Surface, AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(1, 0), Size = UDim2.fromOffset(104, 30),
	}, topBar)
	mk("UICorner", { CornerRadius = UDim.new(1, 0) }, seg)
	stroke(seg, T.Stroke, 0.6)
	local segPill = mk("Frame", {
		BackgroundColor3 = T.SurfaceHi, Position = UDim2.fromOffset(3, 3), Size = UDim2.new(0.5, -4, 1, -6),
	}, seg)
	mk("UICorner", { CornerRadius = UDim.new(1, 0) }, segPill)
	local segBtns = {}
	local segIcons = {}
	for i, name in ipairs({ "List", "Grid" }) do
		segBtns[name] = mk("TextButton", {
			Text = name, AutoButtonColor = false, BackgroundTransparency = 1, Font = T.FontBold, TextSize = 11,
			TextColor3 = i == 1 and T.Text or T.Muted, Position = UDim2.fromScale((i - 1) * 0.5, 0), Size = UDim2.fromScale(0.5, 1), ZIndex = 2,
		}, seg)
		mk("UIPadding", { PaddingLeft = UDim.new(0, 14) }, segBtns[name])
		segIcons[name] = icon(seg, name:lower(), 12, i == 1 and T.Accent or T.Muted,
			UDim2.new((i - 1) * 0.5, 13, 0.5, 0), 3)
	end

	local function scroller()
		local s = mk("ScrollingFrame", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(10, 48), Size = UDim2.new(1, -20, 1, -58),
			CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y,
			ScrollBarThickness = 3, ScrollBarImageColor3 = T.Stroke, ElasticBehavior = Enum.ElasticBehavior.Never,
		}, leftCard)
		mk("UIPadding", {
			PaddingTop = UDim.new(0, 1), PaddingBottom = UDim.new(0, 1), PaddingLeft = UDim.new(0, 1), PaddingRight = UDim.new(0, 6),
		}, s)
		return s
	end
	local listScroll, gridScroll = scroller(), scroller()
	mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, listScroll)
	mk("UIGridLayout", {
		CellSize = UDim2.fromOffset(104, 122), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder,
	}, gridScroll)
	gridScroll.Visible = false

	---------------------------------------------------------------- right card: placeholder + detail
	local placeholder = label(rightCard, "Select a player", UDim2.fromScale(0, 0), UDim2.fromScale(1, 1), T.FontBold, 12, T.Muted,
		Enum.TextXAlignment.Center)
	local emptyIcon = icon(rightCard, "user", 34, T.Muted, UDim2.new(0.5, 0, 0.5, -30))
	emptyIcon.fade(0.3)

	local detail = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Visible = false }, rightCard)
	mk("UIPadding", {
		PaddingTop = UDim.new(0, 14), PaddingBottom = UDim.new(0, 14), PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14),
	}, detail)
	mk("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, detail)

	local function divider(order)
		return mk("Frame", {
			BackgroundColor3 = T.Stroke, BackgroundTransparency = 0.5, Size = UDim2.new(1, 0, 0, 1), LayoutOrder = order,
		}, detail)
	end

	local top = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 64), LayoutOrder = 1 }, detail)
	local bigAvatar = mk("ImageLabel", {
		BackgroundColor3 = T.SurfaceHi, Size = UDim2.fromOffset(64, 64),
	}, top)
	mk("UICorner", { CornerRadius = UDim.new(1, 0) }, bigAvatar)
	stroke(bigAvatar, T.Accent, 0.3)
	local dName = label(top, "", UDim2.fromOffset(78, 14), UDim2.new(1, -78, 0, 18), T.FontBold, 14, T.Text)
	local dUser = label(top, "", UDim2.fromOffset(78, 34), UDim2.new(1, -78, 0, 16), T.Font, 12, T.Muted)
	divider(2)

	local function infoRow(order, name, iconName)
		local r = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 18), LayoutOrder = order }, detail)
		icon(r, iconName, 13, T.Accent, UDim2.new(0, 7, 0.5, 0))
		label(r, name, UDim2.fromOffset(20, 0), UDim2.new(0.4, -20, 1, 0), T.Font, 12, T.Muted)
		return label(r, "", UDim2.fromScale(0.4, 0), UDim2.new(0.6, 0, 1, 0), T.FontBold, 12, T.Text, Enum.TextXAlignment.Right)
	end
	local dId = infoRow(3, "User ID", "id")
	local dTeam = infoRow(4, "Team", "team")
	divider(5)

	-- status dropdown (grows inline, same pattern as the menu's dropdowns)
	local statusWrap = mk("Frame", {
		BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 6,
	}, detail)
	mk("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, statusWrap)
	local stLabel = label(statusWrap, "Status", UDim2.fromScale(0, 0), UDim2.new(1, 0, 0, 16), T.Font, 12, T.Text)
	stLabel.LayoutOrder = 1
	local stHead = mk("TextButton", {
		Text = "", AutoButtonColor = false, BackgroundColor3 = T.SurfaceHi, Size = UDim2.new(1, 0, 0, 28), LayoutOrder = 2,
	}, statusWrap)
	mk("UICorner", { CornerRadius = UDim.new(0, 6) }, stHead)
	stroke(stHead, T.Stroke, 0.6)
	local stValue = label(stHead, "None", UDim2.fromOffset(10, 0), UDim2.new(1, -34, 1, 0), T.Font, 12, T.Muted)
	local stArrow = icon(stHead, "chevron", 14, T.Muted, UDim2.new(1, -16, 0.5, 0))
	local stMenu = mk("Frame", {
		BackgroundColor3 = T.Surface, Size = UDim2.new(1, 0, 0, 0), ClipsDescendants = true, Visible = false, LayoutOrder = 3,
	}, statusWrap)
	mk("UICorner", { CornerRadius = UDim.new(0, 6) }, stMenu)
	mk("UIPadding", {
		PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4), PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4),
	}, stMenu)
	mk("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }, stMenu)

	-- action buttons (2 x 2)
	local grid = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 68), LayoutOrder = 7 }, detail)
	mk("UIGridLayout", {
		CellSize = UDim2.new(0.5, -4, 0, 30), CellPadding = UDim2.fromOffset(8, 8), SortOrder = Enum.SortOrder.LayoutOrder,
	}, grid)
	local noteLbl = label(detail, "", UDim2.fromScale(0, 0), UDim2.new(1, 0, 0, 16), T.Font, 11, T.Muted)
	noteLbl.LayoutOrder = 8
	noteLbl.TextTransparency = 1

	local noteToken = 0
	local function note(msg)
		if not running then return end
		noteToken += 1
		local mine = noteToken
		noteLbl.Text = msg
		noteLbl.TextTransparency = 0
		task.delay(3, function()
			if mine == noteToken and noteLbl.Parent then tw(noteLbl, { TextTransparency = 1 }, 0.3) end
		end)
	end

	local buttons, buttonArt = {}, {}
	local function makeButton(text, order, onClick)
		local b = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = T.SurfaceHi, LayoutOrder = order,
		}, grid)
		local content = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) }, b)
		mk("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center, VerticalAlignment = Enum.VerticalAlignment.Center,
		}, content)
		local art = icon(content, text:lower(), 13, T.Accent, UDim2.new())
		art.holder.LayoutOrder = 1
		local caption = mk("TextLabel", {
			BackgroundTransparency = 1, Text = text, Font = T.FontBold, TextSize = 12, TextColor3 = T.Text,
			AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 16), LayoutOrder = 2,
		}, content)
		buttonArt[text] = { icon = art, caption = caption }
		mk("UICorner", { CornerRadius = UDim.new(0, 6) }, b)
		b.MouseEnter:Connect(function()
			if not b:GetAttribute("Off") then tw(b, { BackgroundColor3 = T.Stroke }) end
		end)
		b.MouseLeave:Connect(function() tw(b, { BackgroundColor3 = T.SurfaceHi }) end)
		b.MouseButton1Click:Connect(function()
			if b:GetAttribute("Off") then return end
			click()
			onClick()
		end)
		buttons[text] = b
		return b
	end

	---------------------------------------------------------------- state + entries
	local entries = {} -- [userId] = entry
	local ranked = {}
	local selectedId = nil
	local mode = "List"
	local query = ""

	local thumbCache = {}
	local function loadThumb(userId, img)
		local cached = thumbCache[userId]
		if cached then
			img.Image = cached
			return
		end
		task.spawn(function()
			local ok, url = pcall(Players.GetUserThumbnailAsync, Players, userId, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
			if ok and type(url) == "string" then
				thumbCache[userId] = url
				if img.Parent then img.Image = url end
			end
		end)
	end

	local function makeBadge(parent, anchor, pos)
		local b = mk("TextLabel", {
			Text = "", Font = T.FontBold, TextSize = 11, TextColor3 = T.Muted, BackgroundColor3 = T.SurfaceHi,
			AutomaticSize = Enum.AutomaticSize.X, Size = UDim2.fromOffset(0, 18), AnchorPoint = anchor, Position = pos,
		}, parent)
		mk("UICorner", { CornerRadius = UDim.new(0, 5) }, b)
		mk("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }, b)
		b:SetAttribute("StrokeRef", true)
		local s = stroke(b, T.Stroke, 0.3)
		return b, s
	end

	local function paintBadge(badge, bstroke, e)
		if e.plr == player then
			badge.Text = "You"
			badge.BackgroundColor3, badge.BackgroundTransparency = T.Text, 0
			badge.TextColor3 = T.Background
			bstroke.Transparency = 1
		else
			local st = statusOf[e.id]
			badge.Text = badgeText(st)
			badge.BackgroundColor3, badge.BackgroundTransparency = T.SurfaceHi, 0.5
			badge.TextColor3 = STATUS_COLOR[st] or T.Muted
			bstroke.Transparency = 0.3
		end
	end

	local function baseColor(e)
		return selectedId == e.id and T.SurfaceHi or T.Surface
	end

	local function paintEntry(e)
		local c = baseColor(e)
		tw(e.row, { BackgroundColor3 = c })
		tw(e.tile, { BackgroundColor3 = c })
		local outline = selectedId == e.id and 0.35 or 1
		tw(e.rowStroke, { Transparency = outline })
		tw(e.tileStroke, { Transparency = outline })
		paintBadge(e.rowBadge, e.rowBadgeStroke, e)
		paintBadge(e.tileBadge, e.tileBadgeStroke, e)
	end

	local function refreshCount()
		countPill.Text = tostring(#Players:GetPlayers())
	end

	local function applyFilter()
		for _, e in pairs(entries) do
			local show = matchesFilter(query, e.display, e.user)
			e.row.Visible, e.tile.Visible = show, show
		end
	end

	local function resort()
		table.clear(ranked)
		for _, e in pairs(entries) do ranked[#ranked + 1] = e end
		table.sort(ranked, function(a, b) return a.key < b.key end)
		for i, e in ipairs(ranked) do
			e.row.LayoutOrder, e.tile.LayoutOrder = i, i
		end
	end

	-- status menu
	local menuOpen = false
	local function expandMenu(open)
		menuOpen = open
		if open then stMenu.Visible = true end
		tw(stMenu, { Size = UDim2.new(1, 0, 0, open and (#STATUSES * 26 + 6 + 2) or 0) }, 0.2, Enum.EasingStyle.Quint)
		tw(stArrow.holder, { Rotation = open and 180 or 0 }, 0.2)
		if not open then
			task.delay(0.21, function()
				if not menuOpen and stMenu.Parent then stMenu.Visible = false end
			end)
		end
	end

	local function selectedPlayer()
		local e = selectedId and entries[selectedId]
		return e and e.plr or nil
	end

	local function setSelfMode(isSelf)
		for name, b in pairs(buttons) do
			local off = isSelf and name ~= "Unspectate"
			b:SetAttribute("Off", off)
			buttonArt[name].caption.TextTransparency = off and 0.6 or 0
			buttonArt[name].icon.fade(off and 0.6 or 0)
		end
		stHead:SetAttribute("Off", isSelf)
		stValue.TextTransparency = isSelf and 0.6 or 0
	end

	local function fillDetail(e)
		local plr = e.plr
		bigAvatar.Image = ""
		loadThumb(e.id, bigAvatar)
		dName.Text = plr.DisplayName
		dUser.Text = "@" .. plr.Name
		dId.Text = tostring(plr.UserId)
		dTeam.Text = plr.Team and plr.Team.Name or "None"
		local st = statusOf[e.id] or "None"
		stValue.Text = st
		stValue.TextColor3 = STATUS_COLOR[st] or T.Muted
		setSelfMode(plr == player)
	end

	local function selectPlayer(id)
		local old = selectedId
		selectedId = id
		if menuOpen then expandMenu(false) end
		if old and entries[old] then paintEntry(entries[old]) end
		local e = id and entries[id]
		if e then
			paintEntry(e)
			fillDetail(e)
			detail.Visible, placeholder.Visible, emptyIcon.holder.Visible = true, false, false
		else
			selectedId = nil
			detail.Visible, placeholder.Visible, emptyIcon.holder.Visible = false, true, true
		end
	end

	for i, st in ipairs(STATUSES) do
		local item = mk("TextButton", {
			Text = st, AutoButtonColor = false, BackgroundColor3 = T.SurfaceHi, BackgroundTransparency = 1,
			Font = T.Font, TextSize = 12, TextColor3 = STATUS_COLOR[st] or T.Muted, TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.new(1, 0, 0, 24), LayoutOrder = i,
		}, stMenu)
		mk("UICorner", { CornerRadius = UDim.new(0, 5) }, item)
		mk("UIPadding", { PaddingLeft = UDim.new(0, 6) }, item)
		item.MouseEnter:Connect(function() tw(item, { BackgroundTransparency = 0 }) end)
		item.MouseLeave:Connect(function() tw(item, { BackgroundTransparency = 1 }) end)
		item.MouseButton1Click:Connect(function()
			click()
			local e = selectedId and entries[selectedId]
			if e and e.plr ~= player then
				statusOf[e.id] = st ~= "None" and st or nil
				stValue.Text = st
				stValue.TextColor3 = STATUS_COLOR[st] or T.Muted
				paintEntry(e)
			end
			expandMenu(false)
		end)
	end
	stHead.MouseButton1Click:Connect(function()
		if stHead:GetAttribute("Off") then return end
		click()
		expandMenu(not menuOpen)
	end)

	---------------------------------------------------------------- actions
	local spectating = nil
	local function stopSpectate()
		spectating = nil
		local cam, hum = workspace.CurrentCamera, humanoidOf(player)
		if cam and hum then cam.CameraSubject = hum end
	end

	local flinging, flingConn, flingOrigin = false, nil, nil
	local function stopFling(reason)
		if flingConn then
			flingConn:Disconnect()
			flingConn = nil
		end
		if flinging then
			flinging = false
			local r = rootOf(player)
			if r and flingOrigin then
				r.AssemblyLinearVelocity = Vector3.zero
				r.AssemblyAngularVelocity = Vector3.zero
				r.CFrame = flingOrigin
			end
			if reason then note(reason) end
		end
	end

	local function startFling(plr)
		if flinging then
			note("A fling is already running")
			return
		end
		local my, tr, th = rootOf(player), rootOf(plr), humanoidOf(plr)
		if not my then return note("You have no character") end
		if not tr or not th or th.Health <= 0 then return note("Target has no live character") end
		flinging, flingOrigin = true, my.CFrame
		local t0, flip = os.clock(), 1
		flingConn = RunService.Heartbeat:Connect(function()
			local r, ttr, tth = rootOf(player), rootOf(plr), humanoidOf(plr)
			if not r then return stopFling("Fling aborted: you have no character") end
			if not ttr or not tth or tth.Health <= 0 then return stopFling("Fling stopped: target is gone") end
			if ttr.AssemblyLinearVelocity.Magnitude > FLING_DONE_SPEED then return stopFling("Flung " .. plr.DisplayName) end
			if os.clock() - t0 > FLING_MAX then return stopFling("Fling timed out") end
			flip = -flip
			r.CFrame = ttr.CFrame
			r.AssemblyLinearVelocity = Vector3.new(flip * 3e4, 0, flip * 3e4)
			r.AssemblyAngularVelocity = Vector3.new(0, 4e3, 0)
		end)
	end

	makeButton("Teleport", 1, function()
		local plr = selectedPlayer()
		if not plr or plr == player then return end
		local my, tr = rootOf(player), rootOf(plr)
		if not my then return note("You have no character") end
		if not tr then return note("Target has no character") end
		my.AssemblyLinearVelocity = Vector3.zero
		my.CFrame = tr.CFrame * CFrame.new(0, 0, 4)
		note("Teleported to " .. plr.DisplayName)
	end)
	makeButton("Spectate", 2, function()
		local plr = selectedPlayer()
		if not plr or plr == player then return end
		local cam, hum = workspace.CurrentCamera, humanoidOf(plr)
		if not cam or not hum then return note("Target has no character to spectate") end
		spectating = plr
		cam.CameraSubject = hum
		note("Spectating " .. plr.DisplayName)
	end)
	makeButton("Unspectate", 3, function()
		stopSpectate()
		note("Back to your camera")
	end)
	makeButton("Fling", 4, function()
		local plr = selectedPlayer()
		if not plr or plr == player then return end
		startFling(plr)
	end)

	-- keeps the camera on the target across respawns; drops it when the target leaves
	conns[#conns + 1] = RunService.Heartbeat:Connect(function()
		if not spectating then return end
		if spectating.Parent == nil then
			stopSpectate()
			return
		end
		local cam, hum = workspace.CurrentCamera, humanoidOf(spectating)
		if cam and hum and cam.CameraSubject ~= hum then cam.CameraSubject = hum end
	end)

	---------------------------------------------------------------- entry building
	local function addEntry(plr)
		if entries[plr.UserId] then return end
		local e = { plr = plr, id = plr.UserId, display = plr.DisplayName, user = plr.Name, conns = {} }
		e.key = sortKey(plr == player, e.display, e.user)

		-- list row
		local row = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = T.Surface, Size = UDim2.new(1, 0, 0, 44),
		}, listScroll)
		mk("UICorner", { CornerRadius = UDim.new(0, 7) }, row)
		local av = mk("ImageLabel", {
			BackgroundColor3 = T.SurfaceHi, Position = UDim2.fromOffset(8, 5), Size = UDim2.fromOffset(34, 34),
		}, row)
		mk("UICorner", { CornerRadius = UDim.new(1, 0) }, av)
		label(row, e.display, UDim2.fromOffset(50, 6), UDim2.new(1, -140, 0, 16), T.FontBold, 12, T.Text)
		label(row, "@" .. e.user, UDim2.fromOffset(50, 23), UDim2.new(1, -140, 0, 14), T.Font, 11, T.Muted)
		e.rowBadge, e.rowBadgeStroke = makeBadge(row, Vector2.new(1, 0.5), UDim2.new(1, -10, 0.5, 0))
		e.row, e.rowStroke = row, stroke(row, T.Accent, 1)
		loadThumb(e.id, av)

		-- grid tile
		local tile = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = T.Surface,
		}, gridScroll)
		mk("UICorner", { CornerRadius = UDim.new(0, 8) }, tile)
		local tav = mk("ImageLabel", {
			BackgroundColor3 = T.SurfaceHi, AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 10),
			Size = UDim2.fromOffset(56, 56),
		}, tile)
		mk("UICorner", { CornerRadius = UDim.new(1, 0) }, tav)
		label(tile, e.display, UDim2.fromOffset(6, 72), UDim2.new(1, -12, 0, 16), T.FontBold, 11, T.Text, Enum.TextXAlignment.Center)
		label(tile, "@" .. e.user, UDim2.fromOffset(6, 88), UDim2.new(1, -12, 0, 14), T.Font, 10, T.Muted, Enum.TextXAlignment.Center)
		e.tileBadge, e.tileBadgeStroke = makeBadge(tile, Vector2.new(0.5, 1), UDim2.new(0.5, 0, 1, -8))
		e.tile, e.tileStroke = tile, stroke(tile, T.Accent, 1)
		loadThumb(e.id, tav)

		for _, pair in ipairs({ { row, "row" }, { tile, "tile" } }) do
			local obj = pair[1]
			obj.MouseEnter:Connect(function()
				if selectedId ~= e.id then tw(obj, { BackgroundColor3 = T.Surface:Lerp(T.SurfaceHi, 0.5) }) end
			end)
			obj.MouseLeave:Connect(function() tw(obj, { BackgroundColor3 = baseColor(e) }) end)
			obj.MouseButton1Click:Connect(function()
				click()
				selectPlayer(e.id)
			end)
		end

		e.conns[#e.conns + 1] = plr:GetPropertyChangedSignal("Team"):Connect(function()
			if selectedId == e.id then dTeam.Text = plr.Team and plr.Team.Name or "None" end
		end)

		entries[e.id] = e
		paintEntry(e)
		e.row.Visible = matchesFilter(query, e.display, e.user)
		e.tile.Visible = e.row.Visible
		resort()
		refreshCount()
	end

	local function removeEntry(plr)
		local e = entries[plr.UserId]
		if not e then return end
		if selectedId == e.id then selectPlayer(nil) end
		for _, c in ipairs(e.conns) do c:Disconnect() end
		e.row:Destroy()
		e.tile:Destroy()
		entries[e.id] = nil
		resort()
		refreshCount()
	end

	for _, plr in ipairs(Players:GetPlayers()) do addEntry(plr) end
	conns[#conns + 1] = Players.PlayerAdded:Connect(addEntry)
	conns[#conns + 1] = Players.PlayerRemoving:Connect(function(plr)
		-- PlayerRemoving fires while the player is still in GetPlayers(), so fix the count after it is gone
		removeEntry(plr)
		task.defer(refreshCount)
	end)
	refreshCount()

	---------------------------------------------------------------- search + mode
	search:GetPropertyChangedSignal("Text"):Connect(function()
		query = search.Text
		applyFilter()
	end)

	local function setMode(m)
		if mode == m then return end
		mode = m
		listScroll.Visible, gridScroll.Visible = m == "List", m == "Grid"
		tw(segPill, { Position = m == "List" and UDim2.fromOffset(3, 3) or UDim2.new(0.5, 1, 0, 3) }, 0.2, Enum.EasingStyle.Quint)
		for name, b in pairs(segBtns) do
			tw(b, { TextColor3 = name == m and T.Text or T.Muted })
			segIcons[name].color(name == m and T.Accent or T.Muted)
		end
	end
	segBtns.List.MouseButton1Click:Connect(function() click() setMode("List") end)
	segBtns.Grid.MouseButton1Click:Connect(function() click() setMode("Grid") end)

	---------------------------------------------------------------- show / hide / unload
	local api = {}

	function api:Show()
		if not running then return end
		shown = true
		win.Visible = true
		local goal = fitScale()
		winScale.Scale = goal * 0.92
		tw(winScale, { Scale = goal }, 0.28, Enum.EasingStyle.Back)
		refreshCount()
	end

	function api:Hide()
		if not running or not shown then return end
		shown = false
		if menuOpen then expandMenu(false) end
		tw(winScale, { Scale = winScale.Scale * 0.94 }, 0.14)
		task.delay(0.15, function()
			if not shown and win.Parent then win.Visible = false end
		end)
	end

	-- position, and a fixed scale (nil = fit the screen)
	function api:Place(position, scale)
		if not running then return end
		win.Position, placedScale = position, scale
		if shown then winScale.Scale = fitScale() end
	end

	function api:Toggle()
		if shown then api:Hide() else api:Show() end
	end

	function api:IsVisible()
		return shown
	end

	-- "None" / "Friend" / "Enemy" / "Priority" for a Player
	function api:GetStatus(plr)
		return statusOf[plr.UserId] or "None"
	end

	function api:Unload()
		if not running then return end
		stopFling()
		stopSpectate()
		running = false
		for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
		table.clear(conns)
		for _, e in pairs(entries) do
			for _, c in ipairs(e.conns) do pcall(function() c:Disconnect() end) end
		end
		if ownGui then
			pcall(function() gui:Destroy() end)
		else
			pcall(function() win:Destroy() end)
		end
		if env and env.FROST_PLAYERLIST == api then env.FROST_PLAYERLIST = nil end
	end

	closeBtn.MouseButton1Click:Connect(function()
		click()
		api:Hide()
		if type(ctx.OnClose) == "function" then ctx.OnClose() end
	end)
	conns[#conns + 1] = workspace.CurrentCamera and workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
		if shown then winScale.Scale = fitScale() end
	end) or nil
	if not ownGui then
		conns[#conns + 1] = gui.Destroying:Connect(function() api:Unload() end)
	end

	if env then env.FROST_PLAYERLIST = api end
	return api
end
