--[[
	Frost Client - tabs/misc/misc1.lua  (left panel of the Misc tab: Movement)
	Same look as combat1.lua: checkbox rows with a keybind chip and a gear that opens that feature's options.
	Loaded by the menu as: chunk(ui, page, panel) -> returns function(ui, page, panel). Needs tabs/misc/misckit.lua.
	Every feature starts OFF. Turning one off (or unloading) puts back what it changed.
]]

local UIS = game:GetService("UserInputService")
local KIT_URL = "https://raw.githubusercontent.com/rreruinz/FrostClient/main/tabs/misc/misckit.lua"

local function getKit()
	local okE, env = pcall(getgenv)
	if okE and type(env) == "table" and type(env.FROST_MISCKIT) == "function" then return env.FROST_MISCKIT end
	local okG, src = pcall(function() return game:HttpGet(KIT_URL) end)
	local chunk = okG and type(src) == "string" and loadstring(src, "=misckit")
	local okR, factory = false, nil
	if chunk then okR, factory = pcall(chunk) end
	if not okR or type(factory) ~= "function" then
		warn("[Frost misc1] could not load misckit.lua")
		return nil
	end
	if okE and type(env) == "table" then env.FROST_MISCKIT = factory end
	return factory
end

return function(ui, page)
	local Kit = getKit()
	if not Kit then return end
	local kit = Kit(ui, page, ui.panel(page, 1, "Movement"), "misc1")
	if not kit then return end

	local char = kit.char
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.IgnoreWater = true
	local fly, jump -- assigned below; other features read them while running

	---------------------------------------------------------------- main
	kit.section("Main")

	local slip
	local function walk(f, dt, calc) -- calc = physics step (moves things); otherwise it only re-applies the velocity
		local _, hum, hrp = char()
		if not hum or fly.active then return end
		local o, md, v = f.o, hum.MoveDirection, hrp.AssemblyLinearVelocity
		local moving = md.Magnitude > 0.1
		if o.type == "Slippery" then
			if calc then
				local flat = Vector3.new(v.X, 0, v.Z)
				if not slip or flat.Magnitude < slip.Magnitude * 0.5 then slip = flat end -- hit a wall: stop pushing
				local target, rate = Vector3.zero, 10 / o.slide
				if moving then target, rate = md * o.speed, 12 / o.slide end
				slip = slip:Lerp(target, 1 - math.exp(-rate * dt))
			end
			if slip then hrp.AssemblyLinearVelocity = Vector3.new(slip.X, v.Y, slip.Z) end
			return
		end
		slip = nil
		if not moving then return end
		if o.type == "Position" then
			if calc then hrp.CFrame = hrp.CFrame + md * math.max(0, o.speed - hum.WalkSpeed) * dt end
		else
			hrp.AssemblyLinearVelocity = Vector3.new(md.X * o.speed, v.Y, md.Z * o.speed)
		end
	end
	kit.feature{ name = "Walk Speed",
		opts = {
			{ t = "slider", key = "speed", name = "Speed", min = 16, max = 250, def = 50 },
			{ t = "drop", key = "type", name = "Type", list = { "Velocity", "Position", "Slippery" }, def = "Velocity" },
			{ t = "slider", key = "slide", name = "Slide (Slippery)", min = 1, max = 10, def = 4 },
		},
		pre = function(f, dt) walk(f, dt, true) end,
		step = function(f, dt) walk(f, dt, false) end,
		toggle = function() slip = nil end }

	local lastState
	jump = kit.feature{ name = "Jump Power",
		opts = { { t = "slider", key = "power", name = "Power", min = 20, max = 500, def = 100 } },
		toggle = function() lastState = nil end,
		step = function(f)
			local _, hum = char()
			if not hum then return end
			kit.set(f, hum, "UseJumpPower", true)
			kit.set(f, hum, "JumpPower", f.o.power)
		end,
		pre = function(f) -- also add the jump speed itself on the frame a jump starts
			local _, hum, hrp = char()
			if not hum then return end
			local st = hum:GetState()
			if st == Enum.HumanoidStateType.Jumping and lastState ~= st then
				local v = hrp.AssemblyLinearVelocity
				hrp.AssemblyLinearVelocity = Vector3.new(v.X, f.o.power, v.Z)
			end
			lastState = st
		end }

	local lastAir = 0
	local inf = kit.feature{ name = "Inf Jump" }
	kit.connect(UIS.JumpRequest, function()
		if not inf.active or os.clock() - lastAir < 0.12 then return end
		local _, hum, hrp = char()
		if not hum or hum.FloorMaterial ~= Enum.Material.Air then return end
		lastAir = os.clock()
		local speed = jump.active and jump.o.power
			or (hum.UseJumpPower and hum.JumpPower or math.sqrt(2 * workspace.Gravity * hum.JumpHeight))
		hum:ChangeState(Enum.HumanoidStateType.Jumping)
		local v = hrp.AssemblyLinearVelocity
		hrp.AssemblyLinearVelocity = Vector3.new(v.X, speed > 1 and speed or 50, v.Z)
	end)

	local bv, bg
	local function flyStop()
		if bv then bv:Destroy() bv = nil end
		if bg then bg:Destroy() bg = nil end
	end
	fly = kit.feature{ name = "Fly", key = Enum.KeyCode.V,
		opts = { { t = "slider", key = "speed", name = "Speed", min = 10, max = 300, def = 60 } },
		toggle = function(_, on) if not on then flyStop() end end,
		step = function(f)
			local _, hum, hrp = char()
			if not hum then
				flyStop()
				return
			end
			if not bv or bv.Parent ~= hrp then
				flyStop()
				bv = Instance.new("BodyVelocity")
				bv.MaxForce, bv.Velocity, bv.Parent = Vector3.one * 1e9, Vector3.zero, hrp
				bg = Instance.new("BodyGyro")
				bg.MaxTorque, bg.P, bg.CFrame, bg.Parent = Vector3.one * 1e9, 90000, hrp.CFrame, hrp
			end
			kit.set(f, hum, "PlatformStand", true)
			local cam = workspace.CurrentCamera
			local lv = cam.CFrame:VectorToObjectSpace(hum.MoveDirection)
			local vel = cam.CFrame.LookVector * -lv.Z + cam.CFrame.RightVector * lv.X
			if UIS:IsKeyDown(Enum.KeyCode.Space) or hum.Jump then vel = vel + Vector3.yAxis end
			if UIS:IsKeyDown(Enum.KeyCode.LeftControl) or UIS:IsKeyDown(Enum.KeyCode.Q) then vel = vel - Vector3.yAxis end
			if vel.Magnitude > 1 then vel = vel.Unit end
			bv.Velocity = vel * f.o.speed
			local look = cam.CFrame.LookVector
			if Vector3.new(look.X, 0, look.Z).Magnitude > 0.01 then
				bg.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + Vector3.new(look.X, 0, look.Z))
			end
		end }

	local gAtt, gForce -- a force on the character instead of Workspace.Gravity, so the game cannot set it back
	local function gravStop()
		if gForce then gForce:Destroy() gForce = nil end
		if gAtt then gAtt:Destroy() gAtt = nil end
	end
	kit.feature{ name = "Gravity",
		opts = { { t = "slider", key = "grav", name = "Gravity", min = 0, max = 400, def = 60 } },
		toggle = function(_, on) if not on then gravStop() end end,
		step = function(f)
			local _, _, hrp = char()
			if not hrp then
				gravStop()
				return
			end
			if not gForce or gForce.Parent ~= hrp then
				gravStop()
				gAtt = Instance.new("Attachment")
				gAtt.Parent = hrp
				gForce = Instance.new("VectorForce")
				gForce.Attachment0, gForce.RelativeTo, gForce.ApplyAtCenterOfMass = gAtt, Enum.ActuatorRelativeTo.World, true
				gForce.Parent = hrp
			end
			gForce.Force = Vector3.new(0, hrp.AssemblyMass * (workspace.Gravity - f.o.grav), 0)
		end }

	---------------------------------------------------------------- extras
	kit.section("Extras")

	local bhSpeed, bhAir
	kit.feature{ name = "Bunny Hop",
		opts = {
			{ t = "slider", key = "speed", name = "Max Speed", min = 16, max = 150, def = 60 },
			{ t = "slider", key = "gain", name = "Gain", min = 0, max = 10, def = 3 },
		},
		toggle = function() bhSpeed, bhAir = nil, false end,
		pre = function(f, dt) -- hold Space: jump on landing, gain speed on every hop
			local _, hum, hrp = char()
			if not hum or fly.active then return end
			if not (UIS:IsKeyDown(Enum.KeyCode.Space) or hum.Jump) then
				bhSpeed, bhAir = nil, false
				return
			end
			bhSpeed = bhSpeed or math.max(hum.WalkSpeed, 16)
			if hum.FloorMaterial ~= Enum.Material.Air then
				if bhAir then
					bhAir = false
					bhSpeed = bhSpeed + f.o.gain
				end
				hum:ChangeState(Enum.HumanoidStateType.Jumping)
			else
				bhAir = true
			end
			bhSpeed = math.min(bhSpeed, f.o.speed)
			local md = hum.MoveDirection
			if md.Magnitude > 0.1 then
				local v = hrp.AssemblyLinearVelocity
				local flat = Vector3.new(v.X, 0, v.Z):Lerp(md.Unit * bhSpeed, 1 - math.exp(-10 * dt))
				hrp.AssemblyLinearVelocity = Vector3.new(flat.X, v.Y, flat.Z)
			end
		end }

	kit.feature{ name = "No Clip", key = Enum.KeyCode.N,
		pre = function(f) -- collisions are reset every physics step, so this runs before it
			local c = char()
			if not c then return end
			for _, d in ipairs(c:GetDescendants()) do
				if d:IsA("BasePart") and d.CanCollide then kit.set(f, d, "CanCollide", false) end
			end
		end }

	kit.feature{ name = "Spider Man", -- walk into a wall and climb it
		step = function()
			local c, hum, hrp = char()
			if not hum or hum.MoveDirection.Magnitude <= 0.1 then return end
			rayParams.FilterDescendantsInstances = { c }
			local res = workspace:Raycast(hrp.Position, hum.MoveDirection.Unit * 3, rayParams)
			if res and res.Instance.CanCollide then
				hrp.AssemblyLinearVelocity = Vector3.new(0, 40, 0) - res.Normal * 4
				hum:ChangeState(Enum.HumanoidStateType.Climbing)
			end
		end }

	kit.feature{ name = "Float",
		opts = { { t = "slider", key = "height", name = "Height", min = 0, max = 30, def = 6 } },
		step = function(f)
			local _, hum = char()
			if hum then kit.set(f, hum, "HipHeight", f.o.height) end
		end }

	local ctp = kit.feature{ name = "Click Teleport", key = Enum.KeyCode.LeftControl, mode = "Hold" } -- hold key + click
	kit.connect(UIS.InputBegan, function(input, processed)
		if processed or not ctp.active or input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
		local c, _, hrp = char()
		if not hrp then return end
		local m = UIS:GetMouseLocation()
		local ray = workspace.CurrentCamera:ViewportPointToRay(m.X, m.Y)
		rayParams.FilterDescendantsInstances = { c }
		local res = workspace:Raycast(ray.Origin, ray.Direction * 2000, rayParams)
		if res then hrp.CFrame = CFrame.new(res.Position + Vector3.new(0, 3, 0)) end
	end)

	local safe -- last grounded spot; used when you drop close to the void kill height
	kit.feature{ name = "Anti Void",
		toggle = function() safe = nil end,
		step = function()
			local _, hum, hrp = char()
			if not hum then return end
			if hrp.Position.Y < workspace.FallenPartsDestroyHeight + 60 then
				if safe then
					hrp.CFrame = safe
					hrp.AssemblyLinearVelocity = Vector3.zero
				end
			elseif hum.FloorMaterial ~= Enum.Material.Air then
				safe = hrp.CFrame + Vector3.new(0, 3, 0)
			end
		end }

	---------------------------------------------------------------- zee hood
	kit.section("Zee Hood")

	local function movementFolder(c) -- <char>.BodyEffects.Movement, also looked up in workspace.Players
		local be = c:FindFirstChild("BodyEffects")
		if not be then
			local folder = workspace:FindFirstChild("Players")
			local m = folder and folder:FindFirstChild(c.Name)
			be = m and m:FindFirstChild("BodyEffects")
		end
		return be, be and be:FindFirstChild("Movement")
	end

	local function noSlow(f)
		local c, hum = char()
		if not hum then return end
		local be, mv = movementFolder(c)
		if mv then
			for _, k in ipairs(mv:GetChildren()) do
				if k.Name ~= "NoJumping" then pcall(k.Destroy, k) end
			end
		end
		local ko = be and be:FindFirstChild("K.O")
		if ko and ko:IsA("BoolValue") and ko.Value then return end -- knocked out players stay slow
		if hum.WalkSpeed < f.o.speed then hum.WalkSpeed = f.o.speed end
	end
	kit.feature{ name = "No Slowdown",
		opts = { { t = "slider", key = "speed", name = "Speed", min = 8, max = 60, def = 16 } },
		step = noSlow, pre = noSlow }

	-- blocks the game's own writes of a lower JumpPower (only when the executor can hook metamethods).
	-- The hook cannot be removed again: after unloading it is a pass-through (jumpFloor = nil).
	local jumpFloor, hooked
	local function installHook()
		if hooked then return end
		hooked = true
		pcall(function()
			local old
			old = hookmetamethod(game, "__newindex", newcclosure(function(self, k, v)
				if jumpFloor and k == "JumpPower" and type(v) == "number" and v < jumpFloor
					and typeof(self) == "Instance" and self:IsA("Humanoid") and not (checkcaller and checkcaller()) then
					v = jumpFloor
				end
				return old(self, k, v)
			end))
		end)
	end
	local function noJumpCd(f)
		local c, hum = char()
		if not hum then return end
		local _, mv = movementFolder(c)
		local nj = mv and mv:FindFirstChild("NoJumping")
		if nj then pcall(nj.Destroy, nj) end
		if not hum:GetStateEnabled(Enum.HumanoidStateType.Jumping) then
			hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
		end
		jumpFloor = jump.active and math.min(f.o.power, jump.o.power) or f.o.power
		if hum.UseJumpPower then
			if hum.JumpPower < jumpFloor then hum.JumpPower = jumpFloor end
		else
			local need = jumpFloor * jumpFloor / (2 * workspace.Gravity)
			if hum.JumpHeight < need then hum.JumpHeight = need end
		end
	end
	kit.feature{ name = "No Jump Cooldown",
		opts = { { t = "slider", key = "power", name = "Power", min = 20, max = 150, def = 50 } },
		toggle = function(_, on)
			if on then installHook() else jumpFloor = nil end
		end,
		step = noJumpCd, pre = noJumpCd }

	kit.done()
end
