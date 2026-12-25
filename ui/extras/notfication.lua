--[[
    Frost Client - ui/extras/notfication.lua
    factory({ Theme = Theme, Gui = gui }) -> api
    api:Notify(title, message, seconds)   api:Show()   api:Hide()   api:Unload()
    Toasts appear bottom-right whether or not the menu is open (mod alerts matter most when it is hidden),
    so Show/Hide are accepted for ui.lua's refreshUI but do nothing.
    Colors come from Theme, so the toasts follow the menu's color scheme and light/dark switch.
]]
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")

local WIDTH, GAP, MAX_TOASTS = 300, 8, 4
local DEFAULT_SECONDS = 5
local QUINT, LINEAR = Enum.EasingStyle.Quint, Enum.EasingStyle.Linear

return function(ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local Theme, Gui = ctx.Theme, ctx.Gui
    if not (Theme and Gui) then return nil end

    local running = true
    local active = {} -- oldest first; each entry has a close() function

    local function tween(obj, props, time, style)
        if not obj.Parent then return end
        TweenService:Create(obj, TweenInfo.new(time, style or Enum.EasingStyle.Quad), props):Play()
    end

    local container = Instance.new("Frame")
    container.Name = "FrostNotifications"
    container.BackgroundTransparency = 1
    container.BorderSizePixel = 0
    container.AnchorPoint = Vector2.new(1, 1)
    container.Position = UDim2.new(1, -16, 1, -16)
    container.Size = UDim2.new(0, WIDTH, 1, -32)
    container.ZIndex = 50
    container.Parent = Gui

    local layout = Instance.new("UIListLayout")
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.VerticalAlignment = Enum.VerticalAlignment.Bottom -- newest toast sits at the bottom
    layout.Padding = UDim.new(0, GAP)
    layout.Parent = container

    local counter = 0

    local api = {}

    function api:Notify(title, message, seconds)
        if not running or not container.Parent then return end
        title, message = tostring(title or ""), tostring(message or "")
        seconds = math.max(tonumber(seconds) or DEFAULT_SECONDS, 1)

        while #active >= MAX_TOASTS do active[1].close() end -- close() removes itself from active

        local textWidth = WIDTH - 14 - 14
        local messageHeight = 0
        if message ~= "" then
            local ok, size = pcall(TextService.GetTextSize, TextService, message, 12, Theme.Font,
                Vector2.new(textWidth, 1000))
            messageHeight = ok and size.Y or 16
        end
        local height = 10 + 16 + (message ~= "" and (4 + messageHeight) or 0) + 14

        counter += 1
        local wrapper = Instance.new("Frame")
        wrapper.Name = "Toast"
        wrapper.BackgroundTransparency = 1
        wrapper.BorderSizePixel = 0
        wrapper.LayoutOrder = counter
        wrapper.Size = UDim2.new(1, 0, 0, 0)
        wrapper.ZIndex = 50
        wrapper.Parent = container

        local card = Instance.new("TextButton") -- a button so a click dismisses it
        card.Text = ""
        card.AutoButtonColor = false
        card.BackgroundColor3 = Theme.Sidebar
        card.BorderSizePixel = 0
        card.ClipsDescendants = true
        card.Position = UDim2.new(1, 20, 0, 0)
        card.Size = UDim2.new(1, 0, 0, height)
        card.ZIndex = 50
        card.Parent = wrapper

        local round = Instance.new("UICorner")
        round.CornerRadius = UDim.new(0, 8)
        round.Parent = card

        local outline = Instance.new("UIStroke")
        outline.Color = Theme.Stroke
        outline.Transparency = 0.3
        outline.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        outline.Parent = card

        local accent = Instance.new("Frame")
        accent.BackgroundColor3 = Theme.Accent
        accent.BorderSizePixel = 0
        accent.Size = UDim2.new(0, 3, 1, 0)
        accent.ZIndex = 51
        accent.Parent = card

        local function label(value, y, h, font, size, color)
            local l = Instance.new("TextLabel")
            l.BackgroundTransparency = 1
            l.Text = value
            l.Font = font
            l.TextSize = size
            l.TextColor3 = color
            l.TextXAlignment = Enum.TextXAlignment.Left
            l.TextYAlignment = Enum.TextYAlignment.Top
            l.TextWrapped = true
            l.Position = UDim2.fromOffset(14, y)
            l.Size = UDim2.new(1, -28, 0, h)
            l.ZIndex = 51
            l.Parent = card
            return l
        end
        label(title, 10, 16, Theme.FontBold, 13, Theme.Text)
        if message ~= "" then
            label(message, 30, messageHeight, Theme.Font, 12, Theme.Muted)
        end

        local remaining = Instance.new("Frame") -- thin time-remaining line along the bottom edge
        remaining.BackgroundColor3 = Theme.Accent
        remaining.BackgroundTransparency = 0.4
        remaining.BorderSizePixel = 0
        remaining.AnchorPoint = Vector2.new(0, 1)
        remaining.Position = UDim2.new(0, 0, 1, 0)
        remaining.Size = UDim2.new(1, 0, 0, 2)
        remaining.ZIndex = 51
        remaining.Parent = card

        local closed = false
        local entry = {}
        function entry.close()
            if closed then return end
            closed = true
            local index = table.find(active, entry)
            if index then table.remove(active, index) end
            tween(card, { Position = UDim2.new(1, 20, 0, 0) }, 0.28, QUINT)
            task.delay(0.2, function()
                if not wrapper.Parent then return end
                tween(wrapper, { Size = UDim2.new(1, 0, 0, 0) }, 0.22, QUINT) -- the stack closes up
                task.delay(0.24, function() wrapper:Destroy() end)
            end)
        end
        table.insert(active, entry)
        card.MouseButton1Click:Connect(entry.close)

        tween(wrapper, { Size = UDim2.new(1, 0, 0, height) }, 0.25, QUINT)
        tween(card, { Position = UDim2.new(0, 0, 0, 0) }, 0.4, QUINT)
        tween(remaining, { Size = UDim2.new(0, 0, 0, 2) }, seconds, LINEAR)
        task.delay(seconds, entry.close)
    end

    function api:Show() end -- toasts are independent of the menu
    function api:Hide() end

    function api:Unload()
        if not running then return end
        running = false
        for i = #active, 1, -1 do active[i] = nil end
        container:Destroy()
    end

    return api
end
