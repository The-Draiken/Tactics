
local State = Ext.Require("Server/State.lua")
local MOD = "Tactics"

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
        local rows = Osi.DB_Players:Get(nil) or {{}}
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
        if c and c ~= "" and not IsDeadOrDown(c) then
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

local function PassesOptionalCombatIdGate(selfUuid, players)
    if not Osi.GetCombatId then
        return true, "no_api"
    end

    local okSelf, selfCid = pcall(Osi.GetCombatId, selfUuid)
    if not okSelf then
        return true, "self_error"
    end
    if not selfCid then
        return true, "self_nil"
    end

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

local function GetPosition(uuid)
    if Osi.GetPosition then
        local ok, x,y,z = pcall(Osi.GetPosition, uuid)
        if ok and x and y and z then
            return x,y,z
        end
    end
    return nil,nil,nil
end

local function UseZoneAtTarget(caster, zoneSpell, target)
    -- Prefer UseSpellAtPosition when available
    local x,y,z = GetPosition(target)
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

local UUID = "S_TUT_Helm_MindFlayer_002_4e418e0f-5797-44d7-8835-7fe51c03b874"
local SPELL_TENTACLES = "Target_Tentacles_MindFlayer_NoStun"
local SPELL_MINDBLAST = "Zone_TUT_MindBlast_MindFlayer"

local DEVILS = {
    "S_TUT_Helm_Devil_005_ed103005-fd71-457d-ae6c-39654bbd8f2e",
    "S_TUT_Helm_BackUpCambion_004_3bd5eef2-6ff4-4335-be6c-719cd25170b1"
}

local TICK_MS = 250
local armed = false
local lastTentaclesMs = 0
local lastMindBlastMs = 0
local TENTACLES_CD = 6000
local MINDBLAST_CD = 12000
local MAX_SPELL_DIST = 18.0

local function Tick()
    if not State.enabled then return end
    if not IsPresent(UUID) then return end
    if IsDeadOrDown(UUID) then return end

    if not armed then
        armed = true
        RawPrint("Helm MindFlayer armed: " .. UUID)
    end

    local playerTarget, playerDist, players = PickClosestPlayer(UUID)
    local okCid, cidReason = PassesOptionalCombatIdGate(UUID, players)
    if not okCid then
        return
    end

    -- First try to find a devil (cambion, boar etc.) to attack.  If none
    -- are alive, fall back to a player target.  We reuse the existing
    -- PickClosestPlayer helper for player targets.
    local devilTarget, devilDist = PickClosestFromList(UUID, DEVILS)
    local target, dist, isDevil = devilTarget, devilDist, true
    if not devilTarget then
        -- No devils remain; attack the nearest player instead
        target, dist = playerTarget, playerDist
        isDevil = false
    end

    if not target then
        -- nothing to do
        return
    end

    -- If the target is within spell range, use mind blast/tentacles on
    -- cooldown.  The same spells are used on both devils and players.
    local now = NowMs()
    if dist <= MAX_SPELL_DIST then
        if now - lastTentaclesMs >= TENTACLES_CD and Osi.UseSpell then
            Osi.UseSpell(UUID, SPELL_TENTACLES, target)
            lastTentaclesMs = now
            RawPrint(string.format("Helm MindFlayer cast %s (dist=%.1f,cid=%s): %s -> %s",
                SPELL_TENTACLES, dist, tostring(cidReason), UUID, target))
            return
        end

        if now - lastMindBlastMs >= MINDBLAST_CD then
            local ok = UseZoneAtTarget(UUID, SPELL_MINDBLAST, target)
            if ok then
                lastMindBlastMs = now
                RawPrint(string.format("Helm MindFlayer cast %s (dist=%.1f,cid=%s): %s @ %s",
                    SPELL_MINDBLAST, dist, tostring(cidReason), UUID, target))
                return
            end
        end
    end

    -- Otherwise: just attack with a basic attack to keep pressure.  This
    -- works for both devils and player targets.
    if Osi.Attack and target then
        Osi.Attack(UUID, target)
        return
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
