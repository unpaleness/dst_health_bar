local Text = require "widgets/text"
local Image = require "widgets/image"
local easing = require "easing"
local HiBaseWidget = require "widgets/hi_base_widget"
local NineSlice = require "widgets/nineslice"

local HP_SIZE_X = 150
local HP_SIZE_Y = 20
local BOX_BG_PADDING = 6
local BOX_INNER_PADDING = 6
local MIN_BAR_SIZE = math.max(BOX_BG_PADDING, BOX_INNER_PADDING) + 1
local ABOVE_GAP = 8

local DAMAGE_INDICATOR_HOLD_TIME = 0.5
local DAMAGE_INDICATOR_SHRINK_TIME = 0.5
local DAMAGE_INDICATOR_HIGHLIGHT_BLEND = 0.55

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

local FONT_SIZE_MAX = 50
local FONT_SIZE_MIN = 10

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
        return STATE_FRIEND
    end
    if target:HasTag("companion") then
        return STATE_FRIEND
    end
    local followTargetGuid = target._hiFollowTargetGuidReplicated:value()
    if followTargetGuid == playerGuid then
        return STATE_FRIEND
    end

    return STATE_NEUTRAL
end

local HiHpWidget = Class(HiBaseWidget, function(self, hp, maxHp)
    HiBaseWidget._ctor(self, "HiHpWidget")
    self.state = STATE_NEUTRAL
    self.isBoss = false
    self.isStructure = false
    self.isWallOrBoat = false
    self.riderGuid = 0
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
    self.frame = {}
    --
    -- settings
    self.isVisibleBySettings = true
    self:ReadSettings()
    --
    self.boxBg = self:AddChild(NineSlice("images/hp_bg.xml"))
    self.box = self:AddChild(NineSlice("images/hp_white.xml"))
    -- The fill's NineSlice adds the same fixed edge on all four sides.
    self.fillEdge = self.box.mid_right:GetSize()
    self.text = self:AddChild(Text(BODYTEXTFONT, FONT_SIZE_MAX, "", UICOLOURS.IVORY))
    self:UpdateOpacity()
    self:UpdateHp(hp, maxHp)
end)

local function GetScaledValues(value, widgetScale)
    local cap_min = 1
    local cap_max = 20000
    local result_min = 0.25
    local result_max = 1
    local clamped_value = math.clamp(math.abs(value), cap_min, cap_max)
    local scale = math.log(clamped_value) / math.log(cap_max) * (result_max - result_min) + result_min
    local scale_x = math.max(widgetScale * math.floor(HP_SIZE_X * scale), MIN_BAR_SIZE)
    local scale_y = math.max(widgetScale * math.floor(HP_SIZE_Y * scale), MIN_BAR_SIZE)
    local scale_font = widgetScale * math.max(math.floor(FONT_SIZE_MAX * scale), FONT_SIZE_MIN)
    return scale_x, scale_y, scale_font
end

function HiHpWidget:HasShowHpAction()
    return self.isAttacking or (self.isHovered and self.showOnMouseOver)
end

function HiHpWidget:ResetHeight()
    self:SetAnchor(nil, nil, nil)
    if self.shown then
        self:Hide()
    end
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

function HiHpWidget:UpdateBounds()
    -- Local bounds are relative to the bar centre, independent of the fade.
    local showBar = HI_SETTINGS:GetHealthBarOpacity() > 0
    local halfWidth = showBar and self.hpBarSizeX * 0.5 or 0
    local halfHeight = showBar and self.hpBarSizeY * 0.5 or 0
    local bottom, top = -halfHeight, halfHeight
    if HI_SETTINGS:GetHealthNumberOpacity() > 0 then
        local w, h = self.text:GetRegionSize()
        halfWidth = math.max(halfWidth, w * 0.5)
        local textBottom = self.textOffset - h * 0.5
        bottom = showBar and math.min(bottom, textBottom) or textBottom
        top = math.max(top, self.textOffset + h * 0.5)
    end
    self.halfWidth, self.bottom, self.top = halfWidth, bottom, top
end

function HiHpWidget:SetAnchor(target, pos, height)
    self.heightTarget = target
    self.targetLastPosition = pos
    self.topHeight = height
end

local function GetVisualTarget(widget)
    if widget.riderGuid == 0 then
        return widget.target
    end
    local rider = HI_SETTINGS.cached_hp_widgets[widget.riderGuid]
    if rider then
        return rider.target
    end
    -- The rider entity can exist without its widget.
    return widget.target:IsValid() and widget.target.entity:GetParent() or nil
end

local function ReadFrame(target, frame)
    local w, h = TheSim:GetScreenSize()
    frame.screenWidth, frame.screenHeight = w, h
    if target == nil or not target:IsValid() or w <= 0 or h <= 0 then
        frame.onScreen = false
        return
    end

    local pos = target:GetPosition()
    local centerX, centerY, height = HiBaseWidget.GetVisualFrame(target)
    local x, y = HiBaseWidget.GetScreenPosition(pos, centerX, centerY)
    frame.target, frame.pos, frame.height = target, pos, height
    frame.onScreen = x ~= nil and x >= 0 and x <= w and y >= 0 and y <= h
    return x, y, centerX, centerY
end

local function GetSmoothedHeight(widget, frame)
    local height = frame.height
    if widget.heightTarget == frame.target and widget.topHeight ~= nil then
        height = 0.90 * widget.topHeight + 0.10 * (height or widget.topHeight)
    end
    return height
end

function HiHpWidget:UpdateAnchor(frame, mount)
    local height = GetSmoothedHeight(self, frame)
    self:SetAnchor(frame.target, frame.pos, height)
    if mount then
        mount:SetAnchor(frame.target, frame.pos, height)
    end
end

function HiHpWidget:GetBarOffsetY(mount)
    local gap = ABOVE_GAP * self.widgetScale
    local y = gap + self.hpBarSizeY * 0.5
    if mount then
        y = y + mount.hpBarSizeY + mount.textSize + gap
    end
    return y
end

function HiHpWidget:SetBarPosition(x, y)
    self:SetPosition(x, y, 0)
    if not self.shown then
        self:Show()
    end
end

local function ClampAxis(value, lower, upper)
    if lower > upper then
        return (lower + upper) * 0.5
    end
    return math.clamp(value, lower, upper)
end

local function GetBarPositions(bar, mount, anchorX, anchorY, width, height)
    local offset = bar:GetBarOffsetY(mount)
    local halfWidth, bottom, top = bar.halfWidth, offset + bar.bottom, offset + bar.top
    local mountOffset
    if mount then
        -- Clamp the pair as one rectangle so the bars keep their spacing.
        mountOffset = mount:GetBarOffsetY()
        halfWidth = math.max(halfWidth, mount.halfWidth)
        bottom = math.min(bottom, mountOffset + mount.bottom)
        top = math.max(top, mountOffset + mount.top)
    end

    local x = ClampAxis(anchorX, halfWidth, width - halfWidth)
    local y = ClampAxis(anchorY, -bottom, height - top)
    return x, y + offset, mountOffset and y + mountOffset
end

function HiHpWidget:PositionBars(mount, width, height)
    local pos = self:GetPosition()
    if pos == nil then
        return
    end
    local bar = self
    if self.fadeOpacity == 0 then
        bar, mount = mount, nil
    end
    local x, y, mountY = GetBarPositions(bar, mount, pos.x, pos.y, width, height)
    bar:SetBarPosition(x, y)
    if mount then
        mount:SetBarPosition(x, mountY)
    end
end

local function GetLaunchBarPosition(widget, frame)
    if widget.shown then
        -- GetPosition() returns the world projection before the screen clamp.
        return widget:GetPositionXYZ()
    end

    -- Preview the first combat frame without advancing either widget's animation.
    local rider = widget.riderGuid ~= 0 and HI_SETTINGS.cached_hp_widgets[widget.riderGuid]
    local mount = HI_SETTINGS.mounts_by_rider[widget.serverGuid]
    local height = GetSmoothedHeight(rider or widget, frame)
    local x, y = HiBaseWidget.GetScreenPosition(frame.pos, nil, height)
    if x == nil then
        return
    end
    if rider and rider.fadeOpacity > 0 then
        local barX, _, mountY = GetBarPositions(rider, widget, x, y, frame.screenWidth, frame.screenHeight)
        return barX, mountY
    end
    if mount and mount.fadeOpacity == 0 then
        mount = nil
    end
    return GetBarPositions(widget, mount, x, y, frame.screenWidth, frame.screenHeight)
end

function HiHpWidget:GetFillRight()
    local edge = self.hpFraction > 0 and self.fillEdge or -self.fillEdge
    return (self.hpFraction - 0.5) * (self.hpBarSizeX - BOX_INNER_PADDING) + edge
end

function HiHpWidget:GetDamageOrigin()
    local frame = {}
    local useBar = self.isVisibleBySettings and HI_SETTINGS:GetHealthBarOpacity() > 0
    local target = GetVisualTarget(self)
    if not target and not useBar then
        target = self.target
    end
    local x, y, centerX, centerY = ReadFrame(target, frame)
    if not frame.onScreen then
        return
    end

    frame.x, frame.y = x, y
    if useBar then
        local barX, barY = GetLaunchBarPosition(self, frame)
        if barX == nil then
            return
        end
        frame.x = barX + self:GetFillRight()
        frame.y = barY
    end

    -- A ridden mount shares the rider's bar layout, but its numbers follow the mount.
    if target ~= self.target then
        frame.target = self.target
        frame.pos = self.target:GetPosition()
        centerX, centerY = HiBaseWidget.GetVisualFrame(self.target)
        x, y = HiBaseWidget.GetScreenPosition(frame.pos, centerX, centerY)
        if x == nil then
            return
        end
    end
    frame.centerX, frame.centerY = centerX, centerY
    frame.offset = Vector3(frame.x - x, frame.y - y, 0)
    return frame
end

function HiHpWidget:SetImageTint(tint)
    local alpha = tint[4] * self.fadeOpacity * HI_SETTINGS:GetHealthBarOpacity()
    self.box:SetTint(tint[1], tint[2], tint[3], alpha)
    if self.damageIndicator then
        local highlight = UICOLOURS.EGGSHELL
        self.damageIndicator:SetTint(
            Lerp(tint[1], highlight[1], DAMAGE_INDICATOR_HIGHLIGHT_BLEND),
            Lerp(tint[2], highlight[2], DAMAGE_INDICATOR_HIGHLIGHT_BLEND),
            Lerp(tint[3], highlight[3], DAMAGE_INDICATOR_HIGHLIGHT_BLEND),
            alpha)
    end
end

function HiHpWidget:SetTarget(target)
    self.serverGuid = target._hiServerGuidReplicated:value()
    self.isInInventory = target._hiIsInInventoryReplicated:value()
    self:SetRiderGuid(target._hiCurrentRiderGuidReplicated:value())
    self:ResetHeight()
    self.isBoss = target:HasTag("epic")
    self.isStructure = target:HasTag("structure")
    self.isWallOrBoat = target:HasTag("boat") or target:HasTag("boatbumper") or target:HasTag("wall")
    self._base.SetTarget(self, target)
    self:UpdateState()
end

function HiHpWidget:InitRemoving()
    self.isHovered = false
    self.isToRemove = true
end

function HiHpWidget:CancelRemoving()
    self.isToRemove = false
end

function HiHpWidget:Kill()
    self:SetRiderGuid(0)
    if self.target and self.target._hiHpWidget == self then
        self.target._hiHpWidget = nil
    end
    if HI_SETTINGS.cached_hp_widgets[self.serverGuid] == self then
        HI_SETTINGS.cached_hp_widgets[self.serverGuid] = nil
    end
    self._base.Kill(self)
end

local function FormatHp(value)
    return tostring(value > 0 and math.max(1, math.floor(value)) or 0)
end

function HiHpWidget:StartDamageIndicator(fraction)
    if not self.damageIndicator then
        self.damageIndicator = self:AddChild(Image("images/global.xml", "square.tex"))
        self.damageIndicator:SetHRegPoint(ANCHOR_LEFT)
        self:SetImageTint(HI_SETTINGS:GetColour(self.state))
        self.text:MoveToFront()
    end

    -- Keep the visible right edge on a second hit, even after healing or shrinking.
    local right = self.hpFraction
    if self.damageElapsed then
        right = math.min(1, right + self.damageFraction * self.damageScale)
    end
    self.damageFraction = right - fraction
    self.damageScale = 1
    self.damageElapsed = 0
end

function HiHpWidget:StopDamageIndicator()
    self.damageElapsed = nil
    self.damageFraction = nil
    self.damageScale = nil
    self.damageIndicator:Hide()
end

function HiHpWidget:ResizeDamageIndicator()
    local innerWidth = self.hpBarSizeX - BOX_INNER_PADDING
    -- At zero HP both fixed edges of the fill disappear with it.
    local edges = self.hpFraction == 0 and 2 * self.fillEdge or 0
    local width = (innerWidth * self.damageFraction + edges) * self.damageScale
    -- Clip only the rendered width. Healing keeps the original animation curve.
    width = math.min(width, innerWidth * (1 - self.hpFraction) + edges)
    self.damageIndicator:SetSize(width, self.hpBarSizeY - BOX_INNER_PADDING + 2 * self.fillEdge)
end

function HiHpWidget:PositionDamageIndicator()
    if self.hpFraction == 1 then
        self.damageIndicator:Hide()
        return
    end
    self.damageIndicator:SetPosition(self:GetFillRight(), 0)
    self:ResizeDamageIndicator()
    if not self.damageIndicator.shown then
        self.damageIndicator:Show()
    end
end

function HiHpWidget:UpdateDamageIndicator(dt)
    self.damageElapsed = self.damageElapsed + dt
    local t = self.damageElapsed - DAMAGE_INDICATOR_HOLD_TIME
    if t <= 0 then
        return
    end
    local duration = DAMAGE_INDICATOR_SHRINK_TIME
    -- Accumulated frame times can fall just short of the deadline.
    if t >= duration - 1e-9 then
        self:StopDamageIndicator()
        return
    end
    self.damageScale = easing.inCubic(t, 1, -1, duration)
    if self.damageIndicator.shown then
        self:ResizeDamageIndicator()
    end
end

function HiHpWidget:UpdateHp(hp, maxHp, force, showDelta)
    local hpChanged = hp ~= self.hp
    local maxHpChanged = maxHp ~= self.maxHp
    local fraction = maxHp > 0 and math.clamp(hp / maxHp, 0, 1) or 0
    -- Resyncs, revivals and new maximums establish a fresh baseline.
    local resetIndicator = maxHpChanged or (hpChanged and (not showDelta or self.hp <= 0))
    if not resetIndicator and fraction < self.hpFraction then
        self:StartDamageIndicator(fraction)
    elseif resetIndicator and self.damageElapsed then
        self:StopDamageIndicator()
    end
    self.hpFraction = fraction

    local scaleChanged = self.appliedScale ~= self.widgetScale
    if maxHpChanged or scaleChanged then
        local x, y, textSize = GetScaledValues(maxHp, self.widgetScale)
        self.appliedScale = self.widgetScale
        if self.hpBarSizeX ~= x or self.hpBarSizeY ~= y or self.textSize ~= textSize then
            self.hpBarSizeX = x
            self.hpBarSizeY = y
            self.textSize = textSize
            self.boxBg:SetSize(x - BOX_BG_PADDING, y - BOX_BG_PADDING)
            self.text:SetSize(textSize)
            self.textOffset = (y + textSize) * 0.5
            self.text:SetPosition(0, self.textOffset)
        end
    end

    local textChanged = hpChanged or maxHpChanged or force
    if textChanged then
        -- Don't update this if it is health initialization
        if self.maxHp and self.maxHp > 0 then
            self.LastShowHpActionTs = GetTime()
        end
        self.hp = hp
        self.maxHp = maxHp
        local resultString = FormatHp(hp)
        if HI_SETTINGS:GetOtherOption(SHOW_MAX_HP) then
            resultString = resultString .. "/" .. FormatHp(maxHp)
        end
        self.text:SetString(resultString)
    end

    local innerWidth = self.hpBarSizeX - BOX_INNER_PADDING
    local hpBarFillerSizeX = innerWidth * fraction
    if self.damageElapsed and (hpChanged or scaleChanged) then
        self:PositionDamageIndicator()
    end
    if textChanged or scaleChanged then
        self:UpdateBounds()
    end

    if fraction == 0 then
        self.box:Hide()
        return
    end
    self.box:Show()
    self.box:SetPosition((hpBarFillerSizeX - innerWidth) * 0.5, 0, 0)
    self.box:SetSize(hpBarFillerSizeX, self.hpBarSizeY - BOX_INNER_PADDING)
end

function HiHpWidget:ReadTargetState()
    local combatTargetGuid = self.target ~= nil and self.target._hiCombatTargetGuidReplicated:value() or 0
    self.isAttacking = combatTargetGuid ~= 0
    self.isGhost = self.target ~= nil and self.target._hiIsGhostReplicated:value() or false

    self.state = GetHpWidgetState(self.target)
    self.isVisibleBySettings = self:GetVisibilityBySettings()
end

function HiHpWidget:UpdateState()
    self:ReadTargetState()
    self:SetImageTint(HI_SETTINGS:GetColour(self.state))
end

function HiHpWidget:UpdateOpacity()
    self:SetImageTint(HI_SETTINGS:GetColour(self.state))
    self.boxBg:SetFadeAlpha(self.fadeOpacity * HI_SETTINGS:GetHealthBarOpacity())
    self.text:SetFadeAlpha(self.fadeOpacity * HI_SETTINGS:GetHealthNumberOpacity())
end

function HiHpWidget:ReadSettings()
    self.showOnlyInCombat = HI_SETTINGS:GetOtherOption(SHOW_ONLY_IN_COMBAT)
    self.showPlayersOutOfCombat = HI_SETTINGS:GetOtherOption(SHOW_PLAYERS_OUT_OF_COMBAT)
    self.showAlliesOutOfCombat = HI_SETTINGS:GetOtherOption(SHOW_ALLIES_OUT_OF_COMBAT)
    self.showOnMouseOver = HI_SETTINGS:GetOtherOption(SHOW_ON_MOUSE_OVER)
    self.hideHpTimeout = HI_SETTINGS:GetHideOutOfCombatTime()
    self.fadeAnimationTime = HI_SETTINGS:GetFadeAnimationTime()
    self.widgetScale = HI_SETTINGS:GetWidgetScale()
end

function HiHpWidget:ApplySettings()
    self:ReadSettings()
    self:ReadTargetState()
    self:UpdateOpacity()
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
    if self.target == nil or self.isGhost or self.isInInventory then
        return false
    end

    if self.showOnlyInCombat and not self.damageElapsed then
        local showOutOfCombat = (self.state == STATE_PLAYER and self.showPlayersOutOfCombat)
            or (self.state == STATE_FRIEND and self.showAlliesOutOfCombat)
        if not showOutOfCombat and self.LastShowHpActionTs + self.hideHpTimeout < GetTime()
            and not self:HasShowHpAction() then
            return false
        end
    end

    return CanEntitySeeTarget(ThePlayer, self.target)
end

function HiHpWidget:ShouldShow(frame)
    if self.isToRemove or not self.isVisibleBySettings or not self:IsVisibleByLogic() then
        return false
    end
    frame = frame or {}
    if frame.onScreen == nil then
        ReadFrame(GetVisualTarget(self), frame)
    end
    return frame.onScreen
end

function HiHpWidget:UpdateFade(dt, frame)
    if self:HasShowHpAction() then
        self.LastShowHpActionTs = GetTime()
    end
    local visible = self:ShouldShow(frame)
    if (visible and self.fadeOpacity < 1) or (not visible and self.fadeOpacity > 0) then
        local step = dt / self.fadeAnimationTime
        self.fadeOpacity = math.clamp(self.fadeOpacity + (visible and step or -step), 0, 1)
        self:UpdateOpacity()
    end
    if self.fadeOpacity == 0 and self.shown then
        self:Hide()
    end
end

function HiHpWidget:UpdateBars(dt, mount)
    if self.damageElapsed then
        self:UpdateDamageIndicator(dt)
    end
    if mount and mount.damageElapsed then
        mount:UpdateDamageIndicator(dt)
    end

    -- The first eligible bar reads the current frame for both widgets.
    local frame = self.frame
    self:UpdateFade(dt, frame)
    if mount then
        mount:UpdateFade(dt, frame)
    end

    local visibleMount = mount and mount.fadeOpacity > 0 and mount or nil
    local draw = self.fadeOpacity > 0 or visibleMount ~= nil
    if draw and frame.onScreen == nil then
        -- A fading bar still needs its position after failing the visibility checks.
        ReadFrame(GetVisualTarget(self), frame)
    end
    if frame.pos then
        -- Keep smoothing even when the frame centre is outside the screen.
        self:UpdateAnchor(frame, mount)
    end
    if draw then
        self:PositionBars(visibleMount, frame.screenWidth, frame.screenHeight)
    end
    frame.onScreen, frame.target, frame.pos = nil, nil, nil

    if mount and mount.isToRemove and mount.fadeOpacity == 0 then
        mount:Kill()
    end
    if self.isToRemove and self.fadeOpacity == 0 then
        self:Kill()
    end
end

function HiHpWidget:OnUpdate(dt)
    -- SetTarget calls OnUpdate(0) before the widget is registered.
    if dt <= 0 then
        return
    end
    if self.updatedByPartner then
        self.updatedByPartner = false
        return
    end

    -- DST can dispatch the two widgets in either order, even on their last frame.
    local mounts = HI_SETTINGS.mounts_by_rider
    local widgets = HI_SETTINGS.cached_hp_widgets
    if self.riderGuid ~= 0 and mounts[self.riderGuid] == self then
        local rider = widgets[self.riderGuid]
        if rider then
            rider.updatedByPartner = true
            rider:UpdateBars(dt, self)
            return
        end
    end
    local mount = mounts[self.serverGuid]
    if mount and widgets[self.serverGuid] == self then
        mount.updatedByPartner = true
        self:UpdateBars(dt, mount)
    else
        self:UpdateBars(dt)
    end
end

return HiHpWidget
