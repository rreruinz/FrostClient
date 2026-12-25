--[[
    Frost Client - loader (main entry point)
    ui/extras/main/mainfunctions/loader.lua

    Downloads and compiles every module first, then starts ui.lua with them.
    ui.lua is required. Any other module that fails is skipped with a warning.
]]

if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

local BASE = "https://raw.githubusercontent.com/rreruinz/FrostClient/main/"
local UI_PATH = "ui/extras/main/mainfunctions/ui.lua"
local TRIES = 3
local TIMEOUT = 30 -- seconds for all downloads

-- { group, name, path }
local FILES = {
    { "core", "ui", UI_PATH },
    { "ui", "playerlist", "ui/players/playerlist.lua" },
    { "ui", "watermark", "ui/watermark.lua" },
    { "ui", "keybind", "ui/keybind.lua" },
    { "ui", "topbar", "ui/topbar.lua" },
    { "ui", "notfication", "ui/extras/notfication.lua" },
    { "ui", "moddetection", "ui/main/mainfunctions/moddetection.lua" },
}
for _, tab in ipairs({ "combat", "visuals", "world", "misc", "rage" }) do
    for i = 1, 2 do
        table.insert(FILES, { "tabs", tab .. i, "tabs/" .. tab .. "/" .. tab .. i .. ".lua" })
    end
end

if env.FrostLoading then return end
if playerGui:FindFirstChild("FrostClient") then return warn("Frost: already loaded") end
env.FrostLoading = true

-- ====== LOADING CARD (same Dark theme + snowflake as the menu) ======
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")

local rgb = Color3.fromRGB
local C = {
    Background = rgb(24, 28, 36), Surface = rgb(34, 40, 50), SurfaceHi = rgb(43, 50, 63), Stroke = rgb(56, 65, 80),
    Text = rgb(222, 228, 235), Muted = rgb(139, 149, 165), Accent = rgb(132, 177, 168), AccentDim = rgb(70, 108, 106),
    Light = rgb(154, 203, 207), Mid = rgb(124, 171, 180), Dim = rgb(91, 125, 139), Bad = rgb(228, 122, 122),
}
local MID = Vector2.new(0.5, 0.5)
local MIN_TIME = 1.4 -- seconds the card stays up, so it never just flashes

local function make(class, props)
    local inst = Instance.new(class)
    for k, v in pairs(props) do
        if k ~= "Parent" then inst[k] = v end
    end
    inst.Parent = props.Parent
    return inst
end
local function frame(props)
    props.BorderSizePixel = 0
    return make("Frame", props)
end
local function corner(parent, r) make("UICorner", { CornerRadius = r and UDim.new(0, r) or UDim.new(1, 0), Parent = parent }) end
local function tween(obj, props, time, style)
    TweenService:Create(obj, TweenInfo.new(time, style or Enum.EasingStyle.Quint), props):Play()
end

local screen, card, cardScale, status, percent, bar, blur, snow, logo, renderer, title
local morphed, closing = false, false

local function buildLogo(parent, size) -- the menu's two-tone snowflake
    local box = frame({ BackgroundTransparency = 1, Size = UDim2.fromOffset(540, 540), AnchorPoint = MID,
        Position = UDim2.fromScale(0.5, 0.5), Parent = parent })
    make("UIScale", { Scale = size / 540, Parent = box })
    local function block(x, y, w, h, rotation, color)
        corner(frame({ BackgroundColor3 = color, AnchorPoint = MID, Position = UDim2.fromOffset(270 + x, 270 + y),
            Size = UDim2.fromOffset(w, h), Rotation = rotation, Parent = box }), 5)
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
    arm(-90, C.Dim, 58, 0, true); arm(90, C.Dim, 58, 0, true)
    arm(-30, C.Light, 40, 8); arm(30, C.Light, 40, -8)
    arm(-150, C.Mid, 40, 8); arm(150, C.Dim, 40, -8)
    block(32, 0, 34, 48, 0, C.Light)
    block(-32, -12, 34, 24, 0, C.Mid)
    block(-32, 12, 34, 24, 0, C.Dim)
    return box
end

local function open()
    screen = make("ScreenGui", { Name = "FrostLoader", ResetOnSpawn = false, IgnoreGuiInset = true,
        DisplayOrder = 1000, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
    blur = make("BlurEffect", { Name = "FrostLoaderBlur", Size = 0, Parent = Lighting })
    snow = frame({ BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = screen })

    local random, flakes = Random.new(), {}
    for i = 1, 60 do
        local size = random:NextInteger(2, 6)
        local dot = frame({ BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 0.65 - size * 0.06,
            Size = UDim2.fromOffset(size, size), Parent = snow })
        corner(dot)
        flakes[i] = { gui = dot, x = random:NextNumber(), y = random:NextNumber(), speed = 0.02 + size * 0.012 }
    end

    card = make("CanvasGroup", { BackgroundColor3 = C.Background, BorderSizePixel = 0, GroupTransparency = 1,
        AnchorPoint = MID, Position = UDim2.new(0.5, 0, 0.5, 18), Size = UDim2.fromOffset(300, 196), Parent = screen })
    corner(card, 12)
    make("UIStroke", { Color = C.Stroke, Transparency = 0.3, Parent = card })
    cardScale = make("UIScale", { Scale = 0.9, Parent = card })

    local holder = frame({ BackgroundTransparency = 1, AnchorPoint = MID, Position = UDim2.new(0.5, 0, 0, 56),
        Size = UDim2.fromOffset(64, 64), Parent = card })
    logo = buildLogo(holder, 64)

    local function label(value, y, font, size, color, align)
        return make("TextLabel", { BackgroundTransparency = 1, Text = value, Font = font, TextSize = size,
            TextColor3 = color, TextXAlignment = align or Enum.TextXAlignment.Center,
            Position = UDim2.fromOffset(20, y), Size = UDim2.new(1, -40, 0, 18), Parent = card })
    end
    title = label("Frost Client", 100, Enum.Font.GothamMedium, 17, C.Text)
    title.AnchorPoint, title.Position, title.Size = MID, UDim2.fromOffset(150, 109), UDim2.fromOffset(120, 18)
    status = label("Starting...", 142, Enum.Font.Gotham, 12, C.Muted, Enum.TextXAlignment.Left)
    percent = label("0%", 142, Enum.Font.GothamMedium, 12, C.Accent, Enum.TextXAlignment.Right)

    local track = frame({ BackgroundColor3 = C.SurfaceHi, Position = UDim2.fromOffset(20, 168),
        Size = UDim2.new(1, -40, 0, 6), Parent = card })
    corner(track)
    bar = frame({ BackgroundColor3 = Color3.new(1, 1, 1), Size = UDim2.fromScale(0, 1), Parent = track })
    corner(bar)
    make("UIGradient", { Color = ColorSequence.new(C.AccentDim, C.Light), Parent = bar })

    renderer = RunService.RenderStepped:Connect(function(dt)
        logo.Rotation = (logo.Rotation + dt * 40) % 360
        percent.Text = math.floor(bar.Size.X.Scale * 100 + 0.5) .. "%" -- counts up with the bar
        for _, f in ipairs(flakes) do
            f.y += f.speed * dt
            if f.y > 1.02 then f.y, f.x = -0.02, random:NextNumber() end
            f.gui.Position = UDim2.fromScale(f.x, f.y)
        end
    end)

    screen.Parent = playerGui
    tween(blur, { Size = 14 }, 0.4)
    tween(card, { GroupTransparency = 0, Position = UDim2.fromScale(0.5, 0.5) }, 0.45)
    tween(cardScale, { Scale = 1 }, 0.5, Enum.EasingStyle.Back)
end

local function progress(message, alpha)
    if status then status.Text = message end
    if bar then tween(bar, { Size = UDim2.fromScale(alpha, 1) }, 0.35) end
end

local function close()
    if not screen or closing then return end
    closing = true
    if card then
        if morphed then -- the real menu is underneath, so fade in place
            tween(card, { GroupTransparency = 1 }, 0.3)
        else
            tween(card, { GroupTransparency = 1, Position = UDim2.new(0.5, 0, 0.5, -14) }, 0.3)
            tween(cardScale, { Scale = 0.94 }, 0.3)
        end
    end
    if snow then
        for _, dot in ipairs(snow:GetChildren()) do tween(dot, { BackgroundTransparency = 1 }, 0.3) end
    end
    if blur then tween(blur, { Size = 0 }, 0.3) end
    task.wait(0.32)
    if renderer then renderer:Disconnect() end
    if blur then blur:Destroy() end
    screen:Destroy()
    screen = nil
end

-- the card grows into the menu's window: logo and name fly to the sidebar
local function morph(window, s)
    if not card then return false end
    local TIME = 0.6
    local holder = logo.Parent
    renderer:Disconnect()
    for _, child in ipairs(card:GetChildren()) do
        if child:IsA("TextLabel") and child ~= title then
            tween(child, { TextTransparency = 1 }, 0.2)
        elseif child:IsA("Frame") and child ~= holder then -- progress bar
            tween(child, { BackgroundTransparency = 1 }, 0.2)
            tween(child:FindFirstChildOfClass("Frame"), { BackgroundTransparency = 1 }, 0.2)
        end
    end
    for _, dot in ipairs(snow:GetChildren()) do tween(dot, { BackgroundTransparency = 1 }, TIME) end

    local side = frame({ BackgroundColor3 = rgb(29, 34, 43), BackgroundTransparency = 1, ZIndex = 0,
        Position = UDim2.fromOffset(6 * s, 6 * s), Size = UDim2.fromOffset(144 * s, (window.Y - 12) * s), Parent = card })
    corner(side, 8 * s)

    local nameWidth = title.TextBounds.X * 13 / 17 * s
    title.Size = UDim2.fromOffset(title.TextBounds.X, 18)
    tween(card, { Size = UDim2.fromOffset(window.X * s, window.Y * s) }, TIME)
    tween(cardScale, { Scale = 1 }, TIME)
    tween(card:FindFirstChildOfClass("UICorner"), { CornerRadius = UDim.new(0, 10 * s) }, TIME)
    tween(holder, { Position = UDim2.fromOffset(35 * s, 34 * s), Size = UDim2.fromOffset(40 * s, 40 * s) }, TIME)
    tween(logo:FindFirstChildOfClass("UIScale"), { Scale = 40 * s / 540 }, TIME)
    tween(logo, { Rotation = logo.Rotation > 180 and 360 or 0 }, TIME)
    tween(title, { Position = UDim2.fromOffset(63 * s + nameWidth / 2, 34 * s),
        Size = UDim2.fromOffset(nameWidth, 18), TextSize = math.floor(13 * s + 0.5) }, TIME)
    tween(side, { BackgroundTransparency = 0 }, TIME)
    task.wait(TIME)
    morphed = true
    return true
end

local started = os.clock()
local opened, openErr = pcall(open)
if not opened then warn("Frost: loading card failed: " .. tostring(openErr)) end

-- ====== DOWNLOAD + COMPILE ======
local function fetch(url)
    for attempt = 1, TRIES do
        local ok, body = pcall(function() return game:HttpGet(url) end)
        if ok and type(body) == "string" and body ~= "" and not body:match("^404") then return body end
        if attempt < TRIES then task.wait(attempt) end
    end
end

local function load()
    local chunks, done = {}, 0
    for _, file in ipairs(FILES) do
        task.spawn(function()
            local name, path = file[2], file[3]
            local source = fetch(BASE .. path)
            if source then
                local chunk, err = loadstring(source, "=" .. name)
                if chunk then
                    chunks[name] = chunk
                else
                    warn("Frost: " .. path .. " failed to compile: " .. tostring(err))
                end
            else
                warn("Frost: could not download " .. path)
            end
            done += 1
            progress("Downloading " .. name .. "  (" .. done .. "/" .. #FILES .. ")", done / #FILES * 0.9)
        end)
    end

    local deadline = os.clock() + TIMEOUT
    while done < #FILES and os.clock() < deadline do task.wait(0.05) end
    if done < #FILES then warn("Frost: timed out, continuing with what downloaded") end
    if not chunks.ui then error("Frost: ui.lua did not load", 0) end

    local modules = { ui = {}, tabs = {} }
    for _, file in ipairs(FILES) do
        local group, name = file[1], file[2]
        local chunk = chunks[name]
        if chunk and group == "tabs" then
            modules.tabs[name] = chunk -- run by ui.lua once its panel exists
        elseif chunk and group == "ui" then
            local ok, factory = pcall(chunk)
            if ok and type(factory) == "function" then
                modules.ui[name] = factory
            else
                warn("Frost: " .. name .. " is empty or errored: " .. tostring(factory))
            end
        end
    end

    progress("Ready", 1)
    task.wait(math.max(0.5, MIN_TIME - (os.clock() - started)))

    modules.morph, modules.reveal = morph, close
    local ok, err = pcall(chunks.ui, modules)
    if not ok then
        if modules.cleanup then pcall(modules.cleanup) end -- remove the half-built UI
        error("Frost: ui.lua errored: " .. tostring(err), 0)
    end
end

local ok, err = pcall(load)
env.FrostLoading = nil
if not ok and status and not morphed then
    status.Text, status.TextColor3 = "Failed to load (see console)", C.Bad
    task.wait(2)
end
if not (ok and morphed) then close() end -- after a morph, reveal() already closes it
if not ok then error(err, 0) end
