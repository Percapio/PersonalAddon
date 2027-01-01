-- Core/UnitIdentity.lua
-- Who a unit is, in two readers: the NPC id behind it, and a character's full name.
--
-- FullNameFor, at the end, is the name as the game's own lines write it (Architecture/
-- 20261225-Phase28.md section 7.2). The rest of this header is the other reader's.
--
-- The NPC id behind a unit, from its GUID (Architecture/20261021-Phase20.md section 9; read
-- by position since Architecture/20261223-Patch06.md section 4).
--
-- One copy of a parse that existed twice -- the NPC tooltip's and the quest marker's --
-- and that the nameplate's role label would have made three; rare alerts read it too, and the
-- fight watch since Phase 32. Each caller keeps its own counters and maps the reading onto its own outcomes; this file
-- counts nothing and keeps nothing. One thing besides the answer: the first creature GUID
-- in a UI load that does not parse is said once, in chat and as a diagnostics note, so a
-- change to the GUID's layout shows (Patch 06 D6). The once-key is Log's.
--
-- UnitGUID carries SecretWhenUnitIdentityRestricted, so the GUID is classified
-- through ClientRead before any string operation touches it: a match on a withheld
-- value raises in our code (README rule 10), and the secret-read lint exists for this
-- line.
--
-- A server hotfix scrambles a creature GUID's other fields: the third and fifth differ
-- between two NPCs of one kind (Patch 06 section 2.2). So only the type and the sixth
-- field are read, the layout is held to its seven fields, and the content of the other
-- five is never looked at.

local ADDON_NAME, ns = ...

local UnitIdentity = {}
ns.UnitIdentity = UnitIdentity

local ClientRead = ns.ClientRead
local tonumber, format = tonumber, string.format

local READING = {
    RESOLVED = "Resolved",
    NOT_AN_NPC = "NotAnNpc",
    WITHHELD = "Withheld",
    ABSENT = "Absent",
    UNPARSED = "Unparsed",
}
UnitIdentity.READING = READING

-- Creature-0-<server>-<instance>-<zone>-<npcId>-<spawn>: the type, then six fields, any of
-- them possibly empty. The sixth must be decimal digits, and is captured without its
-- leading zeros. One anchored match, so no table is built (Patch 06 D3).
local SEVEN_FIELDS = "^%a+%-[^%-]*%-[^%-]*%-[^%-]*%-[^%-]*%-0*(%d+)%-[^%-]*$"

-- The largest id taken, and its digits. Past it an id prints wrong through %d, and past
-- 2^53 two ids would share a table key; /pa craft bounds an item id the same way. Ten
-- digits at most keep the conversion exact (Patch 06 D3, audit finding 3).
local NPC_ID_MAX = 2147483647
local NPC_ID_DIGITS = 10

local UNPARSED_TEXT = "a creature's GUID did not parse (%s): quest tooltips, quest markers, role labels "
    .. "and rare alerts skip such NPCs, and runner markers learn nothing from them; /pa diag counts them"

-- Says, once per UI load, that a creature's GUID did not parse. The chat line carries the
-- GUID neutralized; the note is given it as it came, because NoteFault neutralizes its
-- message itself and a second pass would double every pipe again (Patch 06 section 4.2,
-- audit finding 1). Log, EscapeGuard and Diagnostics are looked up here, not at load:
-- EscapeGuard and Diagnostics load after this file (PersonalAddon.toc).
local function sayUnparsedOnce(guid)
    local shown = format(UNPARSED_TEXT, ns.EscapeGuard.Neutralize(guid))
    if ns.Log.Once("identity:unparsed", shown) then
        ns.Diagnostics.NoteFault("unitIdentity", format(UNPARSED_TEXT, guid))
    end
end

-- The first field says what the unit is: a player's GUID carries no NPC id, and a pet's
-- belongs to its owner.
--
-- Returns the reading, then: the NPC id for Resolved; for NotAnNpc, whether the unit is a
-- player. Withheld covers a hidden GUID and a call that failed or is missing; Absent, a
-- unit with no GUID. Unparsed is a Creature or Vehicle GUID without seven fields, or whose
-- sixth is not an id from 1 to NPC_ID_MAX in decimal digits: tonumber alone would take
-- "1e3", "0x10" and leading spaces, so the characters are tested first.
function UnitIdentity.NpcIdFor(unitToken)
    local kind, guid = ClientRead.Call(_G.UnitGUID, "string", unitToken)
    if kind == ClientRead.ABSENT then
        return READING.ABSENT
    end
    if kind ~= ClientRead.PLAIN then
        return READING.WITHHELD
    end
    local guidType = guid:match("^(%a+)")
    if guidType ~= "Creature" and guidType ~= "Vehicle" then
        return READING.NOT_AN_NPC, guidType == "Player"
    end
    local digits = guid:match(SEVEN_FIELDS)
    local npcId = digits and #digits <= NPC_ID_DIGITS and tonumber(digits)
    if not npcId or npcId < 1 or npcId > NPC_ID_MAX then
        sayUnparsedOnce(guid)
        return READING.UNPARSED
    end
    return READING.RESOLVED, npcId
end

-- A character's first name and surname, joined by a space, as the game's own lines write them:
-- on this client UnitName returns the surname where others return the realm (premise
-- UNIT-NAME-SURNAME), and two characters can share the first (Phase 26 D18). Moved out of
-- Features/RecipeIndex.lua, whose reader it was, when quest sharing became the second caller.
--
-- Returns a ClientRead reading: Withheld and the reason when either name is withheld, since half
-- a name could be somebody else's; Absent for a unit with no first name, or an empty one, or
-- still UNKNOWNOBJECT, the client's word for a unit it has no data for (premise
-- UNIT-NAME-PLACEHOLDER), which is tested before anything is joined to it; otherwise Plain and
-- the name, without a surname when that is absent or "".
function UnitIdentity.FullNameFor(unitToken)
    local firstKind, first = ClientRead.Call(_G.UnitName, "string", unitToken)
    if firstKind == ClientRead.WITHHELD then
        return firstKind, first
    end
    local surnameKind, surname = ClientRead.CallNth(_G.UnitName, 2, "string", unitToken)
    if surnameKind == ClientRead.WITHHELD then
        return surnameKind, surname
    end
    if firstKind ~= ClientRead.PLAIN or first == "" then
        return ClientRead.ABSENT
    end
    local placeholderKind, placeholder = ClientRead.Classify(_G.UNKNOWNOBJECT, "string")
    if placeholderKind == ClientRead.PLAIN and first == placeholder then
        return ClientRead.ABSENT
    end
    if surnameKind == ClientRead.PLAIN and surname ~= "" then
        return ClientRead.PLAIN, first .. " " .. surname
    end
    return ClientRead.PLAIN, first
end
