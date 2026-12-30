local Text = require "widgets/text"
local HiBaseWidget = require "widgets/hi_base_widget"

local LIFETIME = 1.0
local SPEED = 100.0
local ACCELERATION = -100.0
local COLOR_DAMAGE = {1, 0, 0, 1}
local COLOR_HEAL = {0, 1, 0, 1}
local FONT_SIZE_MAX = 50
local FONT_SIZE_MIN = 10
local EDGE_FRACTION = 0.1

-- Rows run from the top down. The middle-left range crosses 360 degrees.
local ANGLES = {
    { { 270, 360 }, { 180, 360 }, { 180, 270 } },
    { { 270, 450 }, {   0, 360 }, {  90, 270 } },
    { {   0,  90 }, {   0, 180 }, {  90, 180 } },
}

local function GetDirection(origin)
    local x = origin.x / origin.screenWidth
    local y = origin.y / origin.screenHeight
    local col = x <= EDGE_FRACTION and 1 or x >= 1 - EDGE_FRACTION and 3 or 2
    local row = y >= 1 - EDGE_FRACTION and 1 or y <= EDGE_FRACTION and 3 or 2
    local range = ANGLES[row][col]
    local angle = math.rad(range[1] + math.random() * (range[2] - range[1]))
    return Vector3(math.cos(angle), math.sin(angle), 0)
end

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

local HiDamageWidget = Class(HiBaseWidget, function(self, hp_diff)
    HiBaseWidget._ctor(self, "HiDamageWidget")
    self.time = 0

    local formatted_hp_diff = math.max(1, math.floor(math.abs(hp_diff) + 0.5))
    local hp_diff_string = tostring(formatted_hp_diff)
    local value_color = COLOR_DAMAGE
    if hp_diff > 0 then
        value_color = COLOR_HEAL
        hp_diff_string = "+" .. hp_diff_string
    end
    local font_size = GetFontSize(hp_diff)
    self.text = self:AddChild(Text(BODYTEXTFONT, font_size, hp_diff_string, value_color))
    self:SetFadeAlpha(HI_SETTINGS:GetDamageNumberOpacity())
end)

function HiDamageWidget:SetOrigin(origin)
    self.target = origin.target
    self.targetLastPosition = origin.pos
    self.centerX, self.topHeight = origin.centerX, origin.centerY
    self.offset = origin.offset
    self.direction = GetDirection(origin)
    self:SetPosition(origin.x, origin.y, 0)
    self:Show()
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
