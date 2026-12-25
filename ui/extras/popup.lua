--[[
    Frost Client - server hop popup
    ui/extras/popup.lua

    Runs by itself (it is NOT a function(context) module like topbar.lua). The main script queues it with
    queue_on_teleport, so it executes inside the NEW server after a teleport / server hop.
    It asks "Use Frost Client in this game?" and loads MAIN_URL if the player picks Yes.
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local MarketplaceService = game:GetService("MarketplaceService")

-- ====== SETTINGS ======
local MAIN_URL = "https://raw.githubusercontent.com/rreruinz/FrostClient/main/ui/extras/main/mainfunctions/loader.lua"
local AUTO_DECLINE = 30 -- seconds before the popup closes itself as "No"
local FLAG = "FrostPopupOpen"

-- ====== GUARDS ======
local function say(msg) print("[Frost popup] " .. msg) end -- every early exit says why, so a missing popup is explained
if not game:IsLoaded() then game.Loaded:Wait() end

local player = Players.LocalPlayer
while not player do
    task.wait()
    player = Players.LocalPlayer
end
local playerGui = player:WaitForChild("PlayerGui")
local env = (getgenv and getgenv()) or _G

-- the screen can live in gethui() (most executors) or PlayerGui; the same one is used to look for the menu
local okHui, hui = pcall(function() return gethui and gethui() end)
local guiParent = (okHui and typeof(hui) == "Instance") and hui or playerGui

if MAIN_URL == "" then
    return warn("Frost popup: MAIN_URL is not set, nothing to load")
end
-- the flag holds a timestamp, so one left behind by a crashed run cannot block the popup for good
local started = env[FLAG]
if type(started) == "number" and os.clock() - started < AUTO_DECLINE + 10 then
    return say("already showing, skipped")
end
if playerGui:FindFirstChild("FrostClient") or guiParent:FindFirstChild("FrostClient") then
    return say("the menu is already loaded in this server, not asking")
end
env[FLAG] = os.clock()

-- ====== THEME (same values as the menu's Dark theme) ======
local C = {
    Background = Color3.fromRGB(24, 28, 36), Sidebar = Color3.fromRGB(29, 34, 43),
    Surface = Color3.fromRGB(34, 40, 50), SurfaceHi = Color3.fromRGB(43, 50, 63),
    Stroke = Color3.fromRGB(56, 65, 80), Text = Color3.fromRGB(222, 228, 235),
    Muted = Color3.fromRGB(139, 149, 165), Accent = Color3.fromRGB(132, 177, 168),
    AccentDim = Color3.fromRGB(70, 108, 106), AccentHi = Color3.fromRGB(154, 203, 207),
    Bad = Color3.fromRGB(228, 122, 122),
}
local FONT, FONT_BOLD = Enum.Font.Gotham, Enum.Font.GothamMedium
local MID = Vector2.new(0.5, 0.5)
local QUINT, BACK = Enum.EasingStyle.Quint, Enum.EasingStyle.Back

-- ====== HELPERS ======
local function make(class, props, children)
    local inst = Instance.new(class)
    for k, v in pairs(props) do
        if k ~= "Parent" then inst[k] = v end
    end
    for _, child in ipairs(children or {}) do child.Parent = inst end
    inst.Parent = props.Parent
    return inst
end

local function tween(obj, props, time, style)
    TweenService:Create(obj, TweenInfo.new(time or 0.16, style or Enum.EasingStyle.Quad), props):Play()
end

local function corner(r) return make("UICorner", { CornerRadius = UDim.new(0, r) }) end

local function label(props)
    props.BackgroundTransparency = 1
    props.Font = props.Font or FONT
    props.TextSize = props.TextSize or 13
    props.TextColor3 = props.TextColor3 or C.Text
    props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
    props.TextTruncate = Enum.TextTruncate.AtEnd
    return make("TextLabel", props)
end

local function snowflake(parent, size) -- three crossed bars
    local box = make("Frame", { BackgroundTransparency = 1, Size = UDim2.fromOffset(size, size),
        AnchorPoint = MID, Position = UDim2.fromScale(0.5, 0.5), Parent = parent })
    for i = 0, 2 do
        make("Frame", { BackgroundColor3 = i == 0 and C.AccentHi or C.Accent, BorderSizePixel = 0, AnchorPoint = MID,
            Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(size, 3), Rotation = i * 60, Parent = box },
            { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
    end
end

-- ====== UI ======
local gui = make("ScreenGui", { Name = "FrostPopup", ResetOnSpawn = false, IgnoreGuiInset = true,
    DisplayOrder = 1000, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })

local cardScale = make("UIScale", { Scale = 0.85 })
local card = make("CanvasGroup", {
    Name = "Card", BackgroundColor3 = C.Background, BorderSizePixel = 0, GroupTransparency = 1,
    Size = UDim2.fromOffset(340, 190), AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 56),
    Parent = gui,
}, { corner(12), cardScale, make("UIStroke", { Color = C.Stroke, Transparency = 0.2 }) })

-- accent strip along the top
make("Frame", { BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0, Size = UDim2.new(1, 0, 0, 3), Parent = card },
    { make("UIGradient", { Color = ColorSequence.new(C.AccentDim, C.AccentHi) }) })

local iconBox = make("Frame", { BackgroundColor3 = C.Surface, Position = UDim2.fromOffset(18, 20),
    Size = UDim2.fromOffset(40, 40), Parent = card }, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
snowflake(iconBox, 22)

label({ Text = "Frost Client", Font = FONT_BOLD, TextSize = 16, Position = UDim2.fromOffset(68, 20),
    Size = UDim2.new(1, -86, 0, 20), Parent = card })
local subtitle = label({ Text = "New server detected", TextSize = 12, TextColor3 = C.Muted,
    Position = UDim2.fromOffset(68, 40), Size = UDim2.new(1, -86, 0, 16), Parent = card })

label({ Text = "Use Frost Client in this game?", Font = FONT_BOLD, TextSize = 14,
    Position = UDim2.fromOffset(18, 76), Size = UDim2.new(1, -36, 0, 20), Parent = card })
local gameLine = label({ Text = "PlaceId " .. tostring(game.PlaceId), TextSize = 12, TextColor3 = C.Muted,
    Position = UDim2.fromOffset(18, 97), Size = UDim2.new(1, -36, 0, 16), Parent = card })

local function makeButton(text, x, primary)
    local base = primary and C.Accent or C.SurfaceHi
    local hover = primary and C.AccentHi or C.Stroke
    local btn = make("TextButton", {
        Text = text, Font = FONT_BOLD, TextSize = 13, TextColor3 = primary and C.Background or C.Text,
        AutoButtonColor = false, BackgroundColor3 = base, BorderSizePixel = 0,
        Position = UDim2.new(x, x == 0 and 18 or 4, 1, -56), Size = UDim2.new(0.5, -22, 0, 34), Parent = card,
    }, { corner(8) })
    local press = make("UIScale", { Scale = 1, Parent = btn })
    btn.MouseEnter:Connect(function() tween(btn, { BackgroundColor3 = hover }) end)
    btn.MouseLeave:Connect(function()
        tween(btn, { BackgroundColor3 = base })
        tween(press, { Scale = 1 }, 0.2, BACK)
    end)
    btn.MouseButton1Down:Connect(function() tween(press, { Scale = 0.95 }, 0.08) end)
    btn.MouseButton1Up:Connect(function() tween(press, { Scale = 1 }, 0.3, BACK) end)
    return btn
end
local yes = makeButton("Yes, load it", 0, true)
local no = makeButton("No thanks", 0.5, false)

-- countdown bar
local track = make("Frame", { BackgroundColor3 = C.Surface, BorderSizePixel = 0, Position = UDim2.new(0, 0, 1, -3),
    Size = UDim2.new(1, 0, 0, 3), Parent = card })
local bar = make("Frame", { BackgroundColor3 = C.Accent, BorderSizePixel = 0, Size = UDim2.fromScale(1, 1), Parent = track })

-- ====== LOGIC ======
local decided = false
local countdown = TweenService:Create(bar, TweenInfo.new(AUTO_DECLINE, Enum.EasingStyle.Linear),
    { Size = UDim2.fromScale(0, 1) })

local function close()
    env[FLAG] = nil
    tween(card, { GroupTransparency = 1 }, 0.2)
    tween(cardScale, { Scale = 0.9 }, 0.2)
    tween(card, { Position = UDim2.new(0.5, 0, 0, 44) }, 0.2)
    task.delay(0.25, function() gui:Destroy() end)
end

local function fetch(url)
    local ok, body = pcall(function() return game:HttpGet(url) end)
    if ok and type(body) == "string" and body ~= "" and not body:match("^404") then return body end
    return nil
end

local function fail(message)
    warn("Frost popup: " .. message)
    subtitle.Text, subtitle.TextColor3 = message, C.Bad
    yes.Text = "Failed"
    task.delay(3, close)
end

local function accept()
    if decided then return end
    decided = true
    yes.Text = "Loading..."
    countdown:Cancel() -- freeze the bar where it is
    task.spawn(function()
        local source = fetch(MAIN_URL)
        if not source then return fail("Could not download Frost Client") end
        local chunk, err = loadstring(source, "=FrostClient")
        if not chunk then return fail("Frost Client failed to compile: " .. tostring(err)) end
        local ok, result = pcall(chunk)
        if not ok then return fail("Frost Client errored: " .. tostring(result)) end
        close()
    end)
end

local function decline()
    if decided then return end
    decided = true
    close()
end

yes.MouseButton1Click:Connect(accept)
no.MouseButton1Click:Connect(decline)

-- show the game's name once Roblox answers (PlaceId stays as the fallback)
task.spawn(function()
    local ok, info = pcall(MarketplaceService.GetProductInfo, MarketplaceService, game.PlaceId)
    if ok and type(info) == "table" and type(info.Name) == "string" and gui.Parent then
        gameLine.Text = info.Name
    end
end)

pcall(function()
    if syn and syn.protect_gui then syn.protect_gui(gui) end
end)
gui.Parent = guiParent
say("shown in " .. guiParent:GetFullName())
-- some games wipe unknown screens: put it back while the popup is still open
task.spawn(function()
    while gui.Parent ~= nil or env[FLAG] ~= nil do
        if env[FLAG] == nil then break end
        if gui.Parent == nil then gui.Parent = guiParent end
        task.wait(0.5)
    end
end)

tween(card, { GroupTransparency = 0 }, 0.25)
tween(cardScale, { Scale = 1 }, 0.4, BACK)
tween(card, { Position = UDim2.new(0.5, 0, 0, 72) }, 0.4, QUINT)
countdown:Play()
task.delay(AUTO_DECLINE, decline)
