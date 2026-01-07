
local State = Ext.Require("Server/State.lua")

local MOD = "Tactics"
local IMP_UUID = "S_FirstFight_Imp_Ranged_003_1884de70-734b-48f8-8eb3-d89f06105e6e"
local SPELL = "Projectile_Generic_Imp"

local lastCastMs = 0
local CAST_COOLDOWN_MS = 2000
local TICK_MS = 250
local seenAlive = false
local lastDebugMs = 0
local DEBUG_COOLDOWN_MS = 2000
local MAX_CAST_DIST = 35.0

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

local function PickClosestTarget(caster)
    local players = GetPlayers()
    local best, bestD = nil, 9999
    for _, p in ipairs(players) do
        local d = Distance(caster, p)
        if d < bestD then
            best, bestD = p, d
        end
    end
    return best, bestD, players
end

-- Optional combat-id gate:
-- If GetCombatId exists AND returns a non-nil id for the imp, AND at least one player has a non-nil combat id,
-- we require that at least one player shares the same combat id.
-- If combat ids are unavailable/unreliable (nil), we FALL BACK to distance-only gating.
local function PassesOptionalCombatIdGate(players)
    if not Osi.GetCombatId then
        return true, "no_api"
    end

    local okImp, impCid = pcall(Osi.GetCombatId, IMP_UUID)
    if not okImp then
        return true, "imp_error"
    end
    if not impCid then
        return true, "imp_nil"
    end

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

    if not anyPlayerCid then
        return true, "players_nil"
    end

    return false, "mismatch"
end

local function DebugEvery2s(msg)
    local now = NowMs()
    if now - lastDebugMs >= DEBUG_COOLDOWN_MS then
        lastDebugMs = now
        RawPrint(msg)
    end
end

local function Tick()
    if not State.enabled then
        return
    end

    if not IsPresent(IMP_UUID) then
        return
    end

    if not seenAlive then
        seenAlive = true
        RawPrint("NPC imp script armed (present): " .. IMP_UUID)
    end

    if IsDeadOrDown(IMP_UUID) then
        return
    end

    local target, dist, players = PickClosestTarget(IMP_UUID)
    if not target then
        DebugEvery2s("Cast skip: no player target: " .. IMP_UUID)
        return
    end

    local okCid, cidReason = PassesOptionalCombatIdGate(players)
    if not okCid then
        DebugEvery2s("Cast skip: combatId mismatch (" .. tostring(cidReason) .. "): " .. IMP_UUID)
        return
    end

    if dist > MAX_CAST_DIST then
        DebugEvery2s(string.format("Cast skip: target too far (dist=%.1f): %s", dist, IMP_UUID))
        return
    end

    local now = NowMs()
    if now - lastCastMs < CAST_COOLDOWN_MS then
        return
    end

    if Osi.UseSpell then
        Osi.UseSpell(IMP_UUID, SPELL, target)
        lastCastMs = now
        RawPrint(string.format("Ranged imp cast %s (dist=%.1f,cid=%s): %s -> %s",
            SPELL, dist, tostring(cidReason), IMP_UUID, target))
    else
        RawPrint("ERROR: Osi.UseSpell missing (can't cast): " .. IMP_UUID)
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
else
    RawPrint("ERROR: Ext.Timer.WaitFor missing; NPC script won't tick: " .. IMP_UUID)
end
