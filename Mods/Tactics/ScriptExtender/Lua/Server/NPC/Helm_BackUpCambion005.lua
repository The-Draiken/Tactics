-- Custom NPC script for a backup cambion/devil on the Helm bridge.
-- This cambion focuses on fighting the mind flayer and intellect
-- devourer, replicating its turn‑based actions seen in the logs.  It
-- will ignore the party until those targets are gone.

local State = Ext.Require("Server/State.lua")

local MOD = "Tactics"

-- Unique identifier for this cambion instance (from the combat log).
local UUID = "ed103005-fd71-457d-ae6c-39654bbd8f2e"

-- Priority targets for the cambion.  These are the GUIDs of the
-- intellect devourer and the mind flayer on the Helm bridge.  The
-- cambion will attack whichever of these is alive and closest.
local TARGETS = {
    "40bb8059-d82e-4aff-8e95-97d47250cca9", -- Intellect devourer
    "22a400ec-5f01-4659-82e1-aed0b203c846", -- Mind flayer
}

local TICK_MS = 250
local armed = false
local lastAttackMs = 0
local ATTACK_CD = 1200

local function RawPrint(msg)
    if Ext and Ext.Utils and Ext.Utils.Print then
        Ext.Utils.Print(string.format("[%s] %s", MOD, msg))
    end
end

local function NowMs()
    if Ext and Ext.Utils and Ext.Utils.MonotonicTime then
        return Ext.Utils.MonotonicTime()
    end
    if Ext and Ext.Utils and Ext.Utils.GetTime then
        return math.floor(Ext.Utils.GetTime() * 1000)
    end
    return 0
end

local function IsPresent(uuid)
    if not uuid then return false end
    if not Osi or not Osi.IsDead then return false end
    local ok, res = pcall(Osi.IsDead, uuid)
    if not ok then return false end
    return res ~= nil
end

local function IsDeadOrDown(uuid)
    if not uuid then return true end
    if Osi.IsDead and Osi.IsDead(uuid) == 1 then return true end
    if Osi.HasActiveStatus and Osi.HasActiveStatus(uuid, "DOWNED") == 1 then return true end
    return false
end

local function GetPlayers()
    local out = {}
    if Osi.DB_Players and Osi.DB_Players.Get then
        local rows = Osi.DB_Players:Get(nil) or { { } }
        for _, row in ipairs(rows) do
            local u = row[1]
            if u and u ~= "" and not IsDeadOrDown(u) then
                out[#out+1] = u
            end
        end
    end
    if #out == 0 and Osi.GetHostCharacter then
        local host = Osi.GetHostCharacter()
        if host and host ~= "" and not IsDeadOrDown(host) then
            out[#out+1] = host
        end
    end
    return out
end

local function Distance(a, b)
    if not a or not b then return 9999 end
    if Osi.GetDistanceTo then
        local ok, d = pcall(Osi.GetDistanceTo, a, b)
        if ok and type(d) == "number" then return d end
    end
    return 9999
end

local function PickClosestFromList(caster, candidates)
    local best, bestD = nil, 9999
    for _, c in ipairs(candidates) do
        if c and c ~= "" and not IsDeadOrDown(c) and IsPresent(c) then
            local d = Distance(caster, c)
            if d < bestD then
                best, bestD = c, d
            end
        end
    end
    return best, bestD
end

-- The cambion's tick function.  It arms once when present, then
-- repeatedly checks for priority targets.  If a mind flayer or
-- devourer is alive, it will attack that target on a short
-- cooldown.  Otherwise it does nothing (the party can avoid it by
-- killing the mind flayer and devourer first).
local function Tick()
    if not State.enabled then return end
    if not IsPresent(UUID) then return end
    if IsDeadOrDown(UUID) then return end
    if not armed then
        armed = true
        RawPrint("Helm cambion armed: " .. UUID)
    end
    -- Find the closest priority target
    local target, dist = PickClosestFromList(UUID, TARGETS)
    if not target then
        return
    end
    if Osi.Attack then
        local now = NowMs()
        if now - lastAttackMs >= ATTACK_CD then
            pcall(Osi.Attack, UUID, target)
            lastAttackMs = now
            RawPrint(string.format("Helm cambion attack (dist=%.1f): %s -> %s", dist, UUID, target))
        end
    end
end

local function Loop()
    Tick()
    if Ext and Ext.Timer and Ext.Timer.WaitFor then
        Ext.Timer.WaitFor(TICK_MS, Loop)
    end
end

if Ext and Ext.Timer and Ext.Timer.WaitFor then
    Ext.Timer.WaitFor(500, Loop)
end