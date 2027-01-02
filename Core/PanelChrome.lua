-- Core/PanelChrome.lua
-- The look of this addon's panels, in one place (Phase 8 section 4.2). Moved out
-- of the damage breakdown when the skills window became its second consumer: the
-- window has to look like the breakdown panel, and two copies of the border chain
-- would drift apart the first time either changed.
--
-- Since Phase 31 every window has two borders, and shows one: the bags' seven lines, or the
-- grey one of before (Architecture/20261230-Phase31.md section 5). The colours are Core/Look.lua's,
-- and one opacity serves every window's background. Features/Appearance.lua sets both.
--
-- Every panel built here is parented to UIParent, or to another frame of ours (Patch
-- 03 section 6.2: the role box under the skills panel), never to a Blizzard frame.
-- SmartNavigation post-hooks CreateFrame and rebuilds a panel's navigation state,
-- in the caller's execution, when a new frame's parent chain reaches a panel it
-- tracks (Patch 01 section 0.2). A child of ours under a Blizzard panel would put
-- our taint there.

local ADDON_NAME, ns = ...

local PanelChrome = {}
ns.PanelChrome = PanelChrome

local format, pcall, tostring = string.format, pcall, tostring

-- The two sides of a box on which something can open.
local SIDE = { LEFT = "Left", RIGHT = "Right" }
PanelChrome.SIDE = SIDE

-- Every window built, for a change of look, opacity or screen. A window is never freed, so this is as long as the
-- addon has windows.
local windows = {}
local opacity = ns.PLAIN_OPACITY
-- The scale at which a unit of a frame that ignores its parents' is one pixel; nil until the screen's height reads.
local pixelScale = nil
local PLAIN_BORDER_ALPHA = 0.7

-- Last resort: four thin edge textures we draw ourselves. Not an in-game border,
-- but it always works, and a visible edge beats none.
local function buildManualBorder(panel)
    local function edge(firstPoint, secondPoint, width, height)
        local texture = panel:CreateTexture(nil, "BORDER")
        if texture.SetColorTexture then
            texture:SetColorTexture(0.55, 0.55, 0.55, 0.9)
        else
            texture:SetTexture(0.55, 0.55, 0.55, 0.9)
        end
        texture:SetPoint(firstPoint, panel, firstPoint, 0, 0)
        texture:SetPoint(secondPoint, panel, secondPoint, 0, 0)
        if width then texture:SetWidth(width) end
        if height then texture:SetHeight(height) end
        return texture
    end

    return {
        edge("TOPLEFT", "TOPRIGHT", nil, 1),
        edge("BOTTOMLEFT", "BOTTOMRIGHT", nil, 1),
        edge("TOPLEFT", "BOTTOMLEFT", 1, nil),
        edge("TOPRIGHT", "BOTTOMRIGHT", 1, nil),
    }
end

local function setShown(regions, shown)
    for index = 1, #regions do
        if shown then
            regions[index]:Show()
        else
            regions[index]:Hide()
        end
    end
end

-- Phase 4's first revision guarded this with `if panel.SetBackdrop then`, which on
-- this client is false -- so the border was skipped SILENTLY and no border appeared
-- with no message saying why. The guard was right; failing quietly was not.
--
-- SetBackdrop needs the frame to be created with BackdropTemplate on modern
-- clients, so the frame itself is created through a chain and the border through a
-- second one. Whichever works is reported by the owner's /pa command.
local FRAME_TEMPLATES = { "BackdropTemplate" }
local BORDER_TEMPLATES = {
    "TooltipBorderedFrameTemplate",
    "DialogBorderTemplate",
    "ThinBorderTemplate",
    "InsetFrameTemplate3",
}

local function createPanelFrame(frameName, parent)
    for index = 1, #FRAME_TEMPLATES do
        local ok, frame = pcall(CreateFrame, "Frame", frameName,
            parent, FRAME_TEMPLATES[index])
        if ok and frame then
            return frame, FRAME_TEMPLATES[index]
        end
    end
    return CreateFrame("Frame", frameName, parent), nil
end

-- The border of before. Answers its kind, for /pa, and a function that shows or hides it.
local function applyBorder(panel, ownerKey, ownerLabel)
    if panel.SetBackdrop then
        local ok = pcall(panel.SetBackdrop, panel, {
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        if ok then
            return "backdrop", function(shown)
                if panel.SetBackdropBorderColor then
                    pcall(panel.SetBackdropBorderColor, panel, 1, 1, 1, shown and PLAIN_BORDER_ALPHA or 0)
                end
            end
        end
    end

    -- A bordered child frame stretched over the panel. This is how the client's own
    -- windows get their edges, so it is the closest thing to "any border currently
    -- in game". The child's parent is our panel, so SmartNavigation's CreateFrame
    -- hook finds no Blizzard panel above it.
    for index = 1, #BORDER_TEMPLATES do
        local ok, child = pcall(CreateFrame, "Frame", nil, panel, BORDER_TEMPLATES[index])
        if ok and child then
            local anchored = pcall(child.SetAllPoints, child, panel)
            if anchored then
                panel.borderFrame = child
                return BORDER_TEMPLATES[index], function(shown) setShown({ child }, shown) end
            end
            pcall(child.Hide, child)
        end
    end

    local edges = buildManualBorder(panel)
    ns.Log.Once(ownerKey .. ":manualborder", format(
        "no in-game border template was available on this client; %s draws a plain edge instead",
        ownerLabel))
    return "manual", function(shown) setShown(edges, shown) end
end

-- The bags' border (Phase 31 section 5.2) -------------------------------------------

-- 768 over the screen's height in pixels, the client's own conversion (premise SCREEN-PIXEL-UNIT). Nil when the height
-- does not read, or is no height: a minimised client may answer 0, and 768 / 0 is no scale (Phase 31 audit finding 1).
local function readPixelScale()
    local kind, height = ns.ClientRead.CallNth(_G.GetPhysicalScreenSize, 2, "number")
    if kind == ns.ClientRead.PLAIN and height > 0 and height < math.huge then
        return 768 / height
    end
    return nil
end

-- A border that is not one pixel to a line. Nothing else is wrong with the window, so it is counted, and said once.
local function noteUneven(reason)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor("appearance"), "linesUneven")
    ns.Log.Once("chrome:uneven", "the window borders may look uneven: " .. reason)
end

local function ignoreScales(lines, scale)
    lines:SetIgnoreParentScale(true)
    lines:SetScale(scale)
end

-- Gives a border's lines a pixel to a unit. Both calls or neither: with one of them the lines would have a third size.
-- Guarded, because a border is decoration, and one that raises must not take down the feature whose window it edges.
local function fitToPixel(lines)
    if not pixelScale then
        noteUneven("this client does not say how high the screen is")
        return false
    end
    if pcall(ignoreScales, lines, pixelScale) then
        lines.fitted = true
        return true
    end
    -- The first call may have gone through before the second raised. A border that fitted before keeps that fit.
    if not lines.fitted then
        pcall(lines.SetIgnoreParentScale, lines, false)
    end
    noteUneven("this client cannot fit them to the screen's pixels")
    return false
end

-- One side of a line runs from its first corner to its second; x and y are the way in from each corner.
local CORNERS = {
    { point = "TOPLEFT", x = 1, y = -1 },
    { point = "TOPRIGHT", x = -1, y = -1 },
    { point = "BOTTOMRIGHT", x = -1, y = 1 },
    { point = "BOTTOMLEFT", x = 1, y = 1 },
}

-- One line, all four sides, `depth` in from the frame's edge. Each side reaches in as far as the innermost line does and
-- lies under the ones inside it, so of each only its outer pixel is seen, and where the client rounds a line's side the
-- wrong way the next one shows there and not the scene (the user's test 2).
local function drawLine(lines, depth, red, green, blue)
    local thickness = #ns.BORDER_LINES - depth
    for side = 1, #CORNERS do
        local band = lines:CreateTexture(nil, "BORDER", nil, depth)
        band:SetColorTexture(red, green, blue, 1)
        -- The two corners decide the length; the other of the two is the thickness.
        band:SetWidth(thickness)
        band:SetHeight(thickness)
        for step = 0, 1 do
            local corner = CORNERS[(side + step - 1) % #CORNERS + 1]
            band:SetPoint(corner.point, lines, corner.point, corner.x * depth, corner.y * depth)
        end
    end
end

-- Seven lines around a window, three of them outside its edge, on a frame of their own that ignores every scale but the
-- screen's and shares the window's level: over the window's background and under what the window shows (premise
-- BORDER-SHARES-LEVEL; the user's test 2). It has no script and takes no mouse.
local function buildLines(panel)
    local lines = CreateFrame("Frame", nil, panel)
    lines:EnableMouse(false)
    local outside, shift = ns.BORDER_LINES_OUTSIDE, ns.BORDER_SHIFT
    lines:SetPoint("TOPLEFT", panel, "TOPLEFT", shift - outside, shift + outside)
    lines:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", shift + outside, shift - outside)
    -- Without it the lines are drawn a level higher, which covers nothing.
    pcall(lines.SetUsingParentLevel, lines, true)
    pixelScale = pixelScale or readPixelScale()
    fitToPixel(lines)
    for index = 1, #ns.BORDER_LINES do
        drawLine(lines, index - 1, ns.ConfigSchema.HexToRgb(ns.BORDER_LINES[index]))
    end
    return lines
end

-- Shows the border of the look in use and hides the other.
local function wearLook(chrome)
    local bagLook = ns.Look.Current() == ns.LOOK.BAG
    setShown({ chrome.lines }, bagLook)
    chrome.showPlainBorder(not bagLook)
end

-- Builds a panel frame styled as the damage breakdown panel is. The frame comes
-- back hidden and unanchored; the owner anchors it.
--
-- spec.frameName   global name, or nil
-- spec.width       width in pixels
-- spec.height      initial height in pixels
-- spec.strata      frame strata, or nil to inherit UIParent's
-- spec.ownerKey    prefix for this panel's once-only notices
-- spec.ownerLabel  how a notice names the panel, e.g. "the breakdown panel"
-- spec.parent      one of OUR frames, or nil for UIParent (Patch 03 section 6.2).
--                  Never a Blizzard frame: README rule 6
--
-- Its opacity is every window's, and no spec's (Phase 31 decision D9).
--
-- Returns { name, frame, background, lines, borderStyle, baseStrata }. name is the frame's, or the
-- ownerKey where it has none.
function PanelChrome.Build(spec)
    local panel, frameTemplate = createPanelFrame(spec.frameName, spec.parent or _G.UIParent)
    panel:SetWidth(spec.width)
    panel:SetHeight(spec.height)

    -- The strata to put back after the preview raises this panel (Phase 13
    -- section 3.3). A spec that names one gives us the literal; a spec that does
    -- not leaves the panel on whatever it inherits from UIParent, and UIParent is
    -- created in C++ so the export cannot tell us what that is. So it is read
    -- ONCE, here, from our own brand-new frame, before anything of ours has
    -- written it -- not read back later to recover a value we already had.
    --
    -- The read goes through ClientRead because GetFrameStrata is secret-capable
    -- in the docs, and Phase 12's review recorded that a hidden value marks the
    -- strata hidden. Withheld means "could not tell", so no literal is recorded
    -- and Restore falls back (rule 10).
    local baseStrata = spec.strata
    if baseStrata then
        panel:SetFrameStrata(baseStrata)
    else
        local kind, current = ns.ClientRead.Call(panel.GetFrameStrata, "string", panel)
        if kind == ns.ClientRead.PLAIN then
            baseStrata = current
        end
    end
    -- Never a mouse target: with no mouse and no buttons, the Gamepad UI's
    -- navigation has nothing to find in the panel.
    panel:EnableMouse(false)

    local background = panel:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints(panel)
    ns.Look.Fill(background, "Interior")
    panel.background = background

    local borderStyle, showPlainBorder = applyBorder(panel, spec.ownerKey, spec.ownerLabel)
    if frameTemplate then
        borderStyle = borderStyle .. " via " .. frameTemplate
    end

    -- Opacity applies to the background texture alone. Setting it on the frame
    -- faded the rows, icons and border with it, so a readable panel and a subtle one
    -- were the same slider and could not both be had.
    panel:SetAlpha(1)
    background:SetAlpha(opacity)
    panel:Hide()

    local chrome = {
        name = spec.frameName or spec.ownerKey,
        frame = panel,
        background = background,
        lines = buildLines(panel),
        showPlainBorder = showPlainBorder,
        borderStyle = borderStyle,
        baseStrata = baseStrata,
    }
    windows[#windows + 1] = chrome
    wearLook(chrome)
    return chrome
end

-- The look, for every window built and to be built. Both borders exist since Build, so no frame is made here.
function PanelChrome.UseLook(look)
    ns.Look.Use(look)
    for index = 1, #windows do
        wearLook(windows[index])
    end
end

-- The opacity of every window's background, built and to be built. Frames, borders and text stay solid.
function PanelChrome.SetOpacity(fraction)
    opacity = fraction
    for index = 1, #windows do
        windows[index].background:SetAlpha(fraction)
    end
end

-- Fits every border to the screen as it is now. When the screen's height does not read, each keeps the scale it has.
function PanelChrome.FitToScreen()
    local scale = readPixelScale()
    if not scale then
        noteUneven("this client does not say how high the screen is")
        return
    end
    pixelScale = scale
    for index = 1, #windows do
        fitToPixel(windows[index].lines)
    end
end

-- What /pa dps and /pa skills call a window's border.
function PanelChrome.BorderStyle(chrome)
    if not chrome then
        return "none"
    end
    return ns.Look.Current() == ns.LOOK.BAG and "bag lines" or tostring(chrome.borderStyle)
end

-- For /pa options status and the harness.
function PanelChrome.Inspect()
    return { windows = windows, look = ns.Look.Current(), opacity = opacity, pixelScale = pixelScale }
end

-- Raising a panel over Blizzard's Options window, and putting it back (Phase 13
-- section 3). Both write a fixed strata name and neither reads one: Phase 12's
-- patch review recorded that SetFrameStrata accepts hidden values only when
-- called untainted, and that a hidden value marks the strata hidden.
--
-- Returns false rather than raising, so one refused panel does not take the
-- others down with it.
function PanelChrome.Raise(frame)
    if not frame or type(frame.SetFrameStrata) ~= "function" then
        return false
    end
    return (pcall(frame.SetFrameStrata, frame, ns.PREVIEW_STRATA))
end

function PanelChrome.Restore(frame, baseStrata)
    if not frame or type(frame.SetFrameStrata) ~= "function" then
        return false
    end
    if type(baseStrata) ~= "string" or baseStrata == "" then
        -- Build could not read one. Leaving the panel raised would be worse than
        -- a guess, and MEDIUM is the client's own default for a frame with no
        -- strata of its own.
        baseStrata = "MEDIUM"
    end
    return (pcall(frame.SetFrameStrata, frame, baseStrata))
end

-- Scales a panel and anchors it (Phase 12 section 4). A frame's anchor offsets are
-- measured in its own scaled units, so the offsets are divided by the scale: they
-- stay screen pixels, and the anchored corner stays put while the panel grows.
--
-- placement.scale     1 is the panel's natural size
-- placement.offsetX   pixels from the anchor point, at any scale
-- placement.offsetY   likewise
function PanelChrome.Place(panel, anchorFrame, panelPoint, anchorPoint, placement)
    local scale = placement.scale
    if type(scale) ~= "number" or scale <= 0 then
        scale = 1
    end
    panel:SetScale(scale)
    panel:ClearAllPoints()
    panel:SetPoint(panelPoint, anchorFrame, anchorPoint,
        placement.offsetX / scale, placement.offsetY / scale)
end

-- One pixel of the screen, in the units that places are kept in, which are UIParent's (Patch 09 section 6.3; premises
-- SCREEN-PIXEL-UNIT and PIXEL-BY-LAYOUT-SCALE).
-- post: 1 when the screen's height or the interface's scale does not read, or is none, counted for the caller
function PanelChrome.ScreenPixel(counters)
    local unit, screen = readPixelScale(), _G.UIParent
    local kind, scale = ns.ClientRead.Call(screen.GetEffectiveScale, "number", screen)
    if unit and kind == ns.ClientRead.PLAIN and scale > 0 and scale < math.huge then
        return unit / scale
    end
    ns.Diagnostics.Bump(counters, "pixelUnread")
    return 1
end

-- What opens beside a box (Patch 09 section 7.3) ------------------------------------------------

-- The side of a box on which something has room.
-- pre:  the box shows, under UIParent and at this size; width is that of what opens, in UIParent's units
-- post: near, when that much and WINDOW_GAP fit between the box and the screen's edge there; else the other side, when
--       they fit there; else near. A box of another size gives its sides in units of its own (premise SCALED-FRAME-SIDES).
--       Near too when a side or the screen does not read, or is nothing, counted for the caller
function PanelChrome.SideWithRoom(box, size, width, near, counters)
    local ClientRead, screen = ns.ClientRead, _G.UIParent
    local leftKind, left = ClientRead.Call(box.GetLeft, "number", box)
    local rightKind, right = ClientRead.Call(box.GetRight, "number", box)
    local screenKind, screenWidth = ClientRead.Call(screen.GetWidth, "number", screen)
    if leftKind ~= ClientRead.PLAIN or rightKind ~= ClientRead.PLAIN or screenKind ~= ClientRead.PLAIN then
        ns.Diagnostics.Bump(counters, "measureUnread")
        return near
    end
    local far = near == SIDE.LEFT and SIDE.RIGHT or SIDE.LEFT
    local room = { [SIDE.LEFT] = left * size, [SIDE.RIGHT] = screenWidth - right * size }
    local needed = width + ns.WINDOW_GAP
    return (room[near] >= needed or room[far] < needed) and near or far
end

-- Stands a frame beside a box, WINDOW_GAP from it: top to top, or when upwards bottom to bottom, so that it grows away
-- from what is under the box.
function PanelChrome.PlaceBeside(frame, box, side, upwards)
    local edge = upwards and "BOTTOM" or "TOP"
    frame:ClearAllPoints()
    if side == SIDE.LEFT then
        frame:SetPoint(edge .. "RIGHT", box, edge .. "LEFT", -ns.WINDOW_GAP, 0)
    else
        frame:SetPoint(edge .. "LEFT", box, edge .. "RIGHT", ns.WINDOW_GAP, 0)
    end
end
