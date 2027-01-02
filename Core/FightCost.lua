-- Core/FightCost.lua
-- What a fight costs of what the player can take, told by the player's own fights (Architecture/20270101-Patch09.md
-- section 3). For the fight log.
--
-- TWO NUMBERS DO MOST OF IT: what a point of the gauge's costs a second, of a full health, and how long a point takes to
-- kill. The log's fights teach both, and until there are enough of them two numbers of the user's fights of 2027-01-01
-- stand in (Core/Constants.lua; PROJECT.md S30).
--
-- THE MIDDLE ONE, NEVER THE MEAN: one fight out of fifty that cost five times as much would move a mean by a tenth.
--
-- LOW-LEVEL MOBS TEACH NOTHING. What one far under the player's level costs is not what its points say: for elites some
-- forty levels under it, three times that. So a fight with one in it is left out of all that is learned here
-- (20270102-Patch10.md section 3).
--
-- A MOB'S PLAIN POINTS. Neither casting nor being nearly dead is in them, so what the log says beside them is what casting
-- adds (D3).
--
-- Pure: it reads no client value, keeps nothing, and is told everything.

local ADDON_NAME, ns = ...

local FightCost = {}
ns.FightCost = FightCost

local ipairs, pairs, floor, min, max, sort, huge = ipairs, pairs, math.floor, math.min, math.max, table.sort, math.huge

-- What the log says of a kind of mob, beside its rank.
local TOUGHNESS = { ORDINARY = "Ordinary", TOUGHER = "Tougher", KILLER = "Killer" }
FightCost.TOUGHNESS = TOUGHNESS
-- In place of a share, for a fight that no number is enough for.
local TOO_MUCH = "TooMuch"
FightCost.TOO_MUCH = TOO_MUCH

-- How far an expected cost may be from the real one, either way, to count as near.
local NEAR = 1.5
-- Products of fractions come out a hair beside what they are, and so does a mob whose work is done.
local HAIR = 1e-9

local function isAbove0(number)
    return number ~= nil and number > 0
end

-- The middle one of these numbers, or half way between the middle two; nil without one. Sorts them.
local function middleOf(numbers)
    local count = #numbers
    if count == 0 then
        return nil
    end
    sort(numbers)
    local half = floor(count / 2)
    return count % 2 == 1 and numbers[half + 1] or (numbers[half] + numbers[half + 1]) / 2
end

-- What a fight says (section 3.2) -----------------------------------------------------------------------------------

-- How many of the mobs that a fight lists are low-level. One without points is beyond every score, and none of them.
local function lowLevelMobs(fight)
    local count = 0
    for _, mob in ipairs(fight.mobs or {}) do
        count = count + (mob.points and mob.points < ns.LOW_LEVEL_POINTS and 1 or 0)
    end
    return count
end

-- Whether a fight was against low-level mobs alone, by those it lists. One in which the player died never was, and none with
-- a mob beyond every score, which may be among those that are only counted.
function FightCost.IsLowLevelFight(fight)
    return fight.mobs ~= nil and not fight.died and not fight.beyond and lowLevelMobs(fight) == #fight.mobs
end

-- Whether a fight teaches: it has its mobs and none of them is low-level, it was fought alone and won, and nothing in it
-- was beyond every score. What is divided by has to be known, and above 0.
local function teaches(fight)
    return fight.mobs ~= nil and lowLevelMobs(fight) == 0 and not fight.shared and fight.won == true and not fight.beyond
        and isAbove0(fight.health) and isAbove0(fight.taken) and isAbove0(fight.pointSeconds)
end

-- What a point cost in a fight that teaches, of a full health a second.
local function rateOf(fight)
    return fight.taken / fight.health / fight.pointSeconds
end

-- The one mob that was ever on the player in a fight, or nil when there were more, or nobody kept them.
local function onlyMob(fight)
    return fight.mobs ~= nil and #fight.mobs == 1 and not fight.more and fight.mobs[1] or nil
end

-- The seconds a point took to kill, by a fight that teaches and had one mob; nil for any other.
local function killSecondsOf(fight)
    local mob = onlyMob(fight)
    return mob and isAbove0(mob.points) and isAbove0(mob.stayed) and mob.stayed / mob.points or nil
end

-- What some full healths are of what the player can take with everything ready: a full health holds that much of the
-- limit (Core/FightScore.lua).
function FightCost.ShareOf(healths)
    return healths * ns.LIMIT_SHARES.health
end

-- What a fight cost of what the player can take, or nil when the log does not have it.
function FightCost.CostOf(fight)
    return fight.taken and isAbove0(fight.health) and FightCost.ShareOf(fight.taken / fight.health) or nil
end

-- What the log says of the player now: { damageRate, killSeconds, damageFights, killFights }.
-- pre:  fights are the log's, newest first
-- post: the middle ones of the newest TEACHING_FIGHTS that teach, and the numbers to start from while there are fewer than
--       TEACHING_LEAST of a sort. The last two say how many there were
function FightCost.Teach(fights)
    local rates, seconds = {}, {}
    for _, fight in ipairs(fights) do
        if #rates >= ns.TEACHING_FIGHTS then
            break
        elseif teaches(fight) then
            rates[#rates + 1] = rateOf(fight)
            seconds[#seconds + 1] = killSecondsOf(fight)
        end
    end
    return {
        damageRate = #rates >= ns.TEACHING_LEAST and middleOf(rates) or ns.POINT_DAMAGE,
        killSeconds = #seconds >= ns.TEACHING_LEAST and middleOf(seconds) or ns.POINT_SECONDS,
        damageFights = #rates,
        killFights = #seconds,
    }
end

-- A kind of mob (section 3.3) ------------------------------------------------------------------------------------------

-- What the log says of one kind beside its rank, and how many times as hard it hits, and as long it lasts, as that says.
-- pre:  fights are newest first; kind may be nil
-- post: by the fights alone in which one mob of this kind was all that was ever on the player. KILLER when the newest of
--       them that was won, or ended in the player's death, ended in it. TOUGHER when, over those that teach, the mean of
--       their damage times the mean of their time is KIND_TOUGH_FROM or more; and else ORDINARY, with 1 and 1
function FightCost.ToughnessOf(kind, fights, teaching)
    local hits, lasts, count, decided = 0, 0, 0, false
    for _, fight in ipairs(kind and fights or {}) do
        local mob = not fight.shared and onlyMob(fight)
        if mob and mob.kind == kind then
            if fight.died and not decided then
                return TOUGHNESS.KILLER, 1, 1
            end
            decided = decided or fight.won or fight.died
            local seconds = teaches(fight) and killSecondsOf(fight)
            if seconds then
                hits = hits + rateOf(fight) / teaching.damageRate
                lasts = lasts + seconds / teaching.killSeconds
                count = count + 1
            end
        end
    end
    if count == 0 or hits / count * (lasts / count) < ns.KIND_TOUGH_FROM - HAIR then
        return TOUGHNESS.ORDINARY, 1, 1
    end
    return TOUGHNESS.TOUGHER, hits / count, lasts / count
end

-- The kinds that the log marks, for /pa fights learned.
-- post: { tougher, killers }: of the first each { kind, times }, the toughest first; the second a list of kinds
function FightCost.MarkedKinds(fights, teaching)
    local seen, tougher, killers = {}, {}, {}
    for _, fight in ipairs(fights) do
        local mob = onlyMob(fight)
        local kind = mob and mob.kind
        if kind and not seen[kind] then
            seen[kind] = true
            local toughness, hits, lasts = FightCost.ToughnessOf(kind, fights, teaching)
            if toughness == TOUGHNESS.TOUGHER then
                tougher[#tougher + 1] = { kind = kind, times = hits * lasts }
            elseif toughness == TOUGHNESS.KILLER then
                killers[#killers + 1] = kind
            end
        end
    end
    sort(tougher, function(first, second)
        if first.times ~= second.times then
            return first.times > second.times
        end
        return first.kind < second.kind
    end)
    sort(killers)
    return { tougher = tougher, killers = killers }
end

-- What a fight is expected to cost (section 3.4) ---------------------------------------------------------------------------

-- The mobs as work to be done, in the order the player takes them: as they came, and of those that came together the one
-- with the fewest points first. Nil when one is beyond every score, or of a kind that killed the player.
local function workOf(mobs, teaching, toughnessOf)
    local queue = {}
    for index, mob in ipairs(mobs) do
        local toughness, hits, lasts = toughnessOf(mob.kind)
        if not mob.points or toughness == TOUGHNESS.KILLER then
            return nil
        end
        queue[index] = {
            came = mob.came, points = mob.points, place = index,
            costs = mob.points * hits * teaching.damageRate,
            left = mob.points * lasts * teaching.killSeconds,
        }
    end
    sort(queue, function(first, second)
        if first.came ~= second.came then
            return first.came < second.came
        elseif first.points ~= second.points then
            return first.points < second.points
        end
        return first.place < second.place
    end)
    return queue
end

-- What these mobs cost the player: a share of what the player can take, which can be above 1, or TOO_MUCH.
-- pre:  every mob that was on the player, as the log keeps one; toughnessOf(kind) answers as ToughnessOf does
-- post: the player works on the first of those alive, and each other one alive gets BESIDE_SHARE of that work meanwhile.
--       Each costs its points, times what its kind says, for as long as it lives. None cost 0
function FightCost.Expected(mobs, teaching, toughnessOf)
    local queue = workOf(mobs, teaching, toughnessOf)
    if not queue then
        return TOO_MUCH
    end
    local now, healths, alive, coming = 0, 0, {}, 1
    while #alive > 0 or queue[coming] do
        if #alive == 0 then
            now = max(now, queue[coming].came)
        end
        while queue[coming] and queue[coming].came <= now do
            alive[#alive + 1] = queue[coming]
            coming = coming + 1
        end
        -- Until the next one dies, or comes.
        local span, costs = huge, 0
        for place, mob in ipairs(alive) do
            span = min(span, place == 1 and mob.left or mob.left / ns.BESIDE_SHARE)
            costs = costs + mob.costs
        end
        local arrives = queue[coming] and queue[coming].came
        local comesFirst = arrives ~= nil and arrives - now <= span
        span = comesFirst and arrives - now or span
        healths = healths + costs * span
        now = comesFirst and arrives or now + span
        local living = {}
        for place, mob in ipairs(alive) do
            mob.left = mob.left - (place == 1 and span or span * ns.BESIDE_SHARE)
            if mob.left > HAIR then
                living[#living + 1] = mob
            end
        end
        alive = living
    end
    return FightCost.ShareOf(healths)
end

-- What /pa fights learned asks (section 3.5) ----------------------------------------------------------------------------------

-- How mobs that cast compare with others: { ratio?, casters, others }.
-- post: over the fights that teach with one mob, by what they cost over points squared, since a mob with twice the points
--       hits twice as hard and takes twice as long. The ratio is the middle one of the casters over that of the others, and
--       is nil with fewer than CASTERS_LEAST of the first or TEACHING_LEAST of the second
function FightCost.CasterCost(fights)
    local casters, others = {}, {}
    for _, fight in ipairs(fights) do
        local mob = teaches(fight) and onlyMob(fight)
        if mob and isAbove0(mob.points) then
            local group = mob.caster and casters or others
            group[#group + 1] = fight.taken / fight.health / mob.points ^ 2
        end
    end
    local enough = #casters >= ns.CASTERS_LEAST and #others >= ns.TEACHING_LEAST
    return { ratio = enough and middleOf(casters) / middleOf(others) or nil, casters = #casters, others = #others }
end

-- How near the expected costs came: { fights, near, ratio? }.
-- pre:  fights are newest first
-- post: over the newest TEACHING_FIGHTS that teach and had a cost expected: how many they are, how many were expected
--       within a half of what they cost, either way, and the middle one of expected over real, nil without a fight
function FightCost.Hindsight(fights)
    local ratios, near = {}, 0
    for _, fight in ipairs(fights) do
        if #ratios >= ns.TEACHING_FIGHTS then
            break
        elseif fight.expected and teaches(fight) then
            local ratio = fight.expected / FightCost.CostOf(fight)
            ratios[#ratios + 1] = ratio
            near = near + (ratio <= NEAR and ratio >= 1 / NEAR and 1 or 0)
        end
    end
    return { fights = #ratios, near = near, ratio = middleOf(ratios) }
end

-- How many fights are left out of all that for a low-level mob.
function FightCost.LeftOut(fights)
    local count = 0
    for _, fight in ipairs(fights) do
        count = count + (lowLevelMobs(fight) > 0 and 1 or 0)
    end
    return count
end
