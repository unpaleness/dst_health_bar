-- IDs are part of the client RPC format. Keep them stable on both sides.
local Damage = { colours = {} }

local function Define(id, r, g, b)
    Damage.colours[id] = { r / 255, g / 255, b / 255, 1 }
    return id
end

Damage.PHYSICAL = Define(1, 255, 64, 64)
Damage.ELECTRIC = Define(2, 255, 230, 0)
Damage.FIRE     = Define(3, 255, 120, 0)
Damage.COLD     = Define(4, 112, 205, 255)
Damage.PLANAR   = Define(5, 203, 154, 255)
Damage.LUNAR    = Define(6, 85, 255, 220)
Damage.SHADOW   = Define(7, 168, 85, 247)
Damage.HEAT     = Define(8, 255, 96, 64)
Damage.HUNGER   = Define(9, 212, 160, 80)
Damage.ACID     = Define(10, 176, 255, 48)
Damage.MIASMA   = Define(11, 136, 187, 64)
Damage.WATER    = Define(12, 64, 128, 255)
Damage.WIND     = Define(13, 208, 224, 239)
Damage.SOUL     = Define(14, 255, 117, 181)
Damage.OTHER    = Define(15, 255, 64, 64)
Damage.HEAL     = Define(16, 0, 255, 0)

function Damage.Add(parts, id, amount, blocked, full)
    -- Ignore floating-point noise when subtracting the resolved parts.
    amount = amount > 1e-7 and amount or 0
    blocked = blocked and blocked > 1e-7 and blocked or 0
    if amount > 0 or blocked > 0 then
        -- Even an unblocked hit contributes to the total if a later hit
        -- of the same type is blocked in this tick.
        full = full or (amount + blocked)
        local part = parts[id]
        if part then
            part.amount = part.amount + amount
            part.blocked = part.blocked + blocked
            part.full = part.full + full
        else
            parts[id] = { amount = amount, blocked = blocked, full = full }
        end
    end
end

-- One entry per type: id:loss:blocked[:full]. A lethal hit can have
-- loss + blocked < full because the target ran out of health.
function Damage.Encode(parts)
    local records = {}
    for id = 1, #Damage.colours do
        local part = parts[id]
        if part then
            local record = string.format("%d:%.10g:%.10g", id, part.amount, part.blocked)
            if part.blocked > 0 then
                record = record .. string.format(":%.10g", part.full)
            end
            records[#records + 1] = record
        end
    end
    return table.concat(records, "|")
end

function Damage.Decode(packet)
    local parts = {}
    if type(packet) == "string" then
        for record in packet:gmatch("[^|]+") do
            local id, amount, blocked, suffix = record:match("^(%d+):([^:]+):([^:]+)(.*)$")
            id, amount, blocked = tonumber(id), tonumber(amount), tonumber(blocked)
            local full = suffix and tonumber(suffix:sub(2))
            if Damage.colours[id] and amount and amount >= 0 and amount < math.huge
                and blocked and blocked >= 0 and blocked < math.huge
                and (suffix == "" or (full and full > 0 and full < math.huge)) then
                Damage.Add(parts, id, amount, blocked, full)
            end
        end
    end
    return parts
end

return Damage
