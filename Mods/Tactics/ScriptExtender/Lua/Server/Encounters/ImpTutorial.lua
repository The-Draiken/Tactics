local Util = Ext.Require("Server/Util.lua")
local State = Ext.Require("Server/State.lua")
local M = {}

local TICK_MS = 500
local DASH_DIST = 20.0
local DASH_CD_MS = 6000
local FIREBOLT_CD_MS = 2500
local MELEE_CD_MS = 900

local IMP_MELEE = {
    "S_FirstFight_Imp_Melee_01_07f1512b-efe9-4eb8-8ade-783435e9d7c9",
    "S_FirstFight_Imp_Melee_02_5c5bd50b-147e-42e5-93cb-59a754df91ec",
    "S_FirstFight_Imp_Melee_003_4e457b82-2f15-4909-a0a5-a8a4c2e78376",
}
local IMP_RANGED = {
    "S_FirstFight_Imp_Ranged_003_1884de70-734b-48f8-8eb3-d89f06105e6e",
    "S_FirstFight_Imp_Ranged_01_38d1ce2f-4f19-4266-971d-61f08bc1a895",
}

local cdDash, cdFire, cdMelee = {}, {}, {}
local active = true

local function allGone(list)
    for _, u in ipairs(list) do
        if Util.Exists(u) then return false end
    end
    return true
end

local function allDead(list)
    for _, u in ipairs(list) do
        if Util.IsAlive(u) then return false end
    end
    return true
end

local function tick()
    if not active then return end

    if (allGone(IMP_MELEE) and allGone(IMP_RANGED)) or (allDead(IMP_MELEE) and allDead(IMP_RANGED)) then
        active = false
        Util.Log("ImpTutorial complete - stopping tick.")
        return
    end

    local nowMs = Util.NowMs()
    if not State.enabled then
        Ext.Timer.WaitFor(TICK_MS, tick)
        return
    end

    local players = Util.GetPlayers()
    if #players == 0 then
        Ext.Timer.WaitFor(TICK_MS, tick)
        return
    end

    for _, imp in ipairs(IMP_MELEE) do
        if Util.IsAlive(imp) then
            local target, dist = Util.PickClosestTarget(imp, players)
            if target then
                if dist and dist > DASH_DIST then
                    Util.TryTargetAbility(State, imp, imp, "Shout_Dash_NPC", nowMs, cdDash, DASH_CD_MS, "Melee imp dash")
                end
                Util.TryTargetAbility(State, imp, target, "Target_MainHandAttack", nowMs, cdMelee, MELEE_CD_MS, nil)
            end
        end
    end

    for _, imp in ipairs(IMP_RANGED) do
        if Util.IsAlive(imp) then
            local target, dist = Util.PickClosestTarget(imp, players)
            if target then
                local did = Util.TryTargetAbility(State, imp, target, "Projectile_Generic_Imp", nowMs, cdFire, FIREBOLT_CD_MS, "Ranged imp cast")
                if not did and dist and dist < 3.0 then
                    Util.TryTargetAbility(State, imp, target, "Target_MainHandAttack", nowMs, cdMelee, MELEE_CD_MS, nil)
                end
            end
        end
    end

    Ext.Timer.WaitFor(TICK_MS, tick)
end

function M.Start()
    if not active then return end
    Ext.Timer.WaitFor(TICK_MS, tick)
end

return M
