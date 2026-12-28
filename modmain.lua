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
    if not settings.cached_hp_widgets[serverGuid] then
        settings.cached_hp_widgets_num = settings.cached_hp_widgets_num + 1
    end
    settings.cached_hp_widgets[serverGuid] = widget
    return widget
end

local function HiClientTryRemoveHpWidget(inst)
    -- print("HiClientTryRemoveHpWidget", inst)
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
    -- print("HiClientTryRemoveHpWidget", inst, ", cached widgets: ", GLOBAL.HI_SETTINGS.cached_hp_widgets_num)
end

local function HiClientTrySpawnDamageWidget(inst, delta)
    local root = GetOverlayRoot()
    if root and GLOBAL.CanEntitySeeTarget(GLOBAL.ThePlayer, inst) then
        local widget = root:AddChild(HiDamageWidget(delta))
        widget:SetTarget(inst)
    end
end

local function HiClientSyncHealth(inst, showDelta)
    local hp = inst._hiCurrentHealthReplicated:value()
    local maxHp = inst._hiMaxHealthReplicated:value()
    if showDelta and inst._hiCurrentHealth > 0 and hp ~= inst._hiCurrentHealth then
        HiClientTrySpawnDamageWidget(inst, hp - inst._hiCurrentHealth)
    end
    inst._hiCurrentHealth = hp
    inst._hiMaxHealth = maxHp

    local widget = inst._hiHpWidget
    if widget and (widget.hp ~= hp or widget.maxHp ~= maxHp) then
        widget:UpdateHp(hp, maxHp)
    end
    if hp <= 0 or maxHp <= 0 then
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

local function HiClientOnCombatTargetDirty(inst)
    -- print("HiClientOnCombatTargetDirty", inst)
	local hpWidget = HiClientTryCreateHpWidget(inst)
	if hpWidget ~= nil then
		hpWidget:UpdateState()
    else
        -- print("HiClientOnCombatTargetDirty", inst, "invalid widget!")
	end
end

local function HiClientOnFollowTargetDirty(inst)
    -- print("HiClientOnFollowTargetDirty", inst, inst._hiServerGuidReplicated:value())
	local hpWidget = HiClientTryCreateHpWidget(inst)
	if hpWidget ~= nil then
		hpWidget:UpdateState()
    else
        -- print("HiClientOnFollowTargetDirty", inst, "invalid widget!")
	end
end

local function HiClientOnEntityActive(inst)
    -- print("HiClientOnEntityActive", inst)
    if inst == nil or not inst:IsValid() then
        return
    end
    HiClientSyncHealth(inst, false)
end

local function HiClientOnEntityPassive(inst)
    -- print("HiClientOnEntityPassive", inst)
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

--[[
local function HiClientOnCombinedDamageStringDirty(inst)
	local combinedDamageStringReplicated = inst._hiCombinedDamageString:value()
	print("HiClientOnCombinedDamageStringDirty:", inst, ": pack: ", combinedDamageStringReplicated)
	local tokens = string.split(combinedDamageStringReplicated, ";")
	for i, token in ipairs(tokens) do
		print("HiClientOnCombinedDamageStringDirty:", inst, ": tokens: ", i, " - ", token)
	end
	if #tokens < 2 then
		print("HiClientOnCombinedDamageStringDirty:", inst, " bad params pack")
		return
	end
	local value = GLOBAL.tonumber(tokens[1]) or 0
	local type = tokens[2]
	if value == nil then
		print("HiClientOnCombinedDamageStringDirty:", inst, " bad value")
		return
	end
	if value ~= 0 then
        if not GLOBAL.TheNet:IsDedicated() and GLOBAL.ThePlayer ~= nil then
            GLOBAL.ThePlayer.HUD.overlayroot:AddChild(HiDamageWidget(inst, value, type))
        end
	end
end
]]

local function HiClientOnExitLimbo(inst)
    -- print("HiClientOnExitLimbo", inst)
    HiClientOnEntityActive(inst)
end

local function HiClientOnWake(inst)
    -- print("HiClientOnWake", inst)
    HiClientOnEntityActive(inst)
end

local function HiClientOnEnterLimbo(inst)
    if inst._hiCurrentRiderGuidReplicated:value() == 0 then
        HiClientOnEntityPassive(inst)
    end
end

local function HiClientOnSleep(inst)
    -- print("HiClientOnSleep", inst)
    HiClientOnEntityPassive(inst)
end

local function HiClientOnRemove(inst)
    -- print("HiClientOnRemove", inst)
    HiClientOnEntityPassive(inst)
end

local function HiClientOnMouseOver(inst)
    -- print("HiClientOnMouseOver", inst)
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

local function HiOnIsBeingDomesticatedDirty(inst)
    -- print("HiOnIsBeingDomesticatedDirty", inst)
    local widget = HiClientTryCreateHpWidget(inst)
    if widget ~= nil then
        widget:UpdateState()
    end
end

local function HiOnIsGhostDirty(inst)
    -- print("HiOnIsGhostDirty", inst)
    local widget = HiClientTryCreateHpWidget(inst)
    if widget ~= nil then
        widget:UpdateState()
    end
end

-- Server methods

local function HiServerOnStartFollowing(inst, data)
	-- print("HiServerOnStartFollowing", inst, data.leader)
	local leader = data.leader
	inst._hiFollowTargetGuidReplicated:set(leader ~= nil and leader._hiServerGuidReplicated:value() or 0)
end

local function HiServerOnStopFollowing(inst, data)
	-- print("HiServerOnStopFollowing", inst, data.leader)
	inst._hiFollowTargetGuidReplicated:set(0)
end

--[[
local function HiServerOnAttacked(inst, data)
	local combatComponent = inst.components.combat
    if combatComponent == nil then
		return
	end
	if data == nil or data.original_damage == nil or data.damageresolved == nil then
		return
	end
	local damage_blocked = data.original_damage - data.damageresolved
	if damage_blocked > 0 then
		local damage_string = tostring(damage_blocked) .. ";blocked"
		inst._hiCombinedDamageString:set_local(damage_string)
		inst._hiCombinedDamageString:set(damage_string)
	end
end
]]

local function HiServerOnRiderChange(inst, data)
    -- print("HiServerOnRiderChanged", inst, data and data.newrider or nil)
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
    -- print("HiServerOnChangeGhost", inst, inst:HasTag("playerghost"))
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

-- Subscription on all prefabs initialization. Here we create network variables, make subscriptions on events. This should be done on both client and server

local function InitPrefab(inst)
    if inst == nil then
        return
    end
    if inst._hiInitializedLocal ~= nil and inst._hiInitializedLocal then
        return
    end
    inst._hiInitializedLocal = true
    -- print("InitPrefab:", inst, ": Start")
    -- authorized health value, caluclated on server, replicated to client
    -- possibly overhead here as it is added to every single prefab, but seems to work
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
    -- this is a packed value+string data about damage replicated to client
    -- inst._hiCombinedDamageString = GLOBAL.net_string(inst.GUID, "_hiCombinedDamageString_replicated", "hiOnCombinedDamageStringDirty")
    if GLOBAL.TheWorld.ismastersim then
        -- print("AddPrefabPostInitAny:", inst, ": setting up server subscriptions")
        inst:ListenForEvent("startfollowing", HiServerOnStartFollowing)
        inst:ListenForEvent("stopfollowing", HiServerOnStopFollowing)
        -- inst:ListenForEvent("attacked", HiServerOnAttacked)
        inst:ListenForEvent("riderchanged", HiServerOnRiderChange)
        inst:ListenForEvent("onputininventory", HiServerOnInInventoryChange)
        inst:ListenForEvent("exitlimbo", HiServerOnInInventoryChange)
        inst:ListenForEvent("ondropped", HiServerOnInInventoryChange)
        inst:ListenForEvent("domesticationdelta", HiServerOnDomesticationChange)
        inst:ListenForEvent("ms_becameghost", HiServerOnChangeGhost)
        inst:ListenForEvent("ms_respawnedfromghost", HiServerOnChangeGhost)
    end
    if not GLOBAL.TheNet:IsDedicated() then
        -- print("AddPrefabPostInitAny:", inst, ": setting up client subscriptions")
        -- introduce this value as the last value stored by client to calculate health diff upon replicated health value update
        inst._hiCurrentHealth = 0
        inst._hiMaxHealth = 0
        inst:ListenForEvent("exitlimbo", HiClientOnExitLimbo)
        inst:ListenForEvent("entitywake", HiClientOnWake)
        inst:ListenForEvent("enterlimbo", HiClientOnEnterLimbo)
        inst:ListenForEvent("entitysleep", HiClientOnSleep)
        inst:ListenForEvent("onremove", HiClientOnRemove)
        inst:ListenForEvent("mouseover", HiClientOnMouseOver)
        inst:ListenForEvent("mouseout", HiClientOnMouseOut)
        -- HiClientOnEntityActive(inst)
        inst:ListenForEvent("hiOnCurrentHealthDirty", HiClientOnHealthDirty)
        inst:ListenForEvent("hiOnMaxHealthDirty", HiClientOnHealthDirty)
        inst:ListenForEvent("hiOnCombatTargetDirty", HiClientOnCombatTargetDirty)
        inst:ListenForEvent("hiOnFollowTargetDirty", HiClientOnFollowTargetDirty)
        -- inst:ListenForEvent("hiOnCombinedDamageStringDirty", HiClientOnCombinedDamageStringDirty)
        inst:ListenForEvent("hiOnCurrentRiderGuidDirty", HiClientOnCurrentRiderGuidDirty)
        inst:ListenForEvent("hiOnIsInInventoryDirty", HiOnIsInInventoryDirty)
        inst:ListenForEvent("hiOnIsBeingDomesticatedDirty", HiOnIsBeingDomesticatedDirty)
        inst:ListenForEvent("hiOnIsGhostDirty", HiOnIsGhostDirty)
    end
end

AddPrefabPostInitAny(function(inst)
    InitPrefab(inst)
end)

AddComponentPostInit("combat", function(_, inst)
    if GLOBAL.TheWorld.ismastersim then
        InitPrefab(inst)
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
