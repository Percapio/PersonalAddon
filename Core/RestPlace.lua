-- Core/RestPlace.lua
-- Where the combat windows stand: the posture gauge in a fight, and out of one the trinket box with the Fight log button
-- under it. At one place of theirs (Architecture/20270101-Phase33.md section 10.1), or as one group on the threat panel,
-- the damage breakdown or the flight countdown (20270101-Patch09.md section 7).
--
-- WHO HAS IT. A fight gives the place to the gauge, and its end gives it back, both inside the client's own event, before
-- anything is drawn: the two never show together. A fight that ended behind a loading screen is found as the world comes
-- up. A sample of the gauge's, in the preview or for its RUN, has the place out of a fight too.
--
-- THE PLACE IS THE GAUGE'S. Its size, its two offsets and the switch for the group are read from the store, as
-- Core/CraftCost.lua reads the item advice's, so the boxes stand there whatever state the gauge is in.
--
-- AS ONE GROUP, each window has its bottom left corner on the top left one of what is under it. At the bottom is one of
-- three panels, which say here when they come up and when they go, and the group's own place is the damage breakdown's.
-- The anchors do the rest: a panel that grows takes the others along, and nobody is told. While none of the three shows,
-- the one that is due keeps its place and its last height, so that nothing drops between a fight and its figures (D18).
--
-- NOTHING IS READ OFF A FRAME HERE, so nothing that the client may hide can move a window.
--
-- Substrate: it knows no feature but by what joins, and what one raises when it is told faults that one alone.

local ADDON_NAME, ns = ...

local RestPlace = {}
ns.RestPlace = RestPlace

local ipairs, format, concat, remove, sort = ipairs, string.format, table.concat, table.remove, table.sort

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN

local OWNER = "restPlace"
-- Whose settings say where the place is, and whether the windows are one group.
local GAUGE, GROUPED = "postureGauge", "grouped"
local FAULT_LINE = "standing the combat windows raised an error, which was skipped; /pa diag shows it"

-- When a panel at the group's bottom is the one to stand on though none of them shows.
local DUE = { IN_FIGHT = "InFight", AT_REST = "AtRest" }
RestPlace.DUE = DUE

local COUNTER_NAMES = { "combatUnread", "eventFaults", "regrouped" }
RestPlace.COUNTER_NAMES = COUNTER_NAMES

local state = {
    -- In their order: { featureId, order, changed, frame?, isDue?, gauge?, regrouped?, live, shown, stands }. Without a
    -- frame a member is told and has no box here; a gauge is stood, and never shown or hidden.
    members = {},
    -- The panels at the group's bottom, in their order: { featureId, order, frame, due?, regrouped?, live, shown }.
    bottoms = {},
    -- The frame the group began at when everybody was last told of it; nil while the windows are not grouped.
    corner = nil,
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

local function copyOf(list)
    local copy = {}
    for index, entry in ipairs(list) do
        copy[index] = entry
    end
    return copy
end

local function byOrder(first, second)
    return (first.order or 0) < (second.order or 0)
end

local function indexOf(list, featureId)
    for index, entry in ipairs(list) do
        if entry.featureId == featureId then
            return index
        end
    end
    return nil
end

-- Asks a member or a panel something, or tells it. One that raises faults its own feature, and the others go on.
local function ask(entry, question, ...)
    local ok, answer = ns.Isolation.Call(question, ...)
    if not ok then
        ns.Registry.Fault(entry.featureId, "raised at the combat windows' place", answer)
        return nil
    end
    return answer
end

-- An error of the place's own reaches nobody else: the dispatcher would lose it, and a panel has no part in it.
local function calmly(action, ...)
    local ok, err = ns.Isolation.Call(action, ...)
    if not ok then
        bump("eventFaults")
        if not state.faultNoted then
            state.faultNoted = true
            ns.Diagnostics.NoteFault(OWNER, err)
        end
        ns.Log.OnceError("restplace:fault", FAULT_LINE)
    end
end

-- What is at the bottom (20270101-Patch09.md section 7.2) --------------------------------------------------------------

-- The panel to stand on while none shows: the one that is due in a fight, or out of one; the other when that one is off.
local function dueBottom(due)
    local other = nil
    for _, panel in ipairs(state.bottoms) do
        if panel.due == due then
            return panel
        end
        other = other or panel.due and panel
    end
    return other
end

-- The panel at whose corner the group begins, or nil while the windows are not grouped. The damage breakdown, which is the
-- one due out of a fight; with that off the threat panel; and with both off there is no group.
local function cornerPanel()
    return ns.ConfigStore.Get(GAUGE, GROUPED) and dueBottom(DUE.AT_REST) or nil
end

-- Whether the windows are one group: the switch is on, and there is a panel to begin at.
function RestPlace.IsGrouped()
    return cornerPanel() ~= nil
end

-- What the group stands on now: the first that shows, and else the one that is due. Nil when not grouped.
function RestPlace.BottomNow()
    if not cornerPanel() then
        return nil
    end
    for _, panel in ipairs(state.bottoms) do
        if panel.shown then
            return panel
        end
    end
    return dueBottom(state.fighting and DUE.IN_FIGHT or DUE.AT_REST)
end

-- The frame at whose bottom left corner one of those panels has its own; nil for the panel whose frame that is, and when
-- not grouped. The same before the panel has joined as after.
function RestPlace.CornerFor(featureId)
    local panel = cornerPanel()
    return panel and panel.featureId ~= featureId and panel.frame or nil
end

-- Standing the windows -----------------------------------------------------------------------------------------------------

-- The place: its size, and how far its middle is from the screen's, across and up.
function RestPlace.Where()
    local store = ns.ConfigStore
    return store.Get(GAUGE, "scale"), store.Get(GAUGE, "offsetX"), store.Get(GAUGE, "offsetY")
end

-- Puts a member's frame somewhere, at the place's size.
-- pre:  offsets in screen units, whatever the size
-- post: nothing is written when it stands there already
local function stand(member, frame, anchor, point, anchorPoint, offsetX, offsetY)
    local scale, stands = RestPlace.Where(), member.stands
    if stands and stands.anchor == anchor and stands.point == point and stands.scale == scale
            and stands.offsetX == offsetX and stands.offsetY == offsetY then
        return
    end
    member.stands = { anchor = anchor, point = point, scale = scale, offsetX = offsetX, offsetY = offsetY }
    ns.PanelChrome.Place(frame, anchor, point, anchorPoint, { scale = scale, offsetX = offsetX, offsetY = offsetY })
end

-- Its bottom left corner on the top left one of another window.
local function standOn(member, frame, below)
    stand(member, frame, below, "BOTTOMLEFT", "TOPLEFT", 0, ns.WINDOW_GAP)
end

local function standGauge(member, bottom)
    if bottom then
        standOn(member, member.gauge, bottom.frame)
    else
        local _, offsetX, offsetY = RestPlace.Where()
        stand(member, member.gauge, _G.UIParent, "CENTER", "CENTER", offsetX, offsetY)
    end
end

-- From the top down: the first with its top middle where the gauge's is, and each other under the one before.
local function hangBoxes(boxes)
    local scale, offsetX, offsetY = RestPlace.Where()
    for index, member in ipairs(boxes) do
        if index == 1 then
            stand(member, member.frame, _G.UIParent, "TOP", "CENTER", offsetX, offsetY + ns.GAUGE_HEIGHT / 2 * scale)
        else
            stand(member, member.frame, boxes[index - 1].frame, "TOP", "BOTTOM", 0, -ns.WINDOW_GAP * scale)
        end
    end
end

-- From the bottom up: the last on what is at the bottom, and each other on the one after it.
local function stackBoxes(boxes, bottom)
    local below = bottom.frame
    for index = #boxes, 1, -1 do
        standOn(boxes[index], boxes[index].frame, below)
        below = boxes[index].frame
    end
end

local function tellRegrouped(entries, except)
    for _, entry in ipairs(copyOf(entries)) do
        if entry.live and entry.regrouped and entry ~= except then
            ask(entry, entry.regrouped)
        end
    end
end

-- Stands everything at the place.
-- post: the gauge stands. While the player rests each box that is due shows, and every other is hidden; in a fight or a
--       sample all are. When the group begins at another frame than the last time, the panels at the bottom are told
--       before that, and the members after it, when their boxes are where they will be. Nothing is written for a window
--       that stands as it should
local function arrange(joining)
    local cornerNow = cornerPanel()
    local corner = cornerNow and cornerNow.frame or nil
    local moved = corner ~= state.corner
    if moved then
        state.corner = corner
        bump("regrouped")
        -- A panel that is just joining has anchored itself. Told here, an error of its would fault it inside its own
        -- enable, which would go on to say that it is on.
        tellRegrouped(state.bottoms, joining)
    end
    local bottom, resting = RestPlace.BottomNow(), RestPlace.IsResting()
    local members, due, boxes = copyOf(state.members), {}, {}
    for _, member in ipairs(members) do
        due[member] = member.frame ~= nil and member.live and resting and ask(member, member.isDue) == true
    end
    for _, member in ipairs(members) do
        if member.gauge and member.live then
            standGauge(member, bottom)
        end
        -- One that raised as it was asked has been taken out.
        if due[member] and member.live then
            boxes[#boxes + 1] = member
        end
    end
    if bottom then
        stackBoxes(boxes, bottom)
    else
        hangBoxes(boxes)
    end
    for _, member in ipairs(members) do
        if member.frame and member.live and due[member] ~= member.shown then
            member.shown = due[member]
            if due[member] then
                member.frame:Show()
            else
                member.frame:Hide()
            end
        end
    end
    if moved then
        tellRegrouped(state.members)
    end
end

function RestPlace.Arrange()
    arrange(nil)
end

-- Forgets where a member was stood, so that the next Arrange writes it: the gauge, which a drag has moved.
function RestPlace.StandAnew(featureId)
    local index = indexOf(state.members, featureId)
    if index then
        state.members[index].stands = nil
    end
end

-- Whether a feature's box shows now.
function RestPlace.Shows(featureId)
    local index = indexOf(state.members, featureId)
    return index ~= nil and state.members[index].shown == true
end

-- Who has the place (section 10.1) ---------------------------------------------------------------------------------

-- Tells every member when the rest or the fight has changed since they were told, and stands the windows again.
-- post: what a member does when told can change it again, such as the gauge that ends its sample: that is told of by the
--       call that changed it, before this one goes on
local function settle()
    local resting, told = RestPlace.IsResting(), state.told
    if resting == told.resting and state.fighting == told.fighting then
        return
    end
    told.resting, told.fighting = resting, state.fighting
    for _, member in ipairs(copyOf(state.members)) do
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
-- member.gauge                       the gauge's frame, which is stood here, and shown and hidden by the gauge
-- member.regrouped()                 the windows are one group now, or no longer, or begin at another frame. May be nil
--
-- pre:  the feature is being enabled and its frame is made
-- post: true; or nil and a reason when the client will not say when a fight begins or ends, with nothing subscribed. The
--       first member brings the events and reads whether there is a fight. While the player rests a box is told at once
-- raises: what the box raises when it is told. That is a part of its feature's enable, which has to fail by it: faulted
--         here, the feature would be off and its enable would go on to say that it is on
function RestPlace.Join(member)
    if #state.members == 0 then
        for _, signal in ipairs(SIGNALS) do
            local heard = ns.Dispatch.Subscribe(OWNER, signal.event, function()
                calmly(signal.handler)
            end)
            if not heard and signal.required then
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
    sort(state.members, byOrder)
    if member.frame and RestPlace.IsResting() then
        member.changed(true, false)
    end
    RestPlace.Arrange()
    return true
end

-- post: the feature's box is hidden and it is told nothing more, in the middle of a round as well. The others close up.
--       With the last one the events go
function RestPlace.Leave(featureId)
    local index = indexOf(state.members, featureId)
    if not index then
        return
    end
    local member = remove(state.members, index)
    member.live, member.shown = false, false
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

-- Makes a panel one of those at the group's bottom.
--
-- panel.featureId, .frame   whose it is, and its frame
-- panel.order               its turn among those that show: the first of them is stood on
-- panel.due                 by DUE, when it is stood on though none shows; nil for never
-- panel.regrouped()         as a member's. May be nil
--
-- pre:  the feature is being enabled, and the panel has anchored itself, by CornerFor
-- post: it counts as hidden until BottomShown says otherwise. No event is heard for a panel: without a member nothing
--       stands on it
function RestPlace.JoinBottom(panel)
    panel.live, panel.shown = true, false
    state.bottoms[#state.bottoms + 1] = panel
    sort(state.bottoms, byOrder)
    calmly(arrange, panel)
end

-- Takes it out again. Nothing happens for one that had not joined, as after an enable that failed before that.
function RestPlace.LeaveBottom(featureId)
    local index = indexOf(state.bottoms, featureId)
    if index then
        remove(state.bottoms, index).live = false
        calmly(arrange, nil)
    end
end

-- One of those panels has come up, or gone.
-- pre:  called wherever its feature shows or hides it
-- post: while grouped the windows stand on the right one when this returns. Told what it knows, it does nothing
function RestPlace.BottomShown(featureId, shown)
    local index = indexOf(state.bottoms, featureId)
    local panel = index and state.bottoms[index]
    if not panel or panel.shown == shown then
        return
    end
    panel.shown = shown
    if state.corner or RestPlace.IsGrouped() then
        calmly(arrange, nil)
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
        bottoms = state.bottoms,
        corner = state.corner,
        fighting = state.fighting,
        sampling = state.sampling,
        counters = ns.Diagnostics.CountersFor(OWNER),
    }
end
