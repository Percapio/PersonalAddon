-- Core/ClientFormat.lua
-- One of the client's format strings as a matcher: "%s has declined your quest." becomes a
-- Lua pattern, and a text that fits it gives back its arguments (Architecture/20260927-
-- Phase08.md section 6.3).
--
-- Moved out of Features/Toasts.lua when quest sharing became its second caller (Architecture/
-- 20261225-Phase28.md section 7.1). The strings are the client's own, so whatever is matched
-- this way works in any locale.
--
-- Pure: it reads no global. A caller classifies the format string first (README rule 10).

local ADDON_NAME, ns = ...

local ClientFormat = {}
ns.ClientFormat = ClientFormat

local tonumber, concat = tonumber, table.concat

local MAGIC = "^$()%.[]*+-?"

local function escapeChar(char)
    if MAGIC:find(char, 1, true) then
        return "%" .. char
    end
    return char
end

-- Converts one client format string into a Lua pattern. Returns the pattern and the
-- argument index of each capture, in capture order, so a locale that reorders its
-- arguments with %1$s still maps each capture to its meaning. Returns nil for a
-- placeholder this does not handle: anything but %s, %d, their numbered forms and %%.
--
-- pre:  formatString is a plain string; anchored asks for the whole text to fit
function ClientFormat.Compile(formatString, anchored)
    local parts, order = {}, {}
    if anchored then
        parts[1] = "^"
    end
    local position, length, nextArgument = 1, #formatString, 1
    while position <= length do
        local char = formatString:sub(position, position)
        if char ~= "%" then
            parts[#parts + 1] = escapeChar(char)
            position = position + 1
        else
            local rest = formatString:sub(position + 1)
            local index, specifier = rest:match("^(%d+)%$([sd])")
            local consumed
            if index then
                consumed = #index + 2
                index = tonumber(index)
            else
                specifier = rest:match("^([sd])")
                if specifier then
                    consumed = 1
                    index = nextArgument
                    nextArgument = nextArgument + 1
                elseif rest:sub(1, 1) == "%" then
                    specifier = "%"
                    consumed = 1
                else
                    return nil
                end
            end
            if specifier == "s" then
                parts[#parts + 1] = "(.+)"
                order[#order + 1] = index
            elseif specifier == "d" then
                parts[#parts + 1] = "(%d+)"
                order[#order + 1] = index
            else
                parts[#parts + 1] = "%%"
            end
            position = position + 1 + consumed
        end
    end
    if anchored then
        parts[#parts + 1] = "$"
    end
    return { pattern = concat(parts), order = order }
end

-- The arguments a text gives a compiled format, by argument number: an empty list for a
-- format with none that fits, nil when it does not fit.
function ClientFormat.Extract(text, compiled)
    local captures = { text:match(compiled.pattern) }
    if #captures == 0 then
        return nil
    end
    local arguments = {}
    for index = 1, #compiled.order do
        arguments[compiled.order[index]] = captures[index]
    end
    return arguments
end
