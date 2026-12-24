--[[
    Frost Client - key system (run THIS file; it runs loader.lua after a successful login)
    Same layout and theme as ui.lua.
]]
if not game:IsLoaded() then game.Loaded:Wait() end

-- ====== SETTINGS ======
local API_URL = "https://frostclientauth.vercel.app"
local LOADER_URL = "https://raw.githubusercontent.com/rreruinz/FrostClient/main/ui/extras/main/mainfunctions/loader.lua"
local CLICK_SOUND = "rbxassetid://15675059323"
local WINDOW = Vector2.new(620, 380)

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

-- ====== ICONS (24x24 grid): lines are x,y pairs, circles are x,y,radius ======
local ICONS = {
    userplus = { c = { { 9, 8, 4 } }, l = { { 2,21, 3,17, 6,15, 12,15, 15,17, 16,21 }, { 19,7, 19,13 }, { 16,10, 22,10 } } },
    eye = { c = { { 12, 12, 3 } }, l = { { 2,12, 6,7, 12,5, 18,7, 22,12, 18,17, 12,19, 6,17, 2,12 } } },
    eyeoff = { c = { { 12, 12, 3 } }, l = { { 2,12, 6,7, 12,5, 18,7, 22,12, 18,17, 12,19, 6,17, 2,12 }, { 4,3, 20,21 } } },
    login = { l = { { 14,4, 20,4, 20,20, 14,20 }, { 3,12, 15,12 }, { 10,7, 15,12, 10,17 } } },
    close = { l = { { 6,6, 18,18 }, { 18,6, 6,18 } } },
    paste = { l = { { 8,4, 5,4, 5,21, 19,21, 19,4, 16,4 }, { 9,2, 15,2, 15,6, 9,6, 9,2 }, { 9,12, 15,12 }, { 9,16, 15,16 } } },
}

local function icon(name, parent, size, color, position)
    local holder = frame({ AnchorPoint = MID, Position = position, Size = px(size, size), Parent = parent })
    local box = frame({ AnchorPoint = MID, Position = sc(0.5, 0.5), Size = px(96, 96), Parent = holder },
        { create("UIScale", { Scale = size / 96 }) })
    local parts = {}
    local function line(x1, y1, x2, y2)
        local dx, dy = (x2 - x1) * 4, (y2 - y1) * 4
        table.insert(parts, frame({ BackgroundColor3 = color, AnchorPoint = MID,
            Position = px((x1 + x2) * 2, (y1 + y2) * 2), Size = px(math.sqrt(dx * dx + dy * dy) + 9, 9),
            Rotation = math.deg(math.atan2(dy, dx)), Parent = box }, { round() }))
    end
    local function draw(which)
        for _, part in ipairs(parts) do part:Destroy() end
        table.clear(parts)
        for _, l in ipairs(ICONS[which].l or {}) do
            for i = 1, #l - 3, 2 do line(l[i], l[i + 1], l[i + 2], l[i + 3]) end
        end
        for _, c in ipairs(ICONS[which].c or {}) do
            for i = 0, 23 do
                local a, b = i / 24 * math.pi * 2, (i + 1) / 24 * math.pi * 2
                line(c[1] + math.cos(a) * c[3], c[2] + math.sin(a) * c[3],
                    c[1] + math.cos(b) * c[3], c[2] + math.sin(b) * c[3])
            end
        end
    end
    draw(name)
    local function paint(new)
        color = new
        for _, part in ipairs(parts) do tween(part, { BackgroundColor3 = new }) end
    end
    return holder, paint, draw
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
local sidebar = frame({ BackgroundColor3 = Theme.Sidebar, Position = px(6, 6), Size = u2(0, 180, 1, -12),
    Parent = main }, { corner() })
local brand = frame({ Size = u2(1, 0, 0, 66), Active = true, Parent = sidebar })
buildLogo(frame({ Size = px(46, 46), Position = px(10, 10), Parent = brand }), 46)
text({ Text = "Frost Client", Font = Theme.Bold, TextSize = 15, Position = px(64, 0), Size = u2(1, -66, 1, 0), Parent = brand })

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

-- header
local drag = frame({ Position = px(192, 0), Size = u2(1, -240, 0, 56), Active = true, Parent = main })
local title = text({ Text = "Log in", Font = Theme.Bold, TextSize = 18,
    Position = px(210, 18), Size = px(300, 24), Parent = main })

local close = clickable({ Position = u2(1, -46, 0, 14), Size = px(32, 32), Parent = main })
local _, paintCross = icon("close", close, 16, Theme.Muted, sc(0.5, 0.5))
close.MouseEnter:Connect(function() paintCross(Theme.Bad) end)
close.MouseLeave:Connect(function() paintCross(Theme.Muted) end)

-- form panel
local panel = frame({ BackgroundColor3 = Theme.Sidebar, Position = px(196, 60), Size = px(418, 314),
    Parent = main }, { corner(10) })
local function field(placeholder, y, secret, paste)
    local row = frame({ BackgroundColor3 = Theme.SurfaceHi, Position = px(14, y), Size = u2(1, -28, 0, 44),
        Parent = panel }, { corner(6) })
    local outline = create("UIStroke", { Color = Theme.Stroke, Parent = row })
    local box = create("TextBox", { BackgroundTransparency = 1, Position = px(12, 0), Size = u2(1, -56, 1, 0),
        Text = "", PlaceholderText = secret and "" or placeholder, PlaceholderColor3 = Theme.Muted,
        ClearTextOnFocus = false, ClipsDescendants = true, Font = Theme.Font, TextSize = 14,
        TextColor3 = Theme.Text, TextXAlignment = Enum.TextXAlignment.Left, Parent = row })
    box.Focused:Connect(function() tween(outline, { Color = Theme.Accent }) end)
    box.FocusLost:Connect(function() tween(outline, { Color = Theme.Stroke }) end)
    local function sideButton(name)
        local b = clickable({ Position = u2(1, -40, 0, 6), Size = px(32, 32), Parent = row })
        local _, tint, redraw = icon(name, b, 19, Theme.Muted, sc(0.5, 0.5))
        b.MouseEnter:Connect(function() tint(Theme.Text) end)
        b.MouseLeave:Connect(function() tint(Theme.Muted) end)
        return b, redraw
    end
    if secret then -- dots over the hidden text, with an eye button
        local hidden = true
        local mask = text({ TextSize = 14, Position = px(12, 0), Size = u2(1, -56, 1, 0),
            ClipsDescendants = true, Parent = row })
        local eye, redraw = sideButton("eye")
        local function refresh()
            local count = utf8.len(box.Text) or #box.Text
            box.TextTransparency = hidden and 1 or 0
            mask.Visible = hidden or count == 0
            mask.Text = count == 0 and placeholder or string.rep("•", count)
            mask.TextColor3 = count == 0 and Theme.Muted or Theme.Text
        end
        box:GetPropertyChangedSignal("Text"):Connect(refresh)
        eye.MouseButton1Click:Connect(function()
            hidden = not hidden
            redraw(hidden and "eye" or "eyeoff")
            refresh()
        end)
        refresh()
    end
    local clipboard = getclipboard or env.getclipboard
    if paste and clipboard then
        sideButton("paste").MouseButton1Click:Connect(function()
            local ok, value = pcall(clipboard)
            if ok and type(value) == "string" then box.Text = value:match("^%s*(.-)%s*$") end
        end)
    end
    return box, row
end
local userBox = field("Username", 14, false)
local passBox = field("Password", 66, true)
local keyBox, keyRow = field("Key", 118, false, true)
keyRow.Visible = false

local status = text({ Text = "", TextSize = 12, TextWrapped = true, Position = px(14, 172),
    Size = u2(1, -28, 0, 48), Parent = panel })

local submit = clickable({ Text = "Log in", Font = Theme.Bold, TextSize = 14, TextColor3 = Theme.Background,
    BackgroundColor3 = Theme.Accent, Position = u2(0, 14, 1, -56), Size = u2(1, -28, 0, 42), Parent = panel },
    { corner(6) })
submit.MouseEnter:Connect(function() tween(submit, { BackgroundColor3 = Theme.Light }) end)
submit.MouseLeave:Connect(function() tween(submit, { BackgroundColor3 = Theme.Accent }) end)

-- ====== TABS ======
local mode, busy, result = "Login", false, nil
-- declared here so setMode can see them
local canSave = writefile ~= nil and readfile ~= nil and isfile ~= nil
local rememberRow
local pill = frame({ BackgroundColor3 = Theme.SurfaceHi, Position = px(8, 80), Size = u2(1, -16, 0, 46),
    Parent = sidebar }, { corner(8) })
local tabs = {}
local function setStatus(message, good)
    status.Text, status.TextColor3 = message or "", good and Theme.Accent or Theme.Bad
end
local function setBusy(on)
    busy = on
    submit.Text = on and "Please wait..." or mode == "Signup" and "Create account" or "Log in"
end
local function setMode(new)
    if busy or new == mode then return end
    mode = new
    local signup = mode == "Signup"
    keyRow.Visible = signup
    rememberRow.Visible = canSave and not signup
    title.Text = signup and "Sign up" or "Log in"
    setBusy(false)
    setStatus("")
    tween(pill, { Position = px(8, signup and 130 or 80) }, 0.34, QUINT)
    for name, tab in pairs(tabs) do
        tween(tab.label, { TextColor3 = name == mode and Theme.Text or Theme.Muted })
        tab.paint(name == mode and Theme.Accent or Theme.Muted)
    end
end
for i, info in ipairs({ { "Login", "Log in", "login" }, { "Signup", "Sign up", "userplus" } }) do
    local tab = clickable({ Position = px(8, 80 + (i - 1) * 50), Size = u2(1, -16, 0, 46), ZIndex = 2,
        Parent = sidebar })
    local _, paint = icon(info[3], tab, 21, i == 1 and Theme.Accent or Theme.Muted, px(23, 23))
    local label = text({ Text = info[2], Font = Theme.Bold, TextSize = 14,
        TextColor3 = i == 1 and Theme.Text or Theme.Muted, Position = px(46, 0), Size = u2(1, -50, 1, 0), Parent = tab })
    tabs[info[1]] = { label = label, paint = paint }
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
    if not decoded.ok then return nil, decoded.message or decoded.error or "Request failed", decoded.error end
    return decoded
end

-- ====== REMEMBER ME ======
local SAVE_FILE = "frost_remember.json"
local remember, popup = false, nil

local function loadSaved()
    if not canSave then return end
    local ok, data = pcall(function()
        return isfile(SAVE_FILE) and HttpService:JSONDecode(readfile(SAVE_FILE))
    end)
    if ok and type(data) == "table" and type(data.username) == "string" and type(data.token) == "string"
        and data.token ~= "" then
        return data
    end
end
local function store(data) -- nil forgets the saved login
    if not canSave then return end
    local ok, err = pcall(function()
        if data then
            writefile(SAVE_FILE, HttpService:JSONEncode(data))
        elseif delfile then
            delfile(SAVE_FILE)
        else
            writefile(SAVE_FILE, "{}")
        end
    end)
    if not ok then warn("Frost: could not update saved login: " .. tostring(err)) end
end

rememberRow = clickable({ Position = px(14, 122), Size = px(130, 20), Visible = canSave, Parent = panel })
local tickBox = frame({ BackgroundColor3 = Theme.SurfaceHi, Position = px(0, 3), Size = px(14, 14),
    Parent = rememberRow }, { corner(3), create("UIStroke", { Color = Theme.Stroke }) })
local tick = text({ Text = "✓", Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = Theme.Background,
    TextXAlignment = Enum.TextXAlignment.Center, Size = sc(1, 1), Visible = false, Parent = tickBox })
text({ Text = "Remember me", TextSize = 12, TextColor3 = Theme.Muted, Position = px(22, 0),
    Size = px(108, 20), Parent = rememberRow })
rememberRow.MouseButton1Click:Connect(function()
    remember = not remember
    tick.Visible = remember
    tween(tickBox, { BackgroundColor3 = remember and Theme.Accent or Theme.SurfaceHi })
end)

-- ====== SUBMIT + CLOSE ======
local finished = Instance.new("BindableEvent")
local done = false
local function finish(info)
    if done then return end
    done, result = true, info
    tween(main, { GroupTransparency = 1 }, 0.25)
    if popup then tween(popup, { GroupTransparency = 1 }, 0.25) end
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
    if mode == "Signup" and key == "" then return setStatus("Enter your key") end
    local hwid = getHwid()
    if not hwid then return setStatus("Could not read your HWID") end

    local wantRemember = remember and mode == "Login"
    setBusy(true)
    setStatus("")
    task.spawn(function()
        local ok, err = pcall(function()
            if mode == "Signup" then
                local made, problem = post("/api/register",
                    { username = username, password = password, key = key, hwid = hwid })
                if not made then return setStatus(problem) end
            end
            local info, problem = post("/api/login",
                { username = username, password = password, hwid = hwid, remember = wantRemember })
            if not info then return setStatus(problem) end
            if wantRemember and info.token then
                store({ username = info.username, token = info.token })
            end
            setStatus("Logged in as " .. tostring(info.username), true)
            task.wait(0.6)
            finish(info)
        end)
        if not ok then
            warn("Frost: auth error: " .. tostring(err))
            setStatus("Unexpected error (see console)")
        end
        setBusy(false)
    end)
end
submit.MouseButton1Click:Connect(attempt)
for _, box in ipairs({ userBox, passBox, keyBox }) do
    box.FocusLost:Connect(function(enter) if enter then attempt() end end)
end

-- ====== SHOW, WAIT, THEN RUN THE LOADER ======
local function showForm()
    main.Visible = true
    tween(main, { GroupTransparency = 0 }, 0.35)
    scale.Scale = fit * 0.88
    tween(scale, { Scale = fit }, 0.45, BACK)
end

local function showPopup(saved)
    main.Visible = false
    popup = create("CanvasGroup", { BackgroundColor3 = Theme.Background, BorderSizePixel = 0, GroupTransparency = 1,
        AnchorPoint = MID, Position = sc(0.5, 0.5), Size = px(340, 176), Parent = screen },
        { corner(10), create("UIScale", { Scale = fit }), create("UIStroke", { Color = Theme.Stroke, Transparency = 0.3 }) })
    buildLogo(frame({ Size = px(30, 30), Position = px(14, 12), Parent = popup }), 30)
    text({ Text = "Frost Client", Font = Theme.Bold, Position = px(52, 17), Size = px(200, 20), Parent = popup })
    local x = clickable({ Position = u2(1, -40, 0, 11), Size = px(32, 32), Parent = popup })
    icon("close", x, 14, Theme.Muted, sc(0.5, 0.5))
    x.MouseButton1Click:Connect(function() finish(nil) end)
    local message = text({ Text = 'Do you want to continue with "' .. saved.username .. '"?', TextWrapped = true,
        TextXAlignment = Enum.TextXAlignment.Center, Position = px(16, 56), Size = u2(1, -32, 0, 52), Parent = popup })

    local function choice(label, position, color, textColor)
        return clickable({ Text = label, Font = Theme.Bold, TextColor3 = textColor, BackgroundColor3 = color,
            Position = position, Size = u2(0.5, -20, 0, 38), Parent = popup }, { corner(6) })
    end
    local continue_ = choice("Continue", u2(0, 14, 1, -52), Theme.Accent, Theme.Background)
    local logout = choice("Log out", u2(0.5, 6, 1, -52), Theme.SurfaceHi, Theme.Text)

    local working = false
    local function toForm(note)
        store(nil)
        popup:Destroy()
        popup = nil
        showForm()
        if note then setStatus(note) end
    end
    continue_.MouseButton1Click:Connect(function()
        if working or done then return end
        working, continue_.Text = true, "Please wait..."
        task.spawn(function()
            local info, problem, code = post("/api/login",
                { username = saved.username, token = saved.token, hwid = getHwid() })
            if done then return end
            if info then return finish(info) end
            if code == "invalid_session" then return toForm(problem) end
            working, continue_.Text = false, "Continue"
            message.Text, message.TextColor3 = problem, Theme.Bad
        end)
    end)
    logout.MouseButton1Click:Connect(function()
        if working or done then return end
        task.spawn(post, "/api/login",
            { username = saved.username, token = saved.token, hwid = getHwid(), forget = true })
        toForm()
    end)
    tween(popup, { GroupTransparency = 0 }, 0.3)
end

screen.Parent = playerGui
tween(blur, { Size = 12 }, 0.4)
local saved = loadSaved()
if saved then showPopup(saved) else showForm() end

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
