local _, ns = ...

--------------------------------------------------------------------------------
-- Lightweight Chain Inspector Popup (Click any banner to inspect every step)
--------------------------------------------------------------------------------
local chainViewer = nil
local viewerRowButtons = {}

local function SetScrollOffset(scrollFrame, offset)
    if not scrollFrame then return end
    if scrollFrame.SetVerticalScroll then
        scrollFrame:SetVerticalScroll(offset)
    end
    local sb = scrollFrame.ScrollBar or (scrollFrame.GetName and scrollFrame:GetName() and _G[scrollFrame:GetName() .. "ScrollBar"])
    if sb and sb.SetValue then
        sb:SetValue(offset)
    end
end

local function CreateResilientScrollFrame(name, parent, stepSize)
    local sf = nil
    local templates = { "UIPanelScrollFrameTemplate", "ScrollFrameTemplate" }
    for i = 1, #templates do
        local ok, frame = pcall(CreateFrame, "ScrollFrame", name, parent, templates[i])
        if ok and frame then
            sf = frame
            break
        end
    end
    if not sf then
        sf = CreateFrame("ScrollFrame", name, parent)
    end

    local scrollStep = stepSize or 20
    if sf.EnableMouseWheel then
        sf:EnableMouseWheel(true)
    end
    if sf.SetScript then
        sf:SetScript("OnMouseWheel", function(self, delta)
            if not (self.GetVerticalScroll and self.SetVerticalScroll) then
                return
            end
            local cur = self:GetVerticalScroll() or 0
            local maxScroll = self.GetVerticalScrollRange and self:GetVerticalScrollRange() or 0
            if ns.IsSecret(cur) or type(cur) ~= "number" then cur = 0 end
            if ns.IsSecret(maxScroll) or type(maxScroll) ~= "number" then maxScroll = 0 end
            local nextScroll = math.max(0, math.min(maxScroll, cur - delta * scrollStep))
            SetScrollOffset(self, nextScroll)
        end)
    end
    return sf
end

local function ComputeChainLevelSpan(steps)
    if type(steps) ~= "table" then return nil end
    local minLv, maxLv = nil, nil
    for i = 1, #steps do
        local lv = steps[i] and steps[i].level
        if type(lv) == "number" and lv > 0 then
            if not minLv or lv < minLv then minLv = lv end
            if not maxLv or lv > maxLv then maxLv = lv end
        end
    end
    if not minLv then return nil end
    if minLv == maxLv then
        return ("Lv %d"):format(minLv)
    end
    return ("Lv %d–%d"):format(minLv, maxLv)
end

local function FormatStepRowText(idx, entry, info)
    local title = (ns.GetSafeQuestTitle and ns.GetSafeQuestTitle(entry.id))
        or ("Quest #" .. tostring(entry.id))
    local isCurrent = (idx == info.step)
    local isDone = (not isCurrent) and ((C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(entry.id)) or idx < info.step)

    local tagText = entry.tag and (" " .. ns.Colorize("[" .. entry.tag .. "]", entry.colorKey or "Muted")) or ""
    local lvlText = entry.level and ns.Colorize((" (Lv %d)"):format(entry.level), "Muted") or ""

    if isCurrent then
        return ns.Colorize(("» %d. %s"):format(idx, title), "Story") .. lvlText .. tagText
    elseif isDone then
        return "|TInterface\\RaidFrame\\ReadyCheck-Ready:11:11|t " .. ns.Colorize(("%d. %s"):format(idx, title), "Final") .. lvlText .. tagText
    else
        return ns.Colorize(("%d. "):format(idx), "Muted") .. "|cffffffff" .. title .. "|r" .. lvlText .. tagText
    end
end

local function RenderViewerDetails(viewer, stepIndex)
    if not viewer or not viewer.chainInfo or not viewer.chainInfo.steps then
        return
    end
    local info = viewer.chainInfo
    local entry = info.steps[stepIndex]
    if not entry then
        return
    end
    viewer.selectedStep = stepIndex

    -- Update row selection highlight
    for i = 1, #info.steps do
        local btn = viewerRowButtons[i]
        if btn and btn:IsShown() and btn.selBg then
            if i == stepIndex then
                btn.selBg:Show()
            else
                btn.selBg:Hide()
            end
        end
    end

    SetScrollOffset(viewer.detailObjScroll, 0)

    local d = ns.GetQuestStepDetails and ns.GetQuestStepDetails(entry.id)
    if not d then
        viewer.detailTitle:SetText("Quest #" .. tostring(entry.id))
        viewer.detailMeta:SetText(ns.Colorize("No additional details available.", "Muted"))
        viewer.detailObj:SetText("")
        if viewer.detailObjChild then
            viewer.detailObjChild:SetHeight(40)
        end
        viewer.detailNPC:SetText("")
        return
    end

    local stepLabel = ("Step %d/%d: "):format(stepIndex, #info.steps)
    local tagSuffix = d.tag and ("  " .. ns.Colorize("[" .. d.tag .. "]", d.colorKey or "Muted")) or ""
    viewer.detailTitle:SetText(ns.Colorize(stepLabel, "Muted") .. "|cffffd100" .. d.name .. "|r" .. tagSuffix)

    local playerLevel = UnitLevel and UnitLevel("player")
    if ns.IsSecret(playerLevel) or type(playerLevel) ~= "number" or playerLevel <= 0 then
        playerLevel = nil
    end
    local reqLocked = (d.reqLevel and playerLevel and d.reqLevel > playerLevel)

    local meta = {}
    if d.level then
        if d.reqLevel and (d.reqLevel ~= d.level or reqLocked) then
            local reqStr = reqLocked
                and ns.Colorize(("Req %d"):format(d.reqLevel), "Elite")
                or ns.Colorize(("Req %d"):format(d.reqLevel), "Muted")
            meta[#meta + 1] = ns.Colorize(("Lv %d ("):format(d.level), "Muted") .. reqStr .. ns.Colorize(")", "Muted")
        else
            meta[#meta + 1] = ns.Colorize(("Lv %d"):format(d.level), "Muted")
        end
    elseif d.reqLevel then
        local reqStr = ("Req Lv %d"):format(d.reqLevel)
        meta[#meta + 1] = ns.Colorize(reqStr, reqLocked and "Elite" or "Muted")
    end
    if d.zoneName then
        meta[#meta + 1] = ns.Colorize(d.zoneName, "Muted")
    end
    if d.xp then
        meta[#meta + 1] = ns.Colorize(("%d XP"):format(d.xp), "Muted")
    end
    if d.repText and d.repText ~= "" then
        meta[#meta + 1] = ns.Colorize(d.repText, "Muted")
    elseif d.hasRep then
        meta[#meta + 1] = ns.Colorize("Reputation", "Muted")
    end
    if stepIndex == info.step then
        meta[#meta + 1] = ns.Colorize("Current", "Story")
    elseif d.isCompleted or stepIndex < info.step then
        meta[#meta + 1] = ns.Colorize("Completed", "Final")
    end
    viewer.detailMeta:SetText(table.concat(meta, ns.Colorize(" • ", "Muted")))

    if d.objectives and #d.objectives > 0 then
        viewer.detailObj:SetText("|cffffffff" .. table.concat(d.objectives, "\n") .. "|r")
    else
        viewer.detailObj:SetText(ns.Colorize("No objective text recorded in QuestieDB.", "Muted"))
    end

    if viewer.detailObjChild then
        local objH = viewer.detailObj.GetStringHeight and viewer.detailObj:GetStringHeight()
        if ns.IsSecret(objH) or type(objH) ~= "number" or objH < 20 then
            objH = 40
        end
        viewer.detailObjChild:SetHeight(math.max(40, math.ceil(objH) + 8))
    end

    local npcParts = {}
    if d.starterName then
        npcParts[#npcParts + 1] = ns.Colorize("Start: ", "Muted") .. "|cffffffff" .. d.starterName .. "|r"
    end
    if d.finisherName then
        npcParts[#npcParts + 1] = ns.Colorize("Turn-in: ", "Muted") .. "|cffffffff" .. d.finisherName .. "|r"
    end
    viewer.detailNPC:SetText(table.concat(npcParts, "   "))
end

local function GetOrCreateChainViewer()
    if chainViewer then
        return chainViewer
    end

    local f = CreateFrame("Frame", "ChainSenseChainViewer", UIParent, "BackdropTemplate")
    f:SetSize(360, 396)
    f:SetPoint("CENTER", UIParent, "CENTER", 220, 40)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(220)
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
        f:SetBackdropBorderColor(0.35, 0.55, 0.85, 0.95)
    end

    if UISpecialFrames then
        table.insert(UISpecialFrames, "ChainSenseChainViewer")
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
    sub:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 20, -2)
    sub:SetJustifyH("LEFT")
    sub:SetWordWrap(false)
    sub:SetText(ns.Colorize("Click a step for details • Drag to move", "Muted"))
    f.sub = sub

    -- Scrollable list of steps (top section)
    local scrollFrame = CreateResilientScrollFrame("ChainSenseChainViewerScroll", f, 20)
    scrollFrame:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -44)
    scrollFrame:SetPoint("TOPRIGHT", f, "TOPRIGHT", -28, -44)
    scrollFrame:SetHeight(175)
    f.scrollFrame = scrollFrame

    local listChild = CreateFrame("Frame", nil, scrollFrame)
    listChild:SetWidth(315)
    listChild:SetHeight(175)
    if scrollFrame.SetScrollChild then
        scrollFrame:SetScrollChild(listChild)
    end
    f.listChild = listChild

    -- Divider line
    local divider = f:CreateTexture(nil, "ARTWORK")
    if divider and divider.SetColorTexture then
        divider:SetColorTexture(0.35, 0.35, 0.45, 0.7)
        divider:SetHeight(1)
        divider:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -225)
        divider:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -225)
    end

    -- Detail pane (bottom section)
    local detailTitle = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    detailTitle:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -233)
    detailTitle:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -233)
    detailTitle:SetJustifyH("LEFT")
    detailTitle:SetWordWrap(true)
    f.detailTitle = detailTitle

    local detailMeta = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    detailMeta:SetPoint("TOPLEFT", detailTitle, "BOTTOMLEFT", 0, -4)
    detailMeta:SetPoint("TOPRIGHT", detailTitle, "BOTTOMRIGHT", 0, -4)
    detailMeta:SetJustifyH("LEFT")
    detailMeta:SetWordWrap(true)
    f.detailMeta = detailMeta

    local detailNPC = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    detailNPC:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
    detailNPC:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 10)
    detailNPC:SetJustifyH("LEFT")
    detailNPC:SetWordWrap(true)
    f.detailNPC = detailNPC

    local detailObjScroll = CreateResilientScrollFrame("ChainSenseChainViewerObjScroll", f, 16)
    detailObjScroll:SetPoint("TOPLEFT", detailMeta, "BOTTOMLEFT", 0, -6)
    detailObjScroll:SetPoint("BOTTOMRIGHT", detailNPC, "TOPRIGHT", -16, 6)
    f.detailObjScroll = detailObjScroll

    local objChild = CreateFrame("Frame", nil, detailObjScroll)
    objChild:SetWidth(310)
    objChild:SetHeight(60)
    if detailObjScroll.SetScrollChild then
        detailObjScroll:SetScrollChild(objChild)
    end
    f.detailObjChild = objChild

    local detailObj = objChild:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    detailObj:SetPoint("TOPLEFT", objChild, "TOPLEFT", 0, 0)
    detailObj:SetPoint("TOPRIGHT", objChild, "TOPRIGHT", 0, 0)
    detailObj:SetJustifyH("LEFT")
    detailObj:SetJustifyV("TOP")
    detailObj:SetWordWrap(true)
    f.detailObj = detailObj

    f:Hide()
    chainViewer = f
    return f
end

function ns.ResetChainViewerPosition()
    if chainViewer then
        chainViewer.userMoved = false
        chainViewer:ClearAllPoints()
        chainViewer:SetPoint("CENTER", UIParent, "CENTER", 220, 40)
    end
end

local function OpenChainViewer(info, anchorOwner, allowToggle)
    if not info or not info.isChain or not info.steps or #info.steps <= 1 then
        return
    end
    local f = GetOrCreateChainViewer()

    if allowToggle and f:IsShown() and f.chainInfo and f.chainInfo.questID == info.questID then
        f:Hide()
        return
    end

    if not f.userMoved then
        f:ClearAllPoints()
        if anchorOwner and anchorOwner.IsShown and anchorOwner:IsShown() then
            f:SetPoint("TOPLEFT", anchorOwner, "TOPRIGHT", 8, 0)
        else
            f:SetPoint("CENTER", UIParent, "CENTER", 220, 40)
        end
    end

    f.chainInfo = info

    local headerText = ns.FormatDetailSummary(info) or (info.kind .. " (" .. info.step .. "/" .. info.total .. ")")
    f.header:SetText(headerText)

    local span = ComputeChainLevelSpan(info.steps)
    local subHint = "Click a step for details • Drag to move"
    if span then
        f.sub:SetText(ns.Colorize(span .. "  •  " .. subHint, "Muted"))
    else
        f.sub:SetText(ns.Colorize(subHint, "Muted"))
    end

    local steps = info.steps
    local rowHeight = 20
    for i = 1, #steps do
        local btn = viewerRowButtons[i]
        if not btn then
            btn = CreateFrame("Button", nil, f.listChild)
            btn:SetHeight(rowHeight)
            btn:SetWidth(315)
            if btn.SetHighlightTexture then
                btn:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
            end
            local selBg = btn:CreateTexture(nil, "BACKGROUND")
            if selBg and selBg.SetColorTexture then
                selBg:SetAllPoints(btn)
                selBg:SetColorTexture(0.25, 0.50, 0.85, 0.28)
                selBg:Hide()
            end
            btn.selBg = selBg
            local lbl = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            lbl:SetPoint("LEFT", btn, "LEFT", 4, 0)
            lbl:SetPoint("RIGHT", btn, "RIGHT", -4, 0)
            lbl:SetJustifyH("LEFT")
            lbl:SetWordWrap(false)
            btn.label = lbl
            btn:SetScript("OnClick", function(self)
                if self.stepIndex then
                    RenderViewerDetails(f, self.stepIndex)
                end
            end)
            viewerRowButtons[i] = btn
        end
        btn.stepIndex = i
        btn.label:SetText(FormatStepRowText(i, steps[i], info))
        btn:ClearAllPoints()
        btn:SetPoint("TOPLEFT", f.listChild, "TOPLEFT", 0, -((i - 1) * rowHeight))
        btn:Show()
    end

    for i = #steps + 1, #viewerRowButtons do
        viewerRowButtons[i]:Hide()
    end

    local viewportHeight = 175
    local totalHeight = #steps * rowHeight + 4
    f.listChild:SetHeight(math.max(viewportHeight, totalHeight))

    local currentStep = info.step or 1
    SetScrollOffset(f.scrollFrame, 0)
    local maxScroll = math.max(0, totalHeight - viewportHeight)
    if maxScroll > 0 and currentStep > 1 then
        local rowTop = (currentStep - 1) * rowHeight
        local targetScroll = math.max(0, math.min(maxScroll, rowTop - math.floor(viewportHeight / 2) + math.floor(rowHeight / 2)))
        SetScrollOffset(f.scrollFrame, targetScroll)
    end

    RenderViewerDetails(f, currentStep)
    f:Show()
    if f.Raise then
        f:Raise()
    end
end

ns.OpenChainViewer = OpenChainViewer

local function SyncOpenViewer(info, anchorOwner)
    if chainViewer and chainViewer:IsShown()
        and info and info.isChain and info.steps and #info.steps > 1 then
        if not chainViewer.chainInfo or chainViewer.chainInfo.questID ~= info.questID then
            OpenChainViewer(info, anchorOwner, false)
        end
    end
end

--------------------------------------------------------------------------------
-- Reusable Compact Banner Builder (DIALOG strata — always on top, click for details)
--------------------------------------------------------------------------------
local function CreateChainBanner(name, parentFrame, tooltipAnchor, viewerAnchorOwner)
    local f = CreateFrame("Button", name, parentFrame, "BackdropTemplate")
    f:SetHeight(28)
    f:SetFrameStrata("DIALOG")
    f:SetFrameLevel(200)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f.viewerAnchorOwner = viewerAnchorOwner or parentFrame

    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        f:SetBackdropColor(0.06, 0.06, 0.09, 0.94)
        f:SetBackdropBorderColor(0.40, 0.40, 0.48, 0.95)
    end

    local line1 = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    line1:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -7)
    line1:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -7)
    line1:SetJustifyH("LEFT")
    line1:SetWordWrap(true)
    f.line1 = line1

    local line2 = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    line2:SetPoint("TOPLEFT", line1, "BOTTOMLEFT", 0, -3)
    line2:SetPoint("TOPRIGHT", line1, "BOTTOMRIGHT", 0, -3)
    line2:SetJustifyH("LEFT")
    line2:SetWordWrap(true)
    f.line2 = line2

    f:SetScript("OnClick", function(self)
        local info = self.chainInfo
        if info and info.isChain and info.steps and #info.steps > 1 then
            GameTooltip:Hide()
            OpenChainViewer(info, self.viewerAnchorOwner or self:GetParent(), true)
        end
    end)

    f:SetScript("OnEnter", function(self)
        if self.SetBackdropBorderColor and self.borderColor then
            local bc = self.borderColor
            self:SetBackdropBorderColor(
                math.min(1, bc[1] + 0.2),
                math.min(1, bc[2] + 0.2),
                math.min(1, bc[3] + 0.2),
                1.0
            )
        end
        local info = self.chainInfo
        if not info or not info.isChain or not info.steps or #info.steps <= 1 then
            return
        end
        GameTooltip:SetOwner(self, tooltipAnchor or "ANCHOR_RIGHT")
        local header = ns.FormatDetailSummary(info)
        GameTooltip:AddLine("ChainSense — Full Quest Chain", 0.30, 0.65, 1.00)
        if header then
            GameTooltip:AddLine(header, 1, 1, 1, true)
        end
        GameTooltip:AddLine(" ")
        ns.AddChainStepsToTooltip(GameTooltip, info, "  ")
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click banner for step-by-step quest details", 0.55, 0.80, 1.00)
        GameTooltip:Show()
    end)

    f:SetScript("OnLeave", function(self)
        if self.SetBackdropBorderColor and self.borderColor then
            local bc = self.borderColor
            self:SetBackdropBorderColor(bc[1], bc[2], bc[3], 0.88)
        end
        GameTooltip:Hide()
    end)

    f:Hide()
    return f
end

local function UpdateBanner(banner, questID, enabled)
    if not banner then return end
    if not enabled or not questID or ns.IsSecret(questID) or type(questID) ~= "number" or questID <= 0 then
        banner.chainInfo = nil
        banner:Hide()
        return
    end

    local info = ns.GetChainInfo(questID)
    if not info then
        banner.chainInfo = nil
        banner:Hide()
        return
    end

    if not info.isChain and not ns.GetDB().showStandalone then
        banner.chainInfo = nil
        banner:Hide()
        return
    end

    local text1, text2 = ns.FormatDetailSummary(info)
    if not text1 then
        banner.chainInfo = nil
        banner:Hide()
        return
    end

    banner.chainInfo = info

    if info.isChain and info.steps and #info.steps > 1 then
        if text2 then
            text2 = text2 .. ns.Colorize(" • Click to inspect", "Muted")
        else
            text2 = ns.Colorize("Click to inspect", "Muted")
        end
    end

    banner.line1:SetText(text1)
    if text2 then
        banner.line2:SetText(text2)
        banner.line2:Show()
    else
        banner.line2:SetText("")
        banner.line2:Hide()
    end

    if banner.SetBackdropBorderColor then
        local colorKey = info.colorKey or (info.isChain and "Story" or "Standalone")
        local c = ns.COLORS[colorKey] or ns.COLORS.Standalone
        banner.borderColor = { c.r, c.g, c.b }
        banner:SetBackdropBorderColor(c.r, c.g, c.b, 0.88)
    end

    banner:Show()
    if banner.Raise then
        banner:Raise()
    end

    local h1 = banner.line1.GetStringHeight and banner.line1:GetStringHeight()
    if ns.IsSecret(h1) or type(h1) ~= "number" or h1 < 12 then
        h1 = 12
    end
    if text2 then
        local h2 = banner.line2.GetStringHeight and banner.line2:GetStringHeight()
        if ns.IsSecret(h2) or type(h2) ~= "number" or h2 < 12 then
            h2 = 12
        end
        banner:SetHeight(math.ceil(h1 + h2 + 17))
    else
        banner:SetHeight(math.ceil(h1 + 14))
    end

    SyncOpenViewer(info, banner.viewerAnchorOwner)
end

--------------------------------------------------------------------------------
-- 1. Quest Pickup / NPC Quest Frame Banner
--------------------------------------------------------------------------------
local pickupBanner = nil

local function RefreshPickupBanner()
    if not QuestFrame then return end
    if not pickupBanner then
        pickupBanner = CreateChainBanner("ChainSensePickupBanner", QuestFrame, "ANCHOR_RIGHT", QuestFrame)
        pickupBanner:SetPoint("TOPLEFT", QuestFrame, "BOTTOMLEFT", 4, -2)
        pickupBanner:SetPoint("TOPRIGHT", QuestFrame, "BOTTOMRIGHT", -4, -2)
    end

    local questID = GetQuestID and GetQuestID()
    UpdateBanner(pickupBanner, questID, ns.GetDB().questDetail)
end

ns.RefreshPickupBanner = RefreshPickupBanner

--------------------------------------------------------------------------------
-- 2. Quest Log Row Tags (Taint-safe via weak-keyed table — no writes to Blizzard frames)
--------------------------------------------------------------------------------
local rowBadges = setmetatable({}, { __mode = "k" })

local function GetOrCreateRowBadge(button)
    local fs = rowBadges[button]
    if not fs then
        fs = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetJustifyH("RIGHT")
        fs:SetWordWrap(false)
        rowBadges[button] = fs
    end
    return fs
end

local function ApplyRowTag(button, questID)
    if not button then return end
    local enabled = ns.GetDB().questLog
    if not enabled or not questID or ns.IsSecret(questID) or type(questID) ~= "number" or questID <= 0 then
        local existing = rowBadges[button]
        if existing then
            existing:Hide()
        end
        return
    end

    local info = ns.GetChainInfo(questID)
    local tag = ns.FormatLogTag(info)
    if not tag then
        local existing = rowBadges[button]
        if existing then
            existing:Hide()
        end
        return
    end

    local fs = GetOrCreateRowBadge(button)
    fs:ClearAllPoints()
    local rightOffset = -6
    if button.Check and button.Check:IsShown() then
        rightOffset = rightOffset - 16
    end
    if button.TagText and button.TagText:IsShown() then
        local tagText = button.TagText:GetText()
        if not ns.IsSecret(tagText) and tagText and tagText ~= "" then
            local tagWidth = button.TagText.GetStringWidth and button.TagText:GetStringWidth()
            if ns.IsSecret(tagWidth) or type(tagWidth) ~= "number" or tagWidth <= 0 then
                tagWidth = 36
            end
            rightOffset = rightOffset - math.ceil(tagWidth) - 4
        end
    end
    fs:SetPoint("TOPRIGHT", button, "TOPRIGHT", rightOffset, -2)
    fs:SetText(tag)
    fs:Show()
end

local function ScanTitleFramePool(pool)
    if pool and pool.EnumerateActive then
        for button in pool:EnumerateActive() do
            local qid = button.questID
            if ns.IsSecret(qid) then qid = nil end
            ApplyRowTag(button, qid)
        end
        return true
    end
    return false
end

local function ScanContentsChildren(contents)
    -- Never call :GetWidth() on QuestScrollFrame.Contents (12.0 taint vector)
    if contents and contents.GetChildren then
        local children = { contents:GetChildren() }
        for i = 1, #children do
            local child = children[i]
            local qid = child and child.questID
            if qid and not ns.IsSecret(qid) and type(qid) == "number" then
                ApplyRowTag(child, qid)
            end
        end
        return true
    end
    return false
end

local function RefreshModernQuestLogRows()
    if QuestScrollFrame then
        if ScanTitleFramePool(QuestScrollFrame.titleFramePool) then
            return
        end
        if ScanContentsChildren(QuestScrollFrame.Contents) then
            return
        end
    end

    if QuestMapFrame and QuestMapFrame.QuestsFrame then
        if ScanTitleFramePool(QuestMapFrame.QuestsFrame.titleFramePool) then
            return
        end
        ScanContentsChildren(QuestMapFrame.QuestsFrame.Contents)
    end
end

local function RefreshClassicQuestLogRows()
    if not QuestLogFrame or not QuestLogFrame:IsShown() then
        return
    end
    local numDisplayed = QUESTS_DISPLAYED or 6
    local offset = FauxScrollFrame_GetOffset and QuestLogListScrollFrame and FauxScrollFrame_GetOffset(QuestLogListScrollFrame) or 0
    for i = 1, numDisplayed do
        local button = _G["QuestLogTitle" .. i]
        if button and button:IsShown() then
            local idx = i + offset
            local qid = nil
            if C_QuestLog and C_QuestLog.GetInfo then
                local qInfo = C_QuestLog.GetInfo(idx)
                if qInfo and not qInfo.isHeader then
                    qid = qInfo.questID
                end
            elseif GetQuestLogTitle then
                local _, _, _, isHeader, _, _, _, questID = GetQuestLogTitle(idx)
                if not isHeader then
                    qid = questID
                end
            end
            ApplyRowTag(button, qid)
        end
    end
end

--------------------------------------------------------------------------------
-- 3. Quest Log Detail Panel Banner (QuestMapFrame DetailsFrame & Popup)
--------------------------------------------------------------------------------
local mapDetailBanner = nil
local popupDetailBanner = nil
local detailsFrameHooked = false

local function GetMapDetailsFrame()
    if not QuestMapFrame then
        return nil
    end
    return (QuestMapFrame.QuestsFrame and QuestMapFrame.QuestsFrame.DetailsFrame)
        or QuestMapFrame.DetailsFrame
end

local function HideMapDetailBanner()
    if mapDetailBanner then
        mapDetailBanner.chainInfo = nil
        mapDetailBanner:Hide()
    end
end

local function RefreshMapDetailBanner(questID)
    local detailsFrame = GetMapDetailsFrame()
    if not detailsFrame then
        return
    end
    if not mapDetailBanner then
        mapDetailBanner = CreateChainBanner("ChainSenseMapDetailBanner", detailsFrame, "ANCHOR_LEFT", WorldMapFrame or detailsFrame)
        mapDetailBanner:SetPoint("BOTTOMLEFT", detailsFrame, "TOPLEFT", 0, 2)
        mapDetailBanner:SetPoint("BOTTOMRIGHT", detailsFrame, "TOPRIGHT", 0, 2)
    end
    if not detailsFrameHooked and detailsFrame.HookScript then
        detailsFrameHooked = true
        detailsFrame:HookScript("OnHide", HideMapDetailBanner)
    end
    local qid = questID
        or detailsFrame.questID
        or (C_QuestLog and C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest())
    UpdateBanner(mapDetailBanner, qid, ns.GetDB().questLog)
end

local function RefreshPopupDetailBanner()
    if not QuestLogPopupDetailFrame then
        return
    end
    if not popupDetailBanner then
        popupDetailBanner = CreateChainBanner("ChainSensePopupDetailBanner", QuestLogPopupDetailFrame, "ANCHOR_RIGHT", QuestLogPopupDetailFrame)
        popupDetailBanner:SetPoint("TOPLEFT", QuestLogPopupDetailFrame, "BOTTOMLEFT", 4, -2)
        popupDetailBanner:SetPoint("TOPRIGHT", QuestLogPopupDetailFrame, "BOTTOMRIGHT", -4, -2)
    end
    local qid = QuestLogPopupDetailFrame.questID
        or (C_QuestLog and C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest())
    UpdateBanner(popupDetailBanner, qid, ns.GetDB().questLog)
end

function ns.RefreshQuestLogUI()
    RefreshModernQuestLogRows()
    RefreshClassicQuestLogRows()
    local detailsFrame = GetMapDetailsFrame()
    if detailsFrame and detailsFrame:IsShown() then
        RefreshMapDetailBanner()
    end
    if QuestLogPopupDetailFrame and QuestLogPopupDetailFrame:IsShown() then
        RefreshPopupDetailBanner()
    end
end

--------------------------------------------------------------------------------
-- Initialization & Hooks
--------------------------------------------------------------------------------
ns.OnInit(function()
    -- Quest Pickup events
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("QUEST_DETAIL")
    ev:RegisterEvent("QUEST_PROGRESS")
    ev:RegisterEvent("QUEST_COMPLETE")
    ev:RegisterEvent("QUEST_GREETING")
    ev:RegisterEvent("QUEST_FINISHED")
    ev:SetScript("OnEvent", function(_, event)
        if event == "QUEST_FINISHED" or event == "QUEST_GREETING" then
            if pickupBanner then
                pickupBanner.chainInfo = nil
                pickupBanner:Hide()
            end
        else
            RefreshPickupBanner()
        end
    end)

    if QuestFrame and QuestFrame.HookScript then
        QuestFrame:HookScript("OnHide", function()
            if pickupBanner then
                pickupBanner.chainInfo = nil
                pickupBanner:Hide()
            end
        end)
    end

    -- Modern QuestMapFrame hooks (WoW Forever default UI)
    if type(_G.QuestLogQuests_Update) == "function" then
        hooksecurefunc("QuestLogQuests_Update", RefreshModernQuestLogRows)
    end
    if type(_G.QuestMapFrame_UpdateAll) == "function" then
        hooksecurefunc("QuestMapFrame_UpdateAll", RefreshModernQuestLogRows)
    end
    if type(_G.QuestMapLogTitleButton_OnEnter) == "function" then
        hooksecurefunc("QuestMapLogTitleButton_OnEnter", function(button)
            if not ns.GetDB().questLog or not button or not GameTooltip or GameTooltip:IsForbidden() then
                return
            end
            if not GameTooltip:IsShown() or GameTooltip:GetOwner() ~= button then
                return
            end
            local qid = button.questID
            if not qid or ns.IsSecret(qid) or type(qid) ~= "number" or qid <= 0 then
                return
            end
            local info = ns.GetChainInfo(qid)
            if not info or info.isUnknown then
                return
            end
            local line1 = ns.FormatDetailSummary(info)
            if not line1 then
                return
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(line1, 1, 1, 1, true)
            if info.isChain and info.steps and #info.steps > 1 then
                ns.AddChainStepsToTooltip(GameTooltip, info, "  ")
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Select quest, then click banner to inspect", 0.55, 0.80, 1.00)
            end
            GameTooltip:Show()
        end)
    end
    if type(_G.QuestMapFrame_ShowQuestDetails) == "function" then
        hooksecurefunc("QuestMapFrame_ShowQuestDetails", function(questID)
            RefreshMapDetailBanner(questID)
        end)
    end
    if type(_G.QuestMapFrame_ReturnFromQuestDetails) == "function" then
        hooksecurefunc("QuestMapFrame_ReturnFromQuestDetails", HideMapDetailBanner)
    end
    if type(_G.QuestMapFrame_CloseQuestDetails) == "function" then
        hooksecurefunc("QuestMapFrame_CloseQuestDetails", HideMapDetailBanner)
    end
    local detailsFrame = GetMapDetailsFrame()
    if detailsFrame and not detailsFrameHooked and detailsFrame.HookScript then
        detailsFrameHooked = true
        detailsFrame:HookScript("OnHide", HideMapDetailBanner)
    end
    if QuestLogPopupDetailFrame and QuestLogPopupDetailFrame.Update then
        hooksecurefunc(QuestLogPopupDetailFrame, "Update", RefreshPopupDetailBanner)
    elseif type(_G.QuestLogPopupDetailFrame_Update) == "function" then
        hooksecurefunc("QuestLogPopupDetailFrame_Update", RefreshPopupDetailBanner)
    end

    -- Classic QuestLogFrame fallback hook
    if type(_G.QuestLog_Update) == "function" then
        hooksecurefunc("QuestLog_Update", RefreshClassicQuestLogRows)
    end
end)
