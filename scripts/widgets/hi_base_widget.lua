local Widget = require "widgets/widget"

local WORLD_UP = Vector3(0, 1, 0)

local HiBaseWidget = Class(Widget, function(self)
    Widget._ctor(self, "HiBaseWidget")
    self.target = nil
    self.targetLastPosition = nil
    self.topHeight = nil
    self.offset = Vector3(0, 0, 0)

    self:SetClickable(false)
    self:UpdateWhilePaused(false)
    self:StartUpdating()
end)

-- GetVisualBB includes AnimState scale. Check Transform scale separately on
-- one local animation frame, without resizing an actual game entity.
local boundsIncludeTransform
local function CheckTransformScale()
    local probe = CreateEntity()
    probe.entity:AddTransform()
    probe.entity:AddAnimState()
    probe.Transform:SetFourFaced()
    probe.AnimState:SetBank("wilson")
    probe.AnimState:SetBuild("wilson")
    probe.AnimState:PlayAnimation("idle")
    local _, y1 = probe.AnimState:GetVisualBB()
    probe.Transform:SetScale(2, 2, 2)
    local _, y2 = probe.AnimState:GetVisualBB()
    probe:Remove()
    return y1 ~= nil and y2 ~= nil and y1 < 0 and y2 < y1 * 1.5
end

function HiBaseWidget.GetVisualHeight(target)
    local anim = target.AnimState
    if anim == nil or anim.GetVisualBB == nil then
        return nil
    end
    -- Animation Y points down. The top is relative to the origin, which
    -- can be well below the bottom of the sprite for flying creatures.
    local _, minY, _, maxY = anim:GetVisualBB()
    if not (minY and maxY and minY < maxY and minY < 0 and maxY < math.huge) then
        return nil
    end
    local height = -minY
    local _, scaleY = target.Transform:GetScale()
    if scaleY ~= 1 and scaleY ~= nil then
        if boundsIncludeTransform == nil then
            boundsIncludeTransform = CheckTransformScale()
        end
        if not boundsIncludeTransform then
            height = height * math.abs(scaleY)
        end
    end
    if height > 0 and height < math.huge then
        return height
    end
end

function HiBaseWidget:GetWorldAnchor()
    if self.targetLastPosition == nil then
        return nil
    end
    local up = TheCamera and TheCamera.camera_up or WORLD_UP
    return self.targetLastPosition + up * (self.topHeight or 0)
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
    if self.target ~= nil and self.target:IsValid() then
        self.targetLastPosition = self.target:GetPosition()
    end
    local pos = self:GetPosition()
    if pos ~= nil then
        self:SetPosition(pos + self:GetOffset())
    end
end

return HiBaseWidget
