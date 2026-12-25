--[[
    Frost Client - UI
    ui/extras/main/mainfunctions/ui.lua

    Started by loader.lua, which passes in the modules it downloaded:
    modules.ui[name] = factory(context), modules.tabs[name] = compiled tab chunk.
]]

local modules = ...
if type(modules) ~= "table" then return warn("Frost: run loader.lua, not ui.lua") end

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local player = Players.LocalPlayer

-- ====== SETTINGS + THEME ======
local WINDOW = Vector2.new(780, 500)
local TABS = { "Combat", "Visuals", "World", "Misc", "Rage", "Settings" }
local HOLD_TIME = 1.5 -- seconds to hold the dots
local LOGO_ID = "" -- optional: asset id of your uploaded FrostLogo.png, numbers only
local DISCORD_ID = "" -- optional: asset id of your uploaded DiscordIcon.png, numbers only
local CLICK_SOUND = "rbxassetid://15675059323"
local SNOW_COUNT = 110
local BAR_SPACE = 52 -- screen height kept free above the windows for the top bar
local LIST_SIZE, LIST_GAP = Vector2.new(740, 480), 12 -- player list window, and its space from the menu

local rgb, px, sc, u2 = Color3.fromRGB, UDim2.fromOffset, UDim2.fromScale, UDim2.new
local MID, CENTER = Vector2.new(0.5, 0.5), sc(0.5, 0.5)
local WHITE, BLACK = Color3.new(1, 1, 1), Color3.new(0, 0, 0)
local QUINT, BACK = Enum.EasingStyle.Quint, Enum.EasingStyle.Back

local NEUTRALS = {
    Dark = {
        Background = rgb(24, 28, 36), Sidebar = rgb(29, 34, 43), Surface = rgb(34, 40, 50),
        SurfaceHi = rgb(43, 50, 63), Stroke = rgb(56, 65, 80), Text = rgb(222, 228, 235), Muted = rgb(139, 149, 165),
    },
    Light = {
        Background = rgb(236, 239, 244), Sidebar = rgb(250, 251, 253), Surface = rgb(242, 244, 248),
        SurfaceHi = rgb(225, 230, 238), Stroke = rgb(202, 209, 220), Text = rgb(28, 34, 46), Muted = rgb(100, 111, 130),
    },
}
local Theme = table.clone(NEUTRALS.Dark)
Theme.Accent, Theme.AccentDim = rgb(132, 177, 168), rgb(70, 108, 106)
Theme.LogoLight, Theme.LogoMid, Theme.LogoDim = rgb(154, 203, 207), rgb(124, 171, 180), rgb(91, 125, 139)
Theme.Font, Theme.FontBold = Enum.Font.Gotham, Enum.Font.GothamMedium

-- ====== HELPERS ======
local connections, switchOffs = {}, {} -- undone when the menu is unloaded
local function connect(signal, fn) table.insert(connections, signal:Connect(fn)) end
local animations = true
local animSpeed, animStyle = 1, "Slide"
local function after(seconds, fn) return task.delay(seconds / animSpeed, fn) end
local function play(obj, info, props)
    local t = TweenService:Create(obj, info, props)
    t:Play()
    return t
end
local function tween(obj, props, time, style)
    if animations then
        play(obj, TweenInfo.new((time or 0.16) / animSpeed, style or Enum.EasingStyle.Quad), props)
    else
        for k, v in pairs(props) do obj[k] = v end
    end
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

local function element(class, base) -- no BackgroundColor3 means see-through
    return function(props, children)
        if not props.BackgroundColor3 then props.BackgroundTransparency = 1 end
        for k, v in pairs(base()) do
            if props[k] == nil then props[k] = v end
        end
        return create(class, props, children)
    end
end
local frame = element("Frame", function() return { BorderSizePixel = 0 } end)
local text = element("TextLabel", function()
    return { Font = Theme.Font, TextSize = 13, TextColor3 = Theme.Text, TextXAlignment = Enum.TextXAlignment.Left }
end)
local clickSound = create("Sound", { Name = "FrostClick", SoundId = CLICK_SOUND, Volume = 0.5, Parent = SoundService })
local textButton = element("TextButton", function()
    return { Text = "", AutoButtonColor = false, BorderSizePixel = 0,
        Font = Theme.Font, TextSize = 13, TextColor3 = Theme.Text }
end)
local function clickable(props, children)
    local b = textButton(props, children)
    b.MouseButton1Click:Connect(function()
        if not b:GetAttribute("Silent") then SoundService:PlayLocalSound(clickSound) end
    end)
    return b
end

local order = 0
local function nextOrder()
    order += 1
    return order
end

local function corner(r) return create("UICorner", { CornerRadius = UDim.new(0, r or 8) }) end
local function round() return create("UICorner", { CornerRadius = UDim.new(1, 0) }) end
local function uiScale(value, parent) return create("UIScale", { Scale = value or 1, Parent = parent }) end
local function list(gap, props)
    props = props or {}
    props.Padding, props.SortOrder = UDim.new(0, gap), Enum.SortOrder.LayoutOrder
    return create("UIListLayout", props)
end
local function padding(y, x)
    local v, h = UDim.new(0, y), UDim.new(0, x or y)
    return create("UIPadding", { PaddingTop = v, PaddingBottom = v, PaddingLeft = h, PaddingRight = h })
end
local function dot(parent, color, position, size, z)
    return frame({ BackgroundColor3 = color, Position = position, Size = px(size, size), ZIndex = z, Parent = parent },
        { round() })
end
local function segment(parent, color, x1, y1, x2, y2, width) -- rounded line between two points
    local dx, dy = x2 - x1, y2 - y1
    return frame({
        BackgroundColor3 = color, AnchorPoint = MID, Position = px((x1 + x2) / 2, (y1 + y2) / 2),
        Size = px(math.sqrt(dx * dx + dy * dy) + width, width), Rotation = math.deg(math.atan2(dy, dx)), Parent = parent,
    }, { round() })
end
local function canvas(parent, w, h, scale) -- drawn large, then scaled down so edges stay smooth
    return frame({ Size = px(w, h), AnchorPoint = MID, Position = CENTER, Parent = parent }, { uiScale(scale) })
end
local function onHover(obj, fn)
    obj.MouseEnter:Connect(function() fn(true) end)
    obj.MouseLeave:Connect(function() fn(false) end)
end

local function pressable(obj) -- squashes while held down
    local size = uiScale(1, obj)
    obj.MouseButton1Down:Connect(function() tween(size, { Scale = 0.95 }, 0.08) end)
    local function release() tween(size, { Scale = 1 }, 0.3, BACK) end
    obj.MouseButton1Up:Connect(release)
    obj.MouseLeave:Connect(release)
end

local function popIn(obj, delay, from) -- grows into place
    local size = obj:FindFirstChildOfClass("UIScale") or uiScale(1, obj)
    if not animations then
        size.Scale = 1
        return
    end
    size.Scale = from or 0.92
    after(delay or 0, function() tween(size, { Scale = 1 }, 0.35, BACK) end)
end

-- ====== ICONS (24x24 grid) ======
-- curves: a start point, then 3 points for each bezier
local CURVES = {
    Visuals = { { 2,12, 6.5,4, 17.5,4, 22,12, 17.5,20, 6.5,20, 2,12 } },
    World = { { 12,2.5, 6.5,7.5, 6.5,16.5, 12,21.5 }, { 12,2.5, 17.5,7.5, 17.5,16.5, 12,21.5 } },
    Rage = { { 12,2.5, 13,7.5, 19,8.5, 19,14.5, 19,19, 16,21.5, 12,21.5, 8,21.5, 5,19, 5,14.5,
        5,12, 6.5,10, 8,8.5, 8,10.5, 9,11.5, 10.5,11.5, 12.5,10, 10,6.5, 12,2.5 } },
    Moon = { { 12,3, 7,3, 3,7, 3,12, 3,17, 7,21, 12,21, 17,21, 21,17, 21,12, 17,17, 7,13, 12,3 } },
}
local CIRCLES = { Combat = 7.5, World = 9.5, Sun = 4.5, Settings = 3 }
local LINES = { Combat = { 12,2,12,6, 12,18,12,22, 2,12,6,12, 18,12,22,12 }, World = { 2.5,12,21.5,12 } }
local BLOCKS = { -- x, y, size, corner radius (round if left out)
    Combat = { { 12, 12, 4.5 } }, Visuals = { { 12, 12, 6.5 } }, Rage = { { 12, 17, 5 } },
    Misc = { { 7, 7, 8.5, 2 }, { 17, 7, 8.5, 2 }, { 7, 17, 8.5, 2 }, { 17, 17, 8.5 } },
}

local function buildIcon(name, parent, size, color)
    local box, parts = canvas(parent, 96, 96, size / 96), {}
    local function line(x1, y1, x2, y2)
        table.insert(parts, segment(box, color, x1 * 4, y1 * 4, x2 * 4, y2 * 4, 9))
    end
    for _, p in ipairs(CURVES[name] or {}) do
        local x0, y0 = p[1], p[2]
        for s = 3, #p, 6 do
            local lastX, lastY = x0, y0
            for i = 1, 14 do
                local t = i / 14
                local u = 1 - t
                local a, b, c, d = u^3, 3 * u^2 * t, 3 * u * t^2, t^3
                local x = a * x0 + b * p[s] + c * p[s + 2] + d * p[s + 4]
                local y = a * y0 + b * p[s + 1] + c * p[s + 3] + d * p[s + 5]
                line(lastX, lastY, x, y)
                lastX, lastY = x, y
            end
            x0, y0 = p[s + 4], p[s + 5]
        end
    end
    local r = CIRCLES[name]
    if r then
        for i = 0, 31 do
            local a, b = i / 32 * math.pi * 2, (i + 1) / 32 * math.pi * 2
            line(12 + math.cos(a) * r, 12 + math.sin(a) * r, 12 + math.cos(b) * r, 12 + math.sin(b) * r)
        end
    end
    local straight = LINES[name] or {}
    for i = 1, #straight, 4 do line(table.unpack(straight, i, i + 3)) end
    for _, b in ipairs(BLOCKS[name] or {}) do
        table.insert(parts, frame({ BackgroundColor3 = color, AnchorPoint = MID, Position = px(b[1] * 4, b[2] * 4),
            Size = px(b[3] * 4, b[3] * 4), Parent = box }, { b[4] and corner(b[4] * 4) or round() }))
    end
    if name == "Sun" then
        for i = 0, 7 do
            local x, y = math.cos(i * math.pi / 4), math.sin(i * math.pi / 4)
            line(12 + x * 8.5, 12 + y * 8.5, 12 + x * 10, 12 + y * 10)
        end
    elseif name == "Settings" then -- gear teeth
        local points = {}
        for i = 0, 5 do
            for _, p in ipairs({ { -19, 7.6 }, { -12, 10.5 }, { 12, 10.5 }, { 19, 7.6 } }) do
                local a = math.rad(i * 60 - 90 + p[1])
                table.insert(points, { 12 + math.cos(a) * p[2], 12 + math.sin(a) * p[2] })
            end
        end
        for i, p in ipairs(points) do
            local n = points[i % #points + 1]
            line(p[1], p[2], n[1], n[2])
        end
    end
    return function(newColor)
        for _, part in ipairs(parts) do tween(part, { BackgroundColor3 = newColor }) end
    end
end

-- ====== LOGO (two-tone snowflake) ======
local function buildLogo(parent, size)
    local box = canvas(parent, 540, 540, size / 540)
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
        along(237, 40, 40, 45) -- pointed tip
        if pointedBase then along(start, 40, 40, 45) end
        for _, turn in ipairs({ -60, 60 }) do
            local b = math.rad(degrees + turn)
            block(math.cos(a) * 140 + math.cos(b) * 52, originY + math.sin(a) * 140 + math.sin(b) * 52,
                108, 36, degrees + turn, color)
        end
    end
    local light, mid, dim = Theme.LogoLight, Theme.LogoMid, Theme.LogoDim
    arm(-90, dim, 58, 0, true); arm(90, dim, 58, 0, true)
    arm(-30, light, 40, 8); arm(30, light, 40, -8)
    arm(-150, mid, 40, 8); arm(150, dim, 40, -8)
    block(32, 0, 34, 48, 0, light)
    block(-32, -12, 34, 24, 0, mid)
    block(-32, 12, 34, 24, 0, dim)
end

-- ====== WINDOW ======
local gui = create("ScreenGui", { Name = "FrostClient", ResetOnSpawn = false, IgnoreGuiInset = true,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
local scale = uiScale()
local main = frame({
    Name = "Main", BackgroundColor3 = Theme.Background, ClipsDescendants = true, ZIndex = 2,
    Size = px(WINDOW.X, WINDOW.Y), Position = CENTER, AnchorPoint = MID, Parent = gui,
}, { corner(10), scale, create("UIStroke", { Color = Theme.Stroke, Transparency = 0.3 }) })

local userScale = 1
local docked = false -- true while the player list sits beside the menu
local arrange -- places the menu and the player list
local function dockRoom(v) -- largest scale at which both windows fit side by side
    return math.min((v.X - 20) / (WINDOW.X + LIST_GAP + LIST_SIZE.X), (v.Y - 20 - BAR_SPACE * 2) / WINDOW.Y)
end
local function fit(smooth) -- shrinks the window on small screens
    local camera = workspace.CurrentCamera
    if not camera then return end
    local v = camera.ViewportSize
    local goal = userScale * math.min(1, (v.X - 20) / WINDOW.X, (v.Y - 20 - BAR_SPACE * 2) / WINDOW.Y)
    if docked then goal = math.min(goal, dockRoom(v)) end
    if smooth then tween(scale, { Scale = goal }, 0.4, QUINT) else scale.Scale = goal end
end
if workspace.CurrentCamera then
    connect(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), fit)
end
fit()

-- ====== BACKGROUND BLUR + SNOW ======
-- one BlurEffect for everything; the settings popup just asks for a stronger one
local blur = create("BlurEffect", { Name = "FrostBlur", Size = 0, Enabled = false, Parent = Lighting })
local blurAmount, popupBlur, menuOpen = 12, false, false
local function refreshBlur()
    local goal = menuOpen and (popupBlur and math.max(blurAmount, 20) or blurAmount) or 0
    if goal > 0 then blur.Enabled = true end
    tween(blur, { Size = goal }, 0.25)
    if goal == 0 then
        after(0.26, function()
            if not menuOpen or blurAmount == 0 and not popupBlur then blur.Enabled = false end
        end)
    end
end

local snowEnabled = true
local snowLayer = frame({ Name = "Snow", Size = sc(1, 1), ZIndex = 1, Visible = false, Parent = gui })
local flakes = {}
local random = Random.new()
for i = 1, SNOW_COUNT do
    local size = random:NextInteger(2, 7)
    local flake = dot(snowLayer, WHITE, sc(0, 0), size, 1)
    flake.BackgroundTransparency = 0.6 - size * 0.07 -- bigger flakes look closer
    flake:SetAttribute("Fixed", true)
    flakes[i] = {
        gui = flake, x = random:NextNumber(), y = random:NextNumber(),
        speed = 0.02 + size * 0.012, sway = random:NextNumber(4, 18), phase = random:NextNumber(0, math.pi * 2),
    }
end
connect(RunService.RenderStepped, function(dt)
    if not snowLayer.Visible then return end
    local now = os.clock()
    for _, f in ipairs(flakes) do
        f.y += f.speed * dt
        if f.y > 1.02 then f.y, f.x = -0.02, random:NextNumber() end
        f.gui.Position = u2(f.x, math.sin(now + f.phase) * f.sway, f.y, 0)
    end
end)
local function refreshSnow() snowLayer.Visible = menuOpen and snowEnabled end

function modules.cleanup() -- loader.lua calls this if the UI fails partway through building
    for _, c in ipairs(connections) do c:Disconnect() end
    gui:Destroy()
    blur:Destroy()
    clickSound:Destroy()
end

-- ====== DRAGGING + HOLDING ======
local drag, dragRelease
local holdId, holdFill = 0, nil
local function isPress(input)
    local kind = input.UserInputType
    return kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch
end
local function beginDrag(object, onStart)
    object.InputBegan:Connect(function(input)
        if isPress(input) then drag, dragRelease = onStart(input.Position) end
    end)
end
local function stopHold() -- cancels holding a tab's dots
    holdId += 1
    if holdFill then
        play(holdFill, TweenInfo.new(0.15), { Size = sc(1, 0) })
        holdFill = nil
    end
end
connect(UserInputService.InputChanged, function(input)
    local kind = input.UserInputType
    if drag and (kind == Enum.UserInputType.MouseMovement or kind == Enum.UserInputType.Touch) then
        drag(input.Position)
    end
end)
connect(UserInputService.InputEnded, function(input)
    if not isPress(input) then return end
    if dragRelease then dragRelease() end
    drag, dragRelease = nil, nil
    stopHold()
end)

-- ====== SIDEBAR ======
local sidebar = frame({ BackgroundColor3 = Theme.Sidebar, Position = px(6, 6), Size = u2(0, 144, 1, -12),
    Parent = main }, { corner() })
local brand = frame({ Size = u2(1, 0, 0, 56), Active = true, Parent = sidebar })
local logo = frame({ Size = px(40, 40), Position = px(9, 8), Parent = brand })
if LOGO_ID ~= "" then
    create("ImageLabel", { Image = "rbxthumb://type=Asset&id=" .. LOGO_ID .. "&w=420&h=420",
        BackgroundTransparency = 1, Size = sc(1, 1), Parent = logo })
else
    buildLogo(logo, 40)
end
text({ Text = "Frost Client", Font = Theme.FontBold, Position = px(57, 0), Size = u2(1, -57, 1, 0), Parent = brand })

local function dragWindow(from)
    local start = main.Position
    return function(to) main.Position = start + px(to.X - from.X, to.Y - from.Y) end
end
beginDrag(brand, dragWindow)
beginDrag(frame({ Size = u2(1, 0, 0, 7), Active = true, ZIndex = 10, Parent = main }), dragWindow)

local nav = frame({ Position = px(0, 62), Size = u2(1, 0, 1, -122), Parent = sidebar })
local footer = frame({ Position = u2(0, 0, 1, -54), Size = u2(1, 0, 0, 54), Parent = sidebar })
local avatar = create("ImageLabel", { BackgroundColor3 = Theme.SurfaceHi, BorderSizePixel = 0,
    Size = px(34, 34), AnchorPoint = MID, Position = px(26, 27), Parent = footer }, { round() })
task.spawn(function()
    local ok, image = pcall(Players.GetUserThumbnailAsync, Players, player.UserId,
        Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size100x100)
    if ok then avatar.Image = image end
end)
local function userLine(value, y, font, size, color)
    text({ Text = value, Font = font, TextSize = size, TextColor3 = color, TextTruncate = Enum.TextTruncate.AtEnd,
        Position = px(50, y), Size = u2(1, -54, 0, 15), Parent = footer })
end
userLine(player.DisplayName, 12, Theme.FontBold, 13, Theme.Text)
userLine("@" .. player.Name, 28, Theme.Font, 11, Theme.Muted)

-- ====== PAGES + TABS ======
local holder = frame({ Position = px(156, 6), Size = u2(1, -162, 1, -12), ClipsDescendants = true, Parent = main })
local cover = frame({ BackgroundColor3 = Theme.Background, Size = sc(1, 1), ZIndex = 5, Visible = false,
    Parent = holder }) -- fades out to reveal the new page
local pages, tabs, tabOrder = {}, {}, table.clone(TABS)
local TAB_STEP, ROW_STEP = 44, 42

local function newPage(name)
    local scroller = create("ScrollingFrame", {
        Name = name, BackgroundTransparency = 1, BorderSizePixel = 0, Size = sc(1, 1), CanvasSize = u2(),
        AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y,
        ScrollBarThickness = 2, ScrollBarImageColor3 = Theme.Stroke, Visible = false, Parent = holder,
    })
    local columns = {}
    for i = 1, 2 do
        columns[i] = frame({ Size = u2(0.5, -3, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
            Position = u2((i - 1) * 0.5, (i - 1) * 3, 0, 0), Parent = scroller }, { list(6) })
    end
    pages[name] = { frame = scroller, columns = columns }
end

local pill = frame({ BackgroundColor3 = Theme.SurfaceHi, Size = u2(1, -12, 0, 40), Position = px(6, 0),
    Parent = nav }, { corner() }) -- highlight that glides between tabs
local function slot(name) return px(6, (table.find(tabOrder, name) - 1) * TAB_STEP) end

local pageToken = 0
local function animatePage(name, direction)
    for i, column in ipairs(pages[name].columns) do
        local x = column.Position.X
        local pop = column:FindFirstChildOfClass("UIScale") or uiScale(1, column)
        pop.Scale = animStyle == "Pop" and 0.9 or 1
        column.Position = u2(x.Scale, x.Offset, 0, animStyle == "Slide" and 28 * direction or 0)
        after((i - 1) * 0.05, function()
            tween(column, { Position = u2(x.Scale, x.Offset, 0, 0) }, 0.34, QUINT)
            tween(pop, { Scale = 1 }, 0.34, BACK)
        end)
    end
    for _, column in ipairs(pages[name].columns) do
        local index = 0
        for _, child in ipairs(column:GetChildren()) do
            if child:IsA("Frame") then
                popIn(child, index * 0.07, 0.9)
                index += 1
            end
        end
    end
    pageToken += 1
    local token = pageToken
    cover.Visible, cover.BackgroundTransparency = true, 0
    tween(cover, { BackgroundTransparency = 1 }, 0.26)
    after(0.27, function()
        if token == pageToken then cover.Visible = false end
    end)
end

local currentTab
local function selectTab(name)
    if currentTab == name then return end
    local previous = currentTab
    currentTab = name
    for tabName, tab in pairs(tabs) do
        local active = tabName == name
        tween(tab.label, { TextColor3 = active and Theme.Text or Theme.Muted })
        tab.icon(active and Theme.Accent or Theme.Muted)
        pages[tabName].frame.Visible = active
        if active then
            tab.pop.Scale = 0.55
            tween(tab.pop, { Scale = 1 }, 0.4, BACK)
        end
    end
    tween(pill, { Position = slot(name) }, 0.34, QUINT)
    if previous then
        animatePage(name, table.find(tabOrder, name) > table.find(tabOrder, previous) and 1 or -1)
    end
end

local openSwitcher
for i, name in ipairs(TABS) do
    local btn = clickable({ Size = u2(1, -12, 0, 40), Position = px(6, (i - 1) * TAB_STEP), ZIndex = 2, Parent = nav })
    local iconArea = frame({ Size = px(28, 28), AnchorPoint = MID, Position = px(20, 20), Parent = btn })
    local pop, icon = uiScale(1, iconArea), buildIcon(name, iconArea, 20, Theme.Muted)
    local label = text({ Text = name, Font = Theme.FontBold, TextColor3 = Theme.Muted,
        Position = px(42, 0), Size = u2(1, -62, 1, 0), Parent = btn })
    local grip = clickable({ Size = px(18, 32), Position = u2(1, -20, 0.5, -16), Parent = btn })
    local charge = frame({ BackgroundColor3 = Theme.AccentDim, AnchorPoint = Vector2.new(0, 1),
        Position = sc(0, 1), Size = sc(1, 0), Parent = grip }, { corner(6) }) -- fills up while held
    for _, y in ipairs({ 11, 18 }) do dot(grip, Theme.Muted, px(7, y), 4, 2) end
    grip.InputBegan:Connect(function(input)
        if not isPress(input) then return end
        stopHold()
        holdFill = charge
        local id = holdId
        play(charge, TweenInfo.new(HOLD_TIME, Enum.EasingStyle.Linear), { Size = sc(1, 1) })
        task.delay(HOLD_TIME, function()
            if holdId ~= id then return end
            stopHold()
            openSwitcher()
        end)
    end)
    grip.MouseLeave:Connect(stopHold)

    tabs[name] = { pop = pop, button = btn, label = label, icon = icon }
    onHover(btn, function(over)
        tween(label, { Position = px(over and 46 or 42, 0) })
        tween(iconArea, { Rotation = over and -12 or 0 }, 0.25, BACK)
        if currentTab ~= name then tween(label, { TextColor3 = over and Theme.Text or Theme.Muted }) end
    end)
    btn.MouseButton1Click:Connect(function() selectTab(name) end)
    newPage(name)
end

local function popup(z) -- dimmed layer over the window
    local layer = clickable({ BackgroundColor3 = rgb(10, 13, 18), BackgroundTransparency = 1, Size = sc(1, 1),
        ZIndex = z, Visible = false, Parent = main }, { corner(10) })
    layer:SetAttribute("Silent", true)
    return layer
end

-- ====== TAB SWITCHER (drag to reorder) ======
do
    local overlay, cardScale = popup(20), uiScale()
    local card = frame({ BackgroundColor3 = Theme.Sidebar, Size = px(264, 108 + #TABS * ROW_STEP),
        AnchorPoint = MID, Position = CENTER, Active = true, Parent = overlay },
        { corner(12), create("UIStroke", { Color = Theme.Stroke }), cardScale })
    text({ Text = "Reorder tabs", Font = Theme.FontBold, TextSize = 15,
        Position = px(14, 10), Size = u2(1, -28, 0, 20), Parent = card })
    text({ Text = "Drag a tab up or down", TextSize = 12, TextColor3 = Theme.Muted,
        Position = px(14, 30), Size = u2(1, -28, 0, 16), Parent = card })
    local rowArea = frame({ Position = px(12, 56), Size = u2(1, -24, 0, #TABS * ROW_STEP), Parent = card })

    local rows = {}
    local function rowSlot(index) return px(0, (index - 1) * ROW_STEP) end
    local function applyOrder() -- move the sidebar to match
        for _, name in ipairs(tabOrder) do tween(tabs[name].button, { Position = slot(name) }, 0.35, QUINT) end
        tween(pill, { Position = slot(currentTab) }, 0.35, QUINT)
    end

    for _, name in ipairs(TABS) do
        local row = clickable({ BackgroundColor3 = Theme.Surface, Size = u2(1, 0, 0, 36), Parent = rowArea },
            { corner() })
        local outline = create("UIStroke", { Color = Theme.Accent, Transparency = 1,
            ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = row })
        buildIcon(name, frame({ Size = px(28, 28), Position = px(6, 4), Parent = row }), 20, Theme.Accent)
        text({ Text = name, Font = Theme.FontBold, Position = px(42, 0), Size = u2(1, -70, 1, 0), Parent = row })
        for x = 0, 1 do
            for y = 0, 2 do dot(row, Theme.Muted, u2(1, -18 + x * 6, 0, 11 + y * 6), 3) end
        end
        rows[name] = row

        beginDrag(row, function(position)
            local startY, startOffset = position.Y, row.Position.Y.Offset
            row.ZIndex = 3
            tween(row, { BackgroundColor3 = Theme.SurfaceHi })
            tween(outline, { Transparency = 0.2 })
            local function move(to)
                local y = math.clamp(startOffset + (to.Y - startY) / scale.Scale, 0, (#tabOrder - 1) * ROW_STEP)
                row.Position = px(0, y)
                local target, current = math.floor(y / ROW_STEP + 0.5) + 1, table.find(tabOrder, name)
                if target == current then return end
                table.remove(tabOrder, current)
                table.insert(tabOrder, target, name)
                for i, other in ipairs(tabOrder) do
                    if other ~= name then tween(rows[other], { Position = rowSlot(i) }, 0.2) end
                end
            end
            return move, function()
                row.ZIndex = 1
                tween(row, { Position = rowSlot(table.find(tabOrder, name)), BackgroundColor3 = Theme.Surface }, 0.2)
                tween(outline, { Transparency = 1 })
                applyOrder()
            end
        end)
    end

    local done = clickable({ Text = "Done", Font = Theme.FontBold, TextColor3 = Theme.Background,
        BackgroundColor3 = Theme.Accent, Position = u2(0, 12, 1, -42), Size = u2(1, -24, 0, 30), Parent = card },
        { corner() })
    done.MouseButton1Click:Connect(function()
        applyOrder()
        tween(overlay, { BackgroundTransparency = 1 }, 0.18)
        tween(cardScale, { Scale = 0.86 }, 0.18)
        tween(card, { Position = u2(0.5, 0, 0.5, 30) }, 0.18)
        after(0.18, function() overlay.Visible = false end)
    end)

    function openSwitcher()
        overlay.Visible = true
        cardScale.Scale, card.Position = 0.86, u2(0.5, 0, 0.5, 30)
        tween(overlay, { BackgroundTransparency = 0.3 }, 0.2)
        tween(cardScale, { Scale = 1 }, 0.35, BACK)
        tween(card, { Position = CENTER }, 0.35, QUINT)
        for i, name in ipairs(tabOrder) do
            local row = rows[name]
            row.Position = px(14, (i - 1) * ROW_STEP)
            task.delay(0.04 + i * 0.035, function()
                if table.find(tabOrder, name) == i then tween(row, { Position = rowSlot(i) }, 0.3, QUINT) end
            end)
        end
    end
end

-- ====== COMPONENTS ======
local function expand(box, open, height) -- grows or collapses a clipped box
    box:SetAttribute("Open", open)
    if open then box.Visible = true end
    tween(box, { Size = u2(box.Size.X.Scale, box.Size.X.Offset, 0, open and height or 0) }, 0.28, QUINT)
    if not open then
        after(0.29, function()
            if not box:GetAttribute("Open") then box.Visible = false end
        end)
    end
end

local function fadeIn(obj, prop, wait)
    obj[prop] = 1
    after(wait, function() tween(obj, { [prop] = 0 }, 0.2) end)
end

local function flipArrow(arrow, open)
    arrow.Text, arrow.TextTransparency = open and "▲" or "▼", 1
    tween(arrow, { TextTransparency = 0 }, 0.25)
end

local function ripple(button)
    button.ClipsDescendants = true
    button.MouseButton1Click:Connect(function()
        local wave = frame({ BackgroundColor3 = WHITE, BackgroundTransparency = 0.75, AnchorPoint = MID,
            Position = CENTER, Size = px(0, 0), Parent = button }, { round() })
        wave:SetAttribute("Fixed", true)
        tween(wave, { Size = sc(1.3, 3), BackgroundTransparency = 1 }, 0.45)
        after(0.46, function() wave:Destroy() end)
    end)
end

local function printer(name)
    return function(value) print(name, value) end
end

local function panel(page, side, title)
    local p = frame({ BackgroundColor3 = Theme.Sidebar, Size = u2(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
        LayoutOrder = nextOrder(), Parent = page.columns[side] }, { corner(), padding(10), list(6) })
    p:SetAttribute("Id", page.frame.Name .. "/" .. title)
    text({ Text = title, TextSize = 12, TextColor3 = Theme.Muted, Size = u2(1, 0, 0, 16),
        LayoutOrder = nextOrder(), Parent = p })
    return p
end

local function stack(p) -- a row that grows when its list or swatches open
    return frame({ Size = u2(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = nextOrder(),
        Parent = p }, { list(4) })
end

local binds, capturing = {}, nil
local modePopup

local function closeModes()
    if modePopup then
        modePopup:Destroy()
        modePopup = nil
    end
end

local function openModes(chip, b) -- right-click menu on a keybind
    closeModes()
    local catcher = clickable({ Size = sc(1, 1), ZIndex = 30, Parent = main }) -- click outside to close
    catcher:SetAttribute("Silent", true)
    catcher.MouseButton1Click:Connect(closeModes)
    catcher.MouseButton2Click:Connect(closeModes)
    modePopup = catcher

    local at = (chip.AbsolutePosition - main.AbsolutePosition) / scale.Scale
    local x = math.clamp(at.X + chip.AbsoluteSize.X / scale.Scale - 100, 6, WINDOW.X - 106)
    local y = at.Y + 24
    if y + 86 > WINDOW.Y then y = at.Y - 90 end -- open upward near the bottom
    local card = frame({ BackgroundColor3 = Theme.Sidebar, Position = px(x, y), Size = px(100, 86), Active = true,
        Parent = catcher }, { corner(7), padding(4), list(2), create("UIStroke", { Color = Theme.Stroke }) })
    for i, mode in ipairs({ "Hold", "Toggle", "Always" }) do
        local picked = b.mode == mode
        local item = clickable({ Text = mode, Font = picked and Theme.FontBold or Theme.Font,
            TextColor3 = picked and Theme.Accent or Theme.Text, BackgroundColor3 = Theme.SurfaceHi,
            BackgroundTransparency = 1, Size = u2(1, 0, 0, 24), LayoutOrder = i, Parent = card }, { corner(5) })
        onHover(item, function(over) tween(item, { BackgroundTransparency = over and 0 or 1 }) end)
        if animations then
            item.TextTransparency = 1
            after(i * 0.04, function() tween(item, { TextTransparency = 0 }, 0.2) end)
        end
        item.MouseButton1Click:Connect(function()
            b.setMode(mode)
            closeModes()
        end)
    end
    popIn(card, 0, 0.7)
end
local controls = {} -- every saveable control: controls[id] = { get, set }
local function register(p, name, get, set)
    local prefix = (p:GetAttribute("Id") or "") .. "/" .. name
    local id, n = prefix, 1
    while controls[id] do
        n += 1
        id = prefix .. "#" .. n
    end
    controls[id] = { get = get, set = set }
end

local function keyName(key)
    local mouse = key.Name:match("^MouseButton(%d)")
    return mouse and ("Mouse " .. mouse) or key.Name
end

-- bind (optional): { key = ..., mode = "Hold" or "Toggle", onHold = function(down) }
local function checkbox(p, name, default, callback, bind)
    callback = callback or printer(name)
    local state = default == true
    local r = clickable({ Size = u2(1, 0, 0, 24), LayoutOrder = nextOrder(), Parent = p })
    local label = text({ Text = name, Size = u2(1, -28, 1, 0), Parent = r })
    local box = frame({ BackgroundColor3 = Theme.SurfaceHi, Size = px(18, 18), AnchorPoint = MID,
        Position = u2(1, -9, 0.5, 0), Parent = r }, { corner(5) })
    local boxScale = uiScale(1, box)
    local tick = text({ Text = "✓", Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = Theme.Background,
        TextXAlignment = Enum.TextXAlignment.Center, Size = sc(1, 1), Parent = box })
    local function render()
        tween(box, { BackgroundColor3 = state and Theme.Accent or Theme.SurfaceHi })
        tween(tick, { TextTransparency = state and 0 or 1 })
        tween(label, { TextColor3 = state and Theme.Text or Theme.Muted })
        label.Font = state and Theme.FontBold or Theme.Font
        label:SetAttribute("Role", state and "bold" or "regular")
    end
    local sync -- keeps "Always" keybinds matched to the checkbox
    local function set(value)
        state = value
        if sync then sync() end
        render()
        boxScale.Scale = 0.65
        tween(boxScale, { Scale = 1 }, 0.35, BACK)
        callback(state)
    end
    r.MouseButton1Click:Connect(function() set(not state) end)
    onHover(r, function(over)
        tween(boxScale, { Scale = over and 1.15 or 1 }, 0.25, BACK)
        tween(label, { Position = px(over and 3 or 0, 0) })
    end)
    render()
    if p:GetAttribute("Id") and not p:GetAttribute("Id"):match("^Settings/") then
        table.insert(switchOffs, function()
            if state then set(false) end
        end)
    end
    if not bind then
        register(p, name, function() return state end, function(v)
            if type(v) == "boolean" and v ~= state then set(v) end
        end)
        return
    end

    local b = { name = name, key = bind.key, mode = bind.mode or "Toggle", onHold = bind.onHold or printer(name .. " held") }
    local chip = clickable({ BackgroundColor3 = Theme.SurfaceHi, TextSize = 11, TextColor3 = Theme.Muted,
        AutomaticSize = Enum.AutomaticSize.X, Size = px(0, 20), AnchorPoint = Vector2.new(1, 0.5),
        Position = u2(1, -26, 0.5, 0), Parent = r }, { corner(5), padding(0, 7) })
    local pulse
    function b.render()
        if pulse then pulse:Cancel(); pulse = nil end
        chip.TextTransparency = 0
        chip.Text = b.press and keyName(b.key) or keyName(b.key) .. "  " .. b.mode
    end
    b.press = bind.press -- custom key action instead of flipping the checkbox
    function b.flip() set(not state) end
    function b.enabled() return state end
    b.render()
    chip.MouseButton1Click:Connect(function() -- rebind
        if capturing then capturing.render() end
        capturing = b
        chip.Text = "Press a key"
        pulse = play(chip, TweenInfo.new(0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
            { TextTransparency = 0.7 })
    end)
    function sync()
        if b.mode == "Always" and b.held ~= state then
            b.held = state
            b.onHold(state)
        end
    end
    function b.setMode(mode)
        if mode == b.mode then return end
        if b.held then
            b.held = false
            b.onHold(false)
        end
        b.mode = mode
        b.render()
        sync()
    end
    chip.MouseButton2Click:Connect(function()
        if b.press then return end
        if capturing then
            capturing.render()
            capturing = nil
        end
        openModes(chip, b)
    end)
    table.insert(binds, b)
    register(p, name, function()
        return { on = state, key = b.key.Name, keyType = tostring(b.key.EnumType), mode = b.mode }
    end, function(v)
        if type(v) ~= "table" then return end
        if b.held then
            b.held = false
            b.onHold(false)
        end
        local enum = v.keyType == "KeyCode" and Enum.KeyCode or Enum.UserInputType
        b.key = enum[v.key]
        b.setMode(v.mode)
        b.render()
        if v.on ~= state then set(v.on) end
    end)
end

local function makeTrack(parent, position, size, alpha, reach) -- the bar used by every slider
    local track = frame({ BackgroundColor3 = Theme.SurfaceHi, Position = position, Size = size, Parent = parent },
        { round() })
    local bar = frame({ BackgroundColor3 = WHITE, Size = sc(alpha, 1), Parent = track },
        { round(), create("UIGradient", { Color = ColorSequence.new(Theme.AccentDim, Theme.Accent) }) })
    local knob = frame({ BackgroundColor3 = Theme.Text, Size = px(6, 14), ZIndex = 2, AnchorPoint = MID,
        Position = sc(alpha, 0.5), Parent = track }, { round() })
    local hit = clickable({ Size = u2(1, 0, 0, reach), Position = u2(0, 0, 0.5, -reach / 2), ZIndex = 3,
        Parent = track })
    hit:SetAttribute("Silent", true)
    onHover(hit, function(over) tween(knob, { Size = over and px(9, 18) or px(6, 14) }) end)
    local function alphaAt(point)
        return math.clamp((point.X - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
    end
    return hit, bar, knob, alphaAt
end

local function slider(p, name, min, max, default, callback)
    callback = callback or printer(name)
    local value = default
    local r = frame({ Size = u2(1, 0, 0, 36), LayoutOrder = nextOrder(), Parent = p })
    text({ Text = name, TextColor3 = Theme.Muted, Size = u2(1, -44, 0, 18), Parent = r })
    local number = text({ Text = tostring(default), TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Right, Position = u2(1, -44, 0, 0), Size = px(44, 18), Parent = r })
    local hit, bar, knob, alphaAt = makeTrack(r, px(0, 25), u2(1, 0, 0, 6), (default - min) / (max - min), 20)
    local function apply(new)
        new = math.clamp(new, min, max)
        if new == value then return end
        value = new
        local a = (value - min) / (max - min)
        number.Text = tostring(value)
        tween(bar, { Size = sc(a, 1) }, 0.06)
        tween(knob, { Position = sc(a, 0.5) }, 0.06)
        callback(value)
    end
    local function update(position) apply(math.floor(min + (max - min) * alphaAt(position) + 0.5)) end
    register(p, name, function() return value end, function(v)
        if type(v) == "number" then apply(v) end
    end)
    beginDrag(hit, function(position)
        update(position)
        return update
    end)
end

local function dropdown(p, name, options, default, callback)
    callback = callback or printer(name)
    local wrap = stack(p)
    text({ Text = name, TextColor3 = Theme.Muted, Size = u2(1, 0, 0, 18), LayoutOrder = 1, Parent = wrap })
    local head = clickable({ BackgroundColor3 = Theme.SurfaceHi, Size = u2(1, 0, 0, 28), LayoutOrder = 2,
        Parent = wrap }, { corner(6) })
    local current = text({ Text = default, Position = px(10, 0), Size = u2(1, -38, 1, 0), Parent = head })
    local arrow = text({ Text = "▼", TextSize = 8, TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Center, Position = u2(1, -28, 0, 0), Size = u2(0, 28, 1, 0),
        Parent = head })
    local menu = frame({ BackgroundColor3 = Theme.Surface, Size = u2(1, 0, 0, 0), ClipsDescendants = true,
        Visible = false, LayoutOrder = 3, Parent = wrap }, { corner(6), padding(4), list(2) })
    local items = {}
    local function open(show)
        expand(menu, show, #options * 26 + 6)
        flipArrow(arrow, show)
        if show then
            for i, item in ipairs(items) do fadeIn(item, "TextTransparency", i * 0.04) end
        end
    end
    head.MouseButton1Click:Connect(function() open(not menu:GetAttribute("Open")) end)
    register(p, name, function() return current.Text end, function(v)
        if v ~= current.Text and table.find(options, v) then
            current.Text = v
            callback(v)
        end
    end)
    for i, option in ipairs(options) do
        local item = clickable({ Text = option, TextColor3 = Theme.Muted, BackgroundColor3 = Theme.SurfaceHi,
            BackgroundTransparency = 1, Size = u2(1, 0, 0, 24), LayoutOrder = i, Parent = menu }, { corner(5) })
        items[i] = item
        onHover(item, function(over)
            tween(item, { BackgroundTransparency = over and 0 or 1, TextColor3 = over and Theme.Text or Theme.Muted })
        end)
        item.MouseButton1Click:Connect(function()
            current.Text, current.TextTransparency = option, 1
            tween(current, { TextTransparency = 0 }, 0.25)
            open(false)
            callback(option)
        end)
    end
end

local function colorPicker(p, name, default, callback)
    callback = callback or printer(name)
    local wrap = stack(p)
    local r = clickable({ Size = u2(1, 0, 0, 24), LayoutOrder = 1, Parent = wrap })
    text({ Text = name, TextColor3 = Theme.Muted, Size = u2(1, -28, 1, 0), Parent = r })
    local preview = dot(r, default, u2(1, -16, 0.5, -7), 14)
    local swatches = frame({ Size = u2(1, 0, 0, 0), ClipsDescendants = true, Visible = false, LayoutOrder = 2,
        Parent = wrap }, { list(8, { FillDirection = Enum.FillDirection.Horizontal,
            HorizontalAlignment = Enum.HorizontalAlignment.Right }) })
    local made = {}
    local chosen -- nil until the player picks one, so the default can follow the theme
    local function choose(color)
        chosen = color
        preview:SetAttribute("Fixed", true)
        tween(preview, { BackgroundColor3 = color }, 0.25)
        callback(color)
    end
    register(p, name, function() return chosen and chosen:ToHex() or false end, function(v)
        if type(v) == "string" then
            choose(Color3.fromHex(v))
        elseif v == false and chosen then -- back to the default color
            choose(default)
            chosen = nil
            preview:SetAttribute("Fixed", nil)
        end
    end)
    r.MouseButton1Click:Connect(function()
        local show = not swatches:GetAttribute("Open")
        expand(swatches, show, 22)
        if show then
            for i, swatch in ipairs(made) do fadeIn(swatch, "BackgroundTransparency", i * 0.04) end
        end
    end)
    for i, color in ipairs({ Theme.Accent, Theme.Text, rgb(120, 160, 220), rgb(176, 152, 214),
        rgb(218, 142, 150), rgb(214, 184, 128) }) do
        local swatch = clickable({ BackgroundColor3 = color, Size = px(18, 18), LayoutOrder = i, Parent = swatches },
            { round() })
        made[i] = swatch
        swatch:SetAttribute("Fixed", true) -- theme changes leave it alone
        swatch.MouseButton1Click:Connect(function()
            expand(swatches, false)
            choose(color)
        end)
    end
end

local function button(p, name, callback)
    callback = callback or printer(name)
    local btn = clickable({ Text = name, Font = Theme.FontBold, BackgroundColor3 = Theme.SurfaceHi,
        Size = u2(1, 0, 0, 30), LayoutOrder = nextOrder(), Parent = p }, { corner(6) })
    onHover(btn, function(over) tween(btn, { BackgroundColor3 = over and Theme.Stroke or Theme.SurfaceHi }) end)
    ripple(btn)
    pressable(btn)
    btn.MouseButton1Click:Connect(function() callback(true) end)
    return btn
end

local function textbox(p, placeholder, callback)
    callback = callback or printer(placeholder)
    local box = create("TextBox", {
        PlaceholderText = placeholder, PlaceholderColor3 = Theme.Muted, Text = "",
        Font = Theme.Font, TextSize = 13, TextColor3 = Theme.Text, ClearTextOnFocus = false,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundColor3 = Theme.SurfaceHi,
        BorderSizePixel = 0, Size = u2(1, 0, 0, 30), LayoutOrder = nextOrder(), Parent = p,
    }, { corner(6), padding(0, 10) })
    box.FocusLost:Connect(function(enter)
        if enter then callback(box.Text) end
    end)
end

local startCamera = workspace.CurrentCamera
local startFov, startTime = startCamera and startCamera.FieldOfView, Lighting.ClockTime

-- ====== TAB CONTENT (downloaded by loader.lua) ======
-- Combat, Visuals, World, Misc and Rage each get two empty background panels.
-- The left panel is filled by tabs/<tab>/<tab>1.lua and the right panel by tabs/<tab>/<tab>2.lua.
-- A remote file gets (ui, page, panel) and can either `return function(ui, page, panel) ... end`
-- or read them with `local ui, page, panel = ...`. Calling ui.panel(page, 1 or 2, "Title") returns the
-- empty background panel for that side; ui.checkbox / ui.slider / etc. then add controls to it.

local function loadPanel(baseUi, fileName, panelObj, page, side)
    -- Remote files are written as function(ui, page) and call ui.panel(page, side, title).
    -- That call hands back the empty background panel that already exists instead of making a second one.
    local ui = table.clone(baseUi)
    function ui.panel(target, whichSide, title)
        if target == page and whichSide == side and panelObj and panelObj.Parent then
            local label = panelObj:FindFirstChildOfClass("TextLabel")
            if label and title then label.Text = title end
            return panelObj
        end
        return panel(target, whichSide, title)
    end
    local chunk = modules.tabs[fileName]
    if not chunk then return end -- the loader already warned
    task.spawn(function()
        local ok, result = pcall(chunk, ui, page, panelObj)
        if ok and type(result) == "function" then ok, result = pcall(result, ui, page, panelObj) end
        if not ok then warn("Frost: " .. fileName .. ".lua errored: " .. tostring(result)) end
    end)
end

do
    local ui = { panel = panel, checkbox = checkbox, colorPicker = colorPicker, slider = slider,
        dropdown = dropdown, button = button, textbox = textbox }
    for _, name in ipairs({ "Combat", "Visuals", "World", "Misc", "Rage" }) do
        local page = pages[name]
        local left = panel(page, 1, "Main") -- empty, filled by <tab>1.lua
        local right = panel(page, 2, "Extra") -- empty, filled by <tab>2.lua
        local key = name:lower()
        loadPanel(ui, key .. "1", left, page, 1)
        loadPanel(ui, key .. "2", right, page, 2)
    end
end

-- ====== PLAYER LIST + TOP BAR + KEYBINDS + WATERMARK (downloaded by loader.lua) ======
local playerList, topBar, notice -- set once their files have loaded
local visible = false -- the whole UI (Insert)
local menuShown, listShown = true, false -- which windows the top bar has open
-- The Keybinds panel keeps its state on the binds table (binds.keyPanel once its file has loaded, binds.keysShown):
-- this script is close to Luau's limit of 200 local variables, so it gets no new top-level locals. Only the array
-- part of binds is ever iterated, so the extra fields are harmless. The watermark does the same
-- (binds.watermark, binds.watermarkAlways).
binds.keysShown = true
binds.modDetectOn = true -- Settings > Mod Detection (the module lives in binds.modDetect once loaded)
local refreshUI -- shows / hides everything to match the flags above

function arrange(smooth)
    local camera = workspace.CurrentCamera
    if not camera then return end
    local v = camera.ViewportSize
    -- side by side when both are open and there is room
    docked = menuShown and listShown and playerList ~= nil and playerList.Place ~= nil and dockRoom(v) >= 0.6
    fit(smooth)
    local free = v.Y - 20 - BAR_SPACE * 2
    local s = math.min(userScale * math.min(1, (v.X - 20) / WINDOW.X, free / WINDOW.Y), dockRoom(v))
    local menuAt = docked and u2(0.5, -(LIST_SIZE.X + LIST_GAP) / 2 * s, 0.5, 0) or CENTER
    if smooth then tween(main, { Position = menuAt }, 0.35, QUINT) else main.Position = menuAt end
    if binds.keyPanel then
        -- default spot for the Keybinds panel: just left of the menu, tops aligned (ignored once it has been dragged)
        local menuCenterX = v.X / 2 + (docked and -(LIST_SIZE.X + LIST_GAP) / 2 * s or 0)
        binds.keyPanel:PlaceLeftOf(menuCenterX - WINDOW.X / 2 * s - LIST_GAP, v.Y / 2 - WINDOW.Y / 2 * s, s)
    end
    if playerList and playerList.Place then
        if docked then
            playerList:Place(u2(0.5, (WINDOW.X + LIST_GAP) / 2 * s, 0.5, 0), s)
        else
            playerList:Place(CENTER, math.min(1, (v.X - 20) / LIST_SIZE.X, free / LIST_SIZE.Y))
        end
    end
end

if workspace.CurrentCamera then
    connect(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), function() arrange() end)
end
table.insert(switchOffs, function() -- Unload UI
    if playerList then playerList:Unload() end
    if binds.watermark then binds.watermark:Unload() end
    if topBar then topBar:Unload() end
    if binds.modDetect then binds.modDetect:Unload() end
    if notice then notice:Unload() end
    if binds.keyPanel then binds.keyPanel:Unload() end
end)

local function loadModule(name, context)
    local factory = modules.ui[name]
    if not factory or not gui.Parent then return end -- failed to download, or unloaded
    local made, result = pcall(factory, context)
    if not made then return warn("Frost: " .. name .. " errored: " .. tostring(result)) end
    return result
end

task.spawn(function()
    if not gui.Parent then gui.AncestryChanged:Wait() end -- these need the menu on screen
    playerList = loadModule("playerlist", { Theme = Theme, Gui = gui })
    if not gui.Parent then return end
    binds.watermark = loadModule("watermark", { Theme = Theme, Gui = gui })
    if not gui.Parent then return end
    binds.keyPanel = loadModule("keybind", { Theme = Theme, Gui = gui, Binds = binds })
    if not gui.Parent then return end
    topBar = loadModule("topbar", { Theme = Theme, Gui = gui, Items = {
        { name = "Menu", icon = "menu", isOn = function() return menuShown end, toggle = function()
            menuShown = not menuShown
            refreshUI()
        end },
        { name = "Player List", icon = "users", isOn = function() return listShown end, toggle = function()
            listShown = not listShown
            refreshUI()
        end },
        { name = "Keybinds", icon = "keyboard", isOn = function() return binds.keysShown end, toggle = function()
            binds.keysShown = not binds.keysShown
            refreshUI()
        end },
    } })
    if not gui.Parent then return end
    if not topBar then listShown = true end -- without the bar, keep the list reachable
    refreshUI()
    notice = loadModule("notfication", { Theme = Theme, Gui = gui })
    if notice and gui.Parent then refreshUI() end
    if not gui.Parent then return end
    binds.modDetect = loadModule("moddetection", { Theme = Theme, Gui = gui, Enabled = binds.modDetectOn,
        Notify = function(title, message, seconds)
            if notice then notice:Notify(title, message, seconds) end
        end })
end)

-- ====== SETTINGS TAB ======
local toggleMenu, unload -- set near the bottom
local hotkeyOn = true
do
    -- right panel: HUD
    local hud = panel(pages.Settings, 2, "HUD")
    checkbox(hud, "Menu Hotkey", true, function(on) hotkeyOn = on end, {
        key = Enum.KeyCode.Insert,
        press = function()
            if hotkeyOn then toggleMenu() end
        end,
    })
    checkbox(hud, "Animations", true, function(on) animations = on end)
    checkbox(hud, "Mod Detection", true, function(on)
        binds.modDetectOn = on
        if binds.modDetect then binds.modDetect:SetEnabled(on) end
    end)
    checkbox(hud, "Click Sounds", true, function(on) clickSound.Volume = on and 0.5 or 0 end)
    checkbox(hud, "Watermark Always On", false, function(on) binds.watermarkAlways = on end)
    dropdown(hud, "Animation Style", { "Slide", "Fade", "Pop" }, "Slide", function(v) animStyle = v end)
    slider(hud, "Animation Speed", 25, 200, 100, function(v) animSpeed = v / 100 end)
    checkbox(hud, "Snowflakes", true, function(on)
        snowEnabled = on
        refreshSnow()
    end)
    slider(hud, "Blur intensity", 0, 40, blurAmount, function(v)
        blurAmount = v
        refreshBlur()
    end)

    -- unload: click twice, so it can't happen by accident
    local unloadButton, armed
    unloadButton = button(hud, "Unload UI", function()
        if armed then
            armed = false
            unload()
            return
        end
        armed = true
        unloadButton.Text = "Click again to unload"
        task.delay(3, function()
            armed = false
            unloadButton.Text = "Unload UI"
        end)
    end)

    -- left panel: configs
    local left = panel(pages.Settings, 1, "Configs")
    local configs, selected, rows = {}, nil, {}
    local remote -- server saving; optional extra on top of the disk files below

    -- Disk storage: one JSON file per config in the executor's workspace folder. That folder is the same in
    -- every game, so configs saved in one game show up in the list in the next one.
    -- Needs writefile / readfile / isfolder / makefolder / listfiles; without them configs last for this session only.
    local disk = { dir = "FrostClient/configs" }
    do
        local HttpService = game:GetService("HttpService")
        local api = type(writefile) == "function" and type(readfile) == "function"
            and type(isfolder) == "function" and type(makefolder) == "function"
            and type(listfiles) == "function"
        if api then
            for _, folder in ipairs({ "FrostClient", disk.dir }) do
                if not isfolder(folder) then pcall(makefolder, folder) end
            end
            api = isfolder(disk.dir)
        end
        disk.ok = api
        function disk.valid(name) -- only characters that are safe in a file name
            return type(name) == "string" and name ~= "" and name:match("^[%w _%-]+$") ~= nil
        end
        function disk.path(name) return disk.dir .. "/" .. name .. ".json" end
        function disk.save(name, data)
            if not disk.valid(name) then
                warn("Frost: config '" .. tostring(name) .. "' has characters that cannot be used in a file name; not saved to disk")
                return false
            end
            local ok, err = pcall(function() writefile(disk.path(name), HttpService:JSONEncode(data)) end)
            if not ok then warn("Frost: could not write config '" .. name .. "': " .. tostring(err)) end
            return ok
        end
        function disk.delete(name)
            if not disk.valid(name) then return end
            if type(delfile) == "function" and type(isfile) == "function" and isfile(disk.path(name)) then
                local ok, err = pcall(delfile, disk.path(name))
                if not ok then warn("Frost: could not delete config '" .. name .. "': " .. tostring(err)) end
            end
        end
        function disk.loadAll(into) -- fills into[name] = data from the folder
            local okList, files = pcall(listfiles, disk.dir)
            if not okList or type(files) ~= "table" then return end
            for _, path in ipairs(files) do
                local name = tostring(path):match("([^/\\]+)%.json$")
                if name then
                    local okRead, raw = pcall(readfile, path)
                    local okParse, data = false, nil
                    if okRead then okParse, data = pcall(HttpService.JSONDecode, HttpService, raw) end
                    if okParse and type(data) == "table" then
                        into[name] = data
                    else
                        warn("Frost: skipped unreadable config file '" .. name .. ".json'")
                    end
                end
            end
        end
    end

    local listBox = frame({ BackgroundColor3 = Theme.Surface, Size = u2(1, 0, 0, 0),
        AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = nextOrder(), Parent = left },
        { corner(), padding(4), list(3), create("UIStroke", { Color = Theme.Stroke }) })

    local fresh -- the config that was just created
    local function render()
        for _, row in ipairs(rows) do row:Destroy() end
        table.clear(rows)
        local names = {}
        for name in pairs(configs) do table.insert(names, name) end
        table.sort(names)
        for i, name in ipairs(names) do
            local row = clickable({ Text = name, BackgroundColor3 = name == selected and Theme.SurfaceHi or Theme.Surface,
                Size = u2(1, 0, 0, 26), LayoutOrder = i, Parent = listBox }, { corner(6) })
            row.MouseButton1Click:Connect(function()
                selected = name
                render()
            end)
            table.insert(rows, row)
            if name == fresh then popIn(row, 0, 0.6) end
        end
        if #names == 0 then
            rows[1] = text({ Text = "No configs yet", TextColor3 = Theme.Muted,
                TextXAlignment = Enum.TextXAlignment.Center, Size = u2(1, 0, 0, 32), Parent = listBox })
        end
    end

    local function persist(name)
        if disk.ok then
            if configs[name] then disk.save(name, configs[name]) else disk.delete(name) end
        end
        if not remote then return end
        task.spawn(function()
            local ok, saved = pcall(remote.InvokeServer, remote, "set", name, configs[name])
            if not (ok and saved) then warn("Frost: config change was not saved on the server") end
        end)
    end
    local function snapshot()
        local data = {}
        for id, control in pairs(controls) do data[id] = control.get() end
        return data
    end

    local actions = frame({ Size = u2(1, 0, 0, 30), LayoutOrder = nextOrder(), Parent = left },
        { list(6, { FillDirection = Enum.FillDirection.Horizontal }) })
    local function action(name, i, fn)
        local b = clickable({ Text = name, Font = Theme.FontBold, BackgroundColor3 = Theme.SurfaceHi,
            Size = u2(1 / 3, -4, 1, 0), LayoutOrder = i, Parent = actions }, { corner(6) })
        onHover(b, function(over) tween(b, { BackgroundColor3 = over and Theme.Stroke or Theme.SurfaceHi }) end)
        ripple(b)
        pressable(b)
        b.MouseButton1Click:Connect(function()
            if selected and configs[selected] then fn() end
        end)
    end
    action("Load", 1, function()
        for id, value in pairs(configs[selected]) do
            local control = controls[id]
            if control then
                local ok, err = pcall(control.set, value)
                if not ok then warn("Frost: skipped " .. id .. ": " .. tostring(err)) end
            end
        end
    end)
    action("Save", 2, function()
        configs[selected] = snapshot()
        persist(selected)
    end)
    action("Delete", 3, function()
        local name = selected
        configs[name], selected = nil, nil
        persist(name)
        render()
    end)

    text({ Text = "New config", TextColor3 = Theme.Muted, Size = u2(1, 0, 0, 18),
        LayoutOrder = nextOrder(), Parent = left })
    local nameBox = create("TextBox", {
        PlaceholderText = "Config name", PlaceholderColor3 = Theme.Muted, Text = "",
        Font = Theme.Font, TextSize = 13, TextColor3 = Theme.Text, ClearTextOnFocus = false,
        TextXAlignment = Enum.TextXAlignment.Left, BackgroundColor3 = Theme.SurfaceHi,
        BorderSizePixel = 0, Size = u2(1, 0, 0, 30), LayoutOrder = nextOrder(), Parent = left,
    }, { corner(6), padding(0, 10) })
    button(left, "Create config", function()
        -- letters, digits, spaces, "_" and "-" only, because the name becomes a file name
        local name = nameBox.Text:gsub("[^%w _%-]", ""):sub(1, 30):match("^%s*(.-)%s*$")
        if name == "" then return end
        configs[name], selected, nameBox.Text = snapshot(), name, ""
        persist(name)
        fresh = name
        render()
        fresh = nil
    end)

    if disk.ok then disk.loadAll(configs) end -- configs saved earlier, in this or any other game
    render()

    task.spawn(function()
        local found = ReplicatedStorage:WaitForChild("FrostConfigs", 10)
        if not (found and found:IsA("RemoteFunction")) then return end
        remote = found
        local ok, saved = pcall(remote.InvokeServer, remote, "list")
        if ok and type(saved) == "table" then
            for name, data in pairs(saved) do
                if configs[name] == nil then configs[name] = data end
            end
            render()
        end
    end)
end

selectTab(TABS[1])

-- ====== CLIENT SETTINGS (click your name) ======
local closeSettings
do
    local SCHEMES = { Theme.Accent, rgb(112, 160, 226), rgb(164, 142, 224), rgb(226, 96, 178),
        rgb(228, 122, 122), rgb(222, 166, 92) }
    local FROST_LOGO = { Theme.LogoLight, Theme.LogoMid, Theme.LogoDim }
    local FONTS = { -- label, regular, bold
        { "Gotham", "Gotham", "GothamMedium" }, { "Builder Sans", "BuilderSans", "BuilderSansMedium" },
        { "Source Sans", "SourceSans", "SourceSansSemibold" }, { "Ubuntu", "Ubuntu" }, { "Nunito", "Nunito" },
        { "Jura", "Jura" }, { "Roboto Mono", "RobotoMono" },
    }
    local mode, scheme = "Dark", 1

    local function isText(obj) return obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") end

    local function applyTheme() -- swaps every old theme color in the menu for the new one
        local new = table.clone(NEUTRALS[mode])
        local accent = mode == "Light" and SCHEMES[scheme]:Lerp(BLACK, 0.22) or SCHEMES[scheme]
        new.Accent, new.AccentDim = accent, accent:Lerp(new.Background, 0.45)
        new.LogoLight, new.LogoMid = accent:Lerp(WHITE, 0.22), accent:Lerp(BLACK, 0.08)
        new.LogoDim = accent:Lerp(BLACK, 0.3)
        if scheme == 1 and mode == "Dark" then
            new.LogoLight, new.LogoMid, new.LogoDim = table.unpack(FROST_LOGO)
        end

        local map = {}
        for key, color in pairs(new) do
            map[Theme[key]:ToHex()] = color
            Theme[key] = color
        end
        local function swap(obj, prop)
            local color = map[obj[prop]:ToHex()]
            if color then obj[prop] = color end
        end
        for _, obj in ipairs(gui:GetDescendants()) do
            if obj:GetAttribute("Fixed") then continue end
            if obj:IsA("GuiObject") then swap(obj, "BackgroundColor3") end
            if isText(obj) then swap(obj, "TextColor3") end
            if obj:IsA("TextBox") then
                swap(obj, "PlaceholderColor3")
            elseif obj:IsA("ScrollingFrame") then
                swap(obj, "ScrollBarImageColor3")
            elseif obj:IsA("UIStroke") then
                swap(obj, "Color")
            elseif obj:IsA("UIGradient") then
                local points = {}
                for _, k in ipairs(obj.Color.Keypoints) do
                    table.insert(points, ColorSequenceKeypoint.new(k.Time, map[k.Value:ToHex()] or k.Value))
                end
                obj.Color = ColorSequence.new(points)
            end
        end
    end

    local function applyFont(regular, bold)
        for _, obj in ipairs(gui:GetDescendants()) do
            if not isText(obj) then continue end
            local role = obj:GetAttribute("Role")
                or obj.Font == Theme.FontBold and "bold" or obj.Font == Theme.Font and "regular" or "fixed"
            obj:SetAttribute("Role", role)
            if role == "bold" then obj.Font = bold elseif role == "regular" then obj.Font = regular end
        end
        Theme.Font, Theme.FontBold = regular, bold
    end

    -- Roblox cannot blur UI, so text behind the popup is smeared into a soft halo
    local smudged = {}
    local function softFocus(on)
        if not on then
            for obj, halo in pairs(smudged) do
                halo:Destroy()
                tween(obj, { TextTransparency = 0 })
            end
            table.clear(smudged)
            return
        end
        for _, root in ipairs({ sidebar, holder }) do
            for _, obj in ipairs(root:GetDescendants()) do
                if isText(obj) and not obj:IsDescendantOf(footer) and obj.Text ~= "" and obj.Text ~= "✓"
                    and obj.TextTransparency < 0.5 then
                    local halo = create("UIStroke", { Color = obj.TextColor3, Thickness = 2.5, Transparency = 1, Parent = obj })
                    smudged[obj] = halo
                    tween(halo, { Transparency = 0.86 }, 0.2)
                    tween(obj, { TextTransparency = 0.78 }, 0.2)
                end
            end
        end
    end

    local veil = frame({ BackgroundColor3 = Theme.Background, BackgroundTransparency = 1, Size = sc(1, 1),
        ZIndex = 40, Visible = false, Parent = main }, { corner(10) }) -- softens theme and font changes
    veil:SetAttribute("Fixed", true)
    local veilId = 0
    local function crossfade()
        veilId += 1
        local id = veilId
        veil.BackgroundColor3, veil.BackgroundTransparency, veil.Visible = Theme.Background, 0.1, true
        tween(veil, { BackgroundTransparency = 1 }, 0.4)
        task.delay(0.41, function()
            if id == veilId then veil.Visible = false end
        end)
    end

    local HOME, TUCKED = u2(0, 158, 1, -8), u2(0, 136, 1, -8)
    local overlay, cardScale = popup(21), uiScale()
    local card = clickable({ BackgroundColor3 = Theme.Sidebar, Size = px(300, 382), AnchorPoint = Vector2.new(0, 1),
        Position = HOME, Parent = overlay }, -- a button, so clicks on it don't close the popup
        { corner(12), cardScale,
            create("UIStroke", { Color = Theme.Stroke, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }) })
    local function caption(value, y)
        text({ Text = value, TextSize = 12, TextColor3 = Theme.Muted, Position = px(14, y),
            Size = u2(1, -28, 0, 16), Parent = card })
    end
    text({ Text = "Client Settings", Font = Theme.FontBold, TextSize = 16, Position = px(14, 12),
        Size = u2(1, -28, 0, 24), Parent = card })

    -- light / dark switch
    local seg = frame({ BackgroundColor3 = Theme.Background, Position = px(14, 46), Size = u2(1, -28, 0, 36),
        Parent = card }, { corner(10) })
    local marker = frame({ BackgroundColor3 = Theme.SurfaceHi, Size = u2(0.5, -3, 1, -6),
        Position = u2(0.5, 0, 0, 3), Parent = seg }, { corner() })
    local options = {}
    local function renderMode()
        tween(marker, { Position = mode == "Light" and px(3, 3) or u2(0.5, 0, 0, 3) }, 0.25, QUINT)
        for name, option in pairs(options) do
            local color = name == mode and Theme.Text or Theme.Muted
            option.label.TextColor3 = color
            option.icon(color)
        end
    end
    for i, info in ipairs({ { "Light", "Sun" }, { "Dark", "Moon" } }) do
        local btn = clickable({ Size = u2(0.5, 0, 1, 0), Position = sc((i - 1) * 0.5, 0), ZIndex = 2, Parent = seg })
        local area = frame({ Size = px(18, 18), AnchorPoint = MID, Position = px(46, 18), Parent = btn })
        options[info[1]] = {
            icon = buildIcon(info[2], area, 17, Theme.Muted),
            label = text({ Text = info[1], Font = Theme.FontBold, Position = px(61, 0), Size = u2(1, -61, 1, 0),
                Parent = btn }),
        }
        btn.MouseButton1Click:Connect(function()
            if mode == info[1] then return end
            mode = info[1]
            crossfade()
            applyTheme()
            renderMode()
            area.Rotation = -120
            tween(area, { Rotation = 0 }, 0.5, BACK)
        end)
    end
    renderMode()

    caption("Color scheme", 92)
    local rings = {}
    for i, color in ipairs(SCHEMES) do
        local swatch = clickable({ BackgroundColor3 = color, Size = px(24, 24), AnchorPoint = MID,
            Position = px(29 + (i - 1) * 48, 126), Parent = card }, { round() })
        local grow = uiScale(1, swatch)
        onHover(swatch, function(over) tween(grow, { Scale = over and 1.18 or 1 }) end)
        swatch:SetAttribute("Fixed", true)
        rings[i] = create("UIStroke", { Color = Theme.Text, Thickness = 2, Transparency = i == scheme and 0 or 1,
            ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = swatch })
        swatch.MouseButton1Click:Connect(function()
            scheme = i
            grow.Scale = 0.7
            tween(grow, { Scale = 1.18 }, 0.35, BACK)
            crossfade()
            applyTheme()
            for n, ring in ipairs(rings) do tween(ring, { Transparency = n == i and 0 or 1 }) end
        end)
    end

    -- interface scale applies when you let go, so the slider doesn't slide away mid-drag
    caption("Interface scale", 150)
    local number = text({ Text = "100", TextSize = 12, TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Right, Position = u2(1, -58, 0, 150), Size = px(44, 16), Parent = card })
    local hit, bar, knob, alphaAt = makeTrack(card, px(14, 174), u2(1, -28, 0, 6), 0.5, 22)
    beginDrag(hit, function(position)
        local value
        local function move(to)
            local a = alphaAt(to)
            value = math.floor(70 + 60 * a + 0.5)
            number.Text = tostring(value)
            bar.Size, knob.Position = sc(a, 1), sc(a, 0.5)
        end
        move(position)
        return move, function()
            userScale = value / 100
            arrange(true)
        end
    end)

    -- font showcase
    local show = frame({ BackgroundColor3 = Theme.Surface, Position = px(14, 190), Size = u2(1, -28, 0, 74),
        Parent = card }, { corner(10) })
    text({ Text = "Aa", Font = Theme.FontBold, TextSize = 30, TextColor3 = Theme.Accent,
        Position = px(14, 8), Size = px(52, 40), Parent = show })
    local function sample(value, row, font, size, color)
        return text({ Text = value, Font = font, TextSize = size, TextColor3 = color,
            TextTruncate = Enum.TextTruncate.AtEnd, Position = px(72, 9 + row * 19), Size = u2(1, -78, 0, 18),
            Parent = show })
    end
    local sampleName = sample("Gotham", 0, Theme.FontBold, 14, Theme.Text)
    sample("The quick brown fox jumps", 1, Theme.Font, 12, Theme.Muted)
    sample("0123456789  !?@#&", 2, Theme.Font, 12, Theme.Muted)

    -- font picker (list opens upward)
    caption("Font", 274)
    local head = clickable({ BackgroundColor3 = Theme.SurfaceHi, Position = px(14, 294), Size = u2(1, -28, 0, 30),
        Parent = card }, { corner(7) })
    local current = text({ Text = "Gotham", Position = px(10, 0), Size = u2(1, -38, 1, 0), Parent = head })
    local arrow = text({ Text = "▼", TextSize = 8, TextColor3 = Theme.Muted, Position = u2(1, -20, 0, 0),
        Size = u2(0, 12, 1, 0), Parent = head })
    local menu = frame({ BackgroundColor3 = Theme.Surface, AnchorPoint = Vector2.new(0, 1), Position = px(14, 290),
        Size = u2(1, -28, 0, 0), ClipsDescendants = true, ZIndex = 10, Visible = false, Parent = card },
        { corner(), create("UIStroke", { Color = Theme.Stroke }) })
    local fontItems = {}
    local function openFonts(open)
        expand(menu, open, #FONTS * 26 + 8)
        flipArrow(arrow, open)
        if open then
            for i, item in ipairs(fontItems) do fadeIn(item, "TextTransparency", (#fontItems - i) * 0.03) end
        end
    end
    head.MouseButton1Click:Connect(function() openFonts(not menu:GetAttribute("Open")) end)
    for i, font in ipairs(FONTS) do
        local regular, bold = Enum.Font[font[2]], Enum.Font[font[3] or font[2]]
        local item = clickable({ Text = font[1], Font = regular, TextSize = 14, BackgroundColor3 = Theme.SurfaceHi,
            Position = px(4, 4 + (i - 1) * 26), Size = u2(1, -8, 0, 26), Parent = menu }, { corner(5) })
        item:SetAttribute("Role", "fixed") -- each name keeps its own font
        fontItems[i] = item
        onHover(item, function(over) tween(item, { BackgroundTransparency = over and 0 or 1 }) end)
        item.MouseButton1Click:Connect(function()
            crossfade()
            applyFont(regular, bold)
            current.Text, sampleName.Text = font[1], font[1]
            openFonts(false)
        end)
    end

    -- join discord (no link yet)
    local blurple, blurpleHi = rgb(88, 101, 242), rgb(105, 117, 250)
    local join = clickable({ BackgroundColor3 = blurple, Position = px(14, 336), Size = u2(1, -28, 0, 32),
        Parent = card }, { corner() })
    ripple(join)
    local content = frame({ Size = sc(1, 1), Parent = join }, { list(8, {
        FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center,
        VerticalAlignment = Enum.VerticalAlignment.Center }) })
    local eyes = {}
    if DISCORD_ID ~= "" then
        create("ImageLabel", { Image = "rbxthumb://type=Asset&id=" .. DISCORD_ID .. "&w=150&h=150",
            BackgroundTransparency = 1, Size = px(22, 22), LayoutOrder = 1, Parent = content })
    else -- drawn at 8x: thin strips fill the middle, rounded lines smooth the edge
        local art = canvas(frame({ Size = px(21, 16), LayoutOrder = 1, Parent = content }), 168, 128, 1 / 8)
        local P = { -- outline traced from the logo (x, y pairs)
            21,25, 9,55, 4,85, 4,104, 19,114, 41,123, 46,116, 35,108, 36,103, 40,100, 66,108,
            83,109, 103,108, 127,100, 130,101, 133,105, 131,111, 121,115, 127,123, 149,114,
            164,104, 163,75, 159,55, 149,29, 139,13, 124,7, 110,4, 107,10, 103,12, 66,12,
            61,10, 58,4, 29,13,
        }
        local edges = {}
        for i = 1, #P, 2 do
            local j = i + 2 > #P and 1 or i + 2
            table.insert(edges, { P[i], P[i + 1], P[j], P[j + 1] })
        end
        for y = 0, 124, 4 do
            local hits = {}
            for _, e in ipairs(edges) do
                if (e[2] > y + 2) ~= (e[4] > y + 2) then
                    table.insert(hits, e[1] + (y + 2 - e[2]) / (e[4] - e[2]) * (e[3] - e[1]))
                end
            end
            table.sort(hits)
            for i = 1, #hits - 1, 2 do
                frame({ BackgroundColor3 = WHITE, Position = px(hits[i], y), Size = px(hits[i + 1] - hits[i], 5),
                    Parent = art })
            end
        end
        for _, e in ipairs(edges) do segment(art, WHITE, e[1], e[2], e[3], e[4], 8) end
        for _, x in ipairs({ 56, 112 }) do -- eyes, in the button color
            table.insert(eyes, frame({ BackgroundColor3 = blurple, AnchorPoint = MID, Position = px(x, 70),
                Size = px(30, 34), ZIndex = 2, Parent = art }, { round() }))
        end
    end
    text({ Text = "Join Discord", Font = Theme.FontBold, TextColor3 = WHITE, LayoutOrder = 2,
        AutomaticSize = Enum.AutomaticSize.X, Size = sc(0, 1), Parent = content })
    onHover(join, function(over)
        local color = over and blurpleHi or blurple
        tween(join, { BackgroundColor3 = color })
        for _, eye in ipairs(eyes) do tween(eye, { BackgroundColor3 = color }) end
    end)

    -- opening and closing
    local parts = {} -- resting spots, for the staggered entrance
    for _, child in ipairs(card:GetChildren()) do
        if child:IsA("GuiObject") and child ~= menu then parts[child] = child.Position end
    end
    local profile = clickable({ BackgroundColor3 = Theme.SurfaceHi, BackgroundTransparency = 1, ZIndex = 0,
        Position = px(4, 4), Size = u2(1, -8, 1, -8), Parent = footer }, { corner() })
    local avatarScale, isOpen = uiScale(1, avatar), false
    local function highlight(on)
        tween(profile, { BackgroundTransparency = on and 0 or 1 })
        tween(avatarScale, { Scale = on and 1.1 or 1 }, 0.25, BACK)
    end
    function closeSettings()
        if not isOpen then return end
        isOpen = false
        menu.Visible, menu.Size = false, u2(1, -28, 0, 0)
        menu:SetAttribute("Open", false)
        arrow.Text = "▼"
        highlight(false)
        softFocus(false)
        tween(overlay, { BackgroundTransparency = 1 }, 0.18)
        tween(cardScale, { Scale = 0.55 }, 0.18)
        tween(card, { Position = TUCKED }, 0.18)
        popupBlur = false
        refreshBlur()
        after(0.18, function()
            if not isOpen then overlay.Visible = false end
        end)
    end
    profile.MouseButton1Click:Connect(function()
        if isOpen then return end
        isOpen = true
        highlight(true)
        softFocus(true)
        overlay.Visible = true
        cardScale.Scale, card.Position = 0.55, TUCKED
        tween(overlay, { BackgroundTransparency = 0.5 }, 0.22)
        tween(cardScale, { Scale = 1 }, 0.38, BACK)
        tween(card, { Position = HOME }, 0.38, QUINT)
        popupBlur = true
        refreshBlur()
        for child, spot in pairs(parts) do
            child.Position = spot - px(18, 0)
            after(0.03 + spot.Y.Offset / 1800, function() tween(child, { Position = spot }, 0.34, QUINT) end)
        end
    end)
    overlay.MouseButton1Click:Connect(closeSettings)
    onHover(profile, function(over)
        if over or not isOpen then highlight(over) end
    end)
end

-- ====== SHOW / HIDE + KEYBINDS ======
local mainUp = false
local function showMain(show) -- just the menu window
    if show == mainUp then return end
    mainUp = show
    local small = px(WINDOW.X - 24, WINDOW.Y - 24)
    if show then
        main.Visible, main.Size = true, small
        fit()
        if animations then
            local goal = scale.Scale
            scale.Scale = goal * 0.88
            tween(scale, { Scale = goal }, 0.4, BACK)
        end
        tween(main, { Size = px(WINDOW.X, WINDOW.Y) }, 0.3, BACK)
        animatePage(currentTab, 1)
        for i, name in ipairs(tabOrder) do
            local btn = tabs[name].button
            btn.Position = slot(name) - px(16, 0)
            after(i * 0.04, function() tween(btn, { Position = slot(name) }, 0.35, QUINT) end)
        end
    else
        drag = nil
        closeModes()
        closeSettings()
        tween(main, { Size = small })
        tween(scale, { Scale = scale.Scale * 0.9 })
        after(0.16, function()
            if not mainUp then main.Visible = false end
        end)
    end
end

function refreshUI()
    local menuUp, listUp = visible and menuShown, visible and listShown
    menuOpen = menuUp or listUp -- blur and snow follow whatever is on screen
    refreshBlur()
    refreshSnow()
    if visible then arrange(mainUp) end
    showMain(menuUp)
    if playerList then
        if not listUp then
            playerList:Hide()
        elseif not playerList:IsVisible() then
            playerList:Show()
        end
    end
    if topBar then
        if visible then topBar:Show() else topBar:Hide() end
    end
    if notice then
        if visible then notice:Show() else notice:Hide() end
    end
    if binds.keyPanel then
        -- stays on screen while the menu is hidden (click-through then), because that is when the binds matter
        if binds.keysShown then binds.keyPanel:Show(visible) else binds.keyPanel:Hide() end
    end
    if binds.watermark then
        -- hides with the menu, unless "Watermark Always On" is ticked
        if visible or binds.watermarkAlways then binds.watermark:Show(visible) else binds.watermark:Hide() end
    end
end

local function setVisible(show)
    visible = show
    refreshUI()
end

function toggleMenu() setVisible(not visible) end

function unload()
    for _, b in ipairs(binds) do
        if b.held then
            b.held = false
            b.onHold(false)
        end
    end
    for _, off in ipairs(switchOffs) do
        local ok, err = pcall(off)
        if not ok then warn("Frost: a feature did not turn off: " .. tostring(err)) end
    end
    for _, c in ipairs(connections) do c:Disconnect() end
    if startCamera and startFov then startCamera.FieldOfView = startFov end
    Lighting.ClockTime = startTime
    tween(scale, { Scale = 0 }, 0.3, Enum.EasingStyle.Back)
    tween(snowLayer, { Position = sc(0, 1) }, 0.3)
    tween(blur, { Size = 0 }, 0.3)
    local function remove()
        gui:Destroy()
        blur:Destroy()
    end
    if animations then after(0.31, remove) else remove() end
    task.delay(2, function() clickSound:Destroy() end) -- let the last click finish
end

local function matches(b, input)
    if b.key.EnumType == Enum.KeyCode then return input.KeyCode == b.key end
    return input.UserInputType == b.key
end

connect(UserInputService.InputBegan, function(input, processed)
    if capturing then
        local cancel = input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.Escape
            or input.UserInputType == Enum.UserInputType.MouseButton1
        if cancel then -- keep the old key
        elseif input.UserInputType == Enum.UserInputType.Keyboard then
            capturing.key = input.KeyCode
        elseif input.UserInputType.Name:match("^MouseButton") then
            capturing.key = input.UserInputType
        else
            return
        end
        capturing.render()
        capturing = nil
        return
    end
    if processed then return end
    for _, b in ipairs(binds) do
        if matches(b, input) then
            if b.press then
                b.press()
            elseif b.mode == "Toggle" then
                b.flip()
            elseif b.enabled() then
                b.held = true
                b.onHold(true)
            end
        end
    end
end)

connect(UserInputService.InputEnded, function(input)
    for _, b in ipairs(binds) do
        if b.held and b.mode ~= "Always" and matches(b, input) then
            b.held = false
            b.onHold(false)
        end
    end
end)

do
    -- the loading card grows into the menu first, then the menu appears in place underneath it
    local morphed = modules.morph and select(2, pcall(modules.morph, WINDOW, scale.Scale)) == true
    local wanted = animations
    gui.Parent = player:WaitForChild("PlayerGui")
    if morphed then animations = false end -- no second pop-in on top of the morph
    setVisible(true)
    animations = wanted
    if morphed then task.spawn(pcall, modules.reveal) end
end

-- ====== SERVER HOP POPUP HOOK ======
-- Queues ui/extras/popup.lua for the next server, which asks "Use Frost Client in this game?".
-- Wrapped in a do-block so it adds no top-level locals (this script is near Luau's 200-local limit).
-- Uses connect(), so Unload UI disconnects it and nothing is queued after unloading.
do
    local queue = queue_on_teleport or (syn and syn.queue_on_teleport) or (fluxus and fluxus.queue_on_teleport)
    if queue then
        local queued = false
        connect(player.OnTeleport, function(state)
            if queued or state ~= Enum.TeleportState.Started then return end
            queued = true
            queue('loadstring(game:HttpGet("https://raw.githubusercontent.com/rreruinz/FrostClient/main/ui/extras/popup.lua"))()')
        end)
    end
end
