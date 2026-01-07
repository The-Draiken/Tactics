-- Tactics/Client/Main.lua
Ext.Utils.Print('[Tactics] Client/Main.lua loaded')

-- Tactics Client/Main.lua
Ext.Utils.Print('[Tactics] Client/Main.lua loaded')

local NET_TACTICS_TOGGLE = "Tactics_Toggle"
local NET_TACTICS_STATE  = "Tactics_State"

-- Keybinding and controller binding definitions loaded from MCM
local ToggleHotkey = { ScanCode = 'F10', Modifier = '' }
local ControllerHotkey = { '', '' }
local ControllerOverride = false

-- Table tracking which controller buttons are currently held down
local IsControllerButtonPressed = {
  A = false, B = false, X = false, Y = false,
  DPadLeft = false, DPadRight = false, DPadUp = false, DPadDown = false,
  Back = false, Start = false, Touchpad = false,
  LeftStick = false, RightStick = false,
  LeftShoulder = false, RightShoulder = false,
  TriggerLeft = false, TriggerRight = false,
}

-- Toggle the enabled state of the Tactics mod via MCM. We read the current
-- state of the 'tactics_enabled' setting and invert it, then write the new
-- value back. This ensures server-side scripts pick up the change on
-- subsequent ticks.
local function ToggleTactics()
    if not (MCM and MCM.Get and MCM.Set) then
        Ext.Utils.Print('[Tactics] MCM not available on client; cannot toggle.')
        return
    end
    local current = MCM.Get('tactics_enabled')
    if current == nil then current = false end
    local newValue = not current
    MCM.Set('tactics_enabled', newValue, nil, true)
    Ext.Net.PostMessageToServer(NET_TACTICS_TOGGLE, Ext.Json.Stringify({ enabled = newValue }))
    Ext.Utils.Print('[Tactics] toggle: tactics_enabled = ' .. tostring(newValue))
end

-- Helper to check modifier keys on keyboard
local function isModifierPressed(e, modifier)
    if not modifier or modifier == '' or modifier == 'NONE' then
        return true
    end
    for _, m in ipairs(e.Modifiers or {}) do
        if tostring(m) == tostring(modifier) then
            return true
        end
    end
    return false
end

-- Check if a keyboard event matches the configured hotkey
local function isKeybindingPressed(e, keybinding)
    if not keybinding or not keybinding.ScanCode then return false end
    if tostring(e.Key) ~= tostring(keybinding.ScanCode) then
        return false
    end
    return isModifierPressed(e, keybinding.Modifier)
end

-- Check if the controller hotkey is pressed
local function isControllerKeybindingPressed(binding)
    if binding[1] == '' or not binding[1] then return false end
    if binding[2] == '' or not binding[2] then
        return IsControllerButtonPressed[binding[1]] == true
    end
    return IsControllerButtonPressed[binding[1]] == true and IsControllerButtonPressed[binding[2]] == true
end

-- Handle keyboard input events
local function onKeyInput(e)
    if e.Event == 'KeyDown' and not e.Repeat then
        if isKeybindingPressed(e, ToggleHotkey) then
            ToggleTactics()
            e:PreventAction()
        end
    end
end

-- Called when a controller button press combination may trigger toggle
local function onControllerButtonsTrigger()
    if isControllerKeybindingPressed(ControllerHotkey) then
        ToggleTactics()
        return ControllerOverride
    end
    return false
end

-- Handle controller button input events
local function onControllerButtonInput(e)
    local button = tostring(e.Button)
    IsControllerButtonPressed[button] = e.Pressed and true or false
    if e.Pressed then
        local override = onControllerButtonsTrigger()
        if override then
            e:PreventAction()
        end
    end
end

-- Refresh hotkey settings from MCM
local function refreshFromMCM()
    if not (MCM and MCM.Get) then return end
    local v = MCM.Get('tactics_toggle_hotkey')
    if type(v) == 'table' and v.ScanCode then
        ToggleHotkey = v
    end
    ControllerHotkey[1] = tostring(MCM.Get('controller_tactics_toggle_hotkey') or '')
    ControllerHotkey[2] = tostring(MCM.Get('controller_tactics_toggle_hotkey_2') or '')
    ControllerOverride = (MCM.Get('controller_tactics_toggle_override') == true)
end

-- On session load, initialize hotkeys and subscribe to input events
Ext.Events.SessionLoaded:Subscribe(function()
    refreshFromMCM()
    Ext.Utils.Print('[Tactics] Client SessionLoaded - hotkeys ready')
    Ext.Events.KeyInput:Subscribe(onKeyInput)
    Ext.Events.ControllerButtonInput:Subscribe(onControllerButtonInput)
end)

-- Update hotkeys when MCM settings are changed
if Ext.ModEvents and Ext.ModEvents.BG3MCM and Ext.ModEvents.BG3MCM['MCM_Setting_Saved'] then
    Ext.ModEvents.BG3MCM['MCM_Setting_Saved']:Subscribe(function(payload)
        if payload and payload.settingId then
            if payload.settingId == 'tactics_toggle_hotkey' then
                ToggleHotkey = { ScanCode = payload.value.ScanCode, Modifier = payload.value.Modifier }
            elseif payload.settingId == 'controller_tactics_toggle_hotkey' then
                ControllerHotkey[1] = payload.value
            elseif payload.settingId == 'controller_tactics_toggle_hotkey_2' then
                ControllerHotkey[2] = payload.value
            elseif payload.settingId == 'controller_tactics_toggle_override' then
                ControllerOverride = payload.value
            end
        end
    end)
end
