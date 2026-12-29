local addonName, ns = ...

ns.name = addonName
local metaVersion = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(addonName, "Version")
if not metaVersion or metaVersion == "" or metaVersion:find("@project%-version@") then
    metaVersion = "1.0.0"
end
ns.version = metaVersion

--------------------------------------------------------------------------------
-- Defaults & SavedVariables
--------------------------------------------------------------------------------
local DEFAULTS = {
    tooltip = true,
    targetBadge = true,
    questLog = true,
    questDetail = true,
    zonePrep = true,
    prepFilter = "ALL",
    showStandalone = true,
    badgePoint = nil, -- { point, relPoint, x, y } when manually moved
}

local function CopyDefaults(dst, src)
    for k, v in pairs(src) do
        if dst[k] == nil then
            dst[k] = v
        end
    end
end

function ns.GetDB()
    if not ChainSenseDB then
        ChainSenseDB = {}
    end
    CopyDefaults(ChainSenseDB, DEFAULTS)
    return ChainSenseDB
end

--------------------------------------------------------------------------------
-- WoW 12.0 / Forever Secret-Value Safety Helpers
--------------------------------------------------------------------------------
local issecretvalue = _G.issecretvalue
local issecrettable = _G.issecrettable
local canaccessvalue = _G.canaccessvalue
local canaccesstable = _G.canaccesstable

function ns.IsSecret(val)
    if val == nil then
        return false
    end
    if issecretvalue and issecretvalue(val) then
        return true
    end
    if canaccessvalue and not canaccessvalue(val) then
        return true
    end
    return false
end

function ns.IsSecretTable(tbl)
    if type(tbl) ~= "table" then
        return false
    end
    if issecrettable and issecrettable(tbl) then
        return true
    end
    if canaccesstable and not canaccesstable(tbl) then
        return true
    end
    if issecretvalue and issecretvalue(tbl) then
        return true
    end
    return false
end

--------------------------------------------------------------------------------
-- Color Palette (Clean, high-contrast, easy to scan at a glance)
--------------------------------------------------------------------------------
ns.COLORS = {
    Raid       = { hex = "ffff8000", r = 1.00, g = 0.50, b = 0.00 }, -- Legendary orange
    Dungeon    = { hex = "ff4da6ff", r = 0.30, g = 0.65, b = 1.00 }, -- Crisp blue
    Class      = { hex = "ffc79c6e", r = 0.78, g = 0.61, b = 0.43 }, -- Warm class gold-tan
    Profession = { hex = "ff66cc99", r = 0.40, g = 0.80, b = 0.60 }, -- Mint teal
    Elite      = { hex = "ffff5555", r = 1.00, g = 0.33, b = 0.33 }, -- Alert red-coral
    Story      = { hex = "ffffd100", r = 1.00, g = 0.82, b = 0.00 }, -- Quest gold
    Short      = { hex = "ffffe484", r = 1.00, g = 0.89, b = 0.52 }, -- Soft yellow
    Breadcrumb = { hex = "ff87ceeb", r = 0.53, g = 0.81, b = 0.92 }, -- Sky blue
    Final      = { hex = "ff7ee081", r = 0.49, g = 0.88, b = 0.51 }, -- Soft green
    Repeatable = { hex = "ffa8b5d4", r = 0.66, g = 0.71, b = 0.83 }, -- Soft lavender-blue
    Standalone = { hex = "ff9d9d9d", r = 0.62, g = 0.62, b = 0.62 }, -- Muted grey
    Unknown    = { hex = "ff8c8c8c", r = 0.55, g = 0.55, b = 0.55 }, -- Muted grey
    Muted      = { hex = "ffb8b8b8", r = 0.72, g = 0.72, b = 0.72 },
}

function ns.Colorize(text, colorKey)
    local c = ns.COLORS[colorKey] or ns.COLORS.Standalone
    return "|c" .. c.hex .. text .. "|r"
end

function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff4da6ffChainSense:|r " .. tostring(msg))
end

--------------------------------------------------------------------------------
-- Lifecycle & Slash Commands
--------------------------------------------------------------------------------
ns.callbacks = {}

function ns.OnInit(fn)
    table.insert(ns.callbacks, fn)
end

local initFrame = CreateFrame("Frame")
initFrame:RegisterEvent("ADDON_LOADED")
initFrame:RegisterEvent("PLAYER_LOGIN")
initFrame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        ns.GetDB()
    elseif event == "PLAYER_LOGIN" then
        ns.GetDB()
        for _, fn in ipairs(ns.callbacks) do
            local ok, err = pcall(fn)
            if not ok then
                ns.Print("Init error: " .. tostring(err))
            end
        end
        if ns.GetDataSourceName and ns.GetDataSourceName() == "Blizzard" then
            ns.Print("Running in built-in API mode (QuestieDB not detected). Install QuestieDB for full WoW Forever quest chain coverage.")
        end
        self:UnregisterEvent("ADDON_LOADED")
        self:UnregisterEvent("PLAYER_LOGIN")
    end
end)

SLASH_CHAINSENSE1 = "/cs"
SLASH_CHAINSENSE2 = "/chainsense"
SlashCmdList["CHAINSENSE"] = function(msg)
    local cmd = (msg or ""):lower():match("^%s*(%S*)")
    local db = ns.GetDB()

    if cmd == "tooltip" then
        db.tooltip = not db.tooltip
        ns.Print("Enemy tooltips: " .. (db.tooltip and "ON" or "OFF"))
    elseif cmd == "target" then
        db.targetBadge = not db.targetBadge
        ns.Print("Target badge: " .. (db.targetBadge and "ON" or "OFF"))
        if ns.RefreshTargetBadge then ns.RefreshTargetBadge() end
    elseif cmd == "log" then
        db.questLog = not db.questLog
        ns.Print("Quest log tags: " .. (db.questLog and "ON" or "OFF"))
        if ns.RefreshQuestLogUI then ns.RefreshQuestLogUI() end
    elseif cmd == "pickup" then
        db.questDetail = not db.questDetail
        ns.Print("Quest pickup banner: " .. (db.questDetail and "ON" or "OFF"))
        if ns.RefreshPickupBanner then ns.RefreshPickupBanner() end
    elseif cmd == "prep" then
        db.zonePrep = not db.zonePrep
        ns.Print("World map zone prep: " .. (db.zonePrep and "ON" or "OFF"))
        if ns.RefreshZonePrepUI then ns.RefreshZonePrepUI() end
    elseif cmd == "standalone" then
        db.showStandalone = not db.showStandalone
        ns.Print("Show 'Standalone' label: " .. (db.showStandalone and "ON" or "OFF"))
        if ns.RefreshTargetBadge then ns.RefreshTargetBadge() end
        if ns.RefreshQuestLogUI then ns.RefreshQuestLogUI() end
        if ns.RefreshPickupBanner then ns.RefreshPickupBanner() end
    elseif cmd == "reset" then
        db.badgePoint = nil
        if ns.ResetTargetBadgePosition then ns.ResetTargetBadgePosition() end
        if ns.ResetChainViewerPosition then ns.ResetChainViewerPosition() end
        ns.Print("Target badge and chain viewer positions reset.")
    elseif cmd == "status" then
        local src = ns.GetDataSourceName and ns.GetDataSourceName() or "Unknown"
        ns.Print(("v%s | Data: %s | Tooltip: %s | Target: %s | Log: %s | Pickup: %s | Prep: %s | Standalone: %s"):format(
            ns.version,
            src,
            db.tooltip and "ON" or "OFF",
            db.targetBadge and "ON" or "OFF",
            db.questLog and "ON" or "OFF",
            db.questDetail and "ON" or "OFF",
            db.zonePrep and "ON" or "OFF",
            db.showStandalone and "ON" or "OFF"
        ))
    else
        ns.Print("Commands: /cs status | tooltip | target | log | pickup | prep | standalone | reset")
    end
end
