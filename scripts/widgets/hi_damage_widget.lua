local Damage = require "hi_damage"
local Text = require "widgets/text"
local HiBaseWidget = require "widgets/hi_base_widget"

local LIFETIME = 1.0
local SPEED = 100.0
local ACCELERATION = -100.0
local FONT_SIZE_MAX = 50
local FONT_SIZE_MIN = 10

local function GetFontSize(parts)
    local damage, full = 0, 0
    for id, part in pairs(parts) do
        if id ~= Damage.HEAL then
            damage = damage + part.amount
            full = full + part.full
        end
    end
    local value = damage > 0 and damage or full
    if value == 0 and parts[Damage.HEAL] then
        value = parts[Damage.HEAL].amount
    end

    local cap_min = 1
    local cap_max = 200
    local result_min = 0.33
    local result_max = 1
    local clamped_value = math.clamp(math.abs(value), cap_min, cap_max)
    local scale = math.log(clamped_value) / math.log(cap_max) * (result_max - result_min) + result_min
    local settingsScale = HI_SETTINGS:GetWidgetScale()
    return math.max(math.floor(FONT_SIZE_MAX * scale * settingsScale), FONT_SIZE_MIN)
end

local function RoundAmount(value)
    -- Preserve a real zero for full blocks, but display any positive hit as at least 1.
    return value == 0 and 0 or math.floor(math.max(math.abs(value), 0.5) + 0.5)
end

local function FormatPart(id, part)
    local label = tostring(RoundAmount(part.amount))
    if id == Damage.HEAL then
        return "+" .. label
    elseif part.blocked > 0 then
        return label .. "(" .. RoundAmount(part.full) .. ")"
    end
    return label
end

local HiDamageWidget = Class(HiBaseWidget, function(self, parts)
    HiBaseWidget._ctor(self, "HiDamageWidget")
    self.time = 0
    local angle = math.random() * math.pi
    self.direction = Vector3(math.cos(angle), math.sin(angle), 0)

    -- Each Text has its own colour, but the entire row moves as one widget.
    local fontSize = GetFontSize(parts)
    local gap = fontSize * 0.25
    local labels = {}
    local width = 0
    for id = 1, #Damage.colours do
        local part = parts[id]
        if part then
            local text = self:AddChild(Text(BODYTEXTFONT, fontSize, FormatPart(id, part), Damage.colours[id]))
            local labelWidth = text:GetRegionSize()
            if #labels > 0 then
                width = width + gap
            end
            labels[#labels + 1] = { text = text, center = width + labelWidth * 0.5 }
            width = width + labelWidth
        end
    end
    for _, label in ipairs(labels) do
        label.text:SetPosition(label.center - width * 0.5, 0, 0)
    end
    self:SetFadeAlpha(HI_SETTINGS:GetDamageNumberOpacity())
end)

function HiDamageWidget:SetTarget(target, height)
    -- Keep the launch height independent of later animation frames.
    self.topHeight = height
    HiBaseWidget.SetTarget(self, target)
end

function HiDamageWidget:OnUpdate(dt)
    self.time = self.time + dt
    local delta = Vector3(self.direction.x * dt * SPEED, dt * (self.direction.y * SPEED + ACCELERATION * self.time), 0)
    self.offset = self.offset + delta

    HiBaseWidget.OnUpdate(self, dt)

    self.time = self.time + dt
    if self.time > LIFETIME then
        self:Kill()
    end
end

return HiDamageWidget
