-- tabs/world/world1.lua : time, lighting, fog, atmosphere and screen effects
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

local p = ui.panel(page, 1, "Sky & Lighting")
local stash = Instance.new("Folder") -- holds the game's Atmosphere while custom fog is on

toggle(p, "Custom Time", function() write(Lighting, "ClockTime", v.time) end)
slider(p, "time", "Time of Day", 0, 24, 14)
local clock = 14
toggle(p, "Day Cycle", function(dt)
	clock = (clock + dt * v.cycle / 10) % 24
	write(Lighting, "ClockTime", clock)
end)
slider(p, "cycle", "Cycle Speed", 1, 100, 10)

local MOODS = { -- time, ambient, tint, saturation
	Sunset = { 17.6, rgb(150, 100, 80), rgb(255, 214, 180), 0.15 },
	Midnight = { 0, rgb(50, 60, 100), rgb(180, 195, 255), -0.1 },
	Vaporwave = { 18.2, rgb(160, 90, 190), rgb(255, 190, 245), 0.35 },
	Noir = { 14, rgb(100, 100, 100), rgb(235, 235, 235), -1 },
	Winter = { 11, rgb(140, 160, 185), rgb(215, 232, 255), -0.25 },
	Toxic = { 15, rgb(90, 150, 80), rgb(200, 255, 190), 0.2 },
}
toggle(p, "Mood Preset", function()
	local m = MOODS[v.mood]
	write(Lighting, "ClockTime", m[1])
	write(Lighting, "Ambient", m[2])
	write(Lighting, "OutdoorAmbient", m[2])
	local fx = own("ColorCorrectionEffect", Lighting)
	write(fx, "TintColor", m[3])
	write(fx, "Saturation", m[4])
end)
choice(p, "mood", "Mood", { "Sunset", "Midnight", "Vaporwave", "Noir", "Winter", "Toxic" }, "Sunset")

toggle(p, "Custom Brightness", function()
	write(Lighting, "Brightness", v.bright / 10)
	write(Lighting, "ExposureCompensation", v.exposure / 10)
end)
slider(p, "bright", "Brightness", 0, 100, 20)
slider(p, "exposure", "Exposure", -30, 30, 0)

toggle(p, "Custom Ambient", function()
	write(Lighting, "Ambient", v.ambient)
	write(Lighting, "OutdoorAmbient", v.outdoor)
end)
color(p, "ambient", "Indoor Color", rgb(132, 177, 168))
color(p, "outdoor", "Outdoor Color", rgb(120, 160, 220))

toggle(p, "Rainbow Ambient", function()
	local c = Color3.fromHSV(os.clock() * v.rainbow / 100 % 1, 0.6, 1)
	write(Lighting, "Ambient", c)
	write(Lighting, "OutdoorAmbient", c)
end)
slider(p, "rainbow", "Rainbow Speed", 1, 50, 10)

toggle(p, "Color Shift", function()
	write(Lighting, "ColorShift_Top", v.shift)
	write(Lighting, "ColorShift_Bottom", v.shift)
end)
color(p, "shift", "Shift Color", rgb(176, 152, 214))

toggle(p, "Sun Angle", function() write(Lighting, "GeographicLatitude", v.latitude) end)
slider(p, "latitude", "Latitude", -90, 90, 40)

toggle(p, "Custom Fog", function()
	for _, holder in ipairs({ Lighting, stash }) do
		for _, a in ipairs(holder:GetChildren()) do
			if a:IsA("Atmosphere") and a.Name ~= "FrostFx" then write(a, "Parent", stash) end
		end
	end
	write(Lighting, "FogColor", v.fogColor)
	write(Lighting, "FogStart", v.fogStart)
	write(Lighting, "FogEnd", math.max(v.fogEnd, v.fogStart + 1))
end)
color(p, "fogColor", "Fog Color", rgb(222, 228, 235))
slider(p, "fogStart", "Fog Start", 0, 1000, 0)
slider(p, "fogEnd", "Fog End", 50, 5000, 600)

toggle(p, "Atmosphere", function()
	local a = target("Atmosphere", Lighting)
	write(a, "Density", v.density / 100)
	write(a, "Haze", v.haze / 10)
	write(a, "Glare", v.glare / 10)
	write(a, "Color", v.airColor)
end)
slider(p, "density", "Density", 0, 100, 35)
slider(p, "haze", "Haze", 0, 100, 10)
slider(p, "glare", "Glare", 0, 100, 0)
color(p, "airColor", "Air Color", rgb(154, 203, 207))

toggle(p, "Color Correction", function()
	local fx = own("ColorCorrectionEffect", Lighting)
	write(fx, "Saturation", v.sat / 100)
	write(fx, "Contrast", v.contrast / 100)
	write(fx, "TintColor", v.tint)
end)
slider(p, "sat", "Saturation", -100, 200, 20)
slider(p, "contrast", "Contrast", -100, 100, 10)
color(p, "tint", "Screen Tint", rgb(222, 228, 235))

toggle(p, "Bloom", function()
	local fx = own("BloomEffect", Lighting)
	write(fx, "Intensity", v.bloom / 50)
	write(fx, "Size", v.bloomSize)
end)
slider(p, "bloom", "Bloom Strength", 0, 100, 40)
slider(p, "bloomSize", "Bloom Size", 0, 56, 24)

toggle(p, "Sun Rays", function()
	write(own("SunRaysEffect", Lighting), "Intensity", v.rays / 100)
end)
slider(p, "rays", "Ray Strength", 0, 100, 20)

toggle(p, "Depth of Field", function()
	local fx = own("DepthOfFieldEffect", Lighting)
	write(fx, "FocusDistance", v.focus)
	write(fx, "FarIntensity", v.farBlur / 100)
end)
slider(p, "focus", "Focus Distance", 0, 200, 30)
slider(p, "farBlur", "Far Blur", 0, 100, 40)

-- these two come last so they win over everything above
toggle(p, "Fullbright", function()
	write(Lighting, "Brightness", 2)
	write(Lighting, "Ambient", rgb(200, 200, 200))
	write(Lighting, "OutdoorAmbient", rgb(200, 200, 200))
	write(Lighting, "GlobalShadows", false)
end)
toggle(p, "No Shadows", function() write(Lighting, "GlobalShadows", false) end)
