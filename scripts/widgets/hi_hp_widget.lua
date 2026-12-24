local Text = require "widgets/text"
local HiBaseWidget = require "widgets/hi_base_widget"
local NineSlice = require "widgets/nineslice"

local HP_SIZE_X = 150
local HP_SIZE_Y = 20
local BOX_BG_PADDING = 6
local BOX_INNER_PADDING = 6
local BOX_BG_MIN_SIZE = 6
local HP_WIDGET_OFFSET = Vector3(0, -20, 0)
local HP_WIDGET_RIDER_OFFSET = Vector3(0, 50, 0)
local ABOVE_GAP = 8
local WORLD_UP = Vector3(0, 1, 0)

local STATE_NEUTRAL = 1
local STATE_FRIEND = 2
local STATE_HOSTILE = 3
local STATE_PLAYER = 4

local VISIBILITY_INDEX_ME = 1
local VISIBILITY_INDEX_OTHER_PLAYER = 2
local VISIBILITY_INDEX_BOSS = 3
local VISIBILITY_INDEX_STRUCTURE = 4
local VISIBILITY_INDEX_OTHER = 5
local VISIBILITY_INDEX_WALL_BOAT = 6
local VISIBILITY_INDEX_HOSTILE = 7
local VISIBILITY_INDEX_FRIEND = 8

local SHOW_MAX_HP = 1
local SHOW_ONLY_IN_COMBAT = 2
local SHOW_PLAYERS_OUT_OF_COMBAT = 3
local SHOW_ALLIES_OUT_OF_COMBAT = 4
local SHOW_ON_MOUSE_OVER = 5
local SHOW_BELOW = 6

local FONT_SIZE_MAX = 50
local FONT_SIZE_MIN = 10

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

local function GetVisualHeight(target)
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

local function GetHpWidgetState(target)
    if target == nil then
        return STATE_NEUTRAL
    end
    if target:HasTag("player") then
        return STATE_PLAYER
    end
    local playerGuid = ThePlayer and ThePlayer._hiServerGuidReplicated:value() or 0
    local combatTargetGuid = target._hiCombatTargetGuidReplicated:value()
    if combatTargetGuid == playerGuid then
        return STATE_HOSTILE
    end
    if target._hiIsBeingDomesticatedReplicated:value() then
        -- print("GetHpWidgetState: being domesticated", target)
        return STATE_FRIEND
    end
    if target:HasTag("companion") then
        -- print("GetHpWidgetState: is companion", target)
        return STATE_FRIEND
    end
    local followTargetGuid = target._hiFollowTargetGuidReplicated:value()
    if followTargetGuid == playerGuid then
        -- print("GetHpWidgetState: follows player", target, followTargetGuid)
        return STATE_FRIEND
    end

    return STATE_NEUTRAL
end

local HiHpWidget = Class(HiBaseWidget, function(self, hp, maxHp)
    HiBaseWidget._ctor(self, "HiHpWidget")
    self.offset = HP_WIDGET_OFFSET
    self.hpBarSizeX = HP_SIZE_X
    self.hpBarSizeY = HP_SIZE_Y
    self.textSize = FONT_SIZE_MAX
    self.hp = 0
    self.maxHp = 0
    self.state = STATE_NEUTRAL
    self.isBoss = false
    self.isStructure = false
    self.isWallOrBoat = false
    self.riderGuid = 0
    self.showBelow = false
    self.isAbove = false
    self.isInInventory = false
    self.isHovered = false
    self.isToRemove = false
    self.isGhost = false
    -- for showOnlyInCombat mode
    self.isAttacking = false
    self.LastShowHpActionTs = -math.huge
    --
    -- animation
    self.fadeOpacity = 0
    --
    -- settings
    self.hideHpTimeout = 0
    self.fadeAnimationTime = 0
    self.widgetScale = 1
    self.isVisibleBySettings = true
    self.showOnlyInCombat = false
    self.showPlayersOutOfCombat = false
    self.showAlliesOutOfCombat = false
    self.showOnMouseOver = false
    --
    self.boxBg = self:AddChild(NineSlice("images/hp_bg.xml"))
    self.boxBg:SetSize(self.hpBarSizeX - BOX_BG_PADDING, self.hpBarSizeY - BOX_BG_PADDING)
    self.box = self:AddChild(NineSlice("images/hp_white.xml"))
    self.box:SetSize(self.hpBarSizeX - BOX_INNER_PADDING, self.hpBarSizeY - BOX_INNER_PADDING)
    self.text = self:AddChild(Text(BODYTEXTFONT, self.textSize, math.floor(hp), { 1, 1, 1, 1 }))
    self:UpdateTextPosition()
    self:ApplySettings()
    self:UpdateHp(hp, maxHp)
    self:UpdateWhilePaused(false)
end)

function HiHpWidget:GetScaledValues(value)
    -- Let's say 0.25 scale will be at value <= 1 and 1 scale will be at value >= 200
    local cap_min = 1
    local cap_max = 20000
    local result_min = 0.25
    local result_max = 1
    -- local clamped_value = math.min(cap_max, math.max(math.abs(value), cap_min))
    local clamped_value = math.clamp(math.abs(value), cap_min, cap_max)
    local scale = math.log(clamped_value) / math.log(cap_max) * (result_max - result_min) + result_min
    local scale_x = self.widgetScale * math.max(math.floor(HP_SIZE_X * scale), BOX_BG_MIN_SIZE)
    local scale_y = self.widgetScale * math.max(math.floor(HP_SIZE_Y * scale), BOX_BG_MIN_SIZE)
    local scale_font = self.widgetScale * math.max(math.floor(FONT_SIZE_MAX * scale), FONT_SIZE_MIN)
    return scale_x, scale_y, scale_font
end

function HiHpWidget:HasShowHpAction()
    return self.isAttacking or (self.isHovered and self.showOnMouseOver)
end

function HiHpWidget:ResetHeight()
    self:SetAnchor(nil, self.targetLastPosition, nil)
end

function HiHpWidget:SetRiderGuid(guid)
    if self.riderGuid == guid then
        return
    end
    self:ResetHeight()
    local mounts = HI_SETTINGS.mounts_by_rider
    if mounts[self.riderGuid] == self then
        mounts[self.riderGuid] = nil
    end
    self.riderGuid = guid
    if guid ~= 0 then
        mounts[guid] = self
    end
end

function HiHpWidget:UpdateTextPosition()
    local offset = (self.hpBarSizeY + self.textSize) * 0.5
    self.text:SetPosition(0, self.isAbove and offset or -offset)
end

function HiHpWidget:SetAnchor(target, pos, height)
    self.heightTarget = target
    self.targetLastPosition = pos
    self.topHeight = height
    local above = height ~= nil
    if above ~= self.isAbove then
        self.isAbove = above
        self:UpdateTextPosition()
    end
end

function HiHpWidget:UpdateAnchor(target)
    if target == nil or not target:IsValid() then
        return
    end
    local pos = target:GetPosition()
    local previous = self.heightTarget == target and self.topHeight or nil
    local height = GetVisualHeight(target) or previous
    if previous ~= nil then
        height = 0.75 * previous + 0.25 * height
    end
    self:SetAnchor(target, pos, height)
end

function HiHpWidget:GetWorldAnchor()
    if self.isAbove then
        local up = TheCamera and TheCamera.camera_up or WORLD_UP
        return self.targetLastPosition + up * self.topHeight
    end
    return self._base.GetWorldAnchor(self)
end

function HiHpWidget:GetOffset(mount)
    if self.isAbove then
        local gap = ABOVE_GAP * self.widgetScale
        local y = gap + self.hpBarSizeY * 0.5
        if mount then
            y = y + mount.hpBarSizeY + mount.textSize + gap
        end
        return Vector3(0, y, 0)
    end
    return mount and self.offset + HP_WIDGET_RIDER_OFFSET * self.widgetScale or self.offset
end

function HiHpWidget:PositionBars(mount)
    local pos = self:GetPosition()
    if pos == nil then
        return
    end
    if mount and not self.showBelow and not self.isToRemove then
        mount:SetAnchor(self.heightTarget, self.targetLastPosition, self.topHeight)
        mount:SetPosition(pos + mount:GetOffset())
    end
    if self.fadeOpacity > 0 then
        self:SetPosition(pos + self:GetOffset(mount))
    end
end

function HiHpWidget:UpdatePositions(wasVisible)
    local mounts = HI_SETTINGS.mounts_by_rider
    local mount = mounts[self.serverGuid]
    -- A departing rider keeps its last height while the mount takes over.
    if self.showBelow or (mount and self.isToRemove) then
        if self.fadeOpacity > 0 then
            self:PositionBars(mount)
        end
        return
    end

    local target = self.target
    if self.riderGuid ~= 0 then
        local rider = HI_SETTINGS.cached_hp_widgets[self.riderGuid]
        if rider and not rider.isToRemove and mounts[self.riderGuid] == self then
            -- Release the gap if the rider updated before the end of our fade.
            if wasVisible and self.fadeOpacity == 0 and rider.fadeOpacity > 0 then
                rider:PositionBars(nil)
            end
            return
        end
        -- The rider entity can exist without its widget.
        target = target:IsValid() and target.entity:GetParent() or nil
    end
    if mount and mount.fadeOpacity == 0 and not mount:ShouldShow() then
        mount = nil
    end
    if self.fadeOpacity == 0 and mount == nil then
        return
    end
    self:UpdateAnchor(target)
    self:PositionBars(mount)
end

function HiHpWidget:SetImageTint(tint)
    self.box:SetTint(tint[1], tint[2], tint[3], tint[4] * self.fadeOpacity * HI_SETTINGS:GetHealthBarOpacity())
end

function HiHpWidget:SetTarget(target)
    self.serverGuid = target._hiServerGuidReplicated:value()
    self:SetRiderGuid(target._hiCurrentRiderGuidReplicated:value())
    self:ResetHeight()
    self.isBoss = target:HasTag("epic")
    self.isStructure = target:HasTag("structure")
    self.isWallOrBoat = target:HasTag("boat") or target:HasTag("boatbumper") or target:HasTag("wall")
    self._base.SetTarget(self, target)
    self:UpdateState()
end

function HiHpWidget:InitRemoving()
    self.isToRemove = true
end

function HiHpWidget:CancelRemoving()
    self.isToRemove = false
end

function HiHpWidget:Kill()
    self:SetRiderGuid(0)
    if self.target ~= nil then
        self.target._hiHpWidget = nil
        HI_SETTINGS.cached_hp_widgets[self.serverGuid] = nil
        HI_SETTINGS.cached_hp_widgets_num = HI_SETTINGS.cached_hp_widgets_num - 1
    else
        print("HiHpWidget:Kill: invalid target, cannot cleanup")
    end
    self.boxBg:Kill()
    self.box:Kill()
    self.text:Kill()
    self._base.Kill(self)
end

function HiHpWidget:UpdateHp(hp, maxHp, force)
    if hp ~= self.hp or maxHp ~= self.maxHp or force then
        -- Don't update this if it is health initialization
        if self.maxHp ~= 0 then
            self.LastShowHpActionTs = GetTime()
        end
        self.hp = hp
        self.maxHp = maxHp
        local resultString = tostring(math.floor(self.hp))
        if HI_SETTINGS:GetOtherOption(SHOW_MAX_HP) then
            resultString = resultString .. "/" .. tostring(math.floor(self.maxHp))
        end
        self.text:SetString(resultString)
    end
    local x, y, textSize = self:GetScaledValues(maxHp)
    if self.hpBarSizeX ~= x or self.hpBarSizeY ~= y then
        self.hpBarSizeX = x
        self.hpBarSizeY = y
        self.textSize = textSize
        self.boxBg:SetSize(self.hpBarSizeX - BOX_BG_PADDING, self.hpBarSizeY - BOX_BG_PADDING)
        self.text:SetSize(self.textSize)
        self:UpdateTextPosition()
    end
    local hpBarFillerSizeX = math.max((self.hpBarSizeX - BOX_INNER_PADDING) * hp / maxHp, 0)
    self.box:SetPosition((BOX_INNER_PADDING - self.hpBarSizeX + hpBarFillerSizeX) * 0.5, 0, 0)
    self.box:SetSize(hpBarFillerSizeX, self.hpBarSizeY - BOX_INNER_PADDING)
end

function HiHpWidget:UpdateState()
    local combatTargetGuid = self.target ~= nil and self.target._hiCombatTargetGuidReplicated:value() or 0
    self.isAttacking = combatTargetGuid ~= 0
    self.isGhost = self.target ~= nil and self.target._hiIsGhostReplicated:value() or false

    self.state = GetHpWidgetState(self.target)
    self.isVisibleBySettings = self:GetVisibilityBySettings()
    self:SetImageTint(HI_SETTINGS:GetColour(self.state))
end

function HiHpWidget:UpdateOpacity()
    self:SetImageTint(HI_SETTINGS:GetColour(self.state))
    self.boxBg:SetFadeAlpha(self.fadeOpacity * HI_SETTINGS:GetHealthBarOpacity())
    self.text:SetFadeAlpha(self.fadeOpacity * HI_SETTINGS:GetHealthNumberOpacity())
end

function HiHpWidget:ApplySettings()
    local showBelow = HI_SETTINGS:GetOtherOption(SHOW_BELOW)
    if showBelow ~= self.showBelow then
        self.showBelow = showBelow
        self:ResetHeight()
    end
    self.showOnlyInCombat = HI_SETTINGS:GetOtherOption(SHOW_ONLY_IN_COMBAT)
    self.showPlayersOutOfCombat = HI_SETTINGS:GetOtherOption(SHOW_PLAYERS_OUT_OF_COMBAT)
    self.showAlliesOutOfCombat = HI_SETTINGS:GetOtherOption(SHOW_ALLIES_OUT_OF_COMBAT)
    self.showOnMouseOver = HI_SETTINGS:GetOtherOption(SHOW_ON_MOUSE_OVER)
    self.hideHpTimeout = HI_SETTINGS:GetHideOutOfCombatTime()
    self.fadeAnimationTime = HI_SETTINGS:GetFadeAnimationTime()
    self.widgetScale = HI_SETTINGS:GetWidgetScale()
    self:UpdateOpacity()
    self:UpdateState()
    self:UpdateHp(self.hp, self.maxHp, true)
end

function HiHpWidget:GetVisibilityBySettings()
    if self.state == STATE_PLAYER then
        if self.target == ThePlayer then
            return HI_SETTINGS:GetVisibility(VISIBILITY_INDEX_ME)
        else
            return HI_SETTINGS:GetVisibility(VISIBILITY_INDEX_OTHER_PLAYER)
        end
    else
        if self.isBoss then
            return HI_SETTINGS:GetVisibility(VISIBILITY_INDEX_BOSS)
        elseif self.isStructure then
            return HI_SETTINGS:GetVisibility(VISIBILITY_INDEX_STRUCTURE)
        elseif self.isWallOrBoat then
            return HI_SETTINGS:GetVisibility(VISIBILITY_INDEX_WALL_BOAT)
        elseif self.state == STATE_HOSTILE then
            return HI_SETTINGS:GetVisibility(VISIBILITY_INDEX_HOSTILE)
        elseif self.state == STATE_FRIEND then
            return HI_SETTINGS:GetVisibility(VISIBILITY_INDEX_FRIEND)
        else
            return HI_SETTINGS:GetVisibility(VISIBILITY_INDEX_OTHER)
        end
    end
end

function HiHpWidget:IsVisibleByLogic()
    if self.target == nil then
        return false
    end
    -- don't show ghosts' hp
    if self.isGhost then
        return false
    end
    -- if player shouldn't see target (i.e. target is in shadow)
    if not CanEntitySeeTarget(ThePlayer, self.target) then
        return false
    end
    -- don't show hp bar for entities in inventory
    if self.isInInventory then
        return false
    end
    -- show players and allies if enabled in settings
    if (self.state == STATE_PLAYER and self.showPlayersOutOfCombat) or (self.state == STATE_FRIEND and self.showAlliesOutOfCombat) then
        return true
    end
    -- if out of combat
    -- The rider may check the mount before the mount updates its timestamp.
    if self.showOnlyInCombat and self.LastShowHpActionTs + self.hideHpTimeout < GetTime() and not self:HasShowHpAction() then
        return false
    end
    return true
end

function HiHpWidget:ShouldShow()
    return not self.isToRemove and self.isVisibleBySettings and self:IsVisibleByLogic()
end

function HiHpWidget:OnUpdate(dt)
    if self:HasShowHpAction() then
        self.LastShowHpActionTs = GetTime()
    end
    local wasVisible = self.fadeOpacity > 0
    local isToVisible = self:ShouldShow()
    if isToVisible and self.fadeOpacity < 1 then
        self.fadeOpacity = math.clamp(self.fadeOpacity + dt / self.fadeAnimationTime, 0, 1)
        self:UpdateOpacity()
    end
    if not isToVisible and self.fadeOpacity > 0 then
        self.fadeOpacity = math.clamp(self.fadeOpacity - dt / self.fadeAnimationTime, 0, 1)
        self:UpdateOpacity()
    end

    -- SetTarget calls OnUpdate(0) before the widget is registered with its partner.
    if dt > 0 then
        self:UpdatePositions(wasVisible)
    end
    if not isToVisible and self.fadeOpacity == 0 then
        self:Hide()
        if self.isToRemove then
            self:Kill()
        end
        return
    end

    if self.fadeOpacity > 0 then
        self:Show()
    end
end

return HiHpWidget
