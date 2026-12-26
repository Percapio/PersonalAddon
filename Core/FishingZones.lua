-- Core/FishingZones.lua
-- Where each fish that is a cooking reagent is caught, by item id, its zones in English:
-- Architecture/20261225-Phase29.md appendix B, which the user approved on 2026-12-25.
--
-- These are sources the user chose, not facts about Forever (Architecture/PROJECT.md, S13). Do not
-- "correct" them to other data; a zone the game contradicts goes to the user.
--
--   Wowhead      the fish's page for Forever, every zone under "Fishing Locations", in the page's
--                order, which is by how often players were seen to catch it there
--   RankedBoost  its first five zones, for the six fish Wowhead has no water for. It names none of
--                Forever's own zones
--
-- None of these fish is in the user's table (Core/ReagentZones.lua), which is asked first
-- (Core/ReagentSources.lua).

local ADDON_NAME, ns = ...

local SOURCE = { WOWHEAD = "Wowhead", RANKEDBOOST = "RankedBoost" }
ns.FISHING_SOURCE = SOURCE

ns.FISHING_ZONES = {
    -- Raw Spotted Yellowtail
    [4603] = { source = SOURCE.RANKEDBOOST, zones = {
        "Stranglethorn Vale", "Feralas", "Tanaris", "Dustwallow Marsh", "Azshara",
    } },
    -- Raw Longjaw Mud Snapper
    [6289] = { source = SOURCE.RANKEDBOOST, zones = {
        "Ashenvale", "Elwynn Forest", "Wetlands", "Teldrassil", "The Barrens",
    } },
    -- Raw Brilliant Smallfish
    [6291] = { source = SOURCE.WOWHEAD, zones = {
        "Elwynn Forest", "Stormwind City", "Mulgore", "Tirisfal Glades", "Orgrimmar", "Zephras Isle",
        "Teldrassil", "Durotar", "Darnassus", "Darkshore", "Undercity", "The Barrens", "Thunder Bluff",
        "Ironforge", "Silverpine Forest", "Loch Modan", "Westfall", "Dun Morogh", "Duskwood", "Tanaris",
    } },
    -- Raw Slitherskin Mackerel
    [6303] = { source = SOURCE.RANKEDBOOST, zones = {
        "Durotar", "Teldrassil", "Tirisfal Glades", "The Barrens", "Silverpine Forest",
    } },
    -- Raw Bristle Whisker Catfish
    [6308] = { source = SOURCE.RANKEDBOOST, zones = {
        "Ashenvale", "Wetlands", "Redridge Mountains", "Stranglethorn Vale", "Dustwallow Marsh",
    } },
    -- Raw Loch Frenzy
    [6317] = { source = SOURCE.WOWHEAD, zones = {
        "Loch Modan",
    } },
    -- Oily Blackmouth
    [6358] = { source = SOURCE.WOWHEAD, zones = {
        "Stranglethorn Vale", "Western Plaguelands", "Dustwallow Marsh", "Moonglade", "Feralas", "Wetlands",
        "Darkshore", "Hillsbrad Foothills", "Westfall", "Riverglades", "Azshara", "Tanaris", "The Hinterlands",
        "Silverpine Forest", "Desolace", "The Barrens", "Ashenvale", "Arathi Highlands", "Stormwind City",
        "Swamp of Sorrows", "Un'Goro Crater", "Felwood", "Eastern Plaguelands",
    } },
    -- Firefin Snapper
    [6359] = { source = SOURCE.WOWHEAD, zones = {
        "Stranglethorn Vale", "Azshara", "Dustwallow Marsh", "Tanaris", "Wetlands", "Feralas",
        "Hillsbrad Foothills", "Riverglades", "The Hinterlands", "Desolace", "Stonetalon Mountains",
        "Arathi Highlands", "Swamp of Sorrows", "Mount Hyjal", "Ashenvale", "The Barrens",
    } },
    -- Raw Rainbow Fin Albacore
    [6361] = { source = SOURCE.WOWHEAD, zones = {
        "Wetlands", "Westfall", "Hillsbrad Foothills", "Darkshore", "The Barrens", "Silverpine Forest",
        "Ashenvale", "Stormwind City", "Dustwallow Marsh",
    } },
    -- Raw Rockscale Cod
    [6362] = { source = SOURCE.RANKEDBOOST, zones = {
        "Stranglethorn Vale", "Dustwallow Marsh", "Desolace", "Arathi Highlands", "Swamp of Sorrows",
    } },
    -- Deviate Fish
    [6522] = { source = SOURCE.WOWHEAD, zones = {
        "The Barrens",
    } },
    -- Raw Mithril Head Trout
    [8365] = { source = SOURCE.WOWHEAD, zones = {
        "Dustwallow Marsh", "Western Plaguelands", "Moonglade", "Alterac Mountains", "Stranglethorn Vale",
        "Arathi Highlands", "Feralas", "Riverglades", "Swamp of Sorrows", "Desolace", "The Hinterlands",
        "Thousand Needles", "Azshara", "Un'Goro Crater", "Felwood", "Ashenvale", "Shen'dralas",
        "Eastern Plaguelands", "Hillsbrad Foothills", "City of Dalaran",
    } },
    -- Stonescale Eel
    [13422] = { source = SOURCE.WOWHEAD, zones = {
        "Azshara", "Stranglethorn Vale", "Tanaris", "Feralas", "Riverglades", "The Hinterlands",
        "Eastern Plaguelands",
    } },
    -- Raw Glossy Mightfish
    [13754] = { source = SOURCE.WOWHEAD, zones = {
        "Azshara", "Tanaris", "Feralas", "The Hinterlands", "Stranglethorn Vale",
    } },
    -- Raw Winter Squid
    [13755] = { source = SOURCE.WOWHEAD, season = "September 23 to March 20", zones = {
        "Azshara", "Tanaris", "Feralas", "The Hinterlands", "Stranglethorn Vale", "Eastern Plaguelands",
    } },
    -- Raw Summer Bass
    [13756] = { source = SOURCE.RANKEDBOOST, season = "March 20 to September 23", zones = {
        "Azshara", "Feralas", "Tanaris", "The Hinterlands", "Stranglethorn Vale",
    } },
    -- Raw Redgill
    [13758] = { source = SOURCE.WOWHEAD, zones = {
        "Western Plaguelands", "Moonglade", "Feralas", "The Hinterlands", "Un'Goro Crater", "Felwood",
        "Azshara", "Deadwind Pass", "Mount Hyjal", "Eastern Plaguelands", "Winterspring", "Ashenvale",
        "Silithus", "Alterac Valley", "Krol'dok Stronghold",
    } },
    -- Raw Nightfin Snapper
    [13759] = { source = SOURCE.WOWHEAD, zones = {
        "Western Plaguelands", "Moonglade", "Feralas", "The Hinterlands", "Eastern Plaguelands",
        "Un'Goro Crater", "Azshara", "Mount Hyjal", "Felwood", "Deadwind Pass", "Winterspring", "Ashenvale",
        "Silithus", "Alterac Valley",
    } },
    -- Raw Sunscale Salmon
    [13760] = { source = SOURCE.WOWHEAD, zones = {
        "Western Plaguelands", "Moonglade", "Feralas", "The Hinterlands", "Eastern Plaguelands", "Mount Hyjal",
        "Azshara", "Un'Goro Crater", "Deadwind Pass", "Felwood", "Winterspring", "Ashenvale", "Silithus",
        "Alterac Valley", "The Shaper's Terrace",
    } },
    -- Darkclaw Lobster
    [13888] = { source = SOURCE.WOWHEAD, zones = {
        "Azshara", "Eastern Plaguelands",
    } },
    -- Raw Whitescale Salmon
    [13889] = { source = SOURCE.WOWHEAD, zones = {
        "Eastern Plaguelands", "Mount Hyjal", "Deadwind Pass", "Feralas", "Winterspring", "Silithus",
        "Alterac Valley", "Burning Steppes", "The Shaper's Terrace",
    } },
    -- Raw Plated Armorfish
    [13890] = { source = SOURCE.WOWHEAD, zones = {
        "Eastern Plaguelands", "Mount Hyjal", "Deadwind Pass", "Feralas", "Winterspring", "Silithus",
        "Alterac Valley",
    } },
    -- Large Raw Mightfish
    [13893] = { source = SOURCE.WOWHEAD, zones = {
        "Azshara", "Eastern Plaguelands",
    } },
    -- Raw Sagefish
    [21071] = { source = SOURCE.WOWHEAD, zones = {
        "Hillsbrad Foothills", "Loch Modan", "Ashenvale", "Silverpine Forest", "Stonetalon Mountains",
    } },
    -- Raw Greater Sagefish
    [21153] = { source = SOURCE.WOWHEAD, zones = {
        "Alterac Mountains", "Riverglades", "Stranglethorn Vale",
    } },
    -- Whimsyfin
    [251524] = { source = SOURCE.WOWHEAD, zones = {
        "Redridge Mountains",
    } },
}
