-- Core/LeaveWatch.lua
-- Whether the mouse has left a box and the list that it opened, for a list that closes by itself
-- (Architecture/20270101-Patch09.md section 5). For the trinket box and quest sharing.
--
-- BY ASKING, at each look of the one that has the list open: no frame of ours has an enter or leave script (Patch 03
-- section 6.3). A list closes two or three looks after the mouse has left, which is time enough to cross the gap between
-- a box and its list.
--
-- "COULD NOT READ" IS NEVER "HAS LEFT" (README rule 10). A list whose frames do not say stays open, and closes as it did
-- before: by a click, or with its box.

local ADDON_NAME, ns = ...

local LeaveWatch = {}
ns.LeaveWatch = LeaveWatch

local ipairs = ipairs

local ClientRead = ns.ClientRead

-- Two looks 0.2 seconds apart are a hair less than 0.4 from the first to the last as often as not.
local HAIR = 1e-6

-- What one opening of a list remembers: since when the mouse has been off all its frames. Each opening has its own.
function LeaveWatch.New()
    return { offSince = nil }
end

-- Whether the mouse has left all these frames for LIST_LEAVE_SECONDS.
-- pre:  asked at every look while the list is open; watch is this opening's own
-- post: true once every look for so long, from the first that did, has found the mouse off all of them. A look at which it
--       is over one, or at which one does not say, starts that time anew
function LeaveWatch.HasLeft(watch, frames, now)
    for _, frame in ipairs(frames) do
        local kind, over = ClientRead.Call(frame.IsMouseOver, "boolean", frame)
        if kind ~= ClientRead.PLAIN or over then
            watch.offSince = nil
            return false
        end
    end
    watch.offSince = watch.offSince or now
    return now - watch.offSince >= ns.LIST_LEAVE_SECONDS - HAIR
end
