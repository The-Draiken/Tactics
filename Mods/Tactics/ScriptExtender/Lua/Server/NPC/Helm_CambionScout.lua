-- Custom NPC script for the backup cambion scout that appears on the
-- Helm bridge during the later waves.  In the turn‑based combat logs
-- this cambion wielded a variety of spells including Ensnaring
-- Strike and Fire Bolt in addition to its regular melee attacks.  It
-- also demonstrated the ability to fly/dash when far from its
-- target.  This script replicates that behaviour in real‑time by
-- prioritising those spells on cooldown and falling back to melee
-- attacks.  When no devils or mind flayers remain, the cambion
-- switches to hunting the player characters.

local State = Ext.Require("Server/State.lua")

local MOD = "Tactics"

-- Unique identifier for this backup cambion.  Extracted from the
-- HelmBridge encounter definition: the scout is placed with this
-- GUID (without the S_ prefix).
local UUID = "3016cd9a-5767-4148-8292-cb057d30c0ed"

-- Spell identifiers used by the cambion.
local MAINHAND_SPELL = "Target_MainHandAttack"
local ENSNARE_SPELL  = "Projectile_EnsnaringStrike_Container"
local FIREBOLT_SPELL = "Projectile_FireBolt"
local DASH_SPELL     = "Shout_Dash_NPC" -- approximate flight/dash

-- Priority targets (devils, mind flayer, etc.).  The cambion will
-- focus these creatures first.  When none are alive it will attack
-- the player characters instead.
local PRIORITY_TARGETS = {
    "40bb8059-d82e-4aff-8e95-97d47250cca9", -- Intellect Devourer (004)
    "22a400ec-5f01-4659-82e1-aed0b203c846", -- Mind Flayer (003)
    "1650c758-c9c2-d487-387d-22a269fd7918", -- Boar devil
    "ed103005-fd71-457d-ae6c-39654bbd8f2e", -- Commander Zhalk (cambion boss)
    "a73bd45a-99b6-4486-a280-846ddd586b78", -- Weak imp (optional)
}

-- Timing configuration (in milliseconds)
local lastEnsnareMs  = 0
local ENSNARE_COOLDOWN_MS  = 12000
local lastFireboltMs = 0
local FIREBOLT_COOLDOWN_MS = 6000
local lastAttackMs   = 0
local ATTACK_COOLDOWN_MS   = 900
local lastDashMs     = 0
local DASH_COOLDOWN_MS     = 6000

-- Distance thresholds
local FLIGHT_DIST       = 7.0    -- dash when beyond this distance
local MAX_ENGAGE_DIST   = 30.0   -- skip when target too far
local MAX_SPELL_DIST    = 18.0   -- maximum range for spells

-- Ticking cadence
local TICK_MS = 250
local armed = false

-- Helper to print debug messages with a consistent prefix
local function RawPrint(msg)
    if Ext and Ext.Utils and Ext.Utils.Print then
        Ext.Utils.Print(string.format("[%s] %s", MOD, msg))
    end
end

-- Get a monotonic timestamp in milliseconds
local function NowMs()
    if Ext and Ext.Utils and Ext.Utils.MonotonicTime then
        return Ext.Utils.MonotonicTime()
    end
    if Ext and Ext.Utils and Ext.Utils.GetTime then
        return math.floor(Ext.Utils.GetTime() * 1000)
    end
    return 0
end

-- Determine if an entity exists in the world.  We check IsDead to
-- avoid nil values when the UUID isn't spawned yet.
local function IsPresent(uuid)
    if not uuid or uuid == "" then return false end
    if not Osi or not Osi.IsDead then return false end
    local ok, res = pcall(Osi.IsDead, uuid)
    if not ok then return false end
    return res ~= nil
end

-- Check if a target is dead or downed (incapacitated).  Returns true
-- for invalid or dead targets.
local function IsDeadOrDown(uuid)
    if not uuid or uuid == "" then return true end
    if Osi.IsDead and Osi.IsDead(uuid) == 1 then return true end
    if Osi.HasActiveStatus and Osi.HasActiveStatus(uuid, "DOWNED") == 1 then return true end
    return false
end

-- Retrieve a list of alive player character GUIDs.  This is used as
-- a fallback when no priority targets remain.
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

-- Compute distance between two actors using Osi.GetDistanceTo.
local function Distance(a, b)
    if not a or not b then return 9999 end
    if Osi.GetDistanceTo then
        local ok, d = pcall(Osi.GetDistanceTo, a, b)
        if ok and type(d) == "number" then return d end
    end
    return 9999
end

-- Pick the closest target from a list of candidate UUIDs.  Dead or
-- missing candidates are ignored.  Returns (bestTarget, distance).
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
-- Returns the chosen target, its distance, and the list of players
-- used for combat ID gating.
local function PickTarget()
    local candidates = {}
    -- Add alive priority targets first
    for _, id in ipairs(PRIORITY_TARGETS) do
        if id and id ~= "" and IsPresent(id) and not IsDeadOrDown(id) then
            candidates[#candidates+1] = id
        end
    end
    -- Fallback to player characters when no priority targets
    local players = GetPlayers()
    if #candidates == 0 then
        for _, p in ipairs(players) do
            candidates[#candidates+1] = p
        end
    end
    local target, dist = PickClosestFromList(UUID, candidates)
    return target, dist, players
end

-- Optional combat‑id gate: ensures the cambion only acts when it
-- shares a combat ID with at least one player.  This prevents it
-- from attacking outside the player's active combat.  If combat ID
-- APIs are unavailable the check always passes.
local function PassesOptionalCombatIdGate(players)
    if not Osi.GetCombatId then
        return true, "no_api"
    end
    local okSelf, selfCid = pcall(Osi.GetCombatId, UUID)
    if not okSelf then return true, "self_error" end
    if not selfCid then return true, "self_nil" end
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
    if not anyPlayerCid then
        return true, "players_nil"
    end
    return false, "mismatch"
end

-- Attempt to dash (fly) toward the target when far away.  Returns
-- true if a dash was executed.  Dash is self‑cast.
local function TryDash(dist, cidReason)
    local now = NowMs()
    if dist < FLIGHT_DIST then return false end
    if now - lastDashMs < DASH_COOLDOWN_MS then return false end
    if not Osi.UseSpell then return false end
    Osi.UseSpell(UUID, DASH_SPELL, UUID)
    lastDashMs = now
    RawPrint(string.format("Cambion dash (dist=%.1f,cid=%s): %s", dist, tostring(cidReason), UUID))
    return true
end

-- Cast Ensnaring Strike at the target if available and in range.
local function TryEnsnare(target, dist, cidReason)
    local now = NowMs()
    if now - lastEnsnareMs < ENSNARE_COOLDOWN_MS then return false end
    if dist > MAX_SPELL_DIST then return false end
    if not Osi.UseSpell then return false end
    local ok, err = pcall(Osi.UseSpell, UUID, ENSNARE_SPELL, target, 0, 1)
    if ok then
        lastEnsnareMs = now
        RawPrint(string.format("Cambion ensnare (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), UUID, target))
        return true
    end
    return false
end

-- Cast Fire Bolt at the target if available and in range.
local function TryFirebolt(target, dist, cidReason)
    local now = NowMs()
    if now - lastFireboltMs < FIREBOLT_COOLDOWN_MS then return false end
    if dist > MAX_SPELL_DIST then return false end
    if not Osi.UseSpell then return false end
    local ok, err = pcall(Osi.UseSpell, UUID, FIREBOLT_SPELL, target, 0, 1)
    if ok then
        lastFireboltMs = now
        RawPrint(string.format("Cambion firebolt (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), UUID, target))
        return true
    end
    return false
end

-- Perform a melee (main‑hand) attack on the target.
local function TryAttack(target, dist, cidReason)
    local now = NowMs()
    if now - lastAttackMs < ATTACK_COOLDOWN_MS then return false end
    -- UseSpell allows us to specify the main‑hand attack for consistency
    if Osi.UseSpell then
        local ok, err = pcall(Osi.UseSpell, UUID, MAINHAND_SPELL, target, 0, 1)
        if ok then
            lastAttackMs = now
            RawPrint(string.format("Cambion attack (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), UUID, target))
            return true
        end
    end
    -- Fallback to Osi.Attack if UseSpell is unavailable
    if Osi.Attack then
        pcall(Osi.Attack, UUID, target)
        lastAttackMs = now
        RawPrint(string.format("Cambion attack fallback (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), UUID, target))
        return true
    end
    return false
end

-- Main behaviour tick.  Choose a target, dash if far, cast spells
-- according to cooldowns, and fall back to melee attacks.  All
-- operations respect the optional combat ID gate to avoid acting
-- outside of player combat.
local function Tick()
    if not State.enabled then return end
    if not IsPresent(UUID) then return end
    if IsDeadOrDown(UUID) then return end
    if not armed then
        armed = true
        RawPrint("Helm cambion scout armed: " .. UUID)
    end
    -- Determine the target and the player list for combat ID gating
    local target, dist, players = PickTarget()
    if not target then return end
    if dist > MAX_ENGAGE_DIST then
        -- Too far; do nothing this tick
        return
    end
    local okCid, cidReason = PassesOptionalCombatIdGate(players)
    if not okCid then
        return
    end
    -- If far, dash toward the target.  Dash will consume the tick.
    if TryDash(dist, cidReason) then return end
    -- Attempt to cast spells in order of priority
    if TryEnsnare(target, dist, cidReason) then return end
    if TryFirebolt(target, dist, cidReason) then return end
    -- Otherwise, perform a melee attack
    TryAttack(target, dist, cidReason)
end

-- Recurring loop that calls Tick() on a fixed cadence
local function Loop()
    Tick()
    if Ext and Ext.Timer and Ext.Timer.WaitFor then
        Ext.Timer.WaitFor(TICK_MS, Loop)
    end
end

-- Arm the loop shortly after the script is loaded.  If the timer API
-- is unavailable we log an error.
if Ext and Ext.Timer and Ext.Timer.WaitFor then
    Ext.Timer.WaitFor(500, Loop)
else
    RawPrint("ERROR: Ext.Timer.WaitFor missing; cambion scout script won't tick: " .. UUID)
end