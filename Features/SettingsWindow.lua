-- Features/SettingsWindow.lua
-- Phase 24 (Architecture/20261205-Phase24.md): PersonalAddon's settings in a window of its
-- own, after Patch 04 took the pages out of Blizzard's Options (PROJECT.md S9).
--
-- Every frame here is ours, made once at enable under UIParent through our own frames, so the
-- pad cursor never collects one (premise PAD-NAV-PANEL-DESCENDANTS-ONLY) and a click moves no
-- pad state (PAD-MOUSE-FOCUS-MANAGED-ONLY). No frame carries an enter or leave script, which is
-- why descriptions sit under their labels instead of in tooltips (section 3.4). Nothing of ours
-- is handed to Blizzard code: no Settings control, menu, colour picker or dialog.
--
-- A change is stored at once and applied a frame later through the WorkQueue, coalesced per
-- control, through the same path as /pa set (section 4.1). Values are tracked rather than read
-- back from the widgets, and every secret-capable read goes through ClientRead (section 6).

local ADDON_NAME, ns = ...

local FEATURE_ID = "settingsWindow"

local format, floor, ceil, tostring, type, pairs, ipairs = string.format, math.floor, math.ceil, tostring, type, pairs, ipairs
local min, max = math.min, math.max

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local PAGE = ns.SETTINGS_PAGE
local KIND = ns.ConfigSchema.KIND
local UNIT = ns.ConfigSchema.UNIT
local STEP = ns.WorkQueue.STEP

-- One font object, already guarded by premise GUILD-LABEL-FONT-TEMPLATE (audit finding 8).
local FONT = "GameFontHighlightSmall"

local TEXT_COLOUR = {
    label = { 1, 1, 1 },
    description = { 0.62, 0.62, 0.62 },
    header = { 1.0, 0.82, 0.0 },
}

-- Solid colours only, as on the role box: no art file is relied on.
local FILL = {
    box = { 0.10, 0.10, 0.10, 1 },
    tick = { 1.0, 0.82, 0.0, 1 },
    track = { 0.25, 0.25, 0.25, 1 },
    thumb = { 0.85, 0.85, 0.85, 1 },
    tab = { 0.15, 0.15, 0.15, 0.95 },
    tabLit = { 0.40, 0.31, 0.05, 0.95 },
    button = { 0.22, 0.22, 0.22, 0.95 },
    armed = { 0.55, 0.12, 0.12, 0.95 },
    field = { 0.04, 0.04, 0.04, 1 },
    editor = { 0.08, 0.08, 0.08, 0.95 },
}

local UNIT_SUFFIX = { [UNIT.PIXELS] = " (px)", [UNIT.FRACTION] = " (%)" }

local TARGET = { SWITCH = "Switch", KEY = "Key", PREVIEW = "Preview" }
local SHOW = {
    CHECKBOX = "Checkbox", CHOICE = "ChoiceCheckbox", SLIDER = "Slider",
    PERCENT = "PercentSlider", COLOUR = "ColourRow",
}
local ROW = {
    SECTION = "SectionHeader", GROUP = "GroupHeader", CONTROL = "ControlRow",
    PREVIEW = "PreviewRow", DEFAULTS = "DefaultsRow",
}
local ORIGIN = { LAUNCHER = "Launcher", COMMAND = "Command" }
local ANCHOR = { ABOVE_SKILLS = "AboveSkills", AT_ORIGIN = "AtOrigin", HIDDEN = "Hidden" }
local HIDDEN = { DISABLED = "Disabled", SETTING_OFF = "SettingOff", BAG_CLOSED = "BagClosed", NO_BAG = "NoBag" }
local OUTCOME = { ACCEPTED = "Accepted", REFUSED = "Refused", UNREADABLE = "Unreadable" }
local DEFAULTS = { ARMED = "Armed", RESET = "Reset", EXPIRED = "Expired" }

local PREVIEW_VARIABLE = "preview.showAll"
local PREVIEW_LABEL = "Show all windows for adjusting"
local PREVIEW_DESCRIPTION = "Shows this addon's windows with sample contents while you adjust them. A fight turns it off."

local TITLE_HEIGHT, TAB_HEIGHT, TAB_GAP, PADDING, BAR_WIDTH = 24, 20, 2, 8, 10
local BOX_SIZE, SLIDER_WIDTH, SWATCH_WIDTH, ROW_GAP = 14, 180, 44, 4
local EDITOR_HEIGHT, EDITOR_ROW = 92, 22
local HEADER_HEIGHT = 18
-- An estimate of the small font's average glyph width, to size wrapped descriptions without
-- measuring them (GetStringHeight is secret-capable).
local GLYPH_WIDTH = 5.4
local DESCRIPTION_LINES_MAXIMUM = 3

local COUNTER_NAMES = {
    "opens", "launcherClicks", "applies", "appliesRefused", "coloursInvalid", "defaultsArmed",
    "defaultsReset", "queueRefused", "rowsSkipped", "positionUnread", "previewRefused",
}

local state = {
    enabled = false,
    counters = nil,
    settings = { showLauncher = true, windowX = 0, windowY = 0, lastTab = PAGE.GENERAL },
    built = false,
    window = nil,
    tabs = {},
    tabOrder = {},
    tab = nil,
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
    armed = nil,
    armedUntil = 0,
    armJob = nil,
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

local function paint(texture, colour)
    if texture.SetColorTexture then
        texture:SetColorTexture(colour[1], colour[2], colour[3], colour[4] or 1)
    else
        texture:SetTexture(colour[1], colour[2], colour[3], colour[4] or 1)
    end
end

local function newText(parent, colour, justify)
    local text = parent:CreateFontString(nil, "OVERLAY", FONT)
    text:SetTextColor(colour[1], colour[2], colour[3])
    text:SetJustifyH(justify or "LEFT")
    return text
end

local function newFill(parent, layer, colour)
    local texture = parent:CreateTexture(nil, layer)
    paint(texture, colour)
    return texture
end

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

local function tabLabel(page)
    for index = 1, #ns.SETTINGS_TAB_ORDER do
        if ns.SETTINGS_TAB_ORDER[index].page == page then
            return ns.SETTINGS_TAB_ORDER[index].label
        end
    end
    return tostring(page)
end

local function knownPage(page)
    for index = 1, #ns.SETTINGS_TAB_ORDER do
        if ns.SETTINGS_TAB_ORDER[index].page == page then
            return true
        end
    end
    return false
end

-- Pages and rows (section 3.3) -----------------------------------------------------------------

-- The public features on each page, in each feature's declared order.
local function entriesByPage()
    local byPage = {}
    local ids = ns.Registry.PublicIds()
    for index = 1, #ids do
        local featureId = ids[index]
        local page, position = ns.Registry.PlacementOf(featureId)
        if not knownPage(page) then
            ns.Log.Once("window:unknownpage:" .. featureId, format(
                "%s names a settings page that does not exist (%s); it is shown on the General tab",
                featureId, tostring(page)))
            page = PAGE.GENERAL
        end
        local list = byPage[page] or {}
        byPage[page] = list
        list[#list + 1] = { featureId = featureId, position = position }
    end
    for _, list in pairs(byPage) do
        table.sort(list, function(left, right)
            if left.position ~= right.position then
                return left.position < right.position
            end
            return left.featureId < right.featureId
        end)
    end
    return byPage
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

-- The rows of one tab, top to bottom.
local function rowsForPage(page, entries)
    local rows = {}
    if page == PAGE.GENERAL then
        rows[#rows + 1] = {
            kind = ROW.PREVIEW, label = PREVIEW_LABEL, description = PREVIEW_DESCRIPTION,
            binding = { featureId = "preview", key = "showAll", target = TARGET.PREVIEW },
            presentation = { kind = SHOW.CHECKBOX }, indented = false,
        }
    end
    local headed = #entries >= 2
    for index = 1, #entries do
        local featureId = entries[index].featureId
        local defaults = ns.Registry.Defaults(featureId) or {}
        local label = defaults.label or featureId
        if headed then
            rows[#rows + 1] = { kind = ROW.SECTION, label = label, description = defaults.description }
        end
        rows[#rows + 1] = {
            kind = ROW.CONTROL, label = label, description = (not headed) and defaults.description or nil,
            binding = { featureId = featureId, target = TARGET.SWITCH },
            presentation = { kind = SHOW.CHECKBOX }, indented = false,
        }
        local currentGroup = nil
        local keys = ns.ConfigSchema.CuratedKeysInOrder(featureId)
        for keyIndex = 1, #keys do
            local key = keys[keyIndex]
            local declaration = ns.ConfigSchema.For(featureId, key)
            local presentation, why = presentationFor(declaration)
            if not presentation then
                state.skipped[#state.skipped + 1] = format("%s.%s (%s)", featureId, tostring(key), tostring(why))
                bump("rowsSkipped")
            else
                if declaration.group and declaration.group ~= currentGroup then
                    currentGroup = declaration.group
                    rows[#rows + 1] = { kind = ROW.GROUP, label = declaration.group, description = declaration.groupDescription }
                end
                rows[#rows + 1] = {
                    kind = ROW.CONTROL, label = labelFor(declaration, presentation),
                    description = declaration.description,
                    binding = { featureId = featureId, key = key, target = TARGET.KEY },
                    presentation = presentation, indented = true,
                }
            end
        end
    end
    rows[#rows + 1] = { kind = ROW.DEFAULTS, page = page }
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
    paint(record.swatch, { red / 255, green / 255, blue / 255, 1 })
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

-- Applying (section 4.1) ---------------------------------------------------------------------------

local function flushNow()
    local queued, order = state.pending, state.pendingOrder
    state.pending, state.pendingOrder = {}, {}
    for index = 1, #order do
        local entry = queued[order[index]]
        local binding = entry and entry.record.binding
        if binding and ns.Registry.Exists(binding.featureId) then
            if binding.target == TARGET.SWITCH then
                ns.Registry.SetEnabled(binding.featureId, entry.target == true)
                reflectRecord(entry.record)
            else
                ns.Preview.FocusFeature(binding.featureId)
                local outcome = ns.Registry.NotifyConfigChanged(binding.featureId, binding.key)
                bump("applies")
                if outcome == ns.CONFIG_RESULT.RELOAD_REQUIRED then
                    ns.Log.Once("window:reload:" .. entry.record.variable,
                        format("%s takes effect after a reload", tostring(entry.record.label)))
                end
            end
        end
    end
end

local function flushStep()
    state.flushJob = nil
    flushNow()
    return STEP.DONE
end

-- Coalesces per control: a slider dragged across five values applies once, with the last.
local function queueApply(record, target)
    local variable = record.variable
    if not state.pending[variable] then
        state.pendingOrder[#state.pendingOrder + 1] = variable
    end
    state.pending[variable] = { record = record, target = target }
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
        queueApply(record, panelValue == true)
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
    queueApply(record)
    return OUTCOME.ACCEPTED
end

-- Scrolling (section 3.5): the offset is the one we last set, the range is from our own numbers.
local function scrollRange(tab)
    local window = state.window
    if not window or not tab then
        return 0
    end
    return max(0, tab.height - window.viewHeight)
end

local function setScroll(offset)
    local window = state.window
    local tab = state.tab and state.tabs[state.tab] or nil
    if not window or not tab then
        return
    end
    local range = scrollRange(tab)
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

-- Lays a tab's rows out top to bottom, with the colour editor under its row when open.
local function layoutTab(tab)
    local y = 0
    local editor = state.editor
    for index = 1, #tab.rows do
        local row = tab.rows[index]
        row.frame:ClearAllPoints()
        row.frame:SetPoint("TOPLEFT", tab.child, "TOPLEFT", row.x, -y)
        row.frame:SetPoint("RIGHT", tab.child, "RIGHT", 0, 0)
        y = y + row.height + ROW_GAP
        if editor and editor.record and editor.record.row == row then
            editor.frame:ClearAllPoints()
            editor.frame:SetPoint("TOPLEFT", tab.child, "TOPLEFT", row.x + ns.SETTINGS_INDENT, -y)
            editor.frame:SetPoint("RIGHT", tab.child, "RIGHT", -4, 0)
            y = y + EDITOR_HEIGHT + ROW_GAP
        end
    end
    tab.height = y + PADDING
    tab.child:SetHeight(tab.height)
end

-- The colour editor (section 4.6) -------------------------------------------------------------------

local function closeEditor()
    local editor = state.editor
    if not editor or not editor.record then
        return
    end
    local tab = state.tabs[editor.record.page]
    editor.record = nil
    editor.frame:Hide()
    if editor.hex.ClearFocus then
        editor.hex:ClearFocus()
    end
    if tab then
        layoutTab(tab)
        if state.tab == tab.page then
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
    paint(editor.sample, { red / 255, green / 255, blue / 255, 1 })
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
    local tab = state.tabs[record.page]
    editor.record = record
    editor.frame:SetParent(tab.child)
    editor.frame:Show()
    syncEditor()
    layoutTab(tab)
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

-- Defaults (section 4.5) ---------------------------------------------------------------------------

local function drawDefaults(tab, armed)
    if not tab or not tab.defaults then
        return
    end
    tab.defaults.label:SetText(armed and "Click again to reset" or "Defaults")
    paint(tab.defaults.background, armed and FILL.armed or FILL.button)
end

local function disarmDefaults()
    if state.armed then
        drawDefaults(state.tabs[state.armed], false)
    end
    state.armed = nil
    state.armedUntil = 0
    if state.armJob then
        ns.WorkQueue.Cancel(state.armJob)
    end
    state.armJob = nil
end

local function armWatchStep()
    if not state.armed then
        state.armJob = nil
        return STEP.DONE
    end
    if GetTime() > state.armedUntil then
        state.armJob = nil
        disarmDefaults()
        return STEP.DONE
    end
    return STEP.CONTINUE
end

local function onDefaultsClick(page, now)
    local tab = state.tabs[page]
    if not tab then
        return nil
    end
    if state.armed == page and now <= state.armedUntil then
        local count = 0
        for index = 1, #tab.records do
            local record = tab.records[index]
            local binding = record.binding
            local defaults = ns.Registry.Defaults(binding.featureId)
            if binding.target == TARGET.KEY then
                local default = defaults and defaults.settings and defaults.settings[binding.key]
                if default ~= nil then
                    if ns.ConfigStore.Set(binding.featureId, binding.key, default) then
                        queueApply(record)
                        count = count + 1
                    end
                    reflectRecord(record)
                end
            elseif binding.target == TARGET.SWITCH then
                local wanted = defaults ~= nil and defaults.enabledByDefault == true
                queueApply(record, wanted)
                setVisual(record, wanted)
                count = count + 1
            end
        end
        disarmDefaults()
        bump("defaultsReset")
        ns.Log.Info(format("%d setting(s) on the %s tab are back to their defaults", count, tab.label))
        return DEFAULTS.RESET, count
    end
    disarmDefaults()
    state.armed = page
    state.armedUntil = now + ns.SETTINGS_DEFAULTS_CONFIRM_SECONDS
    drawDefaults(tab, true)
    bump("defaultsArmed")
    local job = ns.WorkQueue.Start(FEATURE_ID, "settings window defaults deadline", armWatchStep)
    state.armJob = job
    return DEFAULTS.ARMED, state.armedUntil
end

-- Tabs, showing and hiding (section 3.6) ---------------------------------------------------------

local function lightTab(tab, lit)
    paint(tab.button.background, lit and FILL.tabLit or FILL.tab)
end

local function selectTab(page, store)
    local tab = state.tabs[page] or state.tabs[PAGE.GENERAL]
    if not tab or not state.window then
        return
    end
    disarmDefaults()
    closeEditor()
    for _, other in pairs(state.tabs) do
        if other ~= tab then
            other.child:Hide()
            lightTab(other, false)
        end
    end
    tab.child:Show()
    lightTab(tab, true)
    state.window.scroll:SetScrollChild(tab.child)
    state.tab = tab.page
    setScroll(0)
    if store and state.settings.lastTab ~= tab.page then
        if ns.ConfigStore.Set(FEATURE_ID, "lastTab", tab.page) then
            state.settings.lastTab = tab.page
        end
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
    selectTab(state.settings.lastTab, false)
    placeWindow()
    state.window.frame:Show()
    state.windowShown = true
    bump("opens")
end

local function hideWindow()
    disarmDefaults()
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
    return min(DESCRIPTION_LINES_MAXIMUM, max(1, ceil(#text / perLine)))
end

local function newButton(parent, width, height, labelText, fill)
    local button = CreateFrame("Button", nil, parent)
    button:SetWidth(width)
    button:SetHeight(height)
    button:EnableMouse(true)
    button:RegisterForClicks("LeftButtonUp")
    button.background = newFill(button, "BACKGROUND", fill or FILL.button)
    button.background:SetAllPoints(button)
    button.label = newText(button, TEXT_COLOUR.label, "CENTER")
    button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.label:SetText(labelText)
    return button
end

local function newSlider(parent, orientation)
    local slider = CreateFrame("Slider", nil, parent)
    slider:SetOrientation(orientation)
    slider:EnableMouse(true)
    slider.track = newFill(slider, "BACKGROUND", FILL.track)
    slider.track:SetAllPoints(slider)
    local thumb = slider:CreateTexture(nil, "OVERLAY")
    paint(thumb, FILL.thumb)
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

local function buildCheckbox(record, row, x)
    local box = CreateFrame("CheckButton", nil, row)
    box:SetWidth(BOX_SIZE)
    box:SetHeight(BOX_SIZE)
    box:SetPoint("TOPLEFT", row, "TOPLEFT", x, -4)
    box:EnableMouse(true)
    box:RegisterForClicks("LeftButtonUp")
    box.background = newFill(box, "BACKGROUND", FILL.box)
    box.background:SetAllPoints(box)
    local tick = newFill(box, "ARTWORK", FILL.tick)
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

local function buildSlider(record, row)
    local presentation = record.presentation
    local slider = newSlider(row, "HORIZONTAL")
    slider:SetWidth(SLIDER_WIDTH)
    slider:SetHeight(12)
    slider:SetPoint("TOPRIGHT", row, "TOPRIGHT", -44, -5)
    slider:SetMinMaxValues(presentation.minimum, presentation.maximum)
    slider:SetValueStep(presentation.step)
    slider:SetObeyStepOnDrag(true)
    local text = newText(row, TEXT_COLOUR.label, "RIGHT")
    text:SetPoint("TOPRIGHT", row, "TOPRIGHT", -2, -5)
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
        onControlChanged(record, snapped)
    end)
    record.widget, record.valueText = slider, text
    return slider
end

local function buildSwatch(record, row)
    local button = CreateFrame("Button", nil, row)
    button:SetWidth(SWATCH_WIDTH)
    button:SetHeight(14)
    button:SetPoint("TOPRIGHT", row, "TOPRIGHT", -58, -4)
    button:EnableMouse(true)
    button:RegisterForClicks("LeftButtonUp")
    local swatch = button:CreateTexture(nil, "ARTWORK")
    swatch:SetAllPoints(button)
    paint(swatch, { 1, 1, 1, 1 })
    local hexText = newText(row, TEXT_COLOUR.label, "LEFT")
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
    local background = newFill(frame, "BACKGROUND", FILL.editor)
    background:SetAllPoints(frame)
    local editor = { frame = frame, channels = {}, values = { red = 255, green = 255, blue = 255 } }
    local names = { { key = "red", label = "Red" }, { key = "green", label = "Green" }, { key = "blue", label = "Blue" } }
    for index = 1, #names do
        local channel = names[index]
        local label = newText(frame, TEXT_COLOUR.label, "LEFT")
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
        local text = newText(frame, TEXT_COLOUR.label, "LEFT")
        text:SetPoint("TOPLEFT", slider, "TOPRIGHT", 6, 1)
        text:SetWidth(30)
        slider:SetScript("OnValueChanged", function(_, value)
            onChannelChanged(channel.key, value)
        end)
        editor.channels[channel.key] = { slider = slider, text = text }
    end
    local hexLabel = newText(frame, TEXT_COLOUR.label, "LEFT")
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
    local field = newFill(hex, "BACKGROUND", FILL.field)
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
    paint(sample, { 1, 1, 1, 1 })
    editor.hex, editor.sample = hex, sample
    return editor
end

local function buildRow(tab, spec, width)
    local row = CreateFrame("Frame", nil, tab.child)
    local x = spec.indented and ns.SETTINGS_INDENT or 0
    local entry = { frame = row, x = x, spec = spec }
    if spec.kind == ROW.SECTION or spec.kind == ROW.GROUP then
        local label = newText(row, TEXT_COLOUR.header, "LEFT")
        label:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -2)
        label:SetText(spec.label)
        local lines = descriptionLines(spec.description, width - x)
        local height = HEADER_HEIGHT
        if lines > 0 then
            local description = newText(row, TEXT_COLOUR.description, "LEFT")
            description:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -2)
            description:SetWidth(width - x)
            description:SetHeight(lines * ns.SETTINGS_DESCRIPTION_HEIGHT)
            description:SetWordWrap(true)
            description:SetText(spec.description)
            height = height + lines * ns.SETTINGS_DESCRIPTION_HEIGHT
        end
        entry.height = height + (spec.kind == ROW.SECTION and 6 or 2)
    elseif spec.kind == ROW.DEFAULTS then
        local button = newButton(row, 140, 20, "Defaults")
        button:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -6)
        local page = spec.page
        button:SetScript("OnClick", function()
            onDefaultsClick(page, GetTime())
        end)
        tab.defaults = button
        entry.height = 30
    else
        local binding = spec.binding
        local variable = binding.target == TARGET.PREVIEW and PREVIEW_VARIABLE or variableFor(binding.featureId, binding.key)
        local record = {
            variable = variable, binding = binding, presentation = spec.presentation,
            label = spec.label, page = tab.page, row = entry, value = nil,
        }
        local labelX = 0
        local kind = spec.presentation.kind
        if kind == SHOW.CHECKBOX or kind == SHOW.CHOICE then
            buildCheckbox(record, row, 0)
            labelX = BOX_SIZE + 6
        elseif kind == SHOW.SLIDER or kind == SHOW.PERCENT then
            buildSlider(record, row)
        elseif kind == SHOW.COLOUR then
            buildSwatch(record, row)
        end
        local label = newText(row, TEXT_COLOUR.label, "LEFT")
        label:SetPoint("TOPLEFT", row, "TOPLEFT", labelX, -5)
        label:SetText(spec.label)
        local lines = descriptionLines(spec.description, width - x - labelX)
        local height = ns.SETTINGS_ROW_HEIGHT
        if lines > 0 then
            local description = newText(row, TEXT_COLOUR.description, "LEFT")
            description:SetPoint("TOPLEFT", row, "TOPLEFT", labelX, -ns.SETTINGS_ROW_HEIGHT + 2)
            description:SetWidth(width - x - labelX)
            description:SetHeight(lines * ns.SETTINGS_DESCRIPTION_HEIGHT)
            description:SetWordWrap(true)
            description:SetText(spec.description)
            height = height + lines * ns.SETTINGS_DESCRIPTION_HEIGHT
        end
        entry.height = height
        entry.record = record
        state.controls[variable] = record
        tab.records[#tab.records + 1] = record
        state.controlCount = state.controlCount + 1
    end
    row:SetHeight(entry.height)
    tab.rows[#tab.rows + 1] = entry
    return entry
end

local function buildWindow()
    local width, height = ns.SETTINGS_WINDOW_WIDTH, ns.SETTINGS_WINDOW_HEIGHT
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonSettings",
        width = width,
        height = height,
        alpha = 0.95,
        strata = ns.SETTINGS_WINDOW_STRATA,
        ownerKey = "settingswindow",
        ownerLabel = "the settings window",
    })
    local frame = chrome.frame
    frame:Hide()
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    local window = { chrome = chrome, frame = frame, tabButtons = {} }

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
    local title = newText(titleBar, TEXT_COLOUR.header, "LEFT")
    title:SetPoint("LEFT", titleBar, "LEFT", PADDING, 0)
    title:SetText("PersonalAddon " .. tostring(ns.VERSION))
    window.titleBar = titleBar

    local close = newButton(frame, 18, 18, "x")
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -4, -3)
    close:SetScript("OnClick", function()
        hideWindow()
    end)
    window.close = close

    -- Tabs across the top, wrapping to a second row only if the labels do not fit (N1).
    local x, rowIndex = PADDING, 0
    for index = 1, #ns.SETTINGS_TAB_ORDER do
        local entry = ns.SETTINGS_TAB_ORDER[index]
        local tabWidth = max(56, floor(#entry.label * 6.2 + 16))
        if x + tabWidth > width - PADDING then
            x, rowIndex = PADDING, rowIndex + 1
        end
        local button = newButton(frame, tabWidth, TAB_HEIGHT, entry.label, FILL.tab)
        button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -TITLE_HEIGHT - rowIndex * (TAB_HEIGHT + TAB_GAP))
        local page = entry.page
        button:SetScript("OnClick", function()
            selectTab(page, true)
        end)
        window.tabButtons[page] = button
        x = x + tabWidth + TAB_GAP
    end
    local tabsHeight = (rowIndex + 1) * (TAB_HEIGHT + TAB_GAP)
    local top = TITLE_HEIGHT + tabsHeight + 6

    local scroll = CreateFrame("ScrollFrame", nil, frame)
    scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", PADDING, -top)
    scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -(PADDING + BAR_WIDTH + 4), PADDING)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(_, delta)
        setScroll(state.scrollOffset - (delta or 0) * ns.SETTINGS_SCROLL_STEP)
    end)
    window.scroll = scroll
    window.viewWidth = width - 2 * PADDING - BAR_WIDTH - 4
    window.viewHeight = height - top - PADDING

    local bar = newSlider(frame, "VERTICAL")
    bar:SetWidth(BAR_WIDTH)
    bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PADDING, -top)
    bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -PADDING, PADDING)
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
        alpha = 0.8,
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
    local window = buildWindow()
    state.window = window
    local byPage = entriesByPage()
    for index = 1, #ns.SETTINGS_TAB_ORDER do
        local entry = ns.SETTINGS_TAB_ORDER[index]
        local child = CreateFrame("Frame", nil, window.scroll)
        child:SetWidth(window.viewWidth)
        child:Hide()
        local tab = { page = entry.page, label = entry.label, child = child, rows = {}, records = {},
            height = 0, button = window.tabButtons[entry.page] }
        state.tabs[entry.page] = tab
        state.tabOrder[#state.tabOrder + 1] = tab
        local specs = rowsForPage(entry.page, byPage[entry.page] or {})
        for specIndex = 1, #specs do
            buildRow(tab, specs[specIndex], window.viewWidth)
        end
        layoutTab(tab)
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
    state.settings.lastTab = knownPage(settings.lastTab) and settings.lastTab or PAGE.GENERAL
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
    disarmDefaults()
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
    elseif key == "lastTab" and state.windowShown then
        selectTab(state.settings.lastTab, false)
    end
    return ns.CONFIG_RESULT.APPLIED
end

local function tabChoices()
    local choices = {}
    for index = 1, #ns.SETTINGS_TAB_ORDER do
        local entry = ns.SETTINGS_TAB_ORDER[index]
        choices[index] = { value = entry.page, label = entry.label }
    end
    return choices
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
        lastTab = PAGE.GENERAL,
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
        lastTab = {
            kind = KIND.CHOICE, label = "Last tab", order = 4, choices = tabChoices(), curated = false,
        },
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
            valueText = record.valueText,
        }
    end
    local tabs = {}
    for page, tab in pairs(state.tabs) do
        local kinds = {}
        for index = 1, #tab.rows do
            local spec = tab.rows[index].spec
            kinds[index] = {
                kind = spec.kind, label = spec.label, indented = spec.indented == true,
                variable = tab.rows[index].record and tab.rows[index].record.variable or nil,
                frame = tab.rows[index].frame,
            }
        end
        tabs[page] = { label = tab.label, child = tab.child, rows = kinds, height = tab.height,
            button = tab.button, defaults = tab.defaults }
    end
    local editor = state.editor
    local launcher = state.launcher
    return {
        built = state.built,
        shown = state.windowShown,
        tab = state.tab,
        controlCount = state.controlCount,
        skipped = state.skipped,
        pending = #state.pendingOrder,
        armed = state.armed,
        x = state.settings.windowX,
        y = state.settings.windowY,
        showLauncher = state.settings.showLauncher,
        anchorKind = state.anchorKind,
        anchorTarget = state.anchorTarget,
        launcherShown = launcher ~= nil and launcher.shown == true,
        pollRunning = state.poll ~= nil,
        scrollOffset = state.scrollOffset,
        controls = controls,
        tabs = tabs,
        tabOrder = state.tabOrder,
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
    ns.ConfigStore.Set(FEATURE_ID, "lastTab", PAGE.GENERAL)
    state.settings.windowX, state.settings.windowY, state.settings.lastTab = 0, 0, PAGE.GENERAL
    if state.windowShown then
        placeWindow()
        selectTab(PAGE.GENERAL, false)
    end
    ns.Log.Info("the settings window is centred again, on the General tab")
    return true
end

ns.SettingsWindow = {
    ORIGIN = ORIGIN,
    ANCHOR = ANCHOR,
    HIDDEN = HIDDEN,
    OUTCOME = OUTCOME,
    DEFAULTS = DEFAULTS,
    COUNTER_NAMES = COUNTER_NAMES,
    Toggle = toggleWindow,
    Reset = reset,
    Inspect = inspect,
    -- After /pa set and /pa on|off (section 4.4). A key nil means the feature's switch.
    Reflect = function(featureId, key)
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
    DefaultsClick = onDefaultsClick,
    Status = function()
        local view = inspect()
        local lines = {
            format("settings window: built=%s shown=%s tab=%s controls=%d skipped=%d pending=%d position=%d,%d",
                tostring(view.built), tostring(view.shown), tostring(view.tab), view.controlCount, #view.skipped,
                view.pending, view.x or 0, view.y or 0),
            format("Options button: %s, anchor %s", view.launcherShown and "shown" or "hidden", tostring(view.anchorKind)),
        }
        for index = 1, #view.skipped do
            lines[#lines + 1] = "  skipped " .. view.skipped[index]
        end
        return lines
    end,
}
