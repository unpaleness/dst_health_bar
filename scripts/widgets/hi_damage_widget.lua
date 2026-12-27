local Damage = require "hi_damage"
local Text = require "widgets/text"
local HiBaseWidget = require "widgets/hi_base_widget"

local LIFETIME = 1.0
local SPEED = 100.0
local ACCELERATION = -100.0
local FONT_SIZE_MAX = 50
local FONT_SIZE_MIN = 10
local SHOW_DAMAGE_TYPES = 6
local SHOW_BLOCKED_DAMAGE = 7
local DAMAGE_RED = {1, 0, 0, 1}

local function GetFontSize(value)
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

local function AddDamageLabel(labels, colour, amount, parenthesized)
    if amount == 0 and not parenthesized then
        return
    end
    local text = tostring(RoundAmount(amount))
    if parenthesized then
        text = text .. "(" .. RoundAmount(parenthesized) .. ")"
    end
    labels[#labels + 1] = { text = text, colour = colour }
end

local HiDamageWidget = Class(HiBaseWidget, function(self, row)
    HiBaseWidget._ctor(self, "HiDamageWidget")
    self.time = 0
    local angle = math.random() * math.pi
    self.direction = Vector3(math.cos(angle), math.sin(angle), 0)

    -- Each Text has its own colour, but the entire row moves as one widget.
    local gap = row.fontSize * 0.25
    local labels = {}
    local width = 0
    for i, entry in ipairs(row.labels) do
        local text = self:AddChild(Text(BODYTEXTFONT, row.fontSize, entry.text, entry.colour))
        local labelWidth = text:GetRegionSize()
        if i > 1 then
            width = width + gap
        end
        labels[i] = { text = text, center = width + labelWidth * 0.5 }
        width = width + labelWidth
    end
    for _, label in ipairs(labels) do
        label.text:SetPosition(label.center - width * 0.5, 0, 0)
    end
    self:SetFadeAlpha(HI_SETTINGS:GetDamageNumberOpacity())
end)

function HiDamageWidget.PrepareRow(parts)
    local showTypes = HI_SETTINGS:GetOtherOption(SHOW_DAMAGE_TYPES)
    local showBlocked = HI_SETTINGS:GetOtherOption(SHOW_BLOCKED_DAMAGE)
    local labels = {}
    local damage, blocked, full = 0, 0, 0
    for id = 1, #Damage.colours do
        local part = parts[id]
        if part and id ~= Damage.HEAL then
            damage = damage + part.amount
            blocked = blocked + part.blocked
            full = full + part.full
            if showTypes then
                AddDamageLabel(labels, Damage.colours[id], part.amount, showBlocked and part.blocked > 0 and part.full)
            end
        end
    end
    -- Typed labels show the original hit. The summary shows how much was blocked.
    if not showTypes then
        AddDamageLabel(labels, DAMAGE_RED, damage, showBlocked and blocked > 0 and blocked)
    end

    local heal = parts[Damage.HEAL]
    if heal and heal.amount > 0 then
        labels[#labels + 1] = { text = "+" .. RoundAmount(heal.amount), colour = Damage.colours[Damage.HEAL] }
    end
    if #labels == 0 then
        return nil
    end

    local value = damage > 0 and damage or (showBlocked and full or 0)
    if value == 0 and heal then
        value = heal.amount
    end
    return { labels = labels, fontSize = GetFontSize(value) }
end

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
