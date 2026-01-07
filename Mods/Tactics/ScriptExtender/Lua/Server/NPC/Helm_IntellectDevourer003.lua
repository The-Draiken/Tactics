-- Custom NPC script for an Intellect Devourer that appears on the Helm
-- bridge.  This script mimics the turn‑based behaviour observed in
-- combat logs by having the devourer leap toward nearby devils and
-- imps (via dash) and repeatedly slash them with its claw attack.

local State = Ext.Require("Server/State.lua")

local MOD = "Tactics"

-- Unique identifier for this devourer instance.  This GUID was
-- extracted from the combat log (the caster field on events with
-- casterTemplate Intellect_Devourer_5620024c…).  It refers to the
-- specific creature placed in the Helm encounter.
local DEV_UUID = "40bb8059-d82e-4aff-8e95-97d47250cca9"

-- Spell names used by the devourer.  Dash is self‑cast to perform a
-- long jump, while the claw spell is used against enemies.
local DASH_SPELL  = "Shout_Dash_NPC"
local CLAW_SPELL  = "Target_Claws_IntellectDevourer"

-- These are the GUIDs of opposing creatures that this devourer will
-- prioritise.  They correspond to the cambion, boar‑devil and imp
-- present on the bridge fight.  The devourer ignores players until
-- these targets are gone.
local TARGET_IDS = {
    "ed103005-fd71-457d-ae6c-39654bbd8f2e", -- Cambion (db4e657f template)
    "1650c758-c9c2-d487-387d-22a269fd7918", -- Boar devil
    "a73bd45a-99b6-4486-a280-846ddd586b78", -- Imp weak
}

-- Cooldowns and timing (in milliseconds).
local lastDashMs   = 0
local DASH_COOLDOWN_MS = 6000
local lastAttackMs = 0
local ATTACK_COOLDOWN_MS = 1500
local TICK_MS = 250

-- Distances used to decide when to dash or engage.  If the target is
-- beyond DASH_DIST the devourer will attempt to dash; if it is
-- beyond MAX_ENGAGE_DIST the devourer does nothing and waits.
local DASH_DIST       = 10.0
local MAX_ENGAGE_DIST = 30.0

-- Debug throttling to avoid flooding the log.
local lastDebugMs    = 0
local DEBUG_COOLDOWN_MS = 2000

local seenAlive = false

-- Utility printing that prefixes messages with the mod name.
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

local function DebugEvery2s(msg)
    local now = NowMs()
    if now - lastDebugMs >= DEBUG_COOLDOWN_MS then
        lastDebugMs = now
        RawPrint(msg)
    end
end

local function IsPresent(uuid)
    if not uuid then return false end
    if not Osi or not Osi.IsDead then return false end
    local ok, res = pcall(Osi.IsDead, uuid)
    if not ok then return false end
    return res ~= nil
end

local function IsDeadOrDown(uuid)
    if not uuid or uuid == "" then return true end
    if Osi.IsDead and Osi.IsDead(uuid) == 1 then return true end
    if Osi.HasActiveStatus and Osi.HasActiveStatus(uuid, "DOWNED") == 1 then return true end
    return false
end

-- Retrieve a list of alive player character GUIDs.  This is used as a
-- fallback when no priority targets remain.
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

-- Distance helper using Osi.GetDistanceTo when available.
local function Distance(a, b)
    if not a or not b then return 9999 end
    if Osi.GetDistanceTo then
        local ok, d = pcall(Osi.GetDistanceTo, a, b)
        if ok and type(d) == "number" then return d end
    end
    return 9999
end

-- Pick the closest target from a list of candidate UUIDs.  Returns
-- (bestTarget, distance).  Dead or missing candidates are ignored.
local function PickClosestFromList(caster, candidates)
    local best, bestD = nil, 9999
    for _, id in ipairs(candidates) do
        if id and id ~= "" and id ~= caster and IsPresent(id) and not IsDeadOrDown(id) then
            local d = Distance(caster, id)
            if d < bestD then
                best, bestD = id, d
            end
        end
    end
    return best, bestD
end

-- Combine priority targets with players and pick the closest overall.
-- Returns target GUID, distance and the list of players (for combat
-- gating).
local function PickTarget()
    -- Gather alive priority targets
    local candidates = {}
    for _, id in ipairs(TARGET_IDS) do
        if id and id ~= "" and IsPresent(id) and not IsDeadOrDown(id) then
            candidates[#candidates+1] = id
        end
    end
    -- Append players if no priority targets
    local players = GetPlayers()
    if #candidates == 0 then
        for _, p in ipairs(players) do candidates[#candidates+1] = p end
    end
    return PickClosestFromList(DEV_UUID, candidates), players
end

-- Optional combat‑id gate: requires at least one player to share the
-- same combat id as the devourer.  This prevents the devourer from
-- acting outside of combat when players are elsewhere.  If the API
-- functions are unavailable we always allow the action.
local function PassesOptionalCombatIdGate(players)
    if not Osi.GetCombatId then
        return true, "no_api"
    end
    local okDev, devCid = pcall(Osi.GetCombatId, DEV_UUID)
    if not okDev then return true, "dev_error" end
    if not devCid then return true, "dev_nil" end
    local anyPlayerCid = false
    for _, p in ipairs(players) do
        local okP, pcid = pcall(Osi.GetCombatId, p)
        if okP and pcid then
            anyPlayerCid = true
            if pcid == devCid then
                return true, "match"
            end
        end
    end
    if not anyPlayerCid then return true, "players_nil" end
    return false, "mismatch"
end

-- Attempt to dash if the target is far away.  Returns true if a dash
-- was executed.
local function TryDash(dist, cidReason)
    local now = NowMs()
    if dist < DASH_DIST then return false end
    if now - lastDashMs < DASH_COOLDOWN_MS then return false end
    if not Osi.UseSpell then
        DebugEvery2s("Devourer dash skip: Osi.UseSpell missing: " .. DEV_UUID)
        return false
    end
    -- Dash is self‑cast in BG3
    Osi.UseSpell(DEV_UUID, DASH_SPELL, DEV_UUID)
    lastDashMs = now
    RawPrint(string.format("Devourer dashed (dist=%.1f,cid=%s): %s", dist, tostring(cidReason), DEV_UUID))
    return true
end

-- Attack the target with the claw spell.  Falls back to a generic
-- attack if UseSpell is unavailable.
local function TryAttack(target, dist, cidReason)
    local now = NowMs()
    if now - lastAttackMs < ATTACK_COOLDOWN_MS then return end
    if Osi.UseSpell then
        local ok, err = pcall(Osi.UseSpell, DEV_UUID, CLAW_SPELL, target, 0, 1)
        if ok then
            lastAttackMs = now
            RawPrint(string.format("Devourer claw (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), DEV_UUID, target))
            return
        end
    end
    -- Fallback to Attack
    if Osi.Attack then
        pcall(Osi.Attack, DEV_UUID, target)
        lastAttackMs = now
        RawPrint(string.format("Devourer attack fallback (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), DEV_UUID, target))
    else
        DebugEvery2s("Devourer attack skip: no Attack/UseSpell API: " .. DEV_UUID)
    end
end

-- Single tick of behaviour: pick a target, dash if far, claw if
-- possible.
local function Tick()
    if not State.enabled then return end
    if not IsPresent(DEV_UUID) then return end
    if IsDeadOrDown(DEV_UUID) then return end
    if not seenAlive then
        seenAlive = true
        RawPrint("NPC devourer script armed (present): " .. DEV_UUID)
    end
    -- Pick a target.  PickTarget returns bestTarget, distance and the list
    -- of players used for combat ID gating.
    local target, dist, players = PickTarget()
    if not target then
        DebugEvery2s("Devourer skip: no target: " .. DEV_UUID)
        return
    end
    if dist > MAX_ENGAGE_DIST then
        DebugEvery2s(string.format("Devourer skip: target too far (dist=%.1f): %s", dist, DEV_UUID))
        return
    end
    -- Verify we share a combat id with at least one player (if combat ids
    -- are available).  Without this gate the devourer could act while
    -- players are in a separate combat elsewhere.
    local okCid, cidReason = PassesOptionalCombatIdGate(players)
    if not okCid then
        DebugEvery2s("Devourer skip: combatId mismatch (" .. tostring(cidReason) .. "): " .. DEV_UUID)
        return
    end
    -- If the target is far away attempt a dash; otherwise claw.
    if TryDash(dist, cidReason) then return end
    TryAttack(target, dist, cidReason)
end

local function Loop()
    Tick()
    if Ext and Ext.Timer and Ext.Timer.WaitFor then
        Ext.Timer.WaitFor(TICK_MS, Loop)
    end
end

if Ext and Ext.Timer and Ext.Timer.WaitFor then
    Ext.Timer.WaitFor(500, Loop)
else
    RawPrint("ERROR: Ext.Timer.WaitFor missing; devourer script won't tick: " .. DEV_UUID)
end