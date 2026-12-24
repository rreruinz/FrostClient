--[[
	Frost Client - ui/topbar.lua
	A small bar at the top of the screen for opening and hiding each window.

	local factory = loadstring(game:HttpGet(URL), "=topbar")()
	local bar = factory({ Theme = Theme, Gui = gui, Items = {
		{ name = "Menu", icon = "menu", isOn = function() return true end, toggle = function() end },
	} })
	bar:Show()   bar:Hide()   bar:Refresh()   bar:Unload()
]]

local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")

local function tw(obj, props, time, style)
	TweenService:Create(obj, TweenInfo.new(time or 0.16, style or Enum.EasingStyle.Quad), props):Play()
end

local function mk(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do
		o[k] = v
	end
	if o:IsA("GuiObject") then o.BorderSizePixel = 0 end
	o.Parent = parent
	return o
end

local function round(parent, radius)
	mk("UICorner", { CornerRadius = radius and UDim.new(0, radius) or UDim.new(1, 0) }, parent)
end

-- rounded lines on a 24x24 grid: { x1, y1, x2, y2, ... }
local ICONS = {
	menu = { { 4, 4, 20, 4, 20, 20, 4, 20, 4, 4 }, { 10, 4, 10, 20 } },
	users = {
		{ 7, 5, 10, 5, 12, 7, 12, 10, 10, 12, 7, 12, 5, 10, 5, 7, 7, 5 },
		{ 2.5, 20, 3.5, 17, 6, 15.5, 11, 15.5, 13.5, 17, 14.5, 20 },
		{ 15, 5, 18, 7, 18, 10, 15, 12 },
		{ 18, 15.5, 20.5, 17, 21.5, 20 },
	},
}

return function(ctx)
	local T, gui = ctx.Theme, ctx.Gui
	local WIDTH_PER_ITEM, HEIGHT = 124, 40
	local width = #ctx.Items * WIDTH_PER_ITEM + 8
	local SHOWN, HIDDEN = UDim2.new(0.5, 0, 0, 8), UDim2.new(0.5, 0, 0, -HEIGHT - 8)
	local shown = false

	local bar = mk("Frame", {
		Name = "TopBar", BackgroundColor3 = T.Sidebar, AnchorPoint = Vector2.new(0.5, 0), Position = HIDDEN,
		Size = UDim2.fromOffset(width, HEIGHT), Visible = false, ZIndex = 8, Active = true,
	}, gui)
	round(bar, 12)
	mk("UIStroke", { Color = T.Stroke, Transparency = 0.3 }, bar)

	local buttons = {}
	for i, item in ipairs(ctx.Items) do
		local b = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = T.SurfaceHi, BackgroundTransparency = 1,
			Position = UDim2.fromOffset(4 + (i - 1) * WIDTH_PER_ITEM, 4),
			Size = UDim2.fromOffset(WIDTH_PER_ITEM, HEIGHT - 8),
		}, bar)
		round(b, 9)
		local press = mk("UIScale", { Scale = 1 }, b)

		local art = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 19, 0.5, 0),
			Size = UDim2.fromOffset(96, 96),
		}, b)
		local artScale = mk("UIScale", { Scale = 15 / 96 }, art)
		local lines = {}
		for _, p in ipairs(ICONS[item.icon] or ICONS.menu) do
			for n = 1, #p - 3, 2 do
				local x1, y1, x2, y2 = p[n] * 4, p[n + 1] * 4, p[n + 2] * 4, p[n + 3] * 4
				local dx, dy = x2 - x1, y2 - y1
				local line = mk("Frame", {
					BackgroundColor3 = T.Muted, AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
					Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 9, 9), Rotation = math.deg(math.atan2(dy, dx)),
				}, art)
				round(line)
				lines[#lines + 1] = line
			end
		end

		local caption = mk("TextLabel", {
			BackgroundTransparency = 1, Text = item.name, Font = T.FontBold, TextSize = 12, TextColor3 = T.Muted,
			Position = UDim2.fromOffset(34, 0), Size = UDim2.new(1, -38, 1, 0), TextXAlignment = Enum.TextXAlignment.Left,
		}, b)

		local function paint()
			local on = item.isOn()
			tw(b, { BackgroundTransparency = on and 0 or 1 })
			tw(caption, { TextColor3 = on and T.Text or T.Muted })
			for _, line in ipairs(lines) do tw(line, { BackgroundColor3 = on and T.Accent or T.Muted }) end
		end
		buttons[i] = paint

		b.MouseEnter:Connect(function() tw(artScale, { Scale = 18 / 96 }, 0.22, Enum.EasingStyle.Back) end)
		b.MouseLeave:Connect(function()
			tw(artScale, { Scale = 15 / 96 })
			tw(press, { Scale = 1 })
		end)
		b.MouseButton1Down:Connect(function() tw(press, { Scale = 0.93 }, 0.08) end)
		b.MouseButton1Up:Connect(function() tw(press, { Scale = 1 }, 0.3, Enum.EasingStyle.Back) end)
		b.MouseButton1Click:Connect(function()
			local sound = SoundService:FindFirstChild("FrostClick")
			if sound then SoundService:PlayLocalSound(sound) end
			item.toggle()
		end)
	end

	local api = {}

	function api:Refresh()
		for _, paint in ipairs(buttons) do paint() end
	end

	function api:Show()
		api:Refresh()
		if shown then return end
		shown = true
		bar.Visible = true
		tw(bar, { Position = SHOWN }, 0.35, Enum.EasingStyle.Back)
	end

	function api:Hide()
		if not shown then return end
		shown = false
		tw(bar, { Position = HIDDEN }, 0.2)
		task.delay(0.21, function()
			if not shown then bar.Visible = false end
		end)
	end

	function api:Unload()
		bar:Destroy()
	end

	return api
end
