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
}
for _, tab in ipairs({ "combat", "visuals", "world", "misc", "rage" }) do
    for i = 1, 2 do
        table.insert(FILES, { "tabs", tab .. i, "tabs/" .. tab .. "/" .. tab .. i .. ".lua" })
    end
end

if env.FrostLoading then return end
if playerGui:FindFirstChild("FrostClient") then return warn("Frost: already loaded") end
env.FrostLoading = true

-- ====== LOADING CARD ======
local function make(class, props)
    local inst = Instance.new(class)
    for k, v in pairs(props) do inst[k] = v end
    return inst
end

local screen, status, bar
pcall(function()
    screen = make("ScreenGui", { Name = "FrostLoader", ResetOnSpawn = false, DisplayOrder = 1000 })
    local card = make("Frame", { BackgroundColor3 = Color3.fromRGB(24, 28, 36), BorderSizePixel = 0,
        AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(280, 78), Parent = screen })
    make("UICorner", { CornerRadius = UDim.new(0, 10), Parent = card })
    make("TextLabel", { BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 15, Text = "Frost Client",
        TextColor3 = Color3.fromRGB(222, 228, 235), Position = UDim2.fromOffset(0, 12),
        Size = UDim2.new(1, 0, 0, 18), Parent = card })
    status = make("TextLabel", { BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 12, Text = "Starting...",
        TextColor3 = Color3.fromRGB(139, 149, 165), Position = UDim2.fromOffset(0, 34),
        Size = UDim2.new(1, 0, 0, 16), Parent = card })
    local track = make("Frame", { BackgroundColor3 = Color3.fromRGB(43, 50, 63), BorderSizePixel = 0,
        Position = UDim2.fromOffset(20, 60), Size = UDim2.new(1, -40, 0, 4), Parent = card })
    bar = make("Frame", { BackgroundColor3 = Color3.fromRGB(132, 177, 168), BorderSizePixel = 0,
        Size = UDim2.fromScale(0, 1), Parent = track })
    screen.Parent = playerGui
end)

local function progress(message, alpha)
    if status then status.Text = message end
    if bar then bar.Size = UDim2.fromScale(alpha, 1) end
end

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
            progress("Downloading " .. done .. "/" .. #FILES, done / #FILES)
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

    progress("Loading UI...", 1)
    local ok, err = pcall(chunks.ui, modules)
    if not ok then error("Frost: ui.lua errored: " .. tostring(err), 0) end
end

local ok, err = pcall(load)
env.FrostLoading = nil
if screen then screen:Destroy() end
if not ok then error(err, 0) end
