-- Core/RestPlace.lua
-- One place on the screen for three: the posture gauge in a fight, and out of one the trinket box with the Fight log
-- button under it (Architecture/20270101-Phase33.md section 10.1).
--
-- WHO HAS IT. A fight gives the place to the gauge, and its end gives it back, both inside the client's own event, before
-- anything is drawn: the two never show together. A fight that ended behind a loading screen is found as the world comes
-- up. A sample of the gauge's, in the preview or for its RUN, has the place out of a fight too.
--
-- THE PLACE IS THE GAUGE'S. Its size and its two offsets are read from the store, as Core/CraftCost.lua reads the item
-- advice's, so the boxes stand there whatever state the gauge is in.
--
-- Substrate: it knows no feature but by what joins, and what a member raises faults that member alone.

local ADDON_NAME, ns = ...

local RestPlace = {}
ns.RestPlace = RestPlace

local ipairs, tostring, format, concat, remove, sort = ipairs, tostring, string.format, table.concat, table.remove, table.sort

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN

local OWNER = "restPlace"
-- Whose settings say where the place is.
local GAUGE = "postureGauge"
local FAULT_LINE = "giving the gauge's resting place over raised an error, which was skipped; /pa diag shows it"

local COUNTER_NAMES = { "combatUnread", "eventFaults" }
RestPlace.COUNTER_NAMES = COUNTER_NAMES

local state = {
    -- In their order: { featureId, order, changed, frame?, isDue?, live, shown, stands }. Without a frame a member is told
    -- and not stood anywhere.
    members = {},
    fighting = false,
    sampling = false,
    -- What the members were last told.
    told = { resting = false, fighting = false },
    faultNoted = false,
}

local function bump(name)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(OWNER), name)
end

-- Whether the boxes have the place: no fight, and no sample of the gauge's.
function RestPlace.IsResting()
    return not state.fighting and not state.sampling
end

-- Whether there is a fight, in an instance as well.
function RestPlace.IsFighting()
    return state.fighting
end

local function snapshot()
    local members = {}
    for index, member in ipairs(state.members) do
        members[index] = member
    end
    return members
end

-- Asks a member something, or tells it. One that raises faults its own feature, and the others go on.
local function ask(member, question, ...)
    local ok, answer = ns.Isolation.Call(question, ...)
    if not ok then
        ns.Registry.Fault(member.featureId, "raised at the gauge's resting place", answer)
        return nil
    end
    return answer
end

-- Standing the boxes (section 10.1) ------------------------------------------------------------------------------

-- The place: its size, and how far its middle is from the screen's, across and up.
function RestPlace.Where()
    local store = ns.ConfigStore
    return store.Get(GAUGE, "scale"), store.Get(GAUGE, "offsetX"), store.Get(GAUGE, "offsetY")
end

-- Puts a box under the one above it, or at the place itself with its top middle where the gauge's is, in screen units at
-- any size.
-- post: nothing is written when it stands there already
local function stand(member, above)
    local scale, offsetX, offsetY = RestPlace.Where()
    local stands = above and format("%s under %s", tostring(scale), above.featureId)
        or format("%s at %s, %s", tostring(scale), tostring(offsetX), tostring(offsetY))
    if member.stands == stands then
        return
    end
    member.stands = stands
    if above then
        ns.PanelChrome.Place(member.frame, above.frame, "TOP", "BOTTOM",
            { scale = scale, offsetX = 0, offsetY = -ns.WINDOW_GAP * scale })
    else
        ns.PanelChrome.Place(member.frame, _G.UIParent, "TOP", "CENTER",
            { scale = scale, offsetX = offsetX, offsetY = offsetY + ns.GAUGE_HEIGHT / 2 * scale })
    end
end

-- Stands the boxes at the place.
-- post: while the player rests each box that is due shows, in order, the first at the place and each other under the one
--       before. Every other box is hidden, and in a fight or a sample all are. Nothing is written for a box that stands
--       as it should
function RestPlace.Arrange()
    local resting, above = RestPlace.IsResting(), nil
    for _, member in ipairs(snapshot()) do
        if member.frame then
            local due = member.live and resting and ask(member, member.isDue) == true
            if due then
                stand(member, above)
                above = member
            end
            if due ~= member.shown then
                member.shown = due
                if due then
                    member.frame:Show()
                else
                    member.frame:Hide()
                end
            end
        end
    end
end

-- Whether a feature's box shows now.
function RestPlace.Shows(featureId)
    for _, member in ipairs(state.members) do
        if member.featureId == featureId then
            return member.shown == true
        end
    end
    return false
end

-- Who has the place (section 10.1) ---------------------------------------------------------------------------------

-- Tells every member when the rest or the fight has changed since they were told, and stands the boxes again.
-- post: what a member does when told can change it again, such as the gauge that ends its sample: that is told of by the
--       call that changed it, before this one goes on
local function settle()
    local resting, told = RestPlace.IsResting(), state.told
    if resting == told.resting and state.fighting == told.fighting then
        return
    end
    told.resting, told.fighting = resting, state.fighting
    for _, member in ipairs(snapshot()) do
        if member.live then
            ask(member, member.changed, told.resting, told.fighting)
        end
    end
    RestPlace.Arrange()
end

-- By the fight watch's own test, so that the gauge and the boxes cannot disagree about one.
-- post: a fight that does not read stays what it was, counted. At the first member that is no fight
local function readFight()
    local kind, fighting = ClientRead.Call(_G.UnitAffectingCombat, "boolean", "player")
    if kind == PLAIN then
        state.fighting = fighting
    else
        bump("combatUnread")
    end
end

-- The dispatcher faults the feature an event belongs to, and this is none: without this an error would be lost.
local function guarded(handler)
    return function()
        local ok, err = ns.Isolation.Call(handler)
        if not ok then
            bump("eventFaults")
            if not state.faultNoted then
                state.faultNoted = true
                ns.Diagnostics.NoteFault(OWNER, err)
            end
            ns.Log.OnceError("restplace:fault", FAULT_LINE)
        end
    end
end

-- The client says that a fight begins a moment before its own test does, so the two events are believed and not asked.
local SIGNALS = {
    { event = "PLAYER_REGEN_DISABLED", required = true, handler = function()
        state.fighting = true
        settle()
    end },
    { event = "PLAYER_REGEN_ENABLED", required = true, handler = function()
        state.fighting = false
        settle()
    end },
    { event = "PLAYER_ENTERING_WORLD", handler = function()
        readFight()
        settle()
    end },
}

-- Gives the place to a sample of the gauge's, or back.
function RestPlace.SetSample(showing)
    state.sampling = showing == true
    settle()
end

-- Joining (section 10.1) -----------------------------------------------------------------------------------------------

-- Shares the place with a feature from now on.
--
-- member.featureId                   whose it is
-- member.changed(resting, fighting)  the rest or a fight has begun or ended; may call Arrange
-- member.order, .frame, .isDue       a box's: its turn from the top, its frame, and whether it has anything to show
--
-- pre:  the feature is being enabled and its frame is made
-- post: true; or nil and a reason when the client will not say when a fight begins or ends, with nothing subscribed. The
--       first member brings the events and reads whether there is a fight. While the player rests a box is told at once
-- raises: what the box raises when it is told. That is a part of its feature's enable, which has to fail by it: faulted
--         here, the feature would be off and its enable would go on to say that it is on
function RestPlace.Join(member)
    if #state.members == 0 then
        for _, signal in ipairs(SIGNALS) do
            if not ns.Dispatch.Subscribe(OWNER, signal.event, guarded(signal.handler)) and signal.required then
                ns.Dispatch.UnsubscribeAll(OWNER)
                return nil, "this client does not say when a fight begins or ends"
            end
        end
        state.fighting = false
        readFight()
        state.told.resting, state.told.fighting = RestPlace.IsResting(), state.fighting
    end
    member.live, member.shown, member.stands = true, false, nil
    state.members[#state.members + 1] = member
    sort(state.members, function(first, second)
        return (first.order or 0) < (second.order or 0)
    end)
    if member.frame and RestPlace.IsResting() then
        member.changed(true, false)
    end
    RestPlace.Arrange()
    return true
end

-- post: the feature's box is hidden and it is told nothing more, in the middle of a round as well. The others close up.
--       With the last one the events go
function RestPlace.Leave(featureId)
    for index = #state.members, 1, -1 do
        local member = state.members[index]
        if member.featureId == featureId then
            member.live, member.shown = false, false
            remove(state.members, index)
            if member.frame then
                member.frame:Hide()
            end
            if #state.members == 0 then
                ns.Dispatch.UnsubscribeAll(OWNER)
                state.fighting, state.sampling = false, false
            else
                RestPlace.Arrange()
            end
        end
    end
end

function RestPlace.CounterLine()
    local values, parts = ns.Diagnostics.CountersFor(OWNER), {}
    for index, name in ipairs(COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end

function RestPlace.Inspect()
    return {
        members = state.members,
        fighting = state.fighting,
        sampling = state.sampling,
        counters = ns.Diagnostics.CountersFor(OWNER),
    }
end
