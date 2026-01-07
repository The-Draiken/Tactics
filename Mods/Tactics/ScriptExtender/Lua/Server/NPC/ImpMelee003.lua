
local State = Ext.Require("Server/State.lua")

local MOD = "Tactics"
local IMP_UUID = "S_FirstFight_Imp_Melee_003_4e457b82-2f15-4909-a0a5-a8a4c2e78376"
local DASH_SPELL = "Shout_Dash_NPC"

local lastDashMs = 0
local DASH_COOLDOWN_MS = 6000
local lastAttackMs = 0
local ATTACK_COOLDOWN_MS = 1200
local TICK_MS = 250

local seenAlive = false
local lastDebugMs = 0
local DEBUG_COOLDOWN_MS = 2000

local DASH_DIST = 18.0
local MAX_ENGAGE_DIST = 40.0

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

local function TryDash(dist, cidReason)
    local now = NowMs()
    if now - lastDashMs < DASH_COOLDOWN_MS then
        return false
    end
    if not Osi.UseSpell then
        DebugEvery2s("Dash skip: Osi.UseSpell missing: " .. IMP_UUID)
        return false
    end
    -- Dash is self-cast in BG3
    Osi.UseSpell(IMP_UUID, DASH_SPELL, IMP_UUID)
    lastDashMs = now
    RawPrint(string.format("Melee imp dashed (dist=%.1f,cid=%s): %s", dist, tostring(cidReason), IMP_UUID))
    return true
end

local function TryAttack(target, dist, cidReason)
    local now = NowMs()
    if now - lastAttackMs < ATTACK_COOLDOWN_MS then
        return
    end

    -- Prefer direct Attack if available
    if Osi.Attack then
        Osi.Attack(IMP_UUID, target)
        lastAttackMs = now
        RawPrint(string.format("Melee imp attack (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), IMP_UUID, target))
        return
    end

    -- Fallback: try generic target spell (may not exist; kept as last resort)
    if Osi.UseSpell then
        Osi.UseSpell(IMP_UUID, "Target_MainHandAttack", target)
        lastAttackMs = now
        RawPrint(string.format("Melee imp attack fallback spell (dist=%.1f,cid=%s): %s -> %s", dist, tostring(cidReason), IMP_UUID, target))
        return
    end

    DebugEvery2s("Attack skip: no Attack/UseSpell API: " .. IMP_UUID)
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
        RawPrint("NPC melee imp script armed (present): " .. IMP_UUID)
    end

    if IsDeadOrDown(IMP_UUID) then
        return
    end

    local target, dist, players = PickClosestTarget(IMP_UUID)
    if not target then
        DebugEvery2s("Melee skip: no player target: " .. IMP_UUID)
        return
    end

    local okCid, cidReason = PassesOptionalCombatIdGate(players)
    if not okCid then
        DebugEvery2s("Melee skip: combatId mismatch (" .. tostring(cidReason) .. "): " .. IMP_UUID)
        return
    end

    if dist > MAX_ENGAGE_DIST then
        DebugEvery2s(string.format("Melee skip: target too far to engage (dist=%.1f): %s", dist, IMP_UUID))
        return
    end

    if dist >= DASH_DIST then
        local dashed = TryDash(dist, cidReason)
        if dashed then
            return
        end
    end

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
    RawPrint("ERROR: Ext.Timer.WaitFor missing; NPC script won't tick: " .. IMP_UUID)
end
