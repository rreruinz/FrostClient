--[[
	Frost Client - ui/extras/notfication.lua
	A preview notification that shows while the UI is open, plus real alerts through :Notify(). Hold it for 2 seconds, then drag:
	it snaps to whichever screen corner you let go nearest to.

	local factory = loadstring(game:HttpGet(URL), "=notfication")()
	local note = factory({ Theme = Theme, Gui = gui })
	note:Show()   note:Hide()   note:Unload()
	note:Notify(title, message, seconds)   -- a real alert: shows even while the menu is hidden, stacks, clears itself
]]

local TweenService = game:GetService("TweenService")
local UIS = game:GetService("UserInputService")

local WIDTH, HEIGHT = 270, 66
local SIDE, TOP, BOTTOM = 16, 64, 16 -- TOP clears Roblox's own buttons
local HOLD_TIME = 2
local NEAR = 240 -- how close (pixels) before a corner starts blinking
local CORNERS = { TopLeft = { 0, 0 }, TopRight = { 1, 0 }, BottomLeft = { 0, 1 }, BottomRight = { 1, 1 } }

local function tw(obj, props, time, style)
	local t = TweenService:Create(obj, TweenInfo.new(time or 0.16, style or Enum.EasingStyle.Quad), props)
	t:Play()
	return t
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
	mk("UICorner", { CornerRadius = UDim.new(0, radius) }, parent)
end

-- the menu's two-tone snowflake, drawn large and scaled down
local function buildLogo(parent, T, size, position)
	local art = mk("Frame", {
		BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = position,
		Size = UDim2.fromOffset(540, 540),
	}, parent)
	mk("UIScale", { Scale = size / 540 }, art)
	local function block(x, y, w, h, rotation, color)
		round(mk("Frame", {
			BackgroundColor3 = color, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(270 + x, 270 + y),
			Size = UDim2.fromOffset(w, h), Rotation = rotation,
		}, art), 5)
	end
	local function arm(degrees, color, start, originY, pointedBase)
		local a = math.rad(degrees)
		local function along(u, w, h, turn)
			block(math.cos(a) * u, originY + math.sin(a) * u, w, h, degrees + turn, color)
		end
		along((start + 237) / 2, 237 - start, 56, 0)
		along(237, 40, 40, 45)
		if pointedBase then along(start, 40, 40, 45) end
		for _, turn in ipairs({ -60, 60 }) do
			local b = math.rad(degrees + turn)
			block(math.cos(a) * 140 + math.cos(b) * 52, originY + math.sin(a) * 140 + math.sin(b) * 52,
				108, 36, degrees + turn, color)
		end
	end
	local light, mid, dim = T.LogoLight or T.Accent, T.LogoMid or T.Accent, T.LogoDim or T.AccentDim
	arm(-90, dim, 58, 0, true); arm(90, dim, 58, 0, true)
	arm(-30, light, 40, 8); arm(30, light, 40, -8)
	arm(-150, mid, 40, 8); arm(150, dim, 40, -8)
	block(32, 0, 34, 48, 0, light)
	block(-32, -12, 34, 24, 0, mid)
	block(-32, 12, 34, 24, 0, dim)
	return art
end

return function(ctx)
	local T, gui = ctx.Theme, ctx.Gui
	local okEnv, env = pcall(getgenv)
	if not okEnv or type(env) ~= "table" then env = {} end
	local corner = CORNERS[env.FROST_NOTIFY_CORNER] and env.FROST_NOTIFY_CORNER or "TopRight"
	local shown, dragging, holdId = false, false, 0
	local pressInput, pressAt, cardAt, near = nil, nil, nil, nil
	local conns = {}
	local layoutAlerts -- set below: re-stacks the alert cards

	local function spot(name) -- center of the card when it sits in that corner
		local c, screen = CORNERS[name], gui.AbsoluteSize
		local x = c[1] == 0 and SIDE + WIDTH / 2 or screen.X - SIDE - WIDTH / 2
		local y = c[2] == 0 and TOP + HEIGHT / 2 or screen.Y - BOTTOM - HEIGHT / 2
		return Vector2.new(x, y)
	end
	local function at(v) return UDim2.fromOffset(v.X, v.Y) end
	local function offscreen(name) -- just past the nearest side edge
		local v, side = spot(name), CORNERS[name][1] == 0 and -1 or 1
		return UDim2.fromOffset(v.X + side * (WIDTH + SIDE + 20), v.Y)
	end

	---------------------------------------------------------------- corner highlights
	local ghosts = {}
	for name in pairs(CORNERS) do
		local ghost = mk("Frame", {
			BackgroundColor3 = T.Accent, BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(WIDTH, HEIGHT), Visible = false, ZIndex = 29,
		}, gui)
		round(ghost, 10)
		local outline = mk("UIStroke", { Color = T.Accent, Thickness = 2, Transparency = 0.75 }, ghost)
		ghosts[name] = { frame = ghost, stroke = outline, blinks = {} }
	end

	local function blink(name, on)
		local g = ghosts[name]
		for _, t in ipairs(g.blinks) do t:Cancel() end
		table.clear(g.blinks)
		g.stroke.Transparency, g.frame.BackgroundTransparency = on and 0 or 0.75, on and 0.7 or 1
		if not on then return end
		local info = TweenInfo.new(0.35, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
		g.blinks = {
			TweenService:Create(g.stroke, info, { Transparency = 0.7 }),
			TweenService:Create(g.frame, info, { BackgroundTransparency = 0.95 }),
		}
		for _, t in ipairs(g.blinks) do t:Play() end
	end

	local function setNear(name)
		if near == name then return end
		if near then blink(near, false) end
		near = name
		if near then blink(near, true) end
	end

	local function showGhosts(on)
		if not on then setNear(nil) end
		for name, g in pairs(ghosts) do
			g.frame.Position = at(spot(name))
			g.frame.Visible = on
		end
	end

	local function closest(point)
		local best, distance = corner, math.huge
		for name in pairs(CORNERS) do
			local d = (spot(name) - point).Magnitude
			if d < distance then best, distance = name, d end
		end
		return best, distance
	end

	---------------------------------------------------------------- card
	local card = mk("TextButton", {
		Name = "Notification", Text = "", AutoButtonColor = false, BackgroundColor3 = T.Background,
		AnchorPoint = Vector2.new(0.5, 0.5), Position = offscreen(corner), Size = UDim2.fromOffset(WIDTH, HEIGHT),
		ClipsDescendants = true, Visible = false, ZIndex = 30,
	}, gui)
	round(card, 10)
	mk("UIStroke", { Color = T.Stroke, Transparency = 0.3, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, card)
	local scale = mk("UIScale", { Scale = 1 }, card)

	-- header: logo, app name, time. The message sits underneath.
	local logo = buildLogo(card, T, 18, UDim2.fromOffset(21, 19))
	local function line(str, position, size, font, textSize, color, align)
		mk("TextLabel", {
			BackgroundTransparency = 1, Text = str, Font = font, TextSize = textSize, TextColor3 = color,
			TextXAlignment = align or Enum.TextXAlignment.Left, Position = position, Size = size,
		}, card)
	end
	line("Frost Client", UDim2.fromOffset(36, 11), UDim2.new(1, -90, 0, 16), T.FontBold, 12, T.Text)
	line("now", UDim2.new(1, -52, 0, 11), UDim2.fromOffset(40, 16), T.Font, 11, T.Muted, Enum.TextXAlignment.Right)
	line("This is a preview of a notification", UDim2.fromOffset(12, 38), UDim2.new(1, -24, 0, 18), T.Font, 13, T.Text)

	local fill = mk("Frame", { -- fills while held, same colors as the menu's sliders
		BackgroundColor3 = Color3.new(1, 1, 1), AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 10, 1, 0),
		Size = UDim2.fromOffset(0, 2),
	}, card)
	mk("UIGradient", { Color = ColorSequence.new(T.AccentDim, T.Accent) }, fill)
	local filling

	local function release()
		holdId += 1
		pressInput = nil
		if filling then filling:Cancel() end
		tw(fill, { Size = UDim2.fromOffset(0, 2) }, 0.15)
		tw(scale, { Scale = 1 }, 0.3, Enum.EasingStyle.Back)
		if not dragging then return end
		dragging = false
		corner = closest(Vector2.new(card.Position.X.Offset, card.Position.Y.Offset))
		env.FROST_NOTIFY_CORNER = corner
		showGhosts(false)
		tw(card, { Position = at(spot(corner)) }, 0.35, Enum.EasingStyle.Back)
		if layoutAlerts then layoutAlerts() end
	end

	card.InputBegan:Connect(function(input)
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.MouseButton1 and kind ~= Enum.UserInputType.Touch then return end
		release()
		pressInput, pressAt = input, input.Position
		local id = holdId
		filling = tw(fill, { Size = UDim2.new(1, -20, 0, 2) }, HOLD_TIME, Enum.EasingStyle.Linear)
		task.delay(HOLD_TIME, function()
			if id ~= holdId or not shown then return end
			dragging = true
			pressAt = pressInput.Position
			cardAt = Vector2.new(card.Position.X.Offset, card.Position.Y.Offset)
			tw(scale, { Scale = 1.06 }, 0.25, Enum.EasingStyle.Back)
			showGhosts(true)
		end)
	end)

	conns[#conns + 1] = UIS.InputChanged:Connect(function(input)
		if not pressInput then return end
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.MouseMovement and input ~= pressInput then return end
		if not dragging then
			pressInput = input -- remember where the pointer is for when the hold finishes
			return
		end
		local delta = input.Position - pressAt
		local point = cardAt + Vector2.new(delta.X, delta.Y)
		card.Position = at(point)
		local name, distance = closest(point)
		setNear(distance <= NEAR and name or nil)
	end)

	conns[#conns + 1] = UIS.InputEnded:Connect(function(input)
		local kind = input.UserInputType
		if pressInput and (kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch) then release() end
	end)

	conns[#conns + 1] = gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if shown and not dragging then card.Position = at(spot(corner)) end
		if layoutAlerts then layoutAlerts() end
	end)

	---------------------------------------------------------------- alerts (api:Notify)
	-- Real notifications. They show whether or not the menu is open, stack next to the preview card's corner and
	-- slide away on their own (or when clicked). They use the preview card's own colors.
	local ALERT_GAP, MAX_ALERTS = 8, 4
	local alerts = {}

	local function alertSpot(index) -- center of the index-th alert (1 = closest to the corner)
		local v = spot(corner)
		local slot = (index - 1) + (shown and 1 or 0) -- the preview card takes the first slot while it is up
		local down = CORNERS[corner][2] == 0 and 1 or -1
		return Vector2.new(v.X, v.Y + down * slot * (HEIGHT + ALERT_GAP))
	end

	function layoutAlerts()
		for i, a in ipairs(alerts) do
			if a.card.Parent then tw(a.card, { Position = at(alertSpot(i)) }, 0.3, Enum.EasingStyle.Quint) end
		end
	end

	local function dismiss(a)
		local index = table.find(alerts, a)
		if not index then return end
		table.remove(alerts, index)
		local side = CORNERS[corner][1] == 0 and -1 or 1
		local pos = a.card.Position
		tw(a.card, { Position = UDim2.fromOffset(pos.X.Offset + side * (WIDTH + SIDE + 20), pos.Y.Offset) }, 0.25)
		task.delay(0.27, function() a.card:Destroy() end)
		layoutAlerts()
	end

	---------------------------------------------------------------- show / hide / unload
	local api = {}

	function api:Show()
		if shown then return end
		shown = true
		card.Position, card.Visible = offscreen(corner), true
		logo.Rotation = -120
		tw(logo, { Rotation = 0 }, 0.6, Enum.EasingStyle.Back)
		tw(card, { Position = at(spot(corner)) }, 0.4, Enum.EasingStyle.Back)
		layoutAlerts()
	end

	function api:Hide()
		if not shown then return end
		release()
		shown = false
		layoutAlerts()
		tw(card, { Position = offscreen(corner) }, 0.2)
		task.delay(0.21, function()
			if not shown then card.Visible = false end
		end)
	end

	-- title / message are plain text, seconds is how long it stays (default 8)
	function api:Notify(title, message, seconds)
		while #alerts >= MAX_ALERTS do dismiss(alerts[1]) end
		local a = {}
		a.card = mk("TextButton", {
			Name = "Alert", Text = "", AutoButtonColor = false, BackgroundColor3 = T.Background,
			AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(WIDTH, HEIGHT), ClipsDescendants = true, ZIndex = 31,
		}, gui)
		local card2 = a.card
		round(card2, 10)
		mk("UIStroke", { Color = T.Stroke, Transparency = 0.3, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, card2)
		buildLogo(card2, T, 18, UDim2.fromOffset(21, 19))
		local function text(str, position, size, font, textSize, color, align, wrapped)
			mk("TextLabel", {
				BackgroundTransparency = 1, Text = str, Font = font, TextSize = textSize, TextColor3 = color,
				TextXAlignment = align or Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top,
				TextWrapped = wrapped == true, TextTruncate = Enum.TextTruncate.AtEnd,
				Position = position, Size = size,
			}, card2)
		end
		text(tostring(title or "Frost Client"), UDim2.fromOffset(36, 11), UDim2.new(1, -90, 0, 16), T.FontBold, 12, T.Text)
		text("now", UDim2.new(1, -52, 0, 11), UDim2.fromOffset(40, 16), T.Font, 11, T.Muted, Enum.TextXAlignment.Right)
		-- two lines fit under the header, so a long "name (@user) - role, rank" line wraps instead of being cut off
		text(tostring(message or ""), UDim2.fromOffset(12, 34), UDim2.new(1, -24, 0, 28), T.Font, 12, T.Text, nil, true)

		alerts[#alerts + 1] = a
		local target = alertSpot(#alerts)
		local side = CORNERS[corner][1] == 0 and -1 or 1
		card2.Position = UDim2.fromOffset(target.X + side * (WIDTH + SIDE + 20), target.Y)
		tw(card2, { Position = at(target) }, 0.4, Enum.EasingStyle.Back)
		card2.MouseButton1Click:Connect(function() dismiss(a) end)
		task.delay(tonumber(seconds) or 8, function()
			if card2.Parent then dismiss(a) end
		end)
	end

	function api:Unload()
		release()
		for _, c in ipairs(conns) do c:Disconnect() end
		for _, g in pairs(ghosts) do g.frame:Destroy() end
		for _, a in ipairs(alerts) do a.card:Destroy() end
		table.clear(alerts)
		card:Destroy()
	end

	return api
end
