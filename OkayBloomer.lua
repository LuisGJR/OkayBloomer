-- OkayBloomer.lua
-- Lifebloom duration tracker for Restoration Druids
-- Supports WoW Midnight (12.0+)

local ADDON_NAME        = "OkayBloomer"
local LIFEBLOOM_SPELL_ID = 33763
local RESTO_SPEC_ID      = 105
local REFRESH_RATE       = 0.1  -- seconds between countdown ticks

OkayBloomerDB = OkayBloomerDB or {}

-- ─── Helpers ────────────────────────────────────────────────────────────────

local function IsRestorationDruid()
    local classFile = UnitClassBase("player")  -- returns (classFileName, classID)
    if classFile ~= "DRUID" then return false end

    -- GetSpecialization() is confirmed to work in 12.0 and returns an index (1-4).
    -- For Druids: 1=Balance, 2=Feral, 3=Guardian, 4=Restoration.
    local specIndex = GetSpecialization()
    if not specIndex then return false end

    -- GetSpecializationInfo(index) returns (specID, name, ...) as multiple values.
    -- C_SpecializationInfo.GetSpecializationInfo may return a table in Midnight,
    -- which would make specID == 105 always false, so we use the legacy form.
    local specID = GetSpecializationInfo(specIndex)

    return specID == RESTO_SPEC_ID
end

-- Returns true when Blizzard has flagged Lifebloom duration as a secret value.
-- This happens in combat during raids, M+, and PvP matches.
local function IsAuraSecret()
    return C_Secrets
        and C_Secrets.ShouldSpellAuraBeSecret
        and C_Secrets.ShouldSpellAuraBeSecret(LIFEBLOOM_SPELL_ID)
end

-- ─── State ───────────────────────────────────────────────────────────────────
-- lifeblooms[unit] = { instanceID, expirationTime, targetName }
local lifeblooms = {}

-- ─── Main Frame ──────────────────────────────────────────────────────────────

local f = CreateFrame("Frame", "OkayBloomerFrame", UIParent, "BackdropTemplate")
f:SetSize(126, 140)
f:SetPoint("CENTER")
f:Hide()  -- start hidden; shown only after spec is confirmed
f:SetMovable(true)
f:EnableMouse(true)
f:RegisterForDrag("LeftButton")
f:SetFrameStrata("MEDIUM")
f:SetBackdrop({
    bgFile   = "Interface/Tooltips/UI-Tooltip-Background",
    edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
    tile     = true,
    tileSize = 16,
    edgeSize = 16,
    insets   = { left = 4, right = 4, top = 4, bottom = 4 },
})
f:SetBackdropColor(0, 0, 0, 0.5)
f:SetBackdropBorderColor(0.3, 0.3, 0.3, 0.8)

f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    OkayBloomerDB.point    = point
    OkayBloomerDB.relPoint = relPoint
    OkayBloomerDB.x        = x
    OkayBloomerDB.y        = y
end)

-- ─── Resize grip (bottom-right corner) ───────────────────────────────────────
-- Drag right to grow, drag left to shrink. Scale range: 0.5 (half) – 1.0 (full).

local grip = CreateFrame("Frame", nil, f)
grip:SetSize(14, 14)
grip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
grip:EnableMouse(true)
grip:SetFrameLevel(f:GetFrameLevel() + 5)

local gripTex = grip:CreateTexture(nil, "OVERLAY")
gripTex:SetAllPoints()
gripTex:SetTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Up")

local gripHighTex = grip:CreateTexture(nil, "HIGHLIGHT")
gripHighTex:SetAllPoints()
gripHighTex:SetTexture("Interface/ChatFrame/UI-ChatIM-SizeGrabber-Highlight")

local _gripStartX, _gripStartScale
grip:SetScript("OnMouseDown", function(self, button)
    if button ~= "LeftButton" then return end
    _gripStartX     = select(1, GetCursorPosition())
    _gripStartScale = f:GetScale()
    f:SetScript("OnUpdate", function()
        local dx       = select(1, GetCursorPosition()) - _gripStartX
        local newScale = math.max(0.5, math.min(1.0, _gripStartScale + dx * 0.002))
        f:SetScale(newScale)
    end)
end)
grip:SetScript("OnMouseUp", function()
    f:SetScript("OnUpdate", nil)
    OkayBloomerDB.scale = f:GetScale()
end)

-- ─── Lifebloom icon ──────────────────────────────────────────────────────────

local iconBorder = CreateFrame("Frame", nil, f)
iconBorder:SetSize(90, 90)
iconBorder:SetPoint("TOP", f, "TOP", 0, -16)

-- Colored border built from 4 solid textures — reliable in all Midnight builds.
-- Housed in a child frame so its alpha can be animated independently.
local borderFrame = CreateFrame("Frame", nil, iconBorder)
borderFrame:SetAllPoints(iconBorder)
borderFrame:SetFrameLevel(iconBorder:GetFrameLevel() + 1)

local BORDER_PX           = 4
local BORDER_PX_PULSE     = 5
local BORDER_PX_PULSE_RED = 6
local function makeEdge()
    local t = borderFrame:CreateTexture(nil, "OVERLAY")
    t:SetColorTexture(0, 0, 0, 0)
    return t
end
local _bTop    = makeEdge()
local _bBottom = makeEdge()
local _bLeft   = makeEdge()
local _bRight  = makeEdge()

_bTop:SetPoint("TOPLEFT",       borderFrame, "TOPLEFT",       0,  0)
_bTop:SetPoint("TOPRIGHT",      borderFrame, "TOPRIGHT",      0,  0)
_bTop:SetHeight(BORDER_PX)

_bBottom:SetPoint("BOTTOMLEFT",  borderFrame, "BOTTOMLEFT",   0,  0)
_bBottom:SetPoint("BOTTOMRIGHT", borderFrame, "BOTTOMRIGHT",  0,  0)
_bBottom:SetHeight(BORDER_PX)

_bLeft:SetPoint("TOPLEFT",      borderFrame, "TOPLEFT",       0,  0)
_bLeft:SetPoint("BOTTOMLEFT",   borderFrame, "BOTTOMLEFT",    0,  0)
_bLeft:SetWidth(BORDER_PX)

_bRight:SetPoint("TOPRIGHT",    borderFrame, "TOPRIGHT",      0,  0)
_bRight:SetPoint("BOTTOMRIGHT", borderFrame, "BOTTOMRIGHT",   0,  0)
_bRight:SetWidth(BORDER_PX)

local function SetIconBorderColor(r, g, b, a)
    _bTop:SetColorTexture(r, g, b, a)
    _bBottom:SetColorTexture(r, g, b, a)
    _bLeft:SetColorTexture(r, g, b, a)
    _bRight:SetColorTexture(r, g, b, a)
end

-- Pulsing animations (looping alpha fade on borderFrame).
local function makePulseAnim(halfPeriod)
    local group = borderFrame:CreateAnimationGroup()
    group:SetLooping("REPEAT")
    local fadeOut = group:CreateAnimation("Alpha")
    fadeOut:SetFromAlpha(1)
    fadeOut:SetToAlpha(0.1)
    fadeOut:SetDuration(halfPeriod)
    fadeOut:SetOrder(1)
    local fadeIn = group:CreateAnimation("Alpha")
    fadeIn:SetFromAlpha(0.1)
    fadeIn:SetToAlpha(1)
    fadeIn:SetDuration(halfPeriod)
    fadeIn:SetOrder(2)
    return group
end

local _pulseYellow = makePulseAnim(0.25)   -- 0.5s total period
local _pulseRed    = makePulseAnim(0.125)  -- 0.25s total period
local _pulseState  = "none"

local function SetBorderThickness(px)
    _bTop:SetHeight(px)
    _bBottom:SetHeight(px)
    _bLeft:SetWidth(px)
    _bRight:SetWidth(px)
end

local function SetPulseState(state)
    if _pulseState == state then return end
    _pulseState = state
    _pulseYellow:Stop()
    _pulseRed:Stop()
    borderFrame:SetAlpha(1)
    -- OkayBloomerDB.borderPulse == false means explicitly disabled; nil means default (enabled)
    local pulsingEnabled = OkayBloomerDB.borderPulse ~= false
    if state == "yellow" then
        SetBorderThickness(BORDER_PX_PULSE)
        if pulsingEnabled then _pulseYellow:Play() end
    elseif state == "red" then
        SetBorderThickness(BORDER_PX_PULSE_RED)
        if pulsingEnabled then _pulseRed:Play() end
    else
        SetBorderThickness(BORDER_PX)
    end
end

local iconTex = iconBorder:CreateTexture(nil, "ARTWORK")
iconTex:SetAllPoints(iconBorder)
iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)

local spellIcon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(LIFEBLOOM_SPELL_ID)
if spellIcon then
    iconTex:SetTexture(spellIcon)
end

-- ─── Countdown timer (overlaid on icon) ──────────────────────────────────────

local timerText = iconBorder:CreateFontString(nil, "OVERLAY")
timerText:SetFont("Fonts\\FRIZQT__.TTF", 32, "THICKOUTLINE")
timerText:SetPoint("CENTER", iconBorder, "CENTER", 0, 0)
timerText:SetTextColor(1, 1, 1, 1)
timerText:SetText("--")

-- ─── Target name ─────────────────────────────────────────────────────────────

local nameText = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
nameText:SetFont("Fonts\\FRIZQT__.TTF", 18, "OUTLINE")
nameText:SetPoint("CENTER", f, "BOTTOM", 0, 17)
nameText:SetWidth(110)
nameText:SetHeight(22)
nameText:SetWordWrap(false)
nameText:SetJustifyH("CENTER")
nameText:SetTextColor(1, 1, 1, 1)
nameText:SetText("No target")

-- ─── Display update ───────────────────────────────────────────────────────────

local function UpdateDisplay()
    local now         = GetTime()
    local bestExpiry  = math.huge
    local bestUnit    = nil
    local bestName    = nil

    for unit, data in pairs(lifeblooms) do
        if data.expirationTime and data.expirationTime > now then
            if data.expirationTime < bestExpiry then
                bestExpiry = data.expirationTime
                bestUnit   = unit
                bestName   = data.targetName
            end
        else
            lifeblooms[unit] = nil
        end
    end

    if bestUnit then
        iconTex:SetDesaturated(false)
        iconTex:SetVertexColor(1, 1, 1)
        local remaining = bestExpiry - now
        timerText:SetText(string.format("%.0fs", remaining))
        nameText:SetText(bestName or bestUnit)

        if remaining <= 3 then
            timerText:SetTextColor(1, 0.2, 0.2, 1)
            SetIconBorderColor(1, 0.2, 0.2, 1)
            SetPulseState("red")
        elseif remaining <= 6 then
            timerText:SetTextColor(1, 0.65, 0.1, 1)
            SetIconBorderColor(1, 0.65, 0.1, 1)
            SetPulseState("yellow")
        else
            timerText:SetTextColor(1, 1, 1, 1)
            SetIconBorderColor(0.2, 0.8, 0.2, 1)
            SetPulseState("none")
        end
    else
        iconTex:SetDesaturated(true)
        iconTex:SetVertexColor(0.5, 0.5, 0.5)
        timerText:SetText("--")
        timerText:SetTextColor(1, 1, 1, 1)
        SetIconBorderColor(0, 0, 0, 0)
        SetPulseState("none")
        nameText:SetText("No target")
    end
end

-- ─── Aura scanning ───────────────────────────────────────────────────────────

local function CheckUnit(unit)
    if not UnitExists(unit) then
        lifeblooms[unit] = nil
        return
    end

    -- When aura data is a Midnight "secret value", duration is unreadable.
    -- Leave any existing data in place so the display doesn't flash blank.
    if IsAuraSecret() then return end

    local aura = C_UnitAuras.GetAuraDataBySpellName(unit, "Lifebloom", "HELPFUL|PLAYER")
    if aura and aura.auraInstanceID and aura.expirationTime and aura.expirationTime > GetTime() then
        lifeblooms[unit] = {
            instanceID     = aura.auraInstanceID,
            expirationTime = aura.expirationTime,
            targetName     = UnitName(unit) or unit,
        }
    else
        lifeblooms[unit] = nil
    end
end

local function ScanAllUnits()
    wipe(lifeblooms)
    CheckUnit("player")
    CheckUnit("target")
    CheckUnit("focus")
    local numMembers = GetNumGroupMembers()
    if numMembers > 0 then
        local prefix = IsInRaid() and "raid" or "party"
        for i = 1, numMembers do
            CheckUnit(prefix .. i)
        end
    end
    UpdateDisplay()
end

-- ─── Event handling ───────────────────────────────────────────────────────────

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_REGEN_DISABLED")  -- entering combat
events:RegisterEvent("PLAYER_REGEN_ENABLED")   -- leaving combat

local function ShouldShowFrame()
    if not IsRestorationDruid() then return false end
    if OkayBloomerDB.onlyInCombat and not InCombatLockdown() then return false end
    return true
end

local function EnableTracking()
    if ShouldShowFrame() then f:Show() end
    events:RegisterEvent("UNIT_AURA")
    ScanAllUnits()
end

local function DisableTracking()
    f:Hide()
    wipe(lifeblooms)
    events:UnregisterEvent("UNIT_AURA")
    UpdateDisplay()
end

events:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        if ... == ADDON_NAME then
            if OkayBloomerDB.x then
                f:ClearAllPoints()
                f:SetPoint(
                    OkayBloomerDB.point    or "CENTER",
                    UIParent,
                    OkayBloomerDB.relPoint or "CENTER",
                    OkayBloomerDB.x,
                    OkayBloomerDB.y
                )
            end
            if OkayBloomerDB.scale then
                f:SetScale(OkayBloomerDB.scale)
            end
            -- Apply defaults for settings that have never been saved
            if OkayBloomerDB.onlyInCombat == nil then OkayBloomerDB.onlyInCombat = false end
            if OkayBloomerDB.borderPulse   == nil then OkayBloomerDB.borderPulse  = true  end
            InitSettings()
        end

    elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
        if IsRestorationDruid() then
            EnableTracking()
        else
            f:Hide()
        end

    elseif event == "PLAYER_SPECIALIZATION_CHANGED" then
        if IsRestorationDruid() then
            EnableTracking()
        else
            DisableTracking()
        end

    elseif event == "GROUP_ROSTER_UPDATE" then
        if f:IsShown() then
            ScanAllUnits()
        end

    elseif event == "PLAYER_REGEN_DISABLED" then  -- entered combat
        if IsRestorationDruid() and OkayBloomerDB.onlyInCombat then
            f:Show()
            ScanAllUnits()
        end

    elseif event == "PLAYER_REGEN_ENABLED" then   -- left combat
        if OkayBloomerDB.onlyInCombat then
            f:Hide()
            SetPulseState("none")
        end

    elseif event == "UNIT_AURA" then
        local unitTarget = ...
        CheckUnit(unitTarget)
        UpdateDisplay()
    end
end)

-- Periodic ticker keeps the countdown text smooth between UNIT_AURA events.
C_Timer.NewTicker(REFRESH_RATE, function()
    if f:IsShown() then
        UpdateDisplay()
    end
end)

-- ─── Settings panel ──────────────────────────────────────────────────────────

local settingsPanel = CreateFrame("Frame")

local _panelTitle = settingsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
_panelTitle:SetPoint("TOPLEFT", 16, -16)
_panelTitle:SetText("OkayBloomer")

local _panelSub = settingsPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
_panelSub:SetPoint("TOPLEFT", _panelTitle, "BOTTOMLEFT", 0, -6)
_panelSub:SetText("Lifebloom tracker for Restoration Druids")

local function MakeCheckbox(anchorFrame, yOffset, labelText)
    local cb = CreateFrame("CheckButton", nil, settingsPanel, "UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT", anchorFrame, "BOTTOMLEFT", 0, yOffset)
    local lbl = settingsPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    lbl:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    lbl:SetText(labelText)
    return cb
end

local _combatCheck = MakeCheckbox(_panelSub,    -20, "Only show during combat")
local _pulseCheck  = MakeCheckbox(_combatCheck, -8,  "Enable border pulsing")

-- Called from ADDON_LOADED once the DB is ready
function InitSettings()
    _combatCheck:SetChecked(OkayBloomerDB.onlyInCombat)
    _pulseCheck:SetChecked(OkayBloomerDB.borderPulse)
end

-- Refresh checkboxes whenever the panel is shown (in case DB changed)
settingsPanel:SetScript("OnShow", function()
    _combatCheck:SetChecked(OkayBloomerDB.onlyInCombat)
    _pulseCheck:SetChecked(OkayBloomerDB.borderPulse)
end)

_combatCheck:SetScript("OnClick", function(self)
    OkayBloomerDB.onlyInCombat = self:GetChecked()
    if not OkayBloomerDB.onlyInCombat and IsRestorationDruid() then
        f:Show()  -- show immediately if disabling combat-only
    elseif OkayBloomerDB.onlyInCombat and not InCombatLockdown() then
        f:Hide()  -- hide immediately if enabling combat-only while out of combat
    end
end)

_pulseCheck:SetScript("OnClick", function(self)
    OkayBloomerDB.borderPulse = self:GetChecked()
    if not OkayBloomerDB.borderPulse then
        -- Stop any active pulse immediately
        _pulseYellow:Stop()
        _pulseRed:Stop()
        borderFrame:SetAlpha(1)
    end
end)

-- Register with Options → AddOns
local _settingsCategory
if Settings and Settings.RegisterCanvasLayoutCategory then
    _settingsCategory = Settings.RegisterCanvasLayoutCategory(settingsPanel, "OkayBloomer")
    Settings.RegisterAddOnCategory(_settingsCategory)
end

local function OpenSettings()
    if _settingsCategory then
        Settings.OpenToCategory(_settingsCategory:GetID())
    end
end

-- ─── Slash command (/okb) ─────────────────────────────────────────────────────

SLASH_OKAYBLOOMER_OPTIONS1 = "/okb"
SlashCmdList["OKAYBLOOMER_OPTIONS"] = function()
    OpenSettings()
end

-- ─── Slash command (/okayb) ───────────────────────────────────────────────────
-- Typing /okayb in chat prints diagnostic info and force-shows the frame,
-- which is useful for confirming the addon loaded and checking spec detection.

SLASH_OKAYBLOOMER1 = "/okayb"
SlashCmdList["OKAYBLOOMER"] = function(msg)
    local classFile       = UnitClassBase("player")
    local specIndex       = GetSpecialization()
    local specID          = specIndex and GetSpecializationInfo(specIndex)
    local isResto         = IsRestorationDruid()
    local frameVisible    = f:IsShown()
    local auraSecret      = IsAuraSecret()

    print("|cff00ff00OkayBloomer diagnostics:|r")
    print("  Class: " .. tostring(classFile))
    print("  SpecIndex: " .. tostring(specIndex) .. "  SpecID: " .. tostring(specID))
    print("  IsRestorationDruid(): " .. tostring(isResto))
    print("  Frame visible: " .. tostring(frameVisible))
    print("  Aura secret: " .. tostring(auraSecret))
    print("  Tracked lifeblooms:")
    local count = 0
    for unit, data in pairs(lifeblooms) do
        count = count + 1
        local rem = data.expirationTime and (data.expirationTime - GetTime()) or 0
        print(string.format("    [%s] %s — %.1fs remaining", unit, tostring(data.targetName), rem))
    end
    if count == 0 then print("    (none)") end

    if msg == "show" then
        f:Show()
        print("  Frame force-shown.")
    end
end
