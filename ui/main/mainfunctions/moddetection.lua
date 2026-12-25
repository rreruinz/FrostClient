--[[
	Frost Client - ui/main/mainfunctions/moddetection.lua
	Looks at everyone in the server and sends a notification for each player who holds a high rank in the Z ZHD STARS
	group (https://www.roblox.com/communities/1099600954). Menu: Settings > Mod Detection (on by default).

	local factory = loadstring(game:HttpGet(URL), "=moddetection")()
	local mods = factory({ Theme = Theme, Gui = gui, Enabled = true, Notify = function(title, message, seconds) end })
	mods:SetEnabled(true / false)   mods:Unload()

	ctx.Notify is called as a plain function. If it errors (for example the menu passes a notifier object whose
	:Notify method is missing because an old notfication.lua is loaded), the alert is shown by a small toast drawn
	by this file on ctx.Gui, so a high-rank player is never silently missed. The console print always happens first.

	MIN_RANK is the lowest group rank that counts as "high". Roles of this group were not checked when this was
	written: the notification shows each player's role name and rank number, so set MIN_RANK to the rank of the
	lowest role you want to be warned about.
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local GROUP_ID = 1099600954
local MIN_RANK = 100 -- group ranks run 1-255; players below this are ignored
local NOTIFY_SECONDS = 10

local TOAST_W, TOAST_H, TOAST_GAP, TOAST_TOP, TOAST_SIDE, TOAST_MAX = 270, 66, 8, 64, 16, 4

return function(ctx)
	ctx = type(ctx) == "table" and ctx or {}
	local player = Players.LocalPlayer
	local enabled, running = ctx.Enabled ~= false, true
	local conns = {}
	local info = {} -- [UserId] = { rank, role } once looked up (cleared when the player leaves)
	local alerted = {} -- [UserId] = true once their notification has been sent
	local looking = {} -- [UserId] = true while a lookup is running
	local toasts = {}
	local warnedNotify = false

	---------------------------------------------------------------- fallback toast
	local function layoutToasts()
		for i, card in ipairs(toasts) do
			TweenService:Create(card, TweenInfo.new(0.3, Enum.EasingStyle.Quint),
				{ Position = UDim2.new(1, -TOAST_SIDE, 0, TOAST_TOP + (i - 1) * (TOAST_H + TOAST_GAP)) }):Play()
		end
	end

	local function removeToast(card)
		local index = table.find(toasts, card)
		if not index then return end
		table.remove(toasts, index)
		TweenService:Create(card, TweenInfo.new(0.25), { Position = UDim2.new(1, TOAST_W + 20, 0, card.Position.Y.Offset) }):Play()
		task.delay(0.27, function() card:Destroy() end)
		layoutToasts()
	end

	local function toast(title, message, seconds)
		local gui = ctx.Gui
		if typeof(gui) ~= "Instance" or not gui.Parent then return false end
		local T = type(ctx.Theme) == "table" and ctx.Theme or {}
		while #toasts >= TOAST_MAX do removeToast(toasts[1]) end

		local card = Instance.new("TextButton")
		card.Name, card.Text, card.AutoButtonColor = "FrostModToast", "", false
		card.AnchorPoint = Vector2.new(1, 0)
		card.Size = UDim2.fromOffset(TOAST_W, TOAST_H)
		card.BackgroundColor3 = T.Background or Color3.fromRGB(24, 28, 36)
		card.BorderSizePixel, card.ZIndex, card.ClipsDescendants = 0, 40, true
		local round = Instance.new("UICorner")
		round.CornerRadius = UDim.new(0, 10)
		round.Parent = card
		local stroke = Instance.new("UIStroke")
		stroke.Color, stroke.Transparency = T.Stroke or Color3.fromRGB(56, 65, 80), 0.3
		stroke.Parent = card

		local function label(str, y, height, font, size, color, wrapped)
			local l = Instance.new("TextLabel")
			l.BackgroundTransparency, l.Text, l.Font, l.TextSize, l.TextColor3 = 1, str, font, size, color
			l.TextXAlignment, l.TextYAlignment = Enum.TextXAlignment.Left, Enum.TextYAlignment.Top
			l.TextWrapped, l.TextTruncate = wrapped == true, Enum.TextTruncate.AtEnd
			l.Position, l.Size, l.ZIndex = UDim2.fromOffset(12, y), UDim2.new(1, -24, 0, height), 41
			l.Parent = card
		end
		label(tostring(title or "Frost Client"), 10, 16, T.FontBold or Enum.Font.GothamMedium, 12, T.Text or Color3.new(1, 1, 1))
		label(tostring(message or ""), 32, 30, T.Font or Enum.Font.Gotham, 12, T.Text or Color3.new(1, 1, 1), true)

		table.insert(toasts, card)
		local y = TOAST_TOP + (#toasts - 1) * (TOAST_H + TOAST_GAP)
		card.Position = UDim2.new(1, TOAST_W + 20, 0, y)
		card.Parent = gui
		TweenService:Create(card, TweenInfo.new(0.4, Enum.EasingStyle.Back), { Position = UDim2.new(1, -TOAST_SIDE, 0, y) }):Play()
		card.MouseButton1Click:Connect(function() removeToast(card) end)
		task.delay(tonumber(seconds) or 8, function()
			if card.Parent then removeToast(card) end
		end)
		return true
	end

	---------------------------------------------------------------- notify with fallback
	local function send(title, message, seconds)
		local shown = false
		if type(ctx.Notify) == "function" then
			local ok, err = pcall(ctx.Notify, title, message, seconds)
			shown = ok
			if not ok and not warnedNotify then
				warnedNotify = true
				warn("[Frost mod detection] notification failed, using the built-in toast instead: " .. tostring(err))
			end
		end
		if not shown then
			local ok, drawn = pcall(toast, title, message, seconds)
			if not (ok and drawn) then
				warn("[Frost mod detection] no way to show the notification (the alert is in the console line above)")
			end
		end
	end

	---------------------------------------------------------------- detection
	local function announce(plr)
		local data = info[plr.UserId]
		if not (running and enabled and data) or alerted[plr.UserId] or data.rank < MIN_RANK then return end
		alerted[plr.UserId] = true
		local line = ("%s (@%s) - %s, rank %d"):format(plr.DisplayName, plr.Name, data.role, data.rank)
		print("[Frost mod detection] " .. line)
		send("Mod in your server", line, NOTIFY_SECONDS)
	end

	local function check(plr)
		if plr == player or not (running and enabled) then return end
		local uid = plr.UserId
		if info[uid] then return announce(plr) end
		if looking[uid] then return end
		looking[uid] = true
		task.spawn(function()
			local okRank, rank = pcall(plr.GetRankInGroup, plr, GROUP_ID) -- yields; 0 = not in the group
			local okRole, role = pcall(plr.GetRoleInGroup, plr, GROUP_ID)
			looking[uid] = nil
			if not running or not plr.Parent then return end
			if not okRank or type(rank) ~= "number" then
				warn("[Frost mod detection] could not read the group rank of " .. plr.Name .. ": " .. tostring(rank))
				return
			end
			info[uid] = { rank = rank, role = okRole and type(role) == "string" and role or "Member" }
			announce(plr)
		end)
	end

	conns[#conns + 1] = Players.PlayerAdded:Connect(check)
	conns[#conns + 1] = Players.PlayerRemoving:Connect(function(plr)
		info[plr.UserId], alerted[plr.UserId], looking[plr.UserId] = nil, nil, nil -- a rejoin is announced again
	end)
	if enabled then
		for _, plr in ipairs(Players:GetPlayers()) do check(plr) end
	end

	local api = {}

	function api:SetEnabled(on)
		if not running then return end
		on = on == true
		if on == enabled then return end
		enabled = on
		if on then -- turning it on again warns about everyone who is in the server right now
			table.clear(alerted)
			for _, plr in ipairs(Players:GetPlayers()) do check(plr) end
		end
	end

	function api:Unload()
		if not running then return end
		running = false
		for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
		table.clear(conns)
		table.clear(info)
		table.clear(alerted)
		table.clear(looking)
		for _, card in ipairs(toasts) do card:Destroy() end
		table.clear(toasts)
	end

	return api
end
