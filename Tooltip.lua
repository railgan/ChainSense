local _, ns = ...

local augmentedInstanceID = nil
local augmentedShiftState = nil
local activeUnitTooltip = false

local function ExtractQuestIDsFromTooltipData(data)
    if not data or ns.IsSecretTable(data) then
        return nil
    end
    local lines = data.lines
    if type(lines) ~= "table" or ns.IsSecretTable(lines) then
        return nil
    end

    local questTitleType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.QuestTitle
    if not questTitleType then
        return nil
    end

    local questIDs = nil
    local seen = nil

    for i = 1, #lines do
        local line = lines[i]
        if type(line) == "table" and not ns.IsSecretTable(line) then
            local lineType = line.type
            local lineID = line.id
            if not ns.IsSecret(lineType) and lineType == questTitleType
                and not ns.IsSecret(lineID) and type(lineID) == "number" and lineID > 0 then
                if not seen then
                    seen = {}
                    questIDs = {}
                end
                if not seen[lineID] then
                    seen[lineID] = true
                    questIDs[#questIDs + 1] = lineID
                end
            end
        end
    end

    return questIDs
end

-- Expose helper for TargetBadge.lua as well
ns.ExtractQuestIDsFromTooltipData = ExtractQuestIDsFromTooltipData

local function OnUnitTooltip(tooltip, data)
    if not ns.GetDB().tooltip then
        return
    end
    if tooltip ~= GameTooltip or tooltip:IsForbidden() then
        return
    end
    if not data or ns.IsSecretTable(data) then
        return
    end
    if tooltip.GetPrimaryTooltipData then
        local isPrimary = data.isPrimary
        if not ns.IsSecret(isPrimary) and isPrimary == false then
            return
        end
    end

    local showFull = (IsShiftKeyDown and IsShiftKeyDown()) and true or false

    -- Deduplicate repeated post-calls for the same tooltip payload & shift state
    local instanceID = data.dataInstanceID
    if not ns.IsSecret(instanceID) and instanceID ~= nil then
        if augmentedInstanceID == instanceID and augmentedShiftState == showFull then
            return
        end
    end

    local questIDs = ExtractQuestIDsFromTooltipData(data)
    if not questIDs or #questIDs == 0 then
        return
    end

    local addedAny = false
    local hasAnyChain = false
    local multiple = #questIDs > 1

    for i = 1, #questIDs do
        local qid = questIDs[i]
        local info = ns.GetChainInfo(qid)
        local status = ns.FormatCompactStatus(info, false)
        if status then
            addedAny = true
            local canExpand = info and not info.isUnknown and info.isChain and info.steps and #info.steps > 1
            if canExpand then
                hasAnyChain = true
            end
            if multiple then
                local title = ns.GetSafeQuestTitle and ns.GetSafeQuestTitle(qid)
                local prefix = (title and title ~= "") and (ns.Colorize(title .. ": ", "Muted")) or ""
                tooltip:AddLine("  " .. prefix .. status, 1, 1, 1, false)
                if showFull and canExpand then
                    ns.AddChainStepsToTooltip(tooltip, info, "    ")
                end
            else
                tooltip:AddLine("  " .. status, 1, 1, 1, false)
                if showFull and canExpand then
                    ns.AddChainStepsToTooltip(tooltip, info, "    ")
                elseif not info.isUnknown and info.hasFollowUp and info.nextQuestName then
                    tooltip:AddLine("    " .. ns.Colorize("Next: ", "Muted") .. "|cffffffff" .. info.nextQuestName .. "|r", 1, 1, 1, false)
                end
            end
        end
    end

    if hasAnyChain and not showFull then
        tooltip:AddLine("  " .. ns.Colorize("(Hold Shift for full chain)", "Muted"), 1, 1, 1, false)
    end

    if addedAny then
        activeUnitTooltip = hasAnyChain
        if not ns.IsSecret(instanceID) and instanceID ~= nil then
            augmentedInstanceID = instanceID
            augmentedShiftState = showFull
        end
    end
end

local function OnQuestTooltip(tooltip, data)
    if not ns.GetDB().tooltip then
        return
    end
    if tooltip ~= GameTooltip or tooltip:IsForbidden() then
        return
    end
    if not data or ns.IsSecretTable(data) then
        return
    end
    if tooltip.GetPrimaryTooltipData then
        local isPrimary = data.isPrimary
        if not ns.IsSecret(isPrimary) and isPrimary == false then
            return
        end
    end

    local questID = data.id
    if ns.IsSecret(questID) or type(questID) ~= "number" or questID <= 0 then
        return
    end

    local instanceID = data.dataInstanceID
    if not ns.IsSecret(instanceID) and instanceID ~= nil then
        if augmentedInstanceID == instanceID then
            return
        end
    end

    local info = ns.GetChainInfo(questID)
    local line1, line2 = ns.FormatDetailSummary(info)
    if not line1 then
        return
    end

    tooltip:AddLine(" ")
    tooltip:AddLine(line1, 1, 1, 1, true)
    if info and info.isChain and info.steps and #info.steps > 1 then
        ns.AddChainStepsToTooltip(tooltip, info, "  ")
    elseif line2 then
        tooltip:AddLine(line2, 1, 1, 1, true)
    end

    if not ns.IsSecret(instanceID) and instanceID ~= nil then
        augmentedInstanceID = instanceID
        augmentedShiftState = nil
    end
end

ns.OnInit(function()
    if GameTooltip and GameTooltip.HookScript then
        GameTooltip:HookScript("OnTooltipCleared", function()
            augmentedInstanceID = nil
            augmentedShiftState = nil
            activeUnitTooltip = false
        end)
        GameTooltip:HookScript("OnHide", function()
            activeUnitTooltip = false
        end)
    end

    local modFrame = CreateFrame("Frame")
    modFrame:RegisterEvent("MODIFIER_STATE_CHANGED")
    modFrame:SetScript("OnEvent", function(_, _, key)
        if key ~= "LSHIFT" and key ~= "RSHIFT" then
            return
        end
        if not activeUnitTooltip or not ns.GetDB().tooltip then
            return
        end
        if not GameTooltip or GameTooltip:IsForbidden() or not GameTooltip:IsShown() then
            return
        end
        augmentedInstanceID = nil
        augmentedShiftState = nil
        if UnitExists and UnitExists("mouseover") and GameTooltip.SetUnit then
            GameTooltip:SetUnit("mouseover")
        elseif GameTooltip.RefreshData then
            GameTooltip:RefreshData()
        end
    end)

    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        if Enum.TooltipDataType.Unit then
            TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, OnUnitTooltip)
        end
        if Enum.TooltipDataType.Quest then
            TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Quest, OnQuestTooltip)
        end
    end
end)
