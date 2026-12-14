-- Hunting Season | place 5286116071
-- features: animal ESP, magic bullet, TP biggest animal, TP cabins
-- Luau / any UNC executor

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")
local LocalPlayer = Players.LocalPlayer
local Camera = Workspace.CurrentCamera

local CFG = {
    esp = true,
    magic_bullet = true,
    hitbox_size = 12,          -- studs; larger = easier hits
    only_alive = true,
    show_dead = true,
    max_esp_dist = 2000,
}

-- known cabin / lodge spots (Boulder Creek + common outposts)
-- adjust if your map variant shifted them
local CABINS = {
    ["Robert's Lodge"]   = Vector3.new(245, 45, -820),
    ["Valentino"]        = Vector3.new(-410, 38, 310),
    ["Theodoree's Lodge"]= Vector3.new(680, 52, 190),
    ["Pinewood"]         = Vector3.new(-120, 40, -450),
    ["Crystal Lake"]     = Vector3.new(90, 35, 620),
    ["Northern Lodge"]   = Vector3.new(1250, 60, -1400), -- taiga-ish
}

local animal_names = {
    "Deer","Moose","Coyote","Bear","Fox","Tiger","Wolf","Boar",
    "Lion","Hyena","Wildebeest","Zebra","Goose","Leopard","Whitetail",
    "Animal","Wildlife","Creature"
}

local draws = {} -- [model] = {box, name, dist}

local function is_animal(model)
    if not model or not model:IsA("Model") then return false end
    local n = model.Name:lower()
    for _, k in ipairs(animal_names) do
        if n:find(k:lower()) then return true end
    end
    -- attribute / tag fallbacks common in this game family
    if model:GetAttribute("IsAnimal") or model:GetAttribute("Species") then
        return true
    end
    if model:FindFirstChild("Health") or model:FindFirstChild("AnimalHealth") then
        return true
    end
    return false
end

local function get_root(model)
    return model:FindFirstChild("HumanoidRootPart")
        or model.PrimaryPart
        or model:FindFirstChildWhichIsA("BasePart")
end

local function is_alive(model)
    local hum = model:FindFirstChildOfClass("Humanoid")
    if hum then return hum.Health > 0 end
    local h = model:FindFirstChild("Health") or model:FindFirstChild("AnimalHealth")
    if h and h:IsA("NumberValue") then return h.Value > 0 end
    if model:GetAttribute("Dead") == true then return false end
    if model:GetAttribute("IsDead") == true then return false end
    return true
end

local function animal_size(model)
    -- prefer mass / scale attribute; else bounding box volume
    local mass = model:GetAttribute("Weight") or model:GetAttribute("Mass")
    if type(mass) == "number" then return mass end
    local cf, size = model:GetBoundingBox()
    return size.X * size.Y * size.Z
end

local function collect_animals()
    local list = {}
    -- common containers
    local roots = {
        Workspace:FindFirstChild("Animals"),
        Workspace:FindFirstChild("Wildlife"),
        Workspace:FindFirstChild("Mobs"),
        Workspace:FindFirstChild("Entities"),
        Workspace,
    }
    local seen = {}
    for _, root in ipairs(roots) do
        if not root then continue end
        for _, m in ipairs(root:GetDescendants()) do
            if m:IsA("Model") and not seen[m] and is_animal(m) then
                seen[m] = true
                table.insert(list, m)
            end
        end
        if root ~= Workspace then
            for _, m in ipairs(root:GetChildren()) do
                if m:IsA("Model") and not seen[m] and is_animal(m) then
                    seen[m] = true
                    table.insert(list, m)
                end
            end
        end
    end
    return list
end

-- ---------- ESP ----------
local function clear_draw(model)
    local d = draws[model]
    if not d then return end
    for _, v in pairs(d) do
        if typeof(v) == "Instance" then v:Destroy() end
    end
    draws[model] = nil
end

local function ensure_draw(model)
    if draws[model] then return draws[model] end
    local hl = Instance.new("Highlight")
    hl.Name = "HS_ESP"
    hl.FillTransparency = 0.55
    hl.OutlineTransparency = 0.1
    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    hl.Parent = model

    local bb = Instance.new("BillboardGui")
    bb.Name = "HS_ESP_BB"
    bb.Size = UDim2.fromOffset(160, 40)
    bb.AlwaysOnTop = true
    bb.StudsOffset = Vector3.new(0, 3, 0)
    local root = get_root(model)
    if root then bb.Adornee = root end
    bb.Parent = model

    local lab = Instance.new("TextLabel")
    lab.BackgroundTransparency = 1
    lab.Size = UDim2.fromScale(1, 1)
    lab.Font = Enum.Font.GothamBold
    lab.TextSize = 14
    lab.TextColor3 = Color3.fromRGB(255, 255, 255)
    lab.TextStrokeTransparency = 0.4
    lab.Parent = bb

    draws[model] = {hl = hl, bb = bb, lab = lab}
    return draws[model]
end

local function update_esp()
    if not CFG.esp then
        for m in pairs(draws) do clear_draw(m) end
        return
    end
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local origin = hrp and hrp.Position or Camera.CFrame.Position

    local alive_set = {}
    for _, model in ipairs(collect_animals()) do
        local alive = is_alive(model)
        if (alive and CFG.only_alive) or (not alive and CFG.show_dead) or (alive and not CFG.only_alive) then
            if alive or CFG.show_dead then
                local root = get_root(model)
                if not root then continue end
                local dist = (root.Position - origin).Magnitude
                if dist > CFG.max_esp_dist then
                    clear_draw(model)
                    continue
                end
                alive_set[model] = true
                local d = ensure_draw(model)
                d.hl.FillColor = alive and Color3.fromRGB(80, 255, 80) or Color3.fromRGB(255, 90, 90)
                d.hl.OutlineColor = d.hl.FillColor
                d.lab.Text = string.format("%s  [%dm]%s", model.Name, math.floor(dist), alive and "" or " DEAD")
            end
        end
    end
    for m in pairs(draws) do
        if not alive_set[m] then clear_draw(m) end
    end
end

-- ---------- Magic bullet (hitbox expand + silent aim redirect) ----------
local expanded = {}

local function expand_hitboxes()
    if not CFG.magic_bullet then return end
    for _, model in ipairs(collect_animals()) do
        if not is_alive(model) then continue end
        for _, part in ipairs(model:GetDescendants()) do
            if part:IsA("BasePart") and not expanded[part] then
                expanded[part] = part.Size
                part.Size = Vector3.new(
                    math.max(part.Size.X, CFG.hitbox_size),
                    math.max(part.Size.Y, CFG.hitbox_size),
                    math.max(part.Size.Z, CFG.hitbox_size)
                )
                part.Transparency = math.min(part.Transparency, 0.85)
                part.CanCollide = false
            end
        end
    end
end

-- silent: when ray/bullet would miss, bend toward nearest animal root
local function nearest_alive_root()
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    local origin = hrp and hrp.Position or Camera.CFrame.Position
    local best, best_d = nil, math.huge
    for _, model in ipairs(collect_animals()) do
        if not is_alive(model) then continue end
        local root = get_root(model)
        if not root then continue end
        local d = (root.Position - origin).Magnitude
        if d < best_d then
            best_d = d
            best = root
        end
    end
    return best
end

-- hook common projectile / ray paths if present
pcall(function()
    local mt = getrawmetatable(game)
    local old = mt.__namecall
    setreadonly(mt, false)
    mt.__namecall = newcclosure(function(self, ...)
        local method = getnamecallmethod()
        local args = {...}
        if CFG.magic_bullet and method == "Raycast" then
            local target = nearest_alive_root()
            if target and typeof(args[1]) == "Vector3" then
                -- redirect origin->direction toward target
                local origin = args[1]
                local dir = (target.Position - origin).Unit * (args[2] and args[2].Magnitude or 1000)
                args[2] = dir
                return old(self, unpack(args))
            end
        end
        return old(self, ...)
    end)
    setreadonly(mt, true)
end)

-- ---------- Teleports ----------
local function tp_to(pos)
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if not hrp then return end
    hrp.CFrame = CFrame.new(pos + Vector3.new(0, 5, 0))
end

local function tp_biggest()
    local best, best_s = nil, -1
    for _, model in ipairs(collect_animals()) do
        if not is_alive(model) then continue end
        local s = animal_size(model)
        if s > best_s then
            best_s = s
            best = model
        end
    end
    if not best then
        warn("[HS] no alive animals")
        return
    end
    local root = get_root(best)
    if root then
        tp_to(root.Position)
        print("[HS] TP biggest ->", best.Name, "size", best_s)
    end
end

local function tp_cabin(name)
    local p = CABINS[name]
    if p then
        tp_to(p)
        print("[HS] TP cabin ->", name)
    end
end

-- ---------- UI (minimal, no lib) ----------
local gui = Instance.new("ScreenGui")
gui.Name = "HS_Helper"
gui.ResetOnSpawn = false
gui.Parent = game:GetService("CoreGui")

local frame = Instance.new("Frame")
frame.Size = UDim2.fromOffset(220, 280)
frame.Position = UDim2.new(0, 20, 0.3, 0)
frame.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
frame.BorderSizePixel = 0
frame.Parent = gui
Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, 0, 0, 28)
title.BackgroundTransparency = 1
title.Text = "Hunting Season"
title.Font = Enum.Font.GothamBold
title.TextSize = 16
title.TextColor3 = Color3.new(1, 1, 1)
title.Parent = frame

local y = 36
local function btn(text, cb)
    local b = Instance.new("TextButton")
    b.Size = UDim2.new(1, -16, 0, 28)
    b.Position = UDim2.new(0, 8, 0, y)
    b.BackgroundColor3 = Color3.fromRGB(40, 44, 56)
    b.Text = text
    b.Font = Enum.Font.Gotham
    b.TextSize = 13
    b.TextColor3 = Color3.new(1, 1, 1)
    b.Parent = frame
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 6)
    b.MouseButton1Click:Connect(cb)
    y = y + 32
    return b
end

btn("Toggle ESP", function()
    CFG.esp = not CFG.esp
    print("[HS] ESP", CFG.esp)
end)
btn("Toggle Magic Bullet", function()
    CFG.magic_bullet = not CFG.magic_bullet
    print("[HS] magic bullet", CFG.magic_bullet)
end)
btn("TP Biggest Animal", tp_biggest)
for name in pairs(CABINS) do
    btn("TP " .. name, function() tp_cabin(name) end)
end

-- hotkeys
UserInputService.InputBegan:Connect(function(input, gpe)
    if gpe then return end
    if input.KeyCode == Enum.KeyCode.B then
        tp_biggest()
    elseif input.KeyCode == Enum.KeyCode.V then
        CFG.magic_bullet = not CFG.magic_bullet
        print("[HS] magic bullet", CFG.magic_bullet)
    end
end)

-- loops
RunService.RenderStepped:Connect(function()
    update_esp()
end)
task.spawn(function()
    while task.wait(1.5) do
        pcall(expand_hitboxes)
    end
end)

print("[HS] loaded | B = biggest animal | V = magic bullet toggle")
