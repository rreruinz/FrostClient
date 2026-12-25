--[[
	Frost Client - tabs/combat/combat2.lua  (right panel of the Combat tab)
	Triggerbot (with Kill Chain) and Silent Aim in ONE panel, built like combat1.lua: rows with a gear that opens a
	pop-out holding that feature's options. The engines only run while the menu is HIDDEN.

	Loaded by the menu as: chunk(ui, page, panel) -> returns function(ui, page, panel)
	Dropped relative to the standalone trigger.lua / silent.lua:
	  - mouse side-button keybinds (Frost's key capture only accepts keyboard keys and MouseButton1-3)
	  - the hub config hooks (Frost saves every ui.* control by itself)
	  - the Mouse-click guard for MouseButton1 binds (Frost cannot bind MouseButton1)
	Silent Aim only redirects workspace:Raycast calls. A game that aims through Mouse.Hit or sends the cursor
	position to the server is NOT affected (not verified in any game).
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")

local player = Players.LocalPlayer

local PRED_SEC = 0.015 -- seconds of target movement per step of the 1..20 prediction slider
local ROLL_HOLD = 0.05 -- the hit-chance roll is reused this long so one shot's reads agree

-- BEGIN PURE
-- Kill Chain (zee hood only). Names include the brackets. range = studs the gun is good for, rank = preference
local KILL_GUNS = {
	{ name = "[Double-Barrel SG]", range = 85, rank = 1 },
	{ name = "[TacticalShotgun]", range = 65, rank = 2 },
	{ name = "[Revolver]", range = 250, rank = 3 },
}
local KILL_TRY_EVERY = 0.3 -- seconds between switch attempts
local COMBO_RANGE = 55 -- studs: inside this the guns are chained as COMBO says
local COMBO = { 3, 3, 2 } -- indexes into KILL_GUNS: Revolver, Revolver, TacticalShotgun, repeat
local COMBO_RESET = 3 -- seconds without a target in range: the pattern restarts

-- ammoOf[i] = ammo of KILL_GUNS[i] (nil = not owned), dist = studs to target (nil = unknown), skip = empty gun in hand
local function pickGun(ammoOf, dist, skip)
	local best, bestScore = nil, nil
	for i = 1, #KILL_GUNS do
		local g, ammo = KILL_GUNS[i], ammoOf[i]
		if i ~= skip and ammo ~= nil and ammo > 0 then
			local score
			if dist == nil or dist <= g.range then
				score = 1000 - g.rank
			else
				score = g.range
			end
			if bestScore == nil or score > bestScore then
				best, bestScore = i, score
			end
		end
	end
	return best
end

-- ray against one axis of a box (slab method)
local function slab(o, d, h, tmin, tmax)
	if math.abs(d) < 1e-9 then
		return not (o < -h or o > h), tmin, tmax
	end
	local t1, t2 = (-h - o) / d, (h - o) / d
	if t1 > t2 then
		t1, t2 = t2, t1
	end
	tmin = math.max(tmin, t1)
	tmax = math.min(tmax, t2)
	return tmin <= tmax, tmin, tmax
end
-- END PURE

local function rayBox(origin, dir, cf, half)
	local lo, ld = cf:PointToObjectSpace(origin), cf:VectorToObjectSpace(dir)
	local ok, t0, t1 = slab(lo.X, ld.X, half.X, 0, math.huge)
	if not ok then
		return nil
	end
	ok, t0, t1 = slab(lo.Y, ld.Y, half.Y, t0, t1)
	if not ok then
		return nil
	end
	ok, t0, t1 = slab(lo.Z, ld.Z, half.Z, t0, t1)
	if not ok then
		return nil
	end
	return t0
end

local PART_NAMES = { -- R15 and R6 names; first one found on the character wins
	["Head"] = { "Head" },
	["Torso"] = { "UpperTorso", "Torso", "HumanoidRootPart" },
	["Right Arm"] = { "RightUpperArm", "Right Arm", "RightLowerArm", "RightHand" },
	["Left Arm"] = { "LeftUpperArm", "Left Arm", "LeftLowerArm", "LeftHand" },
	["Right Leg"] = { "RightUpperLeg", "Right Leg", "RightLowerLeg", "RightFoot" },
	["Left Leg"] = { "LeftUpperLeg", "Left Leg", "LeftLowerLeg", "LeftFoot" },
}
local BODY_KEYS = { "Head", "Torso", "Right Arm", "Left Arm", "Right Leg", "Left Leg" }

local function optional(name)
	local ok, fn = pcall(function() return getfenv()[name] end)
	if ok and type(fn) == "function" then return fn end
	local ok2, fn2 = pcall(function() return getgenv()[name] end)
	if ok2 and type(fn2) == "function" then return fn2 end
	return nil
end

local function tw(obj, props, time, style)
	TweenService:Create(obj, TweenInfo.new(time or 0.16, style or Enum.EasingStyle.Quad), props):Play()
end

local function mk(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	if o:IsA("GuiObject") and props.BorderSizePixel == nil then o.BorderSizePixel = 0 end
	o.Parent = parent
	return o
end

-- Friendly players (set in the Player List) are never targeted. Read live on every call: the Player List may load
-- after this module and may replace the table, so do not cache it.
local function isFriendly(plr)
	local okE, genv = pcall(getgenv)
	local st = okE and type(genv) == "table" and genv.FROST_PLAYER_STATUS
	return type(st) == "table" and st[plr.UserId] == "Friendly"
end

return function(ui, page, panel)
	local running = true
	local conns = {}
	local mainFrame, menuGui

	local Tr = { -- triggerbot settings
		Enabled = false, HitPart = "Any", FireMethod = "Tool Activate", RequireTool = false,
		MinDist = 0, MaxDist = 1000, VisibleCheck = false, TeamCheck = false, ForceFieldCheck = false,
		HealthCheck = false, MinHealth = 20, KnockedCheck = false, DelayMs = 0, RandomDelay = false,
		RandMin = 10, RandMax = 60, ReleaseMs = 15, CooldownMs = 0, GraceMs = 50, HitboxPx = 6,
		LeadMs = 40, AutoLead = false, MaxLeadStuds = 10, Rings = 2, RingRays = 8, LosRays = 7,
		MaxCandidates = 6, CrosshairMode = "Auto", KillChain = false,
	}
	local Si = { -- silent aim settings
		Enabled = false, AimPart = "Head", TargetBy = "Closest to Cursor", CrosshairMode = "Auto",
		RequireTool = false, Sticky = false, MinDist = 0, MaxDist = 1000, FovPx = 150, ShowFov = false,
		FovColor = Color3.fromRGB(255, 255, 255), FovTransparency = 50,
		FovFillColor = Color3.fromRGB(255, 255, 255), FovFill = 0,
		PredXOn = false, PredX = 10, PredYOn = false, PredY = 10, MaxLeadStuds = 40,
		VisibleCheck = false, TeamCheck = false, ForceFieldCheck = false, HealthCheck = false, MinHealth = 20,
		KnockedCheck = false, HitChance = 100,
	}

	-- the menu counts as hidden once its window is not visible
	local function uiHidden() return not (mainFrame and mainFrame.Visible) end

	-- replace any earlier copy of this module
	local okEnv, env = pcall(getgenv)
	if not okEnv or type(env) ~= "table" then env = nil end
	if env and type(env.FROST_COMBAT2_UNLOAD) == "function" then pcall(env.FROST_COMBAT2_UNLOAD) end

	-- keybind state: the menu checkbox owns the key; mode is read from its chip label ("T  Toggle")
	local trigHeld, siHeld = false, false
	local trigChip, siChip = nil, nil
	local function modeOf(chip)
		if chip and chip.Parent then
			local m = chip.Text:match("(%a+)$")
			if m == "Hold" or m == "Toggle" or m == "Always" then return m end
		end
		return "Toggle"
	end

	local trigBind, siBind, trigKeyOn, siKeyOn = nil, nil, false, false
	-- The menu's checkbox owns the bind table; it is found through the upvalues of ui.checkbox (same as rage2.lua).
	-- Toggle then flips a separate key flag (the checkmark stays put) and the Keybinds panel lists only working modules.
	local function findBind(onHoldFn)
		if type(debug.getupvalues) ~= "function" then return nil end
		local okUp, upvalues = pcall(debug.getupvalues, ui.checkbox)
		if not okUp or type(upvalues) ~= "table" then return nil end
		for _, value in pairs(upvalues) do
			if type(value) == "table" then
				local last = value[#value]
				if type(last) == "table" and last.onHold == onHoldFn then return last end
			end
		end
		return nil
	end
	local function takeOver(onHoldFn, name, getOn, getKey, setKey)
		local b = findBind(onHoldFn)
		if not b then
			warn("[Frost] could not reach the menu's bind table for " .. name .. ": set its key mode to Hold or Always")
			return nil
		end
		b.flip = function()
			if getOn() then setKey(not getKey()) end
		end
		b.enabled = function() -- also what the Keybinds panel reads
			if b.mode == "Toggle" then return getOn() and getKey() end
			if b.mode == "Hold" then return getOn() end -- lets the menu register the held key; the panel also needs held
			return false
		end
		local menuSetMode = b.setMode
		b.setMode = function(m)
			setKey(false)
			if menuSetMode then menuSetMode(m) end
		end
		return b
	end
	-- Hold: while the key is down. Toggle: while the key flag is on (checkmark must be on). Always: while checked.
	local function gate(bind, chip, held, keyOn)
		local m = bind and bind.mode or modeOf(chip)
		if m == "Hold" then return held end
		if bind and m == "Toggle" then return keyOn end
		return true
	end

	---------------------------------------------------------------- shared helpers
	local infoCache = {}
	local function getInfo(plr)
		local char = plr.Character
		if not char then return nil end
		local c = infoCache[plr]
		if c and c.char == char and c.hum.Parent == char and c.root.Parent == char then return c end
		local hum, root = char:FindFirstChildOfClass("Humanoid"), char:FindFirstChild("HumanoidRootPart")
		if not hum or not root then return nil end
		c = { plr = plr, char = char, hum = hum, root = root }
		infoCache[plr] = c
		return c
	end
	conns[#conns + 1] = Players.PlayerRemoving:Connect(function(plr) infoCache[plr] = nil end)

	local function isKnocked(char)
		local be = char:FindFirstChild("BodyEffects")
		if be == nil then
			local folder = workspace:FindFirstChild("Players")
			local model = folder and folder:FindFirstChild(char.Name)
			be = model and model:FindFirstChild("BodyEffects")
		end
		local ko = be and be:FindFirstChild("K.O")
		return (ko and ko:IsA("BoolValue") and ko.Value) or false
	end

	-- one classifier per feature (each reads its own settings). "ok" = usable, "block" = must not be targeted,
	-- "skip" = look through it. Returns classify and a function that clears its per-frame cache.
	local function newClassifier(S)
		local cache = {}
		local function classify(plr, char, hum)
			local c = cache[char]
			if c ~= nil then return c end
			local result = "ok"
			if hum.Health <= 0 or (S.KnockedCheck and isKnocked(char)) then
				result = "skip"
			elseif isFriendly(plr) then
				result = "block"
			elseif S.TeamCheck and plr.Team ~= nil and plr.Team == player.Team then
				result = "block"
			elseif S.ForceFieldCheck and char:FindFirstChildOfClass("ForceField") then
				result = "block"
			elseif S.HealthCheck then
				local maxHp = hum.MaxHealth
				if maxHp <= 0 then maxHp = 100 end
				if hum.Health / maxHp * 100 < S.MinHealth then result = "block" end
			end
			cache[char] = result
			return result
		end
		return classify, function() table.clear(cache) end
	end

	local function refPoint(S, cam)
		local m = S.CrosshairMode
		if m == "Center" or (m == "Auto" and UIS.MouseBehavior == Enum.MouseBehavior.LockCenter) then
			local vs = cam.ViewportSize
			return Vector2.new(vs.X / 2, vs.Y / 2)
		end
		return UIS:GetMouseLocation()
	end

	local function originPos(cam)
		local char = player.Character
		local rootPart = char and char:FindFirstChild("HumanoidRootPart")
		return rootPart and rootPart.Position or cam.CFrame.Position
	end

	local function holdingTool()
		local char = player.Character
		return char and char:FindFirstChildOfClass("Tool") or nil
	end

	-- A plain (non-namecall) call: our own __namecall hook never sees it, so our own checks always get the real ray.
	local function castRay(origin, dir, params)
		local ok, res = pcall(workspace.Raycast, workspace, origin, dir, params)
		if ok then return res end
		return nil
	end

	---------------------------------------------------------------- TRIGGERBOT engine
	local trigClassify, trigClsClear = newClassifier(Tr)
	local trigArmed, firing = false, false
	local firingTool, firingMethod, mouseVia = nil, "Tool", "exec"
	local waitStart, fireStart = nil, 0
	local lastShot, lastHit, curDelay = -1000, -1000, 0
	local det = { hit = false, stage = nil, rays = 0, candidates = 0 }

	local mousePress, mouseRelease = optional("mouse1press"), optional("mouse1release")
	local vim = nil
	pcall(function() vim = game:GetService("VirtualInputManager") end)

	local function vimButton(down)
		if vim == nil then return false end
		local m = UIS:GetMouseLocation()
		return (pcall(function() vim:SendMouseButtonEvent(m.X, m.Y, 0, down, game, 0) end))
	end

	local function pressFire()
		if Tr.FireMethod == "Mouse Click" then
			if Tr.RequireTool and holdingTool() == nil then return false end
			firingTool = nil
			if mousePress ~= nil and mouseRelease ~= nil then
				mouseVia = "exec"
				if pcall(mousePress) then
					firingMethod = "Mouse"
					return true
				end
			end
			mouseVia = "vim"
			if vimButton(true) then
				firingMethod = "Mouse"
				return true
			end
			return false
		end
		local tool = holdingTool()
		if not tool then return false end
		firingMethod, firingTool = "Tool", tool
		tool:Activate()
		return true
	end

	local function releaseFire()
		if firingMethod == "Mouse" then
			if mouseVia == "exec" then
				if mouseRelease then pcall(mouseRelease) end
			else
				vimButton(false)
			end
			return
		end
		local tool = firingTool
		firingTool = nil
		if tool and tool.Parent then tool:Deactivate() end
	end

	local function stopFiring()
		if firing then
			firing = false
			releaseFire()
		end
		waitStart = nil
	end

	local function isHeadPart(inst)
		if inst.Name == "Head" then return true end
		if inst:FindFirstAncestorOfClass("Accessory") then
			local weld = inst:FindFirstChildWhichIsA("Weld")
			return weld ~= nil and weld.Part1 ~= nil and weld.Part1.Name == "Head"
		end
		return false
	end

	local function partAllowed(inst)
		if Tr.HitPart == "Head" then return isHeadPart(inst) end
		if Tr.HitPart == "Body" then return not isHeadPart(inst) end
		return true
	end

	local trigRayParams = RaycastParams.new()
	trigRayParams.FilterType = Enum.RaycastFilterType.Exclude
	trigRayParams.IgnoreWater = true
	local trigEx, rayCount = {}, 0

	-- casts a ray, looking through invisible parts and characters we skip
	local function trace(origin, dir)
		table.clear(trigEx)
		if player.Character then trigEx[1] = player.Character end
		for _ = 1, 14 do
			trigRayParams.FilterDescendantsInstances = trigEx
			rayCount += 1
			local res = castRay(origin, dir, trigRayParams)
			if res == nil then return nil end
			local inst = res.Instance
			local model = inst:FindFirstAncestorOfClass("Model")
			local hum = model and model:FindFirstChildOfClass("Humanoid")
			if hum then
				local plr = Players:GetPlayerFromCharacter(model)
				if plr ~= nil and plr ~= player and trigClassify(plr, model, hum) == "skip" then
					trigEx[#trigEx + 1] = model
				else
					return res, model, plr, hum
				end
			elseif not Tr.VisibleCheck or (inst.Transparency >= 0.95 and not inst.CanCollide) then
				trigEx[#trigEx + 1] = inst
			else
				return res, nil, nil, nil
			end
		end
		return nil
	end

	local function evalRay(origin, dir, myPos)
		local res, model, plr, hum = trace(origin, dir)
		if res == nil or plr == nil or trigClassify(plr, model, hum) ~= "ok" then return false end
		local root = model:FindFirstChild("HumanoidRootPart")
		local d = ((root and root.Position or res.Position) - myPos).Magnitude
		if d < Tr.MinDist or d > Tr.MaxDist then return false end
		return partAllowed(res.Instance)
	end

	-- true when nothing solid is between origin and point (other than the character itself)
	local function seen(origin, point, char)
		local d = point - origin
		local m = d.Magnitude
		if m < 0.1 then return true end
		local res = trace(origin, d.Unit * (m + 1.5))
		return res == nil or res.Instance:IsDescendantOf(char)
	end

	local pingMs, pingAt = 0, -10
	local function readPing(now)
		if now - pingAt < 0.5 then return end
		pingAt = now
		pcall(function()
			pingMs = game:GetService("Stats").Network.ServerStatsItem["Data Ping"]:GetValue()
		end)
	end

	local function leadSeconds()
		local ms = Tr.LeadMs
		if Tr.AutoLead then ms += pingMs * 0.5 end
		return ms / 1000
	end

	local function trigLeadVector(root, lead)
		local vel = root.AssemblyLinearVelocity
		if vel.Magnitude < 1 then return Vector3.zero end
		local a = vel * lead
		if a.Magnitude > Tr.MaxLeadStuds then a = a.Unit * Tr.MaxLeadStuds end
		return a
	end

	-- players near the crosshair on screen, closest first
	local candBuf = {}
	local function buildCandidates(cam, ref, myPos, lead)
		table.clear(candBuf)
		local vs = cam.ViewportSize
		local tanHalf = math.tan(math.rad(cam.FieldOfView) * 0.5)
		local camPos, look, tol = cam.CFrame.Position, cam.CFrame.LookVector, Tr.HitboxPx
		local all = Players:GetPlayers()
		for i = 1, #all do
			local plr = all[i]
			local info = plr ~= player and getInfo(plr)
			if info and trigClassify(plr, info.char, info.hum) == "ok" then
				local rp = info.root.Position
				local d = (rp - myPos).Magnitude
				local z = (rp - camPos):Dot(look)
				if d >= Tr.MinDist and d <= Tr.MaxDist and z > 0.5 then
					local v = cam:WorldToViewportPoint(rp)
					local studsPerPx = (2 * z * tanHalf) / vs.Y
					local ahead = trigLeadVector(info.root, lead)
					local bound = (5 + ahead.Magnitude) / studsPerPx + tol * 2 + 12
					local off = (Vector2.new(v.X, v.Y) - ref).Magnitude
					if off <= bound then
						candBuf[#candBuf + 1] = { info = info, off = off, pad = tol * studsPerPx, ahead = ahead }
					end
				end
			end
		end
		for i = 2, #candBuf do
			local item, j = candBuf[i], i - 1
			while j >= 1 and candBuf[j].off > item.off do
				candBuf[j + 1] = candBuf[j]
				j -= 1
			end
			candBuf[j + 1] = item
		end
	end

	local function boxConfirmed(origin, dir, part, t, cand)
		local hs, pcf = part.Size * 0.5, part.CFrame
		local lp = pcf:PointToObjectSpace(origin + dir * t - cand.ahead)
		local pts = {
			Vector3.new(math.clamp(lp.X, -hs.X, hs.X), math.clamp(lp.Y, -hs.Y, hs.Y), math.clamp(lp.Z, -hs.Z, hs.Z)),
			Vector3.zero,
			Vector3.new(hs.X * 0.7, 0, 0), Vector3.new(-hs.X * 0.7, 0, 0),
			Vector3.new(0, hs.Y * 0.7, 0), Vector3.new(0, -hs.Y * 0.7, 0),
			Vector3.new(0, 0, hs.Z * 0.7), Vector3.new(0, 0, -hs.Z * 0.7),
		}
		for i = 1, math.min(Tr.LosRays, #pts) do
			if seen(origin, pcf:PointToWorldSpace(pts[i]), cand.info.char) then return true end
		end
		return false
	end

	local function boxStage(ray, cands, count)
		local origin, dir, maxT = ray.Origin, ray.Direction, Tr.MaxDist + 100
		for i = 1, count do
			local cand = cands[i]
			local grow = Vector3.new(cand.pad, cand.pad, cand.pad)
			local kids = cand.info.char:GetChildren()
			for k = 1, #kids do
				local part = kids[k]
				if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart"
					and (Tr.HitPart == "Any" or ((Tr.HitPart == "Head") == (part.Name == "Head"))) then
					local t = rayBox(origin, dir, part.CFrame + cand.ahead, part.Size * 0.5 + grow)
					if t ~= nil and t <= maxT and boxConfirmed(origin, dir, part, t, cand) then return true end
				end
			end
		end
		return false
	end

	local function ringStage(cam, ref, myPos)
		local tol = Tr.HitboxPx
		if tol <= 0 or Tr.Rings <= 0 then return false end
		local range, rays = Tr.MaxDist + 100, Tr.RingRays
		for r = 1, Tr.Rings do
			local rad = tol * r / Tr.Rings
			local turn = (r % 2 == 0) and (math.pi / rays) or 0
			for a = 0, rays - 1 do
				local ang = (a / rays) * 2 * math.pi + turn
				local ray = cam:ViewportPointToRay(ref.X + math.cos(ang) * rad, ref.Y + math.sin(ang) * rad)
				if evalRay(ray.Origin, ray.Direction * range, myPos) then return true end
			end
		end
		return false
	end

	local function detect(now)
		local cam = workspace.CurrentCamera
		det.hit, det.stage, det.rays, det.candidates = false, nil, 0, 0
		if not cam then return end
		trigClsClear()
		rayCount = 0
		readPing(now)
		local ref, myPos = refPoint(Tr, cam), originPos(cam)
		buildCandidates(cam, ref, myPos, leadSeconds())
		det.candidates = #candBuf
		if #candBuf == 0 then return end
		local ray = cam:ViewportPointToRay(ref.X, ref.Y)
		if evalRay(ray.Origin, ray.Direction * (Tr.MaxDist + 100), myPos) then
			det.hit, det.stage = true, "center"
		elseif boxStage(ray, candBuf, math.min(#candBuf, Tr.MaxCandidates)) then
			det.hit, det.stage = true, "box"
		elseif ringStage(cam, ref, myPos) then
			det.hit, det.stage = true, "ring"
		end
		det.rays = rayCount
	end

	---------------------------------------------------------------- Kill Chain (zee hood only)
	local kcTool, kcAmmo, kcPending, kcTryAt = nil, nil, false, -10
	local kcStep, kcComboAt = 1, -10

	local function charOf()
		local c = player.Character
		if c then return c end
		local folder = workspace:FindFirstChild("Players")
		return folder and folder:FindFirstChild(player.Name) or nil
	end

	local function findGun(char, backpack, name) -- returns tool, equipped
		local t = char:FindFirstChild(name)
		if t and t:IsA("Tool") then return t, true end
		t = backpack and backpack:FindFirstChild(name)
		if t and t:IsA("Tool") then return t, false end
		return nil, false
	end

	local function targetDistance() -- studs to the player nearest the crosshair, nil = nobody
		local cam = workspace.CurrentCamera
		if not cam then return nil end
		local myPos = originPos(cam)
		buildCandidates(cam, refPoint(Tr, cam), myPos, leadSeconds())
		local c = candBuf[1]
		if c then return (c.info.root.Position - myPos).Magnitude end
		return nil
	end

	local function crosshairDistance() -- from the list detect() just built (no new scan)
		local cam = workspace.CurrentCamera
		local c = cam and det.candidates > 0 and candBuf[1]
		if c then return (c.info.root.Position - originPos(cam)).Magnitude end
		return nil
	end

	-- Close range: Revolver, Revolver, Tactical, repeat. Returns true while it is busy switching guns.
	local function comboStep(now, shot, curIdx, tools, ammoOf, hum)
		if not trigArmed then return false end
		local dist = crosshairDistance()
		if dist == nil or dist > COMBO_RANGE then
			if now - kcComboAt > COMBO_RESET then kcStep = 1 end
			return false
		end
		kcComboAt = now
		if shot and curIdx == COMBO[kcStep] then
			kcStep = kcStep % #COMBO + 1
		end
		local want
		for n = 0, #COMBO - 1 do
			local s = (kcStep - 1 + n) % #COMBO + 1
			local gi = COMBO[s]
			if tools[gi] and ammoOf[gi] and ammoOf[gi] > 0 then
				want, kcStep = gi, s
				break
			end
		end
		if want == nil or want == curIdx then return false end
		if now - kcTryAt >= KILL_TRY_EVERY then
			kcTryAt = now
			pcall(function() hum:EquipTool(tools[want]) end)
		end
		return true
	end

	local function killChainStep(now)
		if not Tr.KillChain then
			kcTool, kcAmmo, kcPending = nil, nil, false
			return
		end
		local char = charOf()
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then
			kcTool, kcAmmo, kcPending = nil, nil, false
			return
		end
		local backpack = player:FindFirstChild("Backpack")

		local tools, ammoOf, curIdx = {}, {}, nil
		for i = 1, #KILL_GUNS do
			local tool, equipped = findGun(char, backpack, KILL_GUNS[i].name)
			tools[i] = tool
			if tool then
				local a = tool:FindFirstChild("Ammo")
				if a and (a:IsA("IntValue") or a:IsA("NumberValue")) then ammoOf[i] = a.Value end
				if equipped then curIdx = i end
			end
		end

		-- holding something else (or nothing): Kill Chain only works with these three guns
		if curIdx == nil or ammoOf[curIdx] == nil then
			kcTool, kcAmmo, kcPending = nil, nil, false
			return
		end

		local tool, ammo = tools[curIdx], ammoOf[curIdx]
		if kcTool == tool and kcAmmo ~= nil and kcAmmo > 0 and ammo <= 0 then
			kcPending = true -- it just ran dry: it was being shot
		end
		local shot = kcTool == tool and kcAmmo ~= nil and ammo < kcAmmo
		kcTool, kcAmmo = tool, ammo
		if comboStep(now, shot, curIdx, tools, ammoOf, hum) then return end
		if ammo > 0 then
			kcPending = false
			return
		end

		local aboutToFire = trigArmed and (det.hit or firing)
		if not (kcPending or aboutToFire) or now - kcTryAt < KILL_TRY_EVERY then return end
		kcTryAt = now
		local pick = pickGun(ammoOf, targetDistance(), curIdx)
		if pick and tools[pick] then
			kcPending = false
			pcall(function() hum:EquipTool(tools[pick]) end)
		end
	end

	---------------------------------------------------------------- triggerbot timing
	local function rollDelay()
		if Tr.RandomDelay then
			local lo, hi = math.min(Tr.RandMin, Tr.RandMax), math.max(Tr.RandMin, Tr.RandMax)
			return lo + math.random() * (hi - lo)
		end
		return Tr.DelayMs
	end

	local function trigArm()
		local on = running and Tr.Enabled and uiHidden() and gate(trigBind, trigChip, trigHeld, trigKeyOn)
		if on ~= trigArmed then
			trigArmed = on
			if not on then
				stopFiring()
				det.hit, det.stage, det.candidates = false, nil, 0
			end
		end
		return trigArmed
	end

	local function tick(now)
		if not running or not trigArmed then return end
		local hit = det.hit
		if hit then lastHit = now end
		local near = hit or (now - lastHit) * 1000 <= Tr.GraceMs

		if firing then
			local held = (now - fireStart) * 1000
			local done = (Tr.ReleaseMs > 0 and held >= Tr.ReleaseMs) or (Tr.ReleaseMs <= 0 and not near)
			if firingMethod == "Tool" and (firingTool == nil or firingTool.Parent ~= player.Character) then
				done = true
			end
			if done then
				stopFiring()
				if hit then
					if Tr.RandomDelay then
						curDelay = rollDelay()
						waitStart = now
					else
						curDelay = Tr.DelayMs
						waitStart = now - curDelay / 1000
					end
				end
			end
			return
		end

		if not near then
			waitStart = nil
			return
		end
		if not hit and waitStart == nil then return end
		if waitStart == nil then
			waitStart = now
			curDelay = rollDelay()
		end
		local need = Tr.RandomDelay and curDelay or Tr.DelayMs
		if (now - waitStart) * 1000 >= need and (now - lastShot) * 1000 >= Tr.CooldownMs and pressFire() then
			firing, fireStart, lastShot, waitStart = true, now, now, nil
		end
	end

	---------------------------------------------------------------- SILENT AIM engine
	local siClassify, siClsClear = newClassifier(Si)
	local siArmed, target, lockPlr = false, nil, nil
	local rollAt, rollOk = -10, false

	-- Hook state lives in getgenv so a reload reuses the one installed __namecall hook instead of stacking another.
	local hookState
	if env then
		env.FROST_SILENT_HOOK = env.FROST_SILENT_HOOK or {}
		hookState = env.FROST_SILENT_HOOK
	else
		hookState = {}
	end
	hookState.want, hookState.active = nil, false
	hookState.count, hookState.lastAt = hookState.count or 0, hookState.lastAt or -10

	local function installHook(st)
		if st.installed then return end
		st.gnm = optional("getnamecallmethod")
		st.checkcaller = optional("checkcaller")
		local function hook(self, ...)
			if st.active and st.want ~= nil and st.gnm ~= nil and self == workspace then
				local okM, method = pcall(st.gnm)
				if okM and method == "Raycast" then
					local ours = false
					if st.checkcaller then
						local okC, r = pcall(st.checkcaller)
						ours = okC and r == true
					end
					if not ours then
						local t = st.want()
						if t then
							local origin, dir = ...
							if typeof(origin) == "Vector3" and typeof(dir) == "Vector3" then
								st.count += 1
								st.lastAt = os.clock()
								local point = t.point
								local toPoint = point - origin
								local mat = Enum.Material.Plastic
								pcall(function() mat = t.part.Material end)
								return {
									Instance = t.part,
									Position = point,
									Normal = (toPoint.Magnitude > 0.01) and -toPoint.Unit or Vector3.new(0, 1, 0),
									Material = mat,
									Distance = toPoint.Magnitude,
								}
							end
						end
					end
				end
			end
			return st.old(self, ...)
		end

		local wrapped = hook
		local nc = optional("newcclosure")
		if nc then
			local okW, w = pcall(nc, hook)
			if okW and type(w) == "function" then wrapped = w end
		end

		local hm = optional("hookmetamethod")
		if hm then
			local ok2, old2 = pcall(hm, game, "__namecall", wrapped)
			if ok2 and type(old2) == "function" then
				st.old, st.mode, st.installed = old2, "modern", true
				return
			end
		end
		local getraw, setro = optional("getrawmetatable"), optional("setreadonly")
		if getraw and setro then
			local okMt, mt = pcall(getraw, game)
			if okMt and mt then
				local okOld, on = pcall(function() return mt.__namecall end)
				if okOld and type(on) == "function" then
					st.old = on
					local okPatch = pcall(function()
						setro(mt, false)
						mt.__namecall = wrapped
						setro(mt, true)
					end)
					if okPatch then
						st.mode, st.installed = "legacy", true
						return
					end
					st.old = nil
				end
			end
		end
		warn("[Frost silent] could not hook __namecall (no hookmetamethod, no getrawmetatable + setreadonly). "
			.. "Silent Aim computes targets but cannot redirect anything.")
	end
	installHook(hookState)
	if hookState.installed and hookState.gnm == nil then
		warn("[Frost silent] no getnamecallmethod on this executor: the Raycast redirect cannot work.")
	end

	local function siLeadVector(info, cam)
		local stamp = os.clock()
		if info.sv == nil or stamp - info.svAt > 0.25 then
			info.sv, info.svAt = info.root.AssemblyLinearVelocity, stamp
		elseif stamp - info.svAt > 0.001 then
			info.sv = info.sv:Lerp(info.root.AssemblyLinearVelocity, 0.25)
			info.svAt = stamp
		end
		local vel = info.sv
		if vel.Magnitude < 1 then return Vector3.zero end
		local tx = Si.PredXOn and (Si.PredX * PRED_SEC) or 0
		local ty = Si.PredYOn and (Si.PredY * PRED_SEC) or 0
		if tx <= 0 and ty <= 0 then return Vector3.zero end
		local tz = math.max(tx, ty)
		local right, up, look = cam.CFrame.RightVector, cam.CFrame.UpVector, cam.CFrame.LookVector
		local a = right * (vel:Dot(right) * tx) + up * (vel:Dot(up) * ty) + look * (vel:Dot(look) * tz)
		if a.Magnitude > Si.MaxLeadStuds then a = a.Unit * Si.MaxLeadStuds end
		return a
	end

	local siRayParams = RaycastParams.new()
	siRayParams.FilterType = Enum.RaycastFilterType.Exclude
	siRayParams.IgnoreWater = true
	local siEx = {}

	-- true when nothing solid is between origin and point (other players and invisible parts do not count)
	local function visible(origin, point, char)
		local d = point - origin
		local m = d.Magnitude
		if m < 0.1 then return true end
		local dir = d.Unit * (m + 1.5)
		table.clear(siEx)
		if player.Character then siEx[1] = player.Character end
		for _ = 1, 10 do
			siRayParams.FilterDescendantsInstances = siEx
			local res = castRay(origin, dir, siRayParams)
			if res == nil then return true end
			local inst = res.Instance
			if inst:IsDescendantOf(char) then return true end
			local model = inst:FindFirstAncestorOfClass("Model")
			local hum = model and model:FindFirstChildOfClass("Humanoid")
			if hum then
				siEx[#siEx + 1] = model
			elseif inst.Transparency >= 0.95 and not inst.CanCollide then
				siEx[#siEx + 1] = inst
			else
				return false
			end
		end
		return false
	end

	local function getPart(info, key)
		local cache = info.parts
		if cache == nil then
			cache = {}
			info.parts = cache
		end
		local p = cache[key]
		if p ~= nil and p.Parent == info.char then return p end
		local names = PART_NAMES[key]
		for i = 1, #names do
			local found = info.char:FindFirstChild(names[i])
			if found and found:IsA("BasePart") then
				cache[key] = found
				return found
			end
		end
		return nil
	end

	local function pickPart(cam, info, ref, keep)
		local want = Si.AimPart
		if PART_NAMES[want] then
			return getPart(info, want) or getPart(info, "Torso") or getPart(info, "Head")
		end
		if want == "Randomized" then -- re-rolled every 0.6-1.4 s, not every frame
			local stamp = os.clock()
			if info.rndKey == nil or info.rndUntil == nil or stamp >= info.rndUntil then
				info.rndKey = BODY_KEYS[math.random(1, #BODY_KEYS)]
				info.rndUntil = stamp + 0.6 + math.random() * 0.8
			end
			return getPart(info, info.rndKey) or getPart(info, "Torso") or getPart(info, "Head")
		end
		local best, bestOff = nil, nil -- Closest: the body part nearest the crosshair on screen
		for i = 1, #BODY_KEYS do
			local p = getPart(info, BODY_KEYS[i])
			if p then
				local v = cam:WorldToViewportPoint(p.Position)
				local off = (Vector2.new(v.X, v.Y) - ref).Magnitude
				if bestOff == nil or off < bestOff then best, bestOff = p, off end
			end
		end
		if keep and best and keep ~= best and keep.Parent == info.char then -- no flip-flopping
			local kv = cam:WorldToViewportPoint(keep.Position)
			if (Vector2.new(kv.X, kv.Y) - ref).Magnitude <= bestOff + 12 then return keep end
		end
		return best
	end

	-- relaxed = sticky lock: no FOV circle and no distance limit
	local function evaluate(cam, plr, info, ref, myPos, relaxed)
		if siClassify(plr, info.char, info.hum) ~= "ok" then return nil end
		local d = (info.root.Position - myPos).Magnitude
		if not relaxed and (d < Si.MinDist or d > Si.MaxDist) then return nil end
		local part = pickPart(cam, info, ref, target and target.plr == plr and target.part or nil)
		if not part then return nil end
		local point = part.Position + siLeadVector(info, cam)
		local v = cam:WorldToViewportPoint(point)
		if v.Z <= 0 then return nil end -- behind the camera
		local off = (Vector2.new(v.X, v.Y) - ref).Magnitude
		if not relaxed and off > Si.FovPx then return nil end
		if Si.VisibleCheck and not visible(cam.CFrame.Position, point, info.char) then return nil end
		return { plr = plr, info = info, part = part, point = point, off = off, dist = d, health = info.hum.Health }
	end

	local function score(t) -- lower is better
		local by = Si.TargetBy
		if by == "Distance" then return t.dist end
		if by == "Health" then return t.health end
		return t.off
	end

	local function resetSilent()
		target, lockPlr = nil, nil
		hookState.active = false
	end

	local function siArm()
		local on = running and Si.Enabled and uiHidden() and gate(siBind, siChip, siHeld, siKeyOn)
		siArmed = on and true or false
		return siArmed
	end

	local function siStep()
		if not running then return end
		if not siArm() then
			if target ~= nil or lockPlr ~= nil or hookState.active then resetSilent() end
			return
		end
		local cam = workspace.CurrentCamera
		if not cam then return end
		if Si.RequireTool and holdingTool() == nil then
			resetSilent()
			return
		end
		siClsClear()
		local ref, myPos = refPoint(Si, cam), originPos(cam)

		local best, locked = nil, false
		if Si.Sticky and lockPlr then
			local info = lockPlr.Parent and getInfo(lockPlr)
			if info and siClassify(lockPlr, info.char, info.hum) == "ok" then
				locked = true
				best = evaluate(cam, lockPlr, info, ref, myPos, true)
			else
				lockPlr = nil
			end
		elseif not Si.Sticky then
			lockPlr = nil
		end

		if not locked then
			local bestScore = nil
			local all = Players:GetPlayers()
			for i = 1, #all do
				local plr = all[i]
				local info = plr ~= player and getInfo(plr)
				if info then
					local t = evaluate(cam, plr, info, ref, myPos)
					if t then
						local sc = score(t)
						if bestScore == nil or sc < bestScore then best, bestScore = t, sc end
					end
				end
			end
			-- do not hop between two players that score about the same
			if best and target and target.plr ~= best.plr and target.plr.Parent then
				local curInfo = getInfo(target.plr)
				local cur = curInfo and evaluate(cam, target.plr, curInfo, ref, myPos)
				if cur and score(best) > score(cur) * 0.75 then best = cur end
			end
			if Si.Sticky and best then lockPlr = best.plr end
		end

		target = best
		hookState.active = target ~= nil
	end

	-- the single gating decision the hook uses: nil = pass through untouched, a target record = redirect to it
	hookState.want = function()
		if not (running and siArmed) then return nil end
		local t = target
		if t == nil or t.part == nil or t.part.Parent == nil then return nil end
		local now = os.clock()
		if now - rollAt > ROLL_HOLD then
			rollAt = now
			rollOk = math.random(1, 100) <= Si.HitChance
		end
		if not rollOk then return nil end
		return t
	end

	---------------------------------------------------------------- unload
	local STEP_T = string.format("FrostTrigStep_%d_%d", math.floor(os.clock() * 1000), math.random(1, 1000000))
	local STEP_S = string.format("FrostSilentStep_%d_%d", math.floor(os.clock() * 1000), math.random(1, 1000000))
	local fovGui

	-- The __namecall hook stays installed (removing a hook on top of other hooks is not safe on every executor);
	-- it is inert once want = nil. A reload reuses it. It disappears when the game session ends.
	local function cleanup()
		if not running then return end
		stopFiring()
		running = false
		Tr.Enabled, Si.Enabled, trigHeld, siHeld, trigArmed, siArmed = false, false, false, false, false, false
		resetSilent()
		hookState.want = nil
		pcall(function() RunService:UnbindFromRenderStep(STEP_T) end)
		pcall(function() RunService:UnbindFromRenderStep(STEP_S) end)
		for i = 1, #conns do pcall(function() conns[i]:Disconnect() end) end
		table.clear(conns)
		if fovGui then pcall(function() fovGui:Destroy() end) end
		if env then
			if env.FROST_COMBAT2_UNLOAD == cleanup then env.FROST_COMBAT2_UNLOAD = nil end
			env.FROST_COMBAT2_DEBUG = nil
		end
	end
	if env then
		env.FROST_COMBAT2_UNLOAD = cleanup
		-- check this in the real game: hookInstalled must be true and redirectCount must rise when a shot is fired
		env.FROST_COMBAT2_DEBUG = function()
			return {
				hookInstalled = hookState.installed == true, hookMode = hookState.mode,
				hasGetnamecallmethod = hookState.gnm ~= nil, hasCheckcaller = hookState.checkcaller ~= nil,
				redirectCount = hookState.count, lastRedirectAt = hookState.lastAt,
				siTarget = target and target.plr.Name or nil,
				trigStage = det.stage, trigRays = det.rays, trigCandidates = det.candidates, trigFiring = firing,
			}
		end
	end

	---------------------------------------------------------------- UI
	local function set(tbl, key)
		return function(v) tbl[key] = v end
	end

	local main = ui.panel(page, 2, "Triggerbot & Silent Aim") -- the existing empty right panel
	menuGui = main:FindFirstAncestorOfClass("ScreenGui")
	mainFrame = main:FindFirstAncestor("Main") or (menuGui and menuGui:FindFirstChild("Main"))
	if not mainFrame then
		warn("[Frost combat2] menu window frame not found: gear pop-outs and hide-gating need it. Disabled.")
		cleanup()
		return
	end
	conns[#conns + 1] = menuGui.Destroying:Connect(cleanup)
	local mainScale = mainFrame:FindFirstChildOfClass("UIScale") or { Scale = 1 }

	-- colors and font are sampled from the menu itself, so theme / font switching keeps working
	local title = main:FindFirstChildOfClass("TextLabel")
	local mainStroke = mainFrame:FindFirstChildOfClass("UIStroke")
	local Pal = {
		Sidebar = main.BackgroundColor3,
		Background = mainFrame.BackgroundColor3,
		Stroke = mainStroke and mainStroke.Color or Color3.fromRGB(56, 65, 80),
		Muted = title and title.TextColor3 or Color3.fromRGB(139, 149, 165),
		Font = title and title.Font or Enum.Font.Gotham,
	}
	Pal.Text, Pal.SurfaceHi, Pal.Accent = Pal.Muted, Pal.Stroke, Pal.Muted -- replaced from real controls below
	local baseOrder = 0
	if title then
		baseOrder = title.LayoutOrder
		title.Visible = false
	end

	local clickSnd = SoundService:FindFirstChild("FrostClick")
	local function click()
		if clickSnd then SoundService:PlayLocalSound(clickSnd) end
	end

	-------- pop-outs: a dimmed layer over the window with a card that grows out of its gear
	local POP_W, POP_MAXH = 236, 440
	local openPop = nil
	local pops = {}

	local function newPop(titleText)
		local pop = { isOpen = false }
		local catcher = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = Color3.fromRGB(10, 13, 18),
			BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 30, Visible = false, Active = true,
		}, mainFrame)
		mk("UICorner", { CornerRadius = UDim.new(0, 10) }, catcher)
		local card = mk("Frame", {
			BackgroundColor3 = Pal.Sidebar, AnchorPoint = Vector2.new(1, 0), ClipsDescendants = true, Active = true,
			Size = UDim2.fromOffset(POP_W, 60),
		}, catcher)
		mk("UICorner", { CornerRadius = UDim.new(0, 10) }, card)
		mk("UIStroke", { Color = Pal.Stroke }, card)
		local popScale = mk("UIScale", { Scale = 1 }, card)
		local scroll = mk("ScrollingFrame", {
			BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y,
			ScrollBarThickness = 2, ScrollBarImageColor3 = Pal.Stroke,
		}, card)
		local content = mk("Frame", {
			BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		}, scroll)
		content:SetAttribute("Id", page.frame.Name .. "/" .. titleText)
		local layout = mk("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, content)
		mk("UIPadding", {
			PaddingTop = UDim.new(0, 10), PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12),
		}, content)

		function pop.addHeader() -- built after the palette is sampled
			local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 20), LayoutOrder = 0 }, content)
			mk("TextLabel", {
				Text = titleText, Font = Pal.Font, TextSize = 14, TextColor3 = Pal.Text, BackgroundTransparency = 1,
				TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(0, 0),
				Size = UDim2.new(1, 0, 1, 0),
			}, h)
		end

		local function place()
			if not pop.anchor then return end
			local ms = mainScale.Scale
			local a = (pop.anchor.AbsolutePosition - mainFrame.AbsolutePosition) / ms
			local sz = pop.anchor.AbsoluteSize / ms
			local mw, mh = mainFrame.Size.X.Offset, mainFrame.Size.Y.Offset
			local right = math.clamp(a.X + sz.X, POP_W + 6, mw - 6)
			local top = a.Y + sz.Y + 4
			local h = card.Size.Y.Offset
			if top + h > mh - 6 then top = math.max(6, mh - 6 - h) end
			card.Position = UDim2.fromOffset(right, top)
		end
		local function fit() -- height follows the content, capped (then it scrolls)
			local eff = card.AbsoluteSize.X / POP_W
			if eff <= 0 then return end
			card.Size = UDim2.fromOffset(POP_W, math.clamp(layout.AbsoluteContentSize.Y / eff + 20, 40, POP_MAXH))
			place()
		end
		layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
			if pop.isOpen then fit() end
		end)

		function pop.open(anchor)
			if openPop and openPop ~= pop then openPop.close() end
			openPop = pop
			pop.anchor, pop.isOpen = anchor, true
			catcher.Visible = true
			catcher.BackgroundTransparency = 1
			tw(catcher, { BackgroundTransparency = 0.55 }, 0.2)
			popScale.Scale = 0.7
			tw(popScale, { Scale = 1 }, 0.32, Enum.EasingStyle.Back)
			fit()
			task.spawn(function() -- layout sizes are only valid a frame after showing
				RunService.RenderStepped:Wait()
				if pop.isOpen then fit() end
			end)
			if pop.gear then
				pop.gear.open = true
				pop.gear.refresh()
			end
		end
		function pop.close()
			if not pop.isOpen then return end
			pop.isOpen = false
			if openPop == pop then openPop = nil end
			tw(catcher, { BackgroundTransparency = 1 }, 0.16)
			tw(popScale, { Scale = 0.8 }, 0.16)
			task.delay(0.17, function()
				if not pop.isOpen then catcher.Visible = false end
			end)
			if pop.gear then
				pop.gear.open = false
				pop.gear.refresh()
			end
		end
		function pop.toggle(anchor)
			click()
			if pop.isOpen then pop.close() else pop.open(anchor) end
		end
		catcher.MouseButton1Click:Connect(pop.close)
		catcher.MouseButton2Click:Connect(pop.close)

		pop.content = content
		pops[#pops + 1] = pop
		return pop
	end

	conns[#conns + 1] = mainFrame:GetPropertyChangedSignal("Visible"):Connect(function()
		if not mainFrame.Visible and openPop then openPop.close() end
	end)

	-------- pop-out contents (the menu's own controls, so config save / load covers them)
	local DD_ENUMS = {
		HitPart = { "Any", "Head", "Body" },
		FireMethod = { "Tool Activate", "Mouse Click" },
		Crosshair = { "Auto", "Cursor", "Center" },
		AimPart = { "Head", "Torso", "Right Arm", "Left Arm", "Right Leg", "Left Leg", "Closest", "Randomized" },
		TargetBy = { "Closest to Cursor", "Distance", "Health" },
	}

	local trigPop = newPop("Trigger Options")
	ui.checkbox(trigPop.content, "Require Tool", false, set(Tr, "RequireTool"))
	ui.dropdown(trigPop.content, "Fire Method", DD_ENUMS.FireMethod, Tr.FireMethod, set(Tr, "FireMethod"))
	ui.dropdown(trigPop.content, "Hit Part", DD_ENUMS.HitPart, Tr.HitPart, set(Tr, "HitPart"))
	ui.dropdown(trigPop.content, "Crosshair", DD_ENUMS.Crosshair, Tr.CrosshairMode, set(Tr, "CrosshairMode"))
	ui.slider(trigPop.content, "Min Distance", 0, 5000, Tr.MinDist, set(Tr, "MinDist"))
	ui.slider(trigPop.content, "Max Distance", 0, 5000, Tr.MaxDist, set(Tr, "MaxDist"))

	local timingPop = newPop("Trigger Timing")
	ui.slider(timingPop.content, "Delay (ms)", 0, 1000, Tr.DelayMs, set(Tr, "DelayMs"))
	ui.checkbox(timingPop.content, "Random Delay", false, set(Tr, "RandomDelay"))
	ui.slider(timingPop.content, "Random Min (ms)", 0, 1000, Tr.RandMin, set(Tr, "RandMin"))
	ui.slider(timingPop.content, "Random Max (ms)", 0, 1000, Tr.RandMax, set(Tr, "RandMax"))
	ui.slider(timingPop.content, "Release (ms)", 0, 2000, Tr.ReleaseMs, set(Tr, "ReleaseMs"))
	ui.slider(timingPop.content, "Cooldown (ms)", 0, 5000, Tr.CooldownMs, set(Tr, "CooldownMs"))
	ui.slider(timingPop.content, "Grace (ms)", 0, 1000, Tr.GraceMs, set(Tr, "GraceMs"))

	local detectPop = newPop("Trigger Detection")
	ui.slider(detectPop.content, "Hitbox (px)", 0, 60, Tr.HitboxPx, set(Tr, "HitboxPx"))
	ui.slider(detectPop.content, "Rings", 0, 5, Tr.Rings, set(Tr, "Rings"))
	ui.slider(detectPop.content, "Ring Rays", 4, 16, Tr.RingRays, set(Tr, "RingRays"))
	ui.slider(detectPop.content, "Line Rays", 1, 8, Tr.LosRays, set(Tr, "LosRays"))
	ui.slider(detectPop.content, "Targets", 1, 16, Tr.MaxCandidates, set(Tr, "MaxCandidates"))
	ui.checkbox(detectPop.content, "Auto Lead (ping)", false, set(Tr, "AutoLead"))
	ui.slider(detectPop.content, "Lead (ms)", 0, 500, Tr.LeadMs, set(Tr, "LeadMs"))
	ui.slider(detectPop.content, "Max Lead (studs)", 0, 60, Tr.MaxLeadStuds, set(Tr, "MaxLeadStuds"))

	local trigChecksPop = newPop("Trigger Checks")
	ui.checkbox(trigChecksPop.content, "Visible Check", false, set(Tr, "VisibleCheck"))
	ui.checkbox(trigChecksPop.content, "Team Check", false, set(Tr, "TeamCheck"))
	ui.checkbox(trigChecksPop.content, "Forcefield Check", false, set(Tr, "ForceFieldCheck"))
	ui.checkbox(trigChecksPop.content, "Knocked Check (Zee Hood)", false, set(Tr, "KnockedCheck"))
	ui.checkbox(trigChecksPop.content, "Health Check", false, set(Tr, "HealthCheck"))
	ui.slider(trigChecksPop.content, "Min Health", 0, 100, Tr.MinHealth, set(Tr, "MinHealth"))

	local siPop = newPop("Silent Options")
	ui.checkbox(siPop.content, "Require Tool", false, set(Si, "RequireTool"))
	ui.checkbox(siPop.content, "Sticky Target", false, set(Si, "Sticky"))
	ui.dropdown(siPop.content, "Aim Part", DD_ENUMS.AimPart, Si.AimPart, set(Si, "AimPart"))
	ui.dropdown(siPop.content, "Target By", DD_ENUMS.TargetBy, Si.TargetBy, set(Si, "TargetBy"))
	ui.dropdown(siPop.content, "Crosshair", DD_ENUMS.Crosshair, Si.CrosshairMode, set(Si, "CrosshairMode"))
	ui.slider(siPop.content, "Hit Chance", 0, 100, Si.HitChance, set(Si, "HitChance"))
	ui.slider(siPop.content, "Min Distance", 0, 5000, Si.MinDist, set(Si, "MinDist"))
	ui.slider(siPop.content, "Max Distance", 0, 5000, Si.MaxDist, set(Si, "MaxDist"))

	local siFovPop = newPop("Silent FOV")
	ui.slider(siFovPop.content, "Radius", 10, 800, Si.FovPx, set(Si, "FovPx"))
	ui.colorPicker(siFovPop.content, "Outline Color", Si.FovColor, set(Si, "FovColor"))
	ui.slider(siFovPop.content, "Outline Transparency", 0, 100, Si.FovTransparency, set(Si, "FovTransparency"))
	ui.colorPicker(siFovPop.content, "Fill Color", Si.FovFillColor, set(Si, "FovFillColor"))
	ui.slider(siFovPop.content, "Fill", 0, 100, Si.FovFill, set(Si, "FovFill"))

	local siPredPop = newPop("Silent Prediction")
	ui.checkbox(siPredPop.content, "Prediction X-Axis", false, set(Si, "PredXOn"))
	ui.slider(siPredPop.content, "X Amount", 1, 20, Si.PredX, set(Si, "PredX"))
	ui.checkbox(siPredPop.content, "Prediction Y-Axis", false, set(Si, "PredYOn"))
	ui.slider(siPredPop.content, "Y Amount", 1, 20, Si.PredY, set(Si, "PredY"))
	ui.slider(siPredPop.content, "Max Lead (studs)", 0, 60, Si.MaxLeadStuds, set(Si, "MaxLeadStuds"))

	local siChecksPop = newPop("Silent Checks")
	ui.checkbox(siChecksPop.content, "Visible Check", false, set(Si, "VisibleCheck"))
	ui.checkbox(siChecksPop.content, "Team Check", false, set(Si, "TeamCheck"))
	ui.checkbox(siChecksPop.content, "Forcefield Check", false, set(Si, "ForceFieldCheck"))
	ui.checkbox(siChecksPop.content, "Knocked Check (Zee Hood)", false, set(Si, "KnockedCheck"))
	ui.checkbox(siChecksPop.content, "Health Check", false, set(Si, "HealthCheck"))
	ui.slider(siChecksPop.content, "Min Health", 0, 100, Si.MinHealth, set(Si, "MinHealth"))

	-- Text and SurfaceHi from a dropdown the menu just made; Accent from a slider bar's gradient
	for _, d in ipairs(trigPop.content:GetDescendants()) do
		if d:IsA("TextButton") and d.BackgroundTransparency == 0 then
			local current = d:FindFirstChildWhichIsA("TextLabel")
			if current then
				Pal.Text, Pal.SurfaceHi = current.TextColor3, d.BackgroundColor3
				break
			end
		end
	end
	for _, d in ipairs(siFovPop.content:GetDescendants()) do
		if d:IsA("UIGradient") then
			local points = d.Color.Keypoints
			Pal.Accent = points[#points].Value
			break
		end
	end
	for _, p in ipairs(pops) do p.addHeader() end

	-------- the gear: same drawing as the menu's own Settings icon (and combat1's gear)
	local function buildGear(parent, clickable)
		local g = { hover = false, open = false }
		local btn = mk(clickable and "TextButton" or "Frame", {
			BackgroundColor3 = Pal.SurfaceHi, BackgroundTransparency = 1, AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, 0, 0.5, 0), Size = UDim2.fromOffset(26, 24),
		}, parent)
		if clickable then
			btn.Text, btn.AutoButtonColor = "", false
		end
		mk("UICorner", { CornerRadius = UDim.new(0, 6) }, btn)
		local art = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(96, 96),
		}, btn)
		mk("UIScale", { Scale = 17 / 96 }, art)
		local parts = {}
		local function line(x1, y1, x2, y2)
			x1, y1, x2, y2 = x1 * 4, y1 * 4, x2 * 4, y2 * 4
			local dx, dy = x2 - x1, y2 - y1
			local f = mk("Frame", {
				BackgroundColor3 = Pal.Muted, AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
				Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 9, 9),
				Rotation = math.deg(math.atan2(dy, dx)),
			}, art)
			mk("UICorner", { CornerRadius = UDim.new(1, 0) }, f)
			parts[#parts + 1] = f
		end
		for i = 0, 15 do -- ring
			local a, b = i / 16 * math.pi * 2, (i + 1) / 16 * math.pi * 2
			line(12 + math.cos(a) * 3, 12 + math.sin(a) * 3, 12 + math.cos(b) * 3, 12 + math.sin(b) * 3)
		end
		local points = {} -- six teeth
		for i = 0, 5 do
			for _, p in ipairs({ { -19, 7.6 }, { -12, 10.5 }, { 12, 10.5 }, { 19, 7.6 } }) do
				local a = math.rad(i * 60 - 90 + p[1])
				points[#points + 1] = { 12 + math.cos(a) * p[2], 12 + math.sin(a) * p[2] }
			end
		end
		for i, p in ipairs(points) do
			local n = points[i % #points + 1]
			line(p[1], p[2], n[1], n[2])
		end

		function g.refresh()
			local lit = g.hover or g.open
			for _, p in ipairs(parts) do tw(p, { BackgroundColor3 = lit and Pal.Accent or Pal.Muted }, 0.18) end
			tw(art, { Rotation = g.open and 60 or (g.hover and 30 or 0) }, 0.35, Enum.EasingStyle.Back)
		end
		if clickable then
			btn.MouseEnter:Connect(function()
				g.hover = true
				g.refresh()
			end)
			btn.MouseLeave:Connect(function()
				g.hover = false
				g.refresh()
			end)
		end
		g.btn = btn
		return g
	end

	-------- rows: one column straight in the right panel
	local order = baseOrder
	local function nextRow()
		order += 1
		return order
	end

	local started = false
	local function header(name)
		local top = started and 12 or 0
		started = true
		local f = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 16 + top), LayoutOrder = nextRow() }, main)
		mk("TextLabel", {
			Text = string.upper(name), Font = Pal.Font, TextSize = 11, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(0, top),
			Size = UDim2.new(1, 0, 0, 16),
		}, f)
	end

	-- a menu checkbox with an optional gear to its right
	local function checkRow(name, idName, default, callback, bind, pop)
		local r = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, 0, 0, 24), LayoutOrder = nextRow() }, main)
		local h = mk("Frame", { BackgroundTransparency = 1, Size = UDim2.new(1, pop and -32 or 0, 1, 0) }, r)
		h:SetAttribute("Id", page.frame.Name .. "/" .. idName)
		ui.checkbox(h, name, default, callback, bind)
		if pop then
			local g = buildGear(r, true)
			pop.gear = g
			g.btn.MouseButton1Click:Connect(function() pop.toggle(g.btn) end)
		end
		return h
	end

	-- a row-shaped button (label + gear) that opens a pop-out
	local function gearRow(name, pop)
		local r = mk("TextButton", {
			Text = "", AutoButtonColor = false, BackgroundColor3 = Pal.SurfaceHi, BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 28), LayoutOrder = nextRow(),
		}, main)
		mk("UICorner", { CornerRadius = UDim.new(0, 7) }, r)
		local label = mk("TextLabel", {
			Text = name, Font = Pal.Font, TextSize = 13, TextColor3 = Pal.Muted, BackgroundTransparency = 1,
			TextXAlignment = Enum.TextXAlignment.Left, Position = UDim2.fromOffset(9, 0), Size = UDim2.new(1, -44, 1, 0),
		}, r)
		local g = buildGear(r, false)
		g.btn.Position = UDim2.new(1, -3, 0.5, 0)
		pop.gear = g
		r.MouseEnter:Connect(function()
			g.hover = true
			g.refresh()
			tw(label, { Position = UDim2.fromOffset(12, 0), TextColor3 = Pal.Text })
		end)
		r.MouseLeave:Connect(function()
			g.hover = false
			g.refresh()
			tw(label, { Position = UDim2.fromOffset(9, 0), TextColor3 = Pal.Muted })
		end)
		r.MouseButton1Click:Connect(function() pop.toggle(r) end)
	end

	local function findChip(holder)
		for _, d in ipairs(holder:GetDescendants()) do
			if d:IsA("TextButton") then
				local m = d.Text:match("(%a+)$")
				if m == "Hold" or m == "Toggle" or m == "Always" then return d end
			end
		end
		return nil
	end

	header("Triggerbot")
	local function trigOnHold(down) trigHeld = down end
	local trigHolder = checkRow("Triggerbot", "Triggerbot", false, function(on)
		Tr.Enabled = on
		if not on then
			trigKeyOn = false
			stopFiring()
			det.hit = false
		end
	end, {
		key = Enum.KeyCode.T, mode = "Toggle",
		onHold = trigOnHold,
	}, trigPop)
	trigBind = takeOver(trigOnHold, "Triggerbot", function() return Tr.Enabled end,
		function() return trigKeyOn end, function(v) trigKeyOn = v end)
	trigChip = findChip(trigHolder)
	if not trigChip then warn("[Frost combat2] triggerbot keybind chip not found; assuming Toggle mode.") end
	checkRow("Kill Chain (Zee Hood)", "Trigger Extras", false, set(Tr, "KillChain"))
	gearRow("Timing", timingPop)
	gearRow("Detection", detectPop)
	gearRow("Checks", trigChecksPop)

	header("Silent Aim")
	local function siOnHold(down) siHeld = down end
	local siHolder = checkRow("Silent Aim", "Silent Aim", false, function(on)
		Si.Enabled = on
		if not on then
			siKeyOn = false
			resetSilent()
		end
	end, {
		key = Enum.KeyCode.V, mode = "Toggle",
		onHold = siOnHold,
	}, siPop)
	siBind = takeOver(siOnHold, "Silent Aim", function() return Si.Enabled end,
		function() return siKeyOn end, function(v) siKeyOn = v end)
	siChip = findChip(siHolder)
	if not siChip then warn("[Frost combat2] silent aim keybind chip not found; assuming Toggle mode.") end
	checkRow("Show Silent FOV", "Silent FOV", false, set(Si, "ShowFov"), nil, siFovPop)
	gearRow("Prediction", siPredPop)
	gearRow("Checks", siChecksPop)

	-------- check marks: draw a tick in place of the menu's glyph (same as combat1)
	local function drawCheck(box, tick)
		local art = mk("Frame", {
			BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromOffset(96, 96),
		}, box)
		mk("UIScale", { Scale = 18 / 96 }, art)
		local parts = {}
		local function line(x1, y1, x2, y2)
			x1, y1, x2, y2 = x1 * 4, y1 * 4, x2 * 4, y2 * 4
			local dx, dy = x2 - x1, y2 - y1
			local f = mk("Frame", {
				BackgroundColor3 = Pal.Background, BackgroundTransparency = tick.TextTransparency,
				AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
				Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 13, 13),
				Rotation = math.deg(math.atan2(dy, dx)),
			}, art)
			mk("UICorner", { CornerRadius = UDim.new(1, 0) }, f)
			parts[#parts + 1] = f
		end
		line(5.5, 12.5, 10, 17)
		line(10, 17, 18.5, 7)
		tick:GetPropertyChangedSignal("TextTransparency"):Connect(function()
			for _, p in ipairs(parts) do p.BackgroundTransparency = tick.TextTransparency end
		end)
	end
	local function styleChecks(root)
		for _, d in ipairs(root:GetDescendants()) do
			if d:IsA("TextLabel") and d.Text == "\u{2713}" and not d:GetAttribute("Drawn") then
				d:SetAttribute("Drawn", true)
				d.Visible = false
				drawCheck(d.Parent, d)
			end
		end
	end
	styleChecks(main)
	for _, p in ipairs(pops) do styleChecks(p.content) end

	---------------------------------------------------------------- silent FOV circle (own ScreenGui)
	fovGui = Instance.new("ScreenGui")
	fovGui.Name = "FrostSilentFov"
	fovGui.ResetOnSpawn = false
	fovGui.IgnoreGuiInset = true
	fovGui.DisplayOrder = 1000
	fovGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	local gethuiFn = optional("gethui")
	local okH, hui = false, nil
	if gethuiFn then okH, hui = pcall(gethuiFn) end
	fovGui.Parent = (okH and typeof(hui) == "Instance") and hui or player:WaitForChild("PlayerGui")

	local fov = mk("Frame", {
		Name = "SilentFov", AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1,
		Size = UDim2.fromOffset(0, 0), Visible = false, Active = false, ZIndex = 60,
	}, fovGui)
	mk("UICorner", { CornerRadius = UDim.new(1, 0) }, fov)
	local fovLine = mk("UIStroke", { Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, fov)

	---------------------------------------------------------------- bind the engines
	pcall(function() RunService:UnbindFromRenderStep(STEP_T) end)
	pcall(function() RunService:UnbindFromRenderStep(STEP_S) end)
	-- silent: as early as possible, so the target is fresh before any game script casts its own ray this frame
	RunService:BindToRenderStep(STEP_S, Enum.RenderPriority.First.Value - 1, siStep)
	-- trigger: right after the game's camera script, so the crosshair is where the player sees it
	RunService:BindToRenderStep(STEP_T, Enum.RenderPriority.Camera.Value + 2, function()
		if trigArm() then
			local now = os.clock()
			detect(now)
			tick(now)
		end
	end)

	conns[#conns + 1] = RunService.Heartbeat:Connect(function()
		if not running then return end
		local now = os.clock()
		trigArm()
		if uiHidden() then killChainStep(now) end
		tick(now)

		local cam = workspace.CurrentCamera
		if not (Si.ShowFov and Si.Enabled and uiHidden() and cam) then
			fov.Visible = false
			return
		end
		local ref = refPoint(Si, cam)
		fov.Size = UDim2.fromOffset(Si.FovPx * 2, Si.FovPx * 2)
		fov.Position = UDim2.fromOffset(ref.X, ref.Y)
		fovLine.Color = Si.FovColor
		fovLine.Transparency = Si.FovTransparency / 100
		fov.BackgroundColor3 = Si.FovFillColor
		fov.BackgroundTransparency = 1 - Si.FovFill / 100 -- 0 = no fill, 100 = solid
		fov.Visible = true
	end)
end
