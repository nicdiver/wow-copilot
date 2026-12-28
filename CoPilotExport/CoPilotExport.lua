-- CoPilotExport: Captures character info, equipped gear, active quest log,
-- and bag items into SavedVariables (CoPilotExportDB) on login, logout/reload,
-- and /export (with a copyable backup popup window).

CoPilotExportDB = CoPilotExportDB or {}

local ADDON_PREFIX = "|cff33ff99[CoPilotExport]|r "

local EQUIP_SLOTS = {
    { id = 1,  name = "Head" },
    { id = 2,  name = "Neck" },
    { id = 3,  name = "Shoulder" },
    { id = 4,  name = "Shirt" },
    { id = 5,  name = "Chest" },
    { id = 6,  name = "Waist" },
    { id = 7,  name = "Legs" },
    { id = 8,  name = "Feet" },
    { id = 9,  name = "Wrist" },
    { id = 10, name = "Hands" },
    { id = 11, name = "Finger0" },
    { id = 12, name = "Finger1" },
    { id = 13, name = "Trinket0" },
    { id = 14, name = "Trinket1" },
    { id = 15, name = "Back" },
    { id = 16, name = "MainHand" },
    { id = 17, name = "SecondaryHand" },
    { id = 18, name = "Ranged" },
    { id = 19, name = "Tabard" },
}

local function Print(msg)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(ADDON_PREFIX .. tostring(msg))
    end
end

local function Round(num, decimals)
    if type(num) ~= "number" then return nil end
    local mult = 10 ^ (decimals or 0)
    return math.floor(num * mult + 0.5) / mult
end

local function GetClientVersionInfo()
    local version, build, buildDate, tocVersion
    if GetBuildInfo then
        local ok, v, b, d, toc = pcall(GetBuildInfo)
        if ok then
            version, build, buildDate, tocVersion = v, b, d, toc
        end
    end
    return {
        flavor = "WoW Forever",
        version = version or "",
        build = build or "",
        date = buildDate or "",
        toc = tocVersion or 16001,
    }
end

local function SafeGetItemName(link, itemID)
    if link then
        local name = string.match(link, "%[(.-)%]")
        if name and name ~= "" then
            return name
        end
    end
    local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getItemInfo and (link or itemID) then
        local name = getItemInfo(link or itemID)
        if name then
            return name
        end
    end
    if itemID then
        return "Item #" .. tostring(itemID)
    end
    return "Unknown Item"
end

local function ParseItemIDFromLink(link)
    if not link then return nil end
    local idStr = string.match(link, "item:(%d+)")
    if idStr then
        return tonumber(idStr)
    end
    return nil
end

local function CleanStatKey(k)
    local s = tostring(k)
    if s == "RESISTANCE0_NAME" then return "ARMOR" end
    s = string.gsub(s, "^ITEM_MOD_", "")
    s = string.gsub(s, "_SHORT$", "")
    return s
end

local function CaptureItemStatsTable(link)
    if not link then return nil end
    local ok, raw = pcall(function()
        if C_Item and C_Item.GetItemStats then return C_Item.GetItemStats(link) end
        if GetItemStats then return GetItemStats(link) end
        return nil
    end)
    if not ok or type(raw) ~= "table" then return nil end
    local out = {}
    local hasAny = false
    for k, v in pairs(raw) do
        if type(v) == "number" and v ~= 0 then
            out[CleanStatKey(k)] = Round(v, 2)
            hasAny = true
        end
    end
    return hasAny and out or nil
end

local scanTip
local function ShouldSkipTooltipLine(text)
    if not text or text == "" then return true end
    if text == "Soulbound" or text == "Binds when picked up" or text == "Binds when equipped"
        or text == "Binds when used" or text == "Unique" or text == "Unique-Equipped"
        or text == "Quest Item" then
        return true
    end
    if string.match(text, "^Durability ") or string.match(text, "^Sell Price:")
        or string.match(text, "^Made by ") or string.match(text, "^<") then
        return true
    end
    return false
end

local function CaptureTooltipLines(kind, arg1, arg2)
    local lines = {}
    if C_TooltipInfo then
        local ok, data = pcall(function()
            if kind == "bag" then
                return C_TooltipInfo.GetBagItem(arg1, arg2)
            elseif kind == "equipped" then
                return C_TooltipInfo.GetInventoryItem("player", arg1)
            end
            return nil
        end)
        if ok and type(data) == "table" and type(data.lines) == "table" then
            for i, line in ipairs(data.lines) do
                if i > 1 then
                    local left = type(line.leftText) == "string" and line.leftText or ""
                    local right = type(line.rightText) == "string" and line.rightText or ""
                    if not ShouldSkipTooltipLine(left) then
                        if right ~= "" then
                            table.insert(lines, left .. " | " .. right)
                        else
                            table.insert(lines, left)
                        end
                    end
                end
            end
            return #lines > 0 and lines or nil
        end
    end

    if not scanTip then
        scanTip = CreateFrame("GameTooltip", "CoPilotExportScanTip", nil, "GameTooltipTemplate")
    end
    scanTip:SetOwner(WorldFrame or UIParent, "ANCHOR_NONE")
    scanTip:ClearLines()
    pcall(function()
        if kind == "bag" then
            scanTip:SetBagItem(arg1, arg2)
        elseif kind == "equipped" then
            scanTip:SetInventoryItem("player", arg1)
        end
    end)
    local num = scanTip:NumLines() or 0
    for i = 2, num do
        local fl = _G["CoPilotExportScanTipTextLeft" .. i]
        local fr = _G["CoPilotExportScanTipTextRight" .. i]
        local left = fl and fl:GetText() or ""
        local right = fr and fr:GetText() or ""
        if not ShouldSkipTooltipLine(left) then
            if right ~= "" then
                table.insert(lines, left .. " | " .. right)
            else
                table.insert(lines, left)
            end
        end
    end
    return #lines > 0 and lines or nil
end

local function EnrichEquippableItem(entry, link, itemID, tooltipKind, arg1, arg2)
    local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local equipLoc
    if getItemInfo and (link or itemID) then
        local ok, _, _, quality, iLvl, reqLevel, _, subType, _, eLoc = pcall(getItemInfo, link or itemID)
        if ok then
            equipLoc = eLoc
            if quality then entry.quality = quality end
            if iLvl and iLvl > 0 then entry.iLvl = iLvl end
            if reqLevel and reqLevel > 0 then entry.reqLevel = reqLevel end
            if subType and subType ~= "" then entry.subType = subType end
            if eLoc and eLoc ~= "" then entry.equipLoc = eLoc end
        end
    end
    local isEquippable = (tooltipKind == "equipped")
        or (equipLoc and equipLoc ~= "" and equipLoc ~= "INVTYPE_BAG"
            and equipLoc ~= "INVTYPE_QUIVER" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE")
    if isEquippable then
        local stats = CaptureItemStatsTable(link)
        if stats then entry.stats = stats end
        local tooltip = CaptureTooltipLines(tooltipKind, arg1, arg2)
        if tooltip then entry.tooltip = tooltip end
    end
end

local function CaptureGear()
    local gear = {}
    for _, slot in ipairs(EQUIP_SLOTS) do
        local link = GetInventoryItemLink("player", slot.id)
        local itemID = GetInventoryItemID and GetInventoryItemID("player", slot.id) or ParseItemIDFromLink(link)
        if link or itemID then
            local entry = {
                slot = slot.name,
                name = SafeGetItemName(link, itemID),
                id = itemID or 0,
            }
            if slot.name ~= "Shirt" and slot.name ~= "Tabard" then
                EnrichEquippableItem(entry, link, itemID, "equipped", slot.id)
            end
            table.insert(gear, entry)
        elseif slot.name ~= "Shirt" and slot.name ~= "Tabard" then
            table.insert(gear, {
                slot = slot.name,
                name = "(Empty)",
                id = 0,
            })
        end
    end
    return gear
end

local function CaptureQuests()
    local quests = {}
    local currentHeader = "General"

    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        local numEntries = C_QuestLog.GetNumQuestLogEntries() or 0
        for i = 1, numEntries do
            local info = C_QuestLog.GetInfo(i)
            if info then
                if info.isHeader then
                    currentHeader = info.title or "General"
                elseif not info.isHidden then
                    local questID = info.questID
                    local tagName = ""
                    if questID and C_QuestLog.GetQuestTagInfo then
                        local tagInfo = C_QuestLog.GetQuestTagInfo(questID)
                        if tagInfo and tagInfo.tagName then
                            tagName = tagInfo.tagName
                        end
                    end

                    local isComplete = false
                    if questID and C_QuestLog.IsComplete then
                        isComplete = C_QuestLog.IsComplete(questID) and true or false
                    end
                    local isFailed = false
                    if questID and C_QuestLog.IsFailed then
                        isFailed = C_QuestLog.IsFailed(questID) and true or false
                    end

                    local status = "In Progress"
                    if isFailed then
                        status = "Failed"
                    elseif isComplete then
                        status = "Complete"
                    end

                    local objectives = {}
                    if questID and C_QuestLog.GetQuestObjectives then
                        local objs = C_QuestLog.GetQuestObjectives(questID)
                        if objs then
                            for _, o in ipairs(objs) do
                                table.insert(objectives, {
                                    text = o.text or "",
                                    type = o.type or "",
                                    finished = o.finished and true or false,
                                })
                            end
                        end
                    end

                    table.insert(quests, {
                        header = currentHeader,
                        questID = questID or 0,
                        level = info.level or 0,
                        title = info.title or "Unknown Quest",
                        tag = tagName,
                        status = status,
                        objectives = objectives,
                    })
                end
            end
        end
    elseif GetNumQuestLogEntries and GetQuestLogTitle then
        local prevSelection = GetQuestLogSelection and GetQuestLogSelection() or 0
        local numEntries = GetNumQuestLogEntries() or 0
        for i = 1, numEntries do
            local title, level, questTag, isHeader, _, isComplete = GetQuestLogTitle(i)
            if isHeader then
                currentHeader = title or "General"
            elseif title then
                local status = "In Progress"
                if isComplete == 1 then
                    status = "Complete"
                elseif isComplete == -1 then
                    status = "Failed"
                end

                local objectives = {}
                if SelectQuestLogEntry and GetNumQuestLeaderBoards and GetQuestLogLeaderBoard then
                    SelectQuestLogEntry(i)
                    local numObj = GetNumQuestLeaderBoards() or 0
                    for j = 1, numObj do
                        local text, objType, finished = GetQuestLogLeaderBoard(j)
                        table.insert(objectives, {
                            text = text or "",
                            type = objType or "",
                            finished = finished and true or false,
                        })
                    end
                end

                table.insert(quests, {
                    header = currentHeader,
                    questID = 0,
                    level = level or 0,
                    title = title,
                    tag = questTag or "",
                    status = status,
                    objectives = objectives,
                })
            end
        end
        if prevSelection and prevSelection > 0 and SelectQuestLogEntry then
            SelectQuestLogEntry(prevSelection)
        end
    end

    return quests
end

local isBankOpen = false

local function CaptureContainers(bagIDs)
    local byKey = {}

    for _, bag in ipairs(bagIDs) do
        local numSlots = 0
        if C_Container and C_Container.GetContainerNumSlots then
            numSlots = C_Container.GetContainerNumSlots(bag) or 0
        elseif GetContainerNumSlots then
            numSlots = GetContainerNumSlots(bag) or 0
        end

        for slot = 1, numSlots do
            local itemID, count, link, itemName
            if C_Container and C_Container.GetContainerItemInfo then
                local info = C_Container.GetContainerItemInfo(bag, slot)
                if info then
                    itemID = info.itemID
                    count = info.stackCount or 1
                    link = info.hyperlink
                    itemName = info.itemName
                end
            elseif GetContainerItemInfo then
                local _, stackCount = GetContainerItemInfo(bag, slot)
                link = GetContainerItemLink and GetContainerItemLink(bag, slot) or nil
                if link then
                    itemID = ParseItemIDFromLink(link)
                    count = stackCount or 1
                end
            end

            if itemID or link then
                local name = itemName or SafeGetItemName(link, itemID)
                local key = itemID and ("id:" .. tostring(itemID)) or ("name:" .. tostring(name))
                if byKey[key] then
                    byKey[key].count = byKey[key].count + (count or 1)
                else
                    local entry = {
                        name = name,
                        id = itemID or 0,
                        count = count or 1,
                    }
                    EnrichEquippableItem(entry, link, itemID, "bag", bag, slot)
                    byKey[key] = entry
                end
            end
        end
    end

    local items = {}
    for _, item in pairs(byKey) do
        table.insert(items, item)
    end
    table.sort(items, function(a, b)
        return tostring(a.name) < tostring(b.name)
    end)

    return items
end

local function CaptureBags()
    local maxBag = NUM_BAG_SLOTS or 4
    local bagIDs = {}
    for bag = 0, maxBag do
        table.insert(bagIDs, bag)
    end
    return CaptureContainers(bagIDs)
end

local function CaptureBank()
    local maxBag = NUM_BAG_SLOTS or 4
    local maxBankBags = NUM_BANKBAGSLOTS or 6
    local bagIDs = { BANK_CONTAINER or -1 }
    for bag = maxBag + 1, maxBag + maxBankBags do
        table.insert(bagIDs, bag)
    end
    return CaptureContainers(bagIDs)
end

local function SafeGetSpellName(spellID)
    if not spellID then return nil end
    if C_Spell and C_Spell.GetSpellInfo then
        local ok, info = pcall(C_Spell.GetSpellInfo, spellID)
        if ok and info and info.name then
            return info.name
        end
    end
    if GetSpellInfo then
        local ok, name = pcall(GetSpellInfo, spellID)
        if ok and name then
            return name
        end
    end
    return nil
end

local function SafeGetSpellDesc(spellID)
    if not spellID or spellID == 0 then return "" end
    local desc
    if C_Spell and C_Spell.GetSpellDescription then
        local ok, d = pcall(C_Spell.GetSpellDescription, spellID)
        if ok and type(d) == "string" then desc = d end
    elseif GetSpellDescription then
        local ok, d = pcall(GetSpellDescription, spellID)
        if ok and type(d) == "string" then desc = d end
    end
    if (not desc or desc == "") and C_Spell and C_Spell.RequestLoadSpellData then
        pcall(C_Spell.RequestLoadSpellData, spellID)
    end
    return desc or ""
end

local function CaptureStats()
    local stats = {}
    if UnitStat then
        local names = { "strength", "agility", "stamina", "intellect", "spirit" }
        for i, key in ipairs(names) do
            local ok, _, eff = pcall(UnitStat, "player", i)
            if ok and type(eff) == "number" then
                stats[key] = eff
            end
        end
    end
    if GetSpellBonusHealing then
        local ok, bh = pcall(GetSpellBonusHealing)
        if ok and type(bh) == "number" then stats.bonusHealing = bh end
    end
    if GetSpellBonusDamage then
        local okN, nat = pcall(GetSpellBonusDamage, 4)
        if okN and type(nat) == "number" then stats.bonusDamageNature = nat end
        local okA, arc = pcall(GetSpellBonusDamage, 7)
        if okA and type(arc) == "number" then stats.bonusDamageArcane = arc end
    end
    if GetSpellCritChance then
        local ok, sc = pcall(GetSpellCritChance, 4)
        if ok and type(sc) == "number" then stats.spellCritPct = Round(sc, 2) end
    end
    if GetSpellHitModifier then
        local ok, sh = pcall(GetSpellHitModifier)
        if ok and type(sh) == "number" then stats.spellHitPct = Round(sh, 2) end
    end
    if GetManaRegen then
        local ok, base, casting = pcall(GetManaRegen)
        if ok and type(base) == "number" then
            stats.mp5Base = Round(base * 5, 1)
            if type(casting) == "number" then
                stats.mp5Casting = Round(casting * 5, 1)
            end
        end
    end
    if UnitAttackPower then
        local ok, base, pos, neg = pcall(UnitAttackPower, "player")
        if ok and type(base) == "number" then
            stats.attackPower = base + (pos or 0) + (neg or 0)
        end
    end
    if GetCritChance then
        local ok, mc = pcall(GetCritChance)
        if ok and type(mc) == "number" then stats.meleeCritPct = Round(mc, 2) end
    end
    if GetHitModifier then
        local ok, mh = pcall(GetHitModifier)
        if ok and type(mh) == "number" then stats.meleeHitPct = Round(mh, 2) end
    end
    if UnitArmor then
        local ok, _, eff = pcall(UnitArmor, "player")
        if ok and type(eff) == "number" then stats.armor = eff end
    end
    if UnitHealthMax then
        local ok, hp = pcall(UnitHealthMax, "player")
        if ok and type(hp) == "number" then stats.maxHealth = hp end
    end
    if UnitPowerMax then
        local ok, mp = pcall(UnitPowerMax, "player", 0)
        if ok and type(mp) == "number" then stats.maxMana = mp end
    end
    return stats
end

local function IsProfessionHeader(header)
    if not header or header == "" then return false end
    local h = string.lower(header)
    return string.find(h, "profession", 1, true) ~= nil
        or string.find(h, "secondary", 1, true) ~= nil
        or string.find(h, "trade", 1, true) ~= nil
end

local function ExpandSkillHeadersIfNeeded()
    if C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetSkillLineInfo and C_SkillInfo.ExpandSkillHeader then
        local okN, num = pcall(C_SkillInfo.GetNumSkillLines)
        if okN and num then
            for i = num, 1, -1 do
                local okI, info = pcall(C_SkillInfo.GetSkillLineInfo, i)
                if okI and info and info.isHeader and info.isCollapsed then
                    pcall(C_SkillInfo.ExpandSkillHeader, i)
                end
            end
        end
    elseif GetNumSkillLines and GetSkillLineInfo and ExpandSkillHeader then
        local okN, num = pcall(GetNumSkillLines)
        if okN and num then
            for i = 1, num do
                local okI, _, isHeader, isExpanded = pcall(GetSkillLineInfo, i)
                if okI and isHeader and not isExpanded then
                    pcall(ExpandSkillHeader, 0)
                    break
                end
            end
        end
    end
end

local function CaptureProfessions()
    local profs = {}
    local currentHeader = ""

    -- WoW Forever (16001): C_SkillInfo (deduplicated by profession name)
    if C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetSkillLineInfo then
        local okN, num = pcall(C_SkillInfo.GetNumSkillLines)
        if okN and num and num > 0 then
            local seen = {}
            for i = 1, num do
                local okI, info = pcall(C_SkillInfo.GetSkillLineInfo, i)
                if okI and info and info.name then
                    if info.isHeader then
                        currentHeader = info.name
                    elseif IsProfessionHeader(currentHeader) and not seen[info.name] then
                        seen[info.name] = true
                        table.insert(profs, {
                            name = info.name,
                            category = currentHeader,
                            skill = info.rank or 0,
                            maxSkill = info.maxRank or info.maxSkill or 0,
                            modifier = info.rankModifier or info.modifier or info.tempModifier or 0,
                            skillID = info.skillID or 0,
                        })
                    end
                end
            end
            return profs
        end
    end

    -- Fallback: Classic GetNumSkillLines / GetSkillLineInfo
    if GetNumSkillLines and GetSkillLineInfo then
        local okN, num = pcall(GetNumSkillLines)
        if okN and num and num > 0 then
            for i = 1, num do
                local okI, name, isHeader, _, rank, _, modifier, maxRank = pcall(GetSkillLineInfo, i)
                if okI and name then
                    if isHeader then
                        currentHeader = name
                    elseif IsProfessionHeader(currentHeader) then
                        table.insert(profs, {
                            name = name,
                            category = currentHeader,
                            skill = rank or 0,
                            maxSkill = maxRank or 0,
                            modifier = modifier or 0,
                        })
                    end
                end
            end
            return profs
        end
    end

    -- Fallback: Retail GetProfessions / GetProfessionInfo
    if GetProfessions and GetProfessionInfo then
        local okP, p1, p2, arch, fish, cook, fa = pcall(GetProfessions)
        if okP then
            for _, idx in ipairs({ p1, p2, cook, fish, fa, arch }) do
                if idx then
                    local okI, name, _, skill, maxSkill, _, _, _, mod = pcall(GetProfessionInfo, idx)
                    if okI and name then
                        table.insert(profs, {
                            name = name,
                            category = "Profession",
                            skill = skill or 0,
                            maxSkill = maxSkill or 0,
                            modifier = mod or 0,
                        })
                    end
                end
            end
        end
    end

    return profs
end

local function CaptureTalents()
    local talents = {
        source = "none",
        unspent = 0,
        spent = 0,
        list = {},
        allNodes = {},
    }

    -- Modern C_ClassTalents / C_Traits (WoW Forever 16001)
    if C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_Traits and C_Traits.GetConfigInfo then
        local okCfg, configID = pcall(C_ClassTalents.GetActiveConfigID)
        if okCfg and configID then
            local okInfo, configInfo = pcall(C_Traits.GetConfigInfo, configID)
            local treeIDs = okInfo and configInfo and configInfo.treeIDs
            if treeIDs and #treeIDs > 0 then
                talents.source = "C_Traits"
                for _, treeID in ipairs(treeIDs) do
                    if C_Traits.GetTreeCurrencyInfo then
                        local okCur, curList = pcall(C_Traits.GetTreeCurrencyInfo, configID, treeID, true)
                        if okCur and curList then
                            for _, c in ipairs(curList) do
                                if c and c.quantity then
                                    talents.unspent = talents.unspent + c.quantity
                                end
                            end
                        end
                    end

                    local okNodes, nodeIDs = pcall(C_Traits.GetTreeNodes, treeID)
                    if okNodes and nodeIDs then
                        for _, nodeID in ipairs(nodeIDs) do
                            local okNode, node = pcall(C_Traits.GetNodeInfo, configID, nodeID)
                            if okNode and node and node.posX then
                                local rank = node.ranksPurchased or node.currentRank or node.activeRank or 0
                                local entryID = (node.activeEntry and node.activeEntry.entryID)
                                    or (node.entryIDs and node.entryIDs[1])
                                local spellID, name
                                if entryID and C_Traits.GetEntryInfo then
                                    local okE, entry = pcall(C_Traits.GetEntryInfo, configID, entryID)
                                    if okE and entry and entry.definitionID and C_Traits.GetDefinitionInfo then
                                        local okD, def = pcall(C_Traits.GetDefinitionInfo, entry.definitionID)
                                        if okD and def then
                                            spellID = def.spellID or def.overriddenSpellID
                                            name = (def.overrideName and def.overrideName ~= "" and def.overrideName)
                                                or SafeGetSpellName(spellID)
                                        end
                                    end
                                end
                                local desc = SafeGetSpellDesc(spellID)
                                local entryObj = {
                                    name = name or ("Node " .. tostring(nodeID)),
                                    rank = rank,
                                    maxRank = node.maxRanks or rank,
                                    spellID = spellID or 0,
                                    posX = node.posX or 0,
                                    posY = node.posY or 0,
                                    desc = desc,
                                }
                                table.insert(talents.allNodes, entryObj)
                                if rank > 0 then
                                    talents.spent = talents.spent + rank
                                    table.insert(talents.list, entryObj)
                                end
                            end
                        end
                    end
                end
                local sortNodes = function(a, b)
                    if a.posX ~= b.posX then return a.posX < b.posX end
                    return a.posY < b.posY
                end
                table.sort(talents.list, sortNodes)
                table.sort(talents.allNodes, sortNodes)
                return talents
            end
        end
    end

    -- Fallback: Classic GetNumTalentTabs / GetTalentInfo
    if GetNumTalentTabs and GetNumTalents and GetTalentInfo then
        talents.source = "Classic"
        if UnitCharacterPoints then
            local okP, pts = pcall(UnitCharacterPoints, "player")
            if okP and pts then talents.unspent = pts end
        end
        local okTabs, numTabs = pcall(GetNumTalentTabs)
        if okTabs and numTabs then
            for tab = 1, numTabs do
                local tabName = "Tree " .. tostring(tab)
                if GetTalentTabInfo then
                    local okTN, tn = pcall(GetTalentTabInfo, tab)
                    if okTN and tn then tabName = tn end
                end
                local okNum, numTalents = pcall(GetNumTalents, tab)
                if okNum and numTalents then
                    for i = 1, numTalents do
                        local okT, name, _, tier, col, rank, maxRank = pcall(GetTalentInfo, tab, i)
                        if okT and name and rank and rank > 0 then
                            talents.spent = talents.spent + rank
                            table.insert(talents.list, {
                                tab = tabName,
                                name = name,
                                rank = rank,
                                maxRank = maxRank or rank,
                                tier = tier or 0,
                                col = col or 0,
                            })
                        end
                    end
                end
            end
        end
    end

    return talents
end

local function CaptureSpellbook()
    local spells = {}
    local seen = {}

    if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and C_SpellBook.GetSpellBookSkillLineInfo and C_SpellBook.GetSpellBookItemInfo then
        local bank = (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
        local okTabs, numTabs = pcall(C_SpellBook.GetNumSpellBookSkillLines)
        if okTabs and numTabs then
            for t = 1, numTabs do
                local okLine, lineInfo = pcall(C_SpellBook.GetSpellBookSkillLineInfo, t)
                if okLine and lineInfo then
                    local tabName = lineInfo.name or ("Tab " .. tostring(t))
                    local offset = lineInfo.itemIndexOffset or 0
                    local count = lineInfo.numSpellBookItems or 0
                    for i = offset + 1, offset + count do
                        local okItem, it = pcall(C_SpellBook.GetSpellBookItemInfo, i, bank)
                        if okItem and it and not it.isPassive then
                            local spellID = it.spellID or it.actionID
                            local name = it.name or SafeGetSpellName(spellID)
                            local subName = it.subName or ""
                            if name and spellID then
                                local key = tostring(spellID) .. ":" .. name
                                if not seen[key] then
                                    seen[key] = true
                                    table.insert(spells, {
                                        tab = tabName,
                                        name = name,
                                        subName = subName,
                                        spellID = spellID,
                                    })
                                end
                            end
                        end
                    end
                end
            end
            return spells
        end
    end

    if GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemName then
        local bookType = BOOKTYPE_SPELL or "spell"
        local okTabs, numTabs = pcall(GetNumSpellTabs)
        if okTabs and numTabs then
            for t = 1, numTabs do
                local okT, tabName, _, offset, num = pcall(GetSpellTabInfo, t)
                if okT and offset and num then
                    for i = offset + 1, offset + num do
                        local okN, name, subName = pcall(GetSpellBookItemName, i, bookType)
                        local okI, itemType, spellID = pcall(GetSpellBookItemInfo, i, bookType)
                        if okN and name and (not okI or itemType == "SPELL") then
                            local isPassive = IsPassiveSpell and IsPassiveSpell(i, bookType)
                            if not isPassive then
                                local key = tostring(spellID or 0) .. ":" .. name
                                if not seen[key] then
                                    seen[key] = true
                                    table.insert(spells, {
                                        tab = tabName or ("Tab " .. tostring(t)),
                                        name = name,
                                        subName = subName or "",
                                        spellID = spellID or 0,
                                    })
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    return spells
end

local function GetBarNameForSlot(slot)
    if slot >= 1 and slot <= 12 then return "Bar1"
    elseif slot >= 13 and slot <= 24 then return "Bar2"
    elseif slot >= 25 and slot <= 36 then return "RightBar1"
    elseif slot >= 37 and slot <= 48 then return "RightBar2"
    elseif slot >= 49 and slot <= 60 then return "BottomRight"
    elseif slot >= 61 and slot <= 72 then return "BottomLeft"
    elseif slot >= 73 and slot <= 84 then return "BonusBar1_Cat"
    elseif slot >= 85 and slot <= 96 then return "BonusBar2_Prowl"
    elseif slot >= 97 and slot <= 108 then return "BonusBar3_Bear"
    elseif slot >= 109 and slot <= 120 then return "BonusBar4_Moonkin"
    else return "Extra" end
end

local function CaptureActionBars()
    local bars = {}
    if not GetActionInfo then return bars end
    for slot = 1, 120 do
        local ok, kind, id, subType = pcall(GetActionInfo, slot)
        if ok and kind then
            local name = ""
            if kind == "spell" then
                name = SafeGetSpellName(id) or ("Spell #" .. tostring(id))
            elseif kind == "item" then
                name = SafeGetItemName(nil, id)
            elseif kind == "macro" then
                if GetMacroInfo then
                    local okM, mName = pcall(GetMacroInfo, id)
                    if okM and mName then name = mName end
                end
                if name == "" and GetActionText then
                    local okT, txt = pcall(GetActionText, slot)
                    if okT and txt then name = txt end
                end
            else
                if GetActionText then
                    local okT, txt = pcall(GetActionText, slot)
                    if okT and txt then name = txt end
                end
            end
            table.insert(bars, {
                slot = slot,
                bar = GetBarNameForSlot(slot),
                button = ((slot - 1) % 12) + 1,
                kind = kind,
                id = id or 0,
                subType = subType or "",
                name = name,
            })
        end
    end
    return bars
end

local function CaptureMacros()
    local macros = {}
    if not GetNumMacros or not GetMacroInfo then return macros end
    local okN, numGlobal, numChar = pcall(GetNumMacros)
    if not okN then return macros end
    for i = 1, (numGlobal or 0) do
        local ok, name, icon, body = pcall(GetMacroInfo, i)
        if ok and name then
            table.insert(macros, { scope = "account", index = i, name = name, icon = tostring(icon or ""), body = body or "" })
        end
    end
    local charStart = (MAX_ACCOUNT_MACROS or 120) + 1
    for i = charStart, charStart + (numChar or 0) - 1 do
        local ok, name, icon, body = pcall(GetMacroInfo, i)
        if ok and name then
            table.insert(macros, { scope = "character", index = i, name = name, icon = tostring(icon or ""), body = body or "" })
        end
    end
    return macros
end

local function CaptureBindings()
    local bindings = {}
    if not GetBindingKey then return bindings end
    local prefixes = {
        { cmd = "ACTIONBUTTON", count = 12 },
        { cmd = "MULTIACTIONBAR1BUTTON", count = 12 },
        { cmd = "MULTIACTIONBAR2BUTTON", count = 12 },
        { cmd = "MULTIACTIONBAR3BUTTON", count = 12 },
        { cmd = "MULTIACTIONBAR4BUTTON", count = 12 },
        { cmd = "SHAPESHIFTBUTTON", count = 6 },
    }
    for _, p in ipairs(prefixes) do
        for i = 1, p.count do
            local cmd = p.cmd .. tostring(i)
            local ok, k1, k2 = pcall(GetBindingKey, cmd)
            if ok and (k1 or k2) then
                bindings[cmd] = k2 and (tostring(k1) .. ", " .. tostring(k2)) or tostring(k1)
            end
        end
    end
    return bindings
end

local function ReadQuestRewardItem(kind, idx)
    local link = GetQuestItemLink and GetQuestItemLink(kind, idx) or nil
    local name, _, count, quality
    if GetQuestItemInfo then
        local ok, n, tex, c, q = pcall(GetQuestItemInfo, kind, idx)
        if ok then
            name, count, quality = n, c, q
        end
    end
    local itemID = ParseItemIDFromLink(link)
    if not itemID and (not name or name == "") then
        return nil
    end

    local lines = {}
    if C_TooltipInfo then
        local okT, data = pcall(function()
            if C_TooltipInfo.GetQuestItem then
                return C_TooltipInfo.GetQuestItem(kind, idx)
            end
            return nil
        end)
        if (not okT or type(data) ~= "table" or type(data.lines) ~= "table") and link and C_TooltipInfo.GetHyperlink then
            okT, data = pcall(C_TooltipInfo.GetHyperlink, link)
        end
        if okT and type(data) == "table" and type(data.lines) == "table" then
            for i, line in ipairs(data.lines) do
                if i > 1 then
                    local left = type(line.leftText) == "string" and line.leftText or ""
                    local right = type(line.rightText) == "string" and line.rightText or ""
                    if not ShouldSkipTooltipLine(left) then
                        if right ~= "" then
                            table.insert(lines, left .. " | " .. right)
                        else
                            table.insert(lines, left)
                        end
                    end
                end
            end
        end
    end

    return {
        id = itemID,
        name = name or SafeGetItemName(link, itemID),
        link = link,
        quality = quality,
        count = count or 1,
        stats = CaptureItemStatsTable(link),
        tooltip = lines,
    }
end

local function CaptureQuestRewards(eventKind)
    local numChoices = GetNumQuestChoices and GetNumQuestChoices() or 0
    local numRewards = GetNumQuestRewards and GetNumQuestRewards() or 0
    if numChoices == 0 and numRewards == 0 then
        return
    end

    local choices = {}
    for i = 1, numChoices do
        local item = ReadQuestRewardItem("choice", i)
        if item then table.insert(choices, item) end
    end

    local rewards = {}
    for i = 1, numRewards do
        local item = ReadQuestRewardItem("reward", i)
        if item then table.insert(rewards, item) end
    end

    if #choices == 0 and #rewards == 0 then
        return
    end

    local questID = GetQuestID and GetQuestID() or 0
    local title = GetTitleText and GetTitleText() or ""
    local key = tostring((questID and questID ~= 0) and questID or title)
    if key == "" then
        return
    end

    local playerName = UnitName("player") or "Unknown"
    CoPilotExportDB = CoPilotExportDB or {}
    local function SaveRewardEntry(store)
        store = store or {}
        store[key] = {
            questID = questID,
            title = title,
            event = eventKind,
            capturedAt = date and date("%Y-%m-%d %H:%M:%S") or "",
            choices = choices,
            rewards = rewards,
        }
        store._latest = key

        -- Cap to the 10 most recent entries so SavedVariables stays small
        local order = store._order or {}
        for i = #order, 1, -1 do
            if order[i] == key then
                table.remove(order, i)
            end
        end
        table.insert(order, key)
        while #order > 10 do
            local oldest = table.remove(order, 1)
            store[oldest] = nil
        end
        store._order = order
        return store
    end

    CoPilotExportDB._lastQuestRewardsByChar = CoPilotExportDB._lastQuestRewardsByChar or {}
    CoPilotExportDB._lastQuestRewardsByChar[playerName] = SaveRewardEntry(CoPilotExportDB._lastQuestRewardsByChar[playerName])
    CoPilotExportDB._lastQuestRewards = SaveRewardEntry(CoPilotExportDB._lastQuestRewards)
end

local function CountEquipped(gear)
    local count = 0
    for _, g in ipairs(gear) do
        if g.id and g.id > 0 then
            count = count + 1
        end
    end
    return count
end

local function CaptureData(allowEmpty)
    CoPilotExportDB = CoPilotExportDB or {}

    local playerName = UnitName("player") or "Unknown"
    local realmName = GetRealmName and GetRealmName() or ""
    local level = UnitLevel("player") or 0
    local race = UnitRace("player") or ""
    local className, classFile = UnitClass("player")
    className = className or ""
    classFile = classFile or ""
    local zone = (GetRealZoneText and GetRealZoneText()) or (GetZoneText and GetZoneText()) or ""
    local subzone = (GetSubZoneText and GetSubZoneText()) or ""
    local money = (GetMoney and GetMoney()) or 0

    local gear = CaptureGear()
    local bags = CaptureBags()
    local quests = CaptureQuests()
    local talents = CaptureTalents()
    local stats = CaptureStats()
    local professions = CaptureProfessions()
    local clientVersion = GetClientVersionInfo()
    local spellbook = CaptureSpellbook()
    local actionBars = CaptureActionBars()
    local macros = CaptureMacros()
    local bindings = CaptureBindings()

    -- On PLAYER_LOGOUT / disconnect, the client can tear down inventory/money/quest
    -- caches before the event fires. Do not overwrite a valid snapshot with empty data.
    if not allowEmpty and CoPilotExportDB[playerName] then
        if CountEquipped(gear) == 0 and #bags == 0 and money == 0 then
            return CoPilotExportDB[playerName], false
        end
    end

    local prev = CoPilotExportDB[playerName]
    local bank = prev and prev.bank or nil
    local bankUpdatedAt = prev and prev.bankUpdatedAt or nil
    if isBankOpen then
        bank = CaptureBank()
        bankUpdatedAt = date and date("%Y-%m-%d %H:%M:%S") or ""
    end

    local data = {
        updatedAt = date and date("%Y-%m-%d %H:%M:%S") or "",
        clientVersion = clientVersion,
        name = playerName,
        realm = realmName,
        level = level,
        race = race,
        class = className,
        classFile = classFile,
        zone = zone,
        subzone = subzone,
        moneyCopper = money,
        stats = stats,
        professions = professions,
        gear = gear,
        quests = quests,
        bags = bags,
        bank = bank,
        bankUpdatedAt = bankUpdatedAt,
        talents = talents,
        spellbook = spellbook,
        actionBars = actionBars,
        macros = macros,
        bindings = bindings,
    }

    CoPilotExportDB[playerName] = data
    CoPilotExportDB._lastActivePlayer = playerName
    return data, true
end

local function BuildTextSummary(data)
    local lines = {}
    table.insert(lines, string.format(
        "=== %s (Lvl %d %s %s) - %s ===",
        data.name, data.level, data.race, data.class, data.realm
    ))
    local loc = data.zone
    if data.subzone and data.subzone ~= "" then
        loc = loc .. " / " .. data.subzone
    end
    table.insert(lines, "Location: " .. loc)
    if data.clientVersion then
        table.insert(lines, string.format(
            "Client: %s (%s, TOC %s)",
            tostring(data.clientVersion.flavor), tostring(data.clientVersion.version), tostring(data.clientVersion.toc)
        ))
    end
    table.insert(lines, "Updated: " .. tostring(data.updatedAt))
    if data.stats then
        table.insert(lines, string.format(
            "Stats: HP %s | Mana %s | Str %s | Agi %s | Sta %s | Int %s | Spi %s | AP %s | +Heal %s | +SP %s | Crit %.1f%%",
            tostring(data.stats.maxHealth or 0), tostring(data.stats.maxMana or 0),
            tostring(data.stats.strength or 0), tostring(data.stats.agility or 0),
            tostring(data.stats.stamina or 0), tostring(data.stats.intellect or 0),
            tostring(data.stats.spirit or 0), tostring(data.stats.attackPower or 0),
            tostring(data.stats.bonusHealing or 0),
            tostring(math.max(
                data.stats.bonusDamageNature or 0,
                data.stats.bonusDamageArcane or 0,
                data.stats.bonusDamageFire or 0,
                data.stats.bonusDamageFrost or 0,
                data.stats.bonusDamageShadow or 0,
                data.stats.bonusDamageHoly or 0
            )),
            tonumber(data.stats.spellCritPct or data.stats.meleeCritPct or 0)
        ))
    end
    if data.professions and #data.professions > 0 then
        local pParts = {}
        for _, p in ipairs(data.professions) do
            table.insert(pParts, string.format("%s %d/%d", p.name, p.skill or 0, p.maxSkill or 0))
        end
        table.insert(lines, "Professions: " .. table.concat(pParts, ", "))
    end
    table.insert(lines, "")

    table.insert(lines, "--- EQUIPPED GEAR ---")
    for _, g in ipairs(data.gear) do
        if g.id and g.id > 0 then
            table.insert(lines, string.format("%s: %s (ID: %d)", g.slot, g.name, g.id))
        else
            table.insert(lines, string.format("%s: %s", g.slot, g.name))
        end
    end
    table.insert(lines, "")

    table.insert(lines, string.format("--- ACTIVE QUESTS (%d) ---", #data.quests))
    local lastHeader = nil
    for _, q in ipairs(data.quests) do
        if q.header ~= lastHeader then
            table.insert(lines, "[" .. q.header .. "]")
            lastHeader = q.header
        end
        local tagPart = (q.tag and q.tag ~= "") and (" (" .. q.tag .. ")") or ""
        table.insert(lines, string.format("  [%d] %s%s - %s", q.level, q.title, tagPart, q.status))
        for _, obj in ipairs(q.objectives) do
            local mark = obj.finished and "[x]" or "[ ]"
            table.insert(lines, string.format("    %s %s", mark, obj.text))
        end
    end
    table.insert(lines, "")

    table.insert(lines, string.format("--- BAG ITEMS (%d unique) ---", #data.bags))
    for _, b in ipairs(data.bags) do
        table.insert(lines, string.format("%dx %s (ID: %d)", b.count, b.name, b.id))
    end
    table.insert(lines, "")

    if data.bank and #data.bank > 0 then
        table.insert(lines, string.format("--- BANK ITEMS (%d unique, updated %s) ---", #data.bank, data.bankUpdatedAt or "unknown"))
        for _, b in ipairs(data.bank) do
            table.insert(lines, string.format("%dx %s (ID: %d)", b.count, b.name, b.id))
        end
        table.insert(lines, "")
    end

    if data.talents and data.talents.list then
        table.insert(lines, string.format("--- TALENTS (%d spent, %d unspent) ---", data.talents.spent or 0, data.talents.unspent or 0))
        for _, t in ipairs(data.talents.list) do
            local prefix = t.tab and ("[" .. t.tab .. "] ") or ""
            table.insert(lines, string.format("%s%s (%d/%d)", prefix, t.name, t.rank, t.maxRank))
        end
    end

    return table.concat(lines, "\n")
end

-- Copyable backup popup window
local exportFrame

local function ShowExportWindow(text)
    if not exportFrame then
        local template = BackdropTemplateMixin and "BackdropTemplate" or nil
        exportFrame = CreateFrame("Frame", "CoPilotExportFrame", UIParent, template)
        exportFrame:SetSize(560, 440)
        exportFrame:SetPoint("CENTER")
        exportFrame:SetFrameStrata("DIALOG")
        exportFrame:SetMovable(true)
        exportFrame:EnableMouse(true)
        exportFrame:RegisterForDrag("LeftButton")
        exportFrame:SetScript("OnDragStart", function(self) self:StartMoving() end)
        exportFrame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

        if exportFrame.SetBackdrop then
            exportFrame:SetBackdrop({
                bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                tile = true,
                tileSize = 32,
                edgeSize = 32,
                insets = { left = 8, right = 8, top = 8, bottom = 8 },
            })
        end

        local title = exportFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        title:SetPoint("TOPLEFT", 16, -14)
        title:SetText("CoPilotExport (Ctrl+C to Copy)")

        local closeBtn = CreateFrame("Button", nil, exportFrame, "UIPanelCloseButton")
        closeBtn:SetPoint("TOPRIGHT", -4, -4)

        local scrollFrame = CreateFrame("ScrollFrame", "CoPilotExportScrollFrame", exportFrame, "UIPanelScrollFrameTemplate")
        scrollFrame:SetPoint("TOPLEFT", 16, -42)
        scrollFrame:SetPoint("BOTTOMRIGHT", -34, 16)

        local editBox = CreateFrame("EditBox", "CoPilotExportEditBox", scrollFrame)
        editBox:SetMultiLine(true)
        editBox:SetFontObject(ChatFontNormal)
        editBox:SetWidth(490)
        editBox:SetAutoFocus(false)
        editBox:SetScript("OnEscapePressed", function() exportFrame:Hide() end)

        scrollFrame:SetScrollChild(editBox)
        exportFrame.editBox = editBox

        if UISpecialFrames then
            table.insert(UISpecialFrames, "CoPilotExportFrame")
        end
    end

    exportFrame.editBox:SetText(text)
    exportFrame.editBox:HighlightText()
    exportFrame.editBox:SetFocus()
    exportFrame:Show()
end

-- Event frame (debounced live capture so data is always fresh before logout/reload)
local capturePending = false
local function ScheduleCapture(delay)
    if capturePending then return end
    if C_Timer and C_Timer.After then
        capturePending = true
        C_Timer.After(delay or 1.5, function()
            capturePending = false
            CaptureData(false)
        end)
    else
        CaptureData(false)
    end
end

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventFrame:RegisterEvent("PLAYER_LOGOUT")
eventFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
eventFrame:RegisterEvent("QUEST_LOG_UPDATE")
eventFrame:RegisterEvent("PLAYER_LEVEL_UP")
eventFrame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
pcall(eventFrame.RegisterEvent, eventFrame, "TRAIT_CONFIG_UPDATED")
pcall(eventFrame.RegisterEvent, eventFrame, "PLAYER_TALENT_UPDATE")
pcall(eventFrame.RegisterEvent, eventFrame, "SKILL_LINES_CHANGED")
pcall(eventFrame.RegisterEvent, eventFrame, "ACTIONBAR_SLOT_CHANGED")
pcall(eventFrame.RegisterEvent, eventFrame, "SPELLS_CHANGED")
pcall(eventFrame.RegisterEvent, eventFrame, "BANKFRAME_OPENED")
pcall(eventFrame.RegisterEvent, eventFrame, "BANKFRAME_CLOSED")
pcall(eventFrame.RegisterEvent, eventFrame, "PLAYERBANKSLOTS_CHANGED")
pcall(eventFrame.RegisterEvent, eventFrame, "QUEST_DETAIL")
pcall(eventFrame.RegisterEvent, eventFrame, "QUEST_COMPLETE")
eventFrame:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        -- Prime spell descriptions and expand collapsed skill headers on login
        ExpandSkillHeadersIfNeeded()
        CaptureTalents()
        if C_Timer and C_Timer.After then
            C_Timer.After(2.5, function()
                local data = CaptureData(false)
                Print(string.format(
                    "Synced %s (Lvl %d, %d quests, %d bag items, %d profs). Use /export anytime.",
                    data.name, data.level, #data.quests, #data.bags, #(data.professions or {})
                ))
            end)
        else
            CaptureData(false)
        end
    elseif event == "PLAYER_LOGOUT" then
        CaptureData(false)
    elseif event == "BANKFRAME_OPENED" then
        isBankOpen = true
        ScheduleCapture(0.3)
    elseif event == "BANKFRAME_CLOSED" then
        isBankOpen = false
    elseif event == "PLAYERBANKSLOTS_CHANGED" then
        if isBankOpen then
            ScheduleCapture(0.5)
        end
    elseif event == "QUEST_DETAIL" or event == "QUEST_COMPLETE" then
        pcall(CaptureQuestRewards, event)
        if C_Timer and C_Timer.After then
            C_Timer.After(0.25, function()
                pcall(CaptureQuestRewards, event)
            end)
        end
    else
        ScheduleCapture(1.5)
    end
end)

-- Slash commands
SLASH_COPILOTEXPORT1 = "/export"
SLASH_COPILOTEXPORT2 = "/cpexport"
SlashCmdList["COPILOTEXPORT"] = function()
    ExpandSkillHeadersIfNeeded()
    local data = CaptureData(true)
    ShowExportWindow(BuildTextSummary(data))
    Print(string.format(
        "Updated CoPilotExportDB for %s (%d quests, %d unique bag items, %d profs). Type /reload to write to disk.",
        data.name, #data.quests, #data.bags, #(data.professions or {})
    ))
end
