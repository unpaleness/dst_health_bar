local Damage = require "hi_damage"
local Server = {}
local FIRE_CONTEXT = { fire = true }

local stimuliTypes = {
    electric = Damage.ELECTRIC, darkness = Damage.SHADOW,
    wind = Damage.WIND, soul = Damage.SOUL,
    fire = Damage.FIRE, cold = Damage.COLD, frost = Damage.COLD,
}

local causes = {
    lightning = Damage.ELECTRIC, fire = Damage.FIRE, cold = Damage.COLD,
    hot = Damage.HEAT, hunger = Damage.HUNGER, acidrain = Damage.ACID,
    water = Damage.WATER, drowning = Damage.WATER, miasma = Damage.MIASMA,
    alterguardian_phase4_lunarrift = Damage.LUNAR, DARKNESS = Damage.SHADOW,
}

-- Some vanilla weapons have a bonus against the opposite alignment but no
-- alignment tag. Don't infer a weapon's alignment from the victim's tags.
local sourceTypes = {
    sword_lunarplant = Damage.LUNAR, staff_lunarplant = Damage.LUNAR,
    bomb_lunarplant = Damage.LUNAR, wagboss_beam_fx = Damage.LUNAR,
    willow_shadow_flame = Damage.SHADOW,
}

local function Alignment(source)
    if source then
        if sourceTypes[source.prefab] then
            return sourceTypes[source.prefab]
        elseif source:HasTag("lunar_aligned") then
            return Damage.LUNAR
        elseif source:HasTag("shadow_aligned") or source:HasTag("shadow_item") then
            return Damage.SHADOW
        end
    end
end

local function RegularType(weapon, stimuli)
    if stimuliTypes[stimuli] then
        return stimuliTypes[stimuli]
    elseif weapon and weapon.prefab == "willow_shadow_flame" then
        return Damage.FIRE
    elseif weapon and weapon.components.weapon and weapon.components.weapon.stimuli == "electric" then
        return Damage.ELECTRIC
    end
    return Damage.PHYSICAL
end

local function DirectType(inst, data, delta)
    if delta > 0 then
        return Damage.HEAL
    elseif inst._hiDamageContext and inst._hiDamageContext.fire then
        return Damage.FIRE
    elseif data.afflicter and data.afflicter.prefab == "wagboss_beam_fx" then
        return Damage.LUNAR
    end
    return causes[data.cause] or stimuliTypes[data.cause] or Damage.OTHER
end

local function FlushBatch(inst, batch, send)
    -- A hit from the next tick may already have started another batch.
    if inst._hiDamageBatch == batch then
        inst._hiDamageBatch = nil
    end
    if inst:IsValid() then
        send(inst, batch.parts)
    end
end

local function QueueDamage(inst, parts, send)
    if not next(parts) or not inst:IsValid() then
        return
    end
    local tick = GetTick()
    local batch = inst._hiDamageBatch
    if not batch or batch.tick ~= tick then
        batch = { tick = tick, parts = parts }
        inst._hiDamageBatch = batch
        inst:DoTaskInTime(0, FlushBatch, batch, send)
    else
        for id, part in pairs(parts) do
            Damage.Add(batch.parts, id, part.amount, part.blocked, part.full)
        end
    end
end

local function FlushPending(inst, send)
    local pending = inst._hiPendingDamage
    if pending then
        inst._hiPendingDamage = nil
        local parts = {}
        for id, amount in pairs(pending) do
            Damage.Add(parts, id, amount)
        end
        QueueDamage(inst, parts, send)
    end
end

-- Health fires healthdelta synchronously, before combat emits attacked or
-- blocked. Only consume the matching delta, leaving other effects independent.
function Server.OnHealthDelta(inst, data, send)
    local health = inst.components.health
    if not health or not data or not data.oldpercent or not data.newpercent
        or data.cause == "file_load" then
        return
    end

    local delta = (data.newpercent - data.oldpercent) * health.maxhealth
    local attack = inst._hiDamageContext
    if attack and not attack.fire and not attack.finished and attack.loss == nil
        and data.afflicter == attack.afflicter and not data.overtime
        and data.amount and data.amount <= 0 and delta <= 0 then
        attack.loss = -delta
        attack.resolved = -data.amount
        return
    end

    -- SetPercent, loading and HUD refreshes use DoDelta(0).
    if delta == 0 or data.amount == 0 then
        return
    end
    local id = DirectType(inst, data, delta)
    local amount = math.abs(delta)
    -- An effect can finish a target after a blocked hit of the same type.
    -- healthdelta.amount still includes the excess over the remaining HP.
    local excess = delta < 0 and data.amount and math.max(0, -data.amount - amount) or 0
    local pending = inst._hiPendingDamage
    if pending and pending[id] then
        amount = amount + pending[id]
        pending[id] = nil
        if not next(pending) then
            inst._hiPendingDamage = nil
        end
    end
    local flush = health:IsDead() or health.currenthealth >= health:GetMaxWithPenalty()
    if amount < 1 - 1e-7 and not flush then
        pending = pending or {}
        pending[id] = amount
        inst._hiPendingDamage = pending
    else
        local parts = {}
        Damage.Add(parts, id, amount, 0, amount + excess)
        QueueDamage(inst, parts, send)
    end
    if flush and inst._hiPendingDamage then
        FlushPending(inst, send)
    end
end

local function ResolveAttack(inst, data, blocked)
    local attack = inst._hiDamageContext
    if not attack or attack.fire or attack.finished or not data
        or attack.attacker ~= data.attacker or attack.weapon ~= data.weapon then
        return
    end
    attack.finished = true
    if data.redirected then
        -- Redirects to a mount resolve in its own combat component. Parry
        -- redirects to an equipped weapon without applying a health delta.
        if data.redirected.components.combat or not data.redirected.components.parryweapon then
            return
        end
        blocked = true
    end
    if attack.loss == nil and not blocked then
        -- A health redirect (e.g. Wanda's aging) may apply the loss later.
        return
    end

    -- data.damage includes special damage. The target's resistance multiplies
    -- the special portion in combat without changing the values in spdamage.
    local special = data.spdamage
    local specialTotal = 0
    if special then
        for _, value in pairs(special) do
            specialTotal = specialTotal + value * attack.resist
        end
    end
    -- Keep the shares normalized if a modifier changed during the attack.
    local total = math.max(data.damage or 0, specialTotal)
    local parts = {}
    local function AddPart(id, incoming, remaining)
        local share = total > 0 and remaining / total or 0
        -- Health modifiers affect the combined damage. Overkill reduces the
        -- displayed loss only, never increasing the amount shown as blocked.
        local dealt = (attack.loss or 0) * share
        local prevented = incoming - (attack.resolved or 0) * share
        Damage.Add(parts, id, dealt, prevented, incoming)
    end
    AddPart(attack.regularType, attack.damage, math.max(0, total - specialTotal))
    if attack.special then
        for key, incoming in pairs(attack.special) do
            local remaining = special and special[key] or 0
            local id = key == "planar" and attack.planarType or stimuliTypes[key] or Damage.OTHER
            AddPart(id, incoming, remaining * attack.resist)
        end
    end
    attack.parts = parts
end

local function OnAttacked(inst, data)
    ResolveAttack(inst, data, false)
end

local function OnBlocked(inst, data)
    ResolveAttack(inst, data, true)
end

-- The previous context is the parent frame for nested hits on the same target.
local function PopContext(inst, previous, ...)
    inst._hiDamageContext = previous
    return ...
end

function Server.AttachHealth(health)
    local doFireDamage = health.DoFireDamage
    health.DoFireDamage = function(self, ...)
        local inst = self.inst
        local previous = inst._hiDamageContext
        inst._hiDamageContext = FIRE_CONTEXT
        return PopContext(inst, previous, doFireDamage(self, ...))
    end
end

local function FinishAttack(inst, previous, send, ...)
    local attack = inst._hiDamageContext
    inst._hiDamageContext = previous
    if inst:IsValid() then
        if attack.parts then
            QueueDamage(inst, attack.parts, send)
        elseif attack.loss and attack.loss > 0 then
            -- Compatibility with combat overrides that omit the final event.
            local parts = {}
            Damage.Add(parts, attack.regularType, attack.loss, 0, attack.damage)
            QueueDamage(inst, parts, send)
        end
        if inst._hiPendingDamage and inst.components.health and inst.components.health:IsDead() then
            FlushPending(inst, send)
        end
    end
    return ...
end

function Server.AttachCombat(combat, send)
    local inst = combat.inst
    if not inst._hiListeningForAttacks then
        inst._hiListeningForAttacks = true
        inst:ListenForEvent("attacked", OnAttacked)
        inst:ListenForEvent("blocked", OnBlocked)
    end

    local getAttacked = combat.GetAttacked_Internal
    combat.GetAttacked_Internal = function(self, attacker, damage, weapon, stimuli, spdamage, ...)
        local health = inst.components.health
        if not health or health:IsDead() or damage == nil then
            return getAttacked(self, attacker, damage, weapon, stimuli, spdamage, ...)
        end

        local previous = inst._hiDamageContext
        local attack = {
            attacker = attacker, weapon = weapon, damage = damage,
            afflicter = attacker == inst and weapon or attacker,
            regularType = RegularType(weapon, stimuli),
            resist = 1,
        }
        if spdamage then
            -- Inventory, saddle and innate special defense modify this table in place.
            attack.special = {}
            for key, value in pairs(spdamage) do
                attack.special[key] = value
            end
            attack.planarType = Alignment(weapon) or Alignment(attacker) or Damage.PLANAR
            local resist = inst.components.damagetyperesist
            if resist then
                attack.resist = resist:GetResist(attacker, weapon)
            end
        end

        inst._hiDamageContext = attack
        return FinishAttack(inst, previous, send,
            getAttacked(self, attacker, damage, weapon, stimuli, spdamage, ...))
    end
end

return Server
