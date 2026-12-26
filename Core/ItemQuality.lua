-- Core/ItemQuality.lua
-- An item quality's colour, for the toasts and the trinket list (Architecture/20261225-Phase29.md
-- section 6.8). Moved out of Features/Toasts.lua when the list became its second caller.
--
-- The colour is the client's own for that quality, read through ClientRead (README rule 10).

local ADDON_NAME, ns = ...

local ItemQuality = {}
ns.ItemQuality = ItemQuality

local type = type

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN

-- post: C_Item.GetItemQualityColor's red, green and blue when all three read plain; white for a
--       quality that is absent, and for any that does not read
function ItemQuality.Colour(quality)
    if ClientRead.Classify(quality, "number") == PLAIN then
        local itemApi = _G.C_Item
        local kind, red, green, blue = ClientRead.CallMany(
            type(itemApi) == "table" and itemApi.GetItemQualityColor or nil, 3, "number", quality)
        if kind == PLAIN then
            return red, green, blue
        end
    end
    return 1, 1, 1
end
