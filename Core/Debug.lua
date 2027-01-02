-- Core/Debug.lua
-- The Phase 1 stand-in for the Phase 6 options panel (§2), plus the fault and
-- failed-enable probes the exit criteria need in order to be testable at all.
--
-- The spike routes (/pa probe) went in Phase 18 section 11.4 with Spikes/: every
-- question they were written for is answered and recorded in its phase document.
--
-- Debug is substrate, not a feature: it is always on, because it is the only way
-- to toggle anything before the panel exists.

local ADDON_NAME, ns = ...

local Debug = {}
ns.Debug = Debug

local format, tostring, tonumber = string.format, tostring, tonumber
local concat = table.concat
local RESULT = ns.CONFIG_RESULT

-- Probe features ------------------------------------------------------------

local FAULT_PROBE_ID = "faultProbe"
local ENABLE_FAIL_PROBE_ID = "enableFailProbe"

local faultProbe = { armed = false, tokens = {} }

-- Subscribes to the same event the FSR tracker uses, so faulting it
-- demonstrates the property exit criterion 3 asks about: one feature dies, the
-- other keeps running.
-- Kept rather than deleted with the spikes: forty lines, and the only way to
-- verify Phase 1 section 6.1's isolation contract against the live client, which
-- is exactly what a future client patch would quietly break.
ns.Registry.Register(FAULT_PROBE_ID, {
    enabledByDefault = false,
    internal = true,
    settings = {},
}, {
    enable = function()
        local tokens = faultProbe.tokens
        tokens[#tokens + 1] = ns.Dispatch.Subscribe(FAULT_PROBE_ID,
            "UNIT_SPELLCAST_SUCCEEDED", function(unit)
                if unit ~= "player" or not faultProbe.armed then
                    return
                end
                faultProbe.armed = false
                error("deliberate fault from " .. FAULT_PROBE_ID)
            end)
        return true
    end,
    disable = function()
        for index = #faultProbe.tokens, 1, -1 do
            ns.Dispatch.Unsubscribe(faultProbe.tokens[index])
            faultProbe.tokens[index] = nil
        end
        faultProbe.armed = false
    end,
    onConfigChanged = function()
        return RESULT.APPLIED
    end,
})

ns.Registry.Register(ENABLE_FAIL_PROBE_ID, {
    enabledByDefault = false,
    internal = true,
    settings = {},
}, {
    enable = function()
        return nil, "deliberate enable failure for exit criterion 4"
    end,
    disable = function()
    end,
    onConfigChanged = function()
        return RESULT.APPLIED
    end,
})

-- Commands ------------------------------------------------------------------

local function reportConfigResult(featureId, key, outcome, detail)
    if outcome == RESULT.RELOAD_REQUIRED then
        ns.Log.Warn(format("%s.%s stored; a reload is needed to apply it (%s)",
            featureId, tostring(key), tostring(detail)))
    else
        ns.Log.Info(format("%s.%s applied", featureId, tostring(key)))
    end
end

local function commandStatus(showAll)
    local failure = ns.Registry.StoreFailure()
    if failure then
        ns.Log.Error(format("config store unusable: %s at v%s",
            tostring(failure.reason), tostring(failure.version)))
    else
        ns.Log.Info(format("schema v%s, xpcall forwards args: %s",
            tostring(ns.ConfigStore.SchemaVersion()),
            tostring(ns.Isolation.ForwardsArguments())))
    end

    local ids = showAll and ns.Registry.Ids() or ns.Registry.PublicIds()
    local hidden = #ns.Registry.Ids() - #ids
    for index = 1, #ids do
        local id = ids[index]
        local state, reason = ns.Registry.State(id)
        ns.Log.Info(format("  %-18s %-10s stored=%s subs=%d%s",
            id,
            tostring(state),
            tostring(ns.ConfigStore.IsEnabled(id)),
            ns.Dispatch.SubscriptionCount(id),
            reason and (" reason=" .. tostring(reason)) or ""))
    end
    if hidden > 0 then
        ns.Log.Info(format("  %d internal feature(s) hidden; /pa status all shows them", hidden))
    end
end

local function commandSetEnabled(featureId, enabled)
    if not featureId or not ns.Registry.Exists(featureId) then
        ns.Log.Error("unknown feature: " .. tostring(featureId))
        return
    end
    local ok, detail = ns.Registry.SetEnabled(featureId, enabled)
    -- Phase 24 section 4.4: an open settings window shows the stored flag either way.
    if ns.SettingsWindow and ns.SettingsWindow.Reflect then
        ns.SettingsWindow.Reflect(featureId, nil)
    end
    local state = ns.Registry.State(featureId)
    if ok then
        ns.Log.Info(format("%s -> %s%s", featureId, tostring(state),
            detail and (" (" .. tostring(detail) .. ")") or ""))
    elseif state == ns.FEATURE_STATE.UNAVAILABLE then
        -- Patch 02 section 4.5: an optional provider is missing. The feature did not
        -- enable, but nothing here is at fault, so it is not printed as an error.
        ns.Log.Info(format("%s -> %s: %s", featureId, tostring(state), tostring(detail)))
    else
        ns.Log.Error(format("%s -> %s: %s", featureId, tostring(state), tostring(detail)))
    end
end

local function commandGet(featureId)
    if not featureId or not ns.Registry.Exists(featureId) then
        ns.Log.Error("unknown feature: " .. tostring(featureId))
        return
    end
    local keys = ns.ConfigStore.DeclaredKeys(featureId)
    if #keys == 0 then
        ns.Log.Info(featureId .. " declares no settings")
        return
    end
    for index = 1, #keys do
        local key = keys[index]
        ns.Log.Info(format("  %s.%s = %s", featureId, key,
            tostring(ns.ConfigStore.Get(featureId, key))))
    end
end

-- rawValue is everything after the key, so it can hold spaces. An empty string
-- means nothing was given at all, which is a usage error rather than a value.
local function commandSet(featureId, key, rawValue)
    if not featureId or not key or rawValue == nil or rawValue == "" then
        ns.Log.Error("usage: /pa set <feature> <key> <value>")
        return
    end

    local current = ns.ConfigStore.Get(featureId, key)
    if current == nil then
        ns.Log.Error(format("'%s' declares no key '%s'", featureId, key))
        return
    end

    local value
    if type(current) == "number" then
        value = tonumber(rawValue)
        if value == nil then
            ns.Log.Error(key .. " expects a number")
            return
        end
    elseif type(current) == "boolean" then
        if rawValue == "true" then
            value = true
        elseif rawValue == "false" then
            value = false
        else
            ns.Log.Error(key .. " expects true or false")
            return
        end
    else
        value = rawValue
    end

    local ok, reason = ns.ConfigStore.Set(featureId, key, value)
    if not ok then
        ns.Log.Error(tostring(reason))
        return
    end

    -- Phase 24 section 4.4: an open settings window shows the stored value.
    if ns.SettingsWindow and ns.SettingsWindow.Reflect then
        ns.SettingsWindow.Reflect(featureId, key)
    end

    local outcome, detail = ns.Registry.NotifyConfigChanged(featureId, key)
    reportConfigResult(featureId, key, outcome, detail)
end

-- Role (Patch 03 section 9) ----------------------------------------------------------

local ROLE_WORDS = { Dps = "DPS", Tank = "Tank", Auto = "Auto" }
local AUTO_TEST_WORDS = { Tank = "true", NotTank = "false", Unread = "unread", NotAsked = "not asked" }
-- The three consumers whose tables count Auto's reads (section 5.7.2).
local AUTO_ROLE_READERS = { "nameplates", "threatPanel", "equippedSkills" }

-- "Tank", or "Tank (Auto)" when Auto chose it.
local function roleText(choice, role)
    local text = ROLE_WORDS[role] or ROLE_WORDS[choice] or tostring(role)
    if choice == ns.Threat.ROLE_CHOICE.AUTO then
        text = text .. " (Auto)"
    end
    return text
end

-- The choice, and the role resolved live (audit findings 3 and 4). Counted in a scratch
-- table that is then dropped, so a readout never moves a counter, and needing neither
-- nameplates nor the skills panel to be enabled.
local function liveRole()
    local Threat = ns.Threat
    local stored = ns.ConfigStore.Feature(Threat.ROLE_FEATURE_ID)
    local choice = Threat.RoleChoiceFrom(stored and stored.settings)
    local role, auto = Threat.ResolveRole(choice, {})
    return choice, role, auto
end

local function commandRole(word)
    local Threat = ns.Threat
    if word and word ~= "" then
        local wanted = ({
            tank = Threat.ROLE_CHOICE.TANK,
            dps = Threat.ROLE_CHOICE.DPS,
            auto = Threat.ROLE_CHOICE.AUTO,
        })[string.lower(word)]
        if not wanted then
            ns.Log.Warn("/pa role [tank | dps | auto]")
            return
        end
        -- The one write path, shared with the role box; it touches no box (section 6.4).
        local outcome, reason = Threat.WriteRoleChoice(wanted)
        if outcome == Threat.ROLE_WRITE.REFUSED then
            ns.Log.Error(format("the choice was not stored (%s)", tostring(reason)))
            return
        end
    end

    local choice, role, auto = liveRole()
    local text = ROLE_WORDS[choice]
    if choice == Threat.ROLE_CHOICE.AUTO then
        if auto == Threat.AUTO_READING.UNREAD then
            text = "Auto, unread"
        else
            text = "Auto, now " .. tostring(ROLE_WORDS[role])
        end
    end
    local boxText = "unavailable (skills window off)"
    local box = ns.EquippedSkills and ns.EquippedSkills.RoleBoxState and ns.EquippedSkills.RoleBoxState()
    if box and box.enabled and box.created then
        if not box.wanted then
            boxText = "off (roleChoice)"
        elseif box.shown then
            boxText = "shown"
        else
            boxText = "hidden (bags closed)"
        end
    end
    ns.Log.Info(format("role: %s (per account); box: %s", tostring(text), boxText))
    if choice == Threat.ROLE_CHOICE.AUTO then
        local plain, unread = 0, 0
        for index = 1, #AUTO_ROLE_READERS do
            local counters = ns.Diagnostics.CountersFor(AUTO_ROLE_READERS[index])
            plain = plain + (counters.autoRoleReadsPlain or 0)
            unread = unread + (counters.autoRoleReadsUnread or 0)
        end
        ns.Log.Info(format("  the game's tank test: %s; reads plain=%d unread=%d",
            tostring(AUTO_TEST_WORDS[auto]), plain, unread))
    end
end

local function commandFsr()
    if not ns.FiveSecondRule then
        ns.Log.Error("the FSR tracker did not load")
        return
    end
    local view = ns.FiveSecondRule.Inspect()
    ns.Log.Info(format("state=%s visible=%s remaining=%.2fs elapsed=%d%% manaUser=%s tick=%d%%",
        tostring(view.state), tostring(view.visible), view.windowRemaining,
        view.elapsedFraction * 100, tostring(view.manaUser), (view.tickFraction or 0) * 100))
    -- Patch 03 section 9: the regen ticks, what started and skipped them, and what ended them.
    local ticks = view.counters or {}
    ns.Log.Info(format("  ticks: %s, every %.1fs; started=%d; skipped: off=%d notMana=%d outOfCombat=%d unread=%d; stops: cast=%d fightEnded=%d backstop=%d off=%d loading=%d",
        view.showTicks and "on" or "off", ns.FSR_TICK_PERIOD or 0, ticks.ticksStarted or 0,
        ticks.ticksSkippedOff or 0, ticks.ticksSkippedNotManaUser or 0,
        ticks.ticksSkippedOutOfCombat or 0, ticks.ticksSkippedCombatUnread or 0,
        ticks.tickStopsCast or 0, ticks.tickStopsFightEnded or 0, ticks.tickStopsBackstop or 0,
        ticks.tickStopsSwitchedOff or 0, ticks.tickStopsLoadingScreen or 0))
    -- Phase 20 section 2.5: a free cast (a wand shot, a potion) leaves the window
    -- alone; these say which way each cast went.
    ns.Log.Info(format("  casts: mana=%d free=%d unknown=%d%s",
        view.castsCostingMana or 0, view.castsFree or 0, view.castsCostUnknown or 0,
        view.lastUnknownReason and (" (last unknown: " .. tostring(view.lastUnknownReason) .. ")") or ""))
    if view.costQueryable == false then
        ns.Log.Warn("  this client has no spell cost lookup, so every cast opens the window")
    end
    if view.withheldSpellIds > 0 or view.withheldBarGeometry > 0 then
        ns.Log.Info(format("  withheld reads: spell ids=%d (each opened the window) bar geometry=%d",
            view.withheldSpellIds, view.withheldBarGeometry))
    end
end

-- Phase 22 section 9: player name colours. left covers all nine reasons; the four
-- unreadable ones are summed, and broken down only when the sum is above zero.
local function reportPlayerNames(names)
    if not (names and names.on) then
        ns.Log.Info("  player names: off")
        return
    end
    ns.Log.Info(format("  player names: on, capability=%s hook=%s; red=%d lightOrange=%d",
        tostring(names.capability), names.hookInstalled and "yes" or "no",
        names.red or 0, names.lightOrange or 0))
    -- Patch 03 section 9 (audit finding 11): the faction's reason joins the unreadable
    -- sum, and both new fields go last, so Phase 22's part of each line reads as before.
    local left = names.left or {}
    local unreadable = (left.PlayerUnreadable or 0) + (left.StyleUnreadable or 0)
        + (left.AttackUnreadable or 0) + (left.ClassColourUnreadable or 0)
        + (left.FactionUnreadable or 0)
    ns.Log.Info(format("    left: notPlayer=%d you=%d insideBar=%d classColour=%d noRegion=%d unreadable=%d sameFaction=%d",
        left.NotPlayer or 0, left.Yourself or 0, left.InsideBar or 0, left.ClassColourWins or 0,
        left.NoNameRegion or 0, unreadable, left.SameFaction or 0))
    if unreadable > 0 then
        ns.Log.Info(format("    unreadable: player=%d style=%d attack=%d classColour=%d faction=%d",
            left.PlayerUnreadable or 0, left.StyleUnreadable or 0, left.AttackUnreadable or 0,
            left.ClassColourUnreadable or 0, left.FactionUnreadable or 0))
    end
    local counts = names.counters or {}
    ns.Log.Info(format("    writes=%d unchanged=%d released=%d bySweep=%d flushes=%d (all %d) faults=%d writeFailed=%d",
        counts.nameColourWrites or 0, counts.nameColourUnchanged or 0, counts.nameColourReleased or 0,
        counts.nameColourChangedBySweep or 0, counts.factionFlushes or 0, counts.factionFlushAll or 0,
        counts.nameColourFaults or 0, counts.nameColourWriteFailed or 0))
end

-- A distance as a number, or "?" when the client's string did not parse. Never the raw
-- string: nothing the client returns is echoed into chat unparsed.
local function yardsText(value)
    if type(value) ~= "number" then
        return "?"
    end
    return format("%g", value)
end

local function storageText(setting)
    if setting.perCharacter == true then
        return "per character"
    end
    if setting.perAccount == true then
        return "per account"
    end
    if setting.perCharacter == nil and setting.perAccount == nil then
        return "unknown storage"
    end
    return "this computer"
end

-- Phase 22 section 7.3: one line per draw-distance setting, so one that will not read
-- never hides the other. Both are secure on Forever; a line that says otherwise is the
-- only place an unlock would show.
local function reportDrawDistance()
    if not (ns.Nameplates and ns.Nameplates.DistanceSettings) then
        return
    end
    for _, setting in ipairs(ns.Nameplates.DistanceSettings()) do
        if not setting.readable then
            ns.Log.Info(format("  draw distance, %s: %s is not registered on this client",
                setting.label, setting.name))
        else
            local secureText = "secure?"
            if setting.secure == true then
                secureText = "secure"
            elseif setting.secure == false then
                secureText = "not secure"
            end
            ns.Log.Info(format("  draw distance, %s: %s yd (default %s); %s, %s%s",
                setting.label, yardsText(setting.yards), yardsText(setting.defaultYards),
                secureText, storageText(setting), setting.locked == true and ", locked" or ""))
            if setting.secure ~= true then
                ns.Log.Info(format("    not secure on this client: /console %s <yards> changes it%s",
                    setting.name, setting.perCharacter == true and " for this character" or ""))
            end
        end
    end
end

local function commandPlates()
    if not ns.Nameplates then
        ns.Log.Error("the nameplate feature did not load")
        return
    end
    local view = ns.Nameplates.Inspect()
    ns.Log.Info(format("tracked=%d inScope=%d outOfScope=%d unreachable=%d coloured=%d sweeps=%d",
        view.tracked, view.inScope, view.outOfScope, view.unreachable,
        view.coloured, view.sweeps))
    -- Phase 7 exit criteria 5 and 7 read these two lines.
    local verdicts = view.verdicts or {}
    -- aboutToPull (Phase 11, R7) goes last, so the Phase 7 part of the line reads as before.
    -- Patch 03 section 9: the tank verdicts go after aboutToPull, for the same reason.
    ns.Log.Info(format("  verdicts: onPlayer=%d tapDenied=%d onGroupOrPet=%d neutral=%d elsewhere=%d ceded=%d aboutToPull=%d holding=%d slipping=%d loose=%d",
        verdicts.OnPlayer or 0, verdicts.TapDenied or 0, verdicts.OnGroupOrPet or 0,
        verdicts.Neutral or 0, verdicts.Elsewhere or 0, verdicts.Ceded or 0,
        verdicts.AboutToPull or 0, verdicts.TankHolding or 0, verdicts.TankSlipping or 0,
        verdicts.TankLoose or 0))
    ns.Log.Info("  colours for: " .. roleText(view.roleChoice, view.role))
    ns.Log.Info(format("  contested=%d driver=%s yieldSelectedTarget=%s",
        view.contested or 0, tostring(view.contestedRunning),
        tostring(view.yieldSelectedTarget)))
    -- Phase 14. A fraction of 1 means the setting is inert, so say so rather
    -- than printing counters that will all be zero.
    if (view.barHeightFraction or 1) >= 1 then
        ns.Log.Info("  bar height: the game's own (setting at 100%)")
    else
        -- read is printed beside written because they did not match: a height
        -- set through SetHeight does not come back equal from GetHeight, which
        -- is what killed the skip-the-write branch (Features/Nameplates.lua).
        ns.Log.Info(format("  bar height: %d%% of the game's own; base=%s written=%s read=%s (tolerance %s)",
            math.floor(view.barHeightFraction * 100 + 0.5),
            tostring(view.barHeightBase), tostring(view.barHeightWritten),
            tostring(view.barHeightRead), tostring(view.barHeightTolerance)))
        ns.Log.Info(format("    writes=%d unchanged=%d baseWithheld=%d compareWithheld=%d refused=%d",
            view.barHeightWrites, view.barHeightUnchanged, view.barHeightBaseWithheld,
            view.barHeightCompareWithheld, view.barHeightRefused))
    end

    -- Phase 19's rarity ring lines are gone with the ring (Patch 02 section 5).
    -- Phase 15.
    if view.guildNames then
        ns.Log.Info(format("  guild names: on, size %s; labels %d of %d pooled",
            tostring(view.guildFontSize), view.guildLabels, view.guildPoolCapacity))
        ns.Log.Info(format("    reads: plain=%d noGuild=%d withheld=%d unavailable=%d  refreshes=%d",
            view.guildReadsPlain, view.guildReadsNoGuild, view.guildReadsWithheld,
            view.guildReadsUnavailable, view.guildRefreshes))
        -- Phase 18 section 2. Whether "OUTLINE" is a flag this client accepts is
        -- the one thing the harness cannot prove, so the two counts are the
        -- answer: all fallbacks and no outlines means the flag was refused, which
        -- is a one-line diagnosis rather than a mystery about font rendering.
        ns.Log.Info(format("    styling: outlined=%d plainFallback=%d",
            view.guildOutlined or 0, view.guildOutlineFallbacks or 0))
        if view.guildPoolExhausted > 0 then
            ns.Log.Warn(format("    the label pool was exhausted %d time(s): the cap is wrong",
                view.guildPoolExhausted))
        end
    else
        ns.Log.Info("  guild names: off")
    end
    -- Phase 20 section 11.
    if view.npcRoles then
        ns.Log.Info(format("  roles: on, QuestieDB %s; labels %d", tostring(view.roleBridge),
            view.roleLabels or 0))
        -- Patch 02 section 4.6: the capability is decided once, at enable or when the
        -- toggle changes; StoodDown means no plate asks again before /reload.
        ns.Log.Info(format("    roleCapability=%s%s", tostring(view.roleCapability),
            view.roleCapabilityReason
                and (" (" .. ns.EscapeGuard.Neutralize(tostring(view.roleCapabilityReason)) .. ")") or ""))
        ns.Log.Info(format("    reads: plain=%d none=%d withheld=%d notFriendly=%d failed=%d unparsed=%d",
            view.roleReadsPlain or 0, view.roleReadsNone or 0, view.roleReadsWithheld or 0,
            view.roleSkippedNotFriendly or 0, view.roleReadsFailed or 0, view.roleReadsUnparsed or 0))
    else
        ns.Log.Info("  roles: off")
    end
    if view.nameAlignLeft then
        ns.Log.Info(format("  alignment: on, capability=%s; aligned %d",
            tostring(view.nameAlignCapability), view.nameAlignedNow or 0))
        ns.Log.Info(format("    writes=%d unchanged=%d skipped style=%d nameOnly=%d noRegion=%d failed=%d",
            view.nameAlignWrites or 0, view.nameAlignUnchanged or 0,
            view.nameAlignSkippedStyle or 0, view.nameAlignSkippedNameOnly or 0,
            view.nameAlignSkippedNoRegion or 0, view.nameAlignWriteFailed or 0))
    else
        ns.Log.Info("  alignment: off")
    end
    -- Phase 22 section 9.
    reportPlayerNames(view.playerNames)
    reportDrawDistance()
    ns.Log.Info(format("  ledger: widgets=%d restored=%d widgetGone=%d writeRefused=%d",
        view.ledgerWidgets, view.ledgerRestored, view.ledgerWidgetGone,
        view.ledgerWriteRefused))
    ns.Log.Info(format("  capability: barRecolourable=%s standing=%s hook=%s",
        tostring(view.barRecolourable), tostring(view.standingCapability),
        tostring(view.hookInstalled)
        .. (view.hookTargets and (" on " .. view.hookTargets) or "")))
    -- Phase 9 section 4.5: aggro comes from threat, so these replace the old
    -- "no nameplate target has ever resolved" warning.
    ns.Log.Info(format("  threat: plain=%d absent=%d withheld=%d  faults=%d  restricted map now=%s",
        view.threatReadsPlain, view.threatReadsAbsent, view.threatReadsWithheld,
        view.plateFaults, tostring(view.restrictedMapNow)))
    ns.Log.Info(format("  withheld reads: comparison=%d standing=%d barColour=%d",
        view.comparisonReadsWithheld, view.standingReadsWithheld, view.barColourReadsWithheld))
    if not view.colouringActive then
        ns.Log.Warn("  nameplate colouring is OFF")
    end
end

-- Phase 13 section 5.1: the line that keeps sample contents from being read as
-- real. It goes FIRST in each report, not last.
local function notePreview(view)
    if view and view.preview then
        ns.Log.Warn("  preview: on -- these are sample contents, not live figures")
    end
end

local function commandDps()
    if not ns.DamageBreakdown then
        ns.Log.Error("the damage breakdown feature did not load")
        return
    end
    ns.DamageBreakdown.Refresh()
    local view = ns.DamageBreakdown.Inspect()
    notePreview(view)
    -- Phase 30 section 6.2: in flight the countdown has the panel's place, so it is hidden with
    -- figures to show.
    ns.Log.Info(format("session=%s rows=%d/%d truncated=%d panel=%s inCombat=%s aside=%s",
        view.sessionType, view.rowsShown, view.maximumRows, view.truncatedRows,
        tostring(view.panelShown), tostring(view.inCombat), tostring(view.standingAside)))
    ns.Log.Info(format("  total=%d over %ds  (compare this against the built-in meter)",
        view.totalAmount, view.durationSeconds))
    -- Phase 20 section 3.6: percents reads 100 whenever a row is drawn, 0 when none is.
    ns.Log.Info(format("  entries=%d spells=%d merged=%d sumOfSpells=%d sourceTotal=%d percents=%d%s",
        view.lastEntries or 0, view.lastSpells or 0, view.lastMergedEntries or 0,
        view.sumOfSpells or 0, view.sourceTotal or 0, view.percentsSum or 0,
        view.otherRowShown and format(" (+%d more)", view.truncatedRows) or ""))
    ns.Log.Info(format("  counted this load: mergedEntries=%d otherRowsDrawn=%d totalMismatchReads=%d",
        view.mergedEntries or 0, view.otherRowsDrawn or 0, view.totalMismatchReads or 0))
    ns.Log.Info(format("  icons=%s border=%s anchor=%s settlePending=%d",
        tostring(view.iconsAvailable), tostring(view.borderStyle),
        view.anchorIsPlayerFrame and "PlayerFrame" or "screen",
        view.settlePending))
    ns.Log.Info(format("  withheldReads=%d pool=%d live / %d free / %d cap",
        view.withheldReads, view.poolLive, view.poolFree, view.poolCapacity))
end

-- Phase 11 section 5.9: the threat panel's state, its rows and its counters.
local function commandThreat()
    if not ns.ThreatPanel then
        ns.Log.Error("the threat panel did not load")
        return
    end
    local view = ns.ThreatPanel.Inspect()
    notePreview(view)
    -- Patch 03 section 9 (audit finding 4): the role resolved live, as /pa role does; the
    -- panel's own is a fight old out of combat.
    local choice, role = liveRole()
    ns.Log.Info(format("enabled=%s inCombat=%s rows=%d/%d truncated=%d timer=%s (%ss) sweeps=%d panel=%s anchor=%s role=%s",
        tostring(view.enabled), tostring(view.inCombat), view.rowsDrawn, view.maximumRows,
        view.rowsTruncated, view.sweeping and "running" or "stopped", tostring(view.updateInterval),
        view.sweeps, view.panelShown and "shown" or "hidden",
        view.anchorIsGroup and "group" or view.anchorIsPlayerFrame and "PlayerFrame" or "screen", roleText(choice, role)))
    for index = 1, #view.rows do
        local row = view.rows[index]
        ns.Log.Info(format("  %d. %s %s %s%s", index, tostring(row.token), tostring(row.verdict),
            row.threat, row.isTarget and " (your target)" or ""))
    end
    local names, counters, parts = ns.ThreatPanel.COUNTER_NAMES, view.counters or {}, {}
    for index = 1, #names do
        parts[#parts + 1] = format("%s=%d", names[index], counters[names[index]] or 0)
    end
    ns.Log.Info("  counters: " .. table.concat(parts, " ", 1, 9))
    ns.Log.Info("  counters: " .. table.concat(parts, " ", 10))
end

-- Phase 21 section 11: what Upkeep shows, how each part was read, and its anchor.
local function commandUpkeep(subcommand)
    if not ns.Upkeep then
        ns.Log.Error("Upkeep did not load")
        return
    end
    if string.lower(subcommand or "") == "test" then
        ns.Log.Info("posted a sample low-supply toast: " .. tostring(ns.Upkeep.PostSample()))
        return
    end
    local view = ns.Upkeep.Inspect()
    notePreview(view)
    ns.Log.Info(format("enabled=%s visibility=%s anchor=%s inCombat=%s ticker=%s wakeIn=%s tails=%d",
        tostring(view.enabled), tostring(view.visibility), tostring(view.anchor),
        tostring(view.inCombat), tostring(view.ticker),
        view.wakeIn and format("%.1fs", view.wakeIn) or "none", view.tails))
    ns.Log.Info(format("  buffs: %s (%s) roster=%d%s", view.buffsKnown and "known" or "not known",
        tostring(view.buffRead), view.rosterBuffs,
        view.snapshotBuffs and format(" snapshot=%d", view.snapshotBuffs) or ""))
    local enchants = {}
    for _, enchant in ipairs(view.enchants) do
        enchants[#enchants + 1] = format("slot %d enchant %s %.0fs charges %d", enchant.slot,
            tostring(enchant.enchantId), enchant.remaining, enchant.charges)
    end
    ns.Log.Info(format("  enchants: %s (%s)%s", view.enchantsKnown and "known" or "not known",
        tostring(view.enchantRead), #enchants > 0 and (": " .. concat(enchants, "; ")) or ""))
    local supplies = {}
    for _, supply in ipairs(view.supplies) do
        if supply.state == "Counted" then
            supplies[#supplies + 1] = format("%s=%d %s", supply.supply, supply.count, tostring(supply.level))
        else
            supplies[#supplies + 1] = format("%s=%s%s", supply.supply, supply.state,
                supply.reason and (" (" .. supply.reason .. ")") or "")
        end
    end
    ns.Log.Info("  supplies: " .. (#supplies > 0 and concat(supplies, " ") or "not read"))
    local cells = {}
    for _, cell in ipairs(view.cells) do
        if cell.kind == "Expired" then
            cells[#cells + 1] = format("%s expired", cell.source)
        else
            cells[#cells + 1] = format("%s %.0fs%s", cell.source, cell.remaining or 0,
                cell.charges > 0 and format(" x%d", cell.charges) or "")
        end
    end
    ns.Log.Info("  timers: " .. (#cells > 0 and concat(cells, ", ") or "none"))
    ns.Log.Info("  counters: " .. ns.Upkeep.CounterLine(view.counters))
end

-- Phase 21 section 11: the map reading, the remembered rares and the counters.
local function commandRares(subcommand)
    if not ns.RareAlerts then
        ns.Log.Error("rare alerts did not load")
        return
    end
    if string.lower(subcommand or "") == "test" then
        local shown, sounded = ns.RareAlerts.PostSample()
        ns.Log.Info(format("posted a sample rare toast: %s; sound %s", tostring(shown),
            sounded and "played" or "not played"))
        return
    end
    local view = ns.RareAlerts.Inspect()
    ns.Log.Info(format("enabled=%s map=%s enemyPlates=%s remembered=%d/%d pending=%d sound=%s repeat=%dm",
        tostring(view.enabled), tostring(view.map or "not read yet"), tostring(view.enemyPlates),
        view.remembered, view.capacity, view.pending, view.playSound and "on" or "off",
        view.repeatMinutes))
    local at = GetTime()
    for _, entry in ipairs(view.recent) do
        ns.Log.Info(ns.EscapeGuard.Format("  %s, %s, %d min ago", entry.name,
            entry.rareClass == "RareElite" and "rare elite" or "rare",
            math.floor((at - entry.at) / 60)))
    end
    if #view.recent == 0 then
        ns.Log.Info("  no rare announced this session")
    end
    ns.Log.Info("  counters: " .. ns.RareAlerts.CounterLine(view.counters))
end

-- Phase 8 section 5: what the skills window would show now, and how it resolved.
local function commandSkills()
    if not ns.EquippedSkills then
        ns.Log.Error("the skills window did not load")
        return
    end
    ns.EquippedSkills.Refresh()
    local view = ns.EquippedSkills.Inspect()
    notePreview(view)
    ns.Log.Info(format("enabled=%s capability=%s bagShown=%s windowShown=%s poll=%s (%ss)",
        tostring(view.enabled), tostring(view.capability), tostring(view.bagShown),
        tostring(view.panelShown), tostring(view.pollRunning), tostring(view.pollSeconds)))
    if view.capabilityReason then
        ns.Log.Warn("  withheld: " .. tostring(view.capabilityReason))
    end
    for index = 1, #view.rows do
        local row = view.rows[index]
        ns.Log.Info(format("  %s%s%s: %d / %d%s",
            tostring(row.source),
            row.slot and (" [" .. row.slot .. "]") or "",
            row.label and (" " .. ns.EscapeGuard.Neutralize(row.label)) or "",
            row.rank, row.maximum,
            row.hasIcon and "" or " (no icon)"))
    end
    if #view.rows == 0 then
        ns.Log.Info("  no rows")
    end
    for index = 1, #view.unresolved do
        ns.Log.Warn("  unresolved weapon: " .. view.unresolved[index])
    end
    ns.Log.Info(format("  fist weapons and unarmed resolved to skill line %s",
        view.fistLine and tostring(view.fistLine) or "NotTested"))
    ns.Log.Info(format("  reads=%d withheld=%d iconFailures=%d border=%s pool=%d live / %d free / %d cap",
        view.reads, view.withheldReads, view.iconFailures, tostring(view.borderStyle),
        view.poolLive, view.poolFree, view.poolCapacity))
end

-- Phase 8 section 6: the toast service and loot capture, or one of each toast.
local function commandToasts(subcommand)
    if not ns.Toasts then
        ns.Log.Error("the toasts feature did not load")
        return
    end
    if string.lower(subcommand or "") == "test" then
        local outcomes = ns.Toasts.PostSamples()
        ns.Log.Info("posted one of each toast: " .. table.concat(outcomes, ", "))
        return
    end
    local view = ns.Toasts.Inspect()
    notePreview(view)
    local counts = view.counts
    ns.Log.Info(format("enabled=%s visible=%d/%d queued=%d lootCapture=%s%s",
        tostring(view.enabled), view.visible, view.maximumVisible, view.queued,
        tostring(view.lootCapture),
        view.patternFailure and (" (missing " .. tostring(view.patternFailure) .. ")") or ""))
    ns.Log.Info(format("  posted=%d shown=%d queued=%d coalesced=%d dropped=%d unavailable=%d",
        counts.posted, counts.shown, counts.queued, counts.coalesced, counts.dropped,
        counts.unavailable))
    ns.Log.Info(format("  loot: notOurs=%d notShown=%d unresolved=%d unparsed=%d secret=%d inboxDropped=%d",
        counts.notOurs, counts.notShown, counts.unresolved, counts.unparsed,
        counts.secretTexts, counts.inboxDropped))
    ns.Log.Info(format("  deliveredInsideCall=%d of %d checked (section 6.5 expects 0)",
        counts.deliveredInsideCall, counts.stackChecked))
    ns.Log.Info(format("  restricted map: messages=%d shown=%d (Phase 10 section 7.2)",
        counts.lootMessagesOnRestrictedMap, counts.shownOnRestrictedMap))
    -- Phase 20 section 11.
    if view.showMerchantGold == false then
        ns.Log.Info("  merchant: off (a junk sale shows on its own)")
    else
        ns.Log.Info(format("  merchant: phase=%s visits=%d toasts=%d silent=%d held=%d moneyUnreadable=%d capped=%d%s",
            tostring(view.visitPhase), counts.merchantVisits, counts.merchantVisitToasts,
            counts.merchantVisitsSilent, counts.junkHeld, counts.visitMoneyUnreadable,
            counts.visitPollCapped,
            view.visitCapable == false and " (this client cannot tell when you leave)" or ""))
    end
end

-- Phase 8 section 7.1: why the last bag close did or did not sort.
local function commandBags()
    if not ns.AutoSortBags then
        ns.Log.Error("tidy bags did not load")
        return
    end
    local view = ns.AutoSortBags.Inspect()
    ns.Log.Info(format("enabled=%s sorts=%d cooldown=%ss last sort %s",
        tostring(view.enabled), view.sorts, tostring(view.cooldownSeconds),
        view.secondsSinceSort and format("%.0fs ago", view.secondsSinceSort) or "never"))
    ns.Log.Info("  skipped: " .. (#view.skips > 0 and table.concat(view.skips, ", ") or "none")
        .. (view.lastSkip and (" (last: " .. view.lastSkip .. ")") or ""))
    ns.Log.Info("  inside the last sort: " .. (view.lastInline or "nothing yet"))
    ns.Log.Info("  listening now: " .. ns.EscapeGuard.Neutralize(tostring(view.listenersNow)))
    -- Patch 02 section 3.4 and audit findings 2 and 5: what held the last sort back,
    -- and how often each kind of owner did.
    ns.Log.Info("  last held back by: " .. (view.lastListeners
        and ns.EscapeGuard.Neutralize(tostring(view.lastListeners)) or "nothing yet"))
    ns.Log.Info(format("  held back: addon=%d blizzard=%d unknown=%d  owner unread: withheld=%d noLocation=%d unparsed=%d",
        view.holdBacksByAddOn or 0, view.holdBacksByBlizzard or 0, view.holdBacksByUnknown or 0,
        view.listenerOriginWithheld or 0, view.listenerOriginNoLocation or 0,
        view.listenerOriginUnparsed or 0))
end

-- Phase 8 section 7.2: the last sale and why any visit was skipped.
local function commandVend()
    if not ns.AutoSellJunk then
        ns.Log.Error("sell junk did not load")
        return
    end
    local view = ns.AutoSellJunk.Inspect()
    ns.Log.Info(format("enabled=%s sales=%d pending=%s", tostring(view.enabled), view.sales,
        tostring(view.salePending)))
    ns.Log.Info("  skipped: " .. (#view.skips > 0 and table.concat(view.skips, ", ") or "none")
        .. (view.lastSkip and (" (last: " .. view.lastSkip .. ")") or ""))
    ns.Log.Info("  last sale: " .. (view.lastSummary or "none yet")
        .. (view.lastPosted and (" [" .. view.lastPosted .. "]") or ""))
end

-- Phase 16 section 8: the write path, what each macro is planned to hold, and for
-- a kind that is not maintained, why in words.
local function commandConsumables()
    if not ns.ConsumableMacros then
        ns.Log.Error("consumable macros did not load")
        return
    end
    local view = ns.ConsumableMacros.Inspect()
    ns.Log.Info(format("enabled=%s path=%s phase=%s macros=%s%s",
        tostring(view.enabled), view.writePath, view.phase, view.known,
        view.inCombat and (" (" .. view.inCombat .. ")") or ""))
    if view.faultReason then
        ns.Log.Error("  faulted: " .. ns.EscapeGuard.Neutralize(view.faultReason))
    end
    for _, macro in ipairs(view.macros) do
        if not macro.on then
            ns.Log.Info(format("  %s: off", macro.label))
        else
            ns.Log.Info(format("  %s '%s': %s%s%s", macro.label,
                ns.EscapeGuard.Neutralize(macro.name),
                macro.exists and "exists" or "not created",
                macro.actionSlot and (", on action slot " .. tostring(macro.actionSlot)) or "",
                macro.outcome and (" [" .. tostring(macro.outcome) .. "]") or ""))
            if macro.chosen then
                ns.Log.Info("    uses: " .. macro.chosen)
            end
            if macro.reason then
                ns.Log.Info("    why: " .. ns.EscapeGuard.Neutralize(macro.reason))
            end
        end
    end
    ns.Log.Info(format("  could not tell: %d  retries: %d  cooldown re-plan pending: %s",
        view.couldNotTell or 0, view.retryCount or 0, tostring(view.cooldownPending)))
    -- The harm the write guard watches for (Phase 16 section 2.9).
    ns.Log.Info("  Gamepad activeBar: " .. tostring(view.activeBar))
    if view.lastDefer then
        ns.Log.Info("  last deferral: " .. view.lastDefer)
    end
    ns.Log.Info("  Macros window: " .. tostring(view.macroWindow))
    ns.Log.Info("  inside the last write: " .. (view.lastInline or "nothing yet"))
    -- Not the write gate since D12, but it is what the first in-game run tripped on,
    -- so it stays visible.
    ns.Log.Info("  listening for UPDATE_MACROS: " .. ns.EscapeGuard.Neutralize(tostring(view.listenersNow)))
end

-- Phase 17 section 6: what the data provider is doing, and why a tooltip or a
-- marker is absent. The only place a QuestRejection is ever shown (D10).
local function commandQuests()
    local bridge = ns.QuestieDBBridge and ns.QuestieDBBridge.Inspect()
    if not bridge then
        ns.Log.Error("the QuestieDB bridge did not load")
        return
    end
    ns.Log.Info("QuestieDB: " .. ns.EscapeGuard.Neutralize(tostring(bridge.described)))
    -- Patch 02 section 4.4: the features that asked for QuestieDB and did not get it.
    if #(bridge.unmetConsumers or {}) > 0 then
        ns.Log.Warn("  off for want of it: " .. table.concat(bridge.unmetConsumers, ", "))
    end
    ns.Log.Info(format("  reads=%d cacheHits=%d cached: %d NPCs, %d quests, %d target lists",
        bridge.reads or 0, bridge.hits or 0, bridge.cachedNpcs or 0,
        bridge.cachedQuests or 0, bridge.cachedTargets or 0))
    -- Phase 18 section 5. A read that did not answer caches nothing, so this
    -- moving means QuestieDB refused something -- which used to look like missing
    -- data until a relog, because the empty answer was cached in its place.
    local readFailed = ns.Diagnostics.CountersFor("questieBridge").readFailed or 0
    if readFailed > 0 then
        ns.Log.Warn(format("  readFailed=%d: that many reads did not answer and were not cached",
            readFailed))
    else
        ns.Log.Info("  readFailed=0: every QuestieDB read answered")
    end
    -- Phase 27 section 9: what the quest list's dungeon rule can use.
    local zoneOk, zoneReason = ns.QuestieDBBridge.ZoneSupport()
    if zoneOk then
        ns.Log.Info("  quest list's dungeon rule: the quest log's headers and QuestieDB's places")
    else
        ns.Log.Info("  quest list's dungeon rule: the quest log's headers alone -- "
            .. ns.EscapeGuard.Neutralize(tostring(zoneReason)))
    end

    if ns.NPCQuests then
        local view = ns.NPCQuests.Inspect()
        ns.Log.Info(format("tooltips: enabled=%s registered=%s (there is no way to unregister)",
            tostring(view.enabled), tostring(view.registered)))
        -- Patch 02 section 4.3: the class mask's source, and whether these facts were
        -- read now because nothing has been hovered yet (audit finding 7).
        ns.Log.Info(format("  player: level=%s raceMask=%s classMask=%s%s%s",
            tostring(view.playerLevel), tostring(view.playerRaceMask),
            tostring(view.playerClassMask),
            view.playerClassMaskSource and (" (" .. tostring(view.playerClassMaskSource) .. ")") or "",
            view.playerFactsFresh and "  [read now: nothing hovered yet]" or ""))
        if view.lastNpcId then
            ns.Log.Info(format("  last hovered: %d %s", view.lastNpcId,
                tostring(view.lastNpcName or "<no name>")))
            ns.Log.Info("    offered: " .. (#view.offered > 0
                and table.concat(view.offered, ", ") or "none"))
            if #view.rejected > 0 then
                ns.Log.Info("    not offered: " .. table.concat(view.rejected, ", "))
            end
        else
            ns.Log.Info("  nothing hovered yet")
        end
    end

    if ns.QuestMarkers then
        local view = ns.QuestMarkers.Inspect()
        ns.Log.Info(format("markers: enabled=%s capability=%s%s",
            tostring(view.enabled), tostring(view.capability),
            view.capabilityReason and (" -- " .. tostring(view.capabilityReason)) or ""))
        ns.Log.Info(format("  targets: %d NPC ids from %d of %d quests%s",
            view.npcCount or 0, view.questsSeen or 0, view.questsExpected or 0,
            view.complete == false and "  (SHORT: a collapsed header may be hiding some)" or ""))
        ns.Log.Info(format("  plates attached=%d carrying a marker=%d  scale=%.2f offset=%d,%d",
            view.attached or 0, view.markers or 0, view.markerScale or 1,
            view.markerOffsetX or 0, view.markerOffsetY or 0))
        -- Phase 19 section 7. The objective-types line is in-game check 1: the five
        -- type strings the pairing compares against are not in the UI export, so
        -- this is where a wrong table shows itself.
        local pairing = view.pairing or {}
        ns.Log.Info(format("  claims: %d on %d NPC ids, %d paired to an objective, %d quest-level",
            view.claimCount or 0, view.npcCount or 0, view.pairedClaims or 0,
            (view.claimCount or 0) - (view.pairedClaims or 0)))
        ns.Log.Info(format("  pairing: paired=%d skipped=%d countMismatch=%d typeContradiction=%d unknownType=%d unreadable=%d",
            pairing.paired or 0, pairing.skipped or 0, pairing.countMismatch or 0,
            pairing.typeContradiction or 0, pairing.unknownType or 0, pairing.unreadable or 0))
        ns.Log.Info("  objective types seen: " .. (#(view.objectiveTypesSeen or {}) > 0
            and table.concat(view.objectiveTypesSeen, ", ") or "none"))
        ns.Log.Info(format("  satisfied: %d of %d claims", view.satisfiedClaims or 0,
            view.claimCount or 0))
        ns.Log.Info("  meaning: " .. (view.markersIgnoreProgress
            and "a marker stays until the quest leaves the log (setting)"
            or "a marker goes when its objective is satisfied"))
        -- The two lists side by side: if a mob you expect a marker on shows up in
        -- "seen" but not in "targets", the quest's objectives are the problem; if it
        -- is in neither, the plate never reached us.
        local named = {}
        for _, npcId in ipairs(view.targetIds or {}) do
            local npcName = ns.QuestieDBBridge and ns.QuestieDBBridge.NpcName(npcId)
            named[#named + 1] = npcName
                and format("%d (%s)", npcId, ns.EscapeGuard.Neutralize(npcName))
                or tostring(npcId)
        end
        ns.Log.Info("  wanted: " .. (#named > 0 and table.concat(named, ", ") or "none"))
        ns.Log.Info("  npc ids seen on plates: " .. (#(view.seenIds or {}) > 0
            and table.concat(view.seenIds, ", ") or "none"))
        if view.nameplatesOn == false then
            ns.Log.Warn("  nameplates are off, so no plate is ever offered and no marker is drawn")
        end
    end
end

-- Phase 24 section 8: the settings window.
local function commandOptions(word)
    local window = ns.SettingsWindow
    if not window then
        ns.Log.Error("the settings window did not load")
        return
    end
    if word == "status" then
        local lines = window.Status()
        for index = 1, #lines do
            ns.Log.Info(lines[index])
        end
        return
    end
    if word == "reset" then
        window.Reset()
        return
    end
    window.Toggle(window.ORIGIN.COMMAND)
end

local function commandFault()
    faultProbe.armed = true
    commandSetEnabled(FAULT_PROBE_ID, true)
    ns.Log.Info("fault probe armed; cast any spell and the probe should fault while the FSR tracker keeps running")
end

-- Exercises both drop policies now rather than waiting for Phase 2 to be the
-- first thing that ever calls the pool (§8).
-- What the client blocked while naming this addon. An attempt of "unknown" means
-- no probe of ours was in flight, so the block is taint spreading out of our code
-- rather than a protected call we made -- which is a different bug with a
-- different fix, and the readout must not blur them.
-- Taint, asked directly rather than inferred ----------------------------------
--
-- BlockWatch reports that the client blamed us for a blocked call. It cannot say
-- WHAT we tainted, so every conclusion drawn from it so far has been a hypothesis.
-- The client answers the question directly through two facilities, and neither was
-- being used:
--
--   issecurevariable(name)        -> isSecure, taintingAddon
--   issecurevariable(table, key)  -> same, for a field
--
-- and Blizzard's own taint log, which records the propagation path to a file.
--
-- The suspects are the functions and frames named in the blocks this addon has
-- been credited with, plus the frames it genuinely touches. A name that comes back
-- insecure WITH our addon named is proof; insecure with someone else named, or
-- with no name, is proof it is not ours.
local TAINT_SUSPECTS = {
    -- The chat globals come first because they are the ones the taint log
    -- actually named, and the first version of this list did not include them:
    -- it enumerated the functions that were BLOCKED rather than the variables
    -- that carried the taint, and so reported "11 secure, 0 tainted" while the
    -- client's own log was naming this addon.
    "SELECTED_CHAT_FRAME",
    "LAST_ACTIVE_CHAT_EDIT_BOX",
    "DEFAULT_CHAT_FRAME",
    "ChatFrame1",
    "ChatFrame1EditBox",
    "SetPreferredGamepadInteractTarget",
    "UseAction",
    "PlayerFrame",
    "GamepadMainActionBarFramePageUnitHostileTargetingActionBar",
    "GamepadMainActionBarFramePageUnitFriendlyTargetingActionBar",
    "GamepadMainActionBarFramePageUnitTopCenteredAnchorTopBar",
    "SpellFlyout",
    "CompactUnitFrame_UpdateAll",
    "CompactUnitFrame_SetUnit",
    "SettingsPanel",
    "InterfaceOptionsFrame",
}

local function reportOneSuspect(name)
    local reader = _G.issecurevariable
    local ok, isSecure, tainter = pcall(reader, name)
    if not ok then
        ns.Log.Warn(format("  %s: could not be checked", name))
        return nil
    end
    if isSecure then
        return true
    end

    local blamed = tostring(tainter or "unnamed")
    if blamed == ns.ADDON_NAME then
        ns.Log.Error(format("  %s: TAINTED BY US", name))
    else
        ns.Log.Warn(format("  %s: tainted by %s", name, blamed))
    end
    return false
end

local function commandTaint(subject)
    local reader = _G.issecurevariable
    if type(reader) ~= "function" then
        ns.Log.Error("this client does not expose issecurevariable, so taint cannot be inspected from Lua")
        ns.Log.Info("the taint log below still works; it is written by the client, not by us")
    else
        if subject and subject ~= "" then
            ns.Log.Info(format("checking '%s':", subject))
            if reportOneSuspect(subject) then
                ns.Log.Info(format("  %s: secure", subject))
            end
            return
        end

        local secure, tainted, ours = 0, 0, 0
        ns.Log.Info("taint check, suspects named in the blocks credited to this addon:")
        for index = 1, #TAINT_SUSPECTS do
            local name = TAINT_SUSPECTS[index]
            -- Always asked, even when the global holds nothing right now: taint
            -- attaches to the VARIABLE, so an absent value still has a real
            -- answer. Skipping them meant the suspects most worth checking --
            -- the protected functions themselves -- were never checked.
            local verdict = reportOneSuspect(name)
            local present = (_G[name] ~= nil) and "" or " (no value on this client)"
            if verdict == true then
                secure = secure + 1
                if present ~= "" then
                    ns.Log.Info(format("  %s: secure%s", name, present))
                end
            elseif verdict == false then
                tainted = tainted + 1
                local _, who = pcall(reader, name)
                if tostring(who) == ns.ADDON_NAME then ours = ours + 1 end
            end
        end
        ns.Log.Info(format("%d secure, %d tainted, %d of those ours", secure, tainted, ours))
    end

    -- Level 1 since Phase 9 (README, "To trace how taint reached a refusal"): the
    -- line above each blocked entry already names where that execution became
    -- tainted, and level 4 helped one session flood until it disconnected.
    ns.Log.Info("for the propagation path, which names the line that spread it:")
    ns.Log.Info("  keep BugGrabber installed, then /console taintLog 1, /reload, reproduce once, and quit")
    ns.Log.Info("  in Logs/taint.log, in the game folder, the line above each \"An action was blocked\"")
    ns.Log.Info("  is where that execution became tainted; copy the file before logging in again")
    ns.Log.Info("  /console taintLog 0   turns it back off; never use level 4")
end

-- The saved block log (Patch01Implementation section 4.6). Records survive a
-- reload, carry the path each refusal came through, and are bounded at 16.
local function commandBlocked(subcommand, argument)
    if not ns.BlockWatch then
        ns.Log.Error("the blocked-action watch did not load")
        return
    end

    local verb = string.lower(subcommand or "")

    if verb == "selftest" then
        local report = ns.BlockWatch.SelfTest()
        ns.Log.Info(format("selftest: %d/%d passed", report.passed, report.total))
        for index = 1, #report.failed do
            local failure = report.failed[index]
            ns.Log.Error(format("  %s: %s", failure.caseName,
                ns.EscapeGuard.Neutralize(tostring(failure.reason))))
        end
        return
    end

    if verb == "clear" then
        ns.Log.Info(format("cleared %d record(s)", ns.BlockWatch.Clear()))
        return
    end

    if verb == "stack" then
        local lines = ns.BlockWatch.StackLines(tonumber(argument))
        if not lines then
            ns.Log.Error(format("no record %s; /pa blocked lists them",
                ns.EscapeGuard.Neutralize(tostring(argument))))
            return
        end
        for index = 1, #lines do
            ns.Log.Info(lines[index])
        end
        return
    end

    if verb ~= "" then
        ns.Log.Error("usage: /pa blocked [stack <n> | clear | selftest]")
        return
    end

    -- "Saw nothing" and "was not watching" are different facts, and reporting the
    -- first when the second is true wasted a controlled test run.
    if not ns.BlockWatch.IsObserving() then
        ns.Log.Error("NOT OBSERVING: the blocked-action watch is disabled, so an empty tally means nothing")
        ns.Log.Info("  /pa on blockWatch to start watching, then /reload")
        return
    end

    local records = ns.BlockWatch.Records()
    ns.Log.Info(format("%d record(s); up to %d are kept", #records, ns.BlockWatch.Capacity()))
    for index = 1, #records do
        ns.Log.Info("  " .. ns.BlockWatch.Describe(index, records[index]))
    end

    -- Phase 9 section 6.2: during a storm only counts are kept, so they are listed.
    local storm = ns.BlockWatch.StormSummary()
    if storm.storming then
        ns.Log.Warn(format("STORM since %.0fs ago: %d refusals counted, no stacks read; /reload clears it",
            GetTime() - (storm.since or GetTime()), storm.refusals))
        for index = 1, #storm.byFunction do
            local entry = storm.byFunction[index]
            ns.Log.Info(format("  %dx %s", entry.count, ns.EscapeGuard.Neutralize(entry.name)))
        end
    else
        ns.Log.Info(format("no refusal storm this session (%d within %ds would start one)",
            storm.threshold, storm.windowSeconds))
    end
end

-- Phase 9 section 3.6: what earlier sessions counted, from the saved diagnostics.
local function describeCounters(counters)
    local names = {}
    for name, value in pairs(counters) do
        if value ~= 0 and value ~= false then
            names[#names + 1] = name
        end
    end
    table.sort(names)
    local parts = {}
    for index = 1, #names do
        parts[#parts + 1] = format("%s=%s", names[index], tostring(counters[names[index]]))
    end
    return table.concat(parts, " ")
end

local function commandDiag(subcommand)
    local verb = string.lower(subcommand or "")
    if verb == "clear" then
        ns.Log.Info(format("dropped %d earlier session record(s); this session keeps counting",
            ns.Diagnostics.ClearPrevious()))
        return
    end
    if verb ~= "" then
        ns.Log.Error("usage: /pa diag [clear]")
        return
    end

    local sessions, current = ns.Diagnostics.Sessions()
    local dateOf = _G.date
    ns.Log.Info(format("%d session record(s), newest first:", #sessions))
    for index = #sessions, 1, -1 do
        local record = sessions[index]
        local when = (type(dateOf) == "function") and dateOf("%Y-%m-%d %H:%M", record.startedAt)
            or tostring(record.startedAt)
        ns.Log.Info(format("%s %s build %s, addon %s",
            record == current and "*" or " ", when,
            ns.EscapeGuard.Neutralize(record.clientBuild), ns.EscapeGuard.Neutralize(record.addonVersion)))
        local featureIds = {}
        for featureId in pairs(record.counters) do
            featureIds[#featureIds + 1] = featureId
        end
        table.sort(featureIds)
        for position = 1, #featureIds do
            local line = describeCounters(record.counters[featureIds[position]])
            if line ~= "" then
                ns.Log.Info(format("    %s: %s", featureIds[position], line))
            end
        end
        for position = 1, #record.faults do
            local note = record.faults[position]
            ns.Log.Warn(format("    fault in %s: %s", ns.EscapeGuard.Neutralize(note.featureId), note.message))
        end
    end
end

local function commandPool()
    local created = 0
    local function factory()
        created = created + 1
        return { id = created }
    end
    local function reset(frame)
        frame.inUse = false
    end

    local strict = ns.FramePool.Create({
        poolName = "debug-strict",
        capacity = 2,
        dropPolicy = ns.DROP_POLICY.SURFACE_AND_FAIL,
        factory = factory,
        reset = reset,
    })
    local first = ns.FramePool.Acquire(strict)
    local second = ns.FramePool.Acquire(strict)
    local third, failure = ns.FramePool.Acquire(strict)
    ns.Log.Info(format("SURFACE_AND_FAIL: acquired %s, %s; third=%s (%s)",
        tostring(first and first.id), tostring(second and second.id),
        tostring(third), tostring(failure)))
    ns.FramePool.Release(strict, first)
    ns.FramePool.Release(strict, first)

    created = 0
    local recycling = ns.FramePool.Create({
        poolName = "debug-recycle",
        capacity = 2,
        dropPolicy = ns.DROP_POLICY.RECYCLE_OLDEST,
        factory = factory,
        reset = reset,
    })
    local oldest = ns.FramePool.Acquire(recycling)
    ns.FramePool.Acquire(recycling)
    local recycled = ns.FramePool.Acquire(recycling)
    ns.Log.Info(format("RECYCLE_OLDEST: oldest=%s reclaimed=%s same=%s",
        tostring(oldest and oldest.id), tostring(recycled and recycled.id),
        tostring(oldest == recycled)))
end

-- Phase 23 section 9: the price store, the recipe index and the item advice ------------------

local function dateText(at)
    if type(at) ~= "number" then
        return "never"
    end
    return date("%d %b %H:%M", at)
end

local function ageText(seconds)
    if type(seconds) ~= "number" then
        return "?"
    end
    if seconds < 3600 then
        return "under 1 h"
    end
    if seconds < 86400 then
        return format("%d h", math.floor(seconds / 3600))
    end
    return format("%d d", math.floor(seconds / 86400))
end

local function commandPrices(subcommand)
    if not ns.PriceStore then
        ns.Log.Error("the price store did not load")
        return
    end
    if string.lower(subcommand or "") == "clear" then
        ns.Log.Info(format("cleared %d auction prices", ns.PriceStore.Clear()))
        return
    end
    local itemId = tonumber(subcommand or "")
    if itemId then
        local kind, unitBuyout, listings, quantity, age = ns.PriceStore.UnitPrice(itemId, time())
        if kind == ns.PriceStore.PRICED then
            ns.Log.Info(format("item %d: %s each, %d listed, %d in all, %s ago", itemId,
                ns.Money.CoinText(unitBuyout), listings, quantity, ageText(age)))
        else
            ns.Log.Info(format("no price for item %d in the last scan", itemId))
        end
        return
    end
    local summary = ns.PriceStore.Summary()
    if summary then
        ns.Log.Info(format("last scan: %s (%s ago), %d items from %d listings%s", dateText(summary.scannedAt),
            ageText(time() - summary.scannedAt), summary.itemsPriced, summary.rowsRead,
            summary.partial and ", partial" or ""))
    else
        ns.Log.Info("no auction scan yet")
    end
    ns.Log.Info("  last request: " .. dateText(ns.PriceStore.LastRequestAt()))
    if ns.AuctionScan then
        local view = ns.AuctionScan.Status(time())
        local scan = ns.AuctionScan.Inspect()
        ns.Log.Info(format("  scan: %s%s%s", tostring(view.phase),
            view.waitSeconds and format(", next in %d:%02d", math.floor(view.waitSeconds / 60), view.waitSeconds % 60) or "",
            scan.standDown and (", stood down: " .. tostring(scan.standDown)) or ""))
        ns.Log.Info("  scan counters: " .. ns.AuctionScan.CounterLine(scan.counters))
    end
    ns.Log.Info("  counters: " .. ns.PriceStore.CounterLine())
end

local function commandRecipes(subcommand, argument)
    if not ns.RecipeStore then
        ns.Log.Error("the recipe store did not load")
        return
    end
    local word = string.lower(subcommand or "")
    if word == "forget" then
        if not argument or argument == "" then
            ns.Log.Warn("/pa recipes forget <number | name>")
            return
        end
        local outcome, detail, professions = ns.RecipeStore.Forget(argument)
        local shown = ns.EscapeGuard.Neutralize(argument)
        if outcome == ns.RecipeStore.FORGET.FORGOT then
            ns.Log.Info(format("forgot %s: %d profession(s)", ns.EscapeGuard.Neutralize(detail), professions))
            if ns.RecipeIndex then
                ns.RecipeIndex.RequestRebuild()
            end
        elseif outcome == ns.RecipeStore.FORGET.AMBIGUOUS then
            ns.Log.Warn(format("%d characters are named %s: give its number", detail, shown))
        else
            ns.Log.Warn(format("no character matches %s", shown))
        end
        return
    end
    if word == "clear" then
        local characters, recipes = ns.RecipeStore.Clear()
        if ns.RecipeIndex then
            ns.RecipeIndex.RequestRebuild()
        end
        ns.Log.Info(format("cleared the recipe index: %d character(s), %d recipe(s)", characters, recipes))
        return
    end
    local list = ns.RecipeStore.Characters()
    if #list == 0 then
        ns.Log.Info("no character recorded yet: open a profession window")
    end
    for index, entry in ipairs(list) do
        local parts = {}
        for _, profession in ipairs(entry.professions) do
            parts[#parts + 1] = format("%s %d/%d, %d of %d learned, read %s",
                ns.EscapeGuard.Neutralize(profession.name), profession.skillLevel, profession.maxSkillLevel,
                profession.learned, profession.listed, dateText(profession.readAt))
        end
        ns.Log.Info(format("%d. %s: %s", index, ns.EscapeGuard.Neutralize(ns.RecipeStore.DisplayName(entry)),
            #parts > 0 and concat(parts, "; ") or "no profession"))
    end
    local summary = ns.RecipeStore.IndexSummary()
    if summary then
        ns.Log.Info(format("  reagent index: %d items, built %s", summary.items, dateText(summary.builtAt)))
    else
        ns.Log.Info("  reagent index: not built")
    end
    ns.Log.Info(format("  %d recipes stored; store: %s", ns.RecipeStore.RecipeCount(), ns.RecipeStore.CounterLine()))
    if ns.RecipeIndex then
        local view = ns.RecipeIndex.Inspect()
        ns.Log.Info(format("  enabled=%s build=%s pass=%s rebuild=%s", tostring(view.enabled), tostring(view.build),
            tostring(view.passRunning), tostring(view.rebuildRunning)))
        ns.Log.Info("  counters: " .. ns.RecipeIndex.CounterLine(view.counters))
    end
end

local function commandAdvice(argument)
    if not ns.ItemAdvice then
        ns.Log.Error("the item advice did not load")
        return
    end
    local itemId = tonumber(argument or "")
    if not itemId then
        ns.Log.Warn("/pa advice <itemId>")
        return
    end
    local view = ns.ItemAdvice.Explain(itemId)
    ns.Log.Info(format("item %d: %s", itemId, view.line or format("no advice (%s)", tostring(view.detail))))
    local facts = view.facts
    if facts then
        ns.Log.Info(format("  sell %s, bind type %s, bound %s", ns.Money.CoinText(facts.sellPrice),
            tostring(facts.bindType), tostring(facts.boundKind)))
    else
        ns.Log.Info("  item not cached: no sell price or bind type yet")
    end
    local price = view.price
    if price.kind == ns.PriceStore.PRICED then
        ns.Log.Info(format("  auction %s each, %d listed, %s ago", ns.Money.CoinText(price.unitBuyout),
            price.listings, ageText(price.ageSeconds)))
    else
        ns.Log.Info("  no auction price")
    end
    local settings = view.settings
    ns.Log.Info(format("  cut %d%%, margin %d%%, prices trusted %d days, keep %s",
        math.floor(settings.auctionCut * 100 + 0.5), math.floor(settings.auctionMargin * 100 + 0.5),
        settings.priceMaxAgeDays, tostring(view.keep)))
    if view.usedInText then
        ns.Log.Info("  " .. view.usedInText)
    end
    if not view.bindEnumComplete then
        ns.Log.Warn("  the bind enum is incomplete on this client: no AUCTION advice")
    end
end

-- Phase 25 section 8: the craft panel, and one item's prices and zones -----------------------

local function reportCraftItem(view)
    ns.Log.Info(view.name and format("item %d: %s", view.itemId, ns.EscapeGuard.Neutralize(view.name))
        or format("item %d", view.itemId))
    if view.auctionKind == ns.PriceStore.PRICED then
        ns.Log.Info(format("  auction: %s each, %d listed, %s ago", ns.Money.CoinText(view.unitBuyout),
            view.listings, ageText(view.ageSeconds)))
    else
        ns.Log.Info("  auction: no price in the last scan")
    end
    local vendor = "none"
    if view.vendorKind == ns.KaydeeBridge.PRICE.KNOWN then
        vendor = view.vendorText .. " each"
    elseif view.vendorKind == ns.KaydeeBridge.PRICE.PENDING then
        vendor = "not asked"
    end
    ns.Log.Info(format("  vendor: %s (Kaydee: %s)", vendor, ns.KaydeeBridge.Inspect().status))
    -- Phase 29 section 4.3: every zone, where it comes from, or why it was not read.
    ns.Log.Info("  zones: " .. view.zones)
end

local function commandCraft(argument)
    if not ns.CraftPanel then
        ns.Log.Error("the craft panel did not load")
        return
    end
    -- The panel attaches the bridge when it enables; with the panel off, nothing has.
    ns.KaydeeBridge.Attach()
    if argument then
        local itemId = tonumber(argument)
        if not itemId or itemId < 1 or itemId > 2147483647 or itemId ~= math.floor(itemId) then
            ns.Log.Warn("/pa craft [itemId]")
            return
        end
        ns.CraftPanel.Lookup(itemId, reportCraftItem)
        return
    end
    local panel = ns.CraftPanel.Inspect()
    local view = panel.view
    local subject = ""
    if view.recipe then
        subject = format(", recipe %d: %s", view.recipeId, ns.EscapeGuard.Neutralize(view.recipe.name))
    elseif view.recipeId then
        subject = format(", recipe %d", view.recipeId)
    end
    ns.Log.Info(format("craft panel: %s%s%s", view.kind, view.reason and (" (" .. view.reason .. ")") or "", subject))
    for _, line in ipairs(panel.costing and panel.costing.reagents or {}) do
        ns.Log.Info(format("  item %d x%d: %s%s", line.itemId, line.quantity, line.source,
            line.subtotal and (", " .. ns.Money.CoinText(line.subtotal) .. " in all") or ""))
    end
    local bridge = ns.KaydeeBridge.Inspect()
    ns.Log.Info(format("  Kaydee: %s%s, %d item(s) remembered", bridge.status,
        bridge.reason and (" (" .. bridge.reason .. ")") or "", bridge.cached))
    ns.Log.Info("  counters: " .. ns.CraftPanel.CounterLine(panel.counters))
    ns.Log.Info("  vendor counters: " .. ns.KaydeeBridge.CounterLine())
    ns.Log.Info("  zone counters: " .. ns.ReagentSources.CounterLine())
end

-- Phase 26 section 6: the gold window --------------------------------------------------------

local function reportGold()
    local view = ns.GoldWindow.Inspect()
    local ranking = view.ranking
    ns.Log.Info(format("gold window: %s%s; ranking: %s%s", view.place, view.enabled and "" or " (off)",
        ranking and format("%s, %d row(s)", ranking.kind, #ranking.rows) or "none yet",
        view.rankingNow and ", ranking now" or ""))
    if ranking then
        local inputs, leftOut = ranking.inputs, ranking.leftOut
        ns.Log.Info(format("  ranked on: recipes %d, prices %d, vendors %d, cut %d%%, old scan %s, at least %d listing(s), recipes to learn %s",
            inputs.recipes, inputs.prices, inputs.vendors, inputs.cutPercent, inputs.scanOld and "yes" or "no",
            inputs.minimumListings, inputs.includeUnlearned and "yes" or "no"))
        ns.Log.Info(format("  left out: %d unpriced reagent, %d no auction price, %d few listings, %d no profit",
            leftOut.unpricedReagents, leftOut.noAuctionPrice, leftOut.fewListings, leftOut.unprofitable))
    end
    local scan = ns.PriceStore.Summary()
    ns.Log.Info("  scan: " .. (scan and (ns.CraftCost.AgeText(math.max(0, time() - scan.scannedAt)) .. " old") or "none yet"))
    ns.Log.Info("  counters: " .. ns.GoldWindow.CounterLine(view.counters))
end

local function commandGold(argument)
    if not ns.GoldWindow then
        ns.Log.Error("the gold window did not load")
    elseif argument == "status" then
        reportGold()
    elseif argument then
        ns.Log.Warn("/pa gold [status]")
    elseif not ns.GoldWindow.Toggle() then
        ns.Log.Warn("the gold window is off: /pa on goldWindow")
    end
end

-- Phase 27 section 9: the quest list ---------------------------------------------------------

local function verdictText(verdict)
    if not verdict then
        return "-"
    end
    return verdict.reason and format("%s(%s)", verdict.kind, verdict.reason) or verdict.kind
end

local function commandQuestList()
    if not ns.QuestList then
        ns.Log.Error("the quest list did not load")
        return
    end
    local view = ns.QuestList.Inspect()
    if not view.enabled then
        ns.Log.Warn("The quest list is off (/pa on questList)")
        return
    end
    local snapshot = view.snapshot
    ns.Log.Info(format("quest list: %s%s; %d listed of %d in the log; %d under collapsed headers",
        view.shown and "shown" or "hidden", view.previewing and " (preview samples)" or "",
        view.drawnCount or 0, snapshot and snapshot.inLog or 0, snapshot and snapshot.collapsedUnseen or 0))
    local place, visit = view.place or {}, view.visit
    if place.kind == "Instance" then
        ns.Log.Info(format("  place: %s, a %s, instance %d", ns.EscapeGuard.Neutralize(tostring(place.name)),
            tostring(place.dungeonKind), place.instanceId or 0))
    else
        ns.Log.Info("  place: outside any dungeon or raid")
    end
    local areas = visit and visit.areas
    if areas then
        ns.Log.Info(format("  areas: %s, %d from QuestieDB's ZoneDB%s", tostring(areas.kind), #(areas.areas or {}),
            areas.reason and (" -- " .. ns.EscapeGuard.Neutralize(tostring(areas.reason))) or ""))
    end
    ns.Log.Info(format("  focus: %s%s", tostring(view.focus),
        view.focusNote and (" -- " .. ns.EscapeGuard.Neutralize(view.focusNote)) or ""))
    for _, entry in ipairs(snapshot and snapshot.entries or {}) do
        ns.Log.Info(format("  %d at %d: level %s%s, colour %s, tag %s, %s, %s", entry.questId, entry.logIndex,
            tostring(entry.level or "-"), entry.elite and "+" or "", tostring(entry.levelColourSource),
            entry.tag and ns.EscapeGuard.Neutralize(entry.tag) or "-", entry.newInForever and "new" or "Classic",
            verdictText(visit and visit.verdicts[entry.questId])))
    end
    ns.Log.Info("  counters: " .. ns.QuestList.CounterLine(view.counters))
end

-- Phase 23 section 4.4: the typed route to the scan box's button. Typed in chat only: a macro
-- on a controller bar would run this inside the press's execution (Patch 03 section 6.3).
local function commandScan()
    if not ns.AuctionScan then
        ns.Log.Error("the auction scan did not load")
        return
    end
    ns.AuctionScan.Start(ns.AuctionScan.ORIGIN.COMMAND)
end

-- Phase 29 section 9: the mailbox's Open All button, and the trinkets. Both read and report; neither
-- changes anything.
local function commandMail()
    if not ns.OpenAllMail then
        ns.Log.Error("Open All Mail did not load")
        return
    end
    ns.Log.Info("Open All Mail is " .. ns.OpenAllMail.Describe())
    ns.Log.Info("  counters: " .. ns.OpenAllMail.CounterLine())
end

local function commandTrinkets()
    if not ns.TrinketBox then
        ns.Log.Error("the trinket box did not load")
        return
    end
    for _, line in ipairs(ns.TrinketBox.Report()) do
        ns.Log.Info(line)
    end
end

-- Phase 30 section 9: the flight, the two features that follow it, the perk and the kept times. It reads and
-- reports, and moves no counter; with clear, it forgets the kept times.
local function commandFlight(subcommand)
    if not (ns.Flight and ns.FlightTimes and ns.FlightCountdown and ns.FlightCamera) then
        ns.Log.Error("the flight features did not load")
        return
    end
    local word = string.lower(subcommand or "")
    if word == "clear" then
        local forgotten = ns.FlightTimes.Forget()
        ns.Log.Info(format("forgot the times of %d route%s", forgotten, forgotten == 1 and "" or "s"))
        return
    elseif word ~= "" then
        ns.Log.Warn("/pa flight [clear]")
        return
    end
    local perk, last = ns.FlightTimes.ReadPerk(), ns.FlightCountdown.DescribeLast()
    local routes, flights = ns.FlightTimes.Count()
    ns.Log.Info("flight: " .. ns.FlightCountdown.DescribeFlight(GetTime()))
    ns.Log.Info("  countdown: " .. ns.FlightCountdown.Describe())
    ns.Log.Info("  camera: " .. ns.FlightCamera.Describe())
    ns.Log.Info("  Frequent Flier: " .. (perk == nil and "could not be read" or perk and "yes" or "no"))
    ns.Log.Info(format("  times kept: %d route%s, %d flight%s", routes, routes == 1 and "" or "s", flights,
        flights == 1 and "" or "s"))
    if last then
        ns.Log.Info("  the last flight: " .. last)
    end
    ns.Log.Info("  flight counters: " .. ns.Flight.CounterLine())
    ns.Log.Info("  time counters: " .. ns.FlightTimes.CounterLine())
    ns.Log.Info("  countdown counters: " .. ns.FlightCountdown.CounterLine())
    ns.Log.Info("  camera counters: " .. ns.FlightCamera.CounterLine())
end

-- Phase 32 section 12: a feature's standing in a word, with the reason when it is not its switch.
local function standingText(featureId)
    local featureState, reason = ns.Registry.State(featureId)
    if featureState == ns.FEATURE_STATE.ENABLED then
        return "on"
    elseif featureState == ns.FEATURE_STATE.DISABLED then
        return "off"
    end
    return format("%s: %s", string.lower(tostring(featureState)),
        ns.EscapeGuard.Neutralize(tostring(reason or "no reason given")))
end

-- The posture gauge, the runner markers, the fight under way and the paladin's spells. It reports what the last look
-- left, asks the client nothing, and moves no counter. With run, it shows the gauge's RUN for a few seconds, so that it
-- can be looked at without a lost fight (Phase 33 section 14).
local function commandGauge(subcommand)
    if not (ns.PostureGauge and ns.RunnerMarkers and ns.FightWatch and ns.PaladinKit and ns.FightStore
            and ns.HealingPotions and ns.RestPlace) then
        ns.Log.Error("the posture gauge did not load")
        return
    end
    local word = string.lower(subcommand or "")
    if word == "run" then
        local shown, why = ns.PostureGauge.ShowBailoutSample()
        if not shown then
            ns.Log.Warn("RUN cannot be shown now: " .. why)
        end
        return
    elseif word ~= "" then
        ns.Log.Warn("/pa gauge [run]")
        return
    end
    ns.Log.Info("posture gauge: " .. standingText("postureGauge"))
    ns.Log.Info(format("  runner markers: %s, %d on nameplates", standingText("runnerMarkers"), ns.RunnerMarkers.Count()))
    for _, line in ipairs(ns.FightWatch.Describe(GetTime())) do
        ns.Log.Info("  " .. line)
    end
    ns.Log.Info("  spells: " .. ns.PaladinKit.Describe())
    ns.Log.Info(format("  kinds known to run: %d; /pa fights forget forgets them", ns.FightStore.RunnerKindCount()))
    ns.Log.Info("  fight counters: " .. ns.FightWatch.CounterLine())
    ns.Log.Info("  spell counters: " .. ns.PaladinKit.CounterLine())
    ns.Log.Info("  potion counters: " .. ns.HealingPotions.CounterLine())
    ns.Log.Info("  gauge counters: " .. ns.PostureGauge.CounterLine())
    ns.Log.Info("  marker counters: " .. ns.RunnerMarkers.CounterLine())
    ns.Log.Info("  place counters: " .. ns.RestPlace.CounterLine())
end

-- The fight log: opened or closed as its button does, or the newest fight in words, or what the fights have taught; or
-- emptied. The fights and the kinds that run are two things, and each is forgotten by a word of its own.
local function commandFights(subcommand)
    if not (ns.FightLog and ns.FightStore) then
        ns.Log.Error("the fight log did not load")
        return
    end
    local word = string.lower(subcommand or "")
    if word == "" then
        if not ns.FightLog.Toggle() then
            ns.Log.Warn("the fight log is " .. standingText("fightLog"))
        end
    elseif word == "last" then
        for _, line in ipairs(ns.FightLog.DescribeLast() or { "no fights yet" }) do
            ns.Log.Info(line)
        end
        ns.Log.Info("  log counters: " .. ns.FightLog.CounterLine())
        ns.Log.Info("  store counters: " .. ns.FightStore.CounterLine())
    elseif word == "learned" then
        for _, line in ipairs(ns.FightLog.DescribeLearned()) do
            ns.Log.Info(line)
        end
    elseif word == "clear" then
        local cleared = ns.FightStore.Clear()
        ns.FightLog.Redraw()
        ns.Log.Info(format("cleared %d fight%s", cleared, cleared == 1 and "" or "s"))
    elseif word == "forget" then
        local forgotten = ns.FightStore.ForgetRunnerKinds()
        ns.Log.Info(format("forgot %d kind%s that run", forgotten, forgotten == 1 and "" or "s"))
    else
        ns.Log.Warn("/pa fights [last | learned | clear | forget]")
    end
end

-- Phase 28 section 9: the typed route to the share box. Typed in chat only, for commandScan's reason.
-- The argument is everything after "share", so a zone's name can hold spaces.
local function commandShare(argument)
    if not ns.QuestShare then
        ns.Log.Error("quest sharing did not load")
        return
    end
    ns.QuestShare.Command(argument)
end

local function commandHelp()
    ns.Log.Info("/pa status [all]        feature states; all includes internal ones")
    ns.Log.Info("/pa on / off <feature>  toggle a feature at runtime")
    ns.Log.Info("/pa get <feature>       show stored settings")
    ns.Log.Info("/pa set <f> <k> <v>     change a setting and apply it live")
    ns.Log.Info("/pa fsr                 FSR tracker state, phase and window")
    ns.Log.Info("/pa fault               arm the fault probe, then cast anything")
    ns.Log.Info("/pa failenable          enable the probe whose enable always fails")
    ns.Log.Info("/pa pool                exercise both frame pool drop policies")
    ns.Log.Info("/pa plates              nameplate tracking, ledger, capability state, player name colours and the draw distance")
    ns.Log.Info("/pa dps                 refresh the damage breakdown panel and report it")
    ns.Log.Info("/pa options [status|reset]  the settings window: open or close it, report it, or centre it")
    ns.Log.Info("/pa preview [on|off|threat|dps|flight]  show every window with sample contents while you adjust")
    ns.Log.Info("/pa threat              the threat panel's rows, timer and counters")
    ns.Log.Info("/pa role [tank|dps|auto] the role the threat colours are for; with a word, set it")
    ns.Log.Info("/pa upkeep [test]       what Upkeep shows and how it read it; test posts a low-supply toast")
    ns.Log.Info("/pa rares [test]        rare alerts: the map, remembered rares, counters; test posts one")
    ns.Log.Info("/pa skills              what the skills window shows, and how each row resolved")
    ns.Log.Info("/pa toasts [test]       toast and loot counts; test posts one of each of the seven toasts")
    ns.Log.Info("/pa bags                tidy bags: sorts, skips, and who listens")
    ns.Log.Info("/pa vend                sell junk: the last sale and any skips")
    ns.Log.Info("/pa mail                the mailbox's Open All button: whether PersonalAddon shows it")
    ns.Log.Info("/pa trinkets            your two trinkets, their cooldowns, and the ones in your bags")
    ns.Log.Info("/pa flight [clear]      the flight you are on, its countdown and camera, and the flight times kept; clear forgets the times")
    ns.Log.Info("/pa gauge [run]         the posture gauge, the fight under way and what you have left for it; run shows its RUN for a few seconds")
    ns.Log.Info("/pa fights [last|learned|clear|forget]  open or close the fight log; last, the newest fight; learned, what the fights have taught; clear forgets the fights, forget the kinds that run")
    ns.Log.Info("/pa consumables         the four macros: what each will use, and why not")
    ns.Log.Info("/pa quests              QuestieDB's state, offered quests, and marker targets")
    ns.Log.Info("/pa questlist           the quest list: what it shows, the dungeon rule and each quest's verdict")
    ns.Log.Info("/pa share               the quest log's zones, numbered, and the last run; with a number, a zone or all, shares them with your party; stop ends it")
    ns.Log.Info("/pa prices [clear|<item>]  auction prices from the last scan; clear empties them")
    ns.Log.Info("/pa recipes             each character's professions and recipes, numbered")
    ns.Log.Info("/pa recipes forget <n|name>  forget one character; clear forgets all")
    ns.Log.Info("/pa advice <item>       the tooltip's advice for an item, with its inputs")
    ns.Log.Info("/pa craft [itemId]      the craft panel and why it is hidden; with an item, its prices and every zone")
    ns.Log.Info("/pa gold [status]       show or hide the most profitable crafts; status reports the ranking")
    ns.Log.Info("/pa scan                scan the auction house now, as the scan box's button does")
    ns.Log.Info("/pa blocked             refusals the client blamed on this addon, with their paths")
    ns.Log.Info("/pa blocked stack <n>   one record's stored stack")
    ns.Log.Info("/pa blocked clear       empty the saved block log")
    ns.Log.Info("/pa blocked selftest    check the recorder against fixed samples")
    ns.Log.Info("/pa diag                counters and fault notes from the last five sessions")
    ns.Log.Info("/pa diag clear          drop all but the current session's record")
    ns.Log.Info("/pa taint [name]        ask the client what is tainted, and by whom")
end

-- Phase 13 section 7: the preview's state, each group's focus and subject, and
-- one line per KNOWN window -- so one that is off, or standing aside, says so
-- rather than being missing.
local function reportPreview(subcommand)
    if not ns.Preview then
        ns.Log.Error("the preview did not load")
        return
    end

    local wanted = string.lower(subcommand or "")
    if wanted == "on" or wanted == "off" then
        ns.Preview.SetEnabled(wanted == "on")
    elseif wanted == "threat" then
        ns.Preview.Focus(ns.PREVIEW_PANEL.THREAT_PANEL)
    elseif wanted == "dps" then
        ns.Preview.Focus(ns.PREVIEW_PANEL.DAMAGE_BREAKDOWN)
    elseif wanted == "flight" then
        ns.Preview.Focus(ns.PREVIEW_PANEL.FLIGHT_COUNTDOWN)
    elseif wanted ~= "" then
        ns.Log.Warn("/pa preview [on | off | threat | dps | flight]")
        return
    end

    local view = ns.Preview.Inspect()
    ns.Log.Info(format("preview=%s observing=%s", tostring(view.state),
        tostring(view.observing)))
    if view.refusal then
        ns.Log.Warn("  " .. tostring(view.refusal))
    end

    for index = 1, #view.windows do
        local window = view.windows[index]
        local line = format("  %-16s %s", window.panelId, tostring(window.kind or "-"))
        if window.kind == ns.Preview.OUTCOME.SKIPPED then
            line = line .. format(" (%s)", tostring(window.detail))
        elseif window.kind == ns.Preview.OUTCOME.DEFERRED then
            line = line .. format(" (showing %s instead)", tostring(window.detail))
        elseif window.kind == ns.Preview.OUTCOME.SHOWN then
            line = line .. format(" (%d rows)", window.rowsDrawn or 0)
        elseif not window.registered then
            line = line .. format(" (%s)", tostring(window.standing))
        end
        ns.Log.Info(line)
    end

    for group, focused in pairs(view.focus) do
        ns.Log.Info(format("  focus %-12s %s  subject=%s", tostring(group),
            tostring(focused), tostring(view.subject[group] or "none")))
    end
end

local function handler(input)
    local words = {}
    for word in string.gmatch(input or "", "%S+") do
        words[#words + 1] = word
    end

    local command = string.lower(words[1] or "")

    if command == "" or command == "help" then
        commandHelp()
    elseif command == "status" then
        commandStatus(words[2] == "all")
    elseif command == "on" then
        commandSetEnabled(words[2], true)
    elseif command == "off" then
        commandSetEnabled(words[2], false)
    elseif command == "get" then
        commandGet(words[2])
    elseif command == "set" then
        -- Everything after the key, not just the next word. Phase 16's macro names
        -- are the first settings whose values contain spaces, and `/pa set` is the
        -- only way to change them (section 7 keeps text fields out of Settings), so
        -- taking words[4] alone would have made every default name unsettable.
        commandSet(words[2], words[3], concat(words, " ", 4, #words))
    elseif command == "fsr" then
        commandFsr()
    elseif command == "fault" then
        commandFault()
    elseif command == "failenable" then
        commandSetEnabled(ENABLE_FAIL_PROBE_ID, true)
    elseif command == "pool" then
        commandPool()
    elseif command == "plates" then
        commandPlates()
    elseif command == "dps" then
        commandDps()
    elseif command == "options" then
        commandOptions(words[2])
    elseif command == "preview" then
        reportPreview(words[2])
    elseif command == "threat" then
        commandThreat()
    elseif command == "role" then
        commandRole(words[2])
    elseif command == "upkeep" then
        commandUpkeep(words[2])
    elseif command == "rares" then
        commandRares(words[2])
    elseif command == "skills" then
        commandSkills()
    elseif command == "toasts" then
        commandToasts(words[2])
    elseif command == "bags" then
        commandBags()
    elseif command == "vend" then
        commandVend()
    elseif command == "mail" then
        commandMail()
    elseif command == "trinkets" then
        commandTrinkets()
    elseif command == "flight" then
        commandFlight(words[2])
    elseif command == "gauge" then
        commandGauge(words[2])
    elseif command == "fights" then
        commandFights(words[2])
    elseif command == "consumables" then
        commandConsumables()
    elseif command == "quests" then
        commandQuests()
    elseif command == "questlist" then
        commandQuestList()
    elseif command == "share" then
        commandShare(concat(words, " ", 2, #words))
    elseif command == "prices" then
        commandPrices(words[2])
    elseif command == "recipes" then
        commandRecipes(words[2], concat(words, " ", 3, #words))
    elseif command == "advice" then
        commandAdvice(words[2])
    elseif command == "craft" then
        commandCraft(words[2])
    elseif command == "gold" then
        commandGold(words[2])
    elseif command == "scan" then
        commandScan()
    elseif command == "blocked" then
        commandBlocked(words[2], words[3])
    elseif command == "diag" then
        commandDiag(words[2])
    elseif command == "taint" then
        commandTaint(words[2])
    else
        ns.Log.Error("unknown command: " .. command)
        commandHelp()
    end
end

SLASH_PERSONALADDON_DEBUG1 = "/pa"
SLASH_PERSONALADDON_DEBUG2 = "/personaladdon"
SlashCmdList["PERSONALADDON_DEBUG"] = handler

Debug.FAULT_PROBE_ID = FAULT_PROBE_ID
Debug.ENABLE_FAIL_PROBE_ID = ENABLE_FAIL_PROBE_ID
