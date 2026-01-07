local Util = Ext.Require("Server/Util.lua")
local State = Ext.Require("Server/State.lua")
local M = {}

local TICK_MS = 500

local IDS = {
    CAMBION_SCOUT = "S_TUT_Helm_BackUpCambion_003_3016cd9a-5767-4148-8292-cb057d30c0ed",
    ZHALK = "S_TUT_Helm_Devil_005_ed103005-fd71-457d-ae6c-39654bbd8f2e",
    MINDFLAYER = "S_TUT_Helm_MindFlayer_22a400ec-5f01-4659-82e1-aed0b203c846",
    DEV_000 = "S_TUT_Lab_IntellectDevourer_000_71ce6077-17d0-41e6-aa4b-3cd32b51366c",
    DEV_001 = "S_TUT_Lab_IntellectDevourer_001_dab4da85-ddd7-4c74-82ab-5131c44c9447",
    DEV_002 = "S_TUT_Lab_IntellectDevourer_002_8575c6b8-6e23-4782-9d6d-ee207e652d13",
    DEV_004 = "S_TUT_Lab_IntellectDevourer_004_40bb8059-d82e-4aff-8e95-97d47250cca9",
    IMP_000 = "S_TUT_Helm_Devil_000_1650c758-c9c2-d487-387d-22a269fd7918",
    IMP_001 = "S_TUT_Helm_Devil_001_8262153a-b469-d119-2041-8316e0648ae0",
    IMP_003 = "S_TUT_Helm_Devil_003_139971a8-86c5-4ee9-b201-18da4a2cb0ed",
}

local DEVOURERS = { IDS.DEV_000, IDS.DEV_001, IDS.DEV_002, IDS.DEV_004 }
local HELM_IMPS = { IDS.IMP_000, IDS.IMP_001, IDS.IMP_003 }

local cdMindBlast, cdTentacles, cdCambion, cdZhalk, cdDevClaws, cdImp = {}, {}, {}, {}, {}, {}

local function present()
    return Util.Exists(IDS.MINDFLAYER) or Util.Exists(IDS.CAMBION_SCOUT) or Util.Exists(IDS.ZHALK)
end

local function firstAlive(list)
    for _, u in ipairs(list) do
        if Util.IsAlive(u) then return u end
    end
    return nil
end

local function tick()
    if not present() then
        Ext.Timer.WaitFor(1000, tick)
        return
    end

    local nowMs = Util.NowMs()
    if not State.enabled then
        Ext.Timer.WaitFor(TICK_MS, tick)
        return
    end

    if Util.IsAlive(IDS.CAMBION_SCOUT) then
        local t = Util.IsAlive(IDS.MINDFLAYER) and IDS.MINDFLAYER or firstAlive(DEVOURERS)
        if t then
            Util.TryTargetAbility(State, IDS.CAMBION_SCOUT, t, "Target_MainHandAttack", nowMs, cdCambion, 900, "Cambion attack")
        end
    end

    if Util.IsAlive(IDS.ZHALK) and Util.IsAlive(IDS.MINDFLAYER) then
        Util.TryTargetAbility(State, IDS.ZHALK, IDS.MINDFLAYER, "Target_MainHandAttack", nowMs, cdZhalk, 900, "Zhalk attack")
    end

    if Util.IsAlive(IDS.MINDFLAYER) then
        local mt = Util.IsAlive(IDS.CAMBION_SCOUT) and IDS.CAMBION_SCOUT or (Util.IsAlive(IDS.ZHALK) and IDS.ZHALK or nil)
        if mt then
            local did = Util.TryTargetAbility(State, IDS.MINDFLAYER, mt, "Zone_TUT_MindBlast_MindFlayer", nowMs, cdMindBlast, 12000, "Mind Blast")
            if not did then
                Util.TryTargetAbility(State, IDS.MINDFLAYER, mt, "Target_Tentacles_MindFlayer_NoStun", nowMs, cdTentacles, 3500, "Tentacles")
                Util.TryTargetAbility(State, IDS.MINDFLAYER, mt, "Target_Tentacles_MindFlayer", nowMs, cdTentacles, 3500, "Tentacles")
                Util.TryTargetAbility(State, IDS.MINDFLAYER, mt, "Target_Tentacles", nowMs, cdTentacles, 3500, "Tentacles")
            end
        end
    end

    if Util.IsAlive(IDS.CAMBION_SCOUT) then
        for _, dev in ipairs(DEVOURERS) do
            if Util.IsAlive(dev) then
                Util.TryTargetAbility(State, dev, IDS.CAMBION_SCOUT, "Target_Claws_IntellectDevourer", nowMs, cdDevClaws, 1200, nil)
            end
        end
    end

    local players = Util.GetPlayers()
    if #players > 0 then
        for _, imp in ipairs(HELM_IMPS) do
            if Util.IsAlive(imp) then
                local pt = firstAlive(players)
                if pt then
                    Util.TryTargetAbility(State, imp, pt, "Projectile_Generic_Imp", nowMs, cdImp, 2500, nil)
                    Util.TryTargetAbility(State, imp, pt, "Target_MainHandAttack", nowMs, cdImp, 900, nil)
                end
            end
        end
    end

    Ext.Timer.WaitFor(TICK_MS, tick)
end

function M.Start()
    Ext.Timer.WaitFor(1000, tick)
end

return M
