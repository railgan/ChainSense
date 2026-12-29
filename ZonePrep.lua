local _, ns = ...

local mapButton = nil
local prepFrame = nil
local rowButtons = {}
local currentMapID = nil
local currentItems = {}
local activeFilter = "ALL" -- "ALL" | "Vendor" | "AH"

local function CreateResilientScrollFrame(name, parent)
    local templates = { "UIPanelScrollFrameTemplate", "ScrollFrameTemplate", nil }
    local sf = nil
    for i = 1, 3 do
        local ok, frame = pcall(CreateFrame, "ScrollFrame", name, parent, templates[i])
        if ok and frame then
            sf = frame
            break
        end
    end
    if not sf then
        sf = CreateFrame("ScrollFrame", name, parent)
    end
    if sf.EnableMouseWheel then
        sf:EnableMouseWheel(true)
    end
    sf:SetScript("OnMouseWheel", function(self, delta)
        if not (self.GetVerticalScroll and self.SetVerticalScroll) then
            return
        end
        local cur = self:GetVerticalScroll() or 0
        local maxScroll = (self.GetVerticalScrollRange and self:GetVerticalScrollRange()) or 0
        if maxScroll < 0 then maxScroll = 0 end
        local nextVal = math.max(0, math.min(maxScroll, cur - (delta * 24)))
        self:SetVerticalScroll(nextVal)
    end)
    return sf
end

local function GetMapDisplayName(uiMapID)
    if uiMapID and C_Map and C_Map.GetMapInfo then
        local mapInfo = C_Map.GetMapInfo(uiMapID)
        if mapInfo and not ns.IsSecretTable(mapInfo) and mapInfo.name and not ns.IsSecret(mapInfo.name) and mapInfo.name ~= "" then
            return mapInfo.name
        end
    end
    return "Zone"
end

local function GetOwnedCount(itemID)
    if C_Item and C_Item.GetItemCount then
        local cnt = C_Item.GetItemCount(itemID, true)
        if not ns.IsSecret(cnt) and type(cnt) == "number" then
            return cnt
        end
    elseif GetItemCount then
        local cnt = GetItemCount(itemID, true)
        if not ns.IsSecret(cnt) and type(cnt) == "number" then
            return cnt
        end
    end
    return 0
end

local function GetItemDisplayInfo(itemID, fallbackName)
    local icon = nil
    local qualityColor = "|cffffffff"
    local link = nil

    if C_Item and C_Item.GetItemIconByID then
        local ic = C_Item.GetItemIconByID(itemID)
        if ic and not ns.IsSecret(ic) then
            icon = ic
        end
    end

    if C_Item and C_Item.GetItemInfo then
        local name, itemLink, quality, _, _, _, _, _, _, tex = C_Item.GetItemInfo(itemID)
        if name and not ns.IsSecret(name) and name ~= "" then
            fallbackName = name
        end
        if itemLink and not ns.IsSecret(itemLink) then
            link = itemLink
        end
        if tex and not ns.IsSecret(tex) then
            icon = icon or tex
        end
        if quality and not ns.IsSecret(quality) and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality] then
            qualityColor = ITEM_QUALITY_COLORS[quality].hex or qualityColor
        end
    end

    return fallbackName, icon or 134400, qualityColor, link
end

local function GetFilteredItems()
    if activeFilter == "ALL" then
        return currentItems
    end
    local out = {}
    for i = 1, #currentItems do
        if currentItems[i].source == activeFilter then
            out[#out + 1] = currentItems[i]
        end
    end
    return out
end

local function RenderPrepList()
    if not prepFrame or not prepFrame:IsShown() then
        return
    end

    local zoneName = GetMapDisplayName(currentMapID)
    local filtered = GetFilteredItems()
    prepFrame.header:SetText(("|cffffd100%s|r  %s"):format(
        zoneName,
        ns.Colorize(("(%d buyable)"):format(#filtered), "Muted")
    ))

    -- Update filter button styles
    for key, btn in pairs(prepFrame.filterButtons) do
        if key == activeFilter then
            btn.label:SetText(ns.Colorize(btn.baseText, "Story"))
        else
            btn.label:SetText(ns.Colorize(btn.baseText, "Muted"))
        end
    end

    local rowHeight = 22
    for i = 1, #filtered do
        local entry = filtered[i]
        local btn = rowButtons[i]
        if not btn then
            btn = CreateFrame("Button", nil, prepFrame.listChild)
            btn:SetHeight(rowHeight)
            btn:SetWidth(315)
            if btn.SetHighlightTexture then
                btn:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
            end

            local iconTex = btn:CreateTexture(nil, "ARTWORK")
            if iconTex then
                iconTex:SetSize(16, 16)
                iconTex:SetPoint("LEFT", btn, "LEFT", 4, 0)
            end
            btn.iconTex = iconTex

            local rightLbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rightLbl:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
            rightLbl:SetJustifyH("RIGHT")
            btn.rightLbl = rightLbl

            local leftLbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            leftLbl:SetPoint("LEFT", btn, "LEFT", 24, 0)
            leftLbl:SetPoint("RIGHT", rightLbl, "LEFT", -6, 0)
            leftLbl:SetJustifyH("LEFT")
            leftLbl:SetWordWrap(false)
            btn.leftLbl = leftLbl

            btn:SetScript("OnEnter", function(self)
                local item = self.itemEntry
                if not item or not GameTooltip or GameTooltip:IsForbidden() then
                    return
                end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if GameTooltip.SetItemByID then
                    GameTooltip:SetItemByID(item.itemID)
                else
                    GameTooltip:AddLine(item.name, 1, 1, 1)
                end
                GameTooltip:AddLine(" ")
                if item.source == "Vendor" then
                    local soldBy = item.vendorName and (" (" .. item.vendorName .. ")") or ""
                    GameTooltip:AddLine(ns.Colorize("Source: Vendor" .. soldBy, "Profession"), 1, 1, 1, true)
                else
                    GameTooltip:AddLine(ns.Colorize("Source: Auction House / Crafted", "Story"), 1, 1, 1, true)
                end
                local owned = GetOwnedCount(item.itemID)
                if owned > 0 then
                    GameTooltip:AddLine(ns.Colorize(("In bags/bank: %d"):format(owned), "Final"), 1, 1, 1, false)
                end
                if item.quests and #item.quests > 0 then
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Required for:", 0.30, 0.65, 1.00)
                    for q = 1, #item.quests do
                        local qEntry = item.quests[q]
                        local lvl = qEntry.level and ns.Colorize((" (Lv %d)"):format(qEntry.level), "Muted") or ""
                        local qInfo = ns.GetChainInfo and ns.GetChainInfo(qEntry.id)
                        local tag = qInfo and ns.FormatLogTag and ns.FormatLogTag(qInfo)
                        local tagStr = tag and (" " .. tag) or ""
                        GameTooltip:AddLine("  " .. "|cffffffff" .. qEntry.name .. "|r" .. lvl .. tagStr, 1, 1, 1, false)
                    end
                end
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Shift+Click to paste item link into chat / AH", 0.6, 0.6, 0.6)
                GameTooltip:Show()
            end)

            btn:SetScript("OnLeave", function()
                if GameTooltip then GameTooltip:Hide() end
            end)

            btn:SetScript("OnClick", function(self)
                local item = self.itemEntry
                if not item then return end
                if IsShiftKeyDown and IsShiftKeyDown() and ChatEdit_InsertLink then
                    local _, _, _, link = GetItemDisplayInfo(item.itemID, item.name)
                    ChatEdit_InsertLink(link or item.name)
                end
            end)

            rowButtons[i] = btn
        end

        btn.itemEntry = entry
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", prepFrame.listChild, "TOPLEFT", 0, -((i - 1) * rowHeight))

        local displayName, iconID, qualityHex = GetItemDisplayInfo(entry.itemID, entry.name)
        if btn.iconTex and btn.iconTex.SetTexture then
            btn.iconTex:SetTexture(iconID)
        end

        local owned = GetOwnedCount(entry.itemID)
        local ownText = (owned > 0) and (ns.Colorize(("Have %d  "):format(owned), "Final")) or ""
        local srcTag = (entry.source == "Vendor")
            and ns.Colorize("[Vendor]", "Profession")
            or ns.Colorize("[AH]", "Story")

        btn.leftLbl:SetText(qualityHex .. displayName .. "|r")
        btn.rightLbl:SetText(ownText .. srcTag)
        btn:Show()
    end

    for i = #filtered + 1, #rowButtons do
        rowButtons[i].itemEntry = nil
        rowButtons[i]:Hide()
    end

    if #filtered == 0 then
        prepFrame.emptyText:Show()
    else
        prepFrame.emptyText:Hide()
    end

    prepFrame.listChild:SetHeight(math.max(240, #filtered * rowHeight + 4))
    if prepFrame.scrollFrame and prepFrame.scrollFrame.SetVerticalScroll then
        prepFrame.scrollFrame:SetVerticalScroll(0)
    end
end

local function GetOrCreatePrepFrame()
    if prepFrame then
        return prepFrame
    end

    local f = CreateFrame("Frame", "ChainSenseZonePrepFrame", UIParent, "BackdropTemplate")
    f:SetSize(360, 340)
    f:SetPoint("CENTER", UIParent, "CENTER", -220, 40)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(215)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self.userMoved = true
    end)

    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 14,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        f:SetBackdropColor(0.05, 0.05, 0.08, 0.96)
        f:SetBackdropBorderColor(0.40, 0.72, 0.55, 0.95)
    end

    if UISpecialFrames then
        table.insert(UISpecialFrames, "ChainSenseZonePrepFrame")
    end

    local header = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -10)
    header:SetPoint("TOPRIGHT", f, "TOPRIGHT", -32, -10)
    header:SetJustifyH("LEFT")
    header:SetWordWrap(false)
    f.header = header

    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    if closeBtn then
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -2, -2)
        closeBtn:SetScript("OnClick", function() f:Hide() end)
    end

    local sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
    sub:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -2)
    sub:SetJustifyH("LEFT")
    sub:SetText(ns.Colorize("Buy before going • Shift+Click item to link for AH", "Muted"))

    -- Filter buttons: All | Vendor | AH
    f.filterButtons = {}
    local filters = {
        { key = "ALL",    text = "[All]",    x = 12 },
        { key = "Vendor", text = "[Vendor]", x = 52 },
        { key = "AH",     text = "[AH]",     x = 114 },
    }
    for _, cfg in ipairs(filters) do
        local b = CreateFrame("Button", nil, f)
        b:SetSize(56, 16)
        b:SetPoint("TOPLEFT", f, "TOPLEFT", cfg.x, -42)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("LEFT", b, "LEFT", 0, 0)
        lbl:SetJustifyH("LEFT")
        b.label = lbl
        b.baseText = cfg.text
        b:SetScript("OnClick", function()
            activeFilter = cfg.key
            RenderPrepList()
        end)
        f.filterButtons[cfg.key] = b
    end

    local scrollFrame = CreateResilientScrollFrame("ChainSenseZonePrepScroll", f)
    scrollFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -64)
    scrollFrame:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, -64)
    scrollFrame:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 12)
    f.scrollFrame = scrollFrame

    local listChild = CreateFrame("Frame", nil, scrollFrame)
    listChild:SetWidth(315)
    listChild:SetHeight(240)
    if scrollFrame.SetScrollChild then
        scrollFrame:SetScrollChild(listChild)
    end
    f.listChild = listChild

    local emptyText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    emptyText:SetPoint("CENTER", scrollFrame, "CENTER", 0, 0)
    emptyText:SetText(ns.Colorize("No items match this filter.", "Muted"))
    emptyText:Hide()
    f.emptyText = emptyText

    f:Hide()
    prepFrame = f
    return f
end

local function PositionPrepFrame(f)
    if f.userMoved then return end
    f:ClearAllPoints()
    if WorldMapFrame and WorldMapFrame:IsShown() then
        f:SetPoint("TOPLEFT", WorldMapFrame, "TOPRIGHT", 6, -40)
    else
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    end
end

local function TogglePrepFrame()
    local f = GetOrCreatePrepFrame()
    if f:IsShown() then
        f:Hide()
        return
    end
    PositionPrepFrame(f)
    f:Show()
    if f.Raise then f:Raise() end
    RenderPrepList()
end

local function GetOrCreateMapButton()
    if mapButton or not WorldMapFrame then
        return mapButton
    end

    local parent = WorldMapFrame.BorderFrame or WorldMapFrame
    local b = CreateFrame("Button", "ChainSenseZonePrepButton", parent, "BackdropTemplate")
    b:SetSize(84, 22)
    b:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 12, 10)
    b:SetFrameStrata("DIALOG")
    b:SetFrameLevel(205)

    if b.SetBackdrop then
        b:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 10,
            insets = { left = 2, right = 2, top = 2, bottom = 2 },
        })
        b:SetBackdropColor(0.06, 0.08, 0.09, 0.94)
        b:SetBackdropBorderColor(0.40, 0.72, 0.55, 0.9)
    end

    local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lbl:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.label = lbl

    b:SetScript("OnClick", function()
        TogglePrepFrame()
    end)

    b:SetScript("OnEnter", function(self)
        if self.SetBackdropBorderColor then
            self:SetBackdropBorderColor(0.55, 0.92, 0.72, 1.0)
        end
        if GameTooltip and not GameTooltip:IsForbidden() then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine("ChainSense — Zone Prep", 0.40, 0.80, 0.60)
            GameTooltip:AddLine(("Click to view %d buyable quest item%s for %s"):format(
                #currentItems,
                #currentItems == 1 and "" or "s",
                GetMapDisplayName(currentMapID)
            ), 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)

    b:SetScript("OnLeave", function(self)
        if self.SetBackdropBorderColor then
            self:SetBackdropBorderColor(0.40, 0.72, 0.55, 0.9)
        end
        if GameTooltip then GameTooltip:Hide() end
    end)

    b:Hide()
    mapButton = b
    return b
end

local function RefreshZonePrepUI()
    if not WorldMapFrame then
        return
    end

    local btn = GetOrCreateMapButton()
    if not ns.GetDB().zonePrep or not WorldMapFrame:IsShown() then
        if btn then btn:Hide() end
        if prepFrame and not ns.GetDB().zonePrep then
            prepFrame:Hide()
        end
        return
    end

    local mapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
    if not mapID or ns.IsSecret(mapID) or type(mapID) ~= "number" or mapID <= 0 then
        currentMapID = nil
        currentItems = {}
        if btn then btn:Hide() end
        return
    end

    currentMapID = mapID
    currentItems = (ns.GetZonePrepItems and ns.GetZonePrepItems(mapID)) or {}

    if #currentItems > 0 then
        if btn then
            btn.label:SetText(ns.Colorize(("Prep (%d)"):format(#currentItems), "Profession"))
            btn:Show()
            if btn.Raise then btn:Raise() end
        end
        if prepFrame and prepFrame:IsShown() then
            RenderPrepList()
        end
    else
        if btn then btn:Hide() end
        if prepFrame and prepFrame:IsShown() then
            RenderPrepList()
        end
    end
end

ns.RefreshZonePrepUI = RefreshZonePrepUI

ns.OnInit(function()
    if WorldMapFrame then
        if WorldMapFrame.SetMapID then
            hooksecurefunc(WorldMapFrame, "SetMapID", function()
                RefreshZonePrepUI()
            end)
        end
        if WorldMapFrame.HookScript then
            WorldMapFrame:HookScript("OnShow", function()
                RefreshZonePrepUI()
            end)
            WorldMapFrame:HookScript("OnHide", function()
                if mapButton then mapButton:Hide() end
            end)
        end
    end

    local ev = CreateFrame("Frame")
    ev:RegisterEvent("BAG_UPDATE_DELAYED")
    ev:RegisterEvent("QUEST_TURNED_IN")
    ev:SetScript("OnEvent", function()
        if WorldMapFrame and WorldMapFrame:IsShown() then
            RefreshZonePrepUI()
        elseif prepFrame and prepFrame:IsShown() then
            if currentMapID then
                currentItems = (ns.GetZonePrepItems and ns.GetZonePrepItems(currentMapID)) or {}
                RenderPrepList()
            end
        end
    end)
end)
