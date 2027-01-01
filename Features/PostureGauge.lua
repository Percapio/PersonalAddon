-- Features/PostureGauge.lua
-- In a fight outdoors, near your character: six pips shared by SYS (defence), ENG (a runner) and WEP (offence), in the
-- style the fight calls for (Architecture/20270101-Phase32.md section 7). For paladins.
--
-- A STYLE, NEVER MANA (D2; Architecture/PROJECT.md, S27). The pips come from a table, by who is on you and who runs.
-- Being low on mana moves them once. What they say is Core/FightWatch.lua's; this feature draws it.
--
-- HOLLOW PIPS in ENG: no answer to a runner is ready. AN AMBER FRAME round ENG: a mob on you is about to run. Only the
-- game knows a mob's health, so it lights the frame: each such mob has an outline of its own, one over the other, whose
-- alpha is a curve at that hidden health. Our code never learns whether one is lit (section 3.1).
--
-- The gauge is ours, under UIParent. It takes the mouse in the preview alone, where it can be dragged; in a fight it is
-- click-through (D21; README rule 6).

local ADDON_NAME, ns = ...

local FEATURE_ID = "postureGauge"

local pairs, ipairs, format, concat = pairs, ipairs, string.format, table.concat
local floor, max, min = math.floor, math.max, math.min

local ClientRead = ns.ClientRead
local PLAIN, SHOWN = ClientRead.PLAIN, ClientRead.SHOWN
local FightWatch, PaladinKit, Look = ns.FightWatch, ns.PaladinKit, ns.Look

local PANEL_ID = ns.PREVIEW_PANEL.POSTURE_GAUGE
local COLOURS = ns.GAUGE_COLOURS
local FONT = "GameFontHighlightSmall"

local COUNTER_NAMES = { "fightsShown", "drawsRefused", "outlinesShort", "positionUnread" }

-- The three columns, left to right, by their keys in a share.
local COLUMNS = {
    { key = "sys", word = "SYS", colour = COLOURS.SYS },
    { key = "eng", word = "ENG", colour = COLOURS.ENG },
    { key = "wep", word = "WEP", colour = COLOURS.WEP },
}
local RUNNER_COLUMN = 2

-- Layout (section 7.1): 96 by 82.
local PIPS = 6
local PIP_WIDTH, PIP_HEIGHT, PIP_GAP = 20, 7, 2
local COLUMN_GAP, PADDING, WORD_HEIGHT = 10, 8, 14
local HOLLOW_INSET = 2
local OUTLINE_MARGIN, OUTLINE_THICKNESS = 3, 2
local COLUMN_HEIGHT = PIPS * PIP_HEIGHT + (PIPS - 1) * PIP_GAP
local WIDTH = PADDING * 2 + #COLUMNS * PIP_WIDTH + (#COLUMNS - 1) * COLUMN_GAP
local HEIGHT = PADDING * 2 + COLUMN_HEIGHT + WORD_HEIGHT

-- What the preview shows: a run, with nothing else the matter.
local SAMPLE_ROW = FightWatch.ROW.RUNNING

-- GetCenter's two answers.
local CENTRE = { 1, "number", 2, "number" }

local state = {
    enabled = false,
    chrome = nil,
    -- Lit pips by column and place, from the bottom; the smaller ones that make ENG's hollow; and the outlines.
    pips = {},
    hollows = {},
    outlines = {},
    -- What the pips were last drawn as, { sys, eng, wep, bright, hollow }, or nil: nothing is written twice.
    drawn = nil,
    -- The fight the gauge was last shown for, so that each is counted once.
    fight = nil,
    -- While the preview has the gauge, no fight is drawn on it.
    sampling = false,
    dragging = false,
    settings = { scale = 1, offsetX = 0, offsetY = -140 },
    counters = {},
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

-- Building (section 7.1) --------------------------------------------------------------------------------------

local function columnLeft(column)
    return PADDING + (column - 1) * (PIP_WIDTH + COLUMN_GAP)
end

local function newPip(frame, layer, column, place, inset)
    local pip = frame:CreateTexture(nil, layer)
    pip:SetWidth(PIP_WIDTH - inset * 2)
    pip:SetHeight(PIP_HEIGHT - inset * 2)
    pip:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", columnLeft(column) + inset,
        PADDING + WORD_HEIGHT + (place - 1) * (PIP_HEIGHT + PIP_GAP) + inset)
    return pip
end

-- A frame of our own round ENG's column: four thin edges, and no mouse. It is a frame and not textures, so that one
-- alpha lights all four.
local function newOutline(frame)
    local outline = CreateFrame("Frame", nil, frame)
    outline:EnableMouse(false)
    outline:SetWidth(PIP_WIDTH + OUTLINE_MARGIN * 2)
    outline:SetHeight(COLUMN_HEIGHT + OUTLINE_MARGIN * 2)
    outline:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", columnLeft(RUNNER_COLUMN) - OUTLINE_MARGIN,
        PADDING + WORD_HEIGHT - OUTLINE_MARGIN)
    for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" },
            { "TOPRIGHT", "BOTTOMRIGHT" } }) do
        local edge = outline:CreateTexture(nil, "OVERLAY")
        edge:SetColorTexture(COLOURS.BREAK[1], COLOURS.BREAK[2], COLOURS.BREAK[3], 1)
        edge:SetWidth(OUTLINE_THICKNESS)
        edge:SetHeight(OUTLINE_THICKNESS)
        edge:SetPoint(side[1], outline, side[1], 0, 0)
        edge:SetPoint(side[2], outline, side[2], 0, 0)
    end
    outline:SetAlpha(0)
    outline:Show()
    return outline
end

local function build()
    if state.chrome then
        return
    end
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonPostureGauge",
        width = WIDTH,
        height = HEIGHT,
        strata = "MEDIUM",
        ownerKey = "posturegauge",
        ownerLabel = "the posture gauge",
    })
    local frame = chrome.frame
    for column, spec in ipairs(COLUMNS) do
        state.pips[column] = {}
        for place = 1, PIPS do
            Look.Fill(newPip(frame, "BORDER", column, place, 0), "TrackFill")
            local pip = newPip(frame, "ARTWORK", column, place, 0)
            pip:SetColorTexture(spec.colour[1], spec.colour[2], spec.colour[3], 1)
            pip:Hide()
            state.pips[column][place] = pip
        end
        local word = frame:CreateFontString(nil, "OVERLAY", FONT)
        word:SetPoint("BOTTOM", frame, "BOTTOMLEFT", columnLeft(column) + PIP_WIDTH / 2, PADDING - 1)
        word:SetText(spec.word)
        Look.Ink(word, "LabelInk")
    end
    for place = 1, PIPS do
        local hollow = newPip(frame, "OVERLAY", RUNNER_COLUMN, place, HOLLOW_INSET)
        Look.Fill(hollow, "TrackFill")
        hollow:Hide()
        state.hollows[place] = hollow
    end
    for index = 1, ns.GAUGE_OUTLINES do
        state.outlines[index] = newOutline(frame)
    end
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    state.chrome = chrome
end

-- Drawing (section 7.2) ----------------------------------------------------------------------------------------

local function setShown(region, shown)
    if shown then
        region:Show()
    else
        region:Hide()
    end
end

-- Lights a share's pips from the bottom: solid, or dim where nothing calls for care; ENG's hollow when asked.
-- post: nothing is written when it is what was last drawn
local function drawShare(share, bright, hollow)
    local drawn = state.drawn
    if drawn and drawn.sys == share.sys and drawn.eng == share.eng and drawn.wep == share.wep
            and drawn.bright == bright and drawn.hollow == hollow then
        return
    end
    for column, spec in ipairs(COLUMNS) do
        for place = 1, PIPS do
            local pip = state.pips[column][place]
            pip:SetAlpha(bright and 1 or ns.GAUGE_DIM)
            setShown(pip, place <= share[spec.key])
        end
    end
    for place = 1, PIPS do
        setShown(state.hollows[place], hollow and place <= share.eng)
    end
    state.drawn = { sys = share.sys, eng = share.eng, wep = share.wep, bright = bright, hollow = hollow }
end

local function darkenOutlines(from)
    for index = from, ns.GAUGE_OUTLINES do
        state.outlines[index]:SetAlpha(0)
    end
end

-- Hands each mob on the player that may run, and does not yet, to an outline of ENG's, lit by the game at its hidden
-- health.
-- post: every outline left is dark, and so is one whose draw was refused; all are without a break curve
local function warnOfBreak(fight)
    local curve, used = FightWatch.BreakCurve(), 0
    if curve then
        for _, attacker in pairs(fight.mobs) do
            if attacker.onPlayer and attacker.token and attacker.mayRun and not attacker.running then
                if used >= ns.GAUGE_OUTLINES then
                    bump("outlinesShort")
                    break
                end
                used = used + 1
                local outline = state.outlines[used]
                local outcome, detail = ClientRead.Pass(outline.SetAlpha, outline, nil, 1, _G.UnitHealthPercent,
                    attacker.token, true, curve)
                if outcome ~= SHOWN then
                    outline:SetAlpha(0)
                    bump("drawsRefused")
                    ns.Log.Once("posturegauge:draw", format(
                        "the client would not light the posture gauge's warning (%s), so it stays dark", tostring(detail)))
                end
            end
        end
    end
    darkenOutlines(used + 1)
end

-- Its place (section 7.3) ------------------------------------------------------------------------------------------

local function place()
    ns.PanelChrome.Place(state.chrome.frame, _G.UIParent, "CENTER", "CENTER", state.settings)
end

-- Keeps one offset: whole, within the setting's bounds, which the store would otherwise refuse, and shown by the
-- settings window's slider.
local function keepOffset(key, offset)
    local bounds = ns.ConfigSchema.For(FEATURE_ID, key)
    offset = max(bounds.minimum, min(bounds.maximum, floor(offset + 0.5)))
    if ns.ConfigStore.Set(FEATURE_ID, key, offset) then
        state.settings[key] = offset
        if ns.SettingsWindow then
            ns.SettingsWindow.Reflect(FEATURE_ID, key)
        end
    end
end

-- Keeps where the gauge was dropped, as its centre's distance from the screen's. A scaled frame gives its centre in its
-- own units (premise SCALED-FRAME-CENTRE), so it is multiplied by the size the gauge was placed with. That is our
-- setting; the frame's own GetScale can be hidden.
local function keepPlace()
    local frame, screen = state.chrome.frame, _G.UIParent
    local kind, x, y = ClientRead.CallSelected(frame.GetCenter, CENTRE, frame)
    local screenKind, screenX, screenY = ClientRead.CallSelected(screen.GetCenter, CENTRE, screen)
    if kind ~= PLAIN or screenKind ~= PLAIN then
        bump("positionUnread")
        ns.Log.Once("posturegauge:position",
            "the posture gauge could not read where it was dropped, so it goes back to where it was")
        return
    end
    keepOffset("offsetX", x * state.settings.scale - screenX)
    keepOffset("offsetY", y * state.settings.scale - screenY)
end

-- Ends a move, and puts the gauge where its settings say: where it was dropped, or, when the move was cut short, where
-- it was. Told that it is not placed by the user, the client saves no place of its own.
local function endDrag(dropped)
    local frame = state.chrome.frame
    state.dragging = false
    frame:StopMovingOrSizing()
    frame:SetUserPlaced(false)
    if dropped then
        keepPlace()
    end
    place()
end

local function onDragStart(frame)
    state.dragging = true
    frame:StartMoving()
end

-- A move that was cut short by a fight has ended already, and its late drop does nothing.
local function onDragStop()
    if state.dragging then
        endDrag(true)
    end
end

-- The fight ----------------------------------------------------------------------------------------------------------

local function hide()
    darkenOutlines(1)
    state.chrome.frame:Hide()
    state.drawn = nil
end

local function onSwept(fight)
    if state.sampling then
        return
    end
    local calm = fight.row == FightWatch.ROW.PULLED and fight.mana ~= PaladinKit.MANA.LOW
    drawShare(fight.share, not calm, fight.answer == PaladinKit.ANSWER.NONE)
    warnOfBreak(fight)
    state.chrome.frame:Show()
    if state.fight ~= fight then
        state.fight = fight
        bump("fightsShown")
    end
end

local function onEnded()
    state.fight = nil
    if not state.sampling then
        hide()
    end
end

-- The preview's (section 7.3): the gauge with a runner, its warning lit, to be dragged into place. Answers the rows
-- drawn.
local function showSample()
    state.sampling = true
    drawShare(ns.POSTURE_TABLE[SAMPLE_ROW].normal, true, false)
    darkenOutlines(2)
    state.outlines[1]:SetAlpha(1)
    state.chrome.frame:EnableMouse(true)
    state.chrome.frame:Show()
    return 1
end

-- A fight under way is drawn again at its next look.
local function clearSample()
    state.sampling = false
    state.chrome.frame:EnableMouse(false)
    if state.dragging then
        endDrag(false)
    end
    hide()
end

-- Lifecycle ------------------------------------------------------------------------------------------------------------

local function readSettings(config)
    for key in pairs(state.settings) do
        state.settings[key] = config.settings[key]
    end
end

local function enable(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local isPaladin, reason = PaladinKit.IsPaladin()
    if not isPaladin then
        return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    readSettings(config)
    build()
    state.chrome.frame:SetScript("OnDragStart", onDragStart)
    state.chrome.frame:SetScript("OnDragStop", onDragStop)
    place()
    local following, refusal = FightWatch.Follow(FEATURE_ID, { swept = onSwept, ended = onEnded })
    if not following then
        ns.Log.Once("posturegauge:off", "the posture gauge is off: " .. refusal)
        return nil, refusal, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    ns.Preview.Register({
        panelId = PANEL_ID,
        raiseTarget = state.chrome.frame,
        baseStrata = state.chrome.baseStrata,
        show = showSample,
        clear = clearSample,
    })
    state.enabled = true
    return true
end

-- Also after an enable that failed, which may have built nothing. The preview lets go first, which clears a sample.
local function disable()
    state.enabled = false
    ns.Preview.Unregister(PANEL_ID)
    FightWatch.Release(FEATURE_ID)
    state.fight = nil
    if state.chrome then
        hide()
    end
end

local function onConfigChanged(config)
    readSettings(config)
    place()
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Combat posture gauge",
    shortLabel = "Posture gauge",
    description = "Six pips by your character in a fight: SYS for defence, ENG for a runner, WEP for offence. They move when a mob joins, when one runs, and when you are low on mana. For paladins, outdoors, with enemy nameplates on. Drag it with the mouse while the windows show for adjusting.",
    settingsPage = ns.SETTINGS_PAGE.COMBAT,
    settingsOrder = 50,
    settings = {
        scale = 1,
        offsetX = 0,
        offsetY = -140,
    },
    schema = {
        scale = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Size", order = 1, unit = ns.ConfigSchema.UNIT.FRACTION,
            minimum = 0.5, maximum = 2, step = 0.05,
        },
        offsetX = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Place, left and right", order = 2,
            unit = ns.ConfigSchema.UNIT.PIXELS, minimum = -1500, maximum = 1500, step = 1,
            description = "From the middle of the screen.",
        },
        offsetY = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Place, up and down", order = 3,
            unit = ns.ConfigSchema.UNIT.PIXELS, minimum = -700, maximum = 700, step = 1,
            description = "From the middle of the screen.",
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

ns.PostureGauge = {
    COUNTER_NAMES = COUNTER_NAMES,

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
            frame = state.chrome and state.chrome.frame or nil,
            pips = state.pips,
            hollows = state.hollows,
            outlines = state.outlines,
            drawn = state.drawn,
            sampling = state.sampling,
            dragging = state.dragging,
            settings = state.settings,
            counters = state.counters,
        }
    end,
}
