-- Core/Look.lua
-- Phase 31 (Architecture/20261230-Phase31.md section 4): the colours of this addon's windows, in two looks, and one
-- place that paints with them.
--
-- A texture or a text is given a role, such as LitFill, and never a colour. The painter keeps what it was given, so a
-- change of look repaints every window at once, whichever feature made it. Those regions are made at a feature's enable
-- and never freed, so the two tables hold what the addon has drawn and nothing else.
--
-- Not painted here: colours that mean something, such as threat, quest difficulty and item quality, and swatches, whose
-- colour is the setting itself (decision D8).

local ADDON_NAME, ns = ...

local Look = {}
ns.Look = Look

local pairs = pairs

local COLOURS = ns.LOOK_COLOURS

-- A button's states. Each is the beginning of its two roles.
Look.STATE = { LIT = "Lit", DIM = "Dim", REST = "Rest", ARMED = "Armed" }

local current = ns.LOOK.PLAIN
local fills, inks = {}, {}

local function paint(texture, role)
    local colour = COLOURS[role][current]
    if texture.SetColorTexture then
        texture:SetColorTexture(colour[1], colour[2], colour[3], colour[4])
    else
        texture:SetTexture(colour[1], colour[2], colour[3], colour[4])
    end
end

local function write(text, role)
    local colour = COLOURS[role][current]
    text:SetTextColor(colour[1], colour[2], colour[3])
end

-- Paints a texture of ours in a role's colour, now and after every change of look. A second role replaces the first.
function Look.Fill(texture, role)
    fills[texture] = role
    paint(texture, role)
end

-- The same for a text's colour.
function Look.Ink(text, role)
    inks[text] = role
    write(text, role)
end

-- Shows a button in one of Look.STATE. The button carries a background and a label.
function Look.Dress(button, buttonState)
    Look.Fill(button.background, buttonState .. "Fill")
    Look.Ink(button.label, buttonState .. "Ink")
end

-- Changes the look, and repaints everything that has a role. Nothing called here adds a role, so both walks are safe.
function Look.Use(look)
    current = look
    for texture, role in pairs(fills) do
        paint(texture, role)
    end
    for text, role in pairs(inks) do
        write(text, role)
    end
end

function Look.Current()
    return current
end
