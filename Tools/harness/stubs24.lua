-- Phase 24 harness stubs (Architecture/20261205-Phase24.md section 13.1): the widgets the
-- settings window uses, loaded after stubs23.lua for every session.
--
-- CreateFrame is wrapped, as stubsPatch03.lua does, so each frame gets the methods of its type.
-- GetCenter answers the centre the frame's CENTER anchor on UIParent implies, a drag's drop
-- point while HARNESS.dragTo runs, or the secret sentinel while HARNESS.withholdCenter is set.

HARNESS.uiCenter = { 683, 384 }
HARNESS.withholdCenter = false

local function centerOf(frame)
    if HARNESS.withholdCenter then
        return HARNESS.SECRET, HARNESS.SECRET
    end
    if frame == UIParent then
        return HARNESS.uiCenter[1], HARNESS.uiCenter[2]
    end
    if frame.dragCenter then
        return frame.dragCenter[1], frame.dragCenter[2]
    end
    local point = frame.points and frame.points[1]
    if point and point[1] == "CENTER" and point[2] == UIParent then
        return HARNESS.uiCenter[1] + (point[4] or 0), HARNESS.uiCenter[2] + (point[5] or 0)
    end
    return nil
end

rawset(UIParent, "GetCenter", centerOf)

local priorCreateFrame = CreateFrame
function CreateFrame(frameType, name, parent, template)
    local frame = priorCreateFrame(frameType, name, parent, template)
    rawset(frame, "GetCenter", centerOf)
    rawset(frame, "SetParent", function(self, newParent) self.parent = newParent end)
    rawset(frame, "SetMovable", function(self, value) self.movable = value end)
    rawset(frame, "RegisterForDrag", function(self, ...) self.dragButtons = { ... } end)
    rawset(frame, "StartMoving", function(self) self.moving = true end)
    rawset(frame, "StopMovingOrSizing", function(self) self.moving = false end)
    rawset(frame, "SetUserPlaced", function(self, value) self.userPlaced = value end)
    if frameType == "CheckButton" then
        rawset(frame, "SetChecked", function(self, value) self.checked = value and true or false end)
        rawset(frame, "GetChecked", function(self) return self.checked == true end)
        rawset(frame, "RegisterForClicks", function(self, ...) self.clicksRegistered = { ... } end)
        -- The client flips a check button's state before its OnClick runs.
        rawset(frame, "Click", function(self, mouseButton)
            HARNESS.clicks = (HARNESS.clicks or 0) + 1
            self.checked = not self.checked
            local onClick = self.scripts.OnClick
            if onClick then
                onClick(self, mouseButton or "LeftButton", false)
            end
        end)
    elseif frameType == "Slider" then
        rawset(frame, "SetMinMaxValues", function(self, low, high) self.minimum, self.maximum = low, high end)
        rawset(frame, "SetValueStep", function(self, step) self.step = step end)
        rawset(frame, "SetObeyStepOnDrag", function(self, value) self.obeyStep = value end)
        rawset(frame, "SetOrientation", function(self, value) self.orientation = value end)
        rawset(frame, "SetThumbTexture", function(self, texture) self.thumb = texture end)
        -- The client runs OnValueChanged inside SetValue.
        rawset(frame, "SetValue", function(self, value)
            self.value = value
            local handler = self.scripts.OnValueChanged
            if handler then
                handler(self, value, false)
            end
        end)
        rawset(frame, "GetValue", function(self) return self.value end)
    elseif frameType == "EditBox" then
        rawset(frame, "SetText", function(self, text) self.text = text end)
        rawset(frame, "GetText", function(self) return self.text end)
        rawset(frame, "SetFocus", function(self) self.focused = true end)
        rawset(frame, "HasFocus", function(self) return self.focused == true end)
        rawset(frame, "ClearFocus", function(self)
            if self.focused then
                self.focused = false
                local handler = self.scripts.OnEditFocusLost
                if handler then
                    handler(self)
                end
            end
        end)
    elseif frameType == "ScrollFrame" then
        rawset(frame, "SetScrollChild", function(self, child) self.scrollChild = child end)
        rawset(frame, "SetVerticalScroll", function(self, offset) self.verticalScroll = offset end)
        rawset(frame, "GetVerticalScroll", function(self) return self.verticalScroll or 0 end)
        rawset(frame, "EnableMouseWheel", function(self, value) self.mouseWheel = value end)
    end
    return frame
end

function HARNESS.slide(slider, value)
    slider:SetValue(value)
end

function HARNESS.typeInto(box, text)
    box:SetFocus()
    box:SetText(text)
    local handler = box.scripts.OnEnterPressed
    if handler then
        handler(box)
    end
end

function HARNESS.escapeIn(box)
    local handler = box.scripts.OnEscapePressed
    if handler then
        handler(box)
    end
end

-- A drag by the handle that drops the frame's centre at (x, y) from UIParent's centre.
function HARNESS.dragTo(frame, handle, x, y)
    frame.dragCenter = { HARNESS.uiCenter[1] + x, HARNESS.uiCenter[2] + y }
    if handle.scripts.OnDragStart then
        handle.scripts.OnDragStart(handle, "LeftButton")
    end
    if handle.scripts.OnDragStop then
        handle.scripts.OnDragStop(handle)
    end
    frame.dragCenter = nil
end

function HARNESS.wheel(frame, delta)
    if frame.scripts.OnMouseWheel then
        frame.scripts.OnMouseWheel(frame, delta)
    end
end

-- Every stub frame whose parent chain reaches root.
function HARNESS.descendantsOf(root)
    local list = {}
    for _, frame in ipairs(HARNESS.frames) do
        local cursor = frame.parent
        while cursor do
            if cursor == root then
                list[#list + 1] = frame
                break
            end
            cursor = cursor.parent
        end
    end
    return list
end
