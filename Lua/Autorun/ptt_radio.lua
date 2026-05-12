-- ptt_radio.lua
-- DISABLED: functionality moved to C# plugin (PTTRadio.dll).
-- PTT Radio Tones — plays audio cues on voice transmission events.
--
--   Sender (local player, radio mode only):
--     PTTHigh.ogg     on PTT press
--     PTTClickOff.ogg on PTT release
--
--   Receiver (all other clients, radio only):
--     PTTLow.ogg      when an incoming radio transmission begins
--
-- Radio mode is detected via PTTRadioHelper (CSharp/Client/PTTRadioHelper.cs),
-- which reads VoipCapture.Instance.ForceLocal directly.  That C# API is blocked
-- by LuaCs's whitelist in Lua, so the helper bridges the gap.
-- If the helper is unavailable the mod falls back to R-key toggle tracking.

return  -- disabled: C# plugin handles everything
if not CLIENT then return end

-- ── MOD DIRECTORY ──────────────────────────────────────────────────────────────
local MOD_NAME = "PTT Radio Tones"

local modDir = nil
if debug and debug.getinfo then
    local src = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = src:match("^(.+)[/\\][Ll]ua[/\\]")
    if dir then modDir = dir:gsub("[/\\]+$", "") .. "/" end
end
if modDir == nil then
    pcall(function()
        for pkg in ContentPackageManager.EnabledPackages.All do
            if tostring(pkg.Name) == MOD_NAME then
                modDir = tostring(pkg.Path):gsub("filelist%.xml$", "")
                break
            end
        end
    end)
end
if modDir == nil then
    print("[PTT Radio] ERROR: Could not resolve mod directory. Aborting.")
    return
end

-- ── SOUND LOADING ──────────────────────────────────────────────────────────────
local function loadSound(path)
    local ok, result = pcall(function()
        return Game.SoundManager:LoadSound(modDir .. path, false)
    end)
    if ok and result then return result end
    print("[PTT Radio] Failed to load: " .. path)
    return nil
end

local sndHigh = loadSound("Sounds/PTTHigh.ogg")
local sndOff  = loadSound("Sounds/PTTClickOff.ogg")
local sndLow  = loadSound("Sounds/PTTLow.ogg")

local function playOnce(snd)
    if snd then pcall(function() snd:Play(1.0) end) end
end

-- ── STATE ──────────────────────────────────────────────────────────────────────
local wasTransmitting = false
local receivedFrom    = {}

-- Fallback R-key state (used only when PTTRadioHelper is unavailable)
local isRadioModeFallback = false
local rKeyWasDown         = false

-- ── KEY HELPERS ───────────────────────────────────────────────────────────────
local function keyDown(char, inputType)
    local ok, result = pcall(function() return char:IsKeyDown(inputType) end)
    return ok and result or false
end

local function rKeyDown()
    local ok, v = pcall(function() return PlayerInput.KeyDown(Keys.R) end)
    if ok then return v or false end
    local ok2, v2 = pcall(function() return PlayerInput.KeyDown(Microsoft.Xna.Framework.Input.Keys.R) end)
    if ok2 then return v2 or false end
    local ok3, v3 = pcall(function() return PlayerInput.KeyDown(82) end)
    if ok3 then return v3 or false end
    return false
end

-- ── RADIO MODE DETECTION ──────────────────────────────────────────────────────
-- Primary: call PTTRadioHelper.IsInRadioMode() (C# reads VoipCapture.ForceLocal).
-- Fallback: use R-key–tracked isRadioModeFallback.
local csHelperAvailable = nil  -- nil = not yet tested

local function isTransmittingRadio()
    local char = Character.Controlled
    if not char then return false end
    if not keyDown(char, InputType.Voice) then return false end

    -- Test C# helper on first call
    if csHelperAvailable == nil then
        local ok, result = pcall(function() return PTTRadioHelper.IsInRadioMode() end)
        csHelperAvailable = ok and result ~= nil
        if csHelperAvailable then
            print("[PTT Radio] PTTRadioHelper available — using C# radio mode detection.")
        else
            print("[PTT Radio] PTTRadioHelper unavailable — falling back to R-key tracking.")
        end
        if csHelperAvailable then return result end
    end

    if csHelperAvailable then
        local ok, result = pcall(function() return PTTRadioHelper.IsInRadioMode() end)
        return ok and result or false
    end

    return isRadioModeFallback
end

-- ── RECEIVER DETECTION ────────────────────────────────────────────────────────
-- Primary: PTTRadioHelper.IsClientOnRadio(client) reads client.VoipQueue.ForceLocal.
-- Fallback: any voice from the client triggers PTTLow (no radio filter possible).
local function checkIncomingVoice()
    pcall(function()
        local myChar = Character.Controlled
        for _, client in pairs(Client.ClientList) do
            if client.Character ~= myChar then
                local id    = tostring(client.SessionId or client.ID or client)
                local cchar = client.Character
                local isSpeaking = cchar ~= nil and keyDown(cchar, InputType.Voice)

                local active = false
                if isSpeaking then
                    if csHelperAvailable then
                        local ok, radio = pcall(function()
                            return PTTRadioHelper.IsClientOnRadio(client)
                        end)
                        active = ok and radio or false
                    else
                        active = true  -- fallback: treat all voice as radio
                    end
                end

                if active and not receivedFrom[id] then
                    playOnce(sndLow)
                    receivedFrom[id] = true
                elseif not active then
                    receivedFrom[id] = nil
                end
            end
        end
    end)
end

-- ── MAIN THINK HOOK ────────────────────────────────────────────────────────────
Hook.Add("think", "pttRadioThink", function()
    if not Game.RoundStarted then
        wasTransmitting       = false
        receivedFrom          = {}
        isRadioModeFallback   = false
        rKeyWasDown           = false
        csHelperAvailable     = nil
        return
    end

    -- R-key fallback tracking (kept regardless; costs nothing if C# helper works)
    local rNow = rKeyDown()
    if rNow and not rKeyWasDown then
        isRadioModeFallback = not isRadioModeFallback
    end
    rKeyWasDown = rNow

    local transmitting = isTransmittingRadio()
    if transmitting and not wasTransmitting then
        playOnce(sndHigh)
    elseif not transmitting and wasTransmitting then
        playOnce(sndOff)
    end
    wasTransmitting = transmitting

    checkIncomingVoice()
end)

-- ── CLEANUP ────────────────────────────────────────────────────────────────────
Hook.Add("stop", "pttRadioStop", function()
    wasTransmitting     = false
    receivedFrom        = {}
    isRadioModeFallback = false
    rKeyWasDown         = false
    csHelperAvailable   = nil
end)

print("[PTT Radio] Loaded — " .. modDir)
