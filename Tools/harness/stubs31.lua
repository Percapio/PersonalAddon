-- Phase 31 additions to the offline stand-ins (Architecture/20261230-Phase31.md section 15.1). Loaded after stubs30.lua
-- for every session. It extends the stubs before it and replaces none of their behaviour.
--
--   HARNESS.screen                   GetPhysicalScreenSize(): { width, height } in pixels. A height can be any number
--   HARNESS.screenSecret             it answers the secret instead
--   HARNESS.resizeScreen(width, height)   changes the screen and delivers DISPLAY_SIZE_CHANGED inside the call
--   HARNESS.withoutBorderCalls       a client whose frames have no SetIgnoreParentScale and no SetUsingParentLevel.
--                                    stubs8.lua answers an unknown method with a function that does nothing, so to be
--                                    absent the two must answer nil
--   HARNESS.borderScaleRaises        SetScale raises on a frame that ignores its parents' scale
--
--   HARNESS.windows()                every window PanelChrome has built, by its name
--   HARNESS.borderOf(window)         its lines, by side: { colour, depth, thickness, sublevel, layer }, outermost first
--
-- Frames record ignoresScale, sharesLevel and borderColour ({ r, g, b, a }); textures, the layer and the sublevel they
-- were made with.

HARNESS.screen = { 3440, 1440 }
HARNESS.screenSecret = false
HARNESS.withoutBorderCalls = false
HARNESS.borderScaleRaises = false

function GetPhysicalScreenSize()
    if HARNESS.screenSecret then
        return HARNESS.SECRET, HARNESS.SECRET
    end
    return HARNESS.screen[1], HARNESS.screen[2]
end

function HARNESS.resizeScreen(width, height)
    HARNESS.screen = { width, height }
    HARNESS.fire("DISPLAY_SIZE_CHANGED")
end

local BORDER_CALLS = {
    SetIgnoreParentScale = function(self, ignore) self.ignoresScale = ignore end,
    SetUsingParentLevel = function(self, share) self.sharesLevel = share end,
}

local priorCreateFrame = CreateFrame
function CreateFrame(...)
    local frame = priorCreateFrame(...)
    local meta = getmetatable(frame)
    local priorIndex = meta.__index
    meta.__index = function(self, key)
        if BORDER_CALLS[key] then
            return not HARNESS.withoutBorderCalls and BORDER_CALLS[key] or nil
        end
        return priorIndex(self, key)
    end
    local priorSetScale = frame.SetScale
    rawset(frame, "SetScale", function(self, scale)
        if HARNESS.borderScaleRaises and self.ignoresScale then
            error("SetScale raised")
        end
        priorSetScale(self, scale)
    end)
    rawset(frame, "SetBackdropBorderColor", function(self, ...) self.borderColour = { ... } end)
    local priorCreateTexture = frame.CreateTexture
    rawset(frame, "CreateTexture", function(self, name, layer, template, sublevel)
        local region = priorCreateTexture(self, name, layer, template, sublevel)
        rawset(region, "layer", layer)
        rawset(region, "sublevel", sublevel)
        return region
    end)
    return frame
end

function HARNESS.windows()
    local byName = {}
    for _, window in ipairs(HARNESS_NS.PanelChrome.Inspect().windows) do
        byName[window.name] = window
    end
    return byName
end

-- The way in from each corner, across and up.
local INWARD = { TOPLEFT = { 1, -1 }, TOPRIGHT = { -1, -1 }, BOTTOMRIGHT = { -1, 1 }, BOTTOMLEFT = { 1, 1 } }
local SIDES = {
    TOPLEFT_TOPRIGHT = "top", BOTTOMRIGHT_TOPRIGHT = "right", BOTTOMLEFT_BOTTOMRIGHT = "bottom", BOTTOMLEFT_TOPLEFT = "left",
}

local function hexOf(colour)
    return string.format("%02X%02X%02X", math.floor(colour[1] * 255 + 0.5), math.floor(colour[2] * 255 + 0.5),
        math.floor(colour[3] * 255 + 0.5))
end

-- How far in from its corner of the frame a point is, or nil when it is not the same way across and up.
local function depthOf(frame, point)
    local inward = INWARD[point[1]]
    if not inward or point[2] ~= frame or point[3] ~= point[1] or point[4] * inward[1] ~= point[5] * inward[2] then
        return nil
    end
    return point[4] * inward[1]
end

function HARNESS.borderOf(window)
    local border = { top = {}, right = {}, bottom = {}, left = {} }
    for _, region in ipairs(window.lines.regions) do
        local first, second = region.points[1], region.points[2]
        local names = { first[1], second[1] }
        table.sort(names)
        local side = SIDES[table.concat(names, "_")]
        local depth = depthOf(window.lines, first)
        if side and depth and depth == depthOf(window.lines, second) and #region.points == 2 then
            table.insert(border[side], {
                colour = hexOf(region.colorTexture), depth = depth, layer = region.layer, sublevel = region.sublevel,
                thickness = (side == "top" or side == "bottom") and region.height or region.width,
            })
        end
    end
    for _, lines in pairs(border) do
        table.sort(lines, function(left, right) return left.depth < right.depth end)
    end
    return border
end
