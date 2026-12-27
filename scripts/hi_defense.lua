-- Server-side properties of the target. Never simulate a hit: doing so can
-- consume armour, trigger a dodge or spawn effects.
local Defense = {}

-- Tags describe the attacker or weapon. Keep the network order independent
-- of the order in which equipment and modifiers were added.
local DAMAGE_TAGS = {
    { "lunar_aligned", "lunar" },
    { "shadow_aligned", "shadow" },
    { "shadowcreature", "nightmare" },
    { "explosive", "explosive" },
    { "projectile", "projectile" },
    { "rangedweapon", "ranged" },
    { "deflectable", "deflect" },
    { "bee", "bee" },
    { "quakedebris", "debris" },
    { "lunarhaildebris", "hail" },
}

local function AddMultiplier(parts, icon, mult)
    if mult == 1 then
        return
    end
    -- Some targets use very large multipliers for their weak spots.
    if mult >= 100 then
        table.insert(parts, icon .. ":x" .. math.floor(mult + 0.5))
        return
    end
    local percent = math.floor(math.abs(mult - 1) * 100 + 0.5)
    if percent > 0 then
        table.insert(parts, icon .. (mult < 1 and ":-" or ":+") .. percent .. "%")
    end
end

local function CollectDefense(components, multipliers, equipped)
    local resist = components.damagetyperesist
    -- An equipped resistance can stop an attack outright. Do not invoke
    -- custom ShouldResistDamage callbacks or assume their result.
    local block = equipped and components.resistance
    if block and block.shouldresistfn then
        block = nil
    end
    if resist or block then
        for _, entry in ipairs(DAMAGE_TAGS) do
            local tag = entry[1]
            if block and block:HasResistanceToTag(tag) then
                multipliers[tag] = 0
            elseif resist then
                local mult = resist:GetResistForTag(tag)
                multipliers[tag] = (multipliers[tag] or 1) * mult
            end
        end
    end
    local planar = components.planardefense
    return planar and math.max(0, planar:GetDefense()) or 0
end

local function AddArmor(parts, icon, armor, saddleArmor)
    -- The saddle acts on the damage left over after worn armour.
    local total = 1 - (1 - armor) * (1 - saddleArmor)
    if total > 0 then
        table.insert(parts, icon .. ":" .. math.floor(total * 100 + 0.5) .. "%")
    end
end

local function AddCombatDefense(parts, c)
    local multipliers = {}
    local planar = CollectDefense(c, multipliers)
    local armor, saddleArmor = 0, 0
    local taggedArmor
    if c.inventory and not c.inventory.ignorecombat then
        for _, item in pairs(c.inventory.equipslots) do
            local equipment = item.components
            local piece = equipment.armor
            if piece and piece.tags then
                -- A beekeeper hat, for example, only competes for the
                -- highest armour rating against attackers with the bee tag.
                taggedArmor = taggedArmor or {}
                for _, tag in ipairs(piece.tags) do
                    taggedArmor[tag] = math.max(taggedArmor[tag] or 0, piece.absorb_percent or 0)
                end
            elseif piece then
                armor = math.max(armor, piece:GetAbsorption() or 0)
            end
            planar = planar + CollectDefense(equipment, multipliers, true)
        end
    end

    local saddle = c.rideable and c.rideable.saddle
    if saddle and saddle.components.saddler then
        saddleArmor = saddle.components.saddler:GetAbsorption()
        planar = planar + CollectDefense(saddle.components, multipliers)
    end

    AddArmor(parts, "armor", armor, saddleArmor)
    if planar > 0 then
        table.insert(parts, "planar:" .. planar)
    end
    if c.planarentity then
        -- Its reduction is nonlinear and depends on the size of the hit.
        table.insert(parts, "barrier:")
    end
    AddMultiplier(parts, "normal", c.combat.externaldamagetakenmultipliers:Get())
    if c.explosiveresist then
        multipliers.explosive = (multipliers.explosive or 1) * (1 - c.explosiveresist:GetResistance())
    end
    if taggedArmor or next(multipliers) then
        for _, entry in ipairs(DAMAGE_TAGS) do
            local tag, icon = entry[1], entry[2]
            if taggedArmor and (taggedArmor[tag] or 0) > armor then
                AddArmor(parts, icon, taggedArmor[tag], saddleArmor)
            end
            AddMultiplier(parts, icon, multipliers[tag] or 1)
        end
    end
end

function Defense.GetSnapshot(inst)
    local c = inst.components
    local health = c.health
    if not health or health:IsDead() then
        return ""
    end

    local parts = {}
    if health:IsInvincible() then
        table.insert(parts, "invincible:")
    end
    if c.combat then
        AddCombatDefense(parts, c)
        if IsEntityElectricImmune(inst) then
            -- Insulation cancels the electrical multiplier, not the hit.
            table.insert(parts, "electric:")
        end
    end

    -- Health applies its own modifiers after regular and planar damage.
    local external = math.max(0, 1 - health.externalabsorbmodifiers:Get())
    local general = math.clamp(1 - health.absorb, 0, 1) * external
    AddMultiplier(parts, "absorb", general)
    if health.playerabsorb ~= 0 then
        local player = math.clamp(1 - health.absorb - health.playerabsorb, 0, 1) * external
        if player ~= general then
            AddMultiplier(parts, "player", player)
        end
    end
    local reduction = health.externalreductionmodifiers:Get()
    if reduction ~= 0 then
        table.insert(parts, "flat:" .. (reduction < 0 and "+" or "") .. -reduction)
    end
    AddMultiplier(parts, "fire", health:GetFireDamageScale())
    return table.concat(parts, " ")
end

local HEALTH_TAGS = { "_health" }
local EXCLUDE_TAGS = { "INLIMBO" }

local function Refresh(inst, seen)
    if inst and inst._hiDefensesReplicated and not seen[inst] then
        seen[inst] = true
        local value = Defense.GetSnapshot(inst)
        if value ~= inst._hiDefensesReplicated:value() then
            inst._hiDefensesReplicated:set(value)
        end
    end
end

-- Some buffs and resistances change without events. Share one timer across
-- the shard and only inspect targets within replication range of a player.
function Defense.RefreshNearby()
    local seen = {}
    for _, player in ipairs(AllPlayers) do
        local x, y, z = player.Transform:GetWorldPosition()
        for _, inst in ipairs(TheSim:FindEntities(x, y, z, ENTITY_POPOUT_RADIUS, HEALTH_TAGS, EXCLUDE_TAGS)) do
            Refresh(inst, seen)
            -- Ridden mounts are in limbo and share the rider's position.
            if inst.components.rider then
                Refresh(inst.components.rider:GetMount(), seen)
            end
        end
    end
end

return Defense
