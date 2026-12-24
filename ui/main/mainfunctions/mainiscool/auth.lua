--[[
    Frost Client - key system (run THIS file; it runs loader.lua after a successful login)
    Same layout and theme as ui.lua.
]]
if not game:IsLoaded() then game.Loaded:Wait() end

-- ====== SETTINGS ======
local API_URL = "https://frostclientauth.vercel.app"
local LOADER_URL = "https://raw.githubusercontent.com/rreruinz/FrostClient/main/ui/extras/main/mainfunctions/loader.lua"
local CLICK_SOUND = "rbxassetid://15675059323"
local WINDOW = Vector2.new(460, 320)

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

if env.FrostLoading or playerGui:FindFirstChild("FrostAuth") then return end
if playerGui:FindFirstChild("FrostClient") then return warn("Frost: already loaded") end

-- ====== THEME + HELPERS ======
local rgb, px, sc, u2 = Color3.fromRGB, UDim2.fromOffset, UDim2.fromScale, UDim2.new
local MID, WHITE = Vector2.new(0.5, 0.5), Color3.new(1, 1, 1)
local QUINT, BACK = Enum.EasingStyle.Quint, Enum.EasingStyle.Back
local Theme = {
    Background = rgb(24, 28, 36), Sidebar = rgb(29, 34, 43), Surface = rgb(34, 40, 50),
    SurfaceHi = rgb(43, 50, 63), Stroke = rgb(56, 65, 80), Text = rgb(222, 228, 235), Muted = rgb(139, 149, 165),
    Accent = rgb(132, 177, 168), Bad = rgb(228, 122, 122),
    Light = rgb(154, 203, 207), Mid = rgb(124, 171, 180), Dim = rgb(91, 125, 139),
    Font = Enum.Font.Gotham, Bold = Enum.Font.GothamMedium,
}

local function tween(obj, props, time, style)
    TweenService:Create(obj, TweenInfo.new(time or 0.16, style or Enum.EasingStyle.Quad), props):Play()
end
local function create(class, props, children)
    local inst = Instance.new(class)
    for k, v in pairs(props) do
        if k ~= "Parent" then inst[k] = v end
    end
    for _, child in ipairs(children or {}) do child.Parent = inst end
    inst.Parent = props.Parent
    return inst
end
local function frame(props, children)
    props.BorderSizePixel = 0
    if not props.BackgroundColor3 then props.BackgroundTransparency = 1 end
    return create("Frame", props, children)
end
local function corner(r) return create("UICorner", { CornerRadius = UDim.new(0, r or 8) }) end
local function round() return create("UICorner", { CornerRadius = UDim.new(1, 0) }) end
local function text(props)
    props.BackgroundTransparency = 1
    props.Font = props.Font or Theme.Font
    props.TextSize = props.TextSize or 13
    props.TextColor3 = props.TextColor3 or Theme.Text
    props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
    return create("TextLabel", props)
end

local click = create("Sound", { SoundId = CLICK_SOUND, Volume = 0.5, Parent = SoundService })
local function clickable(props, children)
    props.Text, props.AutoButtonColor, props.BorderSizePixel = props.Text or "", false, 0
    props.Font = props.Font or Theme.Font
    props.TextSize = props.TextSize or 13
    props.TextColor3 = props.TextColor3 or Theme.Text
    if not props.BackgroundColor3 then props.BackgroundTransparency = 1 end
    local b = create("TextButton", props, children)
    b.MouseButton1Click:Connect(function() SoundService:PlayLocalSound(click) end)
    return b
end

local function buildLogo(parent, size) -- the menu's two-tone snowflake
    local box = frame({ Size = px(540, 540), AnchorPoint = MID, Position = sc(0.5, 0.5), Parent = parent },
        { create("UIScale", { Scale = size / 540 }) })
    local function block(x, y, w, h, rotation, color)
        frame({ BackgroundColor3 = color, AnchorPoint = MID, Position = px(270 + x, 270 + y),
            Size = px(w, h), Rotation = rotation, Parent = box }, { corner(5) })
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
    arm(-90, Theme.Dim, 58, 0, true); arm(90, Theme.Dim, 58, 0, true)
    arm(-30, Theme.Light, 40, 8); arm(30, Theme.Light, 40, -8)
    arm(-150, Theme.Mid, 40, 8); arm(150, Theme.Dim, 40, -8)
    block(32, 0, 34, 48, 0, Theme.Light)
    block(-32, -12, 34, 24, 0, Theme.Mid)
    block(-32, 12, 34, 24, 0, Theme.Dim)
end

-- ====== WINDOW ======
local screen = create("ScreenGui", { Name = "FrostAuth", ResetOnSpawn = false, IgnoreGuiInset = true,
    DisplayOrder = 1001, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local blur = create("BlurEffect", { Name = "FrostAuthBlur", Size = 0, Parent = Lighting })
local snow = frame({ Size = sc(1, 1), Parent = screen })
local random, flakes, connections = Random.new(), {}, {}
for i = 1, 90 do
    local size = random:NextInteger(2, 7)
    local gui = frame({ BackgroundColor3 = WHITE, BackgroundTransparency = 0.6 - size * 0.07,
        Size = px(size, size), Parent = snow }, { round() })
    flakes[i] = { gui = gui, x = random:NextNumber(), y = random:NextNumber(),
        speed = 0.02 + size * 0.012, sway = random:NextNumber(4, 18), phase = random:NextNumber(0, 6.28) }
end
table.insert(connections, RunService.RenderStepped:Connect(function(dt)
    for _, f in ipairs(flakes) do
        f.y += f.speed * dt
        if f.y > 1.02 then f.y, f.x = -0.02, random:NextNumber() end
        f.gui.Position = u2(f.x, math.sin(os.clock() + f.phase) * f.sway, f.y, 0)
    end
end))

local camera = workspace.CurrentCamera
local view = camera and camera.ViewportSize or Vector2.new(1280, 720)
local fit = math.min(1, (view.X - 20) / WINDOW.X, (view.Y - 20) / WINDOW.Y)
local scale = create("UIScale", { Scale = fit * 0.88 })
local main = create("CanvasGroup", { BackgroundColor3 = Theme.Background, BorderSizePixel = 0,
    GroupTransparency = 1, AnchorPoint = MID, Position = sc(0.5, 0.5), Size = px(WINDOW.X, WINDOW.Y),
    Parent = screen }, { corner(10), scale, create("UIStroke", { Color = Theme.Stroke, Transparency = 0.3 }) })

-- sidebar
local sidebar = frame({ BackgroundColor3 = Theme.Sidebar, Position = px(6, 6), Size = u2(0, 144, 1, -12),
    Parent = main }, { corner() })
local brand = frame({ Size = u2(1, 0, 0, 56), Active = true, Parent = sidebar })
buildLogo(frame({ Size = px(40, 40), Position = px(9, 8), Parent = brand }), 40)
text({ Text = "Frost Client", Font = Theme.Bold, Position = px(57, 0), Size = u2(1, -57, 1, 0), Parent = brand })

local footer = frame({ Position = u2(0, 0, 1, -54), Size = u2(1, 0, 0, 54), Parent = sidebar })
local avatar = create("ImageLabel", { BackgroundColor3 = Theme.SurfaceHi, BorderSizePixel = 0,
    Size = px(34, 34), Position = px(9, 10), Parent = footer }, { round() })
task.spawn(function()
    local ok, image = pcall(Players.GetUserThumbnailAsync, Players, player.UserId,
        Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
    if ok then avatar.Image = image end
end)
text({ Text = player.DisplayName, Font = Theme.Bold, TextTruncate = Enum.TextTruncate.AtEnd,
    Position = px(50, 12), Size = u2(1, -54, 0, 15), Parent = footer })
text({ Text = "@" .. player.Name, TextSize = 11, TextColor3 = Theme.Muted,
    TextTruncate = Enum.TextTruncate.AtEnd, Position = px(50, 28), Size = u2(1, -54, 0, 15), Parent = footer })

-- header + panel
local drag = frame({ Position = px(156, 0), Size = u2(1, -196, 0, 56), Active = true, Parent = main })
local title = text({ Text = "Welcome back", Font = Theme.Bold, TextSize = 17,
    Position = px(160, 14), Size = px(250, 20), Parent = main })
local subtitle = text({ Text = "Log in to continue", TextSize = 12, TextColor3 = Theme.Muted,
    Position = px(160, 36), Size = px(250, 16), Parent = main })
local close = clickable({ Text = "✕", TextColor3 = Theme.Muted, BackgroundColor3 = Theme.SurfaceHi,
    BackgroundTransparency = 1, Position = u2(1, -36, 0, 10), Size = px(26, 26), Parent = main }, { corner(6) })
close.MouseEnter:Connect(function() tween(close, { BackgroundTransparency = 0, TextColor3 = Theme.Text }) end)
close.MouseLeave:Connect(function() tween(close, { BackgroundTransparency = 1, TextColor3 = Theme.Muted }) end)

local panel = frame({ BackgroundColor3 = Theme.Sidebar, Position = px(156, 62), Size = px(298, 252),
    Parent = main }, { corner() })
local heading = text({ Text = "Account", TextSize = 12, TextColor3 = Theme.Muted,
    Position = px(10, 10), Size = px(200, 16), Parent = panel })

local function field(placeholder, y, secret)
    local row = frame({ BackgroundColor3 = Theme.SurfaceHi, Position = px(10, y), Size = u2(1, -20, 0, 32),
        Parent = panel }, { corner(6) })
    local outline = create("UIStroke", { Color = Theme.Accent, Transparency = 1, Parent = row })
    local box = create("TextBox", { BackgroundTransparency = 1, Position = px(10, 0),
        Size = u2(1, secret and -60 or -20, 1, 0), Text = "", PlaceholderText = secret and "" or placeholder,
        PlaceholderColor3 = Theme.Muted, ClearTextOnFocus = false, ClipsDescendants = true,
        Font = Theme.Font, TextSize = 13, TextColor3 = Theme.Text,
        TextXAlignment = Enum.TextXAlignment.Left, Parent = row })
    box.Focused:Connect(function() tween(outline, { Transparency = 0.3 }) end)
    box.FocusLost:Connect(function() tween(outline, { Transparency = 1 }) end)
    if secret then -- dots over the hidden text, with a Show / Hide switch
        local hidden = true
        local mask = text({ Position = px(10, 0), Size = u2(1, -60, 1, 0), ClipsDescendants = true, Parent = row })
        local toggle = clickable({ Text = "Show", TextSize = 11, TextColor3 = Theme.Muted,
            Position = u2(1, -46, 0, 0), Size = u2(0, 40, 1, 0), Parent = row })
        local function refresh()
            local count = utf8.len(box.Text) or #box.Text
            box.TextTransparency = hidden and 1 or 0
            mask.Visible = hidden or count == 0
            mask.Text = count == 0 and placeholder or string.rep("•", count)
            mask.TextColor3 = count == 0 and Theme.Muted or Theme.Text
            toggle.Text = hidden and "Show" or "Hide"
        end
        box:GetPropertyChangedSignal("Text"):Connect(refresh)
        toggle.MouseButton1Click:Connect(function() hidden = not hidden; refresh() end)
        refresh()
    end
    return box, row
end
local userBox = field("Username", 32, false)
local passBox = field("Password", 70, true)
local keyBox, keyRow = field("License key", 108, false)
keyRow.Visible = false

local status = text({ Text = "", TextSize = 12, TextColor3 = Theme.Bad, TextWrapped = true,
    Position = px(10, 164), Size = u2(1, -20, 0, 36), Parent = panel })
local submit = clickable({ Text = "Log in", Font = Theme.Bold, TextColor3 = Theme.Background,
    BackgroundColor3 = Theme.Accent, Position = u2(0, 10, 1, -44), Size = u2(1, -20, 0, 34),
    ClipsDescendants = true, Parent = panel }, { corner(6) })
local press = create("UIScale", { Parent = submit })
submit.MouseEnter:Connect(function() tween(submit, { BackgroundColor3 = Theme.Light }) end)
submit.MouseLeave:Connect(function()
    tween(submit, { BackgroundColor3 = Theme.Accent })
    tween(press, { Scale = 1 })
end)
submit.MouseButton1Down:Connect(function() tween(press, { Scale = 0.95 }, 0.08) end)
submit.MouseButton1Up:Connect(function() tween(press, { Scale = 1 }, 0.3, BACK) end)

-- ====== TABS ======
local mode, busy, result = "Login", false, nil
local pill = frame({ BackgroundColor3 = Theme.SurfaceHi, Position = px(6, 62), Size = u2(1, -12, 0, 40),
    Parent = sidebar }, { corner() })
local tabs = {}
local function setStatus(message, good)
    status.Text, status.TextColor3 = message or "", good and Theme.Accent or Theme.Bad
end
local function setMode(new)
    if busy or new == mode then return end
    mode = new
    local signup = mode == "Signup"
    keyRow.Visible = signup
    title.Text = signup and "Create account" or "Welcome back"
    subtitle.Text = signup and "Redeem your license key" or "Log in to continue"
    submit.Text = signup and "Create account" or "Log in"
    setStatus("")
    tween(pill, { Position = px(6, signup and 106 or 62) }, 0.34, QUINT)
    for name, label in pairs(tabs) do
        tween(label, { TextColor3 = name == mode and Theme.Text or Theme.Muted })
    end
    panel.Position = px(156, 84)
    tween(panel, { Position = px(156, 62) }, 0.34, QUINT)
end
for i, info in ipairs({ { "Login", "Log in", "→" }, { "Signup", "Sign up", "+" } }) do
    local tab = clickable({ Position = px(6, 62 + (i - 1) * 44), Size = u2(1, -12, 0, 40), ZIndex = 2,
        Parent = sidebar })
    text({ Text = info[3], Font = Theme.Bold, TextSize = 18, TextColor3 = Theme.Accent,
        TextXAlignment = Enum.TextXAlignment.Center, Position = px(8, 0), Size = u2(0, 24, 1, 0), Parent = tab })
    local label = text({ Text = info[2], Font = Theme.Bold, TextColor3 = i == 1 and Theme.Text or Theme.Muted,
        Position = px(42, 0), Size = u2(1, -46, 1, 0), Parent = tab })
    tabs[info[1]] = label
    tab.MouseEnter:Connect(function() tween(label, { Position = px(46, 0) }) end)
    tab.MouseLeave:Connect(function() tween(label, { Position = px(42, 0) }) end)
    tab.MouseButton1Click:Connect(function() setMode(info[1]) end)
end

-- ====== DRAGGING ======
local dragFrom, startPos
local function isPress(input)
    return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end
for _, handle in ipairs({ brand, drag }) do
    handle.InputBegan:Connect(function(input)
        if isPress(input) then dragFrom, startPos = input.Position, main.Position end
    end)
end
table.insert(connections, UserInputService.InputChanged:Connect(function(input)
    local kind = input.UserInputType
    if dragFrom and (kind == Enum.UserInputType.MouseMovement or kind == Enum.UserInputType.Touch) then
        main.Position = startPos + px(input.Position.X - dragFrom.X, input.Position.Y - dragFrom.Y)
    end
end))
table.insert(connections, UserInputService.InputEnded:Connect(function(input)
    if isPress(input) then dragFrom = nil end
end))

-- ====== SERVER ======
local function getHwid()
    for _, name in ipairs({ "gethwid", "get_hwid", "GetHWID" }) do
        if type(env[name]) == "function" then
            local ok, value = pcall(env[name])
            if ok and type(value) == "string" and #value >= 8 then return value end
        end
    end
    local ok, id = pcall(function() return game:GetService("RbxAnalyticsService"):GetClientId() end)
    if ok and type(id) == "string" and #id >= 8 then return "rbx:" .. id end
end

local function post(path, payload)
    local send = request or http_request or (syn and syn.request) or (http and http.request)
        or (fluxus and fluxus.request)
    if not send then return nil, "Your executor has no HTTP request function" end
    local ok, response = pcall(send, { Url = API_URL .. path, Method = "POST",
        Headers = { ["Content-Type"] = "application/json" }, Body = HttpService:JSONEncode(payload) })
    if not ok or type(response) ~= "table" then return nil, "Could not reach the server" end
    local decoded
    ok, decoded = pcall(HttpService.JSONDecode, HttpService, response.Body or "")
    if not ok or type(decoded) ~= "table" then
        return nil, "Bad answer from the server (HTTP " .. tostring(response.StatusCode) .. ")"
    end
    if not decoded.ok then return nil, decoded.message or decoded.error or "Request failed" end
    return decoded
end

-- ====== SUBMIT + CLOSE ======
local finished = Instance.new("BindableEvent")
local done = false
local function finish(info)
    if done then return end
    done, result = true, info
    tween(main, { GroupTransparency = 1 }, 0.25)
    tween(scale, { Scale = fit * 0.9 }, 0.25)
    for _, f in ipairs(flakes) do tween(f.gui, { BackgroundTransparency = 1 }, 0.25) end
    tween(blur, { Size = 0 }, 0.25)
    task.delay(0.27, function()
        for _, c in ipairs(connections) do c:Disconnect() end
        screen:Destroy()
        blur:Destroy()
        finished:Fire()
    end)
end
close.MouseButton1Click:Connect(function() finish(nil) end)

local function trim(value) return (value:gsub("^%s+", ""):gsub("%s+$", "")) end
local function attempt()
    if busy or done then return end
    local username, password, key = trim(userBox.Text), passBox.Text, trim(keyBox.Text)
    if username == "" or password == "" then return setStatus("Enter your username and password") end
    if mode == "Signup" and key == "" then return setStatus("Enter your license key") end
    local hwid = getHwid()
    if not hwid then return setStatus("Could not read your HWID") end

    busy, submit.Text = true, "Please wait..."
    setStatus("")
    task.spawn(function()
        local ok, err = pcall(function()
            if mode == "Signup" then
                local made, problem = post("/api/register",
                    { username = username, password = password, key = key, hwid = hwid })
                if not made then return setStatus(problem) end
            end
            local info, problem = post("/api/login", { username = username, password = password, hwid = hwid })
            if not info then return setStatus(problem) end
            setStatus("Welcome, " .. tostring(info.username), true)
            task.wait(0.6)
            finish(info)
        end)
        if not ok then
            warn("Frost: auth error: " .. tostring(err))
            setStatus("Unexpected error (see console)")
        end
        busy = false
        submit.Text = mode == "Signup" and "Create account" or "Log in"
    end)
end
submit.MouseButton1Click:Connect(attempt)
for _, box in ipairs({ userBox, passBox, keyBox }) do
    box.FocusLost:Connect(function(enter) if enter then attempt() end end)
end

-- ====== SHOW, WAIT, THEN RUN THE LOADER ======
screen.Parent = playerGui
tween(blur, { Size = 12 }, 0.4)
tween(main, { GroupTransparency = 0 }, 0.35)
tween(scale, { Scale = fit }, 0.45, BACK)

finished.Event:Wait()
finished:Destroy()
task.delay(2, function() click:Destroy() end)
if not result then return end
env.FrostUser = result.username

local ok, err = pcall(function()
    local chunk, problem = loadstring(game:HttpGet(LOADER_URL), "=loader")
    if not chunk then error(problem, 0) end
    chunk()
end)
if not ok then warn("Frost: could not start loader: " .. tostring(err)) end
