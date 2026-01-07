-- Behaviour script for the lesser boar‑devil on the Helm bridge.  In
-- the turn‑based logs the boar charges into battle, tusks its foes
-- (devourers and players) and occasionally performs a dash to close
-- distance.  This real‑time script approximates that behaviour.

local State = Ext.Require("Server/State.lua")

local MOD = "Tactics"

-- GUID for the boar devil instance (from the combat log).
local BOAR_UUID = "1650c758-c9c2-d487-387d-22a269fd7918"

-- Spells and abilities used by the boar.  Dash is self‑cast and the
-- tusk spell targets enemies.
local DASH_SPELL   = "Shout_Dash_NPC"
local TUSK_SPELL   = "Target_Tusk_Boar_Weak"

-- Preferred target: the intellect devourer.  If it is dead or absent
-- the boar will attack player characters instead.
local DEVOURER_UUID = "40bb8059-d82e-4aff-8e95-97d47250cca9"

-- Timing constants (milliseconds)
local lastDashMs   = 0
local DASH_COOLDOWN_MS = 6000
local lastAttackMs = 0
local ATTACK_COOLDOWN_MS = 1500
local TICK_MS = 250

-- Distance thresholds
local DASH_DIST       = 12.0
local MAX_ENGAGE_DIST = 30.0

local lastDebugMs    = 0
local DEBUG_COOLDOWN_MS = 2000

local seenAlive = false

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

-- Choose a target: prioritise the devourer if alive, otherwise the
-- closest player character.
local function PickTarget()
    local players = GetPlayers()
    -- If the devourer exists and is alive, target it
    if IsPresent(DEVOURER_UUID) and not IsDeadOrDown(DEVOURER_UUID) then
        return DEVOURER_UUID, Distance(BOAR_UUID, DEVOURER_UUID), players
    end
    -- Otherwise attack the nearest player
    local best, bestD = nil, 9999
    for _, p in ipairs(players) do
        local d = Distance(BOAR_UUID, p)
        if d < bestD then
            best, bestD = p, d
        end
    end
    return best, bestD, players
end

-- Optional combat id gate: ensure we only act when we share a combat
-- id with at least one player (if combat ids are available).
local function PassesOptionalCombatIdGate(players)
    if not Osi.GetCombatId then
        return true, "no_api"
    end
    local okSelf, selfCid = pcall(Osi.GetCombatId, BOAR_UUID)
    if not okSelf then return true, "boar_error" end
    if not selfCid then return true, "boar_nil" end
    local anyPlayerCid = false
    for _, p in ipairs(players) do
        local okP, pcid = pcall(Osi.GetCombatId, p)
        if okP and pcid then
            anyPlayerCid = true
            if pcid == selfCid then
                return true, "match"
            end
        end
    end
    if not anyPlayerCid then return true, "players_nil" end
    return false, "mismatch"
end

local function TryDash(dist, cidReason)
    local now = NowMs()
    if dist < DASH_DIST then return false end
    if now - lastDashMs < DASH_COOLDOWN_MS then return false end
    if not Osi.UseSpell then
        DebugEvery2s("Boar dash skip: Osi.UseSpell missing: " .. BOAR_UUID)
        return false
    end
    Osi.UseSpell(BOAR_UUID, DASH_SPELL, BOAR_UUID)
    lastDashMs = now
    RawPrint(string.format("Boar devil dashed (dist=%.1f,cid=%s): %s", dist, tostring(cidReason), BOAR_UUID))
    return true
end

local function TryAttack(target, dist, cidReason)
    local now = NowMs()
    if now - lastAttackMs < ATTACK_COOLDOWN_MS then return end
    if Osi.UseSpell then
        local ok, err = pcall(Osi.UseSpell, BOAR_UUID, TUSK_SPELL, target, 0, 1)
        if ok then
            lastAttackMs = now
            RawPrint(string.format("Boar devil tusk (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), BOAR_UUID, target))
            return
        end
    end
    -- Fallback to Attack if the spell isn't available
    if Osi.Attack then
        pcall(Osi.Attack, BOAR_UUID, target)
        lastAttackMs = now
        RawPrint(string.format("Boar devil attack fallback (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), BOAR_UUID, target))
    else
        DebugEvery2s("Boar attack skip: no Attack/UseSpell API: " .. BOAR_UUID)
    end
end

local function Tick()
    if not State.enabled then return end
    if not IsPresent(BOAR_UUID) then return end
    if IsDeadOrDown(BOAR_UUID) then return end
    if not seenAlive then
        seenAlive = true
        RawPrint("NPC boar devil script armed (present): " .. BOAR_UUID)
    end
    local target, dist, players = PickTarget()
    if not target then
        DebugEvery2s("Boar skip: no target: " .. BOAR_UUID)
        return
    end
    if dist > MAX_ENGAGE_DIST then
        DebugEvery2s(string.format("Boar skip: target too far (dist=%.1f): %s", dist, BOAR_UUID))
        return
    end
    local okCid, cidReason = PassesOptionalCombatIdGate(players)
    if not okCid then
        DebugEvery2s("Boar skip: combatId mismatch (" .. tostring(cidReason) .. "): " .. BOAR_UUID)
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
    Ext.Timer.WaitFor(500, Loop)
else
    RawPrint("ERROR: Ext.Timer.WaitFor missing; boar devil script won't tick: " .. BOAR_UUID)
end