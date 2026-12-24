--[[
    Frost Client - auth.lua (run THIS file; it runs loader.lua after a successful login)
    Standalone: has its own copy of the loader's theme, snowflake logo and helpers.
]]

if not game:IsLoaded() then game.Loaded:Wait() end

local BASE = "https://raw.githubusercontent.com/rreruinz/FrostClient/main/"
local LOADER_URL = BASE .. "ui/extras/main/mainfunctions/loader.lua"

local env = (getgenv and getgenv()) or _G
if env.FrostAuthRunning or env.FrostLoading then return end
if game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui"):FindFirstChild("FrostClient") then
    return warn("Frost: already loaded")
end
env.FrostAuthRunning = true

-- ====== SHARED LOOK (copied from loader.lua) ======
local TweenService = game:GetService("TweenService")
local rgb = Color3.fromRGB
local C = {
    Background = rgb(24, 28, 36), Surface = rgb(34, 40, 50), SurfaceHi = rgb(43, 50, 63), Stroke = rgb(56, 65, 80),
    Text = rgb(222, 228, 235), Muted = rgb(139, 149, 165), Accent = rgb(132, 177, 168), AccentDim = rgb(70, 108, 106),
    Light = rgb(154, 203, 207), Mid = rgb(124, 171, 180), Dim = rgb(91, 125, 139), Bad = rgb(228, 122, 122),
}
local MID = Vector2.new(0.5, 0.5)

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

-- ====== KEY SYSTEM ======
local API_URL = "https://frostclientauth.vercel.app" -- your Vercel domain, no trailing slash

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

local MID = Vector2.new(0.5, 0.5)
local WIDTH = 320
local HEIGHT = { Login = 376, Signup = 420 } -- card height per tab
local TAB_NAMES = { Login = "Log in", Signup = "Sign up" }

-- ====== HWID + HTTP ======
local function getHwid()
    for _, name in ipairs({ "gethwid", "get_hwid", "GetHWID" }) do
        local fn = env[name]
        if type(fn) == "function" then
            local ok, value = pcall(fn)
            if ok and type(value) == "string" and #value >= 8 then return value end
        end
    end
    -- fallback: Roblox's own client id (can change after a reinstall)
    local ok, id = pcall(function() return game:GetService("RbxAnalyticsService"):GetClientId() end)
    if ok and type(id) == "string" and #id >= 8 then return "rbx:" .. id end
end

local function post(path, payload)
    local send = request or http_request or (syn and syn.request) or (http and http.request)
        or (fluxus and fluxus.request)
    if not send then return nil, "Your executor has no HTTP request function" end
    local ok, response = pcall(send, {
        Url = API_URL .. path, Method = "POST",
        Headers = { ["Content-Type"] = "application/json" },
        Body = HttpService:JSONEncode(payload),
    })
    if not ok or type(response) ~= "table" then return nil, "Could not reach the server" end
    local decoded
    ok, decoded = pcall(HttpService.JSONDecode, HttpService, response.Body or "")
    if not ok or type(decoded) ~= "table" then
        return nil, "Bad answer from the server (HTTP " .. tostring(response.StatusCode) .. ")"
    end
    return decoded
end

local function trim(value) return (value:gsub("^%s+", ""):gsub("%s+$", "")) end

-- ====== WINDOW ======
local screen = make("ScreenGui", { Name = "FrostAuth", ResetOnSpawn = false, IgnoreGuiInset = true,
    DisplayOrder = 1001, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local blur = make("BlurEffect", { Name = "FrostAuthBlur", Size = 0, Parent = Lighting })
local snow = frame({ BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Parent = screen })

local random, flakes = Random.new(), {}
for i = 1, 50 do
    local size = random:NextInteger(2, 6)
    local dot = frame({ BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 0.65 - size * 0.06,
        Size = UDim2.fromOffset(size, size), Parent = snow })
    corner(dot)
    flakes[i] = { gui = dot, x = random:NextNumber(), y = random:NextNumber(), speed = 0.02 + size * 0.012 }
end
local renderer = RunService.RenderStepped:Connect(function(dt)
    for _, f in ipairs(flakes) do
        f.y += f.speed * dt
        if f.y > 1.02 then f.y, f.x = -0.02, random:NextNumber() end
        f.gui.Position = UDim2.fromScale(f.x, f.y)
    end
end)

local card = make("CanvasGroup", { BackgroundColor3 = C.Background, BorderSizePixel = 0, GroupTransparency = 1,
    AnchorPoint = MID, Position = UDim2.new(0.5, 0, 0.5, 18), Size = UDim2.fromOffset(WIDTH, HEIGHT.Login),
    Parent = screen })
corner(card, 12)
make("UIStroke", { Color = C.Stroke, Transparency = 0.3, Parent = card })
local cardScale = make("UIScale", { Scale = 0.9, Parent = card })

local function label(props)
    props.BackgroundTransparency = 1
    props.Font = props.Font or Enum.Font.Gotham
    props.TextColor3 = props.TextColor3 or C.Text
    props.Parent = card
    return make("TextLabel", props)
end

local logoHolder = frame({ BackgroundTransparency = 1, AnchorPoint = MID, Position = UDim2.fromOffset(WIDTH / 2, 50),
    Size = UDim2.fromOffset(56, 56), Parent = card })
buildLogo(logoHolder, 56)
label({ Text = "Frost Client", Font = Enum.Font.GothamMedium, TextSize = 17,
    Position = UDim2.fromOffset(20, 88), Size = UDim2.new(1, -40, 0, 22) })
local subtitle = label({ Text = "Log in to continue", TextSize = 12, TextColor3 = C.Muted,
    Position = UDim2.fromOffset(20, 112), Size = UDim2.new(1, -40, 0, 16) })

local closeButton = make("TextButton", { Text = "✕", Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = C.Muted,
    BackgroundTransparency = 1, AutoButtonColor = false, Position = UDim2.fromOffset(WIDTH - 34, 10),
    Size = UDim2.fromOffset(24, 24), Parent = card })
closeButton.MouseEnter:Connect(function() tween(closeButton, { TextColor3 = C.Text }, 0.15) end)
closeButton.MouseLeave:Connect(function() tween(closeButton, { TextColor3 = C.Muted }, 0.15) end)

-- Log in / Sign up switch
local seg = frame({ BackgroundColor3 = C.Surface, Position = UDim2.fromOffset(20, 144),
    Size = UDim2.new(1, -40, 0, 34), Parent = card })
corner(seg, 10)
local marker = frame({ BackgroundColor3 = C.SurfaceHi, Position = UDim2.new(0, 3, 0, 3),
    Size = UDim2.new(0.5, -3, 1, -6), Parent = seg })
corner(marker, 8)
local tabButtons = {}
for i, name in ipairs({ "Login", "Signup" }) do
    tabButtons[name] = make("TextButton", { Text = TAB_NAMES[name], Font = Enum.Font.GothamMedium, TextSize = 13,
        TextColor3 = C.Muted, BackgroundTransparency = 1, AutoButtonColor = false,
        Position = UDim2.fromScale((i - 1) * 0.5, 0), Size = UDim2.fromScale(0.5, 1), ZIndex = 2, Parent = seg })
end

-- ====== FORM ======
local form = frame({ BackgroundTransparency = 1, Position = UDim2.fromOffset(20, 196),
    Size = UDim2.new(1, -40, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, Parent = card })
make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder, Parent = form })

local function field(placeholder, order, secret)
    local row = frame({ BackgroundColor3 = C.SurfaceHi, Size = UDim2.new(1, 0, 0, 36), LayoutOrder = order,
        Parent = form })
    corner(row, 6)
    local outline = make("UIStroke", { Color = C.Accent, Transparency = 1,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = row })
    local box = make("TextBox", { BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 0),
        Size = UDim2.new(1, -24, 1, 0), Text = "", PlaceholderText = secret and "" or placeholder,
        PlaceholderColor3 = C.Muted, ClearTextOnFocus = false, ClipsDescendants = true,
        Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = C.Text, TextXAlignment = Enum.TextXAlignment.Left,
        TextTransparency = secret and 1 or 0, Parent = row })
    box.Focused:Connect(function() tween(outline, { Transparency = 0.4 }, 0.15) end)
    box.FocusLost:Connect(function() tween(outline, { Transparency = 1 }, 0.15) end)
    if secret then -- the real text stays invisible in the box; a label on top shows dots
        local mask = make("TextLabel", { BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 0),
            Size = UDim2.new(1, -24, 1, 0), Font = Enum.Font.Gotham, TextSize = 13,
            TextXAlignment = Enum.TextXAlignment.Left, Text = placeholder, TextColor3 = C.Muted, Parent = row })
        local function refresh()
            local count = utf8.len(box.Text) or #box.Text
            if count == 0 then
                mask.Text, mask.TextColor3 = placeholder, C.Muted
            else
                mask.Text, mask.TextColor3 = string.rep("•", count), C.Text
            end
        end
        box:GetPropertyChangedSignal("Text"):Connect(refresh)
    end
    return box, row
end

local userBox = field("Username", 1, false)
local passBox = field("Password", 2, true)
local keyBox, keyRow = field("Key", 3, false)
keyRow.Visible = false

local status = make("TextLabel", { BackgroundTransparency = 1, Text = "", Font = Enum.Font.Gotham, TextSize = 12,
    TextColor3 = C.Bad, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
    TextYAlignment = Enum.TextYAlignment.Top, Size = UDim2.new(1, 0, 0, 28), LayoutOrder = 4, Parent = form })

local submitColor = C.Accent
local submit = make("TextButton", { Text = "Log in", Font = Enum.Font.GothamMedium, TextSize = 14,
    TextColor3 = C.Background, BackgroundColor3 = submitColor, BorderSizePixel = 0, AutoButtonColor = false,
    Size = UDim2.new(1, 0, 0, 36), LayoutOrder = 5, Parent = form })
corner(submit, 8)
submit.MouseEnter:Connect(function()
    tween(submit, { BackgroundColor3 = submitColor:Lerp(Color3.new(1, 1, 1), 0.12) }, 0.15)
end)
submit.MouseLeave:Connect(function() tween(submit, { BackgroundColor3 = submitColor }, 0.15) end)

-- ====== STATE ======
local mode, busy = "Login", false
local outcome, complete = nil, false
local finished = Instance.new("BindableEvent")

local function setStatus(message, good)
    status.Text = message or ""
    status.TextColor3 = good and C.Accent or C.Bad
end

local function setMode(new)
    if busy or new == mode then return end
    mode = new
    keyRow.Visible = mode == "Signup"
    subtitle.Text = mode == "Signup" and "Create your account" or "Log in to continue"
    submit.Text = mode == "Signup" and "Create account" or "Log in"
    setStatus("")
    tween(marker, { Position = mode == "Signup" and UDim2.new(0.5, 0, 0, 3) or UDim2.new(0, 3, 0, 3) }, 0.3)
    tween(card, { Size = UDim2.fromOffset(WIDTH, HEIGHT[mode]) }, 0.3)
    for name, button in pairs(tabButtons) do
        tween(button, { TextColor3 = name == mode and C.Text or C.Muted }, 0.2)
    end
end
tabButtons.Login.TextColor3 = C.Text
tabButtons.Login.MouseButton1Click:Connect(function() setMode("Login") end)
tabButtons.Signup.MouseButton1Click:Connect(function() setMode("Signup") end)

local function finish(ok, info)
    if outcome then return end
    outcome = { ok, info }
    task.spawn(function()
        tween(card, { GroupTransparency = 1, Position = UDim2.new(0.5, 0, 0.5, -14) }, 0.3)
        tween(cardScale, { Scale = 0.94 }, 0.3)
        for _, dot in ipairs(snow:GetChildren()) do tween(dot, { BackgroundTransparency = 1 }, 0.3) end
        tween(blur, { Size = 0 }, 0.3)
        task.wait(0.32)
        renderer:Disconnect()
        blur:Destroy()
        screen:Destroy()
        complete = true
        finished:Fire()
    end)
end
closeButton.MouseButton1Click:Connect(function() finish(false) end)

local function attempt()
    if busy then return end
    local username, password = trim(userBox.Text), passBox.Text
    local key = trim(keyBox.Text)
    if username == "" or password == "" then return setStatus("Enter your username and password") end
    if mode == "Signup" and key == "" then return setStatus("Enter your key") end
    if API_URL:find("YOUR%-PROJECT") then return setStatus("Set API_URL at the top of auth.lua") end
    local hwid = getHwid()
    if not hwid then return setStatus("Could not read your HWID") end

    busy = true
    submit.Text = "Please wait..."
    setStatus("")
    task.spawn(function()
        local ok, err = pcall(function()
            local result, problem
            if mode == "Signup" then
                result, problem = post("/api/register", { username = username, password = password, key = key, hwid = hwid })
                if not result then return setStatus(problem) end
                if not result.ok then return setStatus(result.message or result.error or "Sign up failed") end
            end
            result, problem = post("/api/login", { username = username, password = password, hwid = hwid })
            if not result then return setStatus(problem) end
            if not result.ok then return setStatus(result.message or result.error or "Login failed") end
            setStatus("Welcome, " .. tostring(result.username), true)
            task.wait(0.5)
            finish(true, result)
        end)
        if not ok then
            warn("Frost: auth error: " .. tostring(err))
            setStatus("Unexpected error (see console)")
        end
        busy = false
        if not outcome then submit.Text = mode == "Signup" and "Create account" or "Log in" end
    end)
end
submit.MouseButton1Click:Connect(attempt)
for _, box in ipairs({ userBox, passBox, keyBox }) do
    box.FocusLost:Connect(function(enter) if enter then attempt() end end)
end

-- ====== SHOW AND WAIT ======
screen.Parent = playerGui
tween(blur, { Size = 14 }, 0.4)
tween(card, { GroupTransparency = 0, Position = UDim2.fromScale(0.5, 0.5) }, 0.45)
tween(cardScale, { Scale = 1 }, 0.5, Enum.EasingStyle.Back)

if not complete then finished.Event:Wait() end
finished:Destroy()
if not (outcome and outcome[1]) then
    env.FrostAuthRunning = nil
    return
end
env.FrostUser = outcome[2] and outcome[2].username

-- ====== LOGGED IN: RUN THE LOADER ======
local okLoader, loaderErr = pcall(function()
    local source = game:HttpGet(LOADER_URL)
    local chunk, err = loadstring(source, "=loader")
    if not chunk then error("loader.lua failed to compile: " .. tostring(err), 0) end
    chunk()
end)
env.FrostAuthRunning = nil
if not okLoader then warn("Frost: could not start loader: " .. tostring(loaderErr)) end
