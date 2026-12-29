local addonName, ns = ...

--------------------------------------------------------------------------------
-- Data Provider Detection (QuestieDB -> Questie -> Blizzard API fallback)
--------------------------------------------------------------------------------
local providerType = "Blizzard" -- "QuestieDB" | "Questie" | "Blizzard"
local libQDB = nil              -- Official LibQuestieDB (contract 6+/7+)
local legacyQuestieDB = nil     -- QuestieLoader:ImportModule("QuestieDB")

local reverseIndex = nil        -- [questID] = { followUpQuestID, ... }
local zoneQuests = nil          -- [areaID] = { questID, ... }
local uiMapToAreas = nil        -- [uiMapID] = { areaID, ... }
local reverseIndexReady = false
local reverseIndexTicker = nil
local reverseIndexDelayPending = false
local dungeonAreaSet = nil      -- [areaID] = true
local chainCache = {}           -- [questID] = info
local zonePrepCache = {}        -- [uiMapID] = sorted prep item list
local zoneXpCache = {}          -- ["uiMapID:playerLevel"] = zone XP summary
local questXpDB = nil           -- [questID] = { xpLevel, baseXP } from QuestieDB Support "QuestXP"

local CHUNK_SIZE = 300
local MAX_DEPTH = 40
local MAX_NODES = 60

local function WipeTable(t)
    if wipe then
        wipe(t)
    else
        for k in pairs(t) do
            t[k] = nil
        end
    end
end

-- Classic / Forever negative QuestSort IDs
local CLASS_SORTS = {
    [-61]  = true, -- Warlock
    [-81]  = true, -- Warrior
    [-82]  = true, -- Shaman
    [-141] = true, -- Paladin
    [-161] = true, -- Mage
    [-162] = true, -- Rogue
    [-261] = true, -- Hunter
    [-262] = true, -- Priest
    [-263] = true, -- Druid
}

local PROFESSION_SORTS = {
    [-24]  = 182, -- Herbalism
    [-101] = 356, -- Fishing
    [-121] = 164, -- Blacksmithing
    [-181] = 171, -- Alchemy
    [-182] = 165, -- Leatherworking
    [-201] = 202, -- Engineering
    [-264] = 197, -- Tailoring
    [-304] = 185, -- Cooking
    [-324] = 129, -- First Aid
}

-- Quest flags (populated from libQDB.Enum.questFlags / specialFlags when available)
local FLAG_RAID = 64            -- 0x0040 QUEST_FLAGS_RAID
local FLAG_DAILY = 4096         -- 0x1000 QUEST_FLAGS_DAILY
local FLAG_WEEKLY = 32768       -- 0x8000 QUEST_FLAGS_WEEKLY
local FLAG_MONTHLY = 65536      -- 0x10000 QUEST_FLAGS_MONTHLY
local SPECIAL_REPEATABLE = 1    -- 0x0001 QUEST_SPECIAL_FLAGS_REPEATABLE

-- Known Classic/Forever raid area IDs (fallback when QuestTagInfo isn't cached)
local RAID_AREAS = {
    [1977]  = true, -- Zul'Gurub
    [2159]  = true, -- Onyxia's Lair
    [2677]  = true, -- Blackwing Lair
    [2717]  = true, -- Molten Core
    [3428]  = true, -- Temple of Ahn'Qiraj
    [3429]  = true, -- Ruins of Ahn'Qiraj
    [3456]  = true, -- Naxxramas
    -- Classic raid sub-areas
    [10040] = true, -- AQ40 sub-area
    [10041] = true, -- AQ40 sub-area
    [10062] = true, -- Naxxramas sub-area
    [10063] = true, -- Naxxramas sub-area
    [10064] = true, -- Naxxramas sub-area
    [10065] = true, -- Naxxramas sub-area
    [10066] = true, -- Naxxramas sub-area
    -- WoW: Forever raids & sub-areas
    [16236] = true, -- Scarlet Enclave
    [16597] = true, -- Hyjal Summit (Forever)
    [16871] = true, -- The Barrow Deeps
    [17845] = true, -- Dreambound Pinnacle
}

-- Non-dungeon entries that appear in QuestieDB's ZoneDB dungeons table
local NON_DUNGEON_AREAS = {
    [2257] = true, -- Deeprun Tram
    [2597] = true, -- Alterac Valley
    [3277] = true, -- Warsong Gulch
    [3358] = true, -- Arathi Basin
    [2917] = true, -- Hall of Legends
    [2918] = true, -- Champions' Hall
    [5861] = true, -- Darkmoon Faire
    [5733] = true, -- Molten Front
    [6298] = true, -- Bizmo's Brawlpub
    [6618] = true, -- Brawl'gar Arena
}

-- WoW: Forever crafting areas
local CRAFTING_AREAS = {
    [16941] = true, -- Crafting
}

local playerRaceMask = nil
local playerClassMask = nil

local function HasBit53(mask, bitValue)
    if not mask or mask == 0 or not bitValue or bitValue == 0 then
        return false
    end
    -- Safe up to 53 bits (handles Forever Skyborne race masks > 2^32)
    return (math.floor(mask / bitValue) % 2) == 1
end

local uiRefreshPending = false
local function QueueUIRefresh()
    if uiRefreshPending then
        return
    end
    uiRefreshPending = true

    local function doRefresh()
        uiRefreshPending = false
        if ns.RefreshTargetBadge then ns.RefreshTargetBadge() end
        if ns.RefreshQuestLogUI then ns.RefreshQuestLogUI() end
        if ns.RefreshPickupBanner then ns.RefreshPickupBanner() end
        if ns.RefreshZonePrepUI then ns.RefreshZonePrepUI() end
    end

    if C_Timer and C_Timer.After then
        C_Timer.After(0, doRefresh)
    else
        doRefresh()
    end
end

local function InitEnums()
    if libQDB and libQDB.Enum then
        local qf = libQDB.Enum.questFlags
        if type(qf) == "table" then
            if qf.RAID then FLAG_RAID = qf.RAID end
            if qf.DAILY then FLAG_DAILY = qf.DAILY end
            if qf.WEEKLY then FLAG_WEEKLY = qf.WEEKLY end
            if qf.MONTHLY then FLAG_MONTHLY = qf.MONTHLY end
        end
        local sf = libQDB.Enum.specialFlags
        if type(sf) == "table" and sf.REPEATABLE then
            SPECIAL_REPEATABLE = sf.REPEATABLE
        end
    end
end

local function InitPlayerMasks()
    local _, _, raceID = UnitRace("player")
    local _, classFile = UnitClass("player")

    if libQDB and libQDB.Enum then
        if libQDB.Enum.raceMaskById and raceID then
            playerRaceMask = libQDB.Enum.raceMaskById[raceID]
        end
        if libQDB.Enum.classKeys and classFile then
            playerClassMask = libQDB.Enum.classKeys[classFile]
        end
    end

    if not playerClassMask and classFile then
        local fallbackClassBits = {
            WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8,
            PRIEST = 16, SHAMAN = 64, MAGE = 128, WARLOCK = 256, DRUID = 1024,
        }
        playerClassMask = fallbackClassBits[classFile]
    end
end

local function AddDungeonArea(areaID)
    if type(areaID) == "number" and areaID > 0
        and not NON_DUNGEON_AREAS[areaID]
        and not RAID_AREAS[areaID] then
        dungeonAreaSet[areaID] = true
    end
end

local function InitDungeonAreas()
    dungeonAreaSet = {}
    if libQDB and libQDB.Support and libQDB.Support.Get then
        local ok, zoneDB = pcall(libQDB.Support.Get, "ZoneDB")
        if ok and type(zoneDB) == "table" then
            local dungeons = (type(zoneDB.private) == "table" and zoneDB.private.dungeons) or zoneDB.dungeons
            if type(dungeons) == "table" then
                for areaID, entry in pairs(dungeons) do
                    AddDungeonArea(areaID)
                    if type(entry) == "table" and entry[2] ~= nil then
                        local alt = entry[2]
                        if type(alt) == "number" then
                            AddDungeonArea(alt)
                        elseif type(alt) == "table" then
                            for _, altID in pairs(alt) do
                                AddDungeonArea(altID)
                            end
                        end
                    end
                end
            end
        end
    end
end

-- Forward declaration for corrections callback
local QueueReverseIndexBuild

local function DetectProvider()
    if type(_G.GetLibQuestieDB) == "function" then
        local ok, db = pcall(_G.GetLibQuestieDB, 7, addonName)
        if not (ok and type(db) == "table" and db.Quest) then
            ok, db = pcall(_G.GetLibQuestieDB, 6, addonName)
        end
        if ok and type(db) == "table" and db.Quest then
            libQDB = db
            providerType = "QuestieDB"
            if db.RegisterCorrectionsChangedCallback then
                pcall(db.RegisterCorrectionsChangedCallback, addonName, function(changed)
                    if changed and changed.Quest then
                        ns.InvalidateChainCache()
                        QueueReverseIndexBuild(true)
                        QueueUIRefresh()
                    end
                end)
            end
            return
        end
    elseif type(_G.LibQuestieDB) == "table" and _G.LibQuestieDB.Quest then
        -- Only fall back to legacy global when GetLibQuestieDB is absent
        libQDB = _G.LibQuestieDB
        providerType = "QuestieDB"
        return
    end

    if type(_G.QuestieLoader) == "table" and type(_G.QuestieLoader.ImportModule) == "function" then
        local ok, qdb = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieDB")
        if ok and type(qdb) == "table" and type(qdb.QueryQuestSingle) == "function" then
            legacyQuestieDB = qdb
            providerType = "Questie"
            return
        end
    end

    providerType = "Blizzard"
end

function ns.GetDataSourceName()
    return providerType
end

function ns.InvalidateChainCache()
    WipeTable(chainCache)
    WipeTable(zonePrepCache)
    WipeTable(zoneXpCache)
    reverseIndex = nil
    reverseIndexReady = false
    if reverseIndexTicker then
        reverseIndexTicker:Cancel()
        reverseIndexTicker = nil
    end
end

--------------------------------------------------------------------------------
-- Unified Field Getters
--------------------------------------------------------------------------------
local function QField(questID, field)
    if providerType == "QuestieDB" and libQDB and libQDB.Quest then
        local fn = libQDB.Quest[field]
        if fn then
            return fn(questID)
        end
    elseif providerType == "Questie" and legacyQuestieDB then
        return legacyQuestieDB.QueryQuestSingle(questID, field)
    end
    return nil
end

local function QExists(questID)
    if providerType == "QuestieDB" and libQDB and libQDB.Quest then
        if libQDB.Quest.Exists then
            return libQDB.Quest.Exists(questID)
        end
        return libQDB.Quest.name(questID) ~= nil
    elseif providerType == "Questie" and legacyQuestieDB then
        return legacyQuestieDB.QueryQuestSingle(questID, "name") ~= nil
    end
    return false
end

local function IsQuestForPlayer(questID)
    if providerType == "Blizzard" then
        return true
    end
    local reqRaces = QField(questID, "requiredRaces")
    if reqRaces and reqRaces ~= 0 and playerRaceMask then
        if not HasBit53(reqRaces, playerRaceMask) then
            return false
        end
    end
    local reqClasses = QField(questID, "requiredClasses")
    if reqClasses and reqClasses ~= 0 and playerClassMask then
        if not HasBit53(reqClasses, playerClassMask) then
            return false
        end
    end
    return true
end

local playerProfessions = nil -- [skillLineID] = rank (table when detected, nil if unavailable)
local questieProfMod = nil

local function RefreshPlayerProfessions()
    local skills = {}
    local foundAnyAPI = false

    -- 1. WoW: Forever native C_SkillInfo API
    if C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetSkillLineInfo then
        foundAnyAPI = true
        local okNum, num = pcall(C_SkillInfo.GetNumSkillLines)
        if okNum and type(num) == "number" then
            for i = 1, num do
                local okInfo, info = pcall(C_SkillInfo.GetSkillLineInfo, i)
                if okInfo and type(info) == "table" and not ns.IsSecretTable(info) and not info.isHeader then
                    local sid = info.skillLineID or info.skillID
                    local rank = info.skillRank or info.rank or 1
                    if not ns.IsSecret(sid) and type(sid) == "number" and sid > 0 then
                        if ns.IsSecret(rank) or type(rank) ~= "number" then rank = 1 end
                        skills[sid] = rank
                    end
                end
            end
        end
    end

    -- 2. Mainline / Forever GetProfessions + GetProfessionInfo
    if type(_G.GetProfessions) == "function" and type(_G.GetProfessionInfo) == "function" then
        foundAnyAPI = true
        local p1, p2, arch, fish, cook, firstAid = _G.GetProfessions()
        local slots = { p1, p2, arch, fish, cook, firstAid }
        for i = 1, #slots do
            local idx = slots[i]
            if idx then
                local _, _, skillLevel, _, _, _, skillLine = _G.GetProfessionInfo(idx)
                if not ns.IsSecret(skillLine) and type(skillLine) == "number" and skillLine > 0 then
                    if ns.IsSecret(skillLevel) or type(skillLevel) ~= "number" then skillLevel = 1 end
                    if not skills[skillLine] or skillLevel > skills[skillLine] then
                        skills[skillLine] = skillLevel
                    end
                end
            end
        end
    end

    -- 3. QuestieProfessions fallback (when Questie is loaded)
    if not questieProfMod and type(_G.QuestieLoader) == "table" and type(_G.QuestieLoader.ImportModule) == "function" then
        local ok, qp = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieProfessions")
        if ok and type(qp) == "table" then
            questieProfMod = qp
        end
    end
    if questieProfMod and type(questieProfMod.playerProfessions) == "table" then
        foundAnyAPI = true
        for sid, data in pairs(questieProfMod.playerProfessions) do
            if type(sid) == "number" and sid > 0 then
                local rank = (type(data) == "table" and (data[1] or data.rank)) or (type(data) == "number" and data) or 1
                if not skills[sid] or rank > skills[sid] then
                    skills[sid] = rank
                end
            end
        end
    end

    if foundAnyAPI and next(skills) ~= nil then
        playerProfessions = skills
    else
        playerProfessions = nil
    end
end

local function PlayerHasSkill(skillID)
    if not skillID or skillID <= 0 then
        return true
    end
    if playerProfessions == nil then
        RefreshPlayerProfessions()
    end
    if playerProfessions == nil then
        return true -- no profession API available in this environment
    end
    return playerProfessions[skillID] ~= nil
end

local function PlayerMeetsProfessionRequirements(questID)
    if providerType == "Blizzard" then
        return true
    end

    -- 1. Explicit requiredSkill = { skillId, minSkillValue }
    local reqSkill = QField(questID, "requiredSkill")
    if type(reqSkill) == "table" and type(reqSkill[1]) == "number" and reqSkill[1] > 0 then
        if not PlayerHasSkill(reqSkill[1]) then
            return false
        end
    end

    -- 2. Alternative profession rank requirements: requiredRanks = { { skillId, value }, ... }
    local reqRanks = QField(questID, "requiredRanks")
    if type(reqRanks) == "table" and #reqRanks > 0 then
        local matchedAny = false
        for i = 1, #reqRanks do
            local pair = reqRanks[i]
            local sid = type(pair) == "table" and pair[1] or nil
            if type(sid) == "number" and sid > 0 and PlayerHasSkill(sid) then
                matchedAny = true
                break
            end
        end
        if not matchedAny then
            return false
        end
    end

    -- 3. Profession specialization spell requirement
    local reqSpec = QField(questID, "requiredSpecialization")
    if type(reqSpec) == "number" and reqSpec > 0 then
        if type(_G.IsPlayerSpell) == "function" or type(_G.IsSpellKnown) == "function" then
            local known = (_G.IsPlayerSpell and _G.IsPlayerSpell(reqSpec))
                or (_G.IsSpellKnown and _G.IsSpellKnown(reqSpec))
            if not known then
                return false
            end
        end
    end

    -- 4. Profession quest sort category (e.g. -121 Blacksmithing, -201 Engineering)
    local zoneOrSort = QField(questID, "zoneOrSort") or 0
    local sortSkillID = PROFESSION_SORTS[zoneOrSort]
    if type(sortSkillID) == "number" and sortSkillID > 0 then
        if not PlayerHasSkill(sortSkillID) then
            return false
        end
    end

    return true
end

local questieCorrectionsMod = nil
local function IsHiddenByQuestie(qid)
    if not questieCorrectionsMod and type(_G.QuestieLoader) == "table" and type(_G.QuestieLoader.ImportModule) == "function" then
        local ok, qc = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestieCorrections")
        if ok and type(qc) == "table" then
            questieCorrectionsMod = qc
        end
    end
    local hidden = questieCorrectionsMod and questieCorrectionsMod.hiddenQuests
    if type(hidden) == "table" and hidden[qid] then
        return true
    end
    return false
end

function ns.InvalidateZonePrepCache()
    WipeTable(zonePrepCache)
    WipeTable(zoneXpCache)
end

local function IsQuestCompleted(questID)
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
        return C_QuestLog.IsQuestFlaggedCompleted(questID) == true
    end
    if IsQuestFlaggedCompleted then
        return IsQuestFlaggedCompleted(questID) == true
    end
    return false
end

local function IsExclusiveQuestCompleted(qid)
    local excl = QField(qid, "exclusiveTo")
    if type(excl) == "table" then
        for i = 1, #excl do
            local exID = excl[i]
            if exID and exID > 0 and IsQuestCompleted(exID) then
                return true
            end
        end
    end
    return false
end

local function GetSafeQuestTitle(questID)
    if not questID or type(questID) ~= "number" or questID <= 0 then
        return nil
    end
    local title = QField(questID, "name")
    if title and not ns.IsSecret(title) and title ~= "" then
        return title
    end
    if C_QuestLog and C_QuestLog.GetTitleForQuestID then
        title = C_QuestLog.GetTitleForQuestID(questID)
        if title and not ns.IsSecret(title) and title ~= "" then
            return title
        end
    end
    return nil
end
ns.GetSafeQuestTitle = GetSafeQuestTitle

--------------------------------------------------------------------------------
-- Incremental Reverse Index (catches follow-ups even when nextQuestInChain == 0)
--------------------------------------------------------------------------------
local function AddReverseEdge(targetIndex, fromID, toID)
    if not fromID or fromID <= 0 or not toID or toID <= 0 or fromID == toID then
        return
    end
    local bucket = targetIndex[fromID]
    if not bucket then
        targetIndex[fromID] = { toID }
    else
        for i = 1, #bucket do
            if bucket[i] == toID then
                return
            end
        end
        bucket[#bucket + 1] = toID
    end
end

local function CollectAllQuestIDs()
    if providerType == "QuestieDB" and libQDB and libQDB.Quest and libQDB.Quest.GetAllIds then
        return libQDB.Quest.GetAllIds()
    elseif providerType == "Questie" and legacyQuestieDB then
        if type(legacyQuestieDB.GetAllIds) == "function" then
            return legacyQuestieDB.GetAllIds()
        elseif type(legacyQuestieDB.QuestPointers) == "table" then
            local ids = {}
            for qid in pairs(legacyQuestieDB.QuestPointers) do
                if type(qid) == "number" and qid > 0 then
                    ids[#ids + 1] = qid
                end
            end
            return ids
        end
    end
    return nil
end

local function StartReverseIndexBuild()
    if reverseIndexTicker then
        reverseIndexTicker:Cancel()
        reverseIndexTicker = nil
    end

    if providerType == "Blizzard" then
        reverseIndex = {}
        reverseIndexReady = true
        return
    end

    local allIds = CollectAllQuestIDs()
    if not allIds or #allIds == 0 then
        reverseIndex = {}
        reverseIndexReady = true
        return
    end

    local pending = {}
    local pendingZones = {}
    local total = #allIds
    local cursor = 1

    local getPreSingle = nil
    local getPreGroup = nil
    local getZoneOrSort = nil
    local getStartedBy = nil
    local getNpcSpawns = nil
    if providerType == "QuestieDB" and libQDB and libQDB.Quest then
        getPreSingle = libQDB.Quest.preQuestSingle
        getPreGroup = libQDB.Quest.preQuestGroup
        getZoneOrSort = libQDB.Quest.zoneOrSort
        getStartedBy = libQDB.Quest.startedBy
        getNpcSpawns = libQDB.Npc and libQDB.Npc.spawns
    elseif providerType == "Questie" and legacyQuestieDB then
        local querySingle = legacyQuestieDB.QueryQuestSingle
        getPreSingle = function(qid) return querySingle(qid, "preQuestSingle") end
        getPreGroup = function(qid) return querySingle(qid, "preQuestGroup") end
        getZoneOrSort = function(qid) return querySingle(qid, "zoneOrSort") end
    end

    if not getPreSingle and not getPreGroup and not getZoneOrSort then
        reverseIndex = {}
        zoneQuests = {}
        reverseIndexReady = true
        return
    end

    local function processChunk()
        local limit = math.min(cursor + CHUNK_SIZE - 1, total)
        for i = cursor, limit do
            local qid = allIds[i]
            if getPreSingle then
                local pre = getPreSingle(qid)
                if type(pre) == "table" then
                    for j = 1, #pre do
                        AddReverseEdge(pending, pre[j], qid)
                    end
                end
            end
            if getPreGroup then
                local pre = getPreGroup(qid)
                if type(pre) == "table" then
                    for j = 1, #pre do
                        AddReverseEdge(pending, pre[j], qid)
                    end
                end
            end
            if getZoneOrSort then
                local areaID = getZoneOrSort(qid)
                if type(areaID) == "number" then
                    if areaID > 0 then
                        local bucket = pendingZones[areaID]
                        if not bucket then
                            pendingZones[areaID] = { qid }
                        else
                            bucket[#bucket + 1] = qid
                        end
                    elseif areaID < 0 and (CLASS_SORTS[areaID] or PROFESSION_SORTS[areaID]) and getStartedBy and getNpcSpawns then
                        local startedBy = getStartedBy(qid)
                        local npcs = type(startedBy) == "table" and startedBy[1]
                        if type(npcs) == "table" and npcs[1] then
                            local sp = getNpcSpawns(npcs[1])
                            if type(sp) == "table" then
                                for spawnAreaID in pairs(sp) do
                                    if type(spawnAreaID) == "number" and spawnAreaID > 0 then
                                        local bucket = pendingZones[spawnAreaID]
                                        if not bucket then
                                            pendingZones[spawnAreaID] = { qid }
                                        else
                                            bucket[#bucket + 1] = qid
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        cursor = limit + 1

        if cursor > total then
            if reverseIndexTicker then
                reverseIndexTicker:Cancel()
                reverseIndexTicker = nil
            end
            reverseIndex = pending
            zoneQuests = pendingZones
            reverseIndexReady = true
            WipeTable(chainCache)
            QueueUIRefresh()
            return true
        end
        return false
    end

    -- Synchronous fallback when C_Timer is unavailable (e.g. headless test harnesses)
    if not (C_Timer and C_Timer.NewTicker) then
        while not processChunk() do end
        return
    end

    reverseIndexTicker = C_Timer.NewTicker(0, function()
        processChunk()
    end)
end

QueueReverseIndexBuild = function(immediate)
    if providerType == "Blizzard" then
        reverseIndex = {}
        reverseIndexReady = true
        return
    end

    if immediate or not (C_Timer and C_Timer.After) then
        StartReverseIndexBuild()
        return
    end

    if reverseIndexDelayPending then
        return
    end
    reverseIndexDelayPending = true
    C_Timer.After(1, function()
        reverseIndexDelayPending = false
        if not reverseIndexReady and not reverseIndexTicker then
            StartReverseIndexBuild()
        end
    end)
end

--------------------------------------------------------------------------------
-- Chain Graph Traversal
--------------------------------------------------------------------------------
local function IsExcludedFollowUp(candidateID, sourceQuestID)
    local excl = QField(candidateID, "exclusiveTo")
    if type(excl) == "table" then
        for i = 1, #excl do
            local exID = excl[i]
            if exID == sourceQuestID or (exID and exID > 0 and IsQuestCompleted(exID)) then
                return true
            end
        end
    end
    local srcExcl = QField(sourceQuestID, "exclusiveTo")
    if type(srcExcl) == "table" then
        for i = 1, #srcExcl do
            if srcExcl[i] == candidateID then
                return true
            end
        end
    end
    return false
end

local function GetNextCandidates(questID)
    local out = {}
    local seen = {}

    local function push(id)
        if id and id > 0 and id ~= questID and not seen[id]
            and QExists(id) and IsQuestForPlayer(id)
            and PlayerMeetsProfessionRequirements(id)
            and not IsHiddenByQuestie(id)
            and not IsExcludedFollowUp(id, questID) then
            seen[id] = true
            out[#out + 1] = id
        end
    end

    -- 1. Direct nextQuestInChain
    local nxt = QField(questID, "nextQuestInChain")
    if nxt and nxt > 0 then
        push(nxt)
    end

    -- 2. Breadcrumb target
    local breadTarget = QField(questID, "breadcrumbForQuestId")
    if breadTarget and breadTarget > 0 then
        push(breadTarget)
    end

    -- 3. Reverse-indexed follow-ups (quests that require questID as preQuestSingle/preQuestGroup)
    -- Note: parentQuest/childQuests are intentionally excluded (parallel active sub-quests, not sequential chains).
    if not reverseIndexReady and not reverseIndexTicker and not (C_Timer and C_Timer.NewTicker) then
        StartReverseIndexBuild()
    end
    local rev = reverseIndex and reverseIndex[questID]
    if rev then
        for i = 1, #rev do
            push(rev[i])
        end
    end

    return out
end

local function PickBestPredecessor(list, questID)
    if type(list) ~= "table" then
        return nil
    end
    local fallback = nil
    for i = 1, #list do
        local pid = list[i]
        if pid and pid > 0 and pid ~= questID and QExists(pid) and IsQuestForPlayer(pid) and not IsHiddenByQuestie(pid) then
            local breadTarget = QField(pid, "breadcrumbForQuestId") or 0
            if breadTarget <= 0 then
                return pid
            end
            if not fallback then
                fallback = pid
            end
        end
    end
    return fallback
end

local function GetPrevCandidate(questID)
    -- Prefer non-breadcrumb preQuestSingle, then preQuestGroup.
    -- Note: parentQuest is intentionally excluded (parallel active sub-quest, not a sequential prerequisite).
    local prev = PickBestPredecessor(QField(questID, "preQuestSingle"), questID)
    if prev then
        return prev
    end
    return PickBestPredecessor(QField(questID, "preQuestGroup"), questID)
end

--------------------------------------------------------------------------------
-- Chain Classification (What kind of chain is it?)
--------------------------------------------------------------------------------
local function GetQuestRepeatability(questID)
    if providerType == "Blizzard" then
        return nil, false
    end
    local flags = QField(questID, "questFlags") or 0
    local special = QField(questID, "specialFlags") or 0
    if HasBit53(flags, FLAG_DAILY) then
        return "Daily", true
    elseif HasBit53(flags, FLAG_WEEKLY) then
        return "Weekly", true
    elseif HasBit53(flags, FLAG_MONTHLY) then
        return "Monthly", true
    elseif HasBit53(special, SPECIAL_REPEATABLE) then
        return "Repeatable", true
    end
    return nil, false
end

local function InspectQuestTraits(questID, traits)
    -- 1. Blizzard QuestTagInfo (works for both QuestieDB and Blizzard fallback)
    if C_QuestLog and C_QuestLog.GetQuestTagInfo then
        local tagInfo = C_QuestLog.GetQuestTagInfo(questID)
        if tagInfo and not ns.IsSecretTable(tagInfo) then
            local tagID = tagInfo.tagID
            if not ns.IsSecret(tagID) and Enum and Enum.QuestTag then
                if tagID == Enum.QuestTag.Raid or tagID == Enum.QuestTag.Raid10 or tagID == Enum.QuestTag.Raid25 then
                    traits.isRaid = true
                elseif tagID == Enum.QuestTag.Dungeon or tagID == Enum.QuestTag.Heroic then
                    traits.isDungeon = true
                elseif tagID == Enum.QuestTag.Group then
                    traits.isElite = true
                end
            end
            if not ns.IsSecret(tagInfo.isElite) and tagInfo.isElite then
                traits.isElite = true
            end
        end
    end

    if providerType == "Blizzard" then
        return
    end

    -- 2. QuestieDB / Questie fields
    local flags = QField(questID, "questFlags") or 0
    if HasBit53(flags, FLAG_RAID) then
        traits.isRaid = true
    end

    local zoneOrSort = QField(questID, "zoneOrSort") or 0
    if zoneOrSort > 0 then
        traits.zones[zoneOrSort] = true
        if RAID_AREAS[zoneOrSort] then
            traits.isRaid = true
        elseif dungeonAreaSet and dungeonAreaSet[zoneOrSort] then
            traits.isDungeon = true
        elseif CRAFTING_AREAS[zoneOrSort] then
            traits.isProfession = true
        end
    elseif zoneOrSort < 0 then
        if CLASS_SORTS[zoneOrSort] then
            traits.isClass = true
        elseif PROFESSION_SORTS[zoneOrSort] then
            traits.isProfession = true
        end
    end

    local reqClasses = QField(questID, "requiredClasses") or 0
    if reqClasses > 0 then
        local allClasses = libQDB and libQDB.Enum and libQDB.Enum.classKeys and libQDB.Enum.classKeys.ALL_CLASSES
        if not allClasses or reqClasses ~= allClasses then
            traits.isClass = true
        end
    end

    local reqSkill = QField(questID, "requiredSkill")
    if type(reqSkill) == "table" and reqSkill[1] and reqSkill[1] > 0 then
        traits.isProfession = true
    end

    local reqRanks = QField(questID, "requiredRanks")
    if (type(reqRanks) == "table" and next(reqRanks) ~= nil)
        or (type(reqRanks) == "number" and reqRanks > 0) then
        traits.isProfession = true
    end
end

local function GetSingleQuestTraitScore(questID)
    local t = { zones = {} }
    InspectQuestTraits(questID, t)
    if t.isRaid then return 100 end
    if t.isDungeon then return 90 end
    if t.isClass then return 80 end
    if t.isElite then return 70 end
    if t.isProfession then return 55 end
    return 10
end

local function CountKeys(t)
    local n = 0
    for _ in pairs(t) do
        n = n + 1
    end
    return n
end

-- Bounded BFS + memoized DFS over forward subgraph (MAX_DEPTH = 40, MAX_NODES = 60)
local function ExploreForwardGraph(rootID, backVisited)
    local adj = {}
    local reachable = {}
    local seen = { [rootID] = true }
    local queue = { { id = rootID, depth = 0 } }
    local head = 1
    local nodeCount = 1

    while head <= #queue do
        local item = queue[head]
        head = head + 1
        local u = item.id
        local d = item.depth

        if d < MAX_DEPTH then
            local nexts = GetNextCandidates(u)
            local validNexts = {}
            for i = 1, #nexts do
                local v = nexts[i]
                if not backVisited[v] then
                    validNexts[#validNexts + 1] = v
                    if not seen[v] and nodeCount < MAX_NODES then
                        seen[v] = true
                        nodeCount = nodeCount + 1
                        reachable[#reachable + 1] = v
                        queue[#queue + 1] = { id = v, depth = d + 1 }
                    end
                end
            end
            adj[u] = validNexts
        else
            adj[u] = {}
        end
    end

    local directNexts = adj[rootID] or {}
    local forwardBranches = #directNexts

    -- Pick longest / highest-priority forward path via bounded memoized DFS
    local memoLen = {}
    local memoPrio = {}
    local memoFirst = {}
    local onStack = {}

    local function dfs(u, depth)
        if memoLen[u] ~= nil then
            return memoLen[u], memoPrio[u], memoFirst[u]
        end
        if depth >= MAX_DEPTH then
            return 0, 0, nil
        end

        onStack[u] = true
        local bestLen = 0
        local bestPrio = 0
        local bestChild = nil

        local children = adj[u]
        if children then
            for i = 1, #children do
                local v = children[i]
                if seen[v] and not onStack[v] then
                    local subLen, subPrio = dfs(v, depth + 1)
                    local candLen = 1 + subLen
                    local candPrio = math.max(GetSingleQuestTraitScore(v), subPrio)
                    if candLen > bestLen or (candLen == bestLen and candPrio > bestPrio) then
                        bestLen = candLen
                        bestPrio = candPrio
                        bestChild = v
                    end
                end
            end
        end

        onStack[u] = nil
        memoLen[u] = bestLen
        memoPrio[u] = bestPrio
        memoFirst[u] = bestChild
        return bestLen, bestPrio, bestChild
    end

    local nextCount, _, firstNextID = dfs(rootID, 0)

    local forwardPath = {}
    local pathSeen = { [rootID] = true }
    local node = firstNextID
    for _ = 1, MAX_DEPTH do
        if not node or pathSeen[node] then
            break
        end
        pathSeen[node] = true
        forwardPath[#forwardPath + 1] = node
        node = memoFirst[node]
    end

    return nextCount, firstNextID, forwardBranches, reachable, forwardPath
end

local questXPTable = nil

local function GetQuestXP(questID)
    if questXPTable == nil then
        questXPTable = false
        if libQDB and libQDB.Support and libQDB.Support.Get then
            local ok, xpMod = pcall(libQDB.Support.Get, "QuestXP")
            if ok and type(xpMod) == "table" and type(xpMod.db) == "table" then
                questXPTable = xpMod.db
            end
        end
    end
    if type(questXPTable) ~= "table" then
        return nil
    end
    local entry = questXPTable[questID]
    if type(entry) == "number" and entry > 0 then
        return entry
    elseif type(entry) == "table" then
        local xp = entry[2] or entry.xp
        if type(xp) == "number" and xp > 0 then
            return xp
        end
    end
    return nil
end

local function GetZoneNameForQuest(questID)
    if providerType == "Blizzard" then
        return nil
    end
    local zoneOrSort = QField(questID, "zoneOrSort") or 0
    if zoneOrSort > 0 and C_Map and C_Map.GetAreaInfo then
        local areaName = C_Map.GetAreaInfo(zoneOrSort)
        if areaName and not ns.IsSecret(areaName) and areaName ~= "" then
            return areaName
        end
    end
    return nil
end

local function GetEntityNameFromQuestGivers(givers)
    if type(givers) ~= "table" then
        return nil
    end
    -- givers[1] = npcIds, givers[2] = objectIds, givers[3] = itemIds
    local npcs = givers[1]
    if type(npcs) == "table" and npcs[1] then
        local n = nil
        if providerType == "QuestieDB" and libQDB and libQDB.Npc and libQDB.Npc.name then
            n = libQDB.Npc.name(npcs[1])
        elseif providerType == "Questie" and legacyQuestieDB and type(legacyQuestieDB.QueryNPCSingle) == "function" then
            n = legacyQuestieDB.QueryNPCSingle(npcs[1], "name")
        end
        if n and not ns.IsSecret(n) and n ~= "" then return n end
    end
    local objs = givers[2]
    if type(objs) == "table" and objs[1] then
        local n = nil
        if providerType == "QuestieDB" and libQDB and libQDB.Object and libQDB.Object.name then
            n = libQDB.Object.name(objs[1])
        elseif providerType == "Questie" and legacyQuestieDB and type(legacyQuestieDB.QueryObjectSingle) == "function" then
            n = legacyQuestieDB.QueryObjectSingle(objs[1], "name")
        end
        if n and not ns.IsSecret(n) and n ~= "" then return n end
    end
    local items = givers[3]
    if type(items) == "table" and items[1] then
        local n = nil
        if providerType == "QuestieDB" and libQDB and libQDB.Item and libQDB.Item.name then
            n = libQDB.Item.name(items[1])
        elseif providerType == "Questie" and legacyQuestieDB and type(legacyQuestieDB.QueryItemSingle) == "function" then
            n = legacyQuestieDB.QueryItemSingle(items[1], "name")
        end
        if n and not ns.IsSecret(n) and n ~= "" then return n .. " (Item)" end
    end
    return nil
end

local function FormatReputationRewards(rep)
    if type(rep) ~= "table" or #rep == 0 then
        return false, nil
    end
    local parts = {}
    for i = 1, #rep do
        local entry = rep[i]
        if type(entry) == "table" then
            local fid = entry[1]
            local val = entry[2]
            local fname = nil
            if type(fid) == "number" and fid > 0 then
                if C_Reputation and C_Reputation.GetFactionDataByID then
                    local data = C_Reputation.GetFactionDataByID(fid)
                    if type(data) == "table" and not ns.IsSecretTable(data)
                        and data.name and not ns.IsSecret(data.name) and data.name ~= "" then
                        fname = data.name
                    end
                end
                if not fname and GetFactionInfoByID then
                    local name = GetFactionInfoByID(fid)
                    if name and not ns.IsSecret(name) and name ~= "" then
                        fname = name
                    end
                end
            end
            if type(val) == "number" and val ~= 0 then
                local sign = val > 0 and "+" or ""
                if fname then
                    parts[#parts + 1] = ("%s%d %s"):format(sign, val, fname)
                else
                    parts[#parts + 1] = ("%s%d Rep"):format(sign, val)
                end
            elseif fname then
                parts[#parts + 1] = fname
            end
        end
    end
    local repText = (#parts > 0) and table.concat(parts, ", ") or "Reputation"
    return true, repText
end

local function ComputeLevelSpan(steps)
    if type(steps) ~= "table" then
        return nil, nil
    end
    local minLv, maxLv = nil, nil
    for i = 1, #steps do
        local lv = steps[i] and steps[i].level
        if type(lv) == "number" and lv > 0 then
            if not minLv or lv < minLv then minLv = lv end
            if not maxLv or lv > maxLv then maxLv = lv end
        end
    end
    return minLv, maxLv
end

local function MakeStepEntry(qid)
    local t = { zones = {} }
    InspectQuestTraits(qid, t)
    local tag, colorKey = nil, nil
    if t.isRaid then
        tag, colorKey = "Raid", "Raid"
    elseif t.isDungeon then
        tag, colorKey = "Dungeon", "Dungeon"
    elseif t.isClass then
        tag, colorKey = "Class", "Class"
    elseif t.isElite then
        tag, colorKey = "Elite", "Elite"
    elseif t.isProfession then
        tag, colorKey = "Prof", "Profession"
    end
    local level = (providerType ~= "Blizzard") and QField(qid, "questLevel") or nil
    if level and level <= 0 then
        level = nil
    end
    return {
        id = qid,
        level = level,
        zoneName = GetZoneNameForQuest(qid),
        tag = tag,
        colorKey = colorKey,
    }
end

function ns.GetQuestStepDetails(questID)
    if not questID or type(questID) ~= "number" or questID <= 0 then
        return nil
    end
    local entry = MakeStepEntry(questID)
    local name = GetSafeQuestTitle(questID) or ("Quest #" .. tostring(questID))
    local reqLevel = (providerType ~= "Blizzard") and QField(questID, "requiredLevel") or nil
    if reqLevel and reqLevel <= 0 then reqLevel = nil end

    local objectives = (providerType ~= "Blizzard") and QField(questID, "objectivesText") or nil
    local starterName = (providerType ~= "Blizzard") and GetEntityNameFromQuestGivers(QField(questID, "startedBy")) or nil
    local finisherName = (providerType ~= "Blizzard") and GetEntityNameFromQuestGivers(QField(questID, "finishedBy")) or nil
    local xp = GetQuestXP(questID)
    local rep = (providerType ~= "Blizzard") and QField(questID, "reputationReward") or nil
    local hasRep, repText = FormatReputationRewards(rep)

    return {
        id = questID,
        name = name,
        level = entry.level,
        reqLevel = reqLevel,
        zoneName = entry.zoneName,
        tag = entry.tag,
        colorKey = entry.colorKey,
        objectives = (type(objectives) == "table" and #objectives > 0) and objectives or nil,
        starterName = starterName,
        finisherName = finisherName,
        xp = xp,
        hasRep = hasRep,
        repText = repText,
        isCompleted = IsQuestCompleted(questID),
    }
end

local function ResolveFromBlizzardAPI(questID)
    local info = {
        questID = questID,
        isChain = false,
        isBreadcrumb = false,
        isRepeatable = false,
        isUnknown = true,
        step = 1,
        total = 1,
        hasFollowUp = false,
        nextQuestID = nil,
        nextQuestName = nil,
        steps = nil,
        minLevel = nil,
        maxLevel = nil,
        kind = "Unknown",
        colorKey = "Unknown",
        priority = 5,
        isCrossZone = false,
        source = "Blizzard",
    }

    local traits = { zones = {} }
    InspectQuestTraits(questID, traits)

    -- Check C_QuestLine if available on Forever; prefer quest's own mapID before player's current map
    if C_QuestLine and C_QuestLine.GetQuestLineInfo then
        local mapID = nil
        if C_QuestLog and C_QuestLog.GetQuestUiMapID then
            mapID = C_QuestLog.GetQuestUiMapID(questID)
            if ns.IsSecret(mapID) or mapID == 0 then
                mapID = nil
            end
        end
        if not mapID and C_Map and C_Map.GetBestMapForUnit then
            mapID = C_Map.GetBestMapForUnit("player")
            if ns.IsSecret(mapID) or mapID == 0 then
                mapID = nil
            end
        end

        local qlInfo = mapID and C_QuestLine.GetQuestLineInfo(questID, mapID)
        if qlInfo and not ns.IsSecretTable(qlInfo) and qlInfo.questLineID and C_QuestLine.GetQuestLineQuests then
            local quests = C_QuestLine.GetQuestLineQuests(qlInfo.questLineID)
            if quests and not ns.IsSecretTable(quests) and #quests > 1 then
                info.isChain = true
                info.isUnknown = false
                info.total = #quests
                info.steps = {}
                for idx = 1, #quests do
                    local qid = quests[idx]
                    InspectQuestTraits(qid, traits)
                    info.steps[idx] = MakeStepEntry(qid)
                    if qid == questID then
                        info.step = idx
                        if idx < #quests then
                            info.hasFollowUp = true
                            info.nextQuestID = quests[idx + 1]
                            info.nextQuestName = GetSafeQuestTitle(info.nextQuestID)
                        end
                    end
                end
                info.minLevel, info.maxLevel = ComputeLevelSpan(info.steps)
            end
        end
    end

    if info.isChain then
        if traits.isRaid then
            info.kind, info.colorKey, info.priority = "Raid Chain", "Raid", 100
        elseif traits.isDungeon then
            info.kind, info.colorKey, info.priority = "Dungeon Chain", "Dungeon", 90
        elseif traits.isElite then
            info.kind, info.colorKey, info.priority = "Elite Chain", "Elite", 70
        elseif info.total >= 4 then
            info.kind, info.colorKey, info.priority = "Story Chain", "Story", 60
        else
            info.kind, info.colorKey, info.priority = "Short Chain", "Short", 50
        end
        if not info.hasFollowUp then
            info.priority = info.priority - 15
        end
    else
        -- Keep Blizzard traits even though chain status is unknown
        if traits.isRaid then
            info.kind, info.colorKey, info.priority = "Raid", "Raid", 45
        elseif traits.isDungeon then
            info.kind, info.colorKey, info.priority = "Dungeon", "Dungeon", 40
        elseif traits.isElite then
            info.kind, info.colorKey, info.priority = "Elite", "Elite", 30
        end
    end

    return info
end

function ns.GetChainInfo(questID)
    if not questID or type(questID) ~= "number" or questID <= 0 then
        return nil
    end

    local cached = chainCache[questID]
    if cached then
        -- Retry resolving nextQuestName if title wasn't loaded on first query
        if cached.nextQuestID and not cached.nextQuestName then
            cached.nextQuestName = GetSafeQuestTitle(cached.nextQuestID)
        end
        return cached
    end

    if providerType == "Blizzard" or not QExists(questID) then
        local info = ResolveFromBlizzardAPI(questID)
        chainCache[questID] = info
        return info
    end

    local backVisited = { [questID] = true }
    local members = { questID }
    local backPath = {}

    -- Walk backwards to find step index
    local prevCount = 0
    local cur = questID
    for _ = 1, MAX_DEPTH do
        local prevId = GetPrevCandidate(cur)
        if not prevId or backVisited[prevId] then
            break
        end
        backVisited[prevId] = true
        prevCount = prevCount + 1
        backPath[prevCount] = prevId
        members[#members + 1] = prevId
        cur = prevId
    end

    -- Walk forwards across branches (bounded BFS + memoized DFS)
    local nextCount, firstNextID, forwardBranches, forwardNodes, forwardPath = ExploreForwardGraph(questID, backVisited)
    for i = 1, #forwardNodes do
        members[#members + 1] = forwardNodes[i]
    end

    local breadTarget = QField(questID, "breadcrumbForQuestId") or 0
    local hasFollowUp = nextCount > 0
    local isBreadcrumb = (breadTarget > 0) and (prevCount == 0) and hasFollowUp
    local total = prevCount + 1 + nextCount
    local step = prevCount + 1

    local repeatKind, isRepeatable = GetQuestRepeatability(questID)
    local isChain = (total > 1)

    -- Repeatable quests with no forward follow-up (e.g. rep turn-ins / writs after a 1-time unlock)
    -- should not be mislabeled as "Short Chain (2/2) • Final step".
    if isRepeatable and not hasFollowUp then
        isChain = false
    end

    -- Build ordered full chain steps list when part of a chain
    local steps = nil
    local minLevel, maxLevel = nil, nil
    if isChain then
        steps = {}
        for i = prevCount, 1, -1 do
            steps[#steps + 1] = MakeStepEntry(backPath[i])
        end
        steps[#steps + 1] = MakeStepEntry(questID)
        for i = 1, #forwardPath do
            steps[#steps + 1] = MakeStepEntry(forwardPath[i])
        end
        minLevel, maxLevel = ComputeLevelSpan(steps)
    end

    -- Inspect traits across all reachable chain members so step 1 knows it leads to a Dungeon/Raid/etc.
    local traits = { zones = {} }
    if isChain then
        for i = 1, #members do
            InspectQuestTraits(members[i], traits)
        end
    else
        InspectQuestTraits(questID, traits)
    end
    local isCrossZone = isChain and (CountKeys(traits.zones) > 1) or false

    local kind, colorKey, priority
    if isBreadcrumb and total <= 2 then
        kind, colorKey, priority = "Breadcrumb", "Breadcrumb", 40
    elseif isChain then
        if traits.isRaid then
            kind, colorKey, priority = "Raid Chain", "Raid", 100
        elseif traits.isDungeon then
            kind, colorKey, priority = "Dungeon Chain", "Dungeon", 90
        elseif traits.isClass then
            kind, colorKey, priority = "Class Chain", "Class", 80
        elseif traits.isElite then
            kind, colorKey, priority = "Elite Chain", "Elite", 70
        elseif traits.isProfession then
            kind, colorKey, priority = "Profession Chain", "Profession", 55
        elseif total >= 4 or isCrossZone then
            kind, colorKey, priority = "Story Chain", "Story", 60
        else
            kind, colorKey, priority = "Short Chain", "Short", 50
        end
        if not hasFollowUp then
            priority = priority - 15
        end
    elseif isRepeatable then
        kind, colorKey, priority = repeatKind, "Repeatable", 15
    else
        if traits.isRaid then
            kind, colorKey, priority = "Raid", "Raid", 45
        elseif traits.isDungeon then
            kind, colorKey, priority = "Dungeon", "Dungeon", 40
        elseif traits.isClass then
            kind, colorKey, priority = "Class", "Class", 35
        elseif traits.isProfession then
            kind, colorKey, priority = "Profession", "Profession", 25
        elseif traits.isElite then
            kind, colorKey, priority = "Elite", "Elite", 30
        else
            kind, colorKey, priority = "Standalone", "Standalone", 10
        end
    end

    local nextName = firstNextID and GetSafeQuestTitle(firstNextID) or nil

    local info = {
        questID = questID,
        isChain = isChain,
        isBreadcrumb = isBreadcrumb,
        isRepeatable = isRepeatable,
        isUnknown = false,
        step = step,
        total = total,
        hasFollowUp = hasFollowUp,
        forwardBranches = forwardBranches,
        nextQuestID = firstNextID,
        nextQuestName = nextName,
        steps = steps,
        minLevel = minLevel,
        maxLevel = maxLevel,
        kind = kind,
        colorKey = colorKey,
        priority = priority,
        isCrossZone = isCrossZone,
        source = providerType,
    }

    chainCache[questID] = info
    return info
end

--------------------------------------------------------------------------------
-- Formatting Helpers (Consistent, Scannable Labels)
--------------------------------------------------------------------------------
local LOG_PREFIX = {
    Raid       = "R ",
    Dungeon    = "D ",
    Class      = "C ",
    Elite      = "E ",
    Profession = "P ",
}

local LOG_SOLO_LABEL = {
    Raid       = "R",
    Dungeon    = "D",
    Class      = "C",
    Elite      = "E",
    Profession = "P",
    Daily      = "Daily",
    Weekly     = "Wkly",
    Monthly    = "Mthly",
    Repeatable = "Rep",
}

local function GetChainDisplayColor(info)
    if info.hasFollowUp then
        return info.colorKey
    end
    -- Preserve type color on final steps for typed chains (Raid/Dungeon/Class/Elite/Profession)
    if info.colorKey == "Story" or info.colorKey == "Short" then
        return "Final"
    end
    return info.colorKey
end

-- Ultra-compact tag for Quest Log rows: e.g. "D 1/4>", "R 2/6>", "2/5>", "D 4/4", "Intro>"
function ns.FormatLogTag(info)
    if not info or info.isUnknown then
        return nil
    end

    if not info.isChain then
        -- Hide plain Standalone ([Solo]) in Quest Log rows by default to avoid noise
        if info.kind == "Standalone" then
            return nil
        end
        if not ns.GetDB().showStandalone then
            return nil
        end
        local short = LOG_SOLO_LABEL[info.kind]
        if not short then
            return nil
        end
        return ns.Colorize(short, info.colorKey)
    end

    if info.isBreadcrumb and info.hasFollowUp and info.total <= 2 then
        return ns.Colorize("Intro>", "Breadcrumb")
    end

    local prefix = LOG_PREFIX[info.colorKey] or ""
    local colorKey = GetChainDisplayColor(info)
    if info.hasFollowUp then
        return ns.Colorize(("%s%d/%d>"):format(prefix, info.step, info.total), colorKey)
    else
        return ns.Colorize(("%s%d/%d"):format(prefix, info.step, info.total), colorKey)
    end
end

-- Clean one-liner for Enemy Tooltips and Target Badge
function ns.FormatCompactStatus(info, isTargetBadge)
    if not info then
        return nil
    end

    if info.isUnknown then
        if isTargetBadge then
            return nil
        end
        if not ns.GetDB().showStandalone then
            return nil
        end
        if info.kind ~= "Unknown" then
            return ns.Colorize(info.kind .. " • Chain unknown", info.colorKey)
        end
        return ns.Colorize("Chain: Unknown", "Unknown")
    end

    if not info.isChain then
        if not ns.GetDB().showStandalone then
            return nil
        end
        if isTargetBadge then
            return ns.Colorize(info.kind, info.colorKey)
        end
        if info.isRepeatable then
            if info.kind == "Repeatable" then
                return ns.Colorize("Repeatable • No follow-up", "Repeatable")
            end
            return ns.Colorize(info.kind .. " • Repeatable", "Repeatable")
        end
        if info.kind ~= "Standalone" then
            return ns.Colorize(info.kind .. " • No follow-up", info.colorKey)
        end
        return ns.Colorize("Standalone • No follow-up", "Standalone")
    end

    if info.isBreadcrumb and info.hasFollowUp and info.total <= 2 then
        if isTargetBadge then
            return ns.Colorize("Breadcrumb ›", "Breadcrumb")
        end
        return ns.Colorize("Breadcrumb • Follow-up", "Breadcrumb")
    end

    local colorKey = GetChainDisplayColor(info)

    if isTargetBadge then
        local shortKind = info.kind:gsub(" Chain$", "")
        if shortKind == "Short" or shortKind == "Story" then
            shortKind = "Chain"
        end
        if info.hasFollowUp then
            return ns.Colorize(("%s %d/%d ›"):format(shortKind, info.step, info.total), colorKey)
        else
            return ns.Colorize(("%s %d/%d"):format(shortKind, info.step, info.total), colorKey)
        end
    end

    if info.hasFollowUp then
        return ns.Colorize(("%s (%d/%d) • Follow-up"):format(info.kind, info.step, info.total), colorKey)
    else
        return ns.Colorize(("%s (%d/%d) • Final step"):format(info.kind, info.step, info.total), colorKey)
    end
end

-- Concise 1-2 line summary for Quest Pickup & Quest Log Detail panels
function ns.FormatDetailSummary(info)
    if not info then
        return nil, nil
    end

    if info.isUnknown then
        local line1
        if info.kind ~= "Unknown" then
            line1 = ns.Colorize(info.kind .. " Quest", info.colorKey) .. ns.Colorize(" — Chain data unknown", "Muted")
        else
            line1 = ns.Colorize("Chain data unknown", "Unknown") .. ns.Colorize(" (not in DB)", "Muted")
        end
        return line1, nil
    end

    if not info.isChain then
        local line1
        if info.isRepeatable then
            if info.kind == "Repeatable" then
                line1 = ns.Colorize("Repeatable Quest", "Repeatable") .. ns.Colorize(" — No follow-up", "Muted")
            else
                line1 = ns.Colorize(info.kind .. " Quest", "Repeatable") .. ns.Colorize(" — Repeatable", "Muted")
            end
        elseif info.kind ~= "Standalone" then
            line1 = ns.Colorize(info.kind .. " Quest", info.colorKey) .. ns.Colorize(" — Standalone", "Muted")
        else
            line1 = ns.Colorize("Standalone Quest", "Standalone") .. ns.Colorize(" — No follow-up", "Muted")
        end
        return line1, nil
    end

    local suffix = info.isCrossZone and " • Multi-zone" or ""
    local colorKey = GetChainDisplayColor(info)
    local line1

    if info.isBreadcrumb and info.hasFollowUp and info.total <= 2 then
        line1 = ns.Colorize("Breadcrumb", "Breadcrumb") .. ns.Colorize(" — Leads into questline", "Muted")
    elseif info.hasFollowUp then
        line1 = ns.Colorize(("%s (%d/%d)"):format(info.kind, info.step, info.total), colorKey)
            .. ns.Colorize(" • Follow-up" .. suffix, "Muted")
    else
        line1 = ns.Colorize(("%s (%d/%d)"):format(info.kind, info.step, info.total), colorKey)
            .. ns.Colorize(" • Final step" .. suffix, "Muted")
    end

    local line2 = nil
    if info.hasFollowUp and info.nextQuestName then
        local more = (info.forwardBranches and info.forwardBranches > 1)
            and (" (+" .. (info.forwardBranches - 1) .. " more)")
            or ""
        line2 = ns.Colorize("Next: ", "Muted") .. "|cffffffff" .. info.nextQuestName .. "|r" .. ns.Colorize(more, "Muted")
    end

    return line1, line2
end

-- Renders the full ordered quest chain into a GameTooltip (completed, current, upcoming + step tags/levels)
function ns.AddChainStepsToTooltip(tooltip, info, indent)
    if not tooltip or not info or not info.steps or #info.steps <= 1 then
        return false
    end

    local pad = indent or "  "
    local steps = info.steps
    local total = #steps
    local startIdx = 1

    if total > 12 and info.step and info.step > 5 then
        local collapseEnd = info.step - 3
        tooltip:AddLine(
            pad .. "|TInterface\\RaidFrame\\ReadyCheck-Ready:11:11|t "
                .. ns.Colorize(("Steps 1–%d completed"):format(collapseEnd), "Final"),
            1, 1, 1, false
        )
        startIdx = collapseEnd + 1
    end

    local prevZone = nil
    for idx = startIdx, total do
        local entry = steps[idx]
        local qid = entry.id
        local title = GetSafeQuestTitle(qid) or ("Quest #" .. tostring(qid))
        local isCurrent = (idx == info.step)
        local isDone = (not isCurrent) and (IsQuestCompleted(qid) or idx < info.step)

        local tagText = ""
        if entry.tag then
            tagText = " " .. ns.Colorize("[" .. entry.tag .. "]", entry.colorKey or "Muted")
        end

        local metaParts = {}
        if entry.level then
            metaParts[#metaParts + 1] = "Lv " .. entry.level
        end
        if entry.zoneName and entry.zoneName ~= prevZone then
            metaParts[#metaParts + 1] = entry.zoneName
            prevZone = entry.zoneName
        end
        local metaText = (#metaParts > 0) and ns.Colorize(" (" .. table.concat(metaParts, " • ") .. ")", "Muted") or ""

        local line
        if isCurrent then
            line = pad .. ns.Colorize(("» %d. %s"):format(idx, title), "Story") .. metaText .. tagText
        elseif isDone then
            line = pad .. "|TInterface\\RaidFrame\\ReadyCheck-Ready:11:11|t " .. ns.Colorize(("%d. %s"):format(idx, title), "Final") .. metaText .. tagText
        else
            line = pad .. ns.Colorize(("%d. "):format(idx), "Muted") .. "|cffffffff" .. title .. "|r" .. metaText .. tagText
        end

        tooltip:AddLine(line, 1, 1, 1, false)
    end

    if info.forwardBranches and info.forwardBranches > 1 then
        tooltip:AddLine(pad .. ns.Colorize(("(+%d additional follow-up branch%s from current step)"):format(
            info.forwardBranches - 1,
            (info.forwardBranches - 1) == 1 and "" or "es"
        ), "Muted"), 1, 1, 1, false)
    end

    return true
end

--------------------------------------------------------------------------------
-- Zone Prep: Buyable Quest Items for Any Selected World Map Zone
--------------------------------------------------------------------------------
local function LoadZoneDBTable(raw)
    if type(raw) == "table" then
        return raw
    elseif type(raw) == "string" and loadstring then
        local fn = loadstring(raw)
        if fn then
            local okLoad, tbl = pcall(fn)
            if okLoad and type(tbl) == "table" then
                return tbl
            end
        end
    end
    return nil
end

local function EnsureUiMapIndex()
    if uiMapToAreas ~= nil then
        return
    end
    uiMapToAreas = {}

    if providerType ~= "QuestieDB" or not (libQDB and libQDB.Support and libQDB.Support.Get) then
        return
    end

    local ok, zoneDB = pcall(libQDB.Support.Get, "ZoneDB")
    if not ok or type(zoneDB) ~= "table" then
        return
    end

    local priv = type(zoneDB.private) == "table" and zoneDB.private or nil
    local mapping = LoadZoneDBTable((priv and priv.areaIdToUiMapId) or zoneDB.areaIdToUiMapId)
    if type(mapping) ~= "table" then
        return
    end

    local areaToMap = {}
    for areaID, mapID in pairs(mapping) do
        if type(areaID) == "number" and type(mapID) == "number" and mapID > 0 then
            areaToMap[areaID] = mapID
        end
    end

    local overrides = LoadZoneDBTable((priv and priv.areaIdToUiMapIdOverride) or zoneDB.areaIdToUiMapIdOverride)
    if type(overrides) == "table" then
        for areaID, mapID in pairs(overrides) do
            if type(areaID) == "number" and type(mapID) == "number" and mapID > 0 then
                areaToMap[areaID] = mapID
            end
        end
    end

    local subZones = LoadZoneDBTable((priv and priv.subZoneToParentZone) or zoneDB.subZoneToParentZone)
    if type(subZones) == "table" then
        for subAreaID, parentAreaID in pairs(subZones) do
            if type(subAreaID) == "number" and not areaToMap[subAreaID] and type(parentAreaID) == "number" then
                local parentMapID = areaToMap[parentAreaID]
                if parentMapID and parentMapID > 0 then
                    areaToMap[subAreaID] = parentMapID
                end
            end
        end
    end

    for areaID, mapID in pairs(areaToMap) do
        local list = uiMapToAreas[mapID]
        if not list then
            uiMapToAreas[mapID] = { areaID }
        else
            list[#list + 1] = areaID
        end
    end
end

local function ItemField(itemID, field)
    if providerType == "QuestieDB" and libQDB and libQDB.Item then
        local fn = libQDB.Item[field]
        if fn then
            return fn(itemID)
        end
    elseif providerType == "Questie" and legacyQuestieDB and legacyQuestieDB.QueryItemSingle then
        return legacyQuestieDB.QueryItemSingle(itemID, field)
    end
    return nil
end

local function GetNpcName(npcID)
    if not npcID or npcID <= 0 then
        return nil
    end
    if providerType == "QuestieDB" and libQDB and libQDB.Npc and libQDB.Npc.name then
        local n = libQDB.Npc.name(npcID)
        if type(n) == "string" and n ~= "" then return n end
    elseif providerType == "Questie" and legacyQuestieDB and legacyQuestieDB.QueryNPCSingle then
        local n = legacyQuestieDB.QueryNPCSingle(npcID, "name")
        if type(n) == "string" and n ~= "" then return n end
    end
    return nil
end

local pendingItemLoads = {}   -- [itemID] = true
local requestedItemLoads = {} -- [itemID] = true (avoid re-requesting invalid/missing IDs)
local itemLoadRetries = {}    -- [itemID] = retry count on ITEM_DATA_LOAD_RESULT failure (max 2)
local itemLoadRefreshPending = false

local function ScheduleItemLoadRefresh()
    if itemLoadRefreshPending then
        return
    end
    itemLoadRefreshPending = true
    local function doRefresh()
        itemLoadRefreshPending = false
        WipeTable(zonePrepCache)
        if ns.RefreshZonePrepUI then
            ns.RefreshZonePrepUI()
        end
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(0.15, doRefresh)
    else
        doRefresh()
    end
end

local function RequestItemData(itemID)
    if requestedItemLoads[itemID] then
        return
    end
    requestedItemLoads[itemID] = true
    if C_Item and C_Item.RequestLoadItemDataByID then
        pendingItemLoads[itemID] = true
        pcall(C_Item.RequestLoadItemDataByID, itemID)
    end
end

local function GetPlayerFactionLetter()
    if type(_G.UnitFactionGroup) == "function" then
        local faction = _G.UnitFactionGroup("player")
        if not ns.IsSecret(faction) then
            if faction == "Alliance" then return "A" end
            if faction == "Horde" then return "H" end
        end
    end
    return nil
end

local function IsNpcFriendlyToPlayer(npcID, playerFaction)
    if not playerFaction then
        return true
    end
    if providerType == "QuestieDB" and libQDB and libQDB.Npc and libQDB.Npc.friendlyToFaction then
        local friendly = libQDB.Npc.friendlyToFaction(npcID)
        if type(friendly) == "string" and friendly ~= "" then
            if not friendly:find(playerFaction, 1, true) then
                return false
            end
        end
    end
    return true
end

local function HasOverworldSpawn(npcID)
    if providerType == "QuestieDB" and libQDB and libQDB.Npc and libQDB.Npc.spawns then
        local sp = libQDB.Npc.spawns(npcID)
        if type(sp) ~= "table" then
            return false
        end
        for areaID, coords in pairs(sp) do
            if type(areaID) == "number" and areaID > 0
                and (type(coords) ~= "table" or next(coords) ~= nil)
                and not (dungeonAreaSet and dungeonAreaSet[areaID])
                and not RAID_AREAS[areaID]
                and not NON_DUNGEON_AREAS[areaID] then
                return true
            end
        end
        return false
    end
    return true
end

-- Returns source ("Vendor" | "AH" | "PENDING" | nil), itemName, vendorName, alsoDrops
local function ClassifyBuyableItem(itemID)
    if not itemID or type(itemID) ~= "number" or itemID <= 0 then
        return nil
    end

    -- Reject Conjured (0x2) and Party Loot / quest-only drop (0x800) items
    local itemFlags = ItemField(itemID, "flags") or 0
    if HasBit53(itemFlags, 0x2) or HasBit53(itemFlags, 0x800) then
        return nil
    end

    local vendors = ItemField(itemID, "vendors")
    local hasVendor = (type(vendors) == "table" and #vendors > 0)
    local itemName = ItemField(itemID, "name")

    local liveClassID = nil
    local liveSubClassID = nil
    local bindType = nil
    local hasItemInfoAPI = (C_Item and C_Item.GetItemInfo ~= nil)

    if hasItemInfoAPI then
        local name, _, _, _, _, _, _, _, _, _, _, classID, subClassID, bType = C_Item.GetItemInfo(itemID)
        if name and not ns.IsSecret(name) and name ~= "" then
            itemName = itemName or name
        end
        if not ns.IsSecret(classID) and type(classID) == "number" then
            liveClassID = classID
        end
        if not ns.IsSecret(subClassID) and type(subClassID) == "number" then
            liveSubClassID = subClassID
        end
        if not ns.IsSecret(bType) and type(bType) == "number" then
            bindType = bType
        end

        -- NEVER guess for uncached items! Request client item data so we can strictly verify bindType & classID
        -- for both Vendor and AH paths.
        if liveClassID == nil or bindType == nil then
            if pendingItemLoads[itemID] then
                return "PENDING"
            elseif C_Item.RequestLoadItemDataByID and not requestedItemLoads[itemID] then
                RequestItemData(itemID)
                return "PENDING"
            end
            return nil
        end

        -- Strictly exclude Bind on Pickup (1), Quest-bound (4), Warbound (7/8/9), or any non-tradeable bind type.
        -- Allow only None (0), Bind on Equip (2), and Bind on Use (3).
        if bindType ~= 0 and bindType ~= 2 and bindType ~= 3 then
            return nil
        end
    end

    local npcDrops = ItemField(itemID, "npcDrops")
    local objDrops = ItemField(itemID, "objectDrops")
    local alsoDrops = (type(npcDrops) == "table" and #npcDrops > 0)
        or (type(objDrops) == "table" and #objDrops > 0)

    -- 1. Vendor-sold items (must have a friendly, overworld-spawned vendor; liveClassID == 12 allowed when bindType is 0/2/3)
    if hasVendor and itemName and itemName ~= "" then
        local playerFaction = GetPlayerFactionLetter()
        local matchedVendorID = nil
        for i = 1, #vendors do
            local vid = vendors[i]
            if IsNpcFriendlyToPlayer(vid, playerFaction) and HasOverworldSpawn(vid) then
                matchedVendorID = vid
                break
            end
        end
        if matchedVendorID then
            local vendorName = GetNpcName(matchedVendorID)
            return "Vendor", itemName, vendorName, alsoDrops
        end
    end

    -- 2. Auction House / tradeable items:
    if hasItemInfoAPI then
        -- Strictly exclude Quest Items (12) on AH
        if liveClassID == 12 then
            return nil
        end

        -- Allow genuinely tradeable/buyable item classes:
        -- 0=Consumable, 1=Container, 2=Weapon, 4=Armor, 5=Reagent, 7=Trade Goods, 9=Recipe,
        -- 15/0=Misc Junk, 15/1=Misc Reagent, 15/4=Misc Other (bindType 0/2/3 already enforced above)
        local allowedClass = (liveClassID == 0 or liveClassID == 1 or liveClassID == 2
            or liveClassID == 4 or liveClassID == 5 or liveClassID == 7 or liveClassID == 9
            or (liveClassID == 15 and (liveSubClassID == 0 or liveSubClassID == 1 or liveSubClassID == 4)))
        if not allowedClass then
            return nil
        end
    else
        -- Headless test fallback when C_Item.GetItemInfo does not exist
        local itemClass = ItemField(itemID, "class")
        if itemClass == nil or itemClass == 12 then
            return nil
        end
    end

    if not itemName or itemName == "" then
        return nil
    end

    return "AH", itemName, nil, alsoDrops
end

function ns.IsZonePrepReady()
    return reverseIndexReady and (providerType ~= "Blizzard")
end

local WORD_NUMBERS = {
    one = 1, a = 1, an = 1,
    two = 2, three = 3, four = 4, five = 5,
    six = 6, seven = 7, eight = 8, nine = 9, ten = 10,
    twelve = 12, fifteen = 15, twenty = 20,
}

local function EscapePattern(s)
    return (s:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"))
end

-- Determine how many of itemID are needed for qid:
-- 1) Exact numRequired from C_QuestLog.GetQuestObjectives if quest is in player's log
-- 2) Parse "<N> <itemName>" / "a <itemName>" / "two <itemName>" from QuestieDB objectivesText
local function ExtractItemCountForQuest(qid, itemID, itemName)
    local lowerName = itemName and itemName:lower() or ""

    -- 1. Live quest log objective check (exact when quest is active)
    if C_QuestLog and C_QuestLog.GetQuestObjectives then
        local objs = C_QuestLog.GetQuestObjectives(qid)
        if type(objs) == "table" and not ns.IsSecretTable(objs) then
            for i = 1, #objs do
                local o = objs[i]
                if type(o) == "table" and not ns.IsSecretTable(o) then
                    local text = o.text
                    local req = o.numRequired
                    if not ns.IsSecret(text) and type(text) == "string"
                        and not ns.IsSecret(req) and type(req) == "number" and req > 0
                        and lowerName ~= "" and text:lower():find(lowerName, 1, true) then
                        return req
                    end
                end
            end
        end
    end

    -- 2. Parse QuestieDB objectivesText
    if lowerName == "" then
        return nil
    end
    local objLines = QField(qid, "objectivesText")
    if type(objLines) ~= "table" then
        return nil
    end

    -- Build a stem (strip trailing 's'/'es' for plural matching like "Healing Potions" vs "Healing Potion")
    local stem = lowerName:gsub("s$", "")
    local patExact = EscapePattern(lowerName)
    local patStem = EscapePattern(stem)

    for i = 1, #objLines do
        local line = objLines[i]
        if type(line) == "string" and line ~= "" then
            local low = line:lower()
            -- Try numeric count directly before item name/stem: e.g. "5 healing potions", "10x silk cloth"
            local num = low:match("(%d+)%s*x?%s+" .. patExact)
                or (stem ~= "" and low:match("(%d+)%s*x?%s+" .. patStem))
            if num then
                local n = tonumber(num)
                if n and n > 0 then
                    return n
                end
            end
            -- Try "Item Name: 0/5" or "Item Name (5)"
            num = low:match(patExact .. "[^%d]-/(%d+)")
                or low:match(patExact .. "%s*%((%d+)%)")
            if num then
                local n = tonumber(num)
                if n and n > 0 then
                    return n
                end
            end
            -- Try word-number or article ("a frost oil", "an elixir", "two lesser invisibility potions")
            local word = low:match("%f[%a](%a+)%s+" .. patExact)
                or (stem ~= "" and low:match("%f[%a](%a+)%s+" .. patStem))
            if word and WORD_NUMBERS[word] then
                return WORD_NUMBERS[word]
            end
        end
    end

    return nil
end

local function HasAnyNpcSpawn(npcIds)
    if type(npcIds) ~= "table" or #npcIds == 0 then
        return false
    end
    local playerFaction = GetPlayerFactionLetter()
    local getSpawns = (providerType == "QuestieDB" and libQDB and libQDB.Npc and libQDB.Npc.spawns) or nil
    for i = 1, #npcIds do
        local npcID = npcIds[i]
        if IsNpcFriendlyToPlayer(npcID, playerFaction) then
            if not getSpawns then
                return true -- cannot check spawns; friendly check passed
            end
            local sp = getSpawns(npcID)
            if type(sp) == "table" and next(sp) ~= nil then
                return true
            end
        end
    end
    return false
end

local function HasAnyObjectSpawn(objIds)
    if type(objIds) ~= "table" or #objIds == 0 then
        return false
    end
    local getSpawns = (providerType == "QuestieDB" and libQDB and libQDB.Object and libQDB.Object.spawns) or nil
    if not getSpawns then
        return true
    end
    for i = 1, #objIds do
        local sp = getSpawns(objIds[i])
        if type(sp) == "table" and next(sp) ~= nil then
            return true
        end
    end
    return false
end

local function IsSodIncursionMission(qid, qName)
    if type(qName) == "string" then
        if qName:match("^Hinterlands Mission [IVX]+:")
            or qName:match("^Ashenvale Mission [IVX]+:")
            or qName:match("^Duskwood Mission [IVX]+:")
            or qName:match("^Feralas Mission [IVX]+:") then
            return true
        end
    end
    return false
end

local function HasAnyItemSource(itemIds)
    if type(itemIds) ~= "table" or #itemIds == 0 then
        return false
    end
    if providerType ~= "QuestieDB" or not (libQDB and libQDB.Item) then
        return true
    end
    for i = 1, #itemIds do
        local iid = itemIds[i]
        if type(iid) == "number" and iid > 0 then
            local nd = ItemField(iid, "npcDrops")
            local od = ItemField(iid, "objectDrops")
            local vd = ItemField(iid, "vendors")
            if (type(nd) == "table" and #nd > 0)
                or (type(od) == "table" and #od > 0)
                or (type(vd) == "table" and #vd > 0) then
                return true
            end
        end
    end
    return false
end

local function IsQuestObtainableForPrep(qid)
    -- 1. Respect Questie's own hiddenQuests table (filters removed/SoD/unobtainable quests on Forever)
    if IsHiddenByQuestie(qid) then
        return false
    end

    -- 2. Skip holiday, seasonal, battleground, and other non-class/non-profession negative sorts
    local zoneOrSort = QField(qid, "zoneOrSort") or 0
    if zoneOrSort < 0 and not CLASS_SORTS[zoneOrSort] and not PROFESSION_SORTS[zoneOrSort] then
        return false
    end

    -- 3. Skip quests requiring professions or specializations the player does not have
    if not PlayerMeetsProfessionRequirements(qid) then
        return false
    end

    -- 4. Skip leftover SoD Nightmare Incursion missions even when Questie itself isn't loaded
    local qName = QField(qid, "name")
    if IsSodIncursionMission(qid, qName) then
        return false
    end

    -- 5. Skip breadcrumbs / skipped chain steps whose target or follow-up is already completed
    local breadTarget = QField(qid, "breadcrumbForQuestId") or 0
    if breadTarget > 0 and IsQuestCompleted(breadTarget) then
        return false
    end
    local nextInChain = QField(qid, "nextQuestInChain") or 0
    if nextInChain > 0 and IsQuestCompleted(nextInChain) then
        return false
    end

    -- 6. Require at least one valid starter (quests with nil startedBy are unobtainable/placeholder)
    local startedBy = QField(qid, "startedBy")
    if type(startedBy) ~= "table" then
        return false
    end
    local npcs = startedBy[1]
    local objs = startedBy[2]
    local items = startedBy[3]
    local hasNpc = (type(npcs) == "table" and #npcs > 0)
    local hasObj = (type(objs) == "table" and #objs > 0)
    local hasItem = (type(items) == "table" and #items > 0)
    if not hasNpc and not hasObj and not hasItem then
        return false
    end
    local npcSpawned = hasNpc and HasAnyNpcSpawn(npcs)
    local objSpawned = hasObj and HasAnyObjectSpawn(objs)
    local itemObtainable = hasItem and HasAnyItemSource(items)
    if not npcSpawned and not objSpawned and not itemObtainable then
        return false
    end

    return true
end

-- Returns sorted list of buyable quest items for uncompleted leveling quests in uiMapID (cached per zone)
function ns.GetZonePrepItems(uiMapID)
    if not uiMapID or type(uiMapID) ~= "number" or uiMapID <= 0 or providerType == "Blizzard" then
        return {}
    end

    if not reverseIndexReady then
        if not reverseIndexTicker and not (C_Timer and C_Timer.NewTicker) then
            StartReverseIndexBuild()
        else
            return {}
        end
    end

    local cached = zonePrepCache[uiMapID]
    if cached then
        return cached
    end

    EnsureUiMapIndex()
    local areas = uiMapToAreas and uiMapToAreas[uiMapID]
    if not areas or #areas == 0 or not zoneQuests then
        zonePrepCache[uiMapID] = {}
        return zonePrepCache[uiMapID]
    end

    local byItem = {}
    local seenQuest = {}
    local hasPending = false

    for a = 1, #areas do
        local qList = zoneQuests[areas[a]]
        if qList then
            for i = 1, #qList do
                local qid = qList[i]
                if not seenQuest[qid] then
                    seenQuest[qid] = true
                    if IsQuestForPlayer(qid) and not IsQuestCompleted(qid) and not IsExclusiveQuestCompleted(qid) and IsQuestObtainableForPrep(qid) then
                        local _, isRepeatable = GetQuestRepeatability(qid)
                        if not isRepeatable then
                            local sourceItem = QField(qid, "sourceItemId") or 0
                            local candidateItems = nil

                            local objectives = QField(qid, "objectives")
                            if type(objectives) == "table" and type(objectives[3]) == "table" then
                                local itemObjs = objectives[3]
                                for j = 1, #itemObjs do
                                    local row = itemObjs[j]
                                    local itemID = type(row) == "table" and row[1] or row
                                    if type(itemID) == "number" and itemID > 0 and itemID ~= sourceItem then
                                        candidateItems = candidateItems or {}
                                        candidateItems[itemID] = true
                                    end
                                end
                            end

                            local reqSrc = QField(qid, "requiredSourceItems")
                            if type(reqSrc) == "table" then
                                for j = 1, #reqSrc do
                                    local itemID = reqSrc[j]
                                    if type(itemID) == "number" and itemID > 0 and itemID ~= sourceItem then
                                        candidateItems = candidateItems or {}
                                        candidateItems[itemID] = true
                                    end
                                end
                            end

                            local startedBy = QField(qid, "startedBy")
                            if type(startedBy) == "table" and type(startedBy[3]) == "table" then
                                local startItems = startedBy[3]
                                for j = 1, #startItems do
                                    local itemID = startItems[j]
                                    if type(itemID) == "number" and itemID > 0 and itemID ~= sourceItem then
                                        candidateItems = candidateItems or {}
                                        candidateItems[itemID] = true
                                    end
                                end
                            end

                            if candidateItems then
                                local qLevel = QField(qid, "questLevel") or 0
                                local qReqLevel = QField(qid, "requiredLevel") or 0
                                local qName = ns.GetSafeQuestTitle(qid) or ("Quest #" .. tostring(qid))
                                for itemID in pairs(candidateItems) do
                                    local entry = byItem[itemID]
                                    if not entry then
                                        local source, itemName, vendorName, alsoDrops = ClassifyBuyableItem(itemID)
                                        if source == "PENDING" then
                                            hasPending = true
                                        elseif source then
                                            entry = {
                                                itemID = itemID,
                                                name = itemName,
                                                source = source,
                                                vendorName = vendorName,
                                                alsoDrops = alsoDrops,
                                                minQuestLevel = (qLevel > 0) and qLevel or 999,
                                                maxQuestLevel = (qLevel > 0) and qLevel or 0,
                                                minReqLevel = (qReqLevel > 0) and qReqLevel or 999,
                                                totalCount = 0,
                                                countKnown = false,
                                                countExact = true,
                                                quests = {},
                                            }
                                            byItem[itemID] = entry
                                        end
                                    end
                                    if entry then
                                        if qLevel > 0 then
                                            if qLevel < entry.minQuestLevel then entry.minQuestLevel = qLevel end
                                            if qLevel > entry.maxQuestLevel then entry.maxQuestLevel = qLevel end
                                        end
                                        if qReqLevel > 0 and qReqLevel < entry.minReqLevel then
                                            entry.minReqLevel = qReqLevel
                                        end
                                        local qty = ExtractItemCountForQuest(qid, itemID, entry.name)
                                        if qty then
                                            entry.totalCount = entry.totalCount + qty
                                            entry.countKnown = true
                                        else
                                            entry.countExact = false
                                        end
                                        entry.quests[#entry.quests + 1] = {
                                            id = qid,
                                            name = qName,
                                            level = (qLevel > 0) and qLevel or nil,
                                            reqLevel = (qReqLevel > 0) and qReqLevel or nil,
                                            count = qty,
                                        }
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local result = {}
    for _, entry in pairs(byItem) do
        if entry.minQuestLevel == 999 then entry.minQuestLevel = nil end
        if entry.maxQuestLevel == 0 then entry.maxQuestLevel = nil end
        if entry.minReqLevel == 999 then entry.minReqLevel = nil end
        if not entry.countKnown then
            entry.totalCount = nil
        end
        table.sort(entry.quests, function(a, b)
            local la, lb = a.level or 999, b.level or 999
            if la ~= lb then return la < lb end
            return a.name < b.name
        end)
        result[#result + 1] = entry
    end

    table.sort(result, function(a, b)
        local la, lb = a.minQuestLevel or 999, b.minQuestLevel or 999
        if la ~= lb then
            return la < lb
        end
        if a.source ~= b.source then
            return a.source == "Vendor"
        end
        return a.name < b.name
    end)

    if not hasPending then
        zonePrepCache[uiMapID] = result
    end
    return result
end

--------------------------------------------------------------------------------
-- Zone Quest XP Breakdown (Green / Yellow / Orange / Red / Grey per World Map area)
--------------------------------------------------------------------------------
local questXpInitialized = false

local function InitQuestXP()
    if questXpInitialized then
        return
    end
    questXpInitialized = true

    if providerType == "QuestieDB" and libQDB and libQDB.Support and libQDB.Support.Get then
        local ok, support = pcall(libQDB.Support.Get, "QuestXP")
        if ok and type(support) == "table" and type(support.db) == "table" then
            questXpDB = support.db
            return
        end
    end

    if type(_G.QuestieLoader) == "table" and type(_G.QuestieLoader.ImportModule) == "function" then
        local ok, qxp = pcall(_G.QuestieLoader.ImportModule, _G.QuestieLoader, "QuestXP")
        if ok and type(qxp) == "table" and type(qxp.db) == "table" then
            questXpDB = qxp.db
        end
    end
end

local function GetGreyLevel(playerLevel)
    if type(_G.GetQuestGreenRange) == "function" then
        local ok, range = pcall(_G.GetQuestGreenRange)
        if ok and not ns.IsSecret(range) and type(range) == "number" and range > 0 then
            return playerLevel - range
        end
    end
    -- Classic / Forever grey quest level formula
    if playerLevel <= 5 then
        return 0
    elseif playerLevel <= 39 then
        return playerLevel - math.floor(playerLevel / 10) - 5
    elseif playerLevel <= 59 then
        return playerLevel - math.floor(playerLevel / 5) - 1
    end
    return playerLevel - 9
end

function ns.ClassifyQuestDifficulty(questLevel, playerLevel)
    if not questLevel or questLevel <= 0 or not playerLevel or playerLevel <= 0 then
        return "yellow"
    end
    local diff = questLevel - playerLevel
    if diff >= 5 then
        return "red"
    elseif diff >= 3 then
        return "orange"
    elseif diff >= -2 then
        return "yellow"
    elseif questLevel > GetGreyLevel(playerLevel) then
        return "green"
    end
    return "grey"
end

-- Exact WoW: Forever quest XP scaling (100% / 80% / 60% / 50%) + Classic rounding
local function ComputeForeverScaledXP(baseXP, xpLevel, playerLevel)
    if not baseXP or baseXP <= 0 or not xpLevel or xpLevel <= 0 then
        return 0
    end
    local xpMult = 2 * (xpLevel - playerLevel) + 20
    if xpMult < 5 then
        xpMult = 5
    elseif xpMult > 10 then
        xpMult = 10
    end
    local xp = baseXP * xpMult / 10
    if xp <= 100 then
        xp = 5 * math.floor((xp + 2) / 5)
    elseif xp <= 500 then
        xp = 10 * math.floor((xp + 5) / 10)
    elseif xp <= 1000 then
        xp = 25 * math.floor((xp + 12) / 25)
    else
        xp = 50 * math.floor((xp + 25) / 50)
    end
    return math.floor(xp)
end

function ns.GetZoneQuestXP(uiMapID, overridePlayerLevel)
    if not uiMapID or type(uiMapID) ~= "number" or uiMapID <= 0 or providerType == "Blizzard" then
        return nil
    end

    if not reverseIndexReady then
        if not reverseIndexTicker and not (C_Timer and C_Timer.NewTicker) then
            StartReverseIndexBuild()
        else
            return nil
        end
    end

    InitQuestXP()
    if not questXpDB then
        return nil
    end

    local playerLevel = overridePlayerLevel
    if not playerLevel then
        local lvl = UnitLevel and UnitLevel("player")
        if not ns.IsSecret(lvl) and type(lvl) == "number" and lvl > 0 then
            playerLevel = lvl
        end
    end
    if not playerLevel or playerLevel <= 0 then
        return nil
    end

    local cacheKey = tostring(uiMapID) .. ":" .. tostring(playerLevel)
    local cached = zoneXpCache[cacheKey]
    if cached then
        return cached
    end

    EnsureUiMapIndex()
    local areas = uiMapToAreas and uiMapToAreas[uiMapID]
    if not areas or #areas == 0 or not zoneQuests then
        return nil
    end

    local maxLevel = (type(_G.GetMaxPlayerLevel) == "function" and _G.GetMaxPlayerLevel()) or 60
    if ns.IsSecret(maxLevel) or type(maxLevel) ~= "number" or maxLevel <= 0 then
        maxLevel = 60
    end
    local isMaxLevel = (playerLevel >= maxLevel)

    local summary = {
        playerLevel = playerLevel,
        isMaxLevel = isMaxLevel,
        green  = { count = 0, xp = 0 },
        yellow = { count = 0, xp = 0 },
        orange = { count = 0, xp = 0 },
        red    = { count = 0, xp = 0 },
        grey   = { count = 0, xp = 0 },
        activeCount = 0,
        activeXP = 0,
        totalCount = 0,
        totalXP = 0,
        unknownXpCount = 0,
        quests = {},
    }

    -- Detect if this map is an overworld zone (has at least one non-dungeon, non-raid area)
    local isOverworldMap = false
    for a = 1, #areas do
        local aid = areas[a]
        if not RAID_AREAS[aid] and not (dungeonAreaSet and dungeonAreaSet[aid]) then
            isOverworldMap = true
            break
        end
    end

    local seenQuest = {}
    for a = 1, #areas do
        local areaID = areas[a]
        if not (isOverworldMap and (RAID_AREAS[areaID] or (dungeonAreaSet and dungeonAreaSet[areaID]))) then
            local qList = zoneQuests[areaID]
            if qList then
                for i = 1, #qList do
                    local qid = qList[i]
                    if not seenQuest[qid] then
                        seenQuest[qid] = true
                        if IsQuestForPlayer(qid)
                            and not IsQuestCompleted(qid)
                            and not IsExclusiveQuestCompleted(qid)
                            and IsQuestObtainableForPrep(qid) then
                            local _, isRepeatable = GetQuestRepeatability(qid)
                            if not isRepeatable then
                                local xpRow = questXpDB[qid]
                                local xpLevel = type(xpRow) == "table" and xpRow[1] or nil
                                local baseXP = type(xpRow) == "table" and xpRow[2] or nil
                                local qLevel = QField(qid, "questLevel") or 0
                                local effLevel = (qLevel > 0 and qLevel) or (xpLevel and xpLevel > 0 and xpLevel) or 0

                                local reqLevel = QField(qid, "requiredLevel") or 0
                                local reqMaxLevel = QField(qid, "requiredMaxLevel") or 0
                                local meetsMin = (reqLevel > 0 and playerLevel >= reqLevel)
                                    or (reqLevel <= 0 and (effLevel <= 0 or effLevel <= playerLevel + 5))
                                local meetsMax = (reqMaxLevel <= 0 or playerLevel <= reqMaxLevel)

                                if effLevel > 0 and meetsMin and meetsMax then
                                    local tier = ns.ClassifyQuestDifficulty(effLevel, playerLevel)
                                    local bucket = summary[tier]
                                    if bucket then
                                        if xpLevel and xpLevel > 0 and baseXP and baseXP > 0 then
                                            local earnedXP = isMaxLevel and 0 or ComputeForeverScaledXP(baseXP, xpLevel, playerLevel)
                                            bucket.count = bucket.count + 1
                                            bucket.xp = bucket.xp + earnedXP
                                            summary.totalCount = summary.totalCount + 1
                                            summary.totalXP = summary.totalXP + earnedXP
                                            if tier ~= "grey" then
                                                summary.activeCount = summary.activeCount + 1
                                                summary.activeXP = summary.activeXP + earnedXP
                                            end
                                            summary.quests[#summary.quests + 1] = {
                                                id = qid,
                                                name = ns.GetSafeQuestTitle(qid) or ("Quest #" .. tostring(qid)),
                                                level = effLevel,
                                                reqLevel = (reqLevel > 0) and reqLevel or nil,
                                                tier = tier,
                                                xp = earnedXP,
                                            }
                                            local excl = QField(qid, "exclusiveTo")
                                            if type(excl) == "table" then
                                                for e = 1, #excl do
                                                    local exID = excl[e]
                                                    if type(exID) == "number" and exID > 0 then
                                                        seenQuest[exID] = true
                                                    end
                                                end
                                            end
                                        else
                                            summary.unknownXpCount = summary.unknownXpCount + 1
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local tierOrder = { green = 1, yellow = 2, orange = 3, red = 4, grey = 5 }
    table.sort(summary.quests, function(a, b)
        local ta, tb = tierOrder[a.tier] or 9, tierOrder[b.tier] or 9
        if ta ~= tb then return ta < tb end
        if a.level ~= b.level then return a.level < b.level end
        return a.name < b.name
    end)

    zoneXpCache[cacheKey] = summary
    return summary
end

ns.OnInit(function()
    DetectProvider()
    InitEnums()
    InitPlayerMasks()
    InitDungeonAreas()
    InitQuestXP()
    RefreshPlayerProfessions()
    QueueReverseIndexBuild(false)

    local evFrame = CreateFrame("Frame")
    evFrame:RegisterEvent("SKILL_LINES_CHANGED")
    evFrame:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    evFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    evFrame:SetScript("OnEvent", function(_, event, arg1, arg2)
        if event == "SKILL_LINES_CHANGED" then
            RefreshPlayerProfessions()
            WipeTable(zonePrepCache)
            WipeTable(zoneXpCache)
            QueueUIRefresh()
        elseif (event == "ITEM_DATA_LOAD_RESULT" or event == "GET_ITEM_INFO_RECEIVED") and arg1 then
            if pendingItemLoads[arg1] then
                pendingItemLoads[arg1] = nil
                if event == "ITEM_DATA_LOAD_RESULT" and arg2 == false then
                    local retries = itemLoadRetries[arg1] or 0
                    if retries < 2 then
                        itemLoadRetries[arg1] = retries + 1
                        requestedItemLoads[arg1] = nil
                    end
                end
                ScheduleItemLoadRefresh()
            end
        end
    end)
end)
