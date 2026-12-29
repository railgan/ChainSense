local _, ns = ...

local badge = nil
local currentQuests = {} -- { { questID = id, info = info }, ... }

local function ApplyBadgePosition()
    if not badge then return end
    badge:ClearAllPoints()
    local saved = ns.GetDB().badgePoint
    if saved and saved.point and saved.relPoint then
        badge:SetPoint(saved.point, UIParent, saved.relPoint, saved.x or 0, saved.y or 0)
    elseif TargetFrame then
        badge:SetPoint("BOTTOM", TargetFrame, "TOP", -16, 2)
    else
        badge:SetPoint("CENTER", UIParent, "CENTER", 0, 180)
    end
end

function ns.ResetTargetBadgePosition()
    ApplyBadgePosition()
end

local function CreateTargetBadge()
    if badge then return badge end

    local f = CreateFrame("Frame", "ChainSenseTargetBadge", UIParent, "BackdropTemplate")
    f:SetHeight(20)
    f:SetWidth(160)
    f:SetFrameStrata("MEDIUM")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")

    if f.SetBackdrop then
        f:SetBackdrop({
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true,
            tileSize = 16,
            edgeSize = 10,
            insets = { left = 2, right = 2, top = 2, bottom = 2 },
        })
        f:SetBackdropColor(0.06, 0.06, 0.09, 0.88)
        f:SetBackdropBorderColor(0.35, 0.35, 0.42, 0.9)
    end

    local text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("CENTER", f, "CENTER", 0, 0)
    text:SetJustifyH("CENTER")
    f.text = text

    local isDragging = false
    local suppressNextClick = false

    f:SetScript("OnDragStart", function(self)
        if IsShiftKeyDown() then
            isDragging = true
            self:StartMoving()
        end
    end)

    f:SetScript("OnDragStop", function(self)
        if not isDragging then return end
        isDragging = false
        suppressNextClick = true
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint(1)
        if point and relPoint then
            ns.GetDB().badgePoint = {
                point = point,
                relPoint = relPoint,
                x = math.floor(x + 0.5),
                y = math.floor(y + 0.5),
            }
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(0, function()
                suppressNextClick = false
            end)
        end
    end)

    f:SetScript("OnMouseUp", function(self, button)
        if suppressNextClick then
            suppressNextClick = false
            return
        end
        if button == "LeftButton" and not IsShiftKeyDown() and #currentQuests > 0 then
            local best = nil
            for i = 1, #currentQuests do
                local info = currentQuests[i].info
                if info and info.isChain and info.steps and #info.steps > 1 then
                    if not best or (info.priority or 0) > (best.priority or 0) then
                        best = info
                    end
                end
            end
            if best and ns.OpenChainViewer then
                GameTooltip:Hide()
                ns.OpenChainViewer(best, self, true)
            end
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
        if #currentQuests == 0 then return end
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("ChainSense — Target Quests", 0.30, 0.65, 1.00)
        local hasChain = false
        for i = 1, #currentQuests do
            local entry = currentQuests[i]
            local title = (ns.GetSafeQuestTitle and ns.GetSafeQuestTitle(entry.questID))
                or ("Quest #" .. tostring(entry.questID))
            local line1, line2 = ns.FormatDetailSummary(entry.info)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(title, 1, 0.82, 0)
            if line1 then
                GameTooltip:AddLine("  " .. line1, 1, 1, 1, true)
            end
            if entry.info and entry.info.isChain and entry.info.steps and #entry.info.steps > 1 then
                hasChain = true
                ns.AddChainStepsToTooltip(GameTooltip, entry.info, "    ")
            elseif line2 then
                GameTooltip:AddLine("  " .. line2, 1, 1, 1, true)
            end
        end
        GameTooltip:AddLine(" ")
        if hasChain then
            GameTooltip:AddLine("Click for quest details • Shift+Drag to move", 0.6, 0.6, 0.6)
        else
            GameTooltip:AddLine("Shift+Drag to move", 0.6, 0.6, 0.6)
        end
        GameTooltip:Show()
    end)

    f:SetScript("OnLeave", function(self)
        if self.SetBackdropBorderColor and self.borderColor then
            local bc = self.borderColor
            self:SetBackdropBorderColor(bc[1], bc[2], bc[3], 0.85)
        end
        GameTooltip:Hide()
    end)

    f:Hide()
    badge = f
    ApplyBadgePosition()
    return f
end

local function RefreshTargetBadge()
    local f = CreateTargetBadge()
    wipe(currentQuests)

    if not ns.GetDB().targetBadge or not UnitExists("target") then
        f:Hide()
        return
    end

    if not (C_TooltipInfo and C_TooltipInfo.GetUnit) then
        f:Hide()
        return
    end

    local ok, data = pcall(C_TooltipInfo.GetUnit, "target")
    if not ok or not data then
        f:Hide()
        return
    end

    local questIDs = ns.ExtractQuestIDsFromTooltipData and ns.ExtractQuestIDsFromTooltipData(data)
    if not questIDs or #questIDs == 0 then
        f:Hide()
        return
    end

    local best = nil
    for i = 1, #questIDs do
        local qid = questIDs[i]
        local info = ns.GetChainInfo(qid)
        if info and not info.isUnknown then
            currentQuests[#currentQuests + 1] = { questID = qid, info = info }
            if not best or (info.priority or 0) > (best.priority or 0) then
                best = info
            end
        end
    end

    if not best then
        f:Hide()
        return
    end

    local label = ns.FormatCompactStatus(best, true)
    if not label then
        f:Hide()
        return
    end

    if #currentQuests > 1 then
        label = label .. ns.Colorize((" (+%d)"):format(#currentQuests - 1), "Muted")
    end

    f.text:SetText(label)
    local textWidth = f.text.GetStringWidth and f.text:GetStringWidth()
    if ns.IsSecret(textWidth) or type(textWidth) ~= "number" or textWidth <= 0 then
        textWidth = 120
    end
    f:SetWidth(math.max(110, textWidth + 18))

    -- Subtle border tint matching chain kind (preserve type color on final steps)
    if f.SetBackdropBorderColor then
        local colorKey = best.colorKey or (best.isChain and "Story" or "Standalone")
        local c = ns.COLORS[colorKey] or ns.COLORS.Standalone
        f.borderColor = { c.r, c.g, c.b }
        f:SetBackdropBorderColor(c.r, c.g, c.b, 0.85)
    end

    f:Show()
end

ns.RefreshTargetBadge = RefreshTargetBadge

ns.OnInit(function()
    CreateTargetBadge()

    local ev = CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_TARGET_CHANGED")
    ev:RegisterEvent("UNIT_QUEST_LOG_CHANGED")
    ev:RegisterEvent("QUEST_LOG_UPDATE")
    ev:RegisterEvent("QUEST_ACCEPTED")
    ev:RegisterEvent("QUEST_REMOVED")
    ev:SetScript("OnEvent", function(_, event, unit)
        if event == "UNIT_QUEST_LOG_CHANGED" and unit ~= "player" then
            return
        end
        RefreshTargetBadge()
    end)
end)
