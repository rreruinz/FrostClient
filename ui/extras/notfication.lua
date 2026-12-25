@@ -1,11 +1,12 @@
--[[
	Frost Client - ui/extras/notfication.lua
	A preview notification that shows while the UI is open. Hold it for 2 seconds, then drag:
	A preview notification that shows while the UI is open, plus real alerts through :Notify(). Hold it for 2 seconds, then drag:
	it snaps to whichever screen corner you let go nearest to.

	local factory = loadstring(game:HttpGet(URL), "=notfication")()
	local note = factory({ Theme = Theme, Gui = gui })
	note:Show()   note:Hide()   note:Unload()
	note:Notify(title, message, seconds)   -- a real alert: shows even while the menu is hidden, stacks, clears itself
]]

local TweenService = game:GetService("TweenService")
@@ -82,6 +83,7 @@
	local shown, dragging, holdId = false, false, 0
	local pressInput, pressAt, cardAt, near = nil, nil, nil, nil
	local conns = {}
	local layoutAlerts -- set below: re-stacks the alert cards

	local function spot(name) -- center of the card when it sits in that corner
		local c, screen = CORNERS[name], gui.AbsoluteSize
@@ -186,6 +188,7 @@
		env.FROST_NOTIFY_CORNER = corner
		showGhosts(false)
		tw(card, { Position = at(spot(corner)) }, 0.35, Enum.EasingStyle.Back)
		if layoutAlerts then layoutAlerts() end
	end

	card.InputBegan:Connect(function(input)
@@ -229,6 +232,37 @@
		if shown and not dragging then card.Position = at(spot(corner)) end
	end)

	---------------------------------------------------------------- alerts (api:Notify)
	-- Real notifications. They show whether or not the menu is open, stack next to the preview card's corner and
	-- slide away on their own (or when clicked).
	local ALERT_GAP, MAX_ALERTS = 8, 4
	local ALERT_RED = Color3.fromRGB(228, 122, 122)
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

@@ -239,24 +273,63 @@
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
		mk("UIStroke", { Color = ALERT_RED, Transparency = 0.45, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, card2)
		mk("Frame", { BackgroundColor3 = ALERT_RED, Size = UDim2.new(0, 3, 1, 0) }, card2)
		buildLogo(card2, T, 18, UDim2.fromOffset(22, 19))
		local function text(str, position, size, font, textSize, color, align)
			mk("TextLabel", {
				BackgroundTransparency = 1, Text = str, Font = font, TextSize = textSize, TextColor3 = color,
				TextXAlignment = align or Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
				Position = position, Size = size,
			}, card2)
		end
		text(tostring(title or "Frost Client"), UDim2.fromOffset(38, 11), UDim2.new(1, -92, 0, 16), T.FontBold, 12, T.Text)
		text("now", UDim2.new(1, -52, 0, 11), UDim2.fromOffset(40, 16), T.Font, 11, T.Muted, Enum.TextXAlignment.Right)
		text(tostring(message or ""), UDim2.fromOffset(14, 38), UDim2.new(1, -26, 0, 18), T.Font, 13, T.Text)

		alerts[#alerts + 1] = a
		local target = alertSpot(#alerts)
		local side = CORNERS[corner][1] == 0 and -1 or 1
		card2.Position = UDim2.fromOffset(target.X + side * (WIDTH + SIDE + 20), target.Y)
		tw(card2, { Position = at(target) }, 0.4, Enum.EasingStyle.Back)
		card2.MouseButton1Click:Connect(function() dismiss(a) end)
		task.delay(seconds or 8, function()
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
