-- Core/FightScore.lua
-- How much of what the player can take a fight asks for: a mob's points, the limit, the bars between them, and whether to
-- leave (Architecture/20270101-Phase33.md section 4).
--
-- ONE NUMBER BEHIND THE GAUGE. A point is a melee elite of the player's level. The player beats five of those at once
-- with everything ready, by the user's word, so five is the limit (Architecture/PROJECT.md, S31), and what is spent takes
-- its share of it away. The weights and the shares are choices, in Core/Constants.lua (S30).
--
-- Pure: it reads no client value, keeps nothing and knows no feature. What could not be read counts as the common case,
-- so nothing unread ever says to leave. Core/FightWatch.lua asks it for the gauge, and the fight log for the points of a
-- mob by its rank and level alone (20270101-Patch09.md section 3.1).

local ADDON_NAME, ns = ...

local FightScore = {}
ns.FightScore = FightScore

local ipairs, floor, min = ipairs, math.floor, math.min

-- Whether the player's mana will do, as Core/PaladinKit.lua answers it.
FightScore.MANA = { ENOUGH = "Enough", LOW = "Low", UNREAD = "Unread" }
-- What the limit counts on beside health and mana, and how each stands. WAITING is a shield's under Forbearance; ABSENT,
-- one the player does not have.
FightScore.TOOL = { LAY_ON_HANDS = "LayOnHands", SHIELD = "Shield", POTION = "Potion", STUN = "Stun" }
FightScore.TOOL_STATE = { READY = "Ready", WAITING = "Waiting", SPENT = "Spent", ABSENT = "Absent", UNREAD = "Unread" }
-- A mob no number is enough for.
FightScore.BEYOND = "Beyond"

local MANA, TOOL, TOOL_STATE, BEYOND = FightScore.MANA, FightScore.TOOL, FightScore.TOOL_STATE, FightScore.BEYOND

-- The order /pa gauge names them in.
local TOOLS = { TOOL.LAY_ON_HANDS, TOOL.SHIELD, TOOL.POTION, TOOL.STUN }
FightScore.TOOLS = TOOLS

local WORLD_BOSS = "worldboss"
-- Shares and levels are sums and products of fractions, so a score that is the limit may come out a hair beside it.
local HAIR = 1e-9

-- One mob's points by its rank and its level alone, always above 0.
-- pre:  strength is { rank?, level?, ... }: rank the client's word, level as the client gave it, each nil while it has not
--       read. playerLevel as it reads now, or nil
-- post: BEYOND for a level that the client hides, which is not above 0 (premise LEVEL-HIDDEN-NOT-POSITIVE), and for a
--       world boss. Otherwise the rank's points, more for each level above the player's and less for each below
function FightScore.PlainPoints(strength, playerLevel)
    local rank, level = strength.rank, strength.level
    if rank == WORLD_BOSS or (level and level <= 0) then
        return BEYOND
    end
    local points = ns.SCORE_RANKS[rank] or ns.SCORE_RANKS.normal
    if level and playerLevel then
        local above = level - playerLevel
        points = points * (above > 0 and ns.SCORE_ABOVE or ns.SCORE_BELOW) ^ (above > 0 and above or -above)
    end
    return points
end

-- One mob's points, as the gauge counts them.
-- pre:  strength as above, with { caster?, finishable }
-- post: BEYOND as above. Otherwise its plain points, more for a caster, and a quarter for one that Hammer of Wrath can
--       finish
function FightScore.WeightOf(strength, playerLevel)
    local points = FightScore.PlainPoints(strength, playerLevel)
    if points == BEYOND then
        return BEYOND
    end
    if strength.caster then
        points = points * ns.SCORE_CASTER
    end
    if strength.finishable then
        points = points * ns.SCORE_FINISHABLE
    end
    return points
end

-- What the player can take now.
-- pre:  readiness is { mana, tools }, by MANA, TOOL and TOOL_STATE
-- post: fullLimit times the shares that hold: health always, since how full it is cannot be read; mana, or the little of
--       it that low mana leaves; each tool that is ready, or that did not read; and half a shield's while it waits. Above
--       0 whatever is spent
function FightScore.LimitOf(readiness, fullLimit)
    local shares = ns.LIMIT_SHARES
    local held = shares.health + (readiness.mana == MANA.LOW and shares.lowMana or shares.mana)
    for _, tool in ipairs(TOOLS) do
        local standing = readiness.tools[tool]
        if standing == TOOL_STATE.READY or standing == TOOL_STATE.UNREAD then
            held = held + shares[tool]
        elseif standing == TOOL_STATE.WAITING then
            held = held + shares[tool] * ns.SHIELD_WAITING
        end
    end
    return fullLimit * held
end

-- How many of DEF's bars the fight asks for: the score over the limit in sevenths, so that six is the last warning.
function FightScore.BarsFor(score, limit)
    return min(ns.DEFENCE_BARS, floor(score / limit * (ns.DEFENCE_BARS + 1) + HAIR))
end

-- Whether the gauge says RUN, as the time since when it does, or nil.
-- pre:  since is what this answered at the last look of the fight, or nil
-- post: from nil it comes at once, when a mob is beyond every score or the score is above the limit, and stays as it is
--       while that holds. It goes only BAILOUT_SHORTEST_SECONDS after it came, and with the score under
--       BAILOUT_OVER_BELOW of the limit: without both it would flicker at the line
function FightScore.NextBailout(since, beyond, score, limit, now)
    local over = score / limit
    if beyond or over > 1 + HAIR then
        return since or now
    end
    if since and (now - since < ns.BAILOUT_SHORTEST_SECONDS or over > ns.BAILOUT_OVER_BELOW - HAIR) then
        return since
    end
    return nil
end
