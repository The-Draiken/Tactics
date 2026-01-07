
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

local function IsDeadOrDown(uuid)
    if not uuid or uuid == "" then return true end
    local ok, dead = pcall(Osi.IsDead, uuid)
    if ok and dead == 1 then return true end
    local ok2, down = pcall(Osi.HasActiveStatus, uuid, "DOWNED")
    if ok2 and down == 1 then return true end
    return false
end

local function GetPosition(uuid)
    local ok, x,y,z = pcall(Osi.GetPosition, uuid)
    if not ok then return nil end
    return x,y,z
end

local function Dist(a,b)
    if not a or not b then return 1e9 end
    local dx=a[1]-b[1]; local dy=a[2]-b[2]; local dz=a[3]-b[3]
    return math.sqrt(dx*dx+dy*dy+dz*dz)
end

local DEV_UUIDS = {
    "S_TUT_Lab_IntellectDevourer_002_8575c6b8-6e23-4782-9d6d-ee207e652d13",
}

-- Prefer attacking cambions/devils if close; otherwise party.
local PREFER_TARGET_PREFIXES = {
    "S_TUT_Helm_Devil_",      -- Zhalk
    "S_TUT_Helm_BackUpCambion",
    "S_TUT_Helm_Cambion",
}

local TICK_MS = 500
local ACTION_MIN_MS = 1500
local MAX_RANGE = 18.0

local lastActionMs = {}

local function GetPartyPlayers()
    local players = {}
    if Osi.DB_Players and Osi.DB_Players.Get then
        local rows = Osi.DB_Players:Get(nil)
        if rows then
            for _,r in ipairs(rows) do
                local u=r[1]
                if u and u ~= "" and not IsDeadOrDown(u) then
                    players[#players+1]=u
                end
            end
        end
    end
    if #players==0 and Osi.GetHostCharacter then
        local host=Osi.GetHostCharacter()
        if host and host~="" and not IsDeadOrDown(host) then players[#players+1]=host end
    end
    return players
end

local function FindPreferredTarget(caster)
    local casterPos = {GetPosition(caster)}
    if not casterPos[1] then return nil, nil end

    -- Scan some likely targets by querying around combat: fallback to party list + known bosses (if present)
    local candidates = {}
    -- Add party
    for _,p in ipairs(GetPartyPlayers()) do candidates[#candidates+1]=p end
    -- Add known boss IDs if present
    local known = {
        "S_TUT_Helm_Devil_005_ed103005-fd71-457d-ae6c-39654bbd8f2e", -- Zhalk (common)
        "S_TUT_Helm_BackUpCambion_004_3bd5eef2-6ff4-4335-be6c-719cd25170b1",
        "S_TUT_Helm_BackUpCambion_003_3016cd9a-5767-4148-8292-cb057d30c0ed",
    }
    for _,k in ipairs(known) do
        if not IsDeadOrDown(k) then candidates[#candidates+1]=k end
    end

    local best=nil
    local bestD=1e9
    for _,t in ipairs(candidates) do
        if t ~= caster and not IsDeadOrDown(t) then
            local tPos={GetPosition(t)}
            if tPos[1] then
                local d=Dist(casterPos,tPos)
                if d < bestD then
                    best=t; bestD=d
                end
            end
        end
    end

    -- If any preferred (cambion/devil) is within 12m, pick the closest preferred instead of party
    local bestPref=nil
    local bestPrefD=1e9
    for _,t in ipairs(candidates) do
        if t and not IsDeadOrDown(t) then
            for _,pref in ipairs(PREFER_TARGET_PREFIXES) do
                if string.sub(t,1,#pref)==pref then
                    local tPos={GetPosition(t)}
                    if tPos[1] then
                        local d=Dist(casterPos,tPos)
                        if d < bestPrefD then bestPref=t; bestPrefD=d end
                    end
                end
            end
        end
    end
    if bestPref and bestPrefD <= 12.0 then
        return bestPref, bestPrefD
    end
    return best, bestD
end

local function TickOne(uuid)
    if not State or not State.tacticsEnabled then return end
    if IsDeadOrDown(uuid) then return end

    local now=NowMs()
    local last=lastActionMs[uuid] or 0
    if now - last < ACTION_MIN_MS then return end

    local target, dist = FindPreferredTarget(uuid)
    if not target then
        RawPrint("Devourer skip: no target "..uuid)
        return
    end
    if dist and dist > MAX_RANGE then
        RawPrint(string.format("Devourer skip: target too far (dist=%.1f) %s", dist, uuid))
        return
    end

    -- Try claw attack
    if Osi.UseSpell then
        pcall(Osi.UseSpell, uuid, "Target_Claws_IntellectDevourer", target, 0, 1)
        lastActionMs[uuid]=now
        RawPrint(string.format("Devourer claw: %s -> %s", uuid, target))
    else
        -- Fallback to attack
        pcall(Osi.Attack, uuid, target)
        lastActionMs[uuid]=now
        RawPrint(string.format("Devourer attack: %s -> %s", uuid, target))
    end
end

local function Tick()
    for _,u in ipairs(DEV_UUIDS) do
        TickOne(u)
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
    RawPrint("Helm devourer script armed (DEV_UUIDS="..tostring(#DEV_UUIDS)..")")
end
