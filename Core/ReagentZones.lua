-- Core/ReagentZones.lua
-- Where each gathered reagent is found, by its English item name: Phase 23 appendix F,
-- the user's table, verbatim (Architecture/20261206-Phase25.md section 6.1).
--
-- It is a source the user chose, not a fact about Forever (Architecture/PROJECT.md, S6). Do
-- not "correct" it to Classic data; a zone the game contradicts goes to the user.
--
-- The first of three sources: the fish table and QuestieDB's drops answer for what it does not name
-- (Core/ReagentSources.lua).

local ADDON_NAME, ns = ...

ns.REAGENT_ZONES = {
    -- =====================
    -- HERBALISM REAGENTS
    -- =====================
    ["Peacebloom"]          = "Elwynn, Dun Morogh, Teldrassil, Durotar, Mulgore, Tirisfal, Westfall, Loch Modan, Darkshore, Silverpine, Barrens",
    ["Silverleaf"]          = "Elwynn, Dun Morogh, Teldrassil, Durotar, Mulgore, Tirisfal, Westfall, Loch Modan, Darkshore, Silverpine, Barrens",
    ["Earthroot"]           = "Elwynn, Dun Morogh, Teldrassil, Durotar, Mulgore, Tirisfal, Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge",
    ["Mageroyal"]           = "Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge, Stonetalon, Ashenvale, Duskwood, Hillsbrad, Wetlands",
    ["Briarthorn"]          = "Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge, Stonetalon, Ashenvale, Duskwood, Hillsbrad, Wetlands",
    ["Swiftthistle"]        = "Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge, Ashenvale, Duskwood, Hillsbrad, Wetlands (from Mageroyal/Briarthorn)",
    ["Stranglekelp"]        = "Westfall, Darkshore, Silverpine, Barrens, Wetlands, Hillsbrad, Ashenvale, Stranglethorn, Desolace, Dustwallow, Feralas, Tanaris, Azshara, Swamp of Sorrows, Hinterlands (Coastal/Water)",
    ["Bruiseweed"]          = "Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge, Stonetalon, Ashenvale, Duskwood, Hillsbrad, Wetlands, Thousand Needles, Desolace, Alterac, Arathi",
    ["Wild Steelbloom"]     = "Stonetalon, Ashenvale, Duskwood, Hillsbrad, Wetlands, Thousand Needles, Alterac, Arathi, Desolace, Stranglethorn, Badlands",
    ["Grave Moss"]          = "Duskwood, Wetlands, Alterac, Arathi, Desolace, Barrens (Razorfen), Scarlet Monastery (Graveyards)",
    ["Kingsblood"]          = "Ashenvale, Duskwood, Hillsbrad, Wetlands, Thousand Needles, Alterac, Arathi, Desolace, Stranglethorn, Dustwallow, Swamp of Sorrows, Badlands, Feralas",
    ["Liferoot"]            = "Wetlands, Hillsbrad, Ashenvale, Alterac, Arathi, Desolace, Stranglethorn, Dustwallow, Feralas, Hinterlands, Western Plaguelands (Near Water)",
    ["Fadeleaf"]            = "Stranglethorn, Swamp of Sorrows, Arathi, Dustwallow, Badlands, Hinterlands, Feralas, Western Plaguelands",
    ["Goldthorn"]           = "Arathi, Alterac, Stranglethorn, Dustwallow, Badlands, Swamp of Sorrows, Feralas, Hinterlands, Blasted Lands, Azshara",
    ["Khadgar's Whisker"]   = "Arathi, Alterac, Stranglethorn, Dustwallow, Badlands, Swamp of Sorrows, Feralas, Hinterlands, Western Plaguelands, Azshara",
    ["Wintersbite"]         = "Alterac Mountains",
    ["Firebloom"]           = "Badlands, Searing Gorge, Blasted Lands, Tanaris",
    ["Purple Lotus"]        = "Stranglethorn, Feralas, Tanaris, Azshara, Hinterlands, Ashenvale, Badlands, Eastern Plaguelands",
    ["Wildvine"]            = "Stranglethorn, Feralas, Tanaris, Azshara, Hinterlands (from Purple Lotus)",
    ["Arthas' Tears"]       = "Western Plaguelands, Eastern Plaguelands, Felwood, Razorfen Downs",
    ["Sungrass"]            = "Feralas, Hinterlands, Azshara, Felwood, Un'Goro, Burning Steppes, Blasted Lands, Western Plaguelands, Eastern Plaguelands, Silithus",
    ["Blindweed"]           = "Swamp of Sorrows, Un'Goro Crater, Maraudon",
    ["Ghost Mushroom"]      = "The Hinterlands (Skulk Rock), Maraudon, Dire Maul",
    ["Gromsblood"]          = "Felwood, Blasted Lands, Desolace, Ashenvale, Dire Maul",
    ["Golden Sansam"]       = "Feralas, Hinterlands, Azshara, Felwood, Un'Goro, Burning Steppes, Western Plaguelands, Eastern Plaguelands, Silithus",
    ["Dreamfoil"]           = "Un'Goro Crater, Azshara, Felwood, Burning Steppes, Western Plaguelands, Eastern Plaguelands, Silithus, Dire Maul",
    ["Mountain Silversage"] = "Winterspring, Un'Goro Crater, Azshara, Felwood, Burning Steppes, Western Plaguelands, Eastern Plaguelands, Silithus",
    ["Plaguebloom"]         = "Western Plaguelands, Eastern Plaguelands, Felwood",
    ["Icecap"]              = "Winterspring",
    ["Black Lotus"]         = "Eastern Plaguelands, Burning Steppes, Silithus, Winterspring",
    -- WoW: Forever Custom Herbalism
    ["Frilled Lichen"]      = "Skill 15-125 Herb Zones: Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge, Stonetalon, Ashenvale, Duskwood, Hillsbrad, Wetlands",
    ["Rosecap"]             = "Skill 150-210 Herb Zones: Arathi, Alterac, Stranglethorn, Dustwallow, Badlands, Swamp of Sorrows, Feralas, Hinterlands",
    ["Stranglevine"]        = "Skill 230-300 Herb Zones: Felwood, Un'Goro, Azshara, Burning Steppes, WPL, EPL, Winterspring, Mount Hyjal",
    ["Marefoil"]            = "Mount Hyjal",
    ["Demonsage"]           = "Mount Hyjal",
    ["Death Lotus"]         = "Mount Hyjal (Bonus drop with Enchant Gloves - Lotus Claw)",

    -- =====================
    -- MINING REAGENTS
    -- =====================
    ["Copper Ore"]          = "Elwynn, Dun Morogh, Durotar, Mulgore, Tirisfal, Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge, Ashenvale, Duskwood, Hillsbrad, Thousand Needles, Desolace",
    ["Rough Stone"]         = "Elwynn, Dun Morogh, Durotar, Mulgore, Tirisfal, Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge (from Copper Veins)",
    ["Tin Ore"]             = "Loch Modan, Silverpine, Barrens, Redridge, Ashenvale, Duskwood, Hillsbrad, Wetlands, Stonetalon, Thousand Needles, Desolace, Arathi, Stranglethorn",
    ["Coarse Stone"]        = "Loch Modan, Silverpine, Barrens, Redridge, Ashenvale, Duskwood, Hillsbrad, Wetlands, Stonetalon, Thousand Needles, Arathi, Stranglethorn (from Tin Veins)",
    ["Silver Ore"]          = "Loch Modan, Silverpine, Barrens, Redridge, Ashenvale, Duskwood, Hillsbrad, Wetlands, Stonetalon, Thousand Needles, Desolace, Alterac, Arathi, Stranglethorn, Badlands, Feralas, Swamp of Sorrows, Tanaris",
    ["Iron Ore"]            = "Wetlands, Hillsbrad, Stonetalon, Thousand Needles, Desolace, Alterac, Arathi, Stranglethorn, Dustwallow, Badlands, Swamp of Sorrows, Feralas, Tanaris, Hinterlands, Searing Gorge",
    ["Heavy Stone"]         = "Wetlands, Hillsbrad, Stonetalon, Thousand Needles, Desolace, Alterac, Arathi, Stranglethorn, Dustwallow, Badlands, Swamp of Sorrows, Feralas, Tanaris, Hinterlands (from Iron Deposits)",
    ["Gold Ore"]            = "Wetlands, Alterac, Arathi, Stranglethorn, Dustwallow, Badlands, Swamp of Sorrows, Feralas, Tanaris, Hinterlands, Searing Gorge, Felwood, Un'Goro, Azshara, Blasted Lands, Burning Steppes, WPL, EPL, Winterspring",
    ["Mithril Ore"]         = "Alterac, Arathi, Stranglethorn, Dustwallow, Badlands, Swamp of Sorrows, Feralas, Tanaris, Hinterlands, Searing Gorge, Felwood, Un'Goro, Azshara, Blasted Lands, Burning Steppes, WPL, EPL, Winterspring",
    ["Solid Stone"]         = "Badlands, Tanaris, Hinterlands, Searing Gorge, Feralas, Felwood, Un'Goro, Azshara, Blasted Lands, Burning Steppes, WPL, EPL (from Mithril Deposits)",
    ["Truesilver Ore"]      = "Alterac, Arathi, Stranglethorn, Badlands, Swamp of Sorrows, Feralas, Tanaris, Hinterlands, Searing Gorge, Felwood, Un'Goro, Azshara, Blasted Lands, Burning Steppes, WPL, EPL, Winterspring, Silithus",
    ["Dark Iron Ore"]       = "Burning Steppes, Searing Gorge, Blackrock Depths, Molten Core",
    ["Thorium Ore"]         = "Un'Goro Crater, Winterspring, Eastern Plaguelands, Western Plaguelands, Silithus, Burning Steppes, Azshara, Felwood, Blasted Lands, Swamp of Sorrows, Tanaris, Feralas, Hinterlands, Searing Gorge, Zul'Gurub",
    ["Dense Stone"]         = "Un'Goro Crater, Winterspring, Eastern Plaguelands, Western Plaguelands, Silithus, Burning Steppes, Azshara, Felwood, Blasted Lands, Mount Hyjal (from Thorium Veins)",
    ["Arcane Crystal"]      = "Un'Goro Crater, Winterspring, Eastern Plaguelands, Western Plaguelands, Silithus, Burning Steppes, Azshara, Zul'Gurub (from Rich Thorium Veins)",
    -- WoW: Forever Custom Mining
    ["Pyrite"]              = "Low-Level Veins (Copper/Tin/Silver): Durotar, Elwynn, Dun Morogh, Westfall, Loch Modan, Barrens, Silverpine, Redridge",
    ["Bauxite"]             = "Mid-Level Veins (Iron/Mithril): Arathi, Stranglethorn, Badlands, Tanaris, Hinterlands, Searing Gorge, Feralas",
    ["Pitchblende"]         = "High-Level Veins: Un'Goro Crater, Winterspring, Eastern Plaguelands, Burning Steppes, Silithus",
    ["Heavy Thorium Ore"]   = "Mount Hyjal",
    ["Torbernite"]          = "Mount Hyjal (from Heavy Thorium Veins)",
    ["Fel Crystal"]         = "Mount Hyjal (from Heavy Thorium Veins)",

    -- =====================
    -- SKINNING REAGENTS
    -- =====================
    ["Ruined Leather Scraps"] = "Level 1-15 Beasts: Elwynn, Dun Morogh, Teldrassil, Durotar, Mulgore, Tirisfal, Westfall, Loch Modan, Darkshore, Silverpine, Barrens",
    ["Light Leather"]       = "Level 10-25 Beasts: Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge, Stonetalon, Ashenvale, Duskwood, Hillsbrad, Wetlands",
    ["Light Hide"]          = "Level 10-25 Beasts: Westfall, Loch Modan, Darkshore, Silverpine, Barrens, Redridge, Stonetalon, Ashenvale, Duskwood, Hillsbrad, Wetlands",
    ["Medium Leather"]      = "Level 20-35 Beasts: Duskwood, Wetlands, Hillsbrad, Stonetalon, Ashenvale, Thousand Needles, Desolace, Arathi, Stranglethorn, Alterac",
    ["Medium Hide"]         = "Level 20-35 Beasts: Duskwood, Wetlands, Hillsbrad, Stonetalon, Ashenvale, Thousand Needles, Desolace, Arathi, Stranglethorn, Alterac",
    ["Heavy Leather"]       = "Level 30-45 Beasts: Arathi, Stranglethorn, Desolace, Dustwallow, Badlands, Swamp of Sorrows, Feralas, Tanaris, Hinterlands",
    ["Heavy Hide"]          = "Level 30-45 Beasts: Arathi, Stranglethorn, Desolace, Dustwallow, Badlands, Swamp of Sorrows, Feralas, Tanaris, Hinterlands",
    ["Thick Leather"]       = "Level 40-55 Beasts: Feralas, Tanaris, Hinterlands, Searing Gorge, Felwood, Un'Goro Crater, Azshara, Blasted Lands, Burning Steppes, Western Plaguelands",
    ["Thick Hide"]          = "Level 40-55 Beasts: Feralas, Tanaris, Hinterlands, Searing Gorge, Felwood, Un'Goro Crater, Azshara, Blasted Lands, Burning Steppes, Western Plaguelands",
    ["Rugged Leather"]      = "Level 50-60+ Beasts: Winterspring, Un'Goro Crater, Eastern Plaguelands, Western Plaguelands, Burning Steppes, Silithus, Blasted Lands, Azshara, Felwood, Mount Hyjal",
    ["Rugged Hide"]         = "Level 50-60+ Beasts: Winterspring, Un'Goro Crater, Eastern Plaguelands, Western Plaguelands, Burning Steppes, Silithus, Blasted Lands, Azshara, Felwood, Mount Hyjal",
}
