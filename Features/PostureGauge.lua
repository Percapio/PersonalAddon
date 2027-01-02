-- Features/PostureGauge.lua
-- In a fight outdoors, near your character: two columns, ATK and DEF, that share six bars. DEF is how much of what you can
-- take the fight asks for. Past that the whole gauge says RUN, with the name of an escape that is ready under it
-- (Architecture/20270101-Phase33.md section 7; 20270101-Phase32.md section 7). For paladins.
--
-- A STYLE, NEVER MANA (Architecture/PROJECT.md, S27). The bars come from the score of who is on you over what you have
-- left, which Core/FightWatch.lua has by the time it calls; this feature draws it.
--
-- YOUR HEALTH MOVES BARS, AND NEVER BRINGS RUN (D14). It is secret, so the game lights a bar of DEF by it, and darkens the
-- bar of ATK that gives way, each from a curve of one step. Our code never learns which bars are so lit, and could not keep
-- a RUN by health from flickering.
--
-- RUN SWITCHES IN ONE STEP, and then stands still (D3; PROJECT.md, S32): no flash, blink, fade or sound. It is advice to
-- leave, and is about no mob that runs.
--
-- The gauge is ours, under UIParent. It takes the mouse in the preview alone, where it can be dragged; in a fight it is
-- click-through (README rule 6). Out of a fight its place is the trinket box's and the Fight log button's, by
-- Core/RestPlace.lua, which stands the gauge as well. Grouped with the other combat windows it stands on the threat panel,
-- and cannot be dragged (20270101-Patch09.md section 7).

local ADDON_NAME, ns = ...

local FEATURE_ID = "postureGauge"

local pairs, ipairs, tostring, format, concat = pairs, ipairs, tostring, string.format, table.concat
local floor, max, min = math.floor, math.max, math.min

local ClientRead = ns.ClientRead
local PLAIN, SHOWN = ClientRead.PLAIN, ClientRead.SHOWN
local FightWatch, PaladinKit, RestPlace, Look = ns.FightWatch, ns.PaladinKit, ns.RestPlace, ns.Look

local PANEL_ID = ns.PREVIEW_PANEL.POSTURE_GAUGE
local COLOURS, BARS = ns.GAUGE_COLOURS, ns.DEFENCE_BARS
local FONT, RUN_FONT = "GameFontHighlightSmall", "GameFontNormalHuge4"

local COUNTER_NAMES = { "fightsShown", "runsShown", "drawsRefused", "positionUnread" }

-- The two columns, left to right.
local ATTACK, DEFENCE = "ATK", "DEF"
local COLUMNS = { { word = ATTACK, colour = COLOURS.ATK }, { word = DEFENCE, colour = COLOURS.DEF } }

-- Layout (section 7.1), within GAUGE_WIDTH by GAUGE_HEIGHT.
local BAR_WIDTH, BAR_HEIGHT, BAR_GAP = 36, 7, 2
local COLUMN_GAP, PADDING, WORD_HEIGHT = 8, 8, 14
-- RUN (section 7.3): how far it reaches past the gauge on every side, its edge, its word's size, how far the word moves up
-- for an escape's name under it, and where that name begins, from RUN's middle.
local RUN_MARGIN, RUN_EDGE, RUN_SCALE = 3, 5, 1.4
local RUN_LIFT, ESCAPE_TOP, ESCAPE_WIDTH, ESCAPE_LINES = 13, -9, 84, 2

-- Who has the gauge in place of a fight: the preview, or a look at RUN.
local SAMPLE = { PREVIEW = "Preview", BAILOUT = "Bailout" }
-- What the preview shows: half of each.
local PREVIEW_BARS = 3

-- GetCenter's two answers.
local CENTRE = { 1, "number", 2, "number" }

local state = {
    enabled = false,
    chrome = nil,
    -- The bars lit and dark by column and place, from the bottom, on a frame of their own; RUN's frame and its texts.
    face = nil,
    bars = { [ATTACK] = {}, [DEFENCE] = {} },
    run = nil,
    -- By place, for the bars the player's health can light: DEF's curve, and that of the bar of ATK which gives way.
    -- Empty before they are made, and where one could not be.
    lights = {},
    yields = {},
    -- Whether RUN shows, and the escape under it.
    running = false,
    escape = nil,
    -- The fight the gauge was last shown for, so that each is counted once.
    fight = nil,
    -- While a sample has the gauge, no fight is drawn on it. The generation goes up as one begins or ends.
    sample = nil,
    sampleGeneration = 0,
    dragging = false,
    settings = { fullLimit = ns.FULL_LIMIT, scale = 1, offsetX = 0, offsetY = -140 },
    counters = {},
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

-- Building (section 7.1) --------------------------------------------------------------------------------------

local function columnLeft(column)
    return PADDING + (column - 1) * (BAR_WIDTH + COLUMN_GAP)
end

local function newBar(parent, layer, column, place)
    local bar = parent:CreateTexture(nil, layer)
    bar:SetWidth(BAR_WIDTH)
    bar:SetHeight(BAR_HEIGHT)
    bar:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", columnLeft(column),
        PADDING + WORD_HEIGHT + (place - 1) * (BAR_HEIGHT + BAR_GAP))
    return bar
end

local function plainTexture(parent, layer, inset, red, green, blue)
    local texture = parent:CreateTexture(nil, layer)
    texture:SetPoint("TOPLEFT", parent, "TOPLEFT", inset, -inset)
    texture:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -inset, inset)
    texture:SetColorTexture(red, green, blue, 1)
    return texture
end

-- RUN over the whole gauge and its border (section 7.3): a white edge, the red, the word, and an escape's name. It is two
-- frames deep in the gauge, and so above the bars, whose frame is one deep. No mouse, no script, no animation.
local function newRun(frame)
    local above = CreateFrame("Frame", nil, frame)
    above:SetPoint("TOPLEFT", frame, "TOPLEFT", -RUN_MARGIN, RUN_MARGIN)
    above:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", RUN_MARGIN, -RUN_MARGIN)
    above:EnableMouse(false)
    above:Show()
    local cover = CreateFrame("Frame", nil, above)
    cover:SetAllPoints(above)
    cover:EnableMouse(false)
    plainTexture(cover, "BACKGROUND", 0, 1, 1, 1)
    plainTexture(cover, "BORDER", RUN_EDGE, COLOURS.RUN[1], COLOURS.RUN[2], COLOURS.RUN[3])
    -- A frame of its own for the word, so that its scale is the word's alone.
    local large = CreateFrame("Frame", nil, cover)
    large:SetAllPoints(cover)
    large:EnableMouse(false)
    large:SetScale(RUN_SCALE)
    large:Show()
    local word = large:CreateFontString(nil, "OVERLAY", RUN_FONT)
    word:SetText("RUN")
    word:SetTextColor(1, 1, 1)
    local escape = cover:CreateFontString(nil, "OVERLAY", FONT)
    escape:SetPoint("TOP", cover, "CENTER", 0, ESCAPE_TOP)
    escape:SetWidth(ESCAPE_WIDTH)
    escape:SetJustifyH("CENTER")
    escape:SetWordWrap(true)
    escape:SetMaxLines(ESCAPE_LINES)
    escape:SetTextColor(1, 1, 1)
    cover:Hide()
    return { frame = cover, large = large, word = word, escape = escape }
end

local function build()
    if state.chrome then
        return
    end
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonPostureGauge",
        width = ns.GAUGE_WIDTH,
        height = ns.GAUGE_HEIGHT,
        strata = "MEDIUM",
        ownerKey = "posturegauge",
        ownerLabel = "the posture gauge",
    })
    local frame = chrome.frame
    local face = CreateFrame("Frame", nil, frame)
    face:SetAllPoints(frame)
    face:EnableMouse(false)
    face:Show()
    for column, spec in ipairs(COLUMNS) do
        for place = 1, BARS do
            Look.Fill(newBar(frame, "ARTWORK", column, place), "TrackFill")
            local bar = newBar(face, "ARTWORK", column, place)
            bar:SetColorTexture(spec.colour[1], spec.colour[2], spec.colour[3], 1)
            bar:SetAlpha(0)
            state.bars[spec.word][place] = bar
        end
        local word = frame:CreateFontString(nil, "OVERLAY", FONT)
        word:SetPoint("BOTTOM", frame, "BOTTOMLEFT", columnLeft(column) + BAR_WIDTH / 2, PADDING - 1)
        word:SetText(spec.word)
        Look.Ink(word, "LabelInk")
    end
    for place, health in ipairs(ns.HEALTH_BARS) do
        state.lights[place], state.yields[place] = FightWatch.StepCurve(health, 1, 0), FightWatch.StepCurve(health, 0, 1)
    end
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    state.chrome, state.face, state.run = chrome, face, newRun(frame)
end

-- The bars (section 7.2) ------------------------------------------------------------------------------------------

-- Hands the player's hidden health to a bar, through a curve. Returns why not, when the client would not take it or there
-- is no curve: then the bar is as at full health.
local function lightByHealth(bar, curve, atFullHealth)
    if not curve then
        bar:SetAlpha(atFullHealth)
        return "no curve"
    end
    local outcome, detail = ClientRead.Pass(bar.SetAlpha, bar, nil, 1, _G.UnitHealthPercent, "player", true, curve)
    if outcome == SHOWN then
        return nil
    end
    bar:SetAlpha(atFullHealth)
    return tostring(detail or outcome)
end

-- Draws the two columns.
-- post: DEF's lowest bars are solid, as many as asked for, and as many of ATK's highest are dark. With byHealth each bar
--       of DEF above those, but for the sixth, is the game's to light, at or under HEALTH_BARS of its place, and the bar
--       of ATK that gives way to it is the game's to darken there. Every other bar is as at full health. A draw that is
--       refused is counted once a look, and said once
local function drawBars(asked, byHealth)
    local refusal = nil
    for place = 1, BARS do
        local defence, attack = state.bars[DEFENCE][place], state.bars[ATTACK][BARS + 1 - place]
        if place <= asked then
            defence:SetAlpha(1)
            attack:SetAlpha(0)
        elseif byHealth and ns.HEALTH_BARS[place] then
            refusal = lightByHealth(defence, state.lights[place], 0) or refusal
            refusal = lightByHealth(attack, state.yields[place], 1) or refusal
        else
            defence:SetAlpha(0)
            attack:SetAlpha(1)
        end
    end
    if refusal then
        bump("drawsRefused")
        ns.Log.Once("posturegauge:draw", format(
            "the client would not light the posture gauge by your health (%s), so its bars are the fight's alone", refusal))
    end
end

-- RUN (section 7.3) --------------------------------------------------------------------------------------------------

local function hideRun()
    state.running = false
    state.run.frame:Hide()
end

-- Shows RUN with the name of an escape under it, or alone in the middle without one.
local function showRun(escape)
    local run = state.run
    if not state.running or state.escape ~= escape then
        state.escape = escape
        run.word:ClearAllPoints()
        run.word:SetPoint("CENTER", run.large, "CENTER", 0, escape and RUN_LIFT / RUN_SCALE or 0)
        run.escape:SetText(escape or "")
    end
    state.running = true
    run.frame:Show()
end

-- Its place (section 7.4) --------------------------------------------------------------------------------------------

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

-- Ends a move, and has the gauge stood where its settings say: where it was dropped, or, when the move was cut short,
-- where it was. Told that it is not placed by the user, the client saves no place of its own.
local function endDrag(dropped)
    local frame = state.chrome.frame
    state.dragging = false
    frame:StopMovingOrSizing()
    frame:SetUserPlaced(false)
    if dropped then
        keepPlace()
    end
    RestPlace.StandAnew(FEATURE_ID)
    RestPlace.Arrange()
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
    hideRun()
    state.chrome.frame:Hide()
end

local function onSwept(fight)
    if state.sample then
        return
    end
    local calm = fight.bars == 0 and fight.mana ~= PaladinKit.MANA.LOW
    state.face:SetAlpha(calm and ns.GAUGE_DIM or 1)
    drawBars(fight.bars, true)
    if fight.bailout then
        if not state.running then
            bump("runsShown")
        end
        showRun(fight.readiness.escape)
    else
        hideRun()
    end
    state.chrome.frame:Show()
    if state.fight ~= fight then
        state.fight = fight
        bump("fightsShown")
    end
end

local function onEnded()
    state.fight = nil
    if not state.sample then
        hide()
    end
end

-- Samples (section 7.4) ------------------------------------------------------------------------------------------------

-- Takes the gauge, and its place, for a sample. One that showed before has no more say in when it ends.
local function beginSample(sample)
    state.sample = sample
    state.sampleGeneration = state.sampleGeneration + 1
    hideRun()
    state.face:SetAlpha(1)
    RestPlace.SetSample(true)
end

-- Gives both back. A fight under way is drawn again at its next look.
local function endSample()
    state.sample = nil
    state.sampleGeneration = state.sampleGeneration + 1
    hide()
    RestPlace.SetSample(false)
end

-- In the preview the gauge can be dragged, unless it stands where the group does.
local function takeMouse()
    state.chrome.frame:EnableMouse(not RestPlace.IsGrouped())
end

-- The preview's: half of each column, to be dragged into place. Answers the rows drawn.
local function showPreview()
    beginSample(SAMPLE.PREVIEW)
    drawBars(PREVIEW_BARS, false)
    takeMouse()
    state.chrome.frame:Show()
    return 1
end

local function clearPreview()
    state.chrome.frame:EnableMouse(false)
    if state.dragging then
        endDrag(false)
    end
    if state.sample == SAMPLE.PREVIEW then
        endSample()
    end
end

-- The windows became one group, or are none any more, while the preview may show: a move under way ends where the gauge
-- stood before it.
local function onRegrouped()
    if state.sample ~= SAMPLE.PREVIEW then
        return
    end
    if state.dragging then
        endDrag(false)
    end
    takeMouse()
end

-- RUN for a few seconds, so that it can be looked at without a lost fight; asked for again, its seconds start over.
-- post: true; or nil and why not. No counter moves
local function showBailoutSample()
    if not state.enabled then
        return nil, "the posture gauge is off"
    elseif RestPlace.IsFighting() then
        return nil, "you are in a fight"
    elseif state.sample == SAMPLE.PREVIEW then
        return nil, "the windows are showing for adjusting"
    elseif not ClientRead.Available(C_Timer.After) then
        return nil, "this client has no timer to end it by"
    end
    beginSample(SAMPLE.BAILOUT)
    local generation = state.sampleGeneration
    drawBars(BARS, false)
    showRun(PaladinKit.EscapeNow(GetTime()))
    state.chrome.frame:Show()
    C_Timer.After(ns.BAILOUT_SAMPLE_SECONDS, function()
        if generation ~= state.sampleGeneration then
            return
        end
        local ok, err = ns.Isolation.Call(endSample)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised ending RUN's sample", err)
        end
    end)
    return true
end

-- The place changed hands (section 10.1), inside the client's own event. A fight takes the gauge from a look at RUN, in an
-- instance too, where no look of the watch's would. And what is left of a fight goes before the boxes come.
local function onPlaceChanged(_, fighting)
    if fighting then
        if state.sample == SAMPLE.BAILOUT then
            endSample()
        end
    elseif not state.sample then
        hide()
    end
end

-- Lifecycle ------------------------------------------------------------------------------------------------------------

local function readSettings(config)
    for key in pairs(state.settings) do
        state.settings[key] = config.settings[key]
    end
end

local function unavailable(reason)
    ns.Log.Once("posturegauge:off", "the posture gauge is off: " .. reason)
    return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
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
    local following, refusal = FightWatch.Follow(FEATURE_ID, { swept = onSwept, ended = onEnded })
    if not following then
        return unavailable(refusal)
    end
    local joined
    joined, refusal = RestPlace.Join({
        featureId = FEATURE_ID, gauge = state.chrome.frame, changed = onPlaceChanged, regrouped = onRegrouped,
    })
    if not joined then
        return unavailable(refusal)
    end
    ns.Preview.Register({
        panelId = PANEL_ID,
        raiseTarget = state.chrome.frame,
        baseStrata = state.chrome.baseStrata,
        show = showPreview,
        clear = clearPreview,
    })
    state.enabled = true
    return true
end

-- Also after an enable that failed, which may have built nothing. The preview lets go first, which clears its sample; a
-- look at RUN ends here, so that the boxes have their place back.
local function disable()
    state.enabled = false
    ns.Preview.Unregister(PANEL_ID)
    FightWatch.Release(FEATURE_ID)
    state.fight = nil
    if state.chrome then
        endSample()
    end
    RestPlace.Leave(FEATURE_ID)
end

-- The gauge and the boxes stand at the same place, so they all follow at once; and so do the panels under them, when the
-- windows are grouped or no longer are.
local function onConfigChanged(config)
    readSettings(config)
    RestPlace.Arrange()
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Combat posture gauge",
    shortLabel = "Posture gauge",
    description = "ATK and DEF share six bars by your character in a fight. DEF grows with what is on you, as your health falls and as your tools are spent. More than you can take, and the gauge says RUN. For paladins, outdoors, with enemy nameplates on. Drag it while the windows show for adjusting.",
    settingsPage = ns.SETTINGS_PAGE.COMBAT,
    settingsOrder = 50,
    settings = {
        fullLimit = ns.FULL_LIMIT,
        grouped = false,
        scale = 1,
        offsetX = 0,
        offsetY = -140,
    },
    schema = {
        fullLimit = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Melee elites you can take", order = 1,
            unit = ns.ConfigSchema.UNIT.PLAIN, minimum = 1, maximum = 12, step = 0.5,
            description = "Of your own level, at once, with everything ready. RUN comes above it.",
        },
        grouped = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Group the combat windows", order = 2,
            description = "In a fight the gauge stands on the threat panel. Out of one the Fight log button stands on the damage breakdown or the flight countdown, and your trinkets on that. All of it then stands where the damage breakdown is, and the two sliders below do nothing.",
        },
        scale = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Size", order = 3, unit = ns.ConfigSchema.UNIT.FRACTION,
            minimum = 0.5, maximum = 2, step = 0.05,
        },
        offsetX = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Place, left and right", order = 4,
            unit = ns.ConfigSchema.UNIT.PIXELS, place = true, minimum = -1500, maximum = 1500, step = 1,
            description = "From the middle of the screen. The trinket box and the Fight log button stand there out of combat. Not used while the windows are grouped.",
        },
        offsetY = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Place, up and down", order = 5,
            unit = ns.ConfigSchema.UNIT.PIXELS, place = true, minimum = -700, maximum = 700, step = 1,
            description = "From the middle of the screen. The trinket box and the Fight log button stand there out of combat. Not used while the windows are grouped.",
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

ns.PostureGauge = {
    COUNTER_NAMES = COUNTER_NAMES,

    -- /pa gauge run (section 14). True; or nil and why RUN cannot be shown now.
    ShowBailoutSample = showBailoutSample,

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
            face = state.face,
            bars = state.bars,
            run = state.run,
            running = state.running,
            sample = state.sample,
            dragging = state.dragging,
            settings = state.settings,
            counters = state.counters,
        }
    end,
}
