local Text = require "widgets/text"
local HiBaseWidget = require "widgets/hi_base_widget"

local LIFETIME = 1.0
local SPEED = 100.0
local ACCELERATION = -100.0
local COLOR_DAMAGE = {1, 0, 0, 1}
local COLOR_HEAL = {0, 1, 0, 1}
local COLOR_BLOCKED = {1, 1, 1, 1}
local FONT_SIZE_MAX = 50
local FONT_SIZE_MIN = 10

local function GetFontSize(value)
    -- Let's say 0.25 scale will be at value <= 1 and 1 scale will be at value >= 200
    local cap_min = 1
    local cap_max = 200
    local result_min = 0.33
    local result_max = 1
    -- local clamped_value = math.min(cap_max, math.max(math.abs(value), cap_min))
    local clamped_value = math.clamp(math.abs(value), cap_min, cap_max)
    local scale = math.log(clamped_value) / math.log(cap_max) * (result_max - result_min) + result_min
    local settingsScale = HI_SETTINGS:GetWidgetScale()
    return math.max(math.floor(FONT_SIZE_MAX * scale * settingsScale), FONT_SIZE_MIN)
end

local function HiFormatFloat(value)
    local result = math.abs(value)
    result = math.max(result, 0.5)
    -- if result < 1 then
    --     return math.floor(result * 1000 + 0.5) / 1000
    -- end
    return math.floor(result + 0.5)
end

local HiDamageWidget = Class(HiBaseWidget, function(self, hp_diff, type)
    HiBaseWidget._ctor(self, "HiDamageWidget")
    self.time = 0

    local random_angle = math.random() * math.pi
    self.direction = Vector3(math.cos(random_angle), math.sin(random_angle), 0)

    local formatted_hp_diff = HiFormatFloat(hp_diff)
    local hp_diff_string = tostring(formatted_hp_diff)
    local value_color = COLOR_DAMAGE
    if type == "blocked" then
        value_color = COLOR_BLOCKED
        hp_diff_string = "BLOCKED " .. hp_diff_string
    elseif hp_diff > 0 then
        value_color = COLOR_HEAL
        hp_diff_string = "+" .. hp_diff_string
    end
    local font_size = GetFontSize(hp_diff)
    self.text = self:AddChild(Text(BODYTEXTFONT, font_size, hp_diff_string, value_color))
    self:SetFadeAlpha(HI_SETTINGS:GetDamageNumberOpacity())
    self:UpdateWhilePaused(false)
end)

function HiDamageWidget:SetTarget(target)
    -- Snapshot the hit frame, independent of the HP bar and subsequent poses.
    local x1, y1, x2, y2 = HiBaseWidget.GetVisualBounds(target)
    self.centerX = x1 and (x1 + x2) * 0.5 or 0
    self.topHeight = y1 and -(y1 + y2) * 0.5 or 0
    HiBaseWidget.SetTarget(self, target)
end

function HiDamageWidget:GetWorldAnchor()
    local anchor = HiBaseWidget.GetWorldAnchor(self)
    if anchor and self.centerX ~= 0 and TheCamera and TheCamera.camera_up and TheCamera.camera_dir then
        local right = TheCamera.camera_up:Cross(TheCamera.camera_dir)
        return anchor + right * self.centerX
    end
    return anchor
end

function HiDamageWidget:Kill()
    self.text:Kill()
    self._base.Kill(self)
end

function HiDamageWidget:OnUpdate(dt)
    self.time = self.time + dt
    local delta = Vector3(self.direction.x * dt * SPEED, dt * (self.direction.y * SPEED + ACCELERATION * self.time), 0)
    self.offset = self.offset + delta

    HiBaseWidget.OnUpdate(self, dt)

    if self.time > LIFETIME then
        self:Kill()
    end
end

return HiDamageWidget
