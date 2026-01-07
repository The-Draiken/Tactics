-- Custom NPC script for a mind flayer encountered on the Helm
-- bridge.  This flayer will focus its tentacles and mind blast
-- abilities on nearby devils (the cambion and boar).  The behaviour
-- mirrors the turn‑based logs: if a devil is within range, cast
-- tentacles frequently and mind blast less often; otherwise resort to
-- melee attacks.

local State = Ext.Require("Server/State.lua")
local MOD = "Tactics"

-- Unique identifier for this mind flayer instance.  Derived from the
-- caster field on the combat log for the Mindflayer_23ac81c1… template.
local UUID = "22a400ec-5f01-4659-82e1-aed0b203c846"

-- Spell identifiers used by the flayer.  The tentacle attack is a
-- single‑target spell, while mind blast is an area zone.  These names
-- come from the original BG3 data and are consistent with the logs.
local SPELL_TENTACLES = "Target_Tentacles_MindFlayer_NoStun"
local SPELL_MINDBLAST = "Zone_TUT_MindBlast_MindFlayer"

-- Devils for the flayer to attack.  These GUIDs correspond to the
-- cambion and boar devil present in the encounter.  The flayer will
-- ignore players while these are alive.
local DEVILS = {
    "ed103005-fd71-457d-ae6c-39654bbd8f2e", -- Cambion
    "1650c758-c9c2-d487-387d-22a269fd7918", -- Boar devil
}

local TICK_MS = 250
local armed = false
local lastTentaclesMs = 0
local lastMindBlastMs = 0
local TENTACLES_CD = 6000
local MINDBLAST_CD  = 12000
local MAX_SPELL_DIST = 18.0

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

local function PickClosestPlayer(caster)
    local players = GetPlayers()
    local best, bestD = PickClosestFromList(caster, players)
    return best, bestD, players
end

-- Optional combat id gate: if possible, require this flayer to be in
-- the same combat as at least one player.  This prevents it from
-- acting outside the player's combat.
local function PassesOptionalCombatIdGate(selfUuid, players)
    if not Osi.GetCombatId then
        return true, "no_api"
    end
    local okSelf, selfCid = pcall(Osi.GetCombatId, selfUuid)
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
    if not anyPlayerCid then return true, "players_nil" end
    return false, "mismatch"
end

local function GetPosition(uuid)
    if Osi.GetPosition then
        local ok, x, y, z = pcall(Osi.GetPosition, uuid)
        if ok and x and y and z then
            return x, y, z
        end
    end
    return nil, nil, nil
end

local function UseZoneAtTarget(caster, zoneSpell, target)
    -- Prefer UseSpellAtPosition when available
    local x, y, z = GetPosition(target)
    if x and y and z and Osi.UseSpellAtPosition then
        Osi.UseSpellAtPosition(caster, zoneSpell, x, y, z)
        return true
    end
    -- Fallback: many zone spells accept a target too
    if Osi.UseSpell then
        Osi.UseSpell(caster, zoneSpell, target)
        return true
    end
    return false
end

local function Tick()
    if not State.enabled then return end
    if not IsPresent(UUID) then return end
    if IsDeadOrDown(UUID) then return end
    if not armed then
        armed = true
        RawPrint("Helm mind flayer armed: " .. UUID)
    end
    local playerTarget, playerDist, players = PickClosestPlayer(UUID)
    local okCid, cidReason = PassesOptionalCombatIdGate(UUID, players)
    if not okCid then
        return
    end
    -- Find the closest devil to attack.  If none are alive the flayer will
    -- instead target players with the same offensive spells it used in
    -- turn‑based combat.  The order of priority is: devils first,
    -- players second.
    local devilTarget, devilDist = PickClosestFromList(UUID, DEVILS)
    local target, dist, isDevil = nil, nil, false
    if devilTarget then
        target = devilTarget
        dist = devilDist
        isDevil = true
    else
        -- No devils alive; fallback to players
        target = playerTarget
        dist = playerDist
        isDevil = false
    end
    if not target then
        -- Nothing to do if we have no target at all
        return
    end
    local now = NowMs()
    if dist <= MAX_SPELL_DIST then
        -- Cast tentacles frequently
        if now - lastTentaclesMs >= TENTACLES_CD and Osi.UseSpell then
            Osi.UseSpell(UUID, SPELL_TENTACLES, target)
            lastTentaclesMs = now
            RawPrint(string.format("Mind flayer cast %s (dist=%.1f,cid=%s): %s -> %s",
                SPELL_TENTACLES, dist, tostring(cidReason), UUID, target))
            return
        end
        -- Cast mind blast less often
        if now - lastMindBlastMs >= MINDBLAST_CD then
            local ok = UseZoneAtTarget(UUID, SPELL_MINDBLAST, target)
            if ok then
                lastMindBlastMs = now
                RawPrint(string.format("Mind flayer cast %s (dist=%.1f,cid=%s): %s @ %s",
                    SPELL_MINDBLAST, dist, tostring(cidReason), UUID, target))
                return
            end
        end
    end
    -- Otherwise attack with a basic melee or ranged attack to keep pressure
    if Osi.Attack then
        pcall(Osi.Attack, UUID, target)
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