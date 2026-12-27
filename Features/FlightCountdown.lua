-- Features/FlightCountdown.lua
-- On a flight from a flight master: a box that says where you land and how long is left, in the damage
-- breakdown's place (Architecture/20261226-Phase30.md section 6). With stops on the way it also names the one
-- Request Stop would land at: "Tarren Mill : Grom'gol" (20261226-Patch07.md section 6).
--
-- WHOSE FACTS. Core/Flight.lua says when you fly, where to and which stop is ahead, Core/FlightTimes.lua how long
-- that takes. This feature draws, and hands a complete flight's time back to be kept (6.4).
--
-- THE BREAKDOWN'S PLACE (D6). While the box shows, the breakdown stands aside; when the box goes, for
-- whatever reason, it is let back. On a flight with no known time there is no box, and it stays. The box is
-- anchored to its hidden panel, which keeps its place, and to the player frame when the breakdown is off.
--
-- The box is ours, under UIParent, click-through and with no script (README rule 6): the watch's tick draws it.

local ADDON_NAME, ns = ...

local FEATURE_ID = "flightCountdown"

local format, lower, tostring, ipairs = string.format, string.lower, tostring, ipairs
local ceil, floor, max, min = math.ceil, math.floor, math.max, math.min
local match, gsub, concat = string.match, string.gsub, table.concat

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN

local COUNTER_NAMES = { "shown", "noTime", "measureUnread" }

local state = {
    enabled = false,
    chrome = nil,
    placeText = nil,
    timeText = nil,
    -- The flight on show and what is known of its route; nil when there is no box.
    flight = nil,
    expected = nil,
    -- The whole flight's time as it is shown at take-off, for the log: on a resumed flight too.
    shownAtTakeOff = nil,
    -- What the box says and where it is, so that each is written only when it changes.
    drawnHeading = nil,
    drawnTime = nil,
    anchor = nil,
    -- Kept here rather than asked of the frame: IsShown is secret-capable.
    visible = false,
    counters = {},
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

-- What it says (section 6.3) -------------------------------------------------------------------------------

-- "Kargath, Badlands" as "Kargath": a flight point's name up to its first comma.
local function shortName(name)
    return ns.EscapeGuard.Neutralize(match(name, "^([^,]+)") or name)
end

-- "11:05", "0:42". Rounded up, so that it reads 0:00 when the time is over and not a second before.
local function clockText(seconds)
    local whole = max(0, ceil(seconds))
    return format("%d:%02d", floor(whole / 60), whole % 60)
end

-- Where the flight lands, by the stop's index, and the seconds from take-off to it. Nil when a stop was asked
-- for and nothing says which it will be, or when it will be there, as on a route with a leg the table lacks.
local function landing(flight, expected)
    local stop = ns.Flight.LandsAt(flight)
    local arrival = stop and expected.arrivals[stop]
    if not arrival then
        return nil
    end
    return stop, arrival / flight.speedFactor
end

-- "Tarren Mill : Grom'gol": the stop Request Stop would land at, and where the flight lands. The second alone
-- when there is no such stop, and once one has been asked for.
local function headingText(flight, stop)
    local ahead = not flight.stopAskedAfter and ns.Flight.StopAhead(flight) or nil
    local place = shortName(flight.names[stop])
    return ahead and format("%s : %s", shortName(flight.names[ahead]), place) or place
end

-- The box (sections 6.1 and 6.2) ---------------------------------------------------------------------------

local function buildBox()
    if state.chrome then
        return
    end
    local padding = ns.FLIGHT_BOX_PADDING
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonFlightCountdown",
        width = ns.FLIGHT_BOX_WIDTH,
        height = ns.FLIGHT_BOX_HEIGHT,
        alpha = ns.FLIGHT_BOX_ALPHA,
        ownerKey = "flight",
        ownerLabel = "the flight countdown",
    })
    state.chrome = chrome

    local placeText = chrome.frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    placeText:SetPoint("TOP", chrome.frame, "TOP", 0, -padding)
    placeText:SetJustifyH("CENTER")
    placeText:SetWordWrap(false)
    state.placeText = placeText

    local timeText = chrome.frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    timeText:SetPoint("BOTTOM", chrome.frame, "BOTTOM", 0, padding)
    timeText:SetJustifyH("LEFT")
    timeText:SetWordWrap(false)
    state.timeText = timeText
end

-- How wide a text is drawn, in pixels, with nothing to cut it short; by its letters, each this wide, when the client
-- does not say.
-- post: the font string holds the text, and has no width of its own
local function measure(fontString, text, letterWidth)
    fontString:SetWidth(0)
    fontString:SetText(text)
    local kind, width = ClientRead.Call(fontString.GetStringWidth, "number", fontString)
    if kind == PLAIN and (width > 0 or text == "") then
        return ceil(width)
    end
    bump("measureUnread")
    return #text * letterWidth
end

-- Makes the box as wide as the longest heading this flight can have, so that it keeps its width in the air.
-- Never narrower than the breakdown; past the widest, the client cuts the heading short.
local function fitBox(flight)
    local padding, last = ns.FLIGHT_BOX_PADDING, #flight.stops
    local place, letter = shortName(flight.names[last]), ns.FLIGHT_BOX_LETTER_WIDTH
    local widest = measure(state.placeText, place, letter)
    for index = 2, last - 1 do
        if not flight.undiscovered[index] then
            widest = max(widest, measure(state.placeText, format("%s : %s", shortName(flight.names[index]), place), letter))
        end
    end
    local width = min(ns.FLIGHT_BOX_WIDEST, max(ns.FLIGHT_BOX_WIDTH, widest + padding * 2))
    state.chrome.frame:SetWidth(width)
    state.placeText:SetWidth(width - padding * 2)
    state.drawnHeading = nil
end

-- The time stands in the middle as "0:00" would, whatever its digits: a 1 is narrower than a 0, and a line that
-- is centred by its own width would move every second.
local function drawTime(text)
    if text == state.drawnTime then
        return
    end
    if #text ~= #(state.drawnTime or "") then
        state.timeText:SetWidth(measure(state.timeText, (gsub(text, "%d", "0")), ns.FLIGHT_BOX_DIGIT_WIDTH))
    end
    state.timeText:SetText(text)
    state.drawnTime = text
end

-- Where the box goes: its bottom left corner on a corner of this frame, that many pixels above it.
-- post: on the breakdown's own corner, at its scale and opacity. With the breakdown off, where that would be
--       by default, above the player frame; with no player frame, the centre of the screen
local function resolvePlace()
    local breakdown = ns.DamageBreakdown.Place()
    if breakdown then
        return { frame = breakdown.frame, corner = "BOTTOMLEFT", up = 0, scale = breakdown.scale, alpha = breakdown.alpha }
    end
    local player = _G.PlayerFrame
    return {
        frame = player or _G.UIParent,
        corner = player and "TOPLEFT" or "CENTER",
        up = player and ns.FLIGHT_BOX_ALONE_UP or 0,
        scale = 1,
        alpha = ns.FLIGHT_BOX_ALPHA,
    }
end

local function samePlace(left, right)
    return left ~= nil and left.frame == right.frame and left.corner == right.corner and left.up == right.up
        and left.scale == right.scale and left.alpha == right.alpha
end

local function placeBox()
    local place = resolvePlace()
    if samePlace(state.anchor, place) then
        return
    end
    state.anchor = place
    ns.PanelChrome.SetAlpha(state.chrome, place.alpha)
    ns.PanelChrome.Place(state.chrome.frame, place.frame, "BOTTOMLEFT", place.corner,
        { scale = place.scale, offsetX = 0, offsetY = place.up })
end

local function setVisible(visible)
    if state.visible == visible then
        return
    end
    state.visible = visible
    if visible then
        state.chrome.frame:Show()
    else
        state.chrome.frame:Hide()
    end
end

-- The box goes, and the breakdown is let back. Safe before the box is made, and twice.
local function clear()
    state.flight, state.expected = nil, nil
    if state.chrome then
        setVisible(false)
    end
    ns.DamageBreakdown.StandAside(false)
end

-- post: the heading and the time left are drawn, each only when it changed. With nothing to name, clear(), and
--       nothing more is drawn for this flight.
--       The box is on screen, except while the preview is on: its sample has the place then (D19)
local function draw(now)
    local flight = state.flight
    local elapsed = now - flight.startedAt
    local stop, arrival = landing(flight, state.expected)
    if not stop then
        clear()
        return
    end
    local heading = headingText(flight, stop)
    if heading ~= state.drawnHeading then
        state.placeText:SetText(heading)
        state.drawnHeading = heading
    end
    drawTime(clockText(arrival - elapsed))
    placeBox()
    setVisible(not ns.Preview.IsEnabled())
end

-- The flight ------------------------------------------------------------------------------------------------

local function onTookOff(flight)
    clear()
    local expected = flight.stops and ns.FlightTimes.Expect(flight.stops) or nil
    state.shownAtTakeOff = expected and expected.arrivals[#flight.stops] / flight.speedFactor or nil
    if not expected then
        bump("noTime")
        return
    end
    state.flight, state.expected = flight, expected
    fitBox(flight)
    ns.DamageBreakdown.StandAside(true)
    draw(GetTime())
    if state.flight then
        bump("shown")
    end
end

local function onTicked(_, now)
    if state.flight then
        draw(now)
    end
end

-- A flight's time says something about its route when it ended where it was going (Patch 07 D6): by the
-- position, or, when that does not say, when no stop was asked for. A flight resumed after a /reload is known only
-- to a second, and is not kept (D8). Every flight with stops is noted in the log.
local function onLanded(flight)
    clear()
    if not flight.stops then
        return
    end
    local flown = flight.landedAt - flight.startedAt
    local whole = flight.landedStop == #flight.stops or (flight.landedStop == nil and not flight.stopAskedAfter)
    if whole and not flight.resumed then
        ns.FlightTimes.Keep(flight.stops, flown * flight.speedFactor)
    end
    ns.FlightTimes.Note({
        route = concat(flight.stops, "-"),
        endedOn = time(),
        shown = state.shownAtTakeOff and floor(state.shownAtTakeOff + 0.5) or nil,
        flown = floor(flown * 10 + 0.5) / 10,
        speedFactor = flight.speedFactor,
        landedAt = flight.landedStop and flight.stops[flight.landedStop] or nil,
        whole = whole,
        resumed = flight.resumed,
        asked = flight.asked,
    })
end

-- Lifecycle -------------------------------------------------------------------------------------------------

-- The box is made before Follow: a flight already under way is drawn inside it. What the picks need is asked
-- after, because Follow makes the hook.
local function enable()
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    buildBox()
    local following, reason = ns.Flight.Follow(FEATURE_ID, { tookOff = onTookOff, ticked = onTicked, landed = onLanded })
    if following and not ns.Flight.CanReadPicks() then
        following, reason = nil, "this client's flight map cannot be read"
    end
    if not following then
        ns.Log.Once("flightcountdown:off", "the flight countdown is off: " .. reason)
        return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    state.enabled = true
    return true
end

-- Also after an enable that failed, and for a fault: whatever happened, the breakdown is back.
local function disable()
    state.enabled = false
    ns.Flight.Release(FEATURE_ID)
    clear()
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Flight countdown",
    description = "On a flight from a flight master: where you land and the time left, in the damage breakdown's place.",
    settingsPage = ns.SETTINGS_PAGE.GENERAL,
    settingsOrder = 20,
    settings = {},
    schema = {},
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = function()
        return ns.CONFIG_RESULT.APPLIED
    end,
})

-- /pa flight (section 9) --------------------------------------------------------------------------------------

local function sourceText(expected)
    if expected.source == ns.FlightTimes.SOURCE.CALCULATED then
        return "calculated"
    end
    return expected.flights == 1 and "from one flight" or format("the average of %d flights", expected.flights)
end

local function routeText(flight)
    local names, last = {}, #flight.stops
    for index = 1, last do
        names[index] = shortName(flight.names[index])
    end
    local text = format("%s to %s", names[1], names[last])
    if last > 2 then
        text = text .. " by " .. concat(names, ", ", 2, last - 1)
    end
    return text
end

-- The flight in one line, whether or not the countdown is on. It asks FlightTimes for what it would show,
-- and moves no counter.
local function describeFlight(now)
    local flight = ns.Flight.Current()
    if not flight then
        return "not on a flight"
    elseif not flight.stops then
        return "on a flight whose route is not known"
    end
    local route = routeText(flight)
    local expected = ns.FlightTimes.Peek(flight.stops)
    if not expected then
        return route .. ", whose time is not known yet"
    end
    local stop, arrival = landing(flight, expected)
    if not stop then
        return route .. ", landing at the next stop, whose time is not known yet"
    end
    local ahead = not flight.stopAskedAfter and ns.Flight.StopAhead(flight) or nil
    if stop ~= #flight.stops then
        route = route .. ", landing at " .. shortName(flight.names[stop])
    end
    return format("%s, %s left (%s)%s", route, clockText(arrival - (now - flight.startedAt)), sourceText(expected),
        ahead and "; Request Stop would land at " .. shortName(flight.names[ahead]) or "")
end

-- The last flight in the log: what the box said at take-off, and what it took.
local function describeLast()
    local flown, shown = ns.FlightTimes.LastNoted()
    if not flown then
        return nil
    end
    return format("%s, %s flown", shown and clockText(shown) .. " shown" or "no time shown", clockText(floor(flown + 0.5)))
end

ns.FlightCountdown = {
    COUNTER_NAMES = COUNTER_NAMES,
    DescribeFlight = describeFlight,
    DescribeLast = describeLast,

    -- "on", "off", or unavailable or faulted, with the reason.
    Describe = function()
        if state.enabled then
            return "on"
        end
        local featureState, reason = ns.Registry.State(FEATURE_ID)
        if featureState == ns.FEATURE_STATE.DISABLED then
            return "off"
        end
        return format("%s: %s", lower(tostring(featureState)),
            ns.EscapeGuard.Neutralize(tostring(reason or "no reason given")))
    end,

    CounterLine = function()
        local values, parts = ns.Diagnostics.CountersFor(FEATURE_ID), {}
        for index, name in ipairs(COUNTER_NAMES) do
            parts[index] = format("%s=%d", name, values[name] or 0)
        end
        return concat(parts, " ")
    end,

    Inspect = function()
        return {
            enabled = state.enabled,
            box = state.chrome and state.chrome.frame or nil,
            background = state.chrome and state.chrome.background or nil,
            placeText = state.placeText,
            timeText = state.timeText,
            visible = state.visible,
            heading = state.flight and state.drawnHeading or nil,
            time = state.flight and state.drawnTime or nil,
            expected = state.expected,
            anchor = state.anchor,
            counters = state.counters,
        }
    end,
}
