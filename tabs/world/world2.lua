-- tabs/world/world2.lua : weather, skybox, clouds, water, map look and sound
local ui, page = ...
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local rgb = Color3.fromRGB

-- Each frame the active features say what they want. Anything no longer wanted goes back to its old value.
local features, saved, made = {}, {}, {}
local want, used, loop

local function write(inst, prop, value)
	if not inst then return end
	want[inst] = want[inst] or {}
	want[inst][prop] = value
end
local function own(class, parent) -- an object this file creates, removed when unused
	used[class] = true
	local obj = made[class]
	if not obj or obj.Parent ~= parent then
		if obj then obj:Destroy() end
		obj = Instance.new(class)
		obj.Name = "FrostFx"
		obj.Parent = parent
		made[class] = obj
	end
	return obj
end
local function target(class, parent) -- the game's own object if it has one, otherwise ours
	for _, child in ipairs(parent:GetChildren()) do
		if child.ClassName == class and child.Name ~= "FrostFx" then return child end
	end
	return own(class, parent)
end

local function step(dt)
	want, used = {}, {}
	for _, f in ipairs(features) do
		if f.on then f.run(dt) end
	end
	for inst, props in pairs(saved) do
		for prop, old in pairs(props) do
			if not (want[inst] and want[inst][prop] ~= nil) then
				pcall(function() inst[prop] = old end)
				props[prop] = nil
			end
		end
	end
	for inst, props in pairs(want) do
		saved[inst] = saved[inst] or {}
		for prop, value in pairs(props) do
			pcall(function()
				if saved[inst][prop] == nil then saved[inst][prop] = inst[prop] end
				if inst[prop] ~= value then inst[prop] = value end
			end)
		end
	end
	for class, obj in pairs(made) do
		if not used[class] then
			saved[obj] = nil
			obj:Destroy()
			made[class] = nil
		end
	end
end

local function toggle(p, name, run)
	local f = { on = false, run = run }
	table.insert(features, f)
	ui.checkbox(p, name, false, function(on)
		f.on = on
		local any = false
		for _, other in ipairs(features) do any = any or other.on end
		if any and not loop then
			loop = RunService.RenderStepped:Connect(step)
		elseif not any and loop then
			loop:Disconnect()
			loop = nil
		end
		step(0)
	end)
end

local v = {} -- current slider / color / dropdown values
local function slider(p, key, name, min, max, default)
	v[key] = default
	ui.slider(p, name, min, max, default, function(x) v[key] = x end)
end
local function color(p, key, name, default)
	v[key] = default
	ui.colorPicker(p, name, default, function(x) v[key] = x end)
end
local function choice(p, key, name, options, default)
	v[key] = default
	ui.dropdown(p, name, options, default, function(x) v[key] = x end)
end

local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local p = ui.panel(page, 2, "Environment")
local terrain = workspace.Terrain

local WEATHER = { -- texture, size, speed, lifetime, rate multiplier, color, stretch
	Snow = { "sparkles_main", 0.35, 9, 7, 1, rgb(255, 255, 255), 0 },
	Rain = { "sparkles_main", 0.6, 70, 1.4, 4, rgb(175, 200, 235), 2.5 },
	Ash = { "smoke_main", 0.25, 5, 10, 0.6, rgb(90, 90, 95), 0 },
	Fireflies = { "sparkles_main", 0.3, 2, 12, 0.2, rgb(215, 255, 120), 0 },
	Embers = { "fire_main", 0.3, 4, 10, 0.5, rgb(255, 150, 60), 0 },
}
toggle(p, "Weather", function()
	local camera = workspace.CurrentCamera
	local part = own("Part", camera)
	part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch = true, false, false, false
	part.Transparency, part.Size = 1, Vector3.new(100, 1, 100)
	part.CFrame = CFrame.new(camera.CFrame.Position + Vector3.new(0, 35, 0))
	local e = part:FindFirstChildOfClass("ParticleEmitter") or Instance.new("ParticleEmitter", part)
	local w = WEATHER[v.weather]
	e.Texture = "rbxasset://textures/particles/" .. w[1] .. ".dds"
	e.Size = NumberSequence.new(w[2])
	e.Speed = NumberRange.new(w[3] * 0.8, w[3] * 1.2)
	e.Lifetime = NumberRange.new(w[4])
	e.Rate = v.amount * w[5]
	e.Color = ColorSequence.new(w[6])
	e.Squash = NumberSequence.new(w[7])
	e.Orientation = w[7] > 0 and Enum.ParticleOrientation.VelocityParallel or Enum.ParticleOrientation.FacingCamera
	e.EmissionDirection = Enum.NormalId.Bottom
	e.LightEmission = 0.6
	e.Acceleration = Vector3.new(v.wind, 0, 0)
end)
choice(p, "weather", "Weather Type", { "Snow", "Rain", "Ash", "Fireflies", "Embers" }, "Snow")
slider(p, "amount", "Amount", 10, 500, 150)
slider(p, "wind", "Wind", -30, 30, 0)

v.skyId = ""
toggle(p, "Custom Sky", function()
	local sky = target("Sky", Lighting)
	write(sky, "StarCount", v.stars)
	write(sky, "SunAngularSize", v.sun)
	write(sky, "MoonAngularSize", v.moon)
	write(sky, "CelestialBodiesShown", not v.hideBodies)
	if v.skyId ~= "" then
		for _, face in ipairs({ "Bk", "Dn", "Ft", "Lf", "Rt", "Up" }) do
			write(sky, "Skybox" .. face, "rbxassetid://" .. v.skyId)
		end
	end
end)
slider(p, "stars", "Stars", 0, 5000, 3000)
slider(p, "sun", "Sun Size", 0, 60, 21)
slider(p, "moon", "Moon Size", 0, 60, 11)
ui.checkbox(p, "Hide Sun and Moon", false, function(on) v.hideBodies = on end)
ui.textbox(p, "Sky image ID, then Enter", function(text) v.skyId = text:match("%d+") or "" end)

toggle(p, "Clouds", function()
	local c = target("Clouds", terrain)
	write(c, "Enabled", true)
	write(c, "Cover", v.cover / 100)
	write(c, "Density", v.thick / 100)
	write(c, "Color", v.cloudColor)
end)
slider(p, "cover", "Cloud Cover", 0, 100, 60)
slider(p, "thick", "Cloud Density", 0, 100, 30)
color(p, "cloudColor", "Cloud Color", rgb(222, 228, 235))

toggle(p, "Custom Water", function()
	write(terrain, "WaterColor", v.water)
	write(terrain, "WaterWaveSize", v.waveSize / 100)
	write(terrain, "WaterWaveSpeed", v.waveSpeed)
	write(terrain, "WaterTransparency", v.clear / 100)
	write(terrain, "WaterReflectance", v.reflect / 100)
end)
color(p, "water", "Water Color", rgb(120, 160, 220))
slider(p, "waveSize", "Wave Size", 0, 100, 15)
slider(p, "waveSpeed", "Wave Speed", 0, 100, 10)
slider(p, "clear", "Water Clarity", 0, 100, 30)
slider(p, "reflect", "Reflection", 0, 100, 100)

-- Sweeps change many objects once, remember the old values, and undo them when switched off
local function sweep(name, roots, change)
	local old, links = {}, {}
	local function set(obj, prop, value)
		old[obj] = old[obj] or {}
		if old[obj][prop] == nil then old[obj][prop] = obj[prop] end
		obj[prop] = value
	end
	local function visit(obj)
		if obj.Name:match("^Frost") or (obj.Parent and obj.Parent.Name == "FrostFx") then return end
		local model = obj:FindFirstAncestorOfClass("Model")
		if model and model:FindFirstChildOfClass("Humanoid") then return end -- leave players and NPCs alone
		pcall(change, obj, set)
	end
	ui.checkbox(p, name, false, function(on)
		if on then
			for _, root in ipairs(roots) do
				for _, obj in ipairs(root:GetDescendants()) do visit(obj) end
				table.insert(links, root.DescendantAdded:Connect(visit))
			end
		else
			for _, link in ipairs(links) do link:Disconnect() end
			for obj, props in pairs(old) do
				for prop, value in pairs(props) do pcall(function() obj[prop] = value end) end
			end
			table.clear(links)
			table.clear(old)
		end
	end)
end

choice(p, "material", "Map Material (pick first)", { "SmoothPlastic", "Neon", "Ice", "Glass", "ForceField", "Wood" },
	"SmoothPlastic")
sweep("Override Material", { workspace }, function(obj, set)
	if obj:IsA("BasePart") and not obj:IsA("Terrain") then set(obj, "Material", Enum.Material[v.material]) end
end)
color(p, "mapColor", "Map Color (pick first)", rgb(132, 177, 168))
sweep("Override Map Color", { workspace }, function(obj, set)
	if obj:IsA("BasePart") and not obj:IsA("Terrain") then set(obj, "Color", v.mapColor) end
end)
sweep("Hide Textures", { workspace }, function(obj, set)
	if obj:IsA("Texture") then set(obj, "Transparency", 1) end
end)
sweep("Hide Particles", { workspace }, function(obj, set)
	if obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Smoke") or obj:IsA("Fire")
		or obj:IsA("Sparkles") then
		set(obj, "Enabled", false)
	end
end)
sweep("Disable Game Effects", { Lighting, workspace }, function(obj, set)
	if obj:IsA("PostEffect") and obj.Name ~= "FrostFx" then set(obj, "Enabled", false) end
end)
sweep("Mute Game Sounds", { workspace, SoundService }, function(obj, set)
	if obj:IsA("Sound") then set(obj, "Volume", 0) end
end)
