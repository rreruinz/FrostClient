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

-- icons are drawn on a 96x96 canvas, then scaled down so edges stay smooth
local function shape(parent, color, x, y, w, h, radius, rotation)
	local f = mk("Frame", {
		BackgroundColor3 = color, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h), Rotation = rotation or 0,
	}, parent)
	round(f, radius)
	return f
end

local ICONS = {}

function ICONS.menu(art, color) -- the Frost snowflake
	local parts = {}
	local function line(x1, y1, x2, y2)
		local dx, dy = x2 - x1, y2 - y1
		parts[#parts + 1] = shape(art, color, (x1 + x2) / 2, (y1 + y2) / 2,
			math.sqrt(dx * dx + dy * dy) + 9, 9, nil, math.deg(math.atan2(dy, dx)))
	end
	for i = 0, 5 do
		local a = math.rad(i * 60 - 90)
		line(48, 48, 48 + math.cos(a) * 40, 48 + math.sin(a) * 40)
		local x, y = 48 + math.cos(a) * 25, 48 + math.sin(a) * 25
		for _, turn in ipairs({ -48, 48 }) do
			local b = a + math.rad(turn)
			line(x, y, x + math.cos(b) * 13, y + math.sin(b) * 13)
		end
	end
	return parts
end

function ICONS.users(art, color) -- two filled silhouettes
	local parts = {}
	local function dome(x, y, w, h, inner, shift) -- the top of a rounded block
		local clip = mk("Frame", {
			BackgroundTransparency = 1, ClipsDescendants = true, Position = UDim2.fromOffset(x, y),
			Size = UDim2.fromOffset(w, h),
		}, art)
		parts[#parts + 1] = shape(clip, color, shift + inner / 2, inner / 2, inner, inner, nil)
	end
	parts[#parts + 1] = shape(art, color, 36, 28, 34, 34)
	dome(6, 52, 60, 32, 60, 0)
	parts[#parts + 1] = shape(art, color, 70, 33, 25, 25)
	dome(71, 55, 22, 26, 44, -22)
	return parts
end

function ICONS.keyboard(art, color) -- keyboard outline, a row of keys and a space bar
	local parts = {}
	parts[#parts + 1] = shape(art, color, 48, 27.5, 80, 7, 3)
	parts[#parts + 1] = shape(art, color, 48, 68.5, 80, 7, 3)
	parts[#parts + 1] = shape(art, color, 11.5, 48, 7, 48, 3)
	parts[#parts + 1] = shape(art, color, 84.5, 48, 7, 48, 3)
	for i = 0, 3 do
		parts[#parts + 1] = shape(art, color, 26 + i * 15, 40, 9, 9, 2)
	end
	parts[#parts + 1] = shape(art, color, 48, 57, 36, 8, 2)
	return parts
end

return function(ctx)
	local T, gui = ctx.Theme, ctx.Gui
	local WIDTH_PER_ITEM, HEIGHT = 46, 44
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
			Text = "", AutoButtonColor = false, BackgroundTransparency = 1,
			Position = UDim2.fromOffset(4 + (i - 1) * WIDTH_PER_ITEM, 4),
			Size = UDim2.fromOffset(WIDTH_PER_ITEM, HEIGHT - 8),
		}, bar)
		local press = mk("UIScale", { Scale = 1 }, b)

		local art = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.45),
			Size = UDim2.fromOffset(96, 96),
		}, b)
		local artScale = mk("UIScale", { Scale = 20 / 96 }, art)
		local parts = (ICONS[item.icon] or ICONS.menu)(art, T.Muted)

		-- line under the icon while its window is open
		local mark = mk("Frame", {
			BackgroundColor3 = T.Accent, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -3),
			Size = UDim2.fromOffset(0, 2),
		}, b)
		round(mark)

		local function paint()
			local on = item.isOn()
			tw(mark, { Size = UDim2.fromOffset(on and 14 or 0, 2) }, 0.25, Enum.EasingStyle.Back)
			for _, part in ipairs(parts) do tw(part, { BackgroundColor3 = on and T.Accent or T.Muted }) end
		end
		buttons[i] = paint

		b.MouseEnter:Connect(function() tw(artScale, { Scale = 23 / 96 }, 0.22, Enum.EasingStyle.Back) end)
		b.MouseLeave:Connect(function()
			tw(artScale, { Scale = 20 / 96 })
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
