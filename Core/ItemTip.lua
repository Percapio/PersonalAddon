-- Core/ItemTip.lua
-- An item's tooltip in a window of ours, drawn from the client's own lines (Architecture/20270101-Phase33.md section
-- 11.1). For the trinket box.
--
-- NEVER GameTooltip (README rule 2). C_TooltipInfo answers the lines that the game's own tooltip is drawn from and names
-- no frame, so reading them touches none of Blizzard's. What other addons add to the game's tooltip is not among them,
-- and nor is the sell price, which the game's tooltip draws by itself.
--
-- THE TEXTS ARE THE CLIENT'S, and are drawn as it gave them: they carry grammar codes, such as |4Sec:Sec;, that a font
-- string resolves and a text made safe by Core/EscapeGuard.lua would not (section 3.4).
--
-- ALL OF IT OR NONE. A text that is withheld makes the whole tooltip unread: one with a hole in it would say that the
-- item lacks what the hole hides (README rule 10).

local ADDON_NAME, ns = ...

local ItemTip = {}
ns.ItemTip = ItemTip

local type, ipairs = type, ipairs
local ceil, max, min = math.ceil, math.max, math.min

local ClientRead = ns.ClientRead
local PLAIN, ABSENT, WITHHELD = ClientRead.PLAIN, ClientRead.ABSENT, ClientRead.WITHHELD

local SIDE = { LEFT = "Left", RIGHT = "Right" }
ItemTip.SIDE = SIDE

local FONT = "GameFontHighlightSmall"
local PADDING, LINE_GAP, TEXT_GAP = 8, 2, 12
local INNER_WIDTH = ns.TIP_WIDTH - PADDING * 2
-- For a text that the client does not measure: its font's height, and a letter's width as a share of it.
local TEXT_SIZE, GLYPH_RATIO = 10, 0.55
local WHITE = { 1, 1, 1 }

-- No item has this many lines; it only bounds the walk.
local LINES_READ = 100

local tip = nil

-- Reading (section 11.1) ---------------------------------------------------------------------------------------------

local function apiFunction(name)
    local api = _G.C_TooltipInfo
    return type(api) == "table" and api[name] or nil
end

-- A line's colour (premise COLOUR-OBJECT-FIELDS); white when it does not read.
local function readColour(line, field)
    local _, colour = ClientRead.Field(line, field, "table")
    local redKind, red = ClientRead.Field(colour, "r", "number")
    local greenKind, green = ClientRead.Field(colour, "g", "number")
    local blueKind, blue = ClientRead.Field(colour, "b", "number")
    if redKind ~= PLAIN or greenKind ~= PLAIN or blueKind ~= PLAIN then
        return WHITE
    end
    return { red, green, blue }
end

-- The client's lines for an item.
-- pre:  source is { slot } for a worn one, or { bag, place } for one in the bags
-- post: a list of { left, leftColour, right?, rightColour? }, in the client's order, without those whose left text is
--       missing or nothing but spaces. Nil and why when the client answers nothing, a text is withheld, or no line is left
function ItemTip.Read(source)
    local kind, data
    if source.slot then
        kind, data = ClientRead.Call(apiFunction("GetInventoryItem"), "table", "player", source.slot)
    else
        kind, data = ClientRead.Call(apiFunction("GetBagItem"), "table", source.bag, source.place)
    end
    if kind ~= PLAIN then
        return nil, kind == ABSENT and "nothing" or data
    end
    local linesKind, given = ClientRead.Field(data, "lines", "table")
    if linesKind ~= PLAIN then
        return nil, given or "no lines"
    end
    local lines = {}
    for index = 1, LINES_READ do
        local lineKind, line = ClientRead.Field(given, index, "table")
        if lineKind == ABSENT then
            break
        end
        local leftKind, left = ClientRead.Field(line, "leftText", "string")
        local rightKind, right = ClientRead.Field(line, "rightText", "string")
        if lineKind == WITHHELD or leftKind == WITHHELD or rightKind == WITHHELD then
            return nil, "a line is withheld"
        end
        if leftKind == PLAIN and left:find("%S") then
            local hasRight = rightKind == PLAIN and right:find("%S") ~= nil
            lines[#lines + 1] = {
                left = left,
                leftColour = readColour(line, "leftColor"),
                right = hasRight and right or nil,
                rightColour = hasRight and readColour(line, "rightColor") or nil,
            }
        end
    end
    if #lines == 0 then
        return nil, "no line to show"
    end
    return lines
end

-- The window (section 11.1) ------------------------------------------------------------------------------------------

local function newText(frame, justify)
    local text = frame:CreateFontString(nil, "OVERLAY", FONT)
    text:SetJustifyH(justify)
    text:SetJustifyV("TOP")
    return text
end

-- Makes the window with every line it will need, once: none is made while the mouse is over an item.
function ItemTip.Build()
    if tip then
        return
    end
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonItemTip",
        width = ns.TIP_WIDTH,
        height = PADDING * 2,
        strata = "TOOLTIP",
        ownerKey = "itemtip",
        ownerLabel = "the item tooltip",
    })
    chrome.frame:SetClampedToScreen(true)
    tip = { chrome = chrome, frame = chrome.frame, lines = {} }
    for index = 1, ns.TIP_LINES do
        local left, right = newText(tip.frame, "LEFT"), newText(tip.frame, "RIGHT")
        left:SetWordWrap(true)
        right:SetWordWrap(false)
        tip.lines[index] = { left = left, right = right }
    end
end

-- How wide a text is, and how high, or an estimate when the client does not say. A zero for a text is no measure either:
-- lines laid out on it would overlap. The quest list measures so too (Features/QuestList.lua).
local function widthOf(text, words, counters)
    local kind, width = ClientRead.Call(text.GetStringWidth, "number", text)
    if kind == PLAIN and width > 0 then
        return width
    end
    ns.Diagnostics.Bump(counters, "measureUnread")
    return min(ceil(#words * TEXT_SIZE * GLYPH_RATIO), INNER_WIDTH / 2)
end

local function heightOf(text, words, width, counters)
    local kind, height = ClientRead.Call(text.GetStringHeight, "number", text)
    if kind == PLAIN and height > 0 then
        return height
    end
    ns.Diagnostics.Bump(counters, "measureUnread")
    return max(1, ceil(#words * TEXT_SIZE * GLYPH_RATIO / width)) * (TEXT_SIZE + 2)
end

-- Draws one line at this depth, and returns its height. A right text stands at the right end, and the left one wraps in
-- what that leaves, so the two never meet.
local function layLine(drawn, line, top, counters)
    local width = INNER_WIDTH
    drawn.right:ClearAllPoints()
    if line.right then
        drawn.right:SetPoint("TOPRIGHT", tip.frame, "TOPRIGHT", -PADDING, -top)
        drawn.right:SetText(line.right)
        drawn.right:SetTextColor(line.rightColour[1], line.rightColour[2], line.rightColour[3])
        drawn.right:Show()
        width = max(1, width - widthOf(drawn.right, line.right, counters) - TEXT_GAP)
    else
        drawn.right:Hide()
    end
    drawn.left:ClearAllPoints()
    drawn.left:SetPoint("TOPLEFT", tip.frame, "TOPLEFT", PADDING, -top)
    drawn.left:SetWidth(width)
    drawn.left:SetText(line.left)
    drawn.left:SetTextColor(line.leftColour[1], line.leftColour[2], line.leftColour[3])
    drawn.left:Show()
    return heightOf(drawn.left, line.left, width, counters)
end

-- Draws an item's lines beside a frame.
-- pre:  Build has run; lines is ItemTip.Read's. counters is the caller's own, as with every read for somebody else
-- post: a window as tall as its lines, of which TIP_LINES at most are drawn, WINDOW_GAP from the frame on that side and
--       top to top, clamped to the screen
function ItemTip.Show(lines, beside, side, counters)
    local top, count = PADDING, min(#lines, ns.TIP_LINES)
    for index, drawn in ipairs(tip.lines) do
        if index <= count then
            top = top + layLine(drawn, lines[index], top, counters) + LINE_GAP
        else
            drawn.left:Hide()
            drawn.right:Hide()
        end
    end
    local frame = tip.frame
    -- The gap is between lines: the last has none after it.
    frame:SetHeight(top - LINE_GAP + PADDING)
    frame:ClearAllPoints()
    if side == SIDE.LEFT then
        frame:SetPoint("TOPRIGHT", beside, "TOPLEFT", -ns.WINDOW_GAP, 0)
    else
        frame:SetPoint("TOPLEFT", beside, "TOPRIGHT", ns.WINDOW_GAP, 0)
    end
    frame:Show()
end

function ItemTip.Hide()
    if tip then
        tip.frame:Hide()
    end
end

function ItemTip.Inspect()
    return tip
end
