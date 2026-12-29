local _, ns = ...

local mapButton = nil
local xpBadge = nil
local prepFrame = nil
local questsFrame = nil
local rowButtons = {}
local questRowButtons = {}
local currentMapID = nil
local currentItems = {}
local currentXP = nil
local activeFilter = "ALL"      -- "ALL" | "MYLV" | "Vendor" | "AH"
local activeQuestTier = "ALL"   -- "ALL" | "green" | "yellow" | "orange" | "red" | "grey"

local READY_CHECK_ICON = "|TInterface\\RaidFrame\\ReadyCheck-Ready:11:11|t"

local function FormatCompactXP(xp)
    if not xp or xp <= 0 then
        return "0"
    end
    if xp >= 100000 then
        return ("%dk"):format(math.floor(xp / 1000 + 0.5))
    elseif xp >= 1000 then
        return ("%.1fk"):format(xp / 1000)
    end
    return tostring(math.floor(xp))
end

local function FormatExactXP(xp)
    local s = tostring(math.floor(xp or 0))
    local formatted = s
    while true do
        local nextStr, k = formatted:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
        formatted = nextStr
        if k == 0 then break end
    end
    return formatted
end

local function BuildZoneXPSummaryLine(xpData)
    if not xpData then
        return nil
    end
    if xpData.isMaxLevel then
        if xpData.totalCount > 0 then
            return ns.Colorize(("XP: Max Lv (%d quests)"):format(xpData.totalCount), "Muted")
        end
        return nil
    end

    local parts = {}
    if xpData.green.count > 0 then
        parts[#parts + 1] = ns.Colorize("G " .. FormatCompactXP(xpData.green.xp), "Final")
    end
    if xpData.yellow.count > 0 then
        parts[#parts + 1] = ns.Colorize("Y " .. FormatCompactXP(xpData.yellow.xp), "Story")
    end
    if xpData.orange.count > 0 then
        parts[#parts + 1] = ns.Colorize("O " .. FormatCompactXP(xpData.orange.xp), "Raid")
    end
    if xpData.red.count > 0 then
        parts[#parts + 1] = ns.Colorize("R " .. FormatCompactXP(xpData.red.xp), "Elite")
    end
    if #parts == 0 and xpData.grey.count > 0 then
        parts[#parts + 1] = ns.Colorize("Grey " .. FormatCompactXP(xpData.grey.xp), "Standalone")
    end
    if #parts == 0 then
        return nil
    end
    return ns.Colorize("XP:", "Muted") .. " " .. table.concat(parts, "  ")
end

local function PopulateZoneXPTooltip(tooltip, xpData, zoneName)
    if not tooltip or not xpData then
        return
    end
    local lvlSuffix = xpData.playerLevel and (" (Lv " .. xpData.playerLevel .. ")") or ""
    tooltip:AddLine(("%s — Quest XP%s"):format(zoneName or "Zone", lvlSuffix), 1.00, 0.82, 0.00)

    if xpData.isMaxLevel then
        tooltip:AddLine(ns.Colorize("Max level — quests award gold instead of XP.", "Muted"), 1, 1, 1, true)
    end

    local function addTierRow(label, bucket, colorKey, alwaysShow)
        if not alwaysShow and bucket.count == 0 then
            return
        end
        local qWord = (bucket.count == 1) and "quest" or "quests"
        local right = ("%d %s — %s XP"):format(bucket.count, qWord, FormatExactXP(bucket.xp))
        if tooltip.AddDoubleLine then
            tooltip:AddDoubleLine(ns.Colorize(label, colorKey), ns.Colorize(right, colorKey))
        else
            tooltip:AddLine(ns.Colorize(label .. ": " .. right, colorKey), 1, 1, 1, false)
        end
    end

    addTierRow("Green quests", xpData.green, "Final", true)
    addTierRow("Yellow quests", xpData.yellow, "Story", true)
    addTierRow("Orange quests", xpData.orange, "Raid", false)
    addTierRow("Red quests", xpData.red, "Elite", true)
    addTierRow("Grey quests", xpData.grey, "Standalone", false)

    tooltip:AddLine(" ")
    local totalText = ("%s XP (%d %s)"):format(
        FormatExactXP(xpData.activeXP),
        xpData.activeCount,
        xpData.activeCount == 1 and "quest" or "quests"
    )
    if not xpData.isMaxLevel and UnitXPMax then
        local maxXP = UnitXPMax("player")
        if not ns.IsSecret(maxXP) and type(maxXP) == "number" and maxXP > 0 and xpData.activeXP > 0 then
            local pct = math.floor((xpData.activeXP / maxXP) * 100 + 0.5)
            totalText = totalText .. ("  •  %d%% of Lv %d"):format(pct, xpData.playerLevel or 0)
        end
    end
    if tooltip.AddDoubleLine then
        tooltip:AddDoubleLine(ns.Colorize("Total (G/Y/O/R)", "Muted"), "|cffffffff" .. totalText .. "|r")
    else
        tooltip:AddLine(ns.Colorize("Total (G/Y/O/R): ", "Muted") .. "|cffffffff" .. totalText .. "|r", 1, 1, 1, false)
    end

    if xpData.grey.count > 0 and xpData.grey.xp > 0 then
        local allText = ("%s XP (%d quests)"):format(FormatExactXP(xpData.totalXP), xpData.totalCount)
        if tooltip.AddDoubleLine then
            tooltip:AddDoubleLine(ns.Colorize("Incl. Grey", "Standalone"), ns.Colorize(allText, "Standalone"))
        end
    end

    if xpData.unknownXpCount and xpData.unknownXpCount > 0 then
        tooltip:AddLine(ns.Colorize(("Note: %d quest%s in this area had no recorded XP in QuestieDB."):format(
            xpData.unknownXpCount,
            xpData.unknownXpCount == 1 and "" or "s"
        ), "Muted"), 1, 1, 1, true)
    end

    tooltip:AddLine(ns.Colorize("Excludes completed, repeatable, and unavailable quests.", "Muted"), 1, 1, 1, true)
    tooltip:AddLine(" ")
    tooltip:AddLine("Click to view full list of quests", 0.55, 0.80, 1.00)
end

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
        local maxScroll = (self.GetVerticalScrollRange and self.GetVerticalScrollRange()) or 0
        if ns.IsSecret(cur) or type(cur) ~= "number" then cur = 0 end
        if ns.IsSecret(maxScroll) or type(maxScroll) ~= "number" or maxScroll < 0 then maxScroll = 0 end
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

local function GetPlayerLevel()
    local lvl = UnitLevel and UnitLevel("player")
    if not ns.IsSecret(lvl) and type(lvl) == "number" and lvl > 0 then
        return lvl
    end
    return nil
end

local function GetPlayerHeaderTag()
    local lvl = GetPlayerLevel()
    local className = UnitClass and select(1, UnitClass("player"))
    if ns.IsSecret(className) then className = nil end
    if lvl and className and className ~= "" then
        return ("Lv %d %s"):format(lvl, className)
    elseif lvl then
        return ("Lv %d"):format(lvl)
    end
    return nil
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

-- Color quest level relative to player level (classic difficulty palette)
local function FormatQuestLevelBadge(entry, playerLevel)
    local minL = entry.minQuestLevel
    local maxL = entry.maxQuestLevel
    if not minL then
        return ""
    end

    local text = (maxL and maxL ~= minL)
        and ("Lv %d-%d"):format(minL, maxL)
        or ("Lv %d"):format(minL)

    if not playerLevel then
        return ns.Colorize(text, "Muted")
    end

    -- Red if minimum required level is above player's current level or quest is 5+ levels higher
    if (entry.minReqLevel and entry.minReqLevel > playerLevel) or (minL >= playerLevel + 5) then
        return ns.Colorize(text, "Elite")
    elseif minL >= playerLevel + 3 then
        return ns.Colorize(text, "Raid")      -- orange
    elseif minL >= playerLevel - 2 then
        return ns.Colorize(text, "Story")     -- yellow
    elseif (maxL or minL) >= playerLevel - 7 then
        return ns.Colorize(text, "Final")     -- green
    else
        return ns.Colorize(text, "Standalone") -- grey (trivial)
    end
end

local function FormatCountPrefix(entry)
    if not entry.totalCount or entry.totalCount <= 0 then
        return ""
    end
    local suffix = entry.countExact and "x " or "+x "
    return ns.Colorize(tostring(entry.totalCount) .. suffix, "Story")
end

local function FormatOwnedBadge(entry, owned)
    local need = entry.totalCount
    if need and need > 0 then
        if owned >= need then
            return READY_CHECK_ICON .. " " .. ns.Colorize(("%d/%d"):format(owned, need), "Final")
        elseif owned > 0 then
            return ns.Colorize(("%d/%d"):format(owned, need), "Short")
        end
        return ""
    elseif owned > 0 then
        return ns.Colorize(("Have %d"):format(owned), "Final")
    end
    return ""
end

local function IsItemRelevantForLevel(entry, playerLevel)
    if not playerLevel then
        return true
    end
    if entry.minReqLevel and entry.minReqLevel > (playerLevel + 2) then
        return false
    end
    local topLevel = entry.maxQuestLevel or entry.minQuestLevel
    if topLevel then
        if ns.ClassifyQuestDifficulty then
            if ns.ClassifyQuestDifficulty(topLevel, playerLevel) == "grey" then
                return false
            end
        elseif topLevel < (playerLevel - 8) then
            return false
        end
    end
    if (not entry.minReqLevel or entry.minReqLevel > playerLevel)
        and entry.minQuestLevel and entry.minQuestLevel > (playerLevel + 6) then
        return false
    end
    return true
end

local function GetFilteredItems()
    if activeFilter == "ALL" then
        return currentItems
    end
    local playerLevel = GetPlayerLevel()
    local out = {}
    for i = 1, #currentItems do
        local item = currentItems[i]
        if activeFilter == "MYLV" then
            if IsItemRelevantForLevel(item, playerLevel) then
                out[#out + 1] = item
            end
        elseif item.source == activeFilter then
            out[#out + 1] = item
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
    local playerLevel = GetPlayerLevel()
    local playerTag = GetPlayerHeaderTag()
    local playerSuffix = playerTag and ("  •  " .. playerTag) or ""

    prepFrame.header:SetText(("|cffffd100%s|r  %s"):format(
        zoneName,
        ns.Colorize(("(%d items%s)"):format(#filtered, playerSuffix), "Muted")
    ))

    if prepFrame.xpLine then
        local xpText = BuildZoneXPSummaryLine(currentXP)
        if xpText then
            prepFrame.xpLine:SetText(xpText)
            prepFrame.xpLine:Show()
        else
            prepFrame.xpLine:SetText(ns.Colorize("XP: No uncompleted quest XP data for this area", "Muted"))
            prepFrame.xpLine:Show()
        end
    end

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
            btn:SetWidth(385)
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
            leftLbl:SetPoint("RIGHT", rightLbl, "LEFT", -8, 0)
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
                local dropNote = item.alsoDrops and " (also drops from mobs)" or ""
                if item.source == "Vendor" then
                    local soldBy = item.vendorName and (" (" .. item.vendorName .. ")") or ""
                    GameTooltip:AddLine(ns.Colorize("Source: Vendor" .. soldBy .. dropNote, "Profession"), 1, 1, 1, true)
                else
                    GameTooltip:AddLine(ns.Colorize("Source: Auction House / Crafted" .. dropNote, "Story"), 1, 1, 1, true)
                end
                local owned = GetOwnedCount(item.itemID)
                if item.totalCount and item.totalCount > 0 then
                    local needStr = tostring(item.totalCount) .. (item.countExact and "" or "+")
                    local colorKey = (owned >= item.totalCount) and "Final" or "Short"
                    GameTooltip:AddLine(ns.Colorize(("Need: %s  •  In bags/bank: %d"):format(needStr, owned), colorKey), 1, 1, 1, false)
                elseif owned > 0 then
                    GameTooltip:AddLine(ns.Colorize(("In bags/bank: %d"):format(owned), "Final"), 1, 1, 1, false)
                end
                if item.quests and #item.quests > 0 then
                    local pLvl = GetPlayerLevel()
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Required for:", 0.30, 0.65, 1.00)
                    for q = 1, #item.quests do
                        local qEntry = item.quests[q]
                        local qtyStr = qEntry.count and (ns.Colorize(qEntry.count .. "x ", "Story")) or ""
                        local lvlParts = {}
                        if qEntry.level then
                            lvlParts[#lvlParts + 1] = "Lv " .. qEntry.level
                        end
                        if qEntry.reqLevel and qEntry.reqLevel ~= qEntry.level then
                            if pLvl and qEntry.reqLevel > pLvl then
                                lvlParts[#lvlParts + 1] = ns.Colorize("Req " .. qEntry.reqLevel, "Elite")
                            else
                                lvlParts[#lvlParts + 1] = "Req " .. qEntry.reqLevel
                            end
                        end
                        local lvl = (#lvlParts > 0) and ns.Colorize(" (" .. table.concat(lvlParts, ", ") .. ")", "Muted") or ""
                        local qInfo = ns.GetChainInfo and ns.GetChainInfo(qEntry.id)
                        local tag = qInfo and ns.FormatLogTag and ns.FormatLogTag(qInfo)
                        local tagStr = tag and (" " .. tag) or ""
                        GameTooltip:AddLine("  " .. qtyStr .. "|cffffffff" .. qEntry.name .. "|r" .. lvl .. tagStr, 1, 1, 1, false)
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

        local qtyPrefix = FormatCountPrefix(entry)
        local lvlBadge = FormatQuestLevelBadge(entry, playerLevel)
        local owned = GetOwnedCount(entry.itemID)
        local ownBadge = FormatOwnedBadge(entry, owned)
        local srcTag = (entry.source == "Vendor")
            and ns.Colorize("[Vendor]", "Profession")
            or ns.Colorize("[AH]", "Story")

        local rightParts = {}
        if lvlBadge ~= "" then rightParts[#rightParts + 1] = lvlBadge end
        if ownBadge ~= "" then rightParts[#rightParts + 1] = ownBadge end
        rightParts[#rightParts + 1] = srcTag

        btn.leftLbl:SetText(qtyPrefix .. qualityHex .. displayName .. "|r")
        btn.rightLbl:SetText(table.concat(rightParts, "  "))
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

    prepFrame.listChild:SetHeight(math.max(250, #filtered * rowHeight + 4))
    if prepFrame.scrollFrame and prepFrame.scrollFrame.SetVerticalScroll then
        prepFrame.scrollFrame:SetVerticalScroll(0)
    end
end

local function GetOrCreatePrepFrame()
    if prepFrame then
        return prepFrame
    end

    local f = CreateFrame("Frame", "ChainSenseZonePrepFrame", UIParent, "BackdropTemplate")
    f:SetSize(430, 360)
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

    local xpStrip = CreateFrame("Button", nil, f)
    xpStrip:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -2)
    xpStrip:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -2)
    xpStrip:SetHeight(14)
    xpStrip:EnableMouse(true)
    local xpLine = xpStrip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    xpLine:SetAllPoints(xpStrip)
    xpLine:SetJustifyH("LEFT")
    xpLine:SetWordWrap(false)
    f.xpLine = xpLine
    xpStrip:SetScript("OnClick", function()
        if ns.ToggleZoneQuestsFrame then
            ns.ToggleZoneQuestsFrame()
        end
    end)
    xpStrip:SetScript("OnEnter", function(self)
        if currentXP and GameTooltip and not GameTooltip:IsForbidden() then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            PopulateZoneXPTooltip(GameTooltip, currentXP, GetMapDisplayName(currentMapID))
            GameTooltip:Show()
        end
    end)
    xpStrip:SetScript("OnLeave", function()
        if GameTooltip then GameTooltip:Hide() end
    end)

    local sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT", xpStrip, "BOTTOMLEFT", 0, -2)
    sub:SetPoint("TOPRIGHT", xpStrip, "BOTTOMRIGHT", 0, -2)
    sub:SetJustifyH("LEFT")
    sub:SetText(ns.Colorize("Buy before going • Sorted by quest level • Shift+Click to link for AH", "Muted"))

    -- Filter buttons: All | My Lv | Vendor | AH
    f.filterButtons = {}
    local filters = {
        { key = "ALL",    text = "[All]",    x = 12,  w = 38 },
        { key = "MYLV",   text = "[My Lv]",  x = 54,  w = 54 },
        { key = "Vendor", text = "[Vendor]", x = 112, w = 60 },
        { key = "AH",     text = "[AH]",     x = 176, w = 40 },
    }
    for _, cfg in ipairs(filters) do
        local b = CreateFrame("Button", nil, f)
        b:SetSize(cfg.w, 16)
        b:SetPoint("TOPLEFT", f, "TOPLEFT", cfg.x, -56)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("LEFT", b, "LEFT", 0, 0)
        lbl:SetJustifyH("LEFT")
        b.label = lbl
        b.baseText = cfg.text
        b:SetScript("OnClick", function()
            activeFilter = cfg.key
            ns.GetDB().prepFilter = cfg.key
            RenderPrepList()
        end)
        f.filterButtons[cfg.key] = b
    end

    local scrollFrame = CreateResilientScrollFrame("ChainSenseZonePrepScroll", f)
    scrollFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -78)
    scrollFrame:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, -78)
    scrollFrame:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 12)
    f.scrollFrame = scrollFrame

    local listChild = CreateFrame("Frame", nil, scrollFrame)
    listChild:SetWidth(385)
    listChild:SetHeight(250)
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

--------------------------------------------------------------------------------
-- Zone Quests Popup (Click XP pill to see every quest counted for the zone)
--------------------------------------------------------------------------------
local TIER_COLOR_KEY = {
    green  = "Final",
    yellow = "Story",
    orange = "Raid",
    red    = "Elite",
    grey   = "Standalone",
}

local function IsQuestInPlayerLog(qid)
    if C_QuestLog and C_QuestLog.IsOnQuest then
        local ok, onQuest = pcall(C_QuestLog.IsOnQuest, qid)
        if ok and not ns.IsSecret(onQuest) and onQuest then
            return true
        end
    end
    return false
end

local function GetFilteredZoneQuests()
    local list = currentXP and currentXP.quests or {}
    if activeQuestTier == "ALL" then
        return list
    end
    local out = {}
    for i = 1, #list do
        if list[i].tier == activeQuestTier then
            out[#out + 1] = list[i]
        end
    end
    return out
end

local function RenderQuestList()
    if not questsFrame or not questsFrame:IsShown() then
        return
    end

    local zoneName = GetMapDisplayName(currentMapID)
    local filtered = GetFilteredZoneQuests()
    local playerTag = GetPlayerHeaderTag()
    local playerSuffix = playerTag and ("  •  " .. playerTag) or ""

    questsFrame.header:SetText(("|cffffd100%s|r  %s"):format(
        zoneName,
        ns.Colorize(("(%d %s%s)"):format(#filtered, #filtered == 1 and "quest" or "quests", playerSuffix), "Muted")
    ))

    local sumXP = 0
    for i = 1, #filtered do
        sumXP = sumXP + (filtered[i].xp or 0)
    end
    local pctText = ""
    if currentXP and not currentXP.isMaxLevel and sumXP > 0 and UnitXPMax then
        local maxXP = UnitXPMax("player")
        if not ns.IsSecret(maxXP) and type(maxXP) == "number" and maxXP > 0 then
            local pct = math.floor((sumXP / maxXP) * 100 + 0.5)
            pctText = ("  •  %d%% of Lv %d"):format(pct, currentXP.playerLevel or 0)
        end
    end
    questsFrame.sub:SetText(ns.Colorize(("Total: %s XP%s  •  Click chain quest to inspect"):format(
        FormatExactXP(sumXP), pctText
    ), "Muted"))

    for key, btn in pairs(questsFrame.filterButtons) do
        local count = 0
        if key == "ALL" then
            count = currentXP and currentXP.quests and #currentXP.quests or 0
        elseif currentXP and currentXP[key] then
            count = currentXP[key].count or 0
        end
        local text = ("%s(%d)"):format(btn.shortLabel, count)
        if key == activeQuestTier then
            btn.label:SetText(ns.Colorize("[" .. text .. "]", btn.colorKey or "Story"))
        else
            btn.label:SetText(ns.Colorize(text, "Muted"))
        end
    end

    local rowHeight = 20
    for i = 1, #filtered do
        local q = filtered[i]
        local btn = questRowButtons[i]
        if not btn then
            btn = CreateFrame("Button", nil, questsFrame.listChild)
            btn:SetHeight(rowHeight)
            btn:SetWidth(385)
            if btn.SetHighlightTexture then
                btn:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
            end

            local rightLbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            rightLbl:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
            rightLbl:SetJustifyH("RIGHT")
            btn.rightLbl = rightLbl

            local leftLbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            leftLbl:SetPoint("LEFT", btn, "LEFT", 4, 0)
            leftLbl:SetPoint("RIGHT", rightLbl, "LEFT", -8, 0)
            leftLbl:SetJustifyH("LEFT")
            leftLbl:SetWordWrap(false)
            btn.leftLbl = leftLbl

            btn:SetScript("OnEnter", function(self)
                local qe = self.questEntry
                if not qe or not GameTooltip or GameTooltip:IsForbidden() then
                    return
                end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                local colorKey = TIER_COLOR_KEY[qe.tier] or "Story"
                GameTooltip:AddLine(ns.Colorize(qe.name, colorKey) .. " " .. ns.Colorize("#" .. tostring(qe.id), "Muted"), 1, 1, 1, true)

                local metaParts = {}
                if qe.level then metaParts[#metaParts + 1] = "Lv " .. qe.level end
                if qe.reqLevel and qe.reqLevel ~= qe.level then
                    metaParts[#metaParts + 1] = "Req " .. qe.reqLevel
                end
                metaParts[#metaParts + 1] = FormatExactXP(qe.xp) .. " XP"
                if IsQuestInPlayerLog(qe.id) then
                    metaParts[#metaParts + 1] = ns.Colorize("In Quest Log", "Breadcrumb")
                end
                GameTooltip:AddLine(ns.Colorize(table.concat(metaParts, "  •  "), "Muted"), 1, 1, 1, false)

                local d = ns.GetQuestStepDetails and ns.GetQuestStepDetails(qe.id)
                if d then
                    if d.starterName or d.finisherName then
                        GameTooltip:AddLine(" ")
                        if d.starterName then
                            GameTooltip:AddLine(ns.Colorize("Start: ", "Muted") .. "|cffffffff" .. d.starterName .. "|r", 1, 1, 1, true)
                        end
                        if d.finisherName then
                            GameTooltip:AddLine(ns.Colorize("Turn-in: ", "Muted") .. "|cffffffff" .. d.finisherName .. "|r", 1, 1, 1, true)
                        end
                    end
                    if d.objectives and #d.objectives > 0 then
                        GameTooltip:AddLine(" ")
                        for o = 1, math.min(3, #d.objectives) do
                            GameTooltip:AddLine("  " .. d.objectives[o], 0.9, 0.9, 0.9, true)
                        end
                    end
                end

                local info = ns.GetChainInfo and ns.GetChainInfo(qe.id)
                if info and info.isChain and info.steps and #info.steps > 1 then
                    GameTooltip:AddLine(" ")
                    local line1 = ns.FormatDetailSummary and ns.FormatDetailSummary(info)
                    if line1 then
                        GameTooltip:AddLine(line1, 1, 1, 1, true)
                    end
                    if ns.AddChainStepsToTooltip then
                        ns.AddChainStepsToTooltip(GameTooltip, info, "  ")
                    end
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("Click to open Chain Inspector", 0.55, 0.80, 1.00)
                end

                GameTooltip:Show()
            end)

            btn:SetScript("OnLeave", function()
                if GameTooltip then GameTooltip:Hide() end
            end)

            btn:SetScript("OnClick", function(self)
                local qe = self.questEntry
                if not qe then return end
                local info = ns.GetChainInfo and ns.GetChainInfo(qe.id)
                if info and info.isChain and info.steps and #info.steps > 1 and ns.OpenChainViewer then
                    if GameTooltip then GameTooltip:Hide() end
                    ns.OpenChainViewer(info, questsFrame, true)
                end
            end)

            questRowButtons[i] = btn
        end

        btn.questEntry = q
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", questsFrame.listChild, "TOPLEFT", 0, -((i - 1) * rowHeight))

        local colorKey = TIER_COLOR_KEY[q.tier] or "Story"
        local lvlPrefix = ns.Colorize(("[%d] "):format(q.level or 0), colorKey)
        local inLogTag = IsQuestInPlayerLog(q.id) and (" " .. ns.Colorize("[In Log]", "Breadcrumb")) or ""
        local info = ns.GetChainInfo and ns.GetChainInfo(q.id)
        local chainTag = info and ns.FormatLogTag and ns.FormatLogTag(info)
        local chainSuffix = chainTag and (" " .. chainTag) or ""

        btn.leftLbl:SetText(lvlPrefix .. ns.Colorize(q.name, colorKey) .. inLogTag)
        btn.rightLbl:SetText(ns.Colorize(FormatExactXP(q.xp) .. " XP", "Muted") .. chainSuffix)
        btn:Show()
    end

    for i = #filtered + 1, #questRowButtons do
        questRowButtons[i].questEntry = nil
        questRowButtons[i]:Hide()
    end

    if #filtered == 0 then
        questsFrame.emptyText:Show()
    else
        questsFrame.emptyText:Hide()
    end

    questsFrame.listChild:SetHeight(math.max(250, #filtered * rowHeight + 4))
    if questsFrame.scrollFrame and questsFrame.scrollFrame.SetVerticalScroll then
        questsFrame.scrollFrame:SetVerticalScroll(0)
    end
end

local function GetOrCreateQuestsFrame()
    if questsFrame then
        return questsFrame
    end

    local f = CreateFrame("Frame", "ChainSenseZoneQuestsFrame", UIParent, "BackdropTemplate")
    f:SetSize(430, 380)
    f:SetPoint("CENTER", UIParent, "CENTER", 220, 40)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(216)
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
        f:SetBackdropBorderColor(0.75, 0.64, 0.28, 0.95)
    end

    if UISpecialFrames then
        table.insert(UISpecialFrames, "ChainSenseZoneQuestsFrame")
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
    sub:SetWordWrap(false)
    f.sub = sub

    f.filterButtons = {}
    local tierFilters = {
        { key = "ALL",    short = "All",  colorKey = "Story",      x = 12,  w = 56 },
        { key = "green",  short = "G",    colorKey = "Final",      x = 72,  w = 48 },
        { key = "yellow", short = "Y",    colorKey = "Story",      x = 124, w = 48 },
        { key = "orange", short = "O",    colorKey = "Raid",       x = 176, w = 48 },
        { key = "red",    short = "R",    colorKey = "Elite",      x = 228, w = 48 },
        { key = "grey",   short = "Grey", colorKey = "Standalone", x = 280, w = 64 },
    }
    for _, cfg in ipairs(tierFilters) do
        local b = CreateFrame("Button", nil, f)
        b:SetSize(cfg.w, 16)
        b:SetPoint("TOPLEFT", f, "TOPLEFT", cfg.x, -44)
        local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lbl:SetPoint("LEFT", b, "LEFT", 0, 0)
        lbl:SetJustifyH("LEFT")
        b.label = lbl
        b.shortLabel = cfg.short
        b.colorKey = cfg.colorKey
        b:SetScript("OnClick", function()
            activeQuestTier = cfg.key
            RenderQuestList()
        end)
        f.filterButtons[cfg.key] = b
    end

    local scrollFrame = CreateResilientScrollFrame("ChainSenseZoneQuestsScroll", f)
    scrollFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -66)
    scrollFrame:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, -66)
    scrollFrame:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 12)
    f.scrollFrame = scrollFrame

    local listChild = CreateFrame("Frame", nil, scrollFrame)
    listChild:SetWidth(385)
    listChild:SetHeight(250)
    if scrollFrame.SetScrollChild then
        scrollFrame:SetScrollChild(listChild)
    end
    f.listChild = listChild

    local emptyText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    emptyText:SetPoint("CENTER", scrollFrame, "CENTER", 0, 0)
    emptyText:SetText(ns.Colorize("No quests in this difficulty tier.", "Muted"))
    emptyText:Hide()
    f.emptyText = emptyText

    f:Hide()
    questsFrame = f
    return f
end

local function PositionQuestsFrame(f)
    if f.userMoved then return end
    f:ClearAllPoints()
    if WorldMapFrame and WorldMapFrame:IsShown() then
        f:SetPoint("TOPLEFT", WorldMapFrame, "TOPRIGHT", 6, -40)
    else
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    end
end

local function ToggleQuestsFrame()
    local f = GetOrCreateQuestsFrame()
    if f:IsShown() then
        f:Hide()
        return
    end
    PositionQuestsFrame(f)
    f:Show()
    if f.Raise then f:Raise() end
    RenderQuestList()
end

ns.ToggleZoneQuestsFrame = ToggleQuestsFrame

local function GetOrCreateXPBadge()
    if xpBadge or not WorldMapFrame then
        return xpBadge
    end

    local parent = WorldMapFrame.BorderFrame or WorldMapFrame
    local b = CreateFrame("Button", "ChainSenseZoneXPBadge", parent, "BackdropTemplate")
    b:SetSize(160, 22)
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
        b:SetBackdropColor(0.06, 0.07, 0.09, 0.94)
        b:SetBackdropBorderColor(0.75, 0.64, 0.28, 0.9)
    end

    local lbl = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lbl:SetPoint("CENTER", b, "CENTER", 0, 0)
    b.label = lbl

    b:SetScript("OnClick", function()
        if currentXP and currentXP.quests and #currentXP.quests > 0 then
            if GameTooltip then GameTooltip:Hide() end
            ToggleQuestsFrame()
        end
    end)

    b:SetScript("OnEnter", function(self)
        if self.SetBackdropBorderColor then
            self:SetBackdropBorderColor(1.00, 0.85, 0.35, 1.0)
        end
        if currentXP and GameTooltip and not GameTooltip:IsForbidden() then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            PopulateZoneXPTooltip(GameTooltip, currentXP, GetMapDisplayName(currentMapID))
            GameTooltip:Show()
        end
    end)

    b:SetScript("OnLeave", function(self)
        if self.SetBackdropBorderColor then
            self:SetBackdropBorderColor(0.75, 0.64, 0.28, 0.9)
        end
        if GameTooltip then GameTooltip:Hide() end
    end)

    b:Hide()
    xpBadge = b
    return b
end

local function RefreshZonePrepUI()
    if not WorldMapFrame then
        return
    end

    local btn = GetOrCreateMapButton()
    local xpBtn = GetOrCreateXPBadge()
    if not ns.GetDB().zonePrep or not WorldMapFrame:IsShown() then
        if btn then btn:Hide() end
        if xpBtn then xpBtn:Hide() end
        if not ns.GetDB().zonePrep then
            if prepFrame then prepFrame:Hide() end
            if questsFrame then questsFrame:Hide() end
        elseif currentMapID and ((prepFrame and prepFrame:IsShown()) or (questsFrame and questsFrame:IsShown())) then
            currentItems = (ns.GetZonePrepItems and ns.GetZonePrepItems(currentMapID)) or {}
            currentXP = (ns.GetZoneQuestXP and ns.GetZoneQuestXP(currentMapID)) or nil
            if prepFrame and prepFrame:IsShown() then RenderPrepList() end
            if questsFrame and questsFrame:IsShown() then RenderQuestList() end
        end
        return
    end

    local mapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
    if not mapID or ns.IsSecret(mapID) or type(mapID) ~= "number" or mapID <= 0 then
        currentMapID = nil
        currentItems = {}
        currentXP = nil
        if btn then btn:Hide() end
        if xpBtn then xpBtn:Hide() end
        return
    end

    currentMapID = mapID
    currentItems = (ns.GetZonePrepItems and ns.GetZonePrepItems(mapID)) or {}
    currentXP = (ns.GetZoneQuestXP and ns.GetZoneQuestXP(mapID)) or nil

    local showPrepBtn = (#currentItems > 0)
    if showPrepBtn and btn then
        btn.label:SetText(ns.Colorize(("Prep (%d)"):format(#currentItems), "Profession"))
        btn:Show()
        if btn.Raise then btn:Raise() end
    elseif btn then
        btn:Hide()
    end

    local xpText = BuildZoneXPSummaryLine(currentXP)
    if xpText and xpBtn then
        local parent = WorldMapFrame.BorderFrame or WorldMapFrame
        xpBtn:ClearAllPoints()
        if showPrepBtn and btn then
            xpBtn:SetPoint("LEFT", btn, "RIGHT", 6, 0)
        else
            xpBtn:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", 12, 10)
        end
        xpBtn.label:SetText(xpText)
        local textWidth = xpBtn.label.GetStringWidth and xpBtn.label:GetStringWidth()
        if ns.IsSecret(textWidth) or type(textWidth) ~= "number" or textWidth <= 0 then
            textWidth = 140
        end
        xpBtn:SetWidth(math.max(96, math.floor(textWidth + 18)))
        xpBtn:Show()
        if xpBtn.Raise then xpBtn:Raise() end
    elseif xpBtn then
        xpBtn:Hide()
    end

    if prepFrame and prepFrame:IsShown() then
        RenderPrepList()
    end
    if questsFrame and questsFrame:IsShown() then
        RenderQuestList()
    end
end

ns.RefreshZonePrepUI = RefreshZonePrepUI

ns.OnInit(function()
    local savedFilter = ns.GetDB().prepFilter
    if savedFilter == "ALL" or savedFilter == "MYLV" or savedFilter == "Vendor" or savedFilter == "AH" then
        activeFilter = savedFilter
    end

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
                if xpBadge then xpBadge:Hide() end
            end)
        end
    end

    local ev = CreateFrame("Frame")
    ev:RegisterEvent("BAG_UPDATE_DELAYED")
    ev:RegisterEvent("QUEST_TURNED_IN")
    ev:RegisterEvent("PLAYER_LEVEL_UP")
    ev:RegisterEvent("QUEST_ACCEPTED")
    ev:RegisterEvent("QUEST_REMOVED")
    ev:SetScript("OnEvent", function(_, event)
        if event == "QUEST_TURNED_IN" or event == "PLAYER_LEVEL_UP" then
            if ns.InvalidateZonePrepCache then
                ns.InvalidateZonePrepCache()
            end
            if WorldMapFrame and WorldMapFrame:IsShown() then
                RefreshZonePrepUI()
            elseif currentMapID and ((prepFrame and prepFrame:IsShown()) or (questsFrame and questsFrame:IsShown())) then
                currentItems = (ns.GetZonePrepItems and ns.GetZonePrepItems(currentMapID)) or {}
                currentXP = (ns.GetZoneQuestXP and ns.GetZoneQuestXP(currentMapID)) or nil
                if prepFrame and prepFrame:IsShown() then RenderPrepList() end
                if questsFrame and questsFrame:IsShown() then RenderQuestList() end
            end
        elseif event == "QUEST_ACCEPTED" or event == "QUEST_REMOVED" then
            if questsFrame and questsFrame:IsShown() then
                RenderQuestList()
            end
        elseif event == "BAG_UPDATE_DELAYED" then
            -- Only refresh bag/bank counts in place without recomputing zone quests
            if prepFrame and prepFrame:IsShown() then
                RenderPrepList()
            end
        end
    end)
end)
