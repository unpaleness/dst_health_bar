local Widget = require "widgets/widget"

local WORLD_UP = Vector3(0, 1, 0)

local HiBaseWidget = Class(Widget, function(self)
    Widget._ctor(self, "HiBaseWidget")
    self.target = nil
    self.targetLastPosition = nil
    self.topHeight = nil
    self.offset = Vector3(0, 0, 0)

    self:Hide()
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

function HiBaseWidget.GetVisualBounds(target)
    local anim = target.AnimState
    if anim == nil or anim.GetVisualBB == nil then
        return nil
    end
    local x1, y1, x2, y2 = anim:GetVisualBB()
    if not (x1 and y1 and x2 and y2) then
        return nil
    end
    local scaleX, scaleY = target.Transform:GetScale()
    if scaleX ~= 1 or scaleY ~= 1 then
        if boundsIncludeTransform == nil then
            boundsIncludeTransform = CheckTransformScale()
        end
        if not boundsIncludeTransform then
            scaleX, scaleY = scaleX or 1, math.abs(scaleY or 1)
            x1, x2 = x1 * scaleX, x2 * scaleX
            y1, y2 = y1 * scaleY, y2 * scaleY
            if scaleX < 0 then
                x1, x2 = x2, x1
            end
        end
    end
    if -math.huge < x1 and x1 < x2 and x2 < math.huge
        and -math.huge < y1 and y1 < y2 and y2 < math.huge then
        return x1, y1, x2, y2
    end
end

function HiBaseWidget.GetVisualFrame(target)
    local x1, y1, x2, y2 = HiBaseWidget.GetVisualBounds(target)
    if x1 == nil then
        return 0, 0, nil
    end
    -- Animation Y points down. A flying sprite can be entirely above its origin.
    return (x1 + x2) * 0.5, -(y1 + y2) * 0.5, y1 < 0 and -y1 or nil
end

function HiBaseWidget.GetScreenPosition(pos, centerX, height)
    local up = TheCamera and TheCamera.camera_up or WORLD_UP
    local anchor = pos + up * (height or 0)
    if centerX and centerX ~= 0 and TheCamera and TheCamera.camera_up and TheCamera.camera_dir then
        anchor = anchor + up:Cross(TheCamera.camera_dir) * centerX
    end
    local x, y = TheSim:GetScreenPos(anchor:Get())
    if x and y and math.abs(x) < math.huge and math.abs(y) < math.huge then
        return x, y
    end
end

function HiBaseWidget:GetPosition()
    if self.targetLastPosition == nil then
        return nil
    end
    local x, y = HiBaseWidget.GetScreenPosition(self.targetLastPosition, self.centerX, self.topHeight)
    if x then
        return Vector3(x, y, 0)
    end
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
        if not self.shown then
            self:Show()
        end
    end
end

return HiBaseWidget
