-- Features/AuctionScan.lua
-- A full auction house scan into the price store, started from a mouse button by the bags
-- or typed /pa scan (Architecture/20261205-Phase23.md section 4).
--
-- WHAT THE SPIKE MEASURED (section 3.6). ReplicateItems delivers no event inside the call,
-- so nothing of anyone's runs in ours; the request still runs inside CallWindow.Capture, and
-- an event that appears there stands the scan down. Rows stream in for seconds before the
-- answer, REPLICATE_ITEM_LIST_UPDATE, which then repeats once for every listing whose item
-- data loads late: 29,078 times for 63,463 rows. So the answer is taken once and
-- unsubscribed, the wait for it lasts while the row count still moves, and only a change in
-- the row count restarts a read.
--
-- WHETHER THE HOUSE IS OPEN IS A READ. AUCTION_HOUSE_CLOSED is raised inside the panel's
-- hide path (premise 134), so it is not subscribed. The box polls while the bags are open,
-- and the auction house opens the bags (premise 133).
--
-- THE BUTTON IS THE MOUSE'S (section 4.3). It sits in our own box under UIParent, where the
-- pad's candidate walk never reaches (premises 116 and 117), and carries an OnClick and
-- nothing else. /pa scan does the same typed; never from a macro on a controller bar.

local ADDON_NAME, ns = ...

local FEATURE_ID = "auctionScan"

local format, type, tostring, floor, min, max = string.format, type, tostring, math.floor, math.min, math.max
local concat = table.concat

local ClientRead = ns.ClientRead
local PLAIN, WITHHELD = ClientRead.PLAIN, ClientRead.WITHHELD
local STEP = ns.WorkQueue.STEP
local CallWindow = ns.CallWindow
local PriceStore = ns.PriceStore

local SCAN_BOX_WIDTH = 96
local SCAN_BOX_OFFSET_X, SCAN_BOX_OFFSET_Y = -4, 0
local SCAN_BOX_GAP = 2
local SCAN_BOX_PADDING = 4
local SCAN_BUTTON_HEIGHT = 16
local SCAN_LINE_HEIGHT = 12
local SCAN_BOX_HEIGHT = SCAN_BOX_PADDING * 2 + SCAN_BUTTON_HEIGHT + (2 + SCAN_LINE_HEIGHT) * 2
local SCAN_BOX_POLL_SECONDS = 1
local SCAN_WATCH_SECONDS = 1
local DEFAULT_ALPHA = 0.8

local LIT = { background = { 0.22, 0.42, 0.80, 0.95 }, text = { 1, 1, 1 } }
local DIM = { background = { 0.12, 0.12, 0.12, 0.70 }, text = { 0.62, 0.62, 0.62 } }

-- GetReplicateItemInfo's count, buyoutPrice and itemID: returns 3, 10 and 17 (premise 137).
local ROW_SELECTION = { 3, "number", 10, "number", 17, "number" }

local SCAN = { IDLE = "Idle", REQUESTED = "Requested", READING = "Reading" }
local PHASE = {
    UNAVAILABLE = "Unavailable", CLOSED = "Closed", READY = "Ready", WAITING = "Waiting",
    HELD_BACK = "HeldBack", UNREADABLE = "Unreadable", REQUESTED = "Requested", READING = "Reading",
}
local ORIGIN = { BOX = "Box", COMMAND = "Command" }
local REFUSAL = {
    DISABLED = "Disabled", STOOD_DOWN = "StoodDown", CLOSED = "AuctionHouseClosed",
    UNREADABLE = "AuctionHouseUnreadable", BUSY = "Busy", INTERVAL = "Interval", COMBAT = "InCombat",
    HELD_BACK = "HeldBack", LISTENERS_UNKNOWN = "ListenersUnknown", CALL_FAILED = "CallFailed",
}
local END = { COMPLETED = "Completed", NO_ANSWER = "NoAnswer", EMPTY = "Empty", ABANDONED = "Abandoned",
    CANCELLED = "Cancelled" }

-- One counter per refusal (audit finding 5).
local REFUSAL_COUNTER = {
    [REFUSAL.DISABLED] = "refusedDisabled", [REFUSAL.STOOD_DOWN] = "refusedStoodDown",
    [REFUSAL.CLOSED] = "refusedClosed", [REFUSAL.UNREADABLE] = "refusedUnreadable",
    [REFUSAL.BUSY] = "refusedBusy", [REFUSAL.INTERVAL] = "refusedInterval",
    [REFUSAL.COMBAT] = "refusedCombat", [REFUSAL.HELD_BACK] = "refusedHeldBack",
    [REFUSAL.LISTENERS_UNKNOWN] = "refusedListenersUnknown", [REFUSAL.CALL_FAILED] = "refusedCallFailed",
}
-- A box press says the refusals its own phase cannot show.
local BOX_SAYS = { [REFUSAL.COMBAT] = true, [REFUSAL.CALL_FAILED] = true }

local SCAN_WORDING = {
    owned = "the auction scan is off while %s %s for auction house events: a scan would run their "
        .. "code inside this addon's call. Disable %s to scan.",
    waiting = "the auction scan is waiting: %s %s for auction house events right now (the Sell tab, "
        .. "if it is open); switch to the Buy tab and scan again.",
}

local COUNTER_NAMES = {
    "scansRequested", "scansCompleted", "scansNoAnswer", "scansEmpty", "scansAbandoned", "scansCancelled",
    "refusedDisabled", "refusedStoodDown", "refusedBusy", "refusedClosed", "refusedUnreadable",
    "refusedInterval", "refusedCombat", "refusedHeldBack", "refusedListenersUnknown", "refusedCallFailed",
    "scansHeldBackByAddOn", "scansHeldBackByBlizzard", "scansHeldBackByUnknown",
    "rowsRead", "rowsUnreadable", "rowsBidOnly", "itemsOverCapacity", "rowsOverCapacity",
    "answersUnasked", "inlineDrift",
}

local state = {
    enabled = false,
    -- Bumped on enable, disable and at every scan's end: a stale step, watch or answer
    -- does nothing.
    generation = 0,
    scanState = SCAN.IDLE,
    standDown = nil,
    answerToken = nil,
    watch = nil,
    job = nil,
    read = nil,
    progress = nil,
    lastRowCount = nil,
    lastMovedAt = nil,
    lastEnd = nil,
    box = nil,
    boxBuilds = 0,
    bagShown = false,
    poll = nil,
    counters = {},
    settings = { showScanBox = true },
}

local function bump(name, amount)
    ns.Diagnostics.Bump(state.counters, name, amount)
end

-- Reads --------------------------------------------------------------------------------------

local function auctionFunction(name)
    local api = _G.C_AuctionHouse
    if type(api) ~= "table" then
        return nil
    end
    return api[name]
end

-- Whether the auction house is open, as a reading. Both parent tables are checked before
-- either is indexed (audit finding 14); a failed check reads Withheld.
local function readAuctionHouseOpen()
    local manager = _G.C_PlayerInteractionManager
    local enum = _G.Enum
    local types = type(enum) == "table" and enum.PlayerInteractionType or nil
    if type(manager) ~= "table" or type(types) ~= "table" or type(types.Auctioneer) ~= "number" then
        return WITHHELD, ClientRead.UNAVAILABLE
    end
    return ClientRead.Call(manager.IsInteractingWithNpcOfType, "boolean", types.Auctioneer)
end

local function readRowCount()
    local kind, count = ClientRead.Call(auctionFunction("GetNumReplicateItems"), "number")
    if kind ~= PLAIN then
        return nil
    end
    return count
end

local function combinedBagShown()
    local bag = _G.ContainerFrameCombinedBags
    if not bag then
        return false
    end
    local kind, shown = ClientRead.Call(bag.IsShown, "boolean", bag)
    return kind == PLAIN and shown == true
end

local function timersAvailable()
    local timer = _G.C_Timer
    return type(timer) == "table" and ClientRead.Available(timer.After) and ClientRead.Available(timer.NewTicker)
end

local function secondsUntilAllowed(now)
    local last = PriceStore.LastRequestAt()
    if type(last) ~= "number" then
        return 0
    end
    local remaining = last + ns.SCAN_INTERVAL_SECONDS - now
    return max(0, min(remaining, ns.SCAN_INTERVAL_SECONDS))
end

-- The listeners of what a request delivers inline: nil when there is nothing to ask about,
-- false when the question cannot be asked, else CallWindow.Listeners' answer.
local function inlineListeners()
    local names = ns.SCAN_INLINE_EVENTS
    if type(names) ~= "table" or #names == 0 then
        return nil
    end
    return CallWindow.Listeners(names) or false
end

-- The scan's end ---------------------------------------------------------------------------

local function stopWatch()
    if state.watch and state.watch.Cancel then
        state.watch:Cancel()
    end
    state.watch = nil
end

local function unsubscribeAnswer()
    if state.answerToken then
        ns.Dispatch.Unsubscribe(state.answerToken)
        state.answerToken = nil
    end
end

local function minutesSince(at, now)
    if type(at) ~= "number" then
        return nil
    end
    return floor((now - at) / 60)
end

-- The one way a scan ends, whatever ended it (audit finding 3).
local function endScan(outcome, reason, read)
    local now = time()
    state.generation = state.generation + 1
    stopWatch()
    unsubscribeAnswer()
    if state.job then
        ns.WorkQueue.Cancel(state.job)
        state.job = nil
    end
    state.scanState = SCAN.IDLE
    state.read = nil
    state.progress = nil
    state.lastEnd = { outcome = outcome, reason = reason, at = now }
    bump("scans" .. outcome)
    if outcome == END.COMPLETED then
        ns.Log.Info(format("auction scan: %d items from %d listings%s", read.items, read.rows,
            read.partial and " (partial: the store is full)" or ""))
    elseif outcome == END.NO_ANSWER then
        local summary = PriceStore.Summary()
        local since = summary and minutesSince(summary.scannedAt, now)
        ns.Log.Warn(format("the auction house did not answer the scan request%s; it allows a full scan "
            .. "only every so often", since and format(" (%d min since the last answered scan)", since) or ""))
    elseif outcome == END.EMPTY then
        ns.Log.Warn("the auction house answered with no listings; the prices are unchanged")
    elseif outcome == END.ABANDONED then
        ns.Log.Warn(format("the auction scan stopped (%s); the prices are unchanged", tostring(reason)))
    end
end

local function standDown(reason, names)
    if state.standDown then
        return
    end
    state.standDown = reason
    bump("inlineDrift")
    local shown = {}
    for index = 1, #(names or {}) do
        shown[index] = ns.EscapeGuard.Neutralize(tostring(names[index]))
    end
    ns.Log.OnceError("auctionscan:drift", format(
        "the auction scan stood down until /reload: %s delivered %s inside the call",
        reason == "InlineDuringRead" and "reading a row" or "the request", concat(shown, ", ")))
end

-- The read ------------------------------------------------------------------------------------

local function resetRead(read)
    read.staging = {}
    read.items = 0
    read.rows = 0
    read.rawTotal = nil
    read.lastIndex = nil
    read.nextIndex = nil
    read.partial = false
end

-- Folds one row into the staging table. No name, seller or bidder is kept.
local function readRow(read, index)
    local kind, count, buyout, itemId = ClientRead.CallSelected(auctionFunction("GetReplicateItemInfo"),
        ROW_SELECTION, index)
    read.rows = read.rows + 1
    if kind ~= PLAIN or count < 1 or itemId < 1 or count ~= floor(count) then
        bump("rowsUnreadable")
        return
    end
    if buyout <= 0 then
        bump("rowsBidOnly")
        return
    end
    local unit = floor(buyout / count)
    if unit < 1 then
        unit = 1
    end
    local entry = read.staging[itemId]
    if entry then
        if unit < entry[1] then
            entry[1] = unit
        end
        entry[2] = entry[2] + 1
        entry[3] = entry[3] + count
        return
    end
    if read.items >= ns.PRICE_ITEM_CAPACITY then
        bump("itemsOverCapacity")
        read.partial = true
        return
    end
    read.staging[itemId] = { unit, 1, count }
    read.items = read.items + 1
end

local function commitScan(read)
    if read.items == 0 then
        endScan(END.EMPTY)
        return
    end
    if read.rawTotal > ns.SCAN_ROW_CAPACITY then
        bump("rowsOverCapacity", read.rawTotal - ns.SCAN_ROW_CAPACITY)
    end
    bump("rowsRead", read.rows)
    PriceStore.Replace({
        scannedAt = time(),
        rowsRead = read.rows,
        itemsPriced = read.items,
        partial = read.partial,
        entries = read.staging,
    })
    endScan(END.COMPLETED, nil, read)
end

local function abandonRead(reason)
    endScan(END.ABANDONED, reason)
    return STEP.ABANDON, reason
end

-- One frame of the read: at most SCAN_ROWS_PER_FRAME rows. A change in the row count
-- restarts it, at most SCAN_RESTART_LIMIT times; every Abandon ends the scan first.
local function readStep(read)
    if read.generation ~= state.generation or not state.enabled then
        return STEP.ABANDON, "Stale"
    end
    local total = readRowCount()
    if total == nil then
        return abandonRead("RowCountUnreadable")
    end
    if read.rawTotal ~= nil and total ~= read.rawTotal then
        read.restarts = read.restarts + 1
        if read.restarts > ns.SCAN_RESTART_LIMIT then
            return abandonRead("AnswerKeptChanging")
        end
        resetRead(read)
    end
    if read.rawTotal == nil then
        read.rawTotal = total
        read.partial = total > ns.SCAN_ROW_CAPACITY
        read.nextIndex = ns.SCAN_FIRST_ROW_INDEX
        read.lastIndex = ns.SCAN_FIRST_ROW_INDEX + min(total, ns.SCAN_ROW_CAPACITY) - 1
    end
    local stop = min(read.nextIndex + ns.SCAN_ROWS_PER_FRAME - 1, read.lastIndex)
    for index = read.nextIndex, stop do
        if read.captured < ns.SCAN_READ_CAPTURE_ROWS then
            read.captured = read.captured + 1
            local names = CallWindow.Capture(function()
                readRow(read, index)
            end)
            if #names > 0 then
                standDown("InlineDuringRead", names)
                return abandonRead("InlineDuringRead")
            end
        else
            readRow(read, index)
        end
    end
    read.nextIndex = stop + 1
    local span = read.lastIndex - ns.SCAN_FIRST_ROW_INDEX + 1
    state.progress = span > 0 and (read.nextIndex - ns.SCAN_FIRST_ROW_INDEX) / span or 1
    if read.nextIndex > read.lastIndex then
        commitScan(read)
        return STEP.DONE
    end
    return STEP.CONTINUE
end

-- The answer ----------------------------------------------------------------------------------

-- REPLICATE_ITEM_LIST_UPDATE: taken once, then unsubscribed; the repeats are late item data
-- (section 3.6). Marks and queues; reads nothing. May run inside Start's call.
local function onAnswer()
    if state.scanState ~= SCAN.REQUESTED then
        bump("answersUnasked")
        unsubscribeAnswer()
        return
    end
    unsubscribeAnswer()
    stopWatch()
    state.scanState = SCAN.READING
    state.progress = 0
    local read = { generation = state.generation, restarts = 0, captured = 0 }
    resetRead(read)
    state.read = read
    local job, refusal = ns.WorkQueue.Start(FEATURE_ID, "auction read", function()
        return readStep(read)
    end)
    if not job then
        endScan(END.ABANDONED, "QueueRefused (" .. tostring(refusal) .. ")")
        return
    end
    state.job = job
end

-- The wait for the answer lasts while the row count moves: NoAnswer only after
-- SCAN_ANSWER_TIMEOUT_SECONDS with no change (section 3.6, item 2).
local function startWatch()
    local generation = state.generation
    state.lastRowCount = readRowCount()
    state.lastMovedAt = GetTime()
    state.watch = C_Timer.NewTicker(SCAN_WATCH_SECONDS, function()
        if generation ~= state.generation or state.scanState ~= SCAN.REQUESTED then
            return
        end
        local ok, err = ns.Isolation.Call(function()
            local count = readRowCount()
            if count ~= state.lastRowCount then
                state.lastRowCount = count
                state.lastMovedAt = GetTime()
            elseif GetTime() - state.lastMovedAt >= ns.SCAN_ANSWER_TIMEOUT_SECONDS then
                endScan(END.NO_ANSWER)
            end
        end)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised while waiting for the auction house", err)
        end
    end)
end

-- Starting a scan -------------------------------------------------------------------------

local REFUSAL_LINES = {
    [REFUSAL.DISABLED] = "the auction scan is off (/pa on auctionScan)",
    [REFUSAL.CLOSED] = "open the auction house first",
    [REFUSAL.UNREADABLE] = "the client did not say whether the auction house is open; try again",
    [REFUSAL.COMBAT] = "not in combat",
    [REFUSAL.LISTENERS_UNKNOWN] = "the auction scan cannot tell who listens to what a scan delivers "
        .. "(no GetFramesRegisteredForEvent), so it does not scan",
    [REFUSAL.CALL_FAILED] = "this client has no C_Timer, so the auction scan cannot run",
}

local function refusalLine(reason, now, detail)
    if reason == REFUSAL.STOOD_DOWN then
        return format("the auction scan stood down this session: %s", tostring(state.standDown))
    end
    if reason == REFUSAL.BUSY then
        if state.scanState == SCAN.READING then
            return format("a scan is already reading (%d%%)", floor((state.progress or 0) * 100))
        end
        return "a scan is waiting for the auction house's answer"
    end
    if reason == REFUSAL.INTERVAL then
        local wait = secondsUntilAllowed(now)
        return format("the auction house allows the next scan in %d:%02d", floor(wait / 60), wait % 60)
    end
    if reason == REFUSAL.CALL_FAILED and detail then
        return "the scan call raised: " .. ns.EscapeGuard.Neutralize(tostring(detail))
    end
    return REFUSAL_LINES[reason]
end

local function refuse(origin, reason, now, detail)
    bump(REFUSAL_COUNTER[reason])
    if origin == ORIGIN.COMMAND or BOX_SAYS[reason] then
        local line = refusalLine(reason, now, detail)
        if line then
            ns.Log.Warn(line)
        end
    end
    return false, reason
end

local function holdBack(listeners)
    local seen = {}
    for _, list in pairs(listeners) do
        for index = 1, #list do
            local origin = list[index].origin
            if not seen[origin] then
                seen[origin] = true
                if origin == CallWindow.ORIGIN.ADDON then
                    bump("scansHeldBackByAddOn")
                elseif origin == CallWindow.ORIGIN.BLIZZARD then
                    bump("scansHeldBackByBlizzard")
                else
                    bump("scansHeldBackByUnknown")
                end
            end
        end
    end
    local described = CallWindow.Describe(listeners)
    ns.Log.Once("auctionscan:listeners:" .. described, CallWindow.HoldBackNotice(listeners, SCAN_WORDING))
end

local function requestFullScan()
    auctionFunction("ReplicateItems")()
end

-- Starts a full scan when the auction house will take one (section 4.4). Returns true,
-- or false and the refusal.
local function start(origin, now)
    now = now or time()
    if not state.enabled then
        return refuse(origin, REFUSAL.DISABLED, now)
    end
    if state.standDown then
        return refuse(origin, REFUSAL.STOOD_DOWN, now)
    end
    if state.scanState ~= SCAN.IDLE then
        return refuse(origin, REFUSAL.BUSY, now)
    end
    if not timersAvailable() then
        return refuse(origin, REFUSAL.CALL_FAILED, now)
    end
    local openKind, open = readAuctionHouseOpen()
    if openKind == WITHHELD then
        return refuse(origin, REFUSAL.UNREADABLE, now)
    end
    if openKind ~= PLAIN or open ~= true then
        return refuse(origin, REFUSAL.CLOSED, now)
    end
    local combatKind, inCombat = ClientRead.Call(_G.InCombatLockdown, "boolean")
    if combatKind ~= PLAIN or inCombat == true then
        return refuse(origin, REFUSAL.COMBAT, now)
    end
    if secondsUntilAllowed(now) > 0 then
        return refuse(origin, REFUSAL.INTERVAL, now)
    end
    local listeners = inlineListeners()
    if listeners == false then
        ns.Log.Once("auctionscan:listenersunknown", REFUSAL_LINES[REFUSAL.LISTENERS_UNKNOWN])
        return refuse(origin, REFUSAL.LISTENERS_UNKNOWN, now)
    end
    if listeners and CallWindow.AnyListener(listeners) then
        holdBack(listeners)
        return refuse(origin, REFUSAL.HELD_BACK, now)
    end

    -- Subscribed and Requested before the call: an answer delivered inside it must find the
    -- scan waiting for it (section 4.4).
    state.answerToken = ns.Dispatch.Subscribe(FEATURE_ID, "REPLICATE_ITEM_LIST_UPDATE", onAnswer)
    state.scanState = SCAN.REQUESTED
    local delivered, ran, failure = CallWindow.Capture(requestFullScan)
    if not ran then
        state.generation = state.generation + 1
        unsubscribeAnswer()
        if state.job then
            ns.WorkQueue.Cancel(state.job)
            state.job = nil
        end
        state.scanState = SCAN.IDLE
        state.read = nil
        state.progress = nil
        return refuse(origin, REFUSAL.CALL_FAILED, now, failure)
    end
    PriceStore.NoteRequest(now)
    bump("scansRequested")
    local unexpected = CallWindow.Unexpected(delivered, ns.SCAN_INLINE_SET)
    if #unexpected > 0 then
        standDown("InlineDuringRequest", unexpected)
    end
    if state.scanState == SCAN.REQUESTED then
        startWatch()
    end
    if origin == ORIGIN.COMMAND then
        ns.Log.Info("auction scan started: waiting for the auction house")
    end
    return true
end

-- What the box shows (section 4.1). Changes no state.
local function status(now)
    now = now or time()
    local view = { lastScan = PriceStore.Summary() }
    if not state.enabled or state.standDown then
        view.phase = PHASE.UNAVAILABLE
        return view
    end
    if state.scanState == SCAN.REQUESTED then
        view.phase = PHASE.REQUESTED
        return view
    end
    if state.scanState == SCAN.READING then
        view.phase = PHASE.READING
        view.progress = state.progress or 0
        return view
    end
    local openKind, open = readAuctionHouseOpen()
    if openKind == WITHHELD then
        view.phase = PHASE.UNREADABLE
        return view
    end
    if openKind ~= PLAIN or open ~= true then
        view.phase = PHASE.CLOSED
        return view
    end
    local wait = secondsUntilAllowed(now)
    if wait > 0 then
        view.phase = PHASE.WAITING
        view.waitSeconds = wait
        return view
    end
    local listeners = inlineListeners()
    if listeners == false or (listeners and CallWindow.AnyListener(listeners)) then
        view.phase = PHASE.HELD_BACK
        return view
    end
    view.phase = PHASE.READY
    return view
end

-- The box -------------------------------------------------------------------------------------

local function thousands(value)
    local text = tostring(floor(value))
    local grouped = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (grouped:gsub("^,", ""))
end

local function panelAlpha()
    local alpha = ns.ConfigStore.Get("equippedSkills", "panelAlpha")
    if type(alpha) ~= "number" then
        return DEFAULT_ALPHA
    end
    return alpha
end

local function light(button, lit)
    local look = lit and LIT or DIM
    local background = look.background
    if button.background.SetColorTexture then
        button.background:SetColorTexture(background[1], background[2], background[3], background[4])
    else
        button.background:SetTexture(background[1], background[2], background[3], background[4])
    end
    button.label:SetTextColor(look.text[1], look.text[2], look.text[3])
end

local function labelFor(view)
    local phase = view.phase
    if phase == PHASE.READY then
        return "Scan AH", true
    end
    if phase == PHASE.WAITING then
        return format("Wait %d:%02d", floor(view.waitSeconds / 60), view.waitSeconds % 60), false
    end
    if phase == PHASE.HELD_BACK then
        return "Held back", false
    end
    if phase == PHASE.REQUESTED then
        return "Asking...", false
    end
    if phase == PHASE.READING then
        return format("Reading %d%%", floor((view.progress or 0) * 100)), false
    end
    return "Scan AH", false
end

-- What the box hangs under: the lowest frame of the bag-side group above it, or nothing. Written
-- once, for the box and for what hangs under the box (Architecture/20261225-Phase28.md section 7.4).
local function frameAbove()
    local skills = ns.EquippedSkills
    local bottom = skills and skills.GroupBottom and skills.GroupBottom() or nil
    -- Phase 24 section 5.2: with the skills window off, the box hangs under the Options button,
    -- answered from state so whichever layout runs first the box follows it (audit finding 3).
    if not bottom then
        local window = ns.SettingsWindow
        bottom = window and window.LauncherFrame and window.LauncherFrame() or nil
    end
    return bottom
end

-- Whether the box belongs on screen now, from state: its own layout may not have run yet.
local function boxDue()
    return state.enabled and state.settings.showScanBox and state.bagShown
end

-- Re-anchored only when the frame it hangs under changes (section 4.2).
local function anchorBox(box)
    local bottom = frameAbove()
    local target = bottom or _G.ContainerFrameCombinedBags
    if box.anchoredTo == target then
        return
    end
    local frame = box.frame
    frame:ClearAllPoints()
    if bottom then
        frame:SetPoint("TOPLEFT", bottom, "BOTTOMLEFT", 0, -SCAN_BOX_GAP)
        frame:SetPoint("TOPRIGHT", bottom, "BOTTOMRIGHT", 0, -SCAN_BOX_GAP)
    elseif target then
        frame:SetWidth(SCAN_BOX_WIDTH)
        frame:SetPoint("TOPRIGHT", target, "TOPLEFT", SCAN_BOX_OFFSET_X, SCAN_BOX_OFFSET_Y)
    end
    box.anchoredTo = target
end

local function render()
    local box = state.box
    if not box then
        return
    end
    if not boxDue() then
        box.frame:Hide()
        box.visible = false
        return
    end
    anchorBox(box)
    local view = status(time())
    local label, lit = labelFor(view)
    box.button.label:SetText(label)
    box.labelText = label
    light(box.button, lit)
    if lit then
        box.button:Enable()
    else
        box.button:Disable()
    end
    box.lit = lit
    box.phase = view.phase
    local scan = view.lastScan
    local whenText, countText
    if view.phase == PHASE.UNAVAILABLE then
        whenText, countText = "Unavailable", ""
    elseif scan then
        whenText = date("%d %b %H:%M", scan.scannedAt)
        countText = format("%s items%s", thousands(scan.itemsPriced), scan.partial and "+" or "")
    else
        whenText, countText = "No scan yet", ""
    end
    box.when:SetText(whenText)
    box.count:SetText(countText)
    box.whenText, box.countText = whenText, countText
    local alpha = panelAlpha()
    ns.PanelChrome.SetAlpha(box.chrome, alpha)
    box.alpha = alpha
    box.frame:Show()
    box.visible = true
end

local function onButtonClick()
    local ok, err = ns.Isolation.Call(function()
        start(ORIGIN.BOX, time())
        render()
    end)
    if not ok then
        ns.Registry.Fault(FEATURE_ID, "raised handling a scan box click", err)
    end
end

-- Made once, at enable, under UIParent: nothing is created while a bag is open.
local function ensureBox()
    if state.box then
        return
    end
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonAuctionScan",
        width = SCAN_BOX_WIDTH,
        height = SCAN_BOX_HEIGHT,
        alpha = panelAlpha(),
        strata = "MEDIUM",
        ownerKey = "auctionscan",
        ownerLabel = "the auction scan box",
    })
    local frame = chrome.frame
    frame:Hide()
    local button = CreateFrame("Button", nil, frame)
    button:SetHeight(SCAN_BUTTON_HEIGHT)
    button:SetPoint("TOPLEFT", frame, "TOPLEFT", SCAN_BOX_PADDING, -SCAN_BOX_PADDING)
    button:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -SCAN_BOX_PADDING, -SCAN_BOX_PADDING)
    button:EnableMouse(true)
    button:RegisterForClicks("LeftButtonUp")
    button.background = button:CreateTexture(nil, "BACKGROUND")
    button.background:SetAllPoints(button)
    button.label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.label:SetText("Scan AH")
    button:SetScript("OnClick", onButtonClick)
    button:Show()
    local when = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    when:SetHeight(SCAN_LINE_HEIGHT)
    when:SetPoint("TOPLEFT", button, "BOTTOMLEFT", 0, -2)
    when:SetPoint("TOPRIGHT", button, "BOTTOMRIGHT", 0, -2)
    when:SetJustifyH("LEFT")
    local count = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    count:SetHeight(SCAN_LINE_HEIGHT)
    count:SetPoint("TOPLEFT", when, "BOTTOMLEFT", 0, -2)
    count:SetPoint("TOPRIGHT", when, "BOTTOMRIGHT", 0, -2)
    count:SetJustifyH("LEFT")
    state.box = { chrome = chrome, frame = frame, button = button, when = when, count = count }
    state.boxBuilds = state.boxBuilds + 1
end

local function stopPoll()
    if state.poll and state.poll.Cancel then
        state.poll:Cancel()
    end
    state.poll = nil
end

local function pollTick()
    if not state.enabled or not state.bagShown then
        stopPoll()
        return
    end
    local ok, err = ns.Isolation.Call(function()
        if not combinedBagShown() then
            state.bagShown = false
            stopPoll()
        end
        render()
    end)
    if not ok then
        ns.Registry.Fault(FEATURE_ID, "raised refreshing the scan box", err)
    end
end

local function startPoll()
    stopPoll()
    state.poll = C_Timer.NewTicker(SCAN_BOX_POLL_SECONDS, pollTick)
end

-- The box is laid out a frame after the bag's callbacks (revision 4). EventRegistry calls
-- them in no fixed order, so when ours runs first the skills window has not drawn yet and
-- GroupBottom answers nothing: the box would sit in the panel's place for a whole poll. A
-- frame later, whichever ran first, the group is drawn. Through the WorkQueue, so a disable
-- cancels it; if the queue refuses, the box draws at once and the poll corrects it.
local function scheduleLayout()
    if ns.WorkQueue.IsLive(state.layoutJob) then
        return
    end
    local job = ns.WorkQueue.Start(FEATURE_ID, "scan box layout", function()
        state.layoutJob = nil
        render()
        return STEP.DONE
    end)
    state.layoutJob = job
    if not job then
        render()
    end
end

-- Both bag callbacks, a frame after Blizzard's OnShow or OnHide, through Dispatch.
local function onBagSignal()
    if not state.enabled then
        return
    end
    local shown = combinedBagShown()
    if shown and not state.bagShown then
        state.bagShown = true
        scheduleLayout()
        startPoll()
    elseif not shown and state.bagShown then
        state.bagShown = false
        stopPoll()
        render()
    end
end

-- Lifecycle -----------------------------------------------------------------------------------

local BAG_EVENTS = { "ContainerFrame.OpenBag", "ContainerFrame.CloseBag" }

local function readSettings(config)
    local settings = config and config.settings or {}
    state.settings.showScanBox = settings.showScanBox ~= false
end

-- What enable requires (audit finding 4): any one missing leaves the feature Unavailable.
local function missingRequirement()
    for _, name in ipairs({ "ReplicateItems", "GetNumReplicateItems", "GetReplicateItemInfo" }) do
        if not ClientRead.Available(auctionFunction(name)) then
            return "this client has no C_AuctionHouse." .. name
        end
    end
    local manager = _G.C_PlayerInteractionManager
    if type(manager) ~= "table" or not ClientRead.Available(manager.IsInteractingWithNpcOfType) then
        return "this client has no C_PlayerInteractionManager.IsInteractingWithNpcOfType"
    end
    local enum = _G.Enum
    local types = type(enum) == "table" and enum.PlayerInteractionType or nil
    if type(types) ~= "table" or type(types.Auctioneer) ~= "number" then
        return "this client has no Enum.PlayerInteractionType.Auctioneer"
    end
    local timer = _G.C_Timer
    if type(timer) ~= "table" or not (ClientRead.Available(timer.After) and ClientRead.Available(timer.NewTicker)) then
        return "this client has no C_Timer.After or C_Timer.NewTicker"
    end
    return nil
end

local function enable(config)
    readSettings(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local missing = missingRequirement()
    if missing then
        ns.Log.Once("auctionscan:api", "the auction scan is off: " .. missing)
        return nil, missing, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    ensureBox()
    for index = 1, #BAG_EVENTS do
        local token, reason = ns.Dispatch.SubscribeCallback(FEATURE_ID, BAG_EVENTS[index], onBagSignal)
        if not token then
            return nil, format("cannot follow %s (%s)", BAG_EVENTS[index], tostring(reason))
        end
    end
    state.enabled = true
    state.generation = state.generation + 1
    state.scanState = SCAN.IDLE
    if combinedBagShown() then
        state.bagShown = true
        scheduleLayout()
        startPoll()
    end
    return true
end

-- Registry cancels this feature's jobs and subscriptions after this returns. A stand-down
-- outlives a disable: only /reload clears it.
local function disable()
    if state.scanState ~= SCAN.IDLE then
        bump("scansCancelled")
    end
    state.enabled = false
    state.generation = state.generation + 1
    stopWatch()
    stopPoll()
    state.answerToken = nil
    state.job = nil
    state.read = nil
    state.progress = nil
    state.scanState = SCAN.IDLE
    state.bagShown = false
    state.layoutJob = nil
    if state.box then
        state.box.frame:Hide()
        state.box.visible = false
    end
end

local function onConfigChanged(config)
    readSettings(config)
    render()
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Auction house scan",
    description = "A Scan AH button by the bags reads the whole auction house into the item lines' prices. Clicked with the mouse; /pa scan does the same.",
    settingsPage = ns.SETTINGS_PAGE.TRADE,
    settingsOrder = 10,
    settings = {
        showScanBox = true,
    },
    schema = {
        showScanBox = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Show the scan box by the bags", order = 1,
            description = "A Scan AH button under the skills window, clicked with the mouse. /pa scan does the same.",
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- The view /pa scan, /pa prices and the harness read -------------------------------------------

ns.AuctionScan = {
    COUNTER_NAMES = COUNTER_NAMES,
    ORIGIN = ORIGIN,
    PHASE = PHASE,
    REFUSAL = REFUSAL,
    SCAN_WORDING = SCAN_WORDING,

    -- Isolated like a handler: an error faults the feature instead of reaching the caller.
    Start = function(origin)
        local ok, started, reason = ns.Isolation.Call(start, origin or ORIGIN.COMMAND, time())
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised starting a scan", started)
            return false, "Raised"
        end
        render()
        return started, reason
    end,

    Status = function(now)
        return status(now)
    end,

    -- Whether the auction house is open, as a ClientRead reading, whatever this feature's
    -- state: the gold window's read too (Phase 26 D11).
    HouseOpen = readAuctionHouseOpen,

    -- The lowest frame of the bag-side group, for the share box under it (Architecture/20261225-
    -- Phase28.md section 7.4): the scan box when it is due on screen, else what it would hang
    -- under itself, else nothing. Answered from state, so the order of the layouts does not matter.
    GroupBottom = function()
        if state.box and boxDue() then
            return state.box.frame
        end
        return frameAbove()
    end,

    Inspect = function()
        local box = state.box
        return {
            enabled = state.enabled,
            scanState = state.scanState,
            standDown = state.standDown,
            watching = state.watch ~= nil,
            subscribed = state.answerToken ~= nil,
            progress = state.progress,
            lastEnd = state.lastEnd,
            boxBuilds = state.boxBuilds,
            boxShown = box ~= nil and box.visible == true,
            boxLit = box and box.lit,
            boxPhase = box and box.phase,
            boxFrame = box and box.frame,
            boxButton = box and box.button,
            boxAlpha = box and box.alpha,
            boxLabel = box and box.labelText,
            boxWhen = box and box.whenText,
            boxCount = box and box.countText,
            counters = state.counters,
        }
    end,

    CounterLine = function(counters)
        local parts = {}
        for index, name in ipairs(COUNTER_NAMES) do
            parts[index] = format("%s=%d", name, (counters or {})[name] or 0)
        end
        return concat(parts, " ")
    end,
}
