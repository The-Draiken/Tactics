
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

local UUID = "S_TUT_Helm_BackUpCambion_004_3bd5eef2-6ff4-4335-be6c-719cd25170b1"
local MINDFLAYERS = {
    "S_TUT_Helm_MindFlayer_002_4e418e0f-5797-44d7-8835-7fe51c03b874"
}

local TICK_MS = 250
local armed = false
local lastAttackMs = 0
local ATTACK_CD = 1200

-- Party attack constraints
local PARTY_DIST_GATE = 5.0

local function AnyMindflayerAlive()
    for _, mf in ipairs(MINDFLAYERS) do
        if mf and mf ~= "" and IsPresent(mf) and not IsDeadOrDown(mf) then
            return true
        end
    end
    return false
end

local function Tick()
    if not State.enabled then return end
    if not IsPresent(UUID) then return end
    if IsDeadOrDown(UUID) then return end

    if not armed then
        armed = true
        RawPrint("Helm devil/cambion armed: " .. UUID)
    end

    local players = GetPlayers()
    local okCid, cidReason = PassesOptionalCombatIdGate(UUID, players)
    if not okCid then
        return
    end

    local mindflayerAlive = AnyMindflayerAlive()
    if mindflayerAlive then
        -- Attack mind flayer(s), not party.
        local mfTarget, mfDist = PickClosestFromList(UUID, MINDFLAYERS)
        if mfTarget then
            if Osi.Attack then
                local now = NowMs()
                if now - lastAttackMs >= ATTACK_CD then
                    Osi.Attack(UUID, mfTarget)
                    lastAttackMs = now
                    RawPrint(string.format("Helm devil attack MF (dist=%.1f,cid=%s): %s -> %s", mfDist, tostring(cidReason), UUID, mfTarget))
                end
            end
        end
        return
    end

    -- If no mind flayers alive: ONLY attack party if within 5m of closest player.
    local pTarget, pDist, players2 = PickClosestPlayer(UUID)
    if not pTarget then return end
    if pDist > PARTY_DIST_GATE then
        -- Do nothing; gives the player a way to avoid them.
        return
    end

    if Osi.Attack then
        local now = NowMs()
        if now - lastAttackMs >= ATTACK_CD then
            Osi.Attack(UUID, pTarget)
            lastAttackMs = now
            RawPrint(string.format("Helm devil attack party (dist=%.1f,cid=%s): %s -> %s", pDist, tostring(cidReason), UUID, pTarget))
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
