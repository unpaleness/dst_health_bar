local Text = require "widgets/text"
local HiBaseWidget = require "widgets/hi_base_widget"
local HiDefenseWidget = require "widgets/hi_defense_widget"
local NineSlice = require "widgets/nineslice"

local HP_SIZE_X = 150
local HP_SIZE_Y = 20
local BOX_BG_PADDING = 6
local BOX_INNER_PADDING = 6
local BOX_BG_MIN_SIZE = 6
local ABOVE_GAP = 8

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

local function GetScaledValues(value, widgetScale)
    -- Let's say 0.25 scale will be at value <= 1 and 1 scale will be at value >= 200
    local cap_min = 1
    local cap_max = 20000
    local result_min = 0.25
    local result_max = 1
    -- local clamped_value = math.min(cap_max, math.max(math.abs(value), cap_min))
    local clamped_value = math.clamp(math.abs(value), cap_min, cap_max)
    local scale = math.log(clamped_value) / math.log(cap_max) * (result_max - result_min) + result_min
    local scale_x = widgetScale * math.max(math.floor(HP_SIZE_X * scale), BOX_BG_MIN_SIZE)
    local scale_y = widgetScale * math.max(math.floor(HP_SIZE_Y * scale), BOX_BG_MIN_SIZE)
    local scale_font = widgetScale * math.max(math.floor(FONT_SIZE_MAX * scale), FONT_SIZE_MIN)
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
    self.text:SetPosition(0, offset)
end

function HiHpWidget:SetAnchor(target, pos, height)
    self.heightTarget = target
    self.targetLastPosition = pos
    self.topHeight = height
end

function HiHpWidget:UpdateAnchor(target)
    if target == nil or not target:IsValid() then
        return
    end
    local pos = target:GetPosition()
    local previous = self.heightTarget == target and self.topHeight or nil
    local height = HiBaseWidget.GetVisualHeight(target) or previous
    if previous ~= nil then
        height = 0.75 * previous + 0.25 * height
    end
    self:SetAnchor(target, pos, height)
end

local function GetRider(inst, riderGuid)
    local rider = HI_SETTINGS.cached_hp_widgets[riderGuid]
    if rider and not rider.isToRemove and rider.target:IsValid() then
        return rider.target, rider
    end
    -- The rider entity can exist without its widget.
    return inst:IsValid() and inst.entity:GetParent() or nil
end

local function GetVisibleMount(guid)
    local mount = HI_SETTINGS.mounts_by_rider[guid]
    if mount and (mount.fadeOpacity > 0 or mount:ShouldShow()) then
        return mount
    end
end

local function GetBarOffset(widgetScale, barHeight, mount)
    local gap = ABOVE_GAP * widgetScale
    local y = gap + barHeight * 0.5
    if mount then
        y = y + mount.hpBarSizeY + mount.textSize + gap
    end
    return Vector3(0, y, 0)
end

function HiHpWidget:GetOffset(mount)
    return GetBarOffset(self.widgetScale, self.hpBarSizeY, mount)
end

function HiHpWidget.GetDamageOrigin(inst)
    local widget = inst._hiHpWidget
    local target = inst
    local anchor = widget
    local riderGuid = inst._hiCurrentRiderGuidReplicated:value()
    if riderGuid ~= 0 then
        local riderTarget, rider = GetRider(inst, riderGuid)
        target = riderTarget or inst
        anchor = rider or widget
    end

    -- Reuse the last smoothed height without advancing the filter on a hit.
    local height = anchor and anchor.heightTarget == target and anchor.topHeight
    height = height or HiBaseWidget.GetVisualHeight(target)
    local mount = GetVisibleMount(inst._hiServerGuidReplicated:value())
    if widget then
        return target, height, widget:GetOffset(mount)
    end

    -- The health event can precede widget creation, including on a lethal hit.
    local scale = HI_SETTINGS:GetWidgetScale()
    local _, barHeight = GetScaledValues(inst._hiMaxHealth, scale)
    return target, height, GetBarOffset(scale, barHeight, mount)
end

function HiHpWidget:PositionBars(mount)
    local pos = self:GetPosition()
    if pos == nil then
        return
    end
    if mount and not self.isToRemove then
        mount:SetAnchor(self.heightTarget, self.targetLastPosition, self.topHeight)
        mount:SetPosition(pos + mount:GetOffset())
    end
    if self.fadeOpacity > 0 then
        self:SetPosition(pos + self:GetOffset(mount))
    end
end

function HiHpWidget:UpdatePositions(wasVisible)
    local mounts = HI_SETTINGS.mounts_by_rider
    -- A departing rider keeps its last height while the mount takes over.
    if self.isToRemove and mounts[self.serverGuid] then
        if self.fadeOpacity > 0 then
            self:PositionBars(mounts[self.serverGuid])
        end
        return
    end

    local target = self.target
    if self.riderGuid ~= 0 then
        local rider
        target, rider = GetRider(self.target, self.riderGuid)
        if rider and mounts[self.riderGuid] == self then
            -- Release the gap if the rider updated before the end of our fade.
            if wasVisible and self.fadeOpacity == 0 and rider.fadeOpacity > 0 then
                rider:PositionBars(nil)
            end
            return
        end
    end
    local mount = GetVisibleMount(self.serverGuid)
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
    self.defensesDirty = true
    self.inst:ListenForEvent("hiOnDefensesDirty", function()
        self.defensesDirty = true
    end, target)
    self._base.SetTarget(self, target)
    self:UpdateState()
end

function HiHpWidget:LayoutDefenses()
    if self.defenses then
        local textWidth = self.text:GetRegionSize()
        local width = math.max(self.hpBarSizeX, textWidth)
        local height = self.hpBarSizeY + self.textSize + ABOVE_GAP * self.widgetScale
        self.defenses:Layout(width, self.textSize, height, self.widgetScale)
    end
end

function HiHpWidget:UpdateDefenses()
    self.defensesDirty = false
    local snapshot = self.target._hiDefensesReplicated:value()
    if not snapshot or snapshot == "" then
        if self.defenses then
            self.defenses:Kill()
            self.defenses = nil
        end
        return
    end
    if not self.defenses then
        self.defenses = self:AddChild(HiDefenseWidget())
    end
    self.defenses:SetValues(snapshot)
    self:LayoutDefenses()
    self.defenses:SetFadeAlpha(self.fadeOpacity * HI_SETTINGS:GetHealthBarOpacity())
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
    local x, y, textSize = GetScaledValues(maxHp, self.widgetScale)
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
    self:LayoutDefenses()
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
    if self.defenses then
        self.defenses:SetFadeAlpha(self.fadeOpacity * HI_SETTINGS:GetHealthBarOpacity())
    end
end

function HiHpWidget:ApplySettings()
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
    if isToVisible and self.defensesDirty then
        self:UpdateDefenses()
    end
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
