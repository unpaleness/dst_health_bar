local Widget = require "widgets/widget"

local HiBaseWidget = Class(Widget, function(self)
    Widget._ctor(self, "HiBaseWidget")
	self.target = nil
    self.targetLastPosition = nil
    self.offset = Vector3(0, 0, 0)

    self:SetClickable(false)
    self:UpdateWhilePaused(false)
    self:StartUpdating()
end)

function HiBaseWidget:GetWorldAnchor()
    if self.target ~= nil and self.target:IsValid() then
        self.targetLastPosition = self.target:GetPosition()
    end
    return self.targetLastPosition
end

function HiBaseWidget:GetPosition()
    local anchor = self:GetWorldAnchor()
    if anchor == nil then
        return nil
    end
    local x, y = TheSim:GetScreenPos(anchor:Get())
    return Vector3(x, y, 0)
end

function HiBaseWidget:GetOffset()
    return self.offset
end

function HiBaseWidget:SetTarget(target)
    self.target = target
    self:OnUpdate(0)
end

function HiBaseWidget:OnUpdate(dt)
    local pos = self:GetPosition()
    if pos ~= nil then
        self:SetPosition(pos + self:GetOffset())
    end
end

return HiBaseWidget
