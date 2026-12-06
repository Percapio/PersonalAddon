-- Core/WorkQueue.lua
-- The addon-owned cancellable queue README rule 5 asks for (Architecture/20261205-
-- Phase23.md section 7.1). A job is a step function run once per frame, from the frame
-- after it is queued, until it answers Done or Abandon or is cancelled.
--
-- Until Phase 23 each feature built its own guarded C_Timer.After(0) (RareAlerts'
-- scheduleFlush). The recipe pass, the reagent-index rebuild and the auction read are
-- chunked jobs in two features, so the queue is shared substrate. Registry cancels a
-- feature's jobs whenever it releases the feature, so deferred work never outlives its
-- feature (Phase 21 audit, finding 8).
--
-- A frame walks a snapshot of the jobs live when it began. A job queued during the frame
-- waits for the next one, and a job cancelled or faulted during it does not run (audit
-- finding 15).

local ADDON_NAME, ns = ...

local WorkQueue = {}
ns.WorkQueue = WorkQueue

local type, tostring, format = type, tostring, string.format

local STEP = { CONTINUE = "Continue", DONE = "Done", ABANDON = "Abandon" }
local REFUSAL = { QUEUE_FULL = "QueueFull", NO_TIMER = "NoTimer" }
WorkQueue.STEP = STEP
WorkQueue.REFUSAL = REFUSAL

local queue = {
    jobs = {},
    armed = false,
    nextId = 0,
}

local function bump(ownerId, name)
    local diagnostics = ns.Diagnostics
    if diagnostics then
        diagnostics.Bump(diagnostics.CountersFor(ownerId), name)
    end
end

local function timerAfter()
    local timer = _G.C_Timer
    if type(timer) ~= "table" or type(timer.After) ~= "function" then
        return nil
    end
    return timer.After
end

local function liveCount()
    local count = 0
    for index = 1, #queue.jobs do
        if queue.jobs[index].live then
            count = count + 1
        end
    end
    return count
end

-- Drops finished and cancelled jobs, keeping queue order.
local function compact()
    local kept = {}
    for index = 1, #queue.jobs do
        local job = queue.jobs[index]
        if job.live then
            kept[#kept + 1] = job
        end
    end
    queue.jobs = kept
end

local runFrame

local function arm()
    if queue.armed then
        return true
    end
    local after = timerAfter()
    if not after then
        return false
    end
    queue.armed = true
    after(0, function()
        queue.armed = false
        runFrame()
    end)
    return true
end

local function fault(job, detail)
    job.live = false
    bump(job.ownerId, "stepsFaulted")
    if ns.Registry and ns.Registry.Fault then
        ns.Registry.Fault(job.ownerId, format("queued work '%s' raised", tostring(job.label)), detail)
    end
end

runFrame = function()
    local snapshot = {}
    for index = 1, #queue.jobs do
        snapshot[index] = queue.jobs[index]
    end
    for index = 1, #snapshot do
        local job = snapshot[index]
        if job.live then
            local ok, outcome, reason = ns.Isolation.Call(job.step, job)
            if job.live then
                if not ok then
                    fault(job, outcome)
                elseif outcome == STEP.DONE then
                    job.live = false
                elseif outcome == STEP.ABANDON then
                    job.live = false
                    job.abandonReason = reason
                    bump(job.ownerId, "stepsAbandoned")
                elseif outcome ~= STEP.CONTINUE then
                    fault(job, "a step answered " .. tostring(outcome))
                end
            end
        end
    end
    compact()
    if liveCount() > 0 then
        arm()
    end
end

-- Queues a job whose step runs once per frame, from the next frame.
-- pre:  ownerId is a registered feature id; step(job) does bounded work and answers
--       STEP.CONTINUE, STEP.DONE, or STEP.ABANDON followed by a reason
-- post: the job (the handle) when queued; nothing ran yet. Otherwise nil and QueueFull
--       (counted under the owner) or NoTimer
function WorkQueue.Start(ownerId, label, step)
    if not timerAfter() then
        return nil, REFUSAL.NO_TIMER
    end
    if liveCount() >= ns.WORK_QUEUE_CAPACITY then
        bump(ownerId, "queueFull")
        return nil, REFUSAL.QUEUE_FULL
    end
    queue.nextId = queue.nextId + 1
    local job = { id = queue.nextId, ownerId = ownerId, label = label, step = step, live = true }
    queue.jobs[#queue.jobs + 1] = job
    arm()
    return job
end

-- post: the job's step never runs again. True when it was live.
function WorkQueue.Cancel(job)
    if type(job) == "table" and job.live then
        job.live = false
        return true
    end
    return false
end

-- post: no job of ownerId runs again. Returns how many were live.
function WorkQueue.CancelOwner(ownerId)
    local cancelled = 0
    for index = 1, #queue.jobs do
        local job = queue.jobs[index]
        if job.live and job.ownerId == ownerId then
            job.live = false
            cancelled = cancelled + 1
        end
    end
    return cancelled
end

-- Whether a handle is still queued or running.
function WorkQueue.IsLive(job)
    return type(job) == "table" and job.live == true
end

-- For /pa diag and the harness.
function WorkQueue.Inspect()
    local labels = {}
    for index = 1, #queue.jobs do
        local job = queue.jobs[index]
        if job.live then
            labels[#labels + 1] = format("%s:%s", tostring(job.ownerId), tostring(job.label))
        end
    end
    return { live = liveCount(), armed = queue.armed, labels = labels }
end
