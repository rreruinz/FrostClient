-- Script in ServerScriptService. Keeps each player's configs between visits.
-- Studio: Game Settings > Security > Enable Studio Access to API Services (published game).
local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local MAX_CONFIGS, MAX_BYTES = 20, 20000

local remote = Instance.new("RemoteFunction")
remote.Name = "FrostConfigs"
remote.Parent = ReplicatedStorage

local cache = {}

local function load(player)
	if cache[player] then return cache[player] end
	local ok, data = pcall(function()
		return DataStoreService:GetDataStore("FrostConfigs"):GetAsync(tostring(player.UserId))
	end)
	if not ok then return nil end -- don't overwrite saves we failed to read
	cache[player] = cache[player] or data or {}
	return cache[player]
end

remote.OnServerInvoke = function(player, action, name, data)
	local configs = load(player)
	if not configs then return false end
	if action == "list" then return configs end
	if action ~= "set" or type(name) ~= "string" or #name == 0 or #name > 30 or not utf8.len(name) then return false end

	if data ~= nil then -- nil deletes
		local ok, json = pcall(HttpService.JSONEncode, HttpService, data)
		if type(data) ~= "table" or not ok or #json > MAX_BYTES then return false end
		local count = 0
		for _ in pairs(configs) do count += 1 end
		if configs[name] == nil and count >= MAX_CONFIGS then return false end
	end
	configs[name] = data

	return (pcall(function()
		DataStoreService:GetDataStore("FrostConfigs"):SetAsync(tostring(player.UserId), configs)
	end))
end

game:GetService("Players").PlayerRemoving:Connect(function(player)
	cache[player] = nil
end)
