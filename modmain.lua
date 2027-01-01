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
        and (not inst:HasTag("INLIMBO") or inst._hiRider:value() ~= nil)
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
    -- Both sides of a rider/mount pair are local entities on this client.
    local guid = inst.GUID
    if widget then
        if reactivate and settings.cached_hp_widgets[guid] == widget then
            widget:CancelRemoving()
            local rider = inst._hiRider:value()
            widget:SetRiderGuid(rider and rider.GUID or 0)
            widget.isInInventory = inst._hiIsInInventoryReplicated:value()
            widget:UpdateState()
        end
        return widget
    end

    widget = root:AddChild(HiHpWidget(inst._hiCurrentHealth, inst._hiMaxHealth))
    widget:SetTarget(inst)
    inst._hiHpWidget = widget
    settings.cached_hp_widgets[guid] = widget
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
    if GLOBAL.HI_SETTINGS:GetDamageNumberOpacity() <= 0 then
        return
    end
    local root = GetOverlayRoot()
    if root and IsActiveTarget(inst) and not inst:HasTag("playerghost") and not inst._hiIsInInventoryReplicated:value()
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
        if inst._hiMaxHealthReplicated and IsActiveTarget(inst)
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

local function HiClientOnRiderDirty(inst)
    if not HiClientTryCreateHpWidget(inst, true) then
        HiClientTryRemoveHpWidget(inst)
    end
end

local function HiClientOnEnterLimbo(inst)
    if inst._hiRider:value() == nil then
        HiClientOnEntityPassive(inst)
    end
end

local function HiClientOnMouseOver(inst)
    local widget = HiClientTryCreateHpWidget(inst)
    if widget ~= nil then
        widget:SetHovered(true)
    end
end

local function HiClientOnMouseOut(inst)
    -- Mouseout may arrive after the target has already entered limbo.
    if inst._hiHpWidget then
        inst._hiHpWidget:SetHovered(false)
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

local function SetChanged(variable, value)
    if variable:value() ~= value then
        variable:set(value)
    end
end

local function SyncRider(inst)
    local rideable = inst.components.rideable
    SetChanged(inst._hiRider, rideable and rideable:GetRider() or nil)
end

local function SyncInventory(inst)
    local item = inst.components.inventoryitem
    SetChanged(inst._hiIsInInventoryReplicated, item ~= nil and item.owner ~= nil)
end

local function SyncDomestication(inst)
    local domesticatable = inst.components.domesticatable
    SetChanged(inst._hiIsBeingDomesticatedReplicated, domesticatable ~= nil and domesticatable.domestication > 0)
end

local function SyncCombat(inst)
    -- The native target can be outside a client's replication range.
    local combat = inst.components.combat
    SetChanged(inst._hiInCombat, combat ~= nil and combat.target ~= nil)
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
    SetChanged(health.inst._hiMaxHealthReplicated, health.maxhealth)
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

local function HookHealthSetters(replica)
    -- DST calls these setters even for direct writes to currenthealth and maxhealth.
    local setCurrent = replica.SetCurrent
    local setMax = replica.SetMax
    replica.SetCurrent = function(self, ...)
        return SyncAfterHealthSet(self.inst, HiServerSyncCurrentHealth, setCurrent(self, ...))
    end
    replica.SetMax = function(self, ...)
        return SyncAfterHealthSet(self.inst, HiServerSyncMaxHealth, setMax(self, ...))
    end
end

local function SyncAfterComponentMethod(inst, sync, ...)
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
        return SyncAfterComponentMethod(self.inst, sync, onRemove(self, ...))
    end
    component._hiRemovalHooked = true
end

-- A creature can gain or lose health before or after any of these components.
-- Install each listener only while both components are present.
local states = {
    combat = { sync = SyncCombat, events = { "newcombattarget", "droppedtarget" } },
    inventoryitem = { sync = SyncInventory, events = { "onputininventory", "exitlimbo", "ondropped" } },
    rideable = { sync = SyncRider, events = { "riderchanged" } },
    domesticatable = { sync = SyncDomestication, events = { "domesticationdelta" } },
}

local function StopWatching(inst, state)
    for _, event in GLOBAL.ipairs(state.events) do
        inst:RemoveEventCallback(event, state.sync)
    end
end

local function OnDomesticationLoaded(inst)
    if inst.components.health then
        SyncDomestication(inst)
    end
end

local function WatchState(inst, component, state)
    -- Another mod's post-init can add the second component inside the first.
    if component._hiWatching then
        return
    end
    component._hiWatching = true
    if not component._hiRemovalHooked then
        HookComponentRemoval(component, state.onRemove)
        if state.sync == SyncDomestication and component.OnLoad then
            -- OnLoad restores domestication directly, without a domesticationdelta.
            local onLoad = component.OnLoad
            component.OnLoad = function(self, ...)
                return SyncAfterComponentMethod(self.inst, OnDomesticationLoaded, onLoad(self, ...))
            end
        end
    end
    for _, event in GLOBAL.ipairs(state.events) do
        inst:ListenForEvent(event, state.sync)
    end
    state.sync(inst)
end

for name, state in GLOBAL.pairs(states) do
    state.onRemove = function(inst)
        if inst.components.health and not inst.components[name] then
            StopWatching(inst, state)
            state.sync(inst)
        end
    end
    AddComponentPostInit(name, function(component, inst)
        if GLOBAL.TheWorld.ismastersim and inst.components.health then
            WatchState(inst, component, state)
        end
    end)
end

local function HiServerOnHealthRemoved(inst)
    if inst.components.health then
        return
    end
    for name, state in GLOBAL.pairs(states) do
        if inst.components[name] then
            StopWatching(inst, state)
            inst.components[name]._hiWatching = nil
        end
    end
    -- Clear the maximum first so clients can distinguish removal from death.
    SetChanged(inst._hiMaxHealthReplicated, 0)
    SetChanged(inst._hiCurrentHealthReplicated, 0)
    SetChanged(inst._hiInCombat, false)
    SetChanged(inst._hiRider, nil)
    SetChanged(inst._hiIsBeingDomesticatedReplicated, false)
    SetChanged(inst._hiIsInInventoryReplicated, false)
end

-- DST constructs the same replica for _health and prereplicated __health on
-- both peers. Its lifetime spans removal and re-addition of the component.
AddClassPostConstruct("components/health_replica", function(replica, inst)
    inst._hiCurrentHealthReplicated = GLOBAL.net_float(inst.GUID, "_hiCurrentHealthReplicated", "hiOnCurrentHealthDirty")
    inst._hiMaxHealthReplicated = GLOBAL.net_float(inst.GUID, "_hiMaxHealthReplicated", "hiOnMaxHealthDirty")
    inst._hiInCombat = GLOBAL.net_bool(inst.GUID, "_hiInCombat", "hiOnCombatDirty")
    inst._hiRider = GLOBAL.net_entity(inst.GUID, "_hiRider", "hiOnRiderDirty")
    inst._hiIsInInventoryReplicated = GLOBAL.net_bool(inst.GUID, "_hiIsInInventoryReplicated", "hiOnIsInInventoryDirty")
    inst._hiIsBeingDomesticatedReplicated = GLOBAL.net_bool(inst.GUID, "_hiIsBeingDomesticatedReplicated", "hiOnIsBeingDomesticatedDirty")

    if GLOBAL.TheWorld.ismastersim then
        HookHealthSetters(replica)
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
        inst:ListenForEvent("hiOnCombatDirty", HiClientOnStateDirty)
        inst:ListenForEvent("hiOnRiderDirty", HiClientOnRiderDirty)
        inst:ListenForEvent("hiOnIsInInventoryDirty", HiOnIsInInventoryDirty)
        inst:ListenForEvent("hiOnIsBeingDomesticatedDirty", HiClientOnStateDirty)
    end
end)

AddComponentPostInit("health", function(health, inst)
    if GLOBAL.TheWorld.ismastersim then
        HookComponentRemoval(health, HiServerOnHealthRemoved)
        HiServerSyncMaxHealth(health)
        HiServerSyncCurrentHealth(health, true)
        for name, state in GLOBAL.pairs(states) do
            local component = inst.components[name]
            if component then
                WatchState(inst, component, state)
            end
        end
    end
end)

-- Client UI and native replica updates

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
        -- Native combat and follower replicas expose getters but no dirty events.
        GLOBAL.TheWorld:DoPeriodicTask(0.2, function()
            GLOBAL.HI_SETTINGS:RefreshTargetStates()
        end)
        AddClassPostConstruct("screens/redux/pausescreen", function(self)
            AddSettingsButton(self)
            local buildMenu = self.BuildMenu
            self.BuildMenu = function(screen, ...)
                return AddSettingsButton(screen, buildMenu(screen, ...))
            end
        end)
    end)
end
