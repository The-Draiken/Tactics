-- Tactics/Server/Main.lua (modular orchestrator)
local Util = Ext.Require("Server/Util.lua")
local State = Ext.Require("Server/State.lua")

local ImpTutorial = Ext.Require("Server/Encounters/ImpTutorial.lua")
local HelmBridge  = Ext.Require("Server/Encounters/HelmBridge.lua")

local CHANNEL = "Tactics_Toggle"
local started = false

-- ultra-robust print (bypasses Util.Log in case that ever fails)
local function RawPrint(msg)
    if Ext and Ext.Utils and Ext.Utils.Print then
        Ext.Utils.Print("[Tactics] " .. tostring(msg))
    end
end

local function setEnabled(v)
    State.enabled = (v == true)
    RawPrint("tacticsEnabled (server) = " .. tostring(State.enabled))
end

-- NetMessage listener (Brawl-style)
local function OnNetMessage(data)
    if not data or data.Channel ~= CHANNEL then return end
    local payload = tostring(data.Payload or "")
    if payload == "1" or payload == "true" or payload == "TRUE" then
        setEnabled(true)
    elseif payload == "0" or payload == "false" or payload == "FALSE" then
        setEnabled(false)
    else
        setEnabled(not State.enabled)
    end
end

if Ext and Ext.Events and Ext.Events.NetMessage then
    Ext.Events.NetMessage:Subscribe(OnNetMessage)
else
    RawPrint("WARNING: Ext.Events.NetMessage not available; toggle sync will not work")
end



local function StartEncounters()
    if started then return end
    started = true
    RawPrint("Starting encounter ticks (modular)")
    -- Start both encounter loops; each encounter self-gates by actor presence
    ImpTutorial.Start()
    HelmBridge.Start()
end

-- Start immediately (BootstrapServer runs late; this is safe because encounters self-gate)
StartEncounters()

-- Also start again after a short delay to ensure Osiris DBs are populated
if Ext and Ext.Timer and Ext.Timer.WaitFor then
    Ext.Timer.WaitFor(750, StartEncounters)
    Ext.Timer.WaitFor(3000, StartEncounters)
end

-- And start when the game hits Running (extra safety)
if Ext and Ext.Events and Ext.Events.GameStateChanged then
    Ext.Events.GameStateChanged:Subscribe(function(e)
        if e and e.ToState == "Running" then
            StartEncounters()
        end
    end)
end

RawPrint("Tactics modular encounters loaded (server)")

-- Heartbeat (proves Server/Main.lua is running even when disabled)
local function Heartbeat()
    RawPrint(string.format("Server heartbeat (enabled=%s)", tostring(State.enabled)))
    if Ext and Ext.Timer and Ext.Timer.WaitFor then
        Ext.Timer.WaitFor(5000, Heartbeat)
    end
end
if Ext and Ext.Timer and Ext.Timer.WaitFor then
    Ext.Timer.WaitFor(2000, Heartbeat)
end


-- NPC scripts (simple prototype)
Ext.Require('Server/NPC/ImpRanged01.lua')
Ext.Require('Server/NPC/ImpRanged003.lua')

Ext.Require('Server/NPC/ImpMelee01.lua')
Ext.Require('Server/NPC/ImpMelee02.lua')
Ext.Require('Server/NPC/ImpMelee003.lua')
Ext.Require('Server/NPC/Helm_MindFlayer002.lua')
Ext.Require('Server/NPC/Helm_CommanderZhalk.lua')
Ext.Require('Server/NPC/Helm_BackUpCambion004.lua')
Ext.Require('Server/NPC/Helm_BackUpCambion003.lua')
Ext.Require('Server/NPC/Helm_IntellectDevourer002.lua')

-- Additional NPC behaviours for the Helm bridge fight and other
-- encounters.  These scripts replicate the observed turn‑based
-- behaviour of unique NPCs from later combat logs.  They are
-- loaded here so they can register their own timers when the
-- module is initialised.
Ext.Require('Server/NPC/Helm_IntellectDevourer003.lua')
Ext.Require('Server/NPC/Helm_MindFlayer003.lua')
Ext.Require('Server/NPC/Helm_BackUpCambion005.lua')
Ext.Require('Server/NPC/Helm_BoarDevilLesser.lua')
Ext.Require('Server/NPC/Helm_ImpWeak.lua')

-- New behaviour script for the cambion scout (backup cambion) that
-- appears after the initial devil cohort.  This script equips the
-- cambion with Ensnaring Strike, Fire Bolt and a dash flight to
-- replicate its turn‑based actions when it joins the fight.  See
-- Helm_CambionScout.lua for details.
Ext.Require('Server/NPC/Helm_CambionScout.lua')
