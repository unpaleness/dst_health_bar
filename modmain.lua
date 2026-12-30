local HiHpWidget = nil
local HiDamageWidget = nil

if not GLOBAL.TheNet:IsDedicated() then
    Assets = {
        Asset("IMAGE", "images/hp_bg.tex"),
        Asset("ATLAS", "images/hp_bg.xml"),
        Asset("IMAGE", "images/hp_white.tex"),
        Asset("ATLAS", "images/hp_white.xml"),
    }

    HiHpWidget = require "widgets/hi_hp_widget"
    HiDamageWidget = require "widgets/hi_damage_widget"

    GLOBAL.HI_SETTINGS = require "hi_settings"
    GLOBAL.HI_SETTINGS:Load()
    GLOBAL.HI_LOC = require "hi_localization"
end

-- Client methods

local function GetOverlayRoot()
    local player = GLOBAL.ThePlayer
    return player and player.HUD and player.HUD.overlayroot
end

local function IsActiveTarget(inst)
    -- A mounted beefalo enters limbo on the host but still needs its HP widget.
    return inst:IsValid() and not inst:IsAsleep()
        and (not inst:HasTag("INLIMBO") or inst._hiCurrentRiderGuidReplicated:value() ~= 0)
end

local function HiClientTryCreateHpWidget(inst, reactivate)
    local root = GetOverlayRoot()
    if not root or inst._hiCurrentHealth <= 0 or inst._hiMaxHealth <= 0 or not IsActiveTarget(inst) then
        return nil
    end

    local widget = inst._hiHpWidget
    if widget and widget.parent ~= root then
        widget:Kill()
        widget = nil
    end
    local settings = GLOBAL.HI_SETTINGS
    local serverGuid = inst._hiServerGuidReplicated:value()
    if widget then
        if reactivate and settings.cached_hp_widgets[serverGuid] == widget then
            widget:CancelRemoving()
            widget:SetRiderGuid(inst._hiCurrentRiderGuidReplicated:value())
            widget.isInInventory = inst._hiIsInInventoryReplicated:value()
            widget:UpdateState()
        end
        return widget
    end

    widget = root:AddChild(HiHpWidget(inst._hiCurrentHealth, inst._hiMaxHealth))
    widget:SetTarget(inst)
    inst._hiHpWidget = widget
    settings.cached_hp_widgets[serverGuid] = widget
    return widget
end

local function HiClientTryRemoveHpWidget(inst)
    if GLOBAL.TheNet:IsDedicated() then
        return
    end
    local widget = inst._hiHpWidget
    if widget == nil then
        return
    end
    if widget.inst and widget.inst:IsValid() then
        widget:InitRemoving()
    end
end

local function HiClientTrySpawnDamageWidget(inst, delta)
    local root = GetOverlayRoot()
    if root and IsActiveTarget(inst) and not inst._hiIsInInventoryReplicated:value()
        and GLOBAL.CanEntitySeeTarget(GLOBAL.ThePlayer, inst) then
        local bar = inst._hiHpWidget
        if not bar or bar.parent ~= root then
            bar = HiClientTryCreateHpWidget(inst)
        end
        local origin = bar and bar:GetDamageOrigin()
        if origin then
            root:AddChild(HiDamageWidget(delta)):SetOrigin(origin)
        end
    end
end

local function HiClientSyncHealth(inst, showDelta)
    local hp = inst._hiCurrentHealthReplicated:value()
    local maxHp = inst._hiMaxHealthReplicated:value()
    if maxHp <= 0 then
        -- Health is absent. Fade out with the last readings and forget the old baseline.
        inst._hiCurrentHealth = 0
        inst._hiMaxHealth = 0
        HiClientTryRemoveHpWidget(inst)
        return
    end

    local widget = inst._hiHpWidget
    if widget and inst._hiMaxHealth <= 0 then
        -- A new health component arrived before the previous bar finished fading.
        widget:Kill()
        widget = nil
    end

    if showDelta and inst._hiCurrentHealth > 0 and hp ~= inst._hiCurrentHealth then
        -- Capture the old fill edge before updating the HP bar.
        HiClientTrySpawnDamageWidget(inst, hp - inst._hiCurrentHealth)
        widget = inst._hiHpWidget
    end
    inst._hiCurrentHealth = hp
    inst._hiMaxHealth = maxHp

    if widget and (widget.hp ~= hp or widget.maxHp ~= maxHp) then
        widget:UpdateHp(hp, maxHp, false, showDelta)
    end
    if hp <= 0 then
        HiClientTryRemoveHpWidget(inst)
    elseif not widget or widget.isToRemove or not showDelta then
        HiClientTryCreateHpWidget(inst, true)
    end
end

local function HiClientOnHealthDirty(inst)
    HiClientSyncHealth(inst, true)
end

local function HiClientOnPlayerActivated(_, player)
    if player ~= GLOBAL.ThePlayer or not GetOverlayRoot() then
        return
    end
    -- Widget creation adds entities to Ents, so finish iterating before creating any.
    local targets = {}
    for _, inst in GLOBAL.pairs(GLOBAL.Ents) do
        if inst._hiInitializedLocal and IsActiveTarget(inst)
            and inst._hiCurrentHealthReplicated:value() > 0 and inst._hiMaxHealthReplicated:value() > 0 then
            targets[#targets + 1] = inst
        end
    end
    for _, inst in GLOBAL.ipairs(targets) do
        HiClientSyncHealth(inst, false)
    end
end

local function HiClientOnStateDirty(inst)
    local widget = HiClientTryCreateHpWidget(inst)
    if widget then
        widget:UpdateState()
    end
end

local function HiClientOnEntityActive(inst)
    if inst == nil or not inst:IsValid() then
        return
    end
    HiClientSyncHealth(inst, false)
end

local function HiClientOnEntityPassive(inst)
    if inst == nil or not inst:IsValid() then
        return
    end
    HiClientTryRemoveHpWidget(inst)
end

local function HiClientOnCurrentRiderGuidDirty(inst)
    if not HiClientTryCreateHpWidget(inst, true) then
        HiClientTryRemoveHpWidget(inst)
    end
end

local function HiClientOnEnterLimbo(inst)
    if inst._hiCurrentRiderGuidReplicated:value() == 0 then
        HiClientOnEntityPassive(inst)
    end
end

local function HiClientOnMouseOver(inst)
    local widget = HiClientTryCreateHpWidget(inst)
    if widget ~= nil then
        widget.isHovered = true
    end
end

local function HiClientOnMouseOut(inst)
    -- Mouseout may arrive after the target has already entered limbo.
    if inst._hiHpWidget then
        inst._hiHpWidget.isHovered = false
    end
end

local function HiOnIsInInventoryDirty(inst)
    if not inst._hiIsInInventoryReplicated:value() then
        HiClientTryCreateHpWidget(inst, true)
    elseif inst._hiHpWidget then
        inst._hiHpWidget.isInInventory = true
    end
end

-- Server methods

local function HiServerOnStartFollowing(inst, data)
    local leader = data.leader
    inst._hiFollowTargetGuidReplicated:set(leader ~= nil and leader._hiServerGuidReplicated:value() or 0)
end

local function HiServerOnStopFollowing(inst)
    inst._hiFollowTargetGuidReplicated:set(0)
end

local function HiServerOnRiderChange(inst, data)
    if data and data.newrider then
        inst._hiCurrentRiderGuidReplicated:set(data.newrider._hiServerGuidReplicated:value())
    else
        inst._hiCurrentRiderGuidReplicated:set(0)
    end
end

local function HiServerOnInInventoryChange(inst)
    local intentoryItemComponent = inst.components.inventoryitem
    if intentoryItemComponent ~= nil then
        inst._hiIsInInventoryReplicated:set(intentoryItemComponent.owner ~= nil)
    end
end

local function HiServerOnDomesticationChange(inst, data)
    if data == nil then
        return
    end
    local old = data.old and data.old or 0
    local new = data.new and data.new or 0
    if old ~= new then
        inst._hiIsBeingDomesticatedReplicated:set(new > 0)
    end
end

local function HiServerOnChangeGhost(inst)
    inst._hiIsGhostReplicated:set(inst:HasTag("playerghost"))
end

local function HiServerSyncCurrentHealth(health, force)
    local replicated = health.inst._hiCurrentHealthReplicated
    local previous = replicated:value()
    local current = health.currenthealth
    if current == previous then
        return
    end
    -- Accumulate fractional changes, but always report death, revival and full health.
    if force or current <= 0 or previous <= 0 or current == health.maxhealth
        or GLOBAL.math.abs(current - previous) >= 1 then
        replicated:set(current)
    end
end

local function HiServerSyncMaxHealth(health)
    local replicated = health.inst._hiMaxHealthReplicated
    if health.maxhealth ~= replicated:value() then
        replicated:set(health.maxhealth)
    end
end

-- The replica can outlive its component. Look up the current component after
-- the original setter runs and pass through all its return values.
local function SyncAfterHealthSet(inst, sync, ...)
    local health = inst.components.health
    if health then
        sync(health)
    end
    return ...
end

local function HiServerProcessHealthComponent(health)
    local replica = health.inst.replica.health
    if not replica._hiHealthHooked then
        -- DST calls these setters even for direct writes to currenthealth and maxhealth.
        local setCurrent = replica.SetCurrent
        local setMax = replica.SetMax
        replica.SetCurrent = function(self, ...)
            return SyncAfterHealthSet(self.inst, HiServerSyncCurrentHealth, setCurrent(self, ...))
        end
        replica.SetMax = function(self, ...)
            return SyncAfterHealthSet(self.inst, HiServerSyncMaxHealth, setMax(self, ...))
        end
        replica._hiHealthHooked = true
    end
    HiServerSyncMaxHealth(health)
    HiServerSyncCurrentHealth(health, true)
end

local function HiServerOnCombatTargetChanged(inst)
    -- droppedtarget carries the previous target, so read the component instead.
    local combat = inst.components.combat
    local target = combat and combat.target
    local guid = target and target.GUID or 0
    if inst._hiCombatTargetGuidReplicated:value() ~= guid then
        inst._hiCombatTargetGuidReplicated:set(guid)
    end
end

local function HiServerOnHealthRemoved(inst)
    if inst.components.health then
        return
    end
    -- Clear the maximum first so the client can distinguish removal from death.
    if inst._hiMaxHealthReplicated:value() ~= 0 then
        inst._hiMaxHealthReplicated:set(0)
    end
    if inst._hiCurrentHealthReplicated:value() ~= 0 then
        inst._hiCurrentHealthReplicated:set(0)
    end
end

local function SyncAfterComponentRemoval(inst, sync, ...)
    if inst:IsValid() then
        sync(inst)
    end
    return ...
end

-- RemoveComponent detaches the component before calling its cleanup method.
-- Each replacement needs its own hook, even when the replica is reused.
local function HookComponentRemoval(component, sync)
    if component._hiRemovalHooked then
        return
    end
    local onRemove = component.OnRemoveFromEntity or function() end
    component.OnRemoveFromEntity = function(self, ...)
        return SyncAfterComponentRemoval(self.inst, sync, onRemove(self, ...))
    end
    component._hiRemovalHooked = true
end

-- Component post-inits can run before the prefab post-init.
local function InitPrefab(inst)
    if not inst or inst._hiInitializedLocal then
        return
    end
    inst._hiInitializedLocal = true

    inst._hiServerGuidReplicated = GLOBAL.net_int(inst.GUID, "_hiServerGuidReplicated", "hiOnServerGuidDirty")
    inst._hiServerGuidReplicated:set(inst.GUID)
    inst._hiCurrentHealthReplicated = GLOBAL.net_float(inst.GUID, "_hiCurrentHealthReplicated", "hiOnCurrentHealthDirty")
    inst._hiMaxHealthReplicated = GLOBAL.net_float(inst.GUID, "_hiMaxHealthReplicated", "hiOnMaxHealthDirty")
    inst._hiCombatTargetGuidReplicated = GLOBAL.net_int(inst.GUID, "_hiCombatTargetGuidReplicated", "hiOnCombatTargetDirty")
    inst._hiFollowTargetGuidReplicated = GLOBAL.net_int(inst.GUID, "_hiFollowTargetGuidReplicated", "hiOnFollowTargetDirty")
    inst._hiCurrentRiderGuidReplicated = GLOBAL.net_int(inst.GUID, "_hiCurrentRiderGuidReplicated", "hiOnCurrentRiderGuidDirty")
    inst._hiIsInInventoryReplicated = GLOBAL.net_bool(inst.GUID, "_hiIsInInventoryReplicated", "hiOnIsInInventoryDirty")
    inst._hiIsBeingDomesticatedReplicated = GLOBAL.net_bool(inst.GUID, "_hiIsBeingDomesticatedReplicated", "hiOnIsBeingDomesticatedDirty")
    inst._hiIsGhostReplicated = GLOBAL.net_bool(inst.GUID, "_hiIsGhostReplicated", "hiOnIsGhostDirty")
    inst._hiIsGhostReplicated:set(inst:HasTag("playerghost"))

    if GLOBAL.TheWorld.ismastersim then
        inst:ListenForEvent("startfollowing", HiServerOnStartFollowing)
        inst:ListenForEvent("stopfollowing", HiServerOnStopFollowing)
        inst:ListenForEvent("riderchanged", HiServerOnRiderChange)
        inst:ListenForEvent("onputininventory", HiServerOnInInventoryChange)
        inst:ListenForEvent("exitlimbo", HiServerOnInInventoryChange)
        inst:ListenForEvent("ondropped", HiServerOnInInventoryChange)
        inst:ListenForEvent("domesticationdelta", HiServerOnDomesticationChange)
        inst:ListenForEvent("ms_becameghost", HiServerOnChangeGhost)
        inst:ListenForEvent("ms_respawnedfromghost", HiServerOnChangeGhost)
    end
    if not GLOBAL.TheNet:IsDedicated() then
        -- Keep the previous health values for client-side damage numbers.
        inst._hiCurrentHealth = 0
        inst._hiMaxHealth = 0
        inst:ListenForEvent("exitlimbo", HiClientOnEntityActive)
        inst:ListenForEvent("entitywake", HiClientOnEntityActive)
        inst:ListenForEvent("enterlimbo", HiClientOnEnterLimbo)
        inst:ListenForEvent("entitysleep", HiClientOnEntityPassive)
        inst:ListenForEvent("onremove", HiClientOnEntityPassive)
        inst:ListenForEvent("mouseover", HiClientOnMouseOver)
        inst:ListenForEvent("mouseout", HiClientOnMouseOut)
        inst:ListenForEvent("hiOnCurrentHealthDirty", HiClientOnHealthDirty)
        inst:ListenForEvent("hiOnMaxHealthDirty", HiClientOnHealthDirty)
        inst:ListenForEvent("hiOnCombatTargetDirty", HiClientOnStateDirty)
        inst:ListenForEvent("hiOnFollowTargetDirty", HiClientOnStateDirty)
        inst:ListenForEvent("hiOnCurrentRiderGuidDirty", HiClientOnCurrentRiderGuidDirty)
        inst:ListenForEvent("hiOnIsInInventoryDirty", HiOnIsInInventoryDirty)
        inst:ListenForEvent("hiOnIsBeingDomesticatedDirty", HiClientOnStateDirty)
        inst:ListenForEvent("hiOnIsGhostDirty", HiClientOnStateDirty)
    end
end

AddPrefabPostInitAny(InitPrefab)

AddComponentPostInit("combat", function(self, inst)
    if GLOBAL.TheWorld.ismastersim then
        InitPrefab(inst)
        HookComponentRemoval(self, HiServerOnCombatTargetChanged)
        if not inst._hiCombatEventsRegistered then
            inst:ListenForEvent("newcombattarget", HiServerOnCombatTargetChanged)
            inst:ListenForEvent("droppedtarget", HiServerOnCombatTargetChanged)
            inst._hiCombatEventsRegistered = true
        end
        HiServerOnCombatTargetChanged(inst)
    end
end)
AddComponentPostInit("health", function(self, inst)
    if GLOBAL.TheWorld.ismastersim then
        InitPrefab(inst)
        HookComponentRemoval(self, HiServerOnHealthRemoved)
        HiServerProcessHealthComponent(self)
    end
end)
AddComponentPostInit("domesticatable", function(self, inst)
    if GLOBAL.TheWorld.ismastersim then
        InitPrefab(inst)
        inst._hiIsBeingDomesticatedReplicated:set(self.domestication > 0)
    end
end)

-- Settings up user configuration in-game widget. Client only

if not GLOBAL.TheNet:IsDedicated() then
    local HiSettingsScreen = require "widgets/hi_settings_screen"

    local function AddSettingsButton(screen, ...)
        local menu = screen.menu
        if menu and not menu._hiSettingsAdded then
            menu:AddItem(GLOBAL.HI_LOC:Get("hiButtonSettings"), function()
                local settingsScreen = HiSettingsScreen()
                screen:unpause()
                GLOBAL.ThePlayer.HUD:OpenScreenUnderPause(settingsScreen)
            end)
            menu._hiSettingsAdded = true
            menu:SetPosition(0, -menu.offset * (#menu.items - 1) / 2, 0)
            menu.items[#menu.items]:SetScale(.7)
        end
        return ...
    end

    AddSimPostInit(function()
        GLOBAL.TheWorld:ListenForEvent("playeractivated", HiClientOnPlayerActivated)
        AddClassPostConstruct("screens/redux/pausescreen", function(self)
            AddSettingsButton(self)
            local buildMenu = self.BuildMenu
            self.BuildMenu = function(screen, ...)
                return AddSettingsButton(screen, buildMenu(screen, ...))
            end
        end)
    end)
end
