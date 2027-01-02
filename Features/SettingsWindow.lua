-- Features/SettingsWindow.lua
-- Phase 24 (Architecture/20261205-Phase24.md): PersonalAddon's settings in a window of its
-- own, after Patch 04 took the pages out of Blizzard's Options (PROJECT.md S9).
--
-- Since Phase 31 (Architecture/20261230-Phase31.md section 7) it has a list on the left, as the
-- game's Options has: every public feature under its group, with its on/off box, and a page for
-- each. The preview's toggle and the page's reset stand in a footer that does not scroll. Settings
-- go back to their defaults one by one, by the page, or all at once, and only the last turns
-- features on or off (PROJECT.md S24). A section number below is Phase 24's unless it says Phase 31.
--
-- Every frame here is ours, made once at enable under UIParent through our own frames, so the
-- pad cursor never collects one (premise PAD-NAV-PANEL-DESCENDANTS-ONLY) and a click moves no
-- pad state (PAD-MOUSE-FOCUS-MANAGED-ONLY). No frame carries an enter or leave script, which is
-- why descriptions sit under their labels instead of in tooltips (section 3.4). Nothing of ours
-- is handed to Blizzard code: no Settings control, menu, colour picker or dialog.
--
-- A change is stored at once and applied a frame later through the WorkQueue, coalesced per
-- setting, through the same path as /pa set (section 4.1). Values are tracked rather than read
-- back from the widgets, and every secret-capable read goes through ClientRead (section 6).
--
-- A number that says where something stands has a button at each end of its slider, which moves it
-- by one pixel of the screen, and goes on while it is held (Architecture/20270101-Patch09.md
-- section 6). A place can have a decimal then; the slider stays with whole units.

local ADDON_NAME, ns = ...

local FEATURE_ID = "settingsWindow"

local format, floor, ceil, tostring, type, pairs, ipairs = string.format, math.floor, math.ceil, tostring, type, pairs, ipairs
local min, max, abs = math.min, math.max, math.abs

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local PAGE = ns.SETTINGS_PAGE
local KIND = ns.ConfigSchema.KIND
local UNIT = ns.ConfigSchema.UNIT
local STEP = ns.WorkQueue.STEP
local Look = ns.Look
local BUTTON = Look.STATE

-- Guarded by premises GUILD-LABEL-FONT-TEMPLATE (audit finding 8) and COUNTDOWN-TIME-FONT.
local FONT, TITLE_FONT = "GameFontHighlightSmall", "GameFontHighlightLarge"

-- The page that opens first and when the last one is gone. "Reset everything" is on it.
local FIRST_PAGE = "appearance"
-- What a click on that button arms; a page's button arms the page's feature id.
local EVERYTHING = "everything"

local UNIT_SUFFIX = { [UNIT.PIXELS] = " (px)", [UNIT.FRACTION] = " (%)" }

local TARGET = { SWITCH = "Switch", KEY = "Key", PREVIEW = "Preview" }
local SHOW = {
    CHECKBOX = "Checkbox", CHOICE = "ChoiceCheckbox", SLIDER = "Slider",
    PERCENT = "PercentSlider", COLOUR = "ColourRow",
}
local ROW = {
    TITLE = "Title", GROUP = "GroupHeader", CONTROL = "ControlRow", NOTE = "Note", EVERYTHING = "ResetEverything",
}
local ORIGIN = { LAUNCHER = "Launcher", COMMAND = "Command" }
local ANCHOR = { ABOVE_SKILLS = "AboveSkills", AT_ORIGIN = "AtOrigin", HIDDEN = "Hidden" }
local HIDDEN = { DISABLED = "Disabled", SETTING_OFF = "SettingOff", BAG_CLOSED = "BagClosed", NO_BAG = "NoBag" }
local OUTCOME = { ACCEPTED = "Accepted", REFUSED = "Refused", UNREADABLE = "Unreadable" }
local RESET = { NOTHING = "NothingToDo", ARMED = "Armed", DONE = "Done" }
-- Which way a button for one pixel moves a place, right and up being more, and what came of it.
local TOWARDS = { LESS = "Less", MORE = "More" }
local NUDGE = { MOVED = "Moved", AT_BOUND = "AtBound", REFUSED = "Refused" }

local PREVIEW_VARIABLE = "preview.showAll"
local PREVIEW_LABEL = "Show all windows for adjusting"
local EVERYTHING_DESCRIPTION = "Every setting in this window, and which features are on."
    .. " Recorded prices, recipes and flight times stay."
local ARMED_LABEL = "Click again to reset"

-- Layout, in units (Phase 31 section 7.2).
local TITLE_HEIGHT, PADDING, BAR_WIDTH = 26, 8, 10
local LIST_WIDTH, LIST_ROW = ns.SETTINGS_LIST_WIDTH, ns.SETTINGS_LIST_ROW_HEIGHT
local LIST_GROUP_GAP = ns.SETTINGS_LIST_GROUP_GAP
local LIST_BOX_X, LIST_BOX_SIZE, LIST_NAME_X = 12, 12, 30
local FOOTER_HEIGHT, RESET_WIDTH = ns.SETTINGS_FOOTER_HEIGHT, ns.SETTINGS_RESET_WIDTH
-- The page's left edge, and its top.
local PAGE_LEFT, PAGE_TOP = 2 * PADDING + LIST_WIDTH + 4, TITLE_HEIGHT + 4
local PAGE_TITLE_HEIGHT, HEADER_HEIGHT, EVERYTHING_HEIGHT = 24, 18, 38
local BOX_SIZE, SLIDER_WIDTH, SWATCH_WIDTH, ROW_GAP = 14, 180, 44, 4
local SLIDER_HEIGHT = 12
-- A button for one pixel, its distance from the slider, and the bars its sign is drawn with.
local NUDGE_WIDTH, NUDGE_GAP, SIGN_LENGTH, SIGN_THICKNESS = 14, 3, 8, 2
local EDITOR_HEIGHT, EDITOR_ROW = 92, 22
local RESET_BUTTON_WIDTH, RESET_BUTTON_HEIGHT = 140, 20
-- An estimate of the small font's average glyph width, to size wrapped descriptions without
-- measuring them (GetStringHeight is secret-capable).
local GLYPH_WIDTH = 5.4
-- Two numbers closer than this are one setting's value: a control shows two decimals at most.
local SAME_VALUE_WITHIN = 0.005
-- A place this close to a whole one is that one: six pixels of five sixths of a unit are five.
local WHOLE_WITHIN = 0.001

local COUNTER_NAMES = {
    "opens", "launcherClicks", "applies", "appliesRefused", "coloursInvalid", "defaultsArmed",
    "defaultsReset", "settingReset", "queueRefused", "rowsSkipped", "positionUnread", "previewRefused",
    "nudged", "pixelUnread",
}

local state = {
    enabled = false,
    counters = nil,
    settings = { showLauncher = true, windowX = 0, windowY = 0, lastPage = FIRST_PAGE },
    built = false,
    window = nil,
    -- The list's groups in order, its entries by feature id, and the pages by feature id.
    groups = {},
    entries = {},
    pages = {},
    -- The open page's feature id.
    page = nil,
    windowShown = false,
    controls = {},
    controlCount = 0,
    skipped = {},
    pending = {},
    pendingOrder = {},
    flushJob = nil,
    reflecting = false,
    scrollGuard = false,
    scrollOffset = 0,
    -- A page's feature id or EVERYTHING, until the second click or the deadline.
    armed = nil,
    armedUntil = 0,
    armJob = nil,
    everythingButton = nil,
    -- The button for one pixel that is held: { record, towards, button, looks, ticker }.
    held = nil,
    editor = nil,
    launcher = nil,
    anchorKind = nil,
    anchorTarget = nil,
    bagShown = false,
    poll = nil,
    layoutJob = nil,
    generation = 0,
}

local function bump(name)
    if state.counters then
        ns.Diagnostics.Bump(state.counters, name)
    end
end

local function newText(parent, role, justify, font)
    local text = parent:CreateFontString(nil, "OVERLAY", font or FONT)
    Look.Ink(text, role)
    text:SetJustifyH(justify or "LEFT")
    return text
end

local function newFill(parent, layer, role)
    local texture = parent:CreateTexture(nil, layer)
    Look.Fill(texture, role)
    return texture
end

-- A swatch's colour is the setting itself, so it has no role in the look (Phase 31 decision D8).
local function paintSwatch(texture, red, green, blue)
    if texture.SetColorTexture then
        texture:SetColorTexture(red, green, blue, 1)
    else
        texture:SetTexture(red, green, blue, 1)
    end
end

-- A setting's name among the controls and the pending changes; without a key, the feature's switch.
local function variableFor(featureId, key)
    return featureId .. "." .. tostring(key or "enabled")
end

local function combinedBagShown()
    local bag = _G.ContainerFrameCombinedBags
    if not bag then
        return false
    end
    local kind, shown = ClientRead.Call(bag.IsShown, "boolean", bag)
    return kind == PLAIN and shown == true
end

local function knownGroup(group)
    for index = 1, #ns.SETTINGS_GROUP_ORDER do
        if ns.SETTINGS_GROUP_ORDER[index].page == group then
            return true
        end
    end
    return false
end

-- Groups, pages and rows (Phase 31 sections 7.3 and 7.4) -----------------------------------------

-- The public features by group, each group in its features' declared order (section 3.3's rule). A
-- feature that names no known group is under General, and it is said once.
local function entriesByGroup()
    local byGroup = {}
    local ids = ns.Registry.PublicIds()
    for index = 1, #ids do
        local featureId = ids[index]
        local group, position = ns.Registry.PlacementOf(featureId)
        if not knownGroup(group) then
            ns.Log.Once("window:unknownpage:" .. featureId, format(
                "%s names a settings group that does not exist (%s); it is listed under General",
                featureId, tostring(group)))
            group = PAGE.GENERAL
        end
        local features = byGroup[group] or {}
        byGroup[group] = features
        features[#features + 1] = { featureId = featureId, position = position }
    end
    for _, features in pairs(byGroup) do
        table.sort(features, function(left, right)
            if left.position ~= right.position then
                return left.position < right.position
            end
            return left.featureId < right.featureId
        end)
    end
    return byGroup
end

local function percent(value)
    return floor(value * 100 + 0.5)
end

-- How one curated key is shown: the pages' rules, kept (Phase 12 section 3).
local function presentationFor(declaration)
    if not declaration then
        return nil, "no schema"
    end
    local kind = declaration.kind
    if kind == KIND.TOGGLE then
        return { kind = SHOW.CHECKBOX }
    end
    if kind == KIND.NUMBER then
        if declaration.minimum and declaration.maximum and declaration.step then
            if declaration.unit == UNIT.FRACTION then
                return {
                    kind = SHOW.PERCENT,
                    minimum = percent(declaration.minimum),
                    maximum = percent(declaration.maximum),
                    step = percent(declaration.step),
                }
            end
            return {
                kind = SHOW.SLIDER,
                minimum = declaration.minimum,
                maximum = declaration.maximum,
                step = declaration.step,
                unit = declaration.unit,
                place = declaration.place,
            }
        end
        return nil, "a slider needs a minimum, a maximum and a step"
    end
    if kind == KIND.COLOUR then
        return { kind = SHOW.COLOUR }
    end
    if kind == KIND.CHOICE then
        local choices = declaration.choices or {}
        if #choices == 2 then
            return {
                kind = SHOW.CHOICE,
                offValue = choices[1].value,
                onValue = choices[2].value,
                label = choices[2].label or tostring(choices[2].value),
            }
        end
        return nil, format("%d choices; only two-value choices are shown", #choices)
    end
    return nil, "no control for kind " .. tostring(kind)
end

local function labelFor(declaration, presentation)
    if presentation.kind == SHOW.CHOICE then
        return presentation.label
    end
    return tostring(declaration.label) .. (UNIT_SUFFIX[declaration.unit] or "")
end

-- One feature's page, top to bottom: its title, then its curated settings in declared order, each
-- group's header before the group's first. A setting that cannot be shown is left out and recorded.
local function rowsForPage(featureId)
    local defaults = ns.Registry.Defaults(featureId) or {}
    local rows = { { kind = ROW.TITLE, label = defaults.label or featureId, description = defaults.description } }
    local currentGroup, controls = nil, 0
    local keys = ns.ConfigSchema.CuratedKeysInOrder(featureId)
    for index = 1, #keys do
        local key = keys[index]
        local declaration = ns.ConfigSchema.For(featureId, key)
        local presentation, why = presentationFor(declaration)
        if not presentation then
            state.skipped[#state.skipped + 1] = format("%s.%s (%s)", featureId, tostring(key), tostring(why))
            bump("rowsSkipped")
        else
            if declaration.group and declaration.group ~= currentGroup then
                currentGroup = declaration.group
                rows[#rows + 1] = {
                    kind = ROW.GROUP, label = declaration.group, description = declaration.groupDescription,
                }
            end
            rows[#rows + 1] = {
                kind = ROW.CONTROL, label = labelFor(declaration, presentation),
                description = declaration.description,
                binding = { featureId = featureId, key = key, target = TARGET.KEY },
                presentation = presentation,
            }
            controls = controls + 1
        end
    end
    if controls == 0 then
        rows[#rows + 1] = { kind = ROW.NOTE, label = "It has no other settings." }
    end
    if featureId == FIRST_PAGE then
        rows[#rows + 1] = { kind = ROW.EVERYTHING, label = "Reset everything", description = EVERYTHING_DESCRIPTION }
    end
    return rows
end

-- Forms: panel form is what a control shows, store form what the config store holds.
local function storeForm(record, panelValue)
    local presentation = record.presentation
    if presentation.kind == SHOW.CHOICE then
        if panelValue == true then
            return presentation.onValue
        end
        return presentation.offValue
    end
    if presentation.kind == SHOW.CHECKBOX then
        return panelValue == true
    end
    if presentation.kind == SHOW.PERCENT and type(panelValue) == "number" then
        return panelValue / 100
    end
    return panelValue
end

local function panelForm(record, stored)
    local presentation = record.presentation
    if presentation.kind == SHOW.CHOICE then
        return stored == presentation.onValue
    end
    if presentation.kind == SHOW.CHECKBOX then
        return stored == true
    end
    if presentation.kind == SHOW.PERCENT then
        return type(stored) == "number" and percent(stored) or presentation.minimum
    end
    if presentation.kind == SHOW.COLOUR then
        return type(stored) == "string" and stored:lower() or "ffffff"
    end
    return stored
end

local function snap(value, minimum, maximum, step)
    if type(value) ~= "number" then
        return minimum
    end
    local steps = floor((value - minimum) / step + 0.5)
    local snapped = minimum + steps * step
    -- Whole numbers stay whole; fractional steps keep two decimals, so 0.25 stays 0.25.
    if step >= 1 then
        snapped = floor(snapped + 0.5)
    else
        snapped = floor(snapped * 100 + 0.5) / 100
    end
    return max(minimum, min(maximum, snapped))
end

local function valueText(record, value)
    local presentation = record.presentation
    if type(value) ~= "number" then
        return ""
    end
    if presentation.kind == SHOW.PERCENT then
        return format("%d%%", value)
    end
    if presentation.step and presentation.step < 1 then
        return format("%.2f", value)
    end
    if presentation.place and value % 1 ~= 0 then
        return format("%.1f", value)
    end
    return format("%d", value)
end

-- The colour editor's arithmetic (section 4.6) --------------------------------------------------

-- Six hex digits, with or without a leading #, in either case; lower case out.
local function parseHex(text)
    if type(text) ~= "string" then
        return nil, "no text"
    end
    local trimmed = text:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed:sub(1, 1) == "#" then
        trimmed = trimmed:sub(2)
    end
    if #trimmed ~= 6 or trimmed:find("[^%x]") then
        return nil, "six hex digits, e.g. ff4040"
    end
    return trimmed:lower()
end

local function composeHex(red, green, blue)
    return format("%02x%02x%02x", red, green, blue)
end

local function channelsOf(hex)
    local red = tonumber(hex:sub(1, 2), 16) or 255
    local green = tonumber(hex:sub(3, 4), 16) or 255
    local blue = tonumber(hex:sub(5, 6), 16) or 255
    return red, green, blue
end

-- What has changed, and the two reset buttons (Phase 31 section 7.6) -----------------------------

local function storedDefault(record)
    local defaults = ns.Registry.Defaults(record.binding.featureId)
    return defaults and defaults.settings and defaults.settings[record.binding.key]
end

-- Whether a setting differs from its default, both as its control has them: a fraction in whole
-- percents. Two numbers are not compared bit by bit, since 0.09 can be stored as
-- 0.09000000000000001; nor by the slider's steps, since /pa set can store a value between two.
local function isChanged(record)
    if record.binding.target ~= TARGET.KEY then
        return false
    end
    local default = panelForm(record, storedDefault(record))
    if type(default) == "number" and type(record.value) == "number" then
        return abs(record.value - default) >= SAME_VALUE_WITHIN
    end
    return record.value ~= default
end

local function changedRecords(page)
    local changed = {}
    for index = 1, #page.records do
        if isChanged(page.records[index]) then
            changed[#changed + 1] = page.records[index]
        end
    end
    return changed
end

local function openPage()
    return state.page and state.pages[state.page] or nil
end

local function drawResetButton(button, label, armed, atRest)
    button.label:SetText(armed and ARMED_LABEL or label)
    Look.Dress(button, armed and BUTTON.ARMED or atRest)
end

local function drawPageButton()
    local page = openPage()
    if page then
        drawResetButton(state.window.pageReset, "Reset this page", state.armed == page.featureId,
            #changedRecords(page) > 0 and BUTTON.REST or BUTTON.DIM)
    end
end

local function drawEverythingButton()
    if state.everythingButton then
        drawResetButton(state.everythingButton, "Reset everything", state.armed == EVERYTHING, BUTTON.REST)
    end
end

-- Whichever button waits for its second click stops waiting.
local function letGo()
    state.armed, state.armedUntil = nil, 0
    if state.armJob then
        ns.WorkQueue.Cancel(state.armJob)
    end
    state.armJob = nil
    drawPageButton()
    drawEverythingButton()
end

-- What the page's button can do now, after any change of a setting on it. With nothing left to put
-- back it does not wait for a second click (Phase 31 audit finding 3).
local function refreshPageButton()
    local page = openPage()
    if page and state.armed == page.featureId and #changedRecords(page) == 0 then
        letGo()
    else
        drawPageButton()
    end
end

-- The mark beside a setting, and the button of the page it is on.
local function markChanged(record)
    if not record.reset then
        return
    end
    if isChanged(record) then
        record.reset:Show()
    else
        record.reset:Hide()
    end
    if record.page == state.page then
        refreshPageButton()
    end
end

-- Drawing a control's value (never read back from the widget) ------------------------------------

local function drawCheck(record, checked)
    if record.tick then
        if checked then
            record.tick:Show()
        else
            record.tick:Hide()
        end
    end
    if record.widget and record.widget.SetChecked then
        record.widget:SetChecked(checked == true)
    end
end

local function drawSwatch(record, hex)
    local red, green, blue = channelsOf(hex)
    paintSwatch(record.swatch, red / 255, green / 255, blue / 255)
    record.hexText:SetText(hex)
end

-- Writes a value into a control. Under the reflecting guard, so a handler the widget runs for
-- the write stores nothing back (section 4.4).
local function setVisual(record, value)
    local wasReflecting = state.reflecting
    state.reflecting = true
    record.value = value
    local kind = record.presentation.kind
    if kind == SHOW.CHECKBOX or kind == SHOW.CHOICE then
        drawCheck(record, value == true)
    elseif kind == SHOW.SLIDER or kind == SHOW.PERCENT then
        if type(value) == "number" then
            record.widget:SetValue(value)
        end
        record.valueText:SetText(valueText(record, value))
    elseif kind == SHOW.COLOUR then
        drawSwatch(record, value)
    end
    markChanged(record)
    state.reflecting = wasReflecting
end

local syncEditor

local function storedPanelValue(record)
    local binding = record.binding
    if binding.target == TARGET.PREVIEW then
        return ns.Preview.IsEnabled() == true
    end
    if binding.target == TARGET.SWITCH then
        return ns.ConfigStore.IsEnabled(binding.featureId) == true
    end
    return panelForm(record, ns.ConfigStore.Get(binding.featureId, binding.key))
end

local function reflectRecord(record)
    setVisual(record, storedPanelValue(record))
    if state.editor and state.editor.record == record then
        syncEditor()
    end
end

-- A feature's place in the list, and its page's status (Phase 31 sections 7.3 and 7.5) -------------

-- The open page's name is lit whether its feature is on or off, since dim on the lit fill does not
-- read (Phase 31 audit finding 2). Any other is dim while its feature is off.
local function drawEntry(featureId)
    local entry = state.entries[featureId]
    if not entry then
        return
    end
    local open, on = state.page == featureId, ns.ConfigStore.IsEnabled(featureId)
    Look.Fill(entry.name.background, open and "SelectedFill" or "ListFill")
    Look.Ink(entry.name.label, (open or on) and "LabelInk" or "DimInk")
    if entry.box then
        setVisual(entry.box, on)
    end
end

-- Why the settings on this page may do nothing now; "" while the feature runs.
local function statusText(page)
    local featureId = page.featureId
    if not ns.ConfigStore.IsEnabled(featureId) then
        if not state.entries[featureId].box then
            return format("Off. /pa on %s turns it on.", featureId)
        end
        return #page.records > 0 and "Off. Its settings apply once it is on." or "Off."
    end
    local featureState, reason = ns.Registry.State(featureId)
    if featureState == ns.FEATURE_STATE.UNAVAILABLE or featureState == ns.FEATURE_STATE.FAULTED then
        return "Not running: " .. ns.EscapeGuard.Neutralize(tostring(reason or "no reason given"))
    end
    return ""
end

local function drawStatus(featureId)
    local page = state.pages[featureId]
    if page then
        page.statusText = statusText(page)
        page.status:SetText(page.statusText)
    end
end

-- Applying (section 4.1; Phase 31 section 7.7) ------------------------------------------------------

local function flushNow()
    local changes, order = state.pending, state.pendingOrder
    state.pending, state.pendingOrder = {}, {}
    for index = 1, #order do
        local variable = order[index]
        local change = changes[variable]
        local featureId = change.featureId
        if ns.Registry.Exists(featureId) then
            if change.key == nil then
                ns.Registry.SetEnabled(featureId, change.wanted)
                drawEntry(featureId)
            else
                ns.Preview.FocusFeature(featureId)
                local outcome = ns.Registry.NotifyConfigChanged(featureId, change.key)
                bump("applies")
                if outcome == ns.CONFIG_RESULT.RELOAD_REQUIRED then
                    ns.Log.Once("window:reload:" .. variable,
                        format("%s takes effect after a reload", tostring(state.controls[variable].label)))
                end
            end
            -- A switch, and a setting the feature faulted on, both change what the page says.
            drawStatus(featureId)
        end
    end
end

local function flushStep()
    state.flushJob = nil
    flushNow()
    return STEP.DONE
end

-- Queues one change for the next frame. Coalesced: a slider dragged across five values applies once,
-- with the last. Without a key it is the feature's switch, and wanted its new state. By feature and
-- not by control, because Appearance has a switch and no box (Phase 31 audit finding 3).
local function queueApply(featureId, key, wanted)
    local variable = variableFor(featureId, key)
    if not state.pending[variable] then
        state.pendingOrder[#state.pendingOrder + 1] = variable
    end
    state.pending[variable] = { featureId = featureId, key = key, wanted = wanted }
    if ns.WorkQueue.IsLive(state.flushJob) then
        return
    end
    local job, refusal = ns.WorkQueue.Start(FEATURE_ID, "settings window applies", flushStep)
    state.flushJob = job
    if not job then
        bump("queueRefused")
        ns.Log.Once("window:queue", format(
            "the settings window could not queue its change (%s), so it applies at once", tostring(refusal)))
        flushNow()
    end
end

-- A control's new value, in the control's own script: our execution, under no Blizzard frame.
local function onControlChanged(record, panelValue)
    if state.reflecting then
        return OUTCOME.ACCEPTED
    end
    local binding = record.binding
    if binding.target == TARGET.PREVIEW then
        ns.Preview.SetEnabled(panelValue == true)
        -- A refused turn-on returns without notifying the observer (audit finding 9).
        if panelValue == true and not ns.Preview.IsEnabled() then
            setVisual(record, false)
            bump("previewRefused")
            ns.Log.Once("window:preview", "the preview could not start, so the toggle is off again")
            return OUTCOME.REFUSED
        end
        return OUTCOME.ACCEPTED
    end
    if binding.target == TARGET.SWITCH then
        -- Registry.SetEnabled stores the flag itself; the click's state is the target (audit finding 2).
        queueApply(binding.featureId, nil, panelValue == true)
        return OUTCOME.ACCEPTED
    end
    local value = storeForm(record, panelValue)
    if value == nil then
        bump("appliesRefused")
        reflectRecord(record)
        return OUTCOME.UNREADABLE
    end
    local ok, reason = ns.ConfigStore.Set(binding.featureId, binding.key, value)
    if not ok then
        bump("appliesRefused")
        ns.Log.OnceError("window:refused:" .. record.variable, format(
            "the settings window offered a value the store refused (%s.%s): %s; the stored value stands",
            binding.featureId, tostring(binding.key), tostring(reason)))
        reflectRecord(record)
        return OUTCOME.REFUSED
    end
    queueApply(binding.featureId, binding.key)
    return OUTCOME.ACCEPTED
end

-- Places by the pixel (Architecture/20270101-Patch09.md section 6) ------------------------------------

-- Moves a place by one pixel of the screen.
-- post: MOVED: what is stored now, a pixel less or more and no further than its bound, is stored, shown,
--       and queued to apply, as the slider's change is. AT_BOUND: nothing is stored. REFUSED: the
--       store did not take it, which is counted and said as for the slider, and the control shows
--       what is stored
local function nudge(record, towards)
    local presentation, binding = record.presentation, record.binding
    local stored = ns.ConfigStore.Get(binding.featureId, binding.key)
    local pixel = ns.PanelChrome.ScreenPixel(state.counters)
    local wanted = stored + (towards == TOWARDS.MORE and pixel or -pixel)
    local whole = floor(wanted + 0.5)
    wanted = max(presentation.minimum, min(presentation.maximum, abs(wanted - whole) < WHOLE_WITHIN and whole or wanted))
    if wanted == stored then
        return NUDGE.AT_BOUND
    end
    setVisual(record, wanted)
    if onControlChanged(record, wanted) ~= OUTCOME.ACCEPTED then
        return NUDGE.REFUSED
    end
    bump("nudged")
    return NUDGE.MOVED
end

-- Whichever button for a pixel is held, it does nothing more.
local function letNudgeGo()
    local held = state.held
    state.held = nil
    if held and held.ticker and held.ticker.Cancel then
        held.ticker:Cancel()
    end
end

-- One look at the held button: the client is asked, since nothing here hears the mouse go up, as
-- Blizzard's own scroll buttons ask it (premise MOUSE-BUTTON-HELD).
-- post: let go when the left button does not read down, at the bound, and when the store refuses. A
--       step at every look from NUDGE_DELAY_SECONDS on, but for one at which the mouse is off the
--       button, or does not say
local function lookAtHeld(held)
    local kind, down = ClientRead.Call(_G.IsMouseButtonDown, "boolean", "LeftButton")
    if kind ~= PLAIN or not down then
        letNudgeGo()
        return
    end
    held.looks = held.looks + 1
    if held.looks * ns.NUDGE_REPEAT_SECONDS < ns.NUDGE_DELAY_SECONDS then
        return
    end
    local overKind, over = ClientRead.Call(held.button.IsMouseOver, "boolean", held.button)
    if overKind == PLAIN and over and nudge(held.record, held.towards) ~= NUDGE.MOVED then
        letNudgeGo()
    end
end

-- The mouse has gone down on a button: one step, and more while it is held.
local function onNudgePressed(record, towards, button)
    letNudgeGo()
    if nudge(record, towards) ~= NUDGE.MOVED then
        return
    end
    local held = { record = record, towards = towards, button = button, looks = 0, ticker = nil }
    state.held = held
    held.ticker = C_Timer.NewTicker(ns.NUDGE_REPEAT_SECONDS, function()
        if state.held ~= held then
            return
        end
        local ok, err = ns.Isolation.Call(lookAtHeld, held)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised moving a place by a pixel", err)
        end
    end)
end

-- Scrolling (section 3.5): the offset is the one we last set, the range is from our own numbers.
local function scrollRange(page)
    local window = state.window
    if not window or not page then
        return 0
    end
    return max(0, page.height - window.viewHeight)
end

local function setScroll(offset)
    local window = state.window
    local page = openPage()
    if not window or not page then
        return
    end
    local range = scrollRange(page)
    offset = max(0, min(range, floor((offset or 0) + 0.5)))
    state.scrollOffset = offset
    window.scroll:SetVerticalScroll(offset)
    state.scrollGuard = true
    window.bar:SetMinMaxValues(0, range)
    window.bar:SetValue(offset)
    state.scrollGuard = false
    if range > 0 then
        window.bar:Show()
    else
        window.bar:Hide()
    end
end

-- Lays a page's rows out top to bottom, with the colour editor under its row when open.
local function layoutPage(page)
    local y = 0
    local editor = state.editor
    for index = 1, #page.rows do
        local row = page.rows[index]
        row.frame:ClearAllPoints()
        row.frame:SetPoint("TOPLEFT", page.child, "TOPLEFT", 0, -y)
        row.frame:SetPoint("RIGHT", page.child, "RIGHT", 0, 0)
        y = y + row.height + ROW_GAP
        if editor and editor.record and editor.record.row == row then
            editor.frame:ClearAllPoints()
            editor.frame:SetPoint("TOPLEFT", page.child, "TOPLEFT", ns.SETTINGS_INDENT, -y)
            editor.frame:SetPoint("RIGHT", page.child, "RIGHT", -4, 0)
            y = y + EDITOR_HEIGHT + ROW_GAP
        end
    end
    page.height = y + PADDING
    page.child:SetHeight(page.height)
end

-- The colour editor (section 4.6) -------------------------------------------------------------------

local function closeEditor()
    local editor = state.editor
    if not editor or not editor.record then
        return
    end
    local page = state.pages[editor.record.page]
    editor.record = nil
    editor.frame:Hide()
    if editor.hex.ClearFocus then
        editor.hex:ClearFocus()
    end
    if page then
        layoutPage(page)
        if state.page == page.featureId then
            setScroll(state.scrollOffset)
        end
    end
end

syncEditor = function()
    local editor = state.editor
    local record = editor and editor.record
    if not record then
        return
    end
    local hex = record.value or "ffffff"
    local red, green, blue = channelsOf(hex)
    local wasReflecting = state.reflecting
    state.reflecting = true
    editor.channels.red.slider:SetValue(red)
    editor.channels.green.slider:SetValue(green)
    editor.channels.blue.slider:SetValue(blue)
    editor.channels.red.text:SetText(format("%d", red))
    editor.channels.green.text:SetText(format("%d", green))
    editor.channels.blue.text:SetText(format("%d", blue))
    editor.hex:SetText(hex)
    paintSwatch(editor.sample, red / 255, green / 255, blue / 255)
    editor.values = { red = red, green = green, blue = blue }
    state.reflecting = wasReflecting
end

local function openEditor(record)
    local editor = state.editor
    if editor.record == record then
        closeEditor()
        return
    end
    closeEditor()
    local page = state.pages[record.page]
    editor.record = record
    editor.frame:SetParent(page.child)
    editor.frame:Show()
    syncEditor()
    layoutPage(page)
    setScroll(state.scrollOffset)
end

local function applyColour(record, hex)
    setVisual(record, hex)
    onControlChanged(record, hex)
    if state.editor.record == record then
        syncEditor()
    end
end

local function onChannelChanged(channel, value)
    local editor = state.editor
    if state.reflecting or not editor.record then
        return
    end
    value = max(0, min(255, floor((value or 0) + 0.5)))
    editor.values[channel] = value
    editor.channels[channel].text:SetText(format("%d", value))
    applyColour(editor.record, composeHex(editor.values.red, editor.values.green, editor.values.blue))
end

local function onHexEntered(box)
    local editor = state.editor
    local record = editor.record
    if not record then
        return
    end
    local kind, text = ClientRead.Call(box.GetText, "string", box)
    local hex, why = nil, "the text could not be read"
    if kind == PLAIN then
        hex, why = parseHex(text)
    end
    if hex then
        applyColour(record, hex)
    else
        bump("coloursInvalid")
        ns.Log.Once("window:hex", format("that is not a colour: %s", tostring(why)))
        syncEditor()
    end
    if box.ClearFocus then
        box:ClearFocus()
    end
end

-- Resets (Phase 31 section 7.6) --------------------------------------------------------------------

-- Puts one setting back: stored, queued to apply, and shown. False when the store refuses the
-- default; the stored value is shown again then.
local function resetSetting(record)
    local binding = record.binding
    local stored = ns.ConfigStore.Set(binding.featureId, binding.key, storedDefault(record))
    if stored then
        queueApply(binding.featureId, binding.key)
    end
    reflectRecord(record)
    return stored
end

local function resetPage(page)
    local count = 0
    for _, record in ipairs(changedRecords(page)) do
        if resetSetting(record) then
            count = count + 1
        end
    end
    return count
end

-- Each public feature's switch as a fresh install has it, Appearance's among them.
local function queueDefaultSwitches()
    local count = 0
    for _, group in ipairs(state.groups) do
        for _, featureId in ipairs(group.features) do
            local wanted = ns.Registry.Defaults(featureId).enabledByDefault == true
            if ns.ConfigStore.IsEnabled(featureId) ~= wanted then
                queueApply(featureId, nil, wanted)
                count = count + 1
            end
        end
    end
    return count
end

local function counted(number, singular, plural)
    return format("%d %s", number, number == 1 and singular or plural)
end

local function resetEverything()
    local count = 0
    for _, group in ipairs(state.groups) do
        for _, featureId in ipairs(group.features) do
            count = count + resetPage(state.pages[featureId])
        end
    end
    return count, queueDefaultSwitches()
end

local function armWatchStep()
    if state.armed and GetTime() <= state.armedUntil then
        return STEP.CONTINUE
    end
    state.armJob = nil
    letGo()
    return STEP.DONE
end

-- A click on one of the two buttons. scope is a page's feature id or EVERYTHING. The second click
-- within the confirm time does it, and one line in chat gives the numbers.
local function onResetClick(scope, now)
    local page = state.pages[scope]
    if scope ~= EVERYTHING and (not page or #changedRecords(page) == 0) then
        return RESET.NOTHING
    end
    if state.armed == scope and now <= state.armedUntil then
        letGo()
        bump("defaultsReset")
        local settings, switches = 0, 0
        if page then
            settings = resetPage(page)
            ns.Log.Info(format("%s: %s back to the default", page.label, counted(settings, "setting", "settings")))
        else
            settings, switches = resetEverything()
            ns.Log.Info(format("everything is back to its defaults: %s, and %s turned on or off",
                counted(settings, "setting", "settings"), counted(switches, "feature", "features")))
        end
        return RESET.DONE, settings, switches
    end
    letGo()
    state.armed, state.armedUntil = scope, now + ns.SETTINGS_DEFAULTS_CONFIRM_SECONDS
    drawPageButton()
    drawEverythingButton()
    bump("defaultsArmed")
    state.armJob = ns.WorkQueue.Start(FEATURE_ID, "settings window reset deadline", armWatchStep)
    return RESET.ARMED, state.armedUntil
end

-- Pages, showing and hiding (Phase 31 section 7.4) --------------------------------------------------

-- Opens a page from its top; an id with none, such as a feature's that is gone, opens Appearance.
-- With remember, it is the page the window opens at next time.
local function selectPage(featureId, remember)
    local page = state.pages[featureId] or state.pages[FIRST_PAGE]
    closeEditor()
    letNudgeGo()
    for _, other in pairs(state.pages) do
        if other ~= page then
            other.child:Hide()
        end
    end
    page.child:Show()
    state.window.scroll:SetScrollChild(page.child)
    state.page = page.featureId
    for listed in pairs(state.entries) do
        drawEntry(listed)
    end
    drawStatus(page.featureId)
    letGo()
    setScroll(0)
    if remember and state.settings.lastPage ~= page.featureId
        and ns.ConfigStore.Set(FEATURE_ID, "lastPage", page.featureId) then
        state.settings.lastPage = page.featureId
    end
end

local function placeWindow()
    local frame = state.window.frame
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", _G.UIParent, "CENTER", state.settings.windowX or 0, state.settings.windowY or 0)
end

local function showWindow()
    for _, record in pairs(state.controls) do
        reflectRecord(record)
    end
    selectPage(state.settings.lastPage, false)
    placeWindow()
    state.window.frame:Show()
    state.windowShown = true
    bump("opens")
end

local function hideWindow()
    letGo()
    letNudgeGo()
    closeEditor()
    if state.window then
        state.window.frame:Hide()
    end
    state.windowShown = false
end

local function toggleWindow(origin)
    if not state.enabled or not state.built then
        ns.Log.Warn("the settings window is off: /pa on settingsWindow turns it on")
        return false
    end
    if origin == ORIGIN.LAUNCHER then
        bump("launcherClicks")
    end
    if state.windowShown then
        hideWindow()
        return false
    end
    showWindow()
    return true
end

-- Position (section 3.7): a withheld or absent centre leaves the stored position standing.
local CENTER_SELECTION = { 1, "number", 2, "number" }

local function onDragStop()
    local frame = state.window.frame
    frame:StopMovingOrSizing()
    if frame.SetUserPlaced then
        frame:SetUserPlaced(false)
    end
    local parent = _G.UIParent
    local kind, centerX, centerY = ClientRead.CallSelected(frame.GetCenter, CENTER_SELECTION, frame)
    local parentKind, parentX, parentY = PLAIN, nil, nil
    if parent then
        parentKind, parentX, parentY = ClientRead.CallSelected(parent.GetCenter, CENTER_SELECTION, parent)
    else
        parentKind = nil
    end
    if kind == PLAIN and parentKind == PLAIN then
        local x, y = floor(centerX - parentX + 0.5), floor(centerY - parentY + 0.5)
        local okX = ns.ConfigStore.Set(FEATURE_ID, "windowX", x)
        local okY = ns.ConfigStore.Set(FEATURE_ID, "windowY", y)
        if okX and okY then
            state.settings.windowX, state.settings.windowY = x, y
        end
    else
        bump("positionUnread")
        ns.Log.Once("window:position", "the settings window could not read where it was dropped, so it stays where it was")
    end
    placeWindow()
end

-- Building (section 3.2): once, at enable, under UIParent through our own frames -----------------

local function descriptionLines(text, width)
    if type(text) ~= "string" or text == "" then
        return 0
    end
    local perLine = max(20, floor(width / GLYPH_WIDTH))
    return min(ns.SETTINGS_DESCRIPTION_LINES, max(1, ceil(#text / perLine)))
end

-- A flat button with a background and a label. The caller gives it its colours, by state or by role.
local function newButton(parent, width, height, labelText)
    local button = CreateFrame("Button", nil, parent)
    button:SetWidth(width)
    button:SetHeight(height)
    button:EnableMouse(true)
    button:RegisterForClicks("LeftButtonUp")
    button.background = button:CreateTexture(nil, "BACKGROUND")
    button.background:SetAllPoints(button)
    button.label = button:CreateFontString(nil, "OVERLAY", FONT)
    button.label:SetJustifyH("CENTER")
    button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.label:SetText(labelText)
    return button
end

local function newSlider(parent, orientation)
    local slider = CreateFrame("Slider", nil, parent)
    slider:SetOrientation(orientation)
    slider:EnableMouse(true)
    slider.track = newFill(slider, "BACKGROUND", "TrackFill")
    slider.track:SetAllPoints(slider)
    local thumb = newFill(slider, "OVERLAY", "ThumbFill")
    if orientation == "HORIZONTAL" then
        thumb:SetWidth(8)
        thumb:SetHeight(12)
    else
        thumb:SetWidth(BAR_WIDTH)
        thumb:SetHeight(24)
    end
    slider:SetThumbTexture(thumb)
    slider.thumb = thumb
    return slider
end

-- A box to tick, unanchored: the caller places it.
local function buildCheckbox(record, parent, size)
    local box = CreateFrame("CheckButton", nil, parent)
    box:SetWidth(size)
    box:SetHeight(size)
    box:EnableMouse(true)
    box:RegisterForClicks("LeftButtonUp")
    box.background = newFill(box, "BACKGROUND", "BoxFill")
    box.background:SetAllPoints(box)
    local tick = newFill(box, "ARTWORK", "TickFill")
    tick:SetPoint("TOPLEFT", box, "TOPLEFT", 3, -3)
    tick:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -3, 3)
    tick:Hide()
    box:SetScript("OnClick", function()
        local checked = not (record.value == true)
        setVisual(record, checked)
        state.reflecting = false
        onControlChanged(record, checked)
    end)
    record.widget, record.tick = box, tick
    return box
end

-- A button for one pixel, unanchored: a fill with a minus or a plus drawn on it. It acts as the mouse
-- goes down, so that it can be held (premise CLICK-ON-PRESS).
local function newNudgeButton(record, parent, towards)
    local button = CreateFrame("Button", nil, parent)
    button:SetWidth(NUDGE_WIDTH)
    button:SetHeight(SLIDER_HEIGHT)
    button:EnableMouse(true)
    button:RegisterForClicks("LeftButtonDown")
    newFill(button, "BACKGROUND", "RestFill"):SetAllPoints(button)
    local function bar(width, height)
        local sign = newFill(button, "ARTWORK", "RestInk")
        sign:SetWidth(width)
        sign:SetHeight(height)
        sign:SetPoint("CENTER", button, "CENTER", 0, 0)
    end
    bar(SIGN_LENGTH, SIGN_THICKNESS)
    if towards == TOWARDS.MORE then
        bar(SIGN_THICKNESS, SIGN_LENGTH)
    end
    button:SetScript("OnClick", function()
        onNudgePressed(record, towards, button)
    end)
    return button
end

-- The slider's room in a row; for a place, a button at each end of it and the slider between them.
local function buildSlider(record, row)
    local presentation = record.presentation
    local right, width = -44 - RESET_WIDTH, SLIDER_WIDTH
    if presentation.place then
        record.more = newNudgeButton(record, row, TOWARDS.MORE)
        record.more:SetPoint("TOPRIGHT", row, "TOPRIGHT", right, -5)
        record.less = newNudgeButton(record, row, TOWARDS.LESS)
        record.less:SetPoint("TOPRIGHT", row, "TOPRIGHT", right - SLIDER_WIDTH + NUDGE_WIDTH, -5)
        right, width = right - NUDGE_WIDTH - NUDGE_GAP, width - 2 * (NUDGE_WIDTH + NUDGE_GAP)
    end
    local slider = newSlider(row, "HORIZONTAL")
    slider:SetWidth(width)
    slider:SetHeight(SLIDER_HEIGHT)
    slider:SetPoint("TOPRIGHT", row, "TOPRIGHT", right, -5)
    slider:SetMinMaxValues(presentation.minimum, presentation.maximum)
    slider:SetValueStep(presentation.step)
    slider:SetObeyStepOnDrag(true)
    local text = newText(row, "LabelInk", "RIGHT")
    text:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2 - RESET_WIDTH, -5)
    text:SetWidth(40)
    slider:SetScript("OnValueChanged", function(_, value)
        if state.reflecting then
            return
        end
        local snapped = snap(value, presentation.minimum, presentation.maximum, presentation.step)
        if snapped == record.value then
            return
        end
        record.value = snapped
        text:SetText(valueText(record, snapped))
        markChanged(record)
        onControlChanged(record, snapped)
    end)
    record.widget, record.valueText = slider, text
    return slider
end

local function buildSwatch(record, row)
    local button = CreateFrame("Button", nil, row)
    button:SetWidth(SWATCH_WIDTH)
    button:SetHeight(14)
    button:SetPoint("TOPRIGHT", row, "TOPRIGHT", -58 - RESET_WIDTH, -4)
    button:EnableMouse(true)
    button:RegisterForClicks("LeftButtonUp")
    local swatch = button:CreateTexture(nil, "ARTWORK")
    swatch:SetAllPoints(button)
    paintSwatch(swatch, 1, 1, 1)
    local hexText = newText(row, "LabelInk", "LEFT")
    hexText:SetPoint("TOPLEFT", button, "TOPRIGHT", 6, 0)
    hexText:SetWidth(52)
    button:SetScript("OnClick", function()
        openEditor(record)
    end)
    record.widget, record.swatch, record.hexText = button, swatch, hexText
    return button
end

local function buildEditor(window)
    local frame = CreateFrame("Frame", nil, window.frame)
    frame:SetHeight(EDITOR_HEIGHT)
    frame:Hide()
    local background = newFill(frame, "BACKGROUND", "EditorFill")
    background:SetAllPoints(frame)
    local editor = { frame = frame, channels = {}, values = { red = 255, green = 255, blue = 255 } }
    local names = { { key = "red", label = "Red" }, { key = "green", label = "Green" }, { key = "blue", label = "Blue" } }
    for index = 1, #names do
        local channel = names[index]
        local label = newText(frame, "LabelInk", "LEFT")
        label:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -6 - (index - 1) * EDITOR_ROW)
        label:SetWidth(44)
        label:SetText(channel.label)
        local slider = newSlider(frame, "HORIZONTAL")
        slider:SetWidth(SLIDER_WIDTH)
        slider:SetHeight(12)
        slider:SetPoint("TOPLEFT", frame, "TOPLEFT", 54, -8 - (index - 1) * EDITOR_ROW)
        slider:SetMinMaxValues(0, 255)
        slider:SetValueStep(1)
        slider:SetObeyStepOnDrag(true)
        local text = newText(frame, "LabelInk", "LEFT")
        text:SetPoint("TOPLEFT", slider, "TOPRIGHT", 6, 1)
        text:SetWidth(30)
        slider:SetScript("OnValueChanged", function(_, value)
            onChannelChanged(channel.key, value)
        end)
        editor.channels[channel.key] = { slider = slider, text = text }
    end
    local hexLabel = newText(frame, "LabelInk", "LEFT")
    hexLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", 6, -6 - 3 * EDITOR_ROW)
    hexLabel:SetWidth(44)
    hexLabel:SetText("Hex")
    local hex = CreateFrame("EditBox", nil, frame)
    hex:SetWidth(70)
    hex:SetHeight(16)
    hex:SetPoint("TOPLEFT", frame, "TOPLEFT", 54, -4 - 3 * EDITOR_ROW)
    hex:SetAutoFocus(false)
    hex:SetMaxLetters(7)
    hex:SetFontObject(FONT)
    local field = newFill(hex, "BACKGROUND", "FieldFill")
    field:SetAllPoints(hex)
    hex:SetScript("OnEnterPressed", onHexEntered)
    hex:SetScript("OnEscapePressed", function(box)
        syncEditor()
        if box.ClearFocus then
            box:ClearFocus()
        end
    end)
    hex:SetScript("OnEditFocusLost", function()
        syncEditor()
    end)
    local sample = frame:CreateTexture(nil, "ARTWORK")
    sample:SetWidth(24)
    sample:SetHeight(24)
    sample:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -8)
    paintSwatch(sample, 1, 1, 1)
    editor.hex, editor.sample = hex, sample
    return editor
end

-- A description under a row, inset like its label, down from the row's top by `below`. Answers its height.
local function addDescription(row, words, width, inset, below)
    local lines = descriptionLines(words, width - inset)
    if lines == 0 then
        return 0
    end
    local height = lines * ns.SETTINGS_DESCRIPTION_HEIGHT
    local text = newText(row, "QuietInk", "LEFT")
    text:SetPoint("TOPLEFT", row, "TOPLEFT", inset, -below)
    text:SetWidth(width - inset)
    text:SetHeight(height)
    text:SetWordWrap(true)
    text:SetText(words)
    return height
end

local function addRowLabel(row, words, role, x, y)
    local label = newText(row, role, "LEFT")
    label:SetPoint("TOPLEFT", row, "TOPLEFT", x, y)
    label:SetText(words)
end

-- The mark that puts one setting back, at the end of its row while the setting differs.
local function addMark(record, row)
    local mark = CreateFrame("Button", nil, row)
    mark:SetWidth(RESET_WIDTH)
    mark:SetHeight(ns.SETTINGS_DESCRIPTION_HEIGHT)
    mark:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, -4)
    mark:EnableMouse(true)
    mark:RegisterForClicks("LeftButtonUp")
    mark.label = newText(mark, "ResetInk", "RIGHT")
    mark.label:SetPoint("RIGHT", mark, "RIGHT", -2, 0)
    mark.label:SetText("reset")
    mark:SetScript("OnClick", function()
        if resetSetting(record) then
            bump("settingReset")
        end
    end)
    mark:Hide()
    record.reset = mark
end

local function addRecord(record)
    state.controls[record.variable] = record
    state.controlCount = state.controlCount + 1
    return record
end

local function buildControl(page, entry, spec, width)
    local row, kind = entry.frame, spec.presentation.kind
    local record = addRecord({
        variable = variableFor(spec.binding.featureId, spec.binding.key), binding = spec.binding,
        presentation = spec.presentation, label = spec.label, page = page.featureId, row = entry, value = nil,
    })
    local inset = 0
    if kind == SHOW.CHECKBOX or kind == SHOW.CHOICE then
        buildCheckbox(record, row, BOX_SIZE):SetPoint("TOPLEFT", row, "TOPLEFT", 0, -4)
        inset = BOX_SIZE + 6
    elseif kind == SHOW.SLIDER or kind == SHOW.PERCENT then
        buildSlider(record, row)
    elseif kind == SHOW.COLOUR then
        buildSwatch(record, row)
    end
    addMark(record, row)
    addRowLabel(row, spec.label, "LabelInk", inset, -5)
    entry.record = record
    page.records[#page.records + 1] = record
    return ns.SETTINGS_ROW_HEIGHT + addDescription(row, spec.description, width, inset, ns.SETTINGS_ROW_HEIGHT - 2)
end

-- The heights are Phase 31 section 7.2's.
local function buildRow(page, spec, width)
    local row = CreateFrame("Frame", nil, page.child)
    local entry = { frame = row, spec = spec }
    if spec.kind == ROW.TITLE then
        local title = newText(row, "HeadingInk", "LEFT", TITLE_FONT)
        title:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -2)
        title:SetText(spec.label)
        local height = PAGE_TITLE_HEIGHT + addDescription(row, spec.description, width, 0, PAGE_TITLE_HEIGHT)
        page.status = newText(row, "HeadingInk", "LEFT")
        page.status:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -height - 2)
        entry.height = height + ns.SETTINGS_DESCRIPTION_HEIGHT + 4
    elseif spec.kind == ROW.GROUP then
        addRowLabel(row, spec.label, "HeadingInk", 0, -2)
        entry.height = HEADER_HEIGHT + addDescription(row, spec.description, width, 0, HEADER_HEIGHT) + 2
    elseif spec.kind == ROW.NOTE then
        addRowLabel(row, spec.label, "QuietInk", 0, -5)
        entry.height = ns.SETTINGS_ROW_HEIGHT
    elseif spec.kind == ROW.EVERYTHING then
        local button = newButton(row, RESET_BUTTON_WIDTH, RESET_BUTTON_HEIGHT, spec.label)
        button:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -14)
        button:SetScript("OnClick", function()
            onResetClick(EVERYTHING, GetTime())
        end)
        state.everythingButton = button
        drawEverythingButton()
        entry.height = EVERYTHING_HEIGHT + addDescription(row, spec.description, width, 0, EVERYTHING_HEIGHT)
    else
        entry.height = buildControl(page, entry, spec, width)
    end
    row:SetHeight(entry.height)
    page.rows[#page.rows + 1] = entry
end

local function buildPage(window, featureId)
    local child = CreateFrame("Frame", nil, window.scroll)
    child:SetWidth(window.viewWidth)
    child:Hide()
    local page = {
        featureId = featureId, label = ns.Registry.Defaults(featureId).label or featureId,
        child = child, rows = {}, records = {}, height = 0, status = nil, statusText = "",
    }
    state.pages[featureId] = page
    for _, spec in ipairs(rowsForPage(featureId)) do
        buildRow(page, spec, window.viewWidth)
    end
    layoutPage(page)
end

-- One feature in the list: its box, unless its registration says it has none, and its name.
local function buildEntry(panel, group, featureId, y)
    local defaults = ns.Registry.Defaults(featureId)
    local label = defaults.label or featureId
    local name = newButton(panel, LIST_WIDTH - LIST_NAME_X - 2, LIST_ROW, defaults.shortLabel or label)
    name:SetPoint("TOPLEFT", panel, "TOPLEFT", LIST_NAME_X, -y)
    name.label:ClearAllPoints()
    name.label:SetPoint("LEFT", name, "LEFT", 2, 0)
    name:SetScript("OnClick", function()
        selectPage(featureId, true)
    end)
    local entry = {
        featureId = featureId, group = group, label = defaults.shortLabel or label, name = name, box = nil,
    }
    if not defaults.switchless then
        entry.box = addRecord({
            variable = variableFor(featureId, nil), binding = { featureId = featureId, target = TARGET.SWITCH },
            presentation = { kind = SHOW.CHECKBOX }, label = label, page = featureId,
        })
        buildCheckbox(entry.box, panel, LIST_BOX_SIZE):SetPoint("TOPLEFT", panel, "TOPLEFT",
            LIST_BOX_X, -y - (LIST_ROW - LIST_BOX_SIZE) / 2)
    end
    state.entries[featureId] = entry
end

-- The list's groups, top to bottom, and the height they need. A group with no feature has no heading.
local function listGroups()
    local groups, byGroup, rows = {}, entriesByGroup(), 0
    for _, declared in ipairs(ns.SETTINGS_GROUP_ORDER) do
        local listed = byGroup[declared.page]
        if listed then
            local group = { group = declared.page, label = declared.label, features = {} }
            for index, entry in ipairs(listed) do
                group.features[index] = entry.featureId
            end
            groups[#groups + 1] = group
            rows = rows + 1 + #listed
        end
    end
    return groups, rows * LIST_ROW + (#groups - 1) * LIST_GROUP_GAP + PADDING
end

local function buildList(window)
    local panel = CreateFrame("Frame", nil, window.frame)
    panel:SetPoint("TOPLEFT", window.frame, "TOPLEFT", PADDING, -TITLE_HEIGHT)
    panel:SetPoint("BOTTOMLEFT", window.frame, "BOTTOMLEFT", PADDING, PADDING)
    panel:SetWidth(LIST_WIDTH)
    newFill(panel, "BACKGROUND", "ListFill"):SetAllPoints(panel)
    window.listPanel = panel
    local y = PADDING / 2
    for _, group in ipairs(state.groups) do
        local heading = newText(panel, "HeadingInk", "LEFT")
        heading:SetPoint("TOPLEFT", panel, "TOPLEFT", 6, -y - 2)
        heading:SetText(group.label)
        y = y + LIST_ROW
        for _, featureId in ipairs(group.features) do
            buildEntry(panel, group.group, featureId, y)
            y = y + LIST_ROW
        end
        y = y + LIST_GROUP_GAP
    end
end

-- The preview's toggle and the page's reset, in sight on every page (Phase 31 decision D11).
local function buildFooter(window)
    local footer = CreateFrame("Frame", nil, window.frame)
    footer:SetPoint("BOTTOMLEFT", window.frame, "BOTTOMLEFT", PAGE_LEFT, PADDING)
    footer:SetPoint("BOTTOMRIGHT", window.frame, "BOTTOMRIGHT", -PADDING, PADDING)
    footer:SetHeight(FOOTER_HEIGHT - PADDING)
    local rule = newFill(footer, "BORDER", "TrackFill")
    rule:SetPoint("TOPLEFT", footer, "TOPLEFT", 0, PADDING / 2)
    rule:SetPoint("TOPRIGHT", footer, "TOPRIGHT", 0, PADDING / 2)
    rule:SetHeight(1)
    local record = addRecord({
        variable = PREVIEW_VARIABLE, binding = { featureId = "preview", key = "showAll", target = TARGET.PREVIEW },
        presentation = { kind = SHOW.CHECKBOX }, label = PREVIEW_LABEL,
    })
    buildCheckbox(record, footer, BOX_SIZE):SetPoint("TOPLEFT", footer, "TOPLEFT", 0, -4)
    addRowLabel(footer, PREVIEW_LABEL, "LabelInk", BOX_SIZE + 6, -5)
    local button = newButton(footer, RESET_BUTTON_WIDTH, RESET_BUTTON_HEIGHT, "Reset this page")
    button:SetPoint("TOPRIGHT", footer, "TOPRIGHT", 0, -1)
    button:SetScript("OnClick", function()
        onResetClick(state.page, GetTime())
    end)
    Look.Dress(button, BUTTON.DIM)
    window.footer, window.pageReset = footer, button
end

local function buildWindow(listHeight)
    local width = ns.SETTINGS_WINDOW_WIDTH
    local height = max(ns.SETTINGS_WINDOW_HEIGHT, TITLE_HEIGHT + listHeight + PADDING)
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonSettings",
        width = width,
        height = height,
        strata = ns.SETTINGS_WINDOW_STRATA,
        ownerKey = "settingswindow",
        ownerLabel = "the settings window",
    })
    local frame = chrome.frame
    frame:Hide()
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    local window = { chrome = chrome, frame = frame, height = height, listHeight = listHeight }

    local titleBar = CreateFrame("Frame", nil, frame)
    titleBar:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    titleBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -28, 0)
    titleBar:SetHeight(TITLE_HEIGHT)
    titleBar:EnableMouse(true)
    titleBar:RegisterForDrag("LeftButton")
    titleBar:SetScript("OnDragStart", function()
        frame:StartMoving()
    end)
    titleBar:SetScript("OnDragStop", onDragStop)
    local title = newText(titleBar, "HeadingInk", "LEFT")
    title:SetPoint("LEFT", titleBar, "LEFT", PADDING + 2, 0)
    title:SetText("PersonalAddon " .. tostring(ns.VERSION))
    window.titleBar = titleBar

    local close = newButton(frame, 18, 18, "x")
    Look.Dress(close, BUTTON.REST)
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -6, -5)
    close:SetScript("OnClick", function()
        hideWindow()
    end)
    window.close = close

    local scroll = CreateFrame("ScrollFrame", nil, frame)
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", PAGE_LEFT, -PAGE_TOP)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(PADDING + BAR_WIDTH + 4), PADDING + FOOTER_HEIGHT)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(_, delta)
        setScroll(state.scrollOffset - (delta or 0) * ns.SETTINGS_SCROLL_STEP)
    end)
    window.scroll = scroll
    window.viewWidth = width - PAGE_LEFT - PADDING - BAR_WIDTH - 4
    window.viewHeight = height - PAGE_TOP - PADDING - FOOTER_HEIGHT

    local bar = newSlider(frame, "VERTICAL")
    bar:SetWidth(BAR_WIDTH)
    bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PADDING, -PAGE_TOP)
    bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PADDING, PADDING + FOOTER_HEIGHT)
    bar:SetMinMaxValues(0, 0)
    bar:SetValueStep(1)
    bar:SetScript("OnValueChanged", function(_, value)
        if state.scrollGuard then
            return
        end
        setScroll(value)
    end)
    bar:Hide()
    window.bar = bar
    return window
end

local function buildLauncher()
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonOptionsButton",
        width = ns.LAUNCHER_WIDTH,
        height = ns.LAUNCHER_HEIGHT,
        strata = "MEDIUM",
        ownerKey = "optionsbutton",
        ownerLabel = "the Options button",
    })
    local frame = chrome.frame
    frame:Hide()
    -- An anchor from the start, so the scan box can hang under it before its first layout
    -- (audit finding 3).
    frame:SetPoint("TOPRIGHT", _G.ContainerFrameCombinedBags or _G.UIParent, "TOPLEFT",
        ns.LAUNCHER_ORIGIN_X, ns.LAUNCHER_ORIGIN_Y)
    local button = newButton(frame, ns.LAUNCHER_WIDTH, ns.LAUNCHER_HEIGHT, "Options")
    Look.Fill(button.background, "LauncherFill")
    Look.Ink(button.label, "LauncherInk")
    button:ClearAllPoints()
    button:SetAllPoints(frame)
    button:SetScript("OnClick", function()
        toggleWindow(ORIGIN.LAUNCHER)
    end)
    return { chrome = chrome, frame = frame, button = button, shown = false }
end

local function build()
    if state.built then
        return
    end
    state.skipped = {}
    state.controls = {}
    state.controlCount = 0
    local groups, listHeight = listGroups()
    state.groups = groups
    local window = buildWindow(listHeight)
    state.window = window
    buildFooter(window)
    buildList(window)
    for _, group in ipairs(groups) do
        for _, featureId in ipairs(group.features) do
            buildPage(window, featureId)
        end
    end
    state.editor = buildEditor(window)
    state.launcher = buildLauncher()
    state.built = true
end

-- The Options button (section 5) ------------------------------------------------------------------

local function launcherAnchor()
    if not state.enabled then
        return ANCHOR.HIDDEN, HIDDEN.DISABLED
    end
    if not state.settings.showLauncher then
        return ANCHOR.HIDDEN, HIDDEN.SETTING_OFF
    end
    local bag = _G.ContainerFrameCombinedBags
    if not bag then
        ns.Log.Once("window:nobag", "this client has no combined bag frame, so the Options button stays hidden; /pa options opens the window")
        return ANCHOR.HIDDEN, HIDDEN.NO_BAG
    end
    if not state.bagShown then
        return ANCHOR.HIDDEN, HIDDEN.BAG_CLOSED
    end
    local skills = ns.EquippedSkills
    local top = skills and skills.GroupTop and skills.GroupTop() or nil
    if top then
        return ANCHOR.ABOVE_SKILLS, top
    end
    return ANCHOR.AT_ORIGIN, bag
end

local function layoutLauncher()
    local launcher = state.launcher
    if not launcher then
        return
    end
    local kind, target = launcherAnchor()
    if kind == ANCHOR.HIDDEN then
        launcher.frame:Hide()
        launcher.shown = false
        state.anchorKind, state.anchorTarget = kind, target
        return
    end
    if state.anchorKind ~= kind or state.anchorTarget ~= target then
        local frame = launcher.frame
        frame:ClearAllPoints()
        if kind == ANCHOR.ABOVE_SKILLS then
            frame:SetPoint("BOTTOMLEFT", target, "TOPLEFT", 0, ns.LAUNCHER_GAP)
            frame:SetPoint("BOTTOMRIGHT", target, "TOPRIGHT", 0, ns.LAUNCHER_GAP)
        else
            frame:SetWidth(ns.LAUNCHER_WIDTH)
            frame:SetPoint("TOPRIGHT", target, "TOPLEFT", ns.LAUNCHER_ORIGIN_X, ns.LAUNCHER_ORIGIN_Y)
        end
        state.anchorKind, state.anchorTarget = kind, target
    end
    launcher.frame:Show()
    launcher.shown = true
end

local function stopPoll()
    if state.poll and state.poll.Cancel then
        state.poll:Cancel()
    end
    state.poll = nil
end

local function startPoll()
    stopPoll()
    local generation = state.generation
    state.poll = C_Timer.NewTicker(ns.LAUNCHER_POLL_SECONDS, function()
        if not state.enabled or generation ~= state.generation then
            stopPoll()
            return
        end
        local ok, err = ns.Isolation.Call(function()
            if not combinedBagShown() then
                state.bagShown = false
                stopPoll()
            end
            layoutLauncher()
        end)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised laying out the Options button", err)
        end
    end)
end

-- A frame after the bag's callbacks, which EventRegistry calls in no fixed order (Phase 23
-- section 21, revision 4), so the skills panel's shown state has settled.
local function scheduleLayout()
    if ns.WorkQueue.IsLive(state.layoutJob) then
        return
    end
    local job = ns.WorkQueue.Start(FEATURE_ID, "options button layout", function()
        state.layoutJob = nil
        layoutLauncher()
        return STEP.DONE
    end)
    state.layoutJob = job
    if not job then
        layoutLauncher()
    end
end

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
        layoutLauncher()
    end
end

local function onPreviewState(previewState)
    local record = state.controls[PREVIEW_VARIABLE]
    if record then
        setVisual(record, previewState == ns.Preview.STATE.ON)
    end
end

-- Lifecycle ------------------------------------------------------------------------------------------

local BAG_EVENTS = { "ContainerFrame.OpenBag", "ContainerFrame.CloseBag" }

local function readSettings(config)
    local settings = config and config.settings or {}
    state.settings.showLauncher = settings.showLauncher ~= false
    state.settings.windowX = type(settings.windowX) == "number" and settings.windowX or 0
    state.settings.windowY = type(settings.windowY) == "number" and settings.windowY or 0
    state.settings.lastPage = type(settings.lastPage) == "string" and settings.lastPage or FIRST_PAGE
end

local function missingRequirement()
    local timer = _G.C_Timer
    if type(timer) ~= "table" or not ClientRead.Available(timer.NewTicker) then
        return "this client has no C_Timer.NewTicker"
    end
    return nil
end

local function enable(config)
    readSettings(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local missing = missingRequirement()
    if missing then
        ns.Log.Once("window:api", "the settings window is off: " .. missing)
        return nil, missing, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    build()
    for index = 1, #BAG_EVENTS do
        local token, reason = ns.Dispatch.SubscribeCallback(FEATURE_ID, BAG_EVENTS[index], onBagSignal)
        if not token then
            return nil, format("cannot follow %s (%s)", BAG_EVENTS[index], tostring(reason))
        end
    end
    ns.Preview.SetStateObserver(onPreviewState)
    state.enabled = true
    state.generation = state.generation + 1
    state.anchorKind, state.anchorTarget = nil, nil
    -- The bag already open at enable is laid out as a bag signal would (audit finding 5).
    if combinedBagShown() then
        state.bagShown = true
        scheduleLayout()
        startPoll()
    end
    return true
end

-- Registry cancels this feature's jobs and subscriptions after this returns; the ticker and the
-- pending applies are ours to drop (audit finding 5).
local function disable()
    state.enabled = false
    state.generation = state.generation + 1
    stopPoll()
    state.pending, state.pendingOrder = {}, {}
    state.flushJob, state.layoutJob = nil, nil
    hideWindow()
    if state.launcher then
        state.launcher.frame:Hide()
        state.launcher.shown = false
    end
    state.anchorKind, state.anchorTarget = nil, nil
    state.bagShown = false
    ns.Preview.SetStateObserver(nil)
end

-- Each key applies live, so /pa set never asks for a reload (audit finding 6).
local function onConfigChanged(config, key)
    readSettings(config)
    if key == "showLauncher" then
        layoutLauncher()
    elseif (key == "windowX" or key == "windowY") and state.windowShown then
        placeWindow()
    elseif key == "lastPage" and state.windowShown then
        selectPage(state.settings.lastPage, false)
    end
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    internal = true,
    label = "Settings window",
    settingsPage = PAGE.GENERAL,
    settings = {
        showLauncher = true,
        windowX = 0,
        windowY = 0,
        lastPage = FIRST_PAGE,
    },
    schema = {
        showLauncher = {
            kind = KIND.TOGGLE, label = "Show the Options button by the bags", order = 1,
        },
        windowX = {
            kind = KIND.NUMBER, label = "Window offset across", order = 2, unit = UNIT.PIXELS,
            minimum = -4000, maximum = 4000, step = 1, curated = false,
        },
        windowY = {
            kind = KIND.NUMBER, label = "Window offset up", order = 3, unit = UNIT.PIXELS,
            minimum = -4000, maximum = 4000, step = 1, curated = false,
        },
        lastPage = { kind = KIND.TEXT, label = "Last page", order = 4, maximumLength = 40, curated = false },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- The surface Debug and the harness use ------------------------------------------------------------

local function inspect()
    local controls = {}
    for variable, record in pairs(state.controls) do
        controls[variable] = {
            kind = record.presentation.kind, target = record.binding.target, value = record.value,
            widget = record.widget, row = record.row and record.row.frame, page = record.page,
            label = record.label, swatch = record.swatch, hexText = record.hexText, tick = record.tick,
            valueText = record.valueText, reset = record.reset, changed = isChanged(record),
            less = record.less, more = record.more,
        }
    end
    local entries = {}
    for featureId, entry in pairs(state.entries) do
        entries[featureId] = { group = entry.group, label = entry.label, name = entry.name,
            box = entry.box and entry.box.widget }
    end
    local pages = {}
    for id, page in pairs(state.pages) do
        local rows = {}
        for index = 1, #page.rows do
            local spec = page.rows[index].spec
            rows[index] = { kind = spec.kind, label = spec.label, frame = page.rows[index].frame,
                variable = page.rows[index].record and page.rows[index].record.variable or nil }
        end
        pages[id] = { label = page.label, child = page.child, rows = rows, height = page.height, status = page.statusText }
    end
    local editor = state.editor
    local launcher = state.launcher
    return {
        built = state.built,
        shown = state.windowShown,
        page = state.page,
        controlCount = state.controlCount,
        skipped = state.skipped,
        pending = #state.pendingOrder,
        armed = state.armed,
        holding = state.held ~= nil,
        x = state.settings.windowX,
        y = state.settings.windowY,
        showLauncher = state.settings.showLauncher,
        anchorKind = state.anchorKind,
        anchorTarget = state.anchorTarget,
        launcherShown = launcher ~= nil and launcher.shown == true,
        pollRunning = state.poll ~= nil,
        scrollOffset = state.scrollOffset,
        controls = controls,
        pages = pages,
        groups = state.groups,
        entries = entries,
        pageReset = state.window and state.window.pageReset,
        everythingReset = state.everythingButton,
        window = state.window,
        launcher = launcher,
        editor = editor and {
            frame = editor.frame, variable = editor.record and editor.record.variable or nil,
            red = editor.channels.red, green = editor.channels.green, blue = editor.channels.blue,
            hex = editor.hex, sample = editor.sample,
        } or nil,
        counters = state.counters,
    }
end

local function reset()
    if not state.enabled then
        ns.Log.Warn("the settings window is off: /pa on settingsWindow turns it on")
        return false
    end
    ns.ConfigStore.Set(FEATURE_ID, "windowX", 0)
    ns.ConfigStore.Set(FEATURE_ID, "windowY", 0)
    ns.ConfigStore.Set(FEATURE_ID, "lastPage", FIRST_PAGE)
    state.settings.windowX, state.settings.windowY, state.settings.lastPage = 0, 0, FIRST_PAGE
    if state.windowShown then
        placeWindow()
        selectPage(FIRST_PAGE, false)
    end
    ns.Log.Info("the settings window is centred again, on the Appearance page")
    return true
end

ns.SettingsWindow = {
    ORIGIN = ORIGIN,
    ANCHOR = ANCHOR,
    HIDDEN = HIDDEN,
    OUTCOME = OUTCOME,
    RESET = RESET,
    EVERYTHING = EVERYTHING,
    COUNTER_NAMES = COUNTER_NAMES,
    Toggle = toggleWindow,
    Reset = reset,
    Inspect = inspect,
    -- After /pa set and /pa on|off (section 4.4). Without a key it is the feature's switch: its place
    -- in the list and its page's status show it, whether it has a box or not (Phase 31 audit finding 3).
    Reflect = function(featureId, key)
        if key == nil then
            drawEntry(featureId)
            drawStatus(featureId)
            return
        end
        local record = state.controls[variableFor(featureId, key)]
        if record then
            reflectRecord(record)
        end
    end,
    -- Answers from state, not from the frame's shown state (audit finding 3): the scan box
    -- anchors relative to it whichever layout job runs first.
    LauncherFrame = function()
        if state.enabled and state.settings.showLauncher and state.bagShown and state.launcher then
            return state.launcher.frame
        end
        return nil
    end,
    -- For the harness and /pa options status.
    ParseHex = parseHex,
    ComposeHex = composeHex,
    ResetClick = onResetClick,
    Status = function()
        local view = inspect()
        local lines = {
            format("settings window: built=%s shown=%s page=%s controls=%d skipped=%d pending=%d position=%d,%d",
                tostring(view.built), tostring(view.shown), tostring(view.page), view.controlCount, #view.skipped,
                view.pending, view.x or 0, view.y or 0),
            format("Options button: %s, anchor %s", view.launcherShown and "shown" or "hidden", tostring(view.anchorKind)),
        }
        local chrome = ns.PanelChrome.Inspect()
        lines[#lines + 1] = format("look: %s, opacity %d%%, %d windows, %s", chrome.look, percent(chrome.opacity),
            #chrome.windows, chrome.pixelScale and format("one pixel is a scale of %.4f", chrome.pixelScale)
                or "one pixel is not known")
        for index = 1, #view.skipped do
            lines[#lines + 1] = "  skipped " .. view.skipped[index]
        end
        return lines
    end,
}
