-- Tactics/Server/Util.lua
local M = {}

local function _fmt(fmt, ...)
    local ok, msg = pcall(string.format, fmt, ...)
    if ok then return msg end
    return tostring(fmt)
end

function M.Log(fmt, ...)
    if Ext and Ext.Utils and Ext.Utils.Print then
        Ext.Utils.Print("[Tactics] " .. _fmt(fmt, ...))
    end
end

function M.NowMs()
    local t = (Ext and Ext.Utils and Ext.Utils.MonotonicTime) and Ext.Utils.MonotonicTime() or 0
    if t < 1000000 then t = t * 1000.0 end
    return math.floor(t)
end

function M.Exists(uuid)
    if not uuid or uuid == "" then return false end
    if not Osi or type(Osi.Exists) ~= "function" then return false end
    return Osi.Exists(uuid) == 1
end

function M.IsAlive(uuid)
    if not M.Exists(uuid) then return false end
    if Osi and type(Osi.IsDead) == "function" then
        return Osi.IsDead(uuid) == 0
    end
    return true
end

function M.Distance(a, b)
    if not a or not b then return 9999 end
    if Osi and type(Osi.GetDistanceTo) == "function" then
        local d = Osi.GetDistanceTo(a, b)
        if type(d) == "number" then return d end
    end
    return 9999
end

function M.GetPlayers()
    local players = {}
    if not Osi or not Osi.DB_Players or type(Osi.DB_Players.Get) ~= "function" then
        return players
    end
    local ok, rows = pcall(function() return Osi.DB_Players:Get(nil) end)
    if not ok or type(rows) ~= "table" then return players end
    for _, row in ipairs(rows) do
        local uuid = row[1]
        if uuid and uuid ~= "" and M.IsAlive(uuid) then
            players[#players+1] = uuid
        end
    end
    return players
end

function M.PickClosestTarget(attacker, candidates)
    local best, bestD = nil, 999999
    for _, t in ipairs(candidates) do
        if M.IsAlive(t) then
            local d = M.Distance(attacker, t)
            if d < bestD then
                best, bestD = t, d
            end
        end
    end
    return best, bestD
end

function M.CooldownReady(map, key, nowMs, cdMs)
    local nextT = map[key]
    if not nextT or nowMs >= nextT then
        map[key] = nowMs + cdMs
        return true
    end
    return false
end

function M.TryTargetAbility(state, caster, target, spell, nowMs, cdMap, cdMs, logLabel)
    if not state.enabled then return false end
    if not (M.IsAlive(caster) and M.IsAlive(target)) then return false end
    local key = caster .. "|" .. spell
    if cdMap and cdMs and not M.CooldownReady(cdMap, key, nowMs, cdMs) then
        return false
    end
    local ok = pcall(Osi.UseSpell, caster, spell, target)
    if ok then
        if logLabel then
            M.Log("%s: %s -> %s (%s)", logLabel, caster, target, spell)
        end
        return true
    end
    return false
end

return M
