-- Core/RecipeColours.lua
-- The skills at which a recipe turns yellow, green and grey (Architecture/20261206-Patch05.md
-- sections 2 and 3).
--
-- The client gives addons a recipe's colour now and its grey point, and neither of the other
-- two. Its own data table holds the yellow and grey points, and Core/RecipeColourData.lua is
-- that table's copy. Green is halfway between them, rounded down (D3).
--
-- A COPY CAN GO STALE. So a recipe's points count only while their grey point is the client's
-- (D4), and the recipe index compares the colours they give with the client's (D5): the patch
-- check cannot see the client's data.

local ADDON_NAME, ns = ...

local RecipeColours = {}
ns.RecipeColours = RecipeColours

local tonumber, gmatch, floor = tonumber, string.gmatch, math.floor

local KNOWN, UNKNOWN = "Known", "Unknown"
local REASON = {
    NO_GREY_POINT = "NoGreyPoint", NOT_IN_TABLE = "NotInTable", GREY_POINT_DIFFERS = "GreyPointDiffers",
}
local COLOUR = { ORANGE = "Orange", YELLOW = "Yellow", GREEN = "Green", GREY = "Grey" }
RecipeColours.KNOWN = KNOWN
RecipeColours.UNKNOWN = UNKNOWN
RecipeColours.REASON = REASON
RecipeColours.COLOUR = COLOUR

-- Each recipe's row of the data, made on the first lookup of a UI load.
local rowByRecipe = nil

local function rowOf(recipeId)
    if not rowByRecipe then
        rowByRecipe = {}
        local rows = ns.RECIPE_COLOUR_DATA.rows
        for index = 1, #rows do
            for id in gmatch(rows[index][3], "%d+") do
                rowByRecipe[tonumber(id)] = rows[index]
            end
        end
    end
    return rowByRecipe[recipeId]
end

-- pre:  greyPoint is the client's own for the recipe, or nil when it gives none
-- post: Known, the yellow point and the green point; or Unknown and the reason
function RecipeColours.Points(recipeId, greyPoint)
    if greyPoint == nil then
        return UNKNOWN, REASON.NO_GREY_POINT
    end
    local row = rowOf(recipeId)
    if not row then
        return UNKNOWN, REASON.NOT_IN_TABLE
    end
    local yellow, grey = row[1], row[2]
    if grey ~= greyPoint then
        return UNKNOWN, REASON.GREY_POINT_DIFFERS
    end
    return KNOWN, yellow, floor((yellow + grey) / 2)
end

-- post: the colour, at a skill, of a recipe that changes colour at those three
function RecipeColours.ColourAt(yellow, green, grey, skillLevel)
    if skillLevel >= grey then
        return COLOUR.GREY
    end
    if skillLevel >= green then
        return COLOUR.GREEN
    end
    if skillLevel >= yellow then
        return COLOUR.YELLOW
    end
    return COLOUR.ORANGE
end
