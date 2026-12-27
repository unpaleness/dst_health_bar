local Widget = require "widgets/widget"
local Image = require "widgets/image"
local Text = require "widgets/text"

local ATLAS = "images/hi_defense.xml"
local ICON_SIZE = 24
local TEXT_SIZE = 22
local GAP = 4
local RESIST = { 0.57, 1, 0.76, 1 }
local VULNERABLE = { 1, 0.48, 0.39, 1 }

local HiDefenseWidget = Class(Widget, function(self)
    Widget._ctor(self, "HiDefenseWidget")
    self:SetClickable(false)
    self.entries = {}
end)

-- Each entry is an atlas name and an optional value, e.g. "armor:80% fire:+50% electric:".
function HiDefenseWidget:SetValues(snapshot)
    local count = 0
    for name, value in snapshot:gmatch("(%a+):([^ ]*)") do
        count = count + 1
        local entry = self.entries[count]
        if not entry then
            entry = { icon = self:AddChild(Image(ATLAS, name .. ".tex")) }
            entry.icon:SetClickable(false)
            self.entries[count] = entry
        elseif entry.name ~= name then
            entry.icon:SetTexture(ATLAS, name .. ".tex")
        end
        entry.name = name
        entry.icon:SetSize(ICON_SIZE, ICON_SIZE)
        entry.width = ICON_SIZE
        if value ~= "" then
            if not entry.label then
                entry.label = self:AddChild(Text(CHATFONT_OUTLINE, TEXT_SIZE))
                entry.label:SetClickable(false)
            end
            entry.label:SetString(value)
            entry.label:SetColour(value:find("^[+x]") and VULNERABLE or RESIST)
            local textWidth = entry.label:GetRegionSize()
            entry.width = math.max(ICON_SIZE, textWidth)
        elseif entry.label then
            entry.label:Kill()
            entry.label = nil
        end
    end
    for i = #self.entries, count + 1, -1 do
        local entry = self.entries[i]
        entry.icon:Kill()
        if entry.label then
            entry.label:Kill()
        end
        self.entries[i] = nil
    end
end

-- Grow outwards on both sides without shifting the HP bar or its anchor.
function HiDefenseWidget:Layout(width, textSize, height, widgetScale)
    local scale = math.min(widgetScale, height / (ICON_SIZE + TEXT_SIZE))
    self:SetScale(scale)
    self:SetPosition(0, textSize * 0.5)
    local left = width * 0.5 / scale + GAP
    local right = left
    for index, entry in ipairs(self.entries) do
        local x
        if index % 2 == 1 then
            x = -left - entry.width * 0.5
            left = left + entry.width + GAP
        else
            x = right + entry.width * 0.5
            right = right + entry.width + GAP
        end
        entry.icon:SetPosition(x, entry.label and TEXT_SIZE * 0.5 or 0)
        if entry.label then
            entry.label:SetPosition(x, -ICON_SIZE * 0.5)
        end
    end
end

return HiDefenseWidget
