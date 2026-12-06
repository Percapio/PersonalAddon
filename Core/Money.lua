-- Core/Money.lua
-- Money as text, for the toasts and the item lines (Architecture/20261205-Phase23.md
-- section 7.5). Moved out of Features/Toasts.lua when a second caller arrived.
--
-- The client's own coin string, with coin icons, when it answers plainly; "Ng Ns Nc"
-- otherwise. The read goes through ClientRead (README rule 10), where Toasts used its
-- own issecretvalue test.

local ADDON_NAME, ns = ...

local Money = {}
ns.Money = Money

local floor, concat, type = math.floor, table.concat, type

-- The plain-text form, for a client with no coin string or one that will not answer.
local function plainText(amount)
    local gold = floor(amount / 10000)
    local silver = floor((amount % 10000) / 100)
    local copper = amount % 100
    local parts = {}
    if gold > 0 then parts[#parts + 1] = gold .. "g" end
    if silver > 0 then parts[#parts + 1] = silver .. "s" end
    if copper > 0 or #parts == 0 then parts[#parts + 1] = copper .. "c" end
    return concat(parts, " ")
end
Money.PlainText = plainText

-- pre:  amount is a whole number of copper, 0 or more
-- post: the client's coin string when it answers a plain string; plainText otherwise
function Money.CoinText(amount)
    local currency = _G.C_CurrencyInfo
    local api = type(currency) == "table" and currency.GetCoinTextureString or nil
    local kind, text = ns.ClientRead.Call(api, "string", amount)
    if kind == ns.ClientRead.PLAIN then
        return text
    end
    return plainText(amount)
end
