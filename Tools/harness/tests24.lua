-- Phase 24 offline checks (Architecture/20261205-Phase24.md section 13.1).
-- Sessions: "phase24", everything on; "phase24-noskills", the skills window off from login.
-- Check names follow the design's groups: W the window, T tabs and rows, A applying,
-- R reflecting, D Defaults, K colours, L the Options button, S mouse only, P position,
-- V the version.

local ns = HARNESS_NS
local format = string.format
local passed, failures = 0, {}
HARNESS.expectedFaults = {}

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failures[#failures + 1] = name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")
    end
end

local function slash(text)
    SlashCmdList.PERSONALADDON_DEBUG(text)
end

local function chatSince(mark)
    local lines = {}
    for index = mark + 1, #HARNESS.chat do
        lines[#lines + 1] = HARNESS.chat[index]
    end
    return table.concat(lines, "\n")
end

local function occurrences(text, needle)
    local count, from = 0, 1
    while true do
        local at = text:find(needle, from, true)
        if not at then
            return count
        end
        count, from = count + 1, at + #needle
    end
end

local function counter(name)
    local counters = ns.Diagnostics.CountersFor("settingsWindow")
    return counters and counters[name] or 0
end

local function frames(count)
    for _ = 1, count do
        HARNESS.frame()
    end
end

local SESSION = HARNESS_SESSION
local NOSKILLS = SESSION == "phase24-noskills"
local KIND = ns.ConfigSchema.KIND
local PAGE = ns.SETTINGS_PAGE

-- Before login -----------------------------------------------------------------------------------

UISpecialFrames = {}
StaticPopupDialogs = {}

-- T8-T10: a public feature with keys the window cannot show, and one naming no known page.
ns.Registry.Register("zzWindowTest", {
    enabledByDefault = true,
    label = "Window test",
    settingsPage = PAGE.QUESTS,
    settingsOrder = 999,
    settings = { note = "x", mode = "a", side = "left" },
    schema = {
        note = { kind = KIND.TEXT, label = "Note", order = 1, maximumLength = 10 },
        mode = { kind = KIND.CHOICE, label = "Mode", order = 2,
            choices = { { value = "a", label = "A" }, { value = "b", label = "B" }, { value = "c", label = "C" } } },
        side = { kind = KIND.CHOICE, label = "Side", order = 3,
            choices = { { value = "left", label = "Left" }, { value = "right", label = "Right" } } },
    },
}, { enable = function() return true end, disable = function() end })
ns.Registry.Register("zzWindowElsewhere", {
    enabledByDefault = true,
    label = "Window elsewhere",
    settingsPage = "Nowhere",
    settings = {},
    schema = {},
}, { enable = function() return true end, disable = function() end })

if NOSKILLS then
    PersonalAddonDB = { schemaVersion = 1, features = {
        equippedSkills = { enabled = false, settings = {} },
    } }
end

local bootMark = #HARNESS.chat
HARNESS.fire("ADDON_LOADED", "PersonalAddon")
HARNESS.fire("PLAYER_LOGIN")
HARNESS.frame()
HARNESS.fire("PLAYER_ENTERING_WORLD")
HARNESS.frame()
local bootChat = chatSince(bootMark)

local Window = ns.SettingsWindow
local function view()
    return Window.Inspect()
end
local function control(variable)
    return view().controls[variable]
end

check("V1 the version is Phase 24's", ns.VERSION == "1.14.0-phase24", ns.VERSION)

local function openBag()
    ContainerFrameCombinedBags:Show()
    frames(2)
end

local function closeBag()
    ContainerFrameCombinedBags:Hide()
    frames(2)
end

-- The body runs under pcall, so a breakage that raises still reports the checks before it.
local function body()
if NOSKILLS then
    -- L3: at the origin, and the scan box under it, in both callback orders ------------------------
    for _, reversed in ipairs({ false, true }) do
        HARNESS.reverseCallbacks = reversed
        openBag()
        local launcher = view().launcher.frame
        local box = _G.PersonalAddonAuctionScan
        local boxPoint = box and box.points and box.points[1]
        check(format("L3 at the origin with the skills window off (reversed=%s)", tostring(reversed)),
            view().anchorKind == Window.ANCHOR.AT_ORIGIN and view().launcherShown == true,
            tostring(view().anchorKind))
        check(format("L3 the scan box hangs under the Options button (reversed=%s)", tostring(reversed)),
            boxPoint ~= nil and boxPoint[2] == launcher and box.shown == true,
            boxPoint and tostring(boxPoint[2] and boxPoint[2].name))
        closeBag()
    end
    HARNESS.reverseCallbacks = false
else
    local v = view()
    local window = v.window

    -- W1, T: the window as built ----------------------------------------------------------------
    check("W1 built once at enable, hidden", v.built == true and v.shown == false
        and _G.PersonalAddonSettings == window.frame and window.frame.shown == false)

    local labels = {}
    for index = 1, #v.tabOrder do
        labels[index] = v.tabOrder[index].label
    end
    local expected = {}
    for index = 1, #ns.SETTINGS_TAB_ORDER do
        expected[index] = ns.SETTINGS_TAB_ORDER[index].label
    end
    check("T1 seven tabs in order", table.concat(labels, "|") == table.concat(expected, "|"), table.concat(labels, "|"))

    local misplaced = {}
    for _, featureId in ipairs(ns.Registry.PublicIds()) do
        local page = ns.Registry.PlacementOf(featureId)
        local known = false
        for index = 1, #ns.SETTINGS_TAB_ORDER do
            if ns.SETTINGS_TAB_ORDER[index].page == page then
                known = true
            end
        end
        local record = v.controls[featureId .. ".enabled"]
        if not record or record.page ~= (known and page or PAGE.GENERAL) then
            misplaced[#misplaced + 1] = featureId
        end
    end
    check("T2 every public feature on its page", #misplaced == 0, table.concat(misplaced, ","))
    check("T2 internal features absent", v.controls["settingsWindow.enabled"] == nil
        and v.controls["recipeIndex.enabled"] == nil)

    local general = v.tabs[PAGE.GENERAL]
    check("T3 General starts with the preview toggle", general.rows[1].kind == "PreviewRow"
        and general.rows[1].variable == "preview.showAll", general.rows[1].kind)

    local headingWrong = {}
    for page, tab in pairs(v.tabs) do
        local switches, sections = 0, 0
        for index = 1, #tab.rows do
            local row = tab.rows[index]
            if row.kind == "SectionHeader" then
                sections = sections + 1
            elseif row.variable and v.controls[row.variable] and v.controls[row.variable].target == "Switch" then
                switches = switches + 1
            end
        end
        local wanted = switches >= 2 and switches or 0
        if sections ~= wanted then
            headingWrong[#headingWrong + 1] = format("%s:%d/%d", page, sections, switches)
        end
    end
    check("T4 section headers only on pages with two or more features", #headingWrong == 0, table.concat(headingWrong, ","))

    local plates = v.tabs[PAGE.NAMEPLATES].rows
    local groupBefore, switchUnindented, optionIndented = false, false, false
    for index = 1, #plates do
        local row = plates[index]
        if row.label == "Can fight you, or you them" then
            local previous = plates[index - 1]
            groupBefore = previous ~= nil and previous.kind == "GroupHeader" and previous.label == "Player names"
            optionIndented = row.indented
        end
        if row.variable == "nameplates.enabled" then
            switchUnindented = not row.indented
        end
    end
    check("T5 switch first and unindented, options indented, a group header before its group",
        groupBefore and switchUnindented and optionIndented,
        format("%s/%s/%s", tostring(groupBefore), tostring(switchUnindented), tostring(optionIndented)))

    local pixels, percents = false, false
    for _, record in pairs(v.controls) do
        if type(record.label) == "string" then
            pixels = pixels or record.label:sub(-5) == " (px)"
            percents = percents or record.label:sub(-4) == " (%)"
        end
    end
    check("T6 labels carry their units", pixels and percents)

    local cut = v.controls["itemAdvice.auctionCut"]
    check("T7 a Fraction is a percent slider in whole percent", cut ~= nil and cut.kind == "PercentSlider"
        and cut.widget.minimum == 0 and cut.widget.maximum == 100 and cut.widget.step == 5,
        cut and cut.kind)

    local side = v.controls["zzWindowTest.side"]
    check("T8 a two-value choice is a checkbox labelled with its second choice",
        side ~= nil and side.kind == "ChoiceCheckbox" and side.label == "Right", side and side.label)

    local skipped = v.skipped
    check("T9 the test feature's text and three-way keys are skipped, and nothing else",
        #skipped == 2 and skipped[1]:find("zzWindowTest.note (", 1, true) == 1
        and skipped[2]:find("zzWindowTest.mode (3 choices", 1, true) == 1, table.concat(skipped, " | "))

    check("T10 an unknown page goes to General, said once",
        v.controls["zzWindowElsewhere.enabled"] ~= nil and v.controls["zzWindowElsewhere.enabled"].page == PAGE.GENERAL
        and occurrences(bootChat, "names a settings page that does not exist") == 1)

    -- P1, W2, W3: showing and hiding --------------------------------------------------------------
    slash("options")
    v = view()
    local point = window.frame.points[1]
    check("W2 /pa options shows it", v.shown == true and window.frame.shown == true)
    check("P1 the first show is centred", v.x == 0 and v.y == 0 and point ~= nil and point[1] == "CENTER"
        and point[2] == UIParent and point[4] == 0 and point[5] == 0)
    slash("options")
    check("W2 again hides it", view().shown == false and window.frame.shown == false)
    slash("options")
    HARNESS.click(window.close)
    check("W3 the close button hides it", view().shown == false and window.frame.shown == false)
    slash("options")

    -- A: applying ----------------------------------------------------------------------------------
    HARNESS.click(window.tabButtons[PAGE.TRADE])
    local usedIn = control("itemAdvice.showUsedIn")
    local appliesBefore = counter("applies")
    HARNESS.click(usedIn.widget)
    check("A1 a checkbox stores at once", ns.ConfigStore.Get("itemAdvice", "showUsedIn") == false)
    check("A1 and applies one frame later", counter("applies") == appliesBefore)
    HARNESS.frame()
    check("A1 applied", counter("applies") == appliesBefore + 1, counter("applies"))
    HARNESS.click(usedIn.widget)
    HARNESS.frame()

    local age = control("itemAdvice.priceMaxAgeDays")
    appliesBefore = counter("applies")
    for value = 3, 7 do
        HARNESS.slide(age.widget, value)
    end
    HARNESS.frame()
    check("A2 a slide through five values applies once, with the last",
        counter("applies") == appliesBefore + 1 and ns.ConfigStore.Get("itemAdvice", "priceMaxAgeDays") == 7,
        format("%d applies, %s", counter("applies") - appliesBefore, tostring(ns.ConfigStore.Get("itemAdvice", "priceMaxAgeDays"))))

    local realSet = ns.ConfigStore.Set
    ns.ConfigStore.Set = function(featureId, key, value)
        if featureId == "itemAdvice" and key == "showAdvice" then
            return false, "the harness refuses"
        end
        return realSet(featureId, key, value)
    end
    local mark = #HARNESS.chat
    local advice = control("itemAdvice.showAdvice")
    HARNESS.click(advice.widget)
    ns.ConfigStore.Set = realSet
    check("A3 a refused value goes back and says one line", control("itemAdvice.showAdvice").value == true
        and ns.ConfigStore.Get("itemAdvice", "showAdvice") == true
        and chatSince(mark):find("the store refused", 1, true) ~= nil, chatSince(mark))

    local toastSwitch = control("toasts.enabled")
    HARNESS.click(toastSwitch.widget)
    local storedBeforeFlush, stateBeforeFlush = ns.ConfigStore.IsEnabled("toasts"), ns.Registry.State("toasts")
    HARNESS.frame()
    check("A4 a switch reaches SetEnabled on the flush", stateBeforeFlush == ns.FEATURE_STATE.ENABLED
        and ns.Registry.State("toasts") ~= ns.FEATURE_STATE.ENABLED,
        format("%s -> %s", tostring(stateBeforeFlush), tostring(ns.Registry.State("toasts"))))
    check("A8 the flush passes the clicked state, and the store is untouched until then",
        storedBeforeFlush == true and ns.Registry.State("toasts") == ns.FEATURE_STATE.DISABLED
        and ns.ConfigStore.IsEnabled("toasts") == false,
        format("%s/%s/%s", tostring(storedBeforeFlush), tostring(ns.Registry.State("toasts")),
            tostring(ns.ConfigStore.IsEnabled("toasts"))))
    HARNESS.click(control("toasts.enabled").widget)
    HARNESS.frame()

    local margin = control("itemAdvice.auctionMargin")
    HARNESS.slide(margin.widget, 80)
    check("A5 a percent slider's 80 is stored as 0.8", ns.ConfigStore.Get("itemAdvice", "auctionMargin") == 0.8,
        ns.ConfigStore.Get("itemAdvice", "auctionMargin"))
    HARNESS.slide(margin.widget, 0)
    HARNESS.frame()

    ns.Preview.SetEnabled(true)
    HARNESS.click(window.tabButtons[PAGE.COMBAT])
    local width = control("threatPanel.panelWidth")
    HARNESS.slide(width.widget, 160)
    HARNESS.frame()
    check("A6 a key's apply focuses its feature's window",
        ns.Preview.Inspect().focus[ns.PREVIEW_GROUP.PLAYER_FRAME] == ns.PREVIEW_PANEL.THREAT_PANEL,
        tostring(ns.Preview.Inspect().focus[ns.PREVIEW_GROUP.PLAYER_FRAME]))
    ns.Preview.SetEnabled(false)
    HARNESS.slide(width.widget, 200)
    HARNESS.frame()

    local realStart = ns.WorkQueue.Start
    ns.WorkQueue.Start = function() return nil, "QueueFull" end
    appliesBefore = counter("applies")
    mark = #HARNESS.chat
    HARNESS.click(window.tabButtons[PAGE.TRADE])
    HARNESS.click(control("itemAdvice.showUsedIn").widget)
    ns.WorkQueue.Start = realStart
    check("A7 a refused queue applies at once and says so once", counter("applies") == appliesBefore + 1
        and counter("queueRefused") == 1 and chatSince(mark):find("applies at once", 1, true) ~= nil, chatSince(mark))
    HARNESS.click(control("itemAdvice.showUsedIn").widget)
    HARNESS.frame()

    -- R: reflecting ---------------------------------------------------------------------------------
    slash("set itemAdvice priceMaxAgeDays 9")
    check("R1 /pa set moves the open window's control", control("itemAdvice.priceMaxAgeDays").value == 9
        and control("itemAdvice.priceMaxAgeDays").widget.value == 9)
    slash("off toasts")
    check("R2 /pa off unchecks the switch", control("toasts.enabled").value == false)
    slash("on toasts")
    check("R2 /pa on checks it", control("toasts.enabled").value == true)

    local sets = 0
    ns.ConfigStore.Set = function(...)
        sets = sets + 1
        return realSet(...)
    end
    Window.Reflect("itemAdvice", "priceMaxAgeDays")
    Window.Reflect("toasts", nil)
    ns.ConfigStore.Set = realSet
    check("R3 reflecting stores nothing", sets == 0, sets)

    HARNESS.click(window.tabButtons[PAGE.GENERAL])
    local preview = control("preview.showAll")
    HARNESS.click(preview.widget)
    check("R4 the toggle turns the preview on", ns.Preview.IsEnabled() == true and control("preview.showAll").value == true)
    HARNESS.fire("PLAYER_REGEN_DISABLED")
    HARNESS.frame()
    check("R4 a fight ends it and unchecks the toggle", ns.Preview.IsEnabled() == false
        and control("preview.showAll").value == false)
    HARNESS.fire("PLAYER_REGEN_ENABLED")
    HARNESS.frame()

    local realPreview = ns.Preview.SetEnabled
    ns.Preview.SetEnabled = function() return {} end
    mark = #HARNESS.chat
    HARNESS.click(control("preview.showAll").widget)
    ns.Preview.SetEnabled = realPreview
    check("R5 a refused turn-on leaves the toggle off and says one line", control("preview.showAll").value == false
        and counter("previewRefused") == 1 and chatSince(mark):find("could not start", 1, true) ~= nil, chatSince(mark))

    ns.Preview.SetStateObserver(nil)
    slash("options")
    ns.Preview.SetEnabled(true)
    slash("options")
    check("R6 showing the window reads the preview's state", control("preview.showAll").value == true)
    ns.Preview.SetEnabled(false)
    slash("off settingsWindow")
    slash("on settingsWindow")
    slash("options")

    -- D: Defaults -----------------------------------------------------------------------------------
    local trade = view().tabs[PAGE.TRADE]
    HARNESS.click(window.tabButtons[PAGE.TRADE])
    HARNESS.click(trade.defaults)
    check("D1 the first click arms and relabels", view().armed == PAGE.TRADE
        and trade.defaults.label.text == "Click again to reset", trade.defaults.label.text)
    local agedWhenArmed = ns.ConfigStore.Get("itemAdvice", "priceMaxAgeDays")
    local expectedCount = 0
    for index = 1, #trade.rows do
        local row = trade.rows[index]
        local record = row.variable and view().controls[row.variable]
        if record and (record.target == "Key" or record.target == "Switch") then
            expectedCount = expectedCount + 1
        end
    end
    local resetsBefore = counter("defaultsReset")
    mark = #HARNESS.chat
    HARNESS.click(trade.defaults)
    HARNESS.frame()
    check("D2 the first click resets nothing; a second resets the tab, and counts", agedWhenArmed == 9
        and ns.ConfigStore.Get("itemAdvice", "priceMaxAgeDays") == 7
        and counter("defaultsReset") == resetsBefore + 1
        and chatSince(mark):find(format("%d setting(s) on the Auction & professions tab", expectedCount), 1, true) ~= nil,
        chatSince(mark))

    HARNESS.click(trade.defaults)
    HARNESS.now = HARNESS.now + 5
    resetsBefore = counter("defaultsReset")
    HARNESS.click(trade.defaults)
    check("D3 a click after the deadline arms again", view().armed == PAGE.TRADE and counter("defaultsReset") == resetsBefore)
    HARNESS.click(window.tabButtons[PAGE.COMBAT])
    check("D4 switching tabs disarms", view().armed == nil)
    HARNESS.click(window.tabButtons[PAGE.TRADE])
    HARNESS.click(trade.defaults)
    HARNESS.advance(5)
    check("D5 the deadline passing relabels without a click", view().armed == nil
        and trade.defaults.label.text == "Defaults", trade.defaults.label.text)

    HARNESS.click(window.tabButtons[PAGE.GENERAL])
    HARNESS.click(control("preview.showAll").widget)
    local generalTab = view().tabs[PAGE.GENERAL]
    HARNESS.click(generalTab.defaults)
    HARNESS.click(generalTab.defaults)
    HARNESS.frame()
    ns.ConfigStore.Set("zzWindowTest", "note", "y")
    slash("off zzWindowTest")
    local quests = view().tabs[PAGE.QUESTS]
    HARNESS.click(window.tabButtons[PAGE.QUESTS])
    local questsCount = 0
    for index = 1, #quests.rows do
        local row = quests.rows[index]
        local record = row.variable and view().controls[row.variable]
        if record and (record.target == "Key" or record.target == "Switch") then
            questsCount = questsCount + 1
        end
    end
    mark = #HARNESS.chat
    HARNESS.click(quests.defaults)
    HARNESS.click(quests.defaults)
    HARNESS.frame()
    check("D6 the preview and skipped keys are untouched", ns.Preview.IsEnabled() == true
        and ns.ConfigStore.Get("zzWindowTest", "note") == "y")
    check("D7 a switch reset reaches SetEnabled, and the count is every key and switch",
        ns.Registry.State("zzWindowTest") == ns.FEATURE_STATE.ENABLED
        and chatSince(mark):find(format("%d setting(s) on the Quests tab", questsCount), 1, true) ~= nil,
        chatSince(mark))
    ns.Preview.SetEnabled(false)

    -- K: colours -------------------------------------------------------------------------------------
    HARNESS.click(window.tabButtons[PAGE.NAMEPLATES])
    local colourVariables = {}
    for _, row in ipairs(view().tabs[PAGE.NAMEPLATES].rows) do
        local record = row.variable and view().controls[row.variable]
        if record and record.kind == "ColourRow" then
            colourVariables[#colourVariables + 1] = row.variable
        end
    end
    local first, second = colourVariables[1], colourVariables[2]
    HARNESS.click(control(first).widget)
    local editorOne = view().editor.variable
    HARNESS.click(control(second).widget)
    check("K1 a swatch opens the editor, and another swatch moves it", editorOne == first
        and view().editor.variable == second, format("%s/%s", tostring(editorOne), tostring(view().editor.variable)))
    local featureId, key = second:match("^([^.]+)%.(.+)$")
    local stored = ns.ConfigStore.Get(featureId, key)
    local green, blue = tonumber(stored:sub(3, 4), 16), tonumber(stored:sub(5, 6), 16)
    HARNESS.slide(view().editor.red.slider, 0)
    check("K2 a slider recomposes the hex and stores it",
        ns.ConfigStore.Get(featureId, key) == Window.ComposeHex(0, green, blue), ns.ConfigStore.Get(featureId, key))
    HARNESS.typeInto(view().editor.hex, "#A1B2C3")
    check("K3 the hex box takes #A1B2C3 as a1b2c3", ns.ConfigStore.Get(featureId, key) == "a1b2c3",
        ns.ConfigStore.Get(featureId, key))
    mark = #HARNESS.chat
    local invalidBefore = counter("coloursInvalid")
    HARNESS.typeInto(view().editor.hex, "12345")
    HARNESS.typeInto(view().editor.hex, "zz11zz")
    check("K4 five digits and non-hex text keep the colour, say a line and count",
        ns.ConfigStore.Get(featureId, key) == "a1b2c3"
        and counter("coloursInvalid") == invalidBefore + 2 and chatSince(mark):find("that is not a colour", 1, true) ~= nil,
        ns.ConfigStore.Get(featureId, key))
    local box = view().editor.hex
    box:SetText("123456")
    HARNESS.escapeIn(box)
    check("K5 Escape puts the stored colour back", box.text == "a1b2c3", box.text)
    slash("set " .. featureId .. " " .. key .. " 102030")
    check("K6 /pa set moves an open editor", view().editor.hex.text == "102030"
        and view().editor.red.slider.value == 16, view().editor.hex.text)

    local platesTab = view().tabs[PAGE.NAMEPLATES]
    local openHeight = platesTab.height
    local nextRow
    for index, row in ipairs(platesTab.rows) do
        if row.variable == second then
            nextRow = platesTab.rows[index + 1]
        end
    end
    local openY = nextRow and nextRow.frame.points[1][5]
    HARNESS.click(control(second).widget)
    local closedHeight = view().tabs[PAGE.NAMEPLATES].height
    local closedY = nextRow and nextRow.frame.points[1][5]
    check("K7 the editor moves the next row down and lengthens the child; closing restores both",
        view().editor.variable == nil and openHeight > closedHeight and openY ~= nil
        and closedY - openY == openHeight - closedHeight,
        format("%s/%s %s/%s", tostring(openHeight), tostring(closedHeight), tostring(openY), tostring(closedY)))
    HARNESS.click(control(second).widget)
    HARNESS.click(window.tabButtons[PAGE.COMBAT])
    check("K7 a tab switch closes the editor", view().editor.variable == nil)
    slash("set " .. featureId .. " " .. key .. " " .. stored)

    -- P: position -------------------------------------------------------------------------------------
    HARNESS.dragTo(window.frame, window.titleBar, 120.4, -33.6)
    check("P2 a drag stores whole-pixel offsets", view().x == 120 and view().y == -34
        and ns.ConfigStore.Get("settingsWindow", "windowX") == 120, format("%s,%s", tostring(view().x), tostring(view().y)))
    slash("options")
    slash("off settingsWindow")
    slash("on settingsWindow")
    slash("options")
    local again = window.frame.points[1]
    check("P3 the stored position comes back", again ~= nil and again[4] == 120 and again[5] == -34)
    HARNESS.withholdCenter = true
    local unreadBefore = counter("positionUnread")
    HARNESS.dragTo(window.frame, window.titleBar, 300, 300)
    HARNESS.withholdCenter = false
    check("P5 a withheld centre keeps the stored position", view().x == 120 and view().y == -34
        and counter("positionUnread") == unreadBefore + 1)
    HARNESS.click(window.tabButtons[PAGE.COMBAT])
    check("P6 a tab click stores lastTab", ns.ConfigStore.Get("settingsWindow", "lastTab") == PAGE.COMBAT)
    slash("options")
    slash("options reset")
    check("P4 /pa options reset stores 0, 0 and General", ns.ConfigStore.Get("settingsWindow", "windowX") == 0
        and ns.ConfigStore.Get("settingsWindow", "windowY") == 0
        and ns.ConfigStore.Get("settingsWindow", "lastTab") == PAGE.GENERAL)
    slash("options")
    local centred = window.frame.points[1]
    check("P4 and a hidden window comes back there on show", centred[4] == 0 and centred[5] == 0
        and view().tab == PAGE.GENERAL)
    slash("options")

    -- L: the Options button --------------------------------------------------------------------------
    check("L1 hidden with the bag closed", view().launcherShown == false)
    ContainerFrameCombinedBags:Show()
    HARNESS.frame()
    check("L1 not laid out inside the callback frame", view().launcherShown == false)
    HARNESS.frame()
    local panel = _G.PersonalAddonEquippedSkills
    local launcherFrame = view().launcher.frame
    local above = launcherFrame.points[1]
    check("L1 shown with the bag open, a frame after the callbacks", view().launcherShown == true)
    check("L2 above the skills panel, its width", view().anchorKind == Window.ANCHOR.ABOVE_SKILLS
        and view().anchorTarget == panel and above ~= nil and above[1] == "BOTTOMLEFT" and above[2] == panel
        and launcherFrame.points[2] ~= nil and launcherFrame.points[2][1] == "BOTTOMRIGHT", tostring(view().anchorKind))
    closeBag()
    HARNESS.reverseCallbacks = true
    openBag()
    check("L2 the same in the other callback order", view().anchorKind == Window.ANCHOR.ABOVE_SKILLS
        and view().launcherShown == true, tostring(view().anchorKind))
    HARNESS.reverseCallbacks = false
    check("L7 the bag callbacks gain one owner each", ns.Dispatch.CallbackCount("settingsWindow") == 2,
        ns.Dispatch.CallbackCount("settingsWindow"))

    HARNESS.click(view().launcher.button)
    check("L5 a click opens the window", view().shown == true and counter("launcherClicks") == 1)
    HARNESS.click(view().launcher.button)
    check("L5 and closes it", view().shown == false)

    slash("off equippedSkills")
    HARNESS.advance(1.1)
    check("L6 the skills window turned off moves the button within one poll",
        view().anchorKind == Window.ANCHOR.AT_ORIGIN, tostring(view().anchorKind))
    slash("on equippedSkills")
    HARNESS.advance(1.1)
    check("L6 and back", view().anchorKind == Window.ANCHOR.ABOVE_SKILLS, tostring(view().anchorKind))

    mark = #HARNESS.chat
    slash("set settingsWindow showLauncher false")
    check("L8 showLauncher false hides it at once, with no reload line", view().launcherShown == false
        and chatSince(mark):find("after a reload", 1, true) == nil, chatSince(mark))
    check("L4 showLauncher false keeps it hidden", view().anchorKind == Window.ANCHOR.HIDDEN)
    slash("set settingsWindow showLauncher true")
    check("L8 and true shows it again", view().launcherShown == true)

    -- A9, L9, L10, W4, W5: off and on ---------------------------------------------------------------
    HARNESS.click(window.tabButtons[PAGE.TRADE])
    appliesBefore = counter("applies")
    HARNESS.click(control("itemAdvice.showUsedIn").widget)
    local frameCount = #HARNESS.frames
    slash("off settingsWindow")
    frames(3)
    check("A9 a disable drops pending applies", counter("applies") == appliesBefore and view().pending == 0)
    check("L10 disabling with the bag open cancels the poll", view().pollRunning == false
        and view().launcherShown == false)
    HARNESS.advance(2)
    check("L10 and no tick runs after", view().launcherShown == false)
    mark = #HARNESS.chat
    slash("options")
    check("W4 a disabled feature's toggle says one line and shows nothing", view().shown == false
        and chatSince(mark):find("the settings window is off", 1, true) ~= nil)
    slash("on settingsWindow")
    check("L9 enable with the bag open does not lay out inside enable", view().launcherShown == false)
    HARNESS.frame()
    check("L9 and shows it a frame later", view().launcherShown == true)
    check("W5 re-enable reuses the same frames", #HARNESS.frames == frameCount and _G.PersonalAddonSettings == window.frame,
        format("%d -> %d", frameCount, #HARNESS.frames))
    HARNESS.click(control("itemAdvice.showUsedIn").widget)
    HARNESS.frame()
    closeBag()

    -- S: mouse only -----------------------------------------------------------------------------------
    local ours = { window.frame, view().launcher.frame }
    for _, frame in ipairs(HARNESS.descendantsOf(window.frame)) do
        ours[#ours + 1] = frame
    end
    for _, frame in ipairs(HARNESS.descendantsOf(view().launcher.frame)) do
        ours[#ours + 1] = frame
    end
    local member = {}
    for _, frame in ipairs(ours) do
        member[frame] = true
    end
    local hover, foreign = {}, {}
    for _, frame in ipairs(ours) do
        if frame.scripts.OnEnter or frame.scripts.OnLeave then
            hover[#hover + 1] = tostring(frame.frameType)
        end
        local cursor = frame.parent
        while cursor and cursor ~= UIParent do
            if not member[cursor] then
                foreign[#foreign + 1] = tostring(cursor.name or cursor.frameType)
                break
            end
            cursor = cursor.parent
        end
        if cursor == nil and frame ~= window.frame and frame ~= view().launcher.frame then
            foreign[#foreign + 1] = "no parent"
        end
    end
    check("S1 no enter or leave script on any frame of ours", #hover == 0 and #ours > 100,
        format("%d frames; %s", #ours, table.concat(hover, ",")))
    check("S2 every frame descends from UIParent through our own", #foreign == 0
        and window.frame.parent == UIParent and view().launcher.frame.parent == UIParent, table.concat(foreign, ","))
    check("S3 UISpecialFrames and StaticPopupDialogs untouched", next(UISpecialFrames) == nil and next(StaticPopupDialogs) == nil)
end
end
local bodyOk, bodyError = pcall(body)
if not bodyOk then
    failures[#failures + 1] = "the session body raised -- " .. tostring(bodyError)
end

-- Report ---------------------------------------------------------------------------------------
local errors = {}
local function expectedFault(index)
    for _, needle in ipairs(HARNESS.expectedFaults or {}) do
        local line, nextLine = HARNESS.chat[index], HARNESS.chat[index + 1] or ""
        if line:find(needle, 1, true) or nextLine:find(needle, 1, true) then
            return true
        end
    end
    return false
end
for index, line in ipairs(HARNESS.chat) do
    if (line:find("raised", 1, true) or line:find("faulted", 1, true)) and not expectedFault(index) then
        errors[#errors + 1] = line
    end
end
HARNESS_RESULT = { passed = passed, failures = failures, errors = errors, chat = HARNESS.chat }
