--[[
	Frost Client - ui/main/mainfunctions/moddetection.lua
	Looks at everyone in the server and sends a notification for each player who holds a high rank in the Z ZHD STARS
	group (https://www.roblox.com/communities/1099600954). Menu: Settings > Mod Detection (on by default).

	local factory = loadstring(game:HttpGet(URL), "=moddetection")()
	local mods = factory({ Theme = Theme, Gui = gui, Enabled = true, Notify = function(title, message, seconds) end })
	mods:SetEnabled(true / false)   mods:Unload()

	MIN_RANK is the lowest group rank that counts as "high". Roles of this group were not checked when this was
	written: the notification shows each player's role name and rank number, so set MIN_RANK to the rank of the
	lowest role you want to be warned about.
]]

local Players = game:GetService("Players")

local GROUP_ID = 1099600954
local MIN_RANK = 100 -- group ranks run 1-255; players below this are ignored
local NOTIFY_SECONDS = 10

return function(ctx)
	ctx = type(ctx) == "table" and ctx or {}
	local notify = type(ctx.Notify) == "function" and ctx.Notify or function() end
	local player = Players.LocalPlayer
	local enabled, running = ctx.Enabled ~= false, true
	local conns = {}
	local info = {} -- [UserId] = { rank, role } once looked up (cleared when the player leaves)
	local alerted = {} -- [UserId] = true once their notification has been sent

	local function announce(plr)
		local data = info[plr.UserId]
		if not (running and enabled and data) or alerted[plr.UserId] or data.rank < MIN_RANK then return end
		alerted[plr.UserId] = true
		local line = ("%s (@%s) - %s, rank %d"):format(plr.DisplayName, plr.Name, data.role, data.rank)
		print("[Frost mod detection] " .. line)
		local ok, err = pcall(notify, "Mod in your server", line, NOTIFY_SECONDS)
		if not ok then warn("[Frost mod detection] notification failed: " .. tostring(err)) end
	end

	local looking = {} -- [UserId] = true while a lookup is running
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
	end

	return api
end
