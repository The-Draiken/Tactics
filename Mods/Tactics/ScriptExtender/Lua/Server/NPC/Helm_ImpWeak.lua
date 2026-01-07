-- Behaviour script for the weak imp on the Helm bridge.
--
-- In the turn‑based combat logs this imp simply dashed toward
-- the party and slashed with its main‑hand attack.  This
-- real‑time AI replicates that behaviour by targeting the
-- nearest living player, using dash when far away and
-- attacking on a short cooldown.  It also optionally gates
-- actions based on combat IDs so the imp does not act when
-- players are in a separate combat instance.

local State = Ext.Require("Server/State.lua")

local MOD = "Tactics"

-- Unique identifier for this imp instance.  Extracted from the
-- combat log for the Imp_Weak_836eb759… template.
local IMP_UUID = "a73bd45a-99b6-4486-a280-846ddd586b78"

-- Spells and abilities used by the imp.  Dash is a self‑cast
-- shout, and the basic melee attack is performed via the
-- Attack API (with a spell fallback for completeness).
local DASH_SPELL = "Shout_Dash_NPC"
local ATTACK_SPELL = "Target_MainHandAttack"

-- Timing constants (milliseconds)
local lastDashMs   = 0
local DASH_COOLDOWN_MS = 6000
local lastAttackMs = 0
local ATTACK_COOLDOWN_MS = 1200
local TICK_MS = 250

-- Distance thresholds.  If the target is beyond DASH_DIST the
-- imp will attempt to dash.  If the target is beyond
-- MAX_ENGAGE_DIST the imp does nothing.
local DASH_DIST       = 18.0
local MAX_ENGAGE_DIST = 40.0

local seenAlive = false
local lastDebugMs    = 0
local DEBUG_COOLDOWN_MS = 2000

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
    -- IsDead returns nil if the character exists (alive or not) and
    -- 1 if dead; treat any non‑nil return as present
    return res ~= nil
end

local function IsDeadOrDown(uuid)
    if not uuid or uuid == "" then return true end
    if Osi.IsDead and Osi.IsDead(uuid) == 1 then return true end
    if Osi.HasActiveStatus and Osi.HasActiveStatus(uuid, "DOWNED") == 1 then return true end
    return false
end

-- Retrieve a list of alive player character GUIDs.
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

-- Pick the closest living player to the imp.  Returns target,
-- distance and the player list used for combat ID gating.
local function PickClosestPlayer()
    local players = GetPlayers()
    local best, bestD = nil, 9999
    for _, p in ipairs(players) do
        local d = Distance(IMP_UUID, p)
        if d < bestD then
            best, bestD = p, d
        end
    end
    return best, bestD, players
end

-- Optional combat ID gate: require the imp to be in the same
-- combat instance as at least one player (if combat IDs are
-- supported by the API).  Without this gate, the imp might
-- continue acting while players are engaged elsewhere.
local function PassesOptionalCombatIdGate(players)
    if not Osi.GetCombatId then
        return true, "no_api"
    end
    local okImp, impCid = pcall(Osi.GetCombatId, IMP_UUID)
    if not okImp then return true, "imp_error" end
    if not impCid then return true, "imp_nil" end
    local anyPlayerCid = false
    for _, p in ipairs(players) do
        local okP, pcid = pcall(Osi.GetCombatId, p)
        if okP and pcid then
            anyPlayerCid = true
            if pcid == impCid then
                return true, "match"
            end
        end
    end
    if not anyPlayerCid then return true, "players_nil" end
    return false, "mismatch"
end

-- Attempt to cast dash when far from the target.  Returns true
-- if a dash was executed.
local function TryDash(dist, cidReason)
    local now = NowMs()
    if dist < DASH_DIST then return false end
    if now - lastDashMs < DASH_COOLDOWN_MS then return false end
    if not Osi.UseSpell then
        DebugEvery2s("Imp dash skip: Osi.UseSpell missing: " .. IMP_UUID)
        return false
    end
    -- Dash is self‑cast in BG3
    Osi.UseSpell(IMP_UUID, DASH_SPELL, IMP_UUID)
    lastDashMs = now
    RawPrint(string.format("Weak imp dashed (dist=%.1f,cid=%s): %s", dist, tostring(cidReason), IMP_UUID))
    return true
end

-- Attack the target either via Attack or using the fallback main
-- hand attack spell.  Updates attack cooldown on success.
local function TryAttack(target, dist, cidReason)
    local now = NowMs()
    if now - lastAttackMs < ATTACK_COOLDOWN_MS then return end
    -- Prefer direct Attack API
    if Osi.Attack then
        local ok, err = pcall(Osi.Attack, IMP_UUID, target)
        if ok then
            lastAttackMs = now
            RawPrint(string.format("Weak imp attack (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), IMP_UUID, target))
            return
        end
    end
    -- Fallback: cast the main hand attack spell if Attack isn't available
    if Osi.UseSpell then
        pcall(Osi.UseSpell, IMP_UUID, ATTACK_SPELL, target)
        lastAttackMs = now
        RawPrint(string.format("Weak imp attack spell (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), IMP_UUID, target))
        return
    end
    DebugEvery2s("Imp attack skip: no Attack/UseSpell API: " .. IMP_UUID)
end

-- Main behaviour tick.  Picks a target, checks distances and
-- combat gating, then performs dash or attack accordingly.
local function Tick()
    if not State.enabled then return end
    if not IsPresent(IMP_UUID) then return end
    if IsDeadOrDown(IMP_UUID) then return end
    if not seenAlive then
        seenAlive = true
        RawPrint("NPC weak imp script armed (present): " .. IMP_UUID)
    end
    local target, dist, players = PickClosestPlayer()
    if not target then
        DebugEvery2s("Imp skip: no player target: " .. IMP_UUID)
        return
    end
    if dist > MAX_ENGAGE_DIST then
        DebugEvery2s(string.format("Imp skip: target too far (dist=%.1f): %s", dist, IMP_UUID))
        return
    end
    local okCid, cidReason = PassesOptionalCombatIdGate(players)
    if not okCid then
        DebugEvery2s("Imp skip: combatId mismatch (" .. tostring(cidReason) .. "): " .. IMP_UUID)
        return
    end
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
    -- Arm after a short delay to allow Osiris DBs to populate
    Ext.Timer.WaitFor(500, Loop)
else
    RawPrint("ERROR: Ext.Timer.WaitFor missing; weak imp script won't tick: " .. IMP_UUID)
end