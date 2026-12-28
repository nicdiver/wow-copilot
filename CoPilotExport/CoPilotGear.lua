-- CoPilotGear: Universal multi-character gear loadout manager & AH/tooltip scorer
-- for WoW Forever (Interface: 16001, Lua 5.1). Supports all 9 classic classes.
-- Commands:
--   /gear <role>        - Equip a saved loadout (e.g. /gear tank, /gear resto, /gear dps)
--   /gear toggle        - Cycle through saved loadouts for the current character
--   /gear save <name>   - Save currently equipped gear as loadout <name>
--   /gear apply         - Apply recommendedSets from CoPilotAdvice for this character
--   /gear list          - List saved loadouts and their key slots
--   /gear macros        - Create/update account-wide CP_<Role> macros for this class
--   /gear reset         - Reset this character's saved loadouts (re-applies advice if present)

local _, ns = ...
ns = ns or {}
ns.Gear = ns.Gear or {}
ns.Scoring = ns.Scoring or {}

local PREFIX = "|cff33ff99[CoPilotGear]|r "

local EQUIP_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }

local SLOT_NAMES = {
    [1] = "Head", [2] = "Neck", [3] = "Shoulder", [5] = "Chest",
    [6] = "Waist", [7] = "Legs", [8] = "Feet", [9] = "Wrist",
    [10] = "Hands", [11] = "Finger1", [12] = "Finger2",
    [13] = "Trinket1", [14] = "Trinket2", [15] = "Back",
    [16] = "MainHand", [17] = "OffHand", [18] = "Relic",
}

local CLASS_ROLES = {
    DRUID   = { "resto", "tank", "feral" },
    WARRIOR = { "tank", "dps" },
    PALADIN = { "holy", "tank", "ret" },
    SHAMAN  = { "resto", "enh", "ele" },
    PRIEST  = { "heal", "shadow" },
    HUNTER  = { "dps" },
    ROGUE   = { "dps" },
    MAGE    = { "caster" },
    WARLOCK = { "caster" },
}

local ROLE_LABELS = {
    resto  = "Resto",
    tank   = "Tank",
    feral  = "Feral",
    dps    = "DPS",
    holy   = "Holy",
    ret    = "Ret",
    enh    = "Enh",
    ele    = "Ele",
    heal   = "Heal",
    shadow = "Shadow",
    caster = "Caster",
}

local ROLE_MACROS = {
    DRUID = {
        { role = "resto",  name = "CP_Resto",  icon = "Spell_Nature_HealingTouch" },
        { role = "tank",   name = "CP_Tank",   icon = "Ability_Racial_BearForm" },
        { role = "feral",  name = "CP_Feral",  icon = "Ability_Druid_CatForm" },
    },
    WARRIOR = {
        { role = "tank",   name = "CP_Tank",   icon = "Ability_Warrior_DefensiveStance" },
        { role = "dps",    name = "CP_DPS",    icon = "Ability_Warrior_OffensiveStance" },
    },
    PALADIN = {
        { role = "holy",   name = "CP_Holy",   icon = "Spell_Holy_HolyBolt" },
        { role = "tank",   name = "CP_Tank",   icon = "Spell_Holy_DevotionAura" },
        { role = "ret",    name = "CP_Ret",    icon = "Spell_Holy_AuraOfLight" },
    },
    SHAMAN = {
        { role = "resto",  name = "CP_Resto",  icon = "Spell_Nature_MagicImmunity" },
        { role = "enh",    name = "CP_Enh",    icon = "Spell_Nature_LightningShield" },
        { role = "ele",    name = "CP_Ele",    icon = "Spell_Nature_Lightning" },
    },
    PRIEST = {
        { role = "heal",   name = "CP_Heal",   icon = "Spell_Holy_Heal" },
        { role = "shadow", name = "CP_Shadow", icon = "Spell_Shadow_Shadowform" },
    },
    HUNTER = {
        { role = "dps",    name = "CP_Hunter", icon = "Ability_Hunter_RunningShot" },
    },
    ROGUE = {
        { role = "dps",    name = "CP_Rogue",  icon = "Ability_Stealth" },
    },
    MAGE = {
        { role = "caster", name = "CP_Caster", icon = "Spell_Frost_FrostBolt02" },
    },
    WARLOCK = {
        { role = "caster", name = "CP_Caster", icon = "Spell_Shadow_ShadowBolt" },
    },
}

local function Print(msg)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg))
    end
end

local function CopyTable(src)
    local dst = {}
    for k, v in pairs(src) do
        dst[k] = v
    end
    return dst
end

local function GetPlayerClassFile()
    local _, classFile = UnitClass("player")
    return classFile or "WARRIOR"
end

local function GetClassRoles(classFile)
    return CLASS_ROLES[classFile or GetPlayerClassFile()] or { "dps" }
end

local function GetRoleLabel(role, classFile)
    local cf = classFile or GetPlayerClassFile()
    if role == "dps" and cf == "HUNTER" then return "Hunter" end
    if role == "dps" and cf == "ROGUE" then return "Rogue" end
    return ROLE_LABELS[role] or (tostring(role):sub(1, 1):upper() .. tostring(role):sub(2))
end

-- Shared multi-character advice resolver (supports v2 `characters[name]` and v1 legacy)
local function GetCharAdvice()
    if type(CoPilotAdvice) ~= "table" then return nil end
    local playerName = UnitName("player") or ""
    if type(CoPilotAdvice.characters) == "table" then
        return CoPilotAdvice.characters[playerName]
    end
    if not CoPilotAdvice.player or CoPilotAdvice.player == "" or CoPilotAdvice.player == playerName then
        return CoPilotAdvice
    end
    return nil
end

ns.GetCharAdvice = GetCharAdvice

local function GetCharSets(resetDefaults)
    CoPilotExportDB = CoPilotExportDB or {}
    CoPilotExportDB._gearSets = CoPilotExportDB._gearSets or {}
    local playerName = UnitName("player") or "Unknown"
    if resetDefaults or not CoPilotExportDB._gearSets[playerName] then
        CoPilotExportDB._gearSets[playerName] = {}
        if resetDefaults and CoPilotExportDB._appliedSetsVersion then
            CoPilotExportDB._appliedSetsVersion[playerName] = nil
        end
    end
    return CoPilotExportDB._gearSets[playerName]
end

local function GetBagNumSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then
        return C_Container.GetContainerNumSlots(bag) or 0
    end
    if GetContainerNumSlots then
        return GetContainerNumSlots(bag) or 0
    end
    return 0
end

local function GetBagItemID(bag, slot)
    if C_Container and C_Container.GetContainerItemID then
        return C_Container.GetContainerItemID(bag, slot)
    end
    if GetContainerItemID then
        return GetContainerItemID(bag, slot)
    end
    return nil
end

local function PickupBagItem(bag, slot)
    if C_Container and C_Container.PickupContainerItem then
        C_Container.PickupContainerItem(bag, slot)
    elseif PickupContainerItem then
        PickupContainerItem(bag, slot)
    end
end

local function FindItemInBags(itemID)
    for bag = 0, 4 do
        local numSlots = GetBagNumSlots(bag)
        for slot = 1, numSlots do
            if GetBagItemID(bag, slot) == itemID then
                return bag, slot
            end
        end
    end
    return nil, nil
end

local function GetItemNameSafe(itemID)
    if C_Item and C_Item.GetItemNameByID then
        local n = C_Item.GetItemNameByID(itemID)
        if n then return n end
    end
    if GetItemInfo then
        local n = GetItemInfo(itemID)
        if n then return n end
    end
    return "Item #" .. tostring(itemID)
end

local function EquipSet(setName)
    if InCombatLockdown and InCombatLockdown() then
        Print("Cannot swap gear in combat.")
        return
    end
    local sets = GetCharSets(false)
    local key = setName:lower()
    local set = sets[key]
    if not set then
        Print("Unknown loadout '" .. tostring(setName) .. "'. Use /gear list or /gear save " .. key)
        return
    end

    local swapped, missing = 0, {}
    for _, invSlot in ipairs(EQUIP_SLOTS) do
        local targetID = set[invSlot]
        if targetID then
            local currentID = GetInventoryItemID("player", invSlot)
            if currentID ~= targetID then
                local bag, slot = FindItemInBags(targetID)
                if bag and slot then
                    ClearCursor()
                    PickupBagItem(bag, slot)
                    EquipCursorItem(invSlot)
                    ClearCursor()
                    swapped = swapped + 1
                else
                    table.insert(missing, GetItemNameSafe(targetID) .. " (" .. (SLOT_NAMES[invSlot] or tostring(invSlot)) .. ")")
                end
            end
        end
    end

    CoPilotExportDB._activeGearSet = CoPilotExportDB._activeGearSet or {}
    CoPilotExportDB._activeGearSet[UnitName("player") or "Unknown"] = key

    if #missing > 0 then
        Print(string.format("Equipped '%s' (%d swapped). Missing from bags: %s", key, swapped, table.concat(missing, ", ")))
    elseif swapped == 0 then
        Print("Already wearing '" .. key .. "'.")
    else
        Print(string.format("Equipped '%s' (%d items swapped).", key, swapped))
    end
end

local function SaveCurrentSet(setName)
    local key = setName:lower()
    local sets = GetCharSets(false)
    local newSet = {}
    local count = 0
    for _, invSlot in ipairs(EQUIP_SLOTS) do
        local id = GetInventoryItemID("player", invSlot)
        if id then
            newSet[invSlot] = id
            count = count + 1
        end
    end
    sets[key] = newSet
    CoPilotExportDB._activeGearSet = CoPilotExportDB._activeGearSet or {}
    CoPilotExportDB._activeGearSet[UnitName("player") or "Unknown"] = key
    if ns.Scoring and ns.Scoring.InvalidateBaselines then
        ns.Scoring.InvalidateBaselines()
    end
    Print(string.format("Saved %d equipped items to loadout '%s'.", count, key))
end

local function EquipItemByID(itemID, saveToRole)
    if InCombatLockdown and InCombatLockdown() then
        Print("Cannot swap gear in combat.")
        return false
    end
    itemID = tonumber(itemID)
    if not itemID then return false end

    local validRole = (type(saveToRole) == "string" and saveToRole ~= "" and saveToRole:lower() ~= "all")
        and saveToRole:lower() or nil

    -- Check if already equipped
    local alreadySlot = nil
    for _, invSlot in ipairs(EQUIP_SLOTS) do
        if GetInventoryItemID("player", invSlot) == itemID then
            alreadySlot = invSlot
            break
        end
    end

    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local okI, _, _, _, _, _, _, _, _, equipLoc = pcall(getInfo, itemID)
    if not okI then equipLoc = nil end

    local targetSlot = alreadySlot
    if not targetSlot then
        local bag, slot = FindItemInBags(itemID)
        if not (bag and slot) then
            Print(GetItemNameSafe(itemID) .. " not found in bags.")
            return false
        end

        local slotMap = ns.Scoring and ns.Scoring.EQUIP_LOC_TO_SLOTS
        local slots = slotMap and equipLoc and slotMap[equipLoc] or nil
        if not slots or #slots == 0 then
            Print("Could not determine slot for " .. GetItemNameSafe(itemID) .. ".")
            return false
        end

        if #slots == 2 and ns.Scoring and ns.Scoring.ScoreItem and ns.Scoring.ParseStatsFromTooltipLines then
            local evalRole = validRole or GetClassRoles()[1]
            local b1 = GetInventoryItemID("player", slots[1])
            local b2 = GetInventoryItemID("player", slots[2])
            local s1, s2 = 0, 0
            if b1 then
                local ok1, _, l1, _, _, _, _, st1 = pcall(getInfo, b1)
                local stTbl1 = ns.Scoring.ParseStatsFromTooltipLines(nil, (ok1 and l1) or b1)
                s1 = ns.Scoring.ScoreItem(stTbl1, st1, evalRole)
            end
            if b2 then
                local ok2, _, l2, _, _, _, _, st2 = pcall(getInfo, b2)
                local stTbl2 = ns.Scoring.ParseStatsFromTooltipLines(nil, (ok2 and l2) or b2)
                s2 = ns.Scoring.ScoreItem(stTbl2, st2, evalRole)
            end
            targetSlot = (s2 < s1) and slots[2] or slots[1]
        else
            targetSlot = slots[1]
        end

        ClearCursor()
        PickupBagItem(bag, slot)
        EquipCursorItem(targetSlot)
        ClearCursor()
    end

    if validRole and targetSlot then
        local sets = GetCharSets(false)
        sets[validRole] = sets[validRole] or {}
        sets[validRole][targetSlot] = itemID
        if equipLoc == "INVTYPE_2HWEAPON" then
            sets[validRole][17] = nil
        end
        if ns.Scoring and ns.Scoring.InvalidateBaselines then
            ns.Scoring.InvalidateBaselines()
        end
        if alreadySlot then
            Print(string.format("Saved equipped %s into '%s' (%s).", GetItemNameSafe(itemID), validRole, SLOT_NAMES[targetSlot] or tostring(targetSlot)))
        else
            Print(string.format("Equipped %s and saved to '%s' (%s).", GetItemNameSafe(itemID), validRole, SLOT_NAMES[targetSlot] or tostring(targetSlot)))
        end
    else
        Print(string.format("Equipped %s (%s).", GetItemNameSafe(itemID), SLOT_NAMES[targetSlot] or tostring(targetSlot)))
    end
    return true
end

local function GetLoadoutDrift()
    local playerName = UnitName("player") or "Unknown"
    local activeSet = CoPilotExportDB and CoPilotExportDB._activeGearSet and CoPilotExportDB._activeGearSet[playerName]
    if not activeSet then return nil, {} end
    local sets = GetCharSets(false)
    local saved = sets and sets[activeSet]
    if not saved then return nil, {} end

    local diffs = {}
    for _, invSlot in ipairs(EQUIP_SLOTS) do
        local curID = GetInventoryItemID("player", invSlot)
        local savedID = saved[invSlot]
        if curID ~= savedID then
            table.insert(diffs, {
                slot = invSlot,
                slotName = SLOT_NAMES[invSlot] or tostring(invSlot),
                equippedID = curID,
                savedID = savedID,
            })
        end
    end
    return activeSet, diffs
end

local function ApplyRecommendedSets(force)
    local adv = GetCharAdvice()
    if type(adv) ~= "table" or type(adv.recommendedSets) ~= "table" then
        if force then
            Print("No recommendedSets found in CoPilotAdvice.lua for " .. (UnitName("player") or "this character") .. ".")
        end
        return false
    end

    local playerName = UnitName("player") or "Unknown"
    local ver = tostring(adv.setsVersion or adv.updatedAt or "v1")
    CoPilotExportDB = CoPilotExportDB or {}
    CoPilotExportDB._appliedSetsVersion = CoPilotExportDB._appliedSetsVersion or {}

    if not force and CoPilotExportDB._appliedSetsVersion[playerName] == ver then
        return false
    end

    local sets = GetCharSets(false)
    local applied = {}
    for setName, src in pairs(adv.recommendedSets) do
        if type(src) == "table" then
            local key = tostring(setName):lower()
            sets[key] = CopyTable(src)
            table.insert(applied, key)
        end
    end
    if #applied == 0 then
        return false
    end
    table.sort(applied)

    CoPilotExportDB._appliedSetsVersion[playerName] = ver
    if ns.Scoring and ns.Scoring.InvalidateBaselines then
        ns.Scoring.InvalidateBaselines()
    end
    Print(string.format("Applied Co-Pilot optimized loadouts (%s) [%s]. Type /gear list to inspect.", table.concat(applied, ", "), ver))
    return true
end

ns.Gear.FindItemInBags = FindItemInBags
ns.Gear.GetCharSets = GetCharSets
ns.Gear.SaveCurrentSet = SaveCurrentSet
ns.Gear.EquipSet = EquipSet
ns.Gear.EquipItemByID = EquipItemByID
ns.Gear.GetLoadoutDrift = GetLoadoutDrift
ns.Gear.ApplyRecommendedSets = ApplyRecommendedSets
ns.Gear.GetItemNameSafe = GetItemNameSafe
ns.Gear.SLOT_NAMES = SLOT_NAMES

local function UpsertAccountMacro(name, icon, body)
    local idx = GetMacroIndexByName and GetMacroIndexByName(name) or 0
    if idx and idx > 0 then
        EditMacro(idx, name, icon, body)
        return true
    end
    local okN, numAcc = pcall(GetNumMacros)
    local maxAcc = MAX_ACCOUNT_MACROS or 120
    if okN and numAcc and numAcc >= maxAcc then
        Print("Account macro slots full (" .. tostring(numAcc) .. "/" .. tostring(maxAcc) .. ").")
        return false
    end
    CreateMacro(name, icon, body, false)
    return true
end

local function CreateGearMacros()
    if InCombatLockdown and InCombatLockdown() then
        Print("Cannot create macros in combat.")
        return
    end
    local cf = GetPlayerClassFile()
    local defs = ROLE_MACROS[cf] or { { role = "dps", name = "CP_DPS", icon = "INV_Misc_QuestionMark" } }
    local created = {}
    for _, m in ipairs(defs) do
        if UpsertAccountMacro(m.name, m.icon, "/gear " .. m.role) then
            table.insert(created, m.name .. " (/gear " .. m.role .. ")")
        end
    end
    Print("Created/updated macros: " .. table.concat(created, ", ") .. ". Open /macro to drag them to your bars.")
end

local function ListSets()
    local sets = GetCharSets(false)
    local names = {}
    for k in pairs(sets) do table.insert(names, k) end
    table.sort(names)
    if #names == 0 then
        local roles = GetClassRoles()
        Print("No saved loadouts yet. Use /gear save " .. roles[1] .. " (roles: " .. table.concat(roles, ", ") .. ").")
        return
    end
    Print("Saved loadouts: " .. table.concat(names, ", "))
    for _, name in ipairs(names) do
        local s = sets[name]
        local mh = s[16] and GetItemNameSafe(s[16]) or "(none)"
        local oh = s[17] and (" + " .. GetItemNameSafe(s[17])) or ""
        local r1 = s[11] and GetItemNameSafe(s[11]) or "(none)"
        local r2 = s[12] and GetItemNameSafe(s[12]) or "(none)"
        local t1 = s[13] and GetItemNameSafe(s[13]) or "(none)"
        Print(string.format("  %s: %s%s | Rings: %s, %s | Trinket1: %s", name, mh, oh, r1, r2, t1))
    end
end

local function HandleGearCmd(msg)
    local arg1, arg2 = (msg or ""):match("^%s*(%S*)%s*(%S*)")
    arg1 = arg1 and arg1:lower() or ""
    arg2 = arg2 and arg2:lower() or ""

    if arg1 == "" or arg1 == "help" then
        local roles = table.concat(GetClassRoles(), "|")
        Print("Usage: /gear <" .. roles .. "> | /gear toggle | /gear save <name> | /gear apply | /gear list | /gear macros | /gear reset")
    elseif arg1 == "apply" then
        ApplyRecommendedSets(true)
    elseif arg1 == "save" and arg2 ~= "" then
        SaveCurrentSet(arg2)
    elseif arg1 == "list" then
        ListSets()
    elseif arg1 == "macros" then
        CreateGearMacros()
    elseif arg1 == "reset" then
        GetCharSets(true)
        local applied = ApplyRecommendedSets(true)
        if not applied then
            Print("Cleared saved loadouts for " .. (UnitName("player") or "this character") .. ".")
        end
    elseif arg1 == "toggle" then
        local sets = GetCharSets(false)
        local names = {}
        for k in pairs(sets) do table.insert(names, k) end
        table.sort(names)
        if #names == 0 then
            Print("No saved loadouts to toggle. Use /gear save <name> first.")
            return
        end
        local active = CoPilotExportDB and CoPilotExportDB._activeGearSet and CoPilotExportDB._activeGearSet[UnitName("player") or "Unknown"]
        local nextIdx = 1
        for i, n in ipairs(names) do
            if n == active then
                nextIdx = (i % #names) + 1
                break
            end
        end
        EquipSet(names[nextIdx])
    else
        EquipSet(arg1)
    end
end

SLASH_COPILOTGEAR1 = "/gear"
SlashCmdList["COPILOTGEAR"] = HandleGearCmd

-- ============================================================================
-- CoPilotAH & Universal Scoring: All 9 classic classes, WoW Forever (16001)
-- Commands: /ahscan [role] | /ahscan page | /ahscan report [role] | /ahscan stop
-- ============================================================================
do
    local AH_PREFIX = "|cff33ff99[CoPilotAH]|r "

    local function AHPrint(msg)
        if DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage(AH_PREFIX .. tostring(msg))
        end
    end

    local function FormatMoney(copper)
        copper = tonumber(copper) or 0
        if copper <= 0 then return "N/A" end
        local g = math.floor(copper / 10000)
        local s = math.floor((copper % 10000) / 100)
        local c = copper % 100
        if g > 0 then
            return string.format("%dg %ds", g, s)
        elseif s > 0 then
            return string.format("%ds %dc", s, c)
        else
            return string.format("%dc", c)
        end
    end

    local function CleanStatKey(k)
        local s = tostring(k)
        if s == "RESISTANCE0_NAME" then return "ARMOR" end
        s = string.gsub(s, "^ITEM_MOD_", "")
        s = string.gsub(s, "_SHORT$", "")
        return s
    end

    local function GetStatsTable(linkOrID)
        if not linkOrID then return {} end
        local ok, raw = pcall(function()
            if C_Item and C_Item.GetItemStats then return C_Item.GetItemStats(linkOrID) end
            if GetItemStats then return GetItemStats(linkOrID) end
            return nil
        end)
        local out = {}
        if ok and type(raw) == "table" then
            for k, v in pairs(raw) do
                if type(v) == "number" and v ~= 0 then
                    out[CleanStatKey(k)] = math.floor(v * 100 + 0.5) / 100
                end
            end
        end
        return out
    end

    local function ParseStatsFromTooltipLines(lines, fallbackLink)
        local stats = {}
        if type(lines) == "table" then
            for _, txt in ipairs(lines) do
                if type(txt) == "string" then
                    local v
                    v = string.match(txt, "^(%d+) Armor$")
                    if v then stats.ARMOR = (stats.ARMOR or 0) + tonumber(v) end
                    v = string.match(txt, "^%+(%d+) Armor$")
                    if v then stats.ARMOR = (stats.ARMOR or 0) + tonumber(v) end
                    v = string.match(txt, "^%+(%d+) Intellect$")
                    if v then stats.INTELLECT = (stats.INTELLECT or 0) + tonumber(v) end
                    v = string.match(txt, "^%+(%d+) Spirit$")
                    if v then stats.SPIRIT = (stats.SPIRIT or 0) + tonumber(v) end
                    v = string.match(txt, "^%+(%d+) Stamina$")
                    if v then stats.STAMINA = (stats.STAMINA or 0) + tonumber(v) end
                    v = string.match(txt, "^%+(%d+) Agility$")
                    if v then stats.AGILITY = (stats.AGILITY or 0) + tonumber(v) end
                    v = string.match(txt, "^%+(%d+) Strength$")
                    if v then stats.STRENGTH = (stats.STRENGTH or 0) + tonumber(v) end

                    local sp = string.match(txt, "damage and healing done by magical spells and effects by up to (%d+)")
                    if sp then stats.SPELL_POWER = (stats.SPELL_POWER or 0) + tonumber(sp) end

                    local h, d = string.match(txt, "healing done by up to (%d+) and damage done by up to (%d+)")
                    if h then
                        stats.SPELL_HEALING_DONE = (stats.SPELL_HEALING_DONE or 0) + tonumber(h)
                        stats.SPELL_DAMAGE_DONE = (stats.SPELL_DAMAGE_DONE or 0) + tonumber(d or 0)
                    else
                        local hOnly = string.match(txt, "healing done by spells and effects by up to (%d+)")
                        if hOnly then stats.SPELL_HEALING_DONE = (stats.SPELL_HEALING_DONE or 0) + tonumber(hOnly) end
                    end

                    local mp5 = string.match(txt, "Restores (%d+) [Mm]ana per 5 sec")
                    if mp5 then stats.MANA_REGENERATION = (stats.MANA_REGENERATION or 0) + tonumber(mp5) end
                    local hp5 = string.match(txt, "Restores (%d+) [Hh]ealth per 5 sec")
                    if hp5 then stats.HEALTH_REGEN = (stats.HEALTH_REGEN or 0) + tonumber(hp5) end
                    local rap = string.match(txt, "%+(%d+) Ranged Attack Power")
                    if rap then
                        stats.RANGED_ATTACK_POWER = (stats.RANGED_ATTACK_POWER or 0) + tonumber(rap)
                    else
                        local ap = string.match(txt, "%+(%d+) Attack Power")
                        if ap then stats.ATTACK_POWER = (stats.ATTACK_POWER or 0) + tonumber(ap) end
                    end
                    local def = string.match(txt, "Increased Defense %+(%d+)")
                    if def then stats.DEFENSE_SKILL_RATING = (stats.DEFENSE_SKILL_RATING or 0) + tonumber(def) end
                    local hit = string.match(txt, "chance to hit by ([%d%.]+)%%")
                    if hit then stats.HIT_RATING = (stats.HIT_RATING or 0) + tonumber(hit) * 10 end
                    local scrit = string.match(txt, "critical strike with spells by ([%d%.]+)%%")
                    if scrit then
                        stats.SPELL_CRIT_RATING = (stats.SPELL_CRIT_RATING or 0) + tonumber(scrit) * 10
                    else
                        local crit = string.match(txt, "chance to get a critical strike by ([%d%.]+)%%")
                        if crit then stats.CRIT_RATING = (stats.CRIT_RATING or 0) + tonumber(crit) * 10 end
                    end
                    local dps = string.match(txt, "%(([%d%.]+) damage per second%)")
                    if dps then stats.DAMAGE_PER_SECOND = tonumber(dps) end
                end
            end
        end

        if not next(stats) and fallbackLink then
            stats = GetStatsTable(fallbackLink)
        end
        return stats
    end

    local function GetItemKeyTooltipAndStats(itemKey, fallbackLink)
        local lines = {}

        if C_TooltipInfo and C_TooltipInfo.GetItemKey and itemKey and itemKey.itemID then
            local ok, data = pcall(C_TooltipInfo.GetItemKey, itemKey.itemID, itemKey.itemLevel or 0, itemKey.itemSuffix or 0)
            if ok and type(data) == "table" and type(data.lines) == "table" then
                for i, line in ipairs(data.lines) do
                    if i > 1 then
                        local left = type(line.leftText) == "string" and line.leftText or ""
                        if left ~= "" and not string.match(left, "^Durability ") and not string.match(left, "^Sell Price:")
                            and left ~= "Binds when equipped" and left ~= "Soulbound" then
                            table.insert(lines, left)
                        end
                    end
                end
            end
        end

        local stats = ParseStatsFromTooltipLines(lines, fallbackLink)
        return stats, lines
    end

    local CLASS_ARMOR = {
        DRUID   = { Cloth = true, Leather = true, Miscellaneous = true, Idols = true },
        ROGUE   = { Leather = true, Miscellaneous = true },
        HUNTER  = { Leather = true, Mail = true, Miscellaneous = true },
        SHAMAN  = { Cloth = true, Leather = true, Mail = true, Shields = true, Miscellaneous = true, Totems = true },
        WARRIOR = { Cloth = true, Leather = true, Mail = true, Plate = true, Shields = true, Miscellaneous = true },
        PALADIN = { Cloth = true, Leather = true, Mail = true, Plate = true, Shields = true, Miscellaneous = true, Librams = true },
        PRIEST  = { Cloth = true, Miscellaneous = true },
        MAGE    = { Cloth = true, Miscellaneous = true },
        WARLOCK = { Cloth = true, Miscellaneous = true },
    }

    local CLASS_WEAPONS = {
        DRUID   = { ["Staves"] = true, ["Daggers"] = true, ["One-Handed Maces"] = true, ["Two-Handed Maces"] = true, ["Fist Weapons"] = true, ["Polearms"] = true },
        WARRIOR = { ["One-Handed Axes"] = true, ["Two-Handed Axes"] = true, ["One-Handed Maces"] = true, ["Two-Handed Maces"] = true, ["One-Handed Swords"] = true, ["Two-Handed Swords"] = true, ["Polearms"] = true, ["Staves"] = true, ["Daggers"] = true, ["Fist Weapons"] = true, ["Bows"] = true, ["Crossbows"] = true, ["Guns"] = true, ["Thrown"] = true },
        PALADIN = { ["One-Handed Axes"] = true, ["Two-Handed Axes"] = true, ["One-Handed Maces"] = true, ["Two-Handed Maces"] = true, ["One-Handed Swords"] = true, ["Two-Handed Swords"] = true, ["Polearms"] = true },
        SHAMAN  = { ["One-Handed Axes"] = true, ["Two-Handed Axes"] = true, ["One-Handed Maces"] = true, ["Two-Handed Maces"] = true, ["Staves"] = true, ["Daggers"] = true, ["Fist Weapons"] = true },
        HUNTER  = { ["One-Handed Axes"] = true, ["Two-Handed Axes"] = true, ["One-Handed Swords"] = true, ["Two-Handed Swords"] = true, ["Polearms"] = true, ["Staves"] = true, ["Daggers"] = true, ["Fist Weapons"] = true, ["Bows"] = true, ["Crossbows"] = true, ["Guns"] = true },
        ROGUE   = { ["Daggers"] = true, ["Fist Weapons"] = true, ["One-Handed Swords"] = true, ["One-Handed Maces"] = true, ["Bows"] = true, ["Crossbows"] = true, ["Guns"] = true, ["Thrown"] = true },
        PRIEST  = { ["Daggers"] = true, ["One-Handed Maces"] = true, ["Staves"] = true, ["Wands"] = true },
        MAGE    = { ["Daggers"] = true, ["One-Handed Swords"] = true, ["Staves"] = true, ["Wands"] = true },
        WARLOCK = { ["Daggers"] = true, ["One-Handed Swords"] = true, ["Staves"] = true, ["Wands"] = true },
    }

    local HOLDABLE_CLASSES = {
        DRUID = true, PRIEST = true, MAGE = true, WARLOCK = true, SHAMAN = true, PALADIN = true,
    }
    local SHIELD_CLASSES = { WARRIOR = true, PALADIN = true, SHAMAN = true }
    local RELIC_BY_CLASS = { DRUID = "Idols", PALADIN = "Librams", SHAMAN = "Totems" }

    local EQUIP_LOC_TO_SLOTS = {
        INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 },
        INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 },
        INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 },
        INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
        INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
        INVTYPE_2HWEAPON = { 16 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_SHIELD = { 17 },
        INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 },
        INVTYPE_RELIC = { 18 },
    }
    local SLOT_LABELS = {
        [1] = "Head", [2] = "Neck", [3] = "Shoulder", [5] = "Chest",
        [6] = "Waist", [7] = "Legs", [8] = "Feet", [9] = "Wrist",
        [10] = "Hands", [11] = "Finger", [12] = "Finger",
        [13] = "Trinket", [14] = "Trinket", [15] = "Back",
        [16] = "Weapon", [17] = "OffHand", [18] = "Ranged/Relic",
    }

    local function IsClassEquippable(itemType, subType, equipLoc, classFile)
        if not equipLoc or not EQUIP_LOC_TO_SLOTS[equipLoc] then return false end
        local cf = classFile or GetPlayerClassFile()
        local lvl = UnitLevel("player") or 1

        if equipLoc == "INVTYPE_CLOAK" or equipLoc == "INVTYPE_NECK"
            or equipLoc == "INVTYPE_FINGER" or equipLoc == "INVTYPE_TRINKET" then
            return true
        end
        if equipLoc == "INVTYPE_HOLDABLE" then
            return HOLDABLE_CLASSES[cf] == true
        end
        if equipLoc == "INVTYPE_SHIELD" or subType == "Shields" then
            return SHIELD_CLASSES[cf] == true
        end
        if equipLoc == "INVTYPE_RELIC" then
            return RELIC_BY_CLASS[cf] ~= nil and RELIC_BY_CLASS[cf] == subType
        end
        if equipLoc == "INVTYPE_RANGED" or equipLoc == "INVTYPE_RANGEDRIGHT" or equipLoc == "INVTYPE_THROWN" then
            if subType == "Wands" then
                return cf == "PRIEST" or cf == "MAGE" or cf == "WARLOCK"
            end
            if subType == "Bows" or subType == "Crossbows" or subType == "Guns" or subType == "Thrown" then
                if subType == "Thrown" and cf == "HUNTER" then return false end
                return cf == "HUNTER" or cf == "WARRIOR" or cf == "ROGUE"
            end
            return false
        end

        if itemType == "Armor" then
            local allowed = CLASS_ARMOR[cf]
            if not allowed or not allowed[subType] then return false end
            if lvl < 40 then
                if subType == "Plate" then return false end
                if subType == "Mail" and (cf == "HUNTER" or cf == "SHAMAN") then return false end
            end
            return true
        elseif itemType == "Weapon" then
            local allowed = CLASS_WEAPONS[cf]
            return allowed and allowed[subType] == true or false
        end
        return false
    end

    local function ScoreItem(stats, subType, role, classFile)
        if not stats then return 0 end
        local cf   = classFile or GetPlayerClassFile()
        local s    = stats
        local sp   = s.SPELL_POWER or 0
        local heal = s.SPELL_HEALING_DONE or 0
        local sdmg = s.SPELL_DAMAGE_DONE or 0
        local mp5  = s.MANA_REGENERATION or 0
        local int  = s.INTELLECT or 0
        local spi  = s.SPIRIT or 0
        local sta  = s.STAMINA or 0
        local str  = s.STRENGTH or 0
        local agi  = s.AGILITY or 0
        local arm  = s.ARMOR or 0
        local ap   = s.ATTACK_POWER or 0
        local rap  = s.RANGED_ATTACK_POWER or 0
        local hp5  = s.HEALTH_REGEN or 0
        local def  = s.DEFENSE_SKILL_RATING or 0
        local crit = (s.CRIT_RATING or 0) + (s.SPELL_CRIT_RATING or 0)
        local hit  = (s.HIT_RATING or 0) + (s.SPELL_HIT_RATING or 0)
        local score = 0

        if role == "resto" or role == "heal" or role == "holy" then
            score = (sp + heal) * 2.2 + mp5 * 4.5 + spi * 1.4 + int * 1.3 + sdmg * 0.35 + sta * 0.35 + crit * 1.5 + hp5 * 0.2
        elseif role == "tank" then
            if cf == "DRUID" then
                local armorWeight = (subType == "Leather") and 0.10 or 0.06
                score = sta * 2.6 + agi * 1.8 + str * 1.4 + arm * armorWeight + ap * 0.4 + hp5 * 0.5 + def * 2.0
            else
                score = sta * 2.5 + agi * 1.5 + str * 1.5 + arm * 0.08 + def * 2.5 + ap * 0.3 + hp5 * 0.4 + hit * 1.2 + int * ((cf == "PALADIN") and 0.5 or 0)
            end
        elseif role == "feral" then
            score = agi * 2.4 + str * 2.2 + ap * 0.9 + sta * 1.0 + crit * 1.8 + hit * 1.8 + (sp + sdmg) * 0.5 + int * 0.35 + arm * 0.02
        elseif role == "dps" then
            if cf == "HUNTER" then
                score = agi * 2.6 + (ap + rap) * 1.0 + int * 0.8 + sta * 0.7 + crit * 1.8 + hit * 1.8 + mp5 * 1.0
            elseif cf == "ROGUE" then
                score = agi * 2.6 + str * 1.4 + ap * 1.0 + sta * 0.8 + crit * 1.8 + hit * 1.8
            else
                score = str * 2.4 + agi * 1.8 + ap * 1.0 + sta * 1.0 + crit * 1.8 + hit * 1.8
            end
        elseif role == "ret" then
            score = str * 2.3 + agi * 1.4 + ap * 0.9 + int * 0.9 + (sp + sdmg) * 0.6 + sta * 0.9 + crit * 1.6 + hit * 1.6
        elseif role == "enh" then
            score = str * 2.2 + agi * 1.9 + ap * 0.9 + int * 0.9 + (sp + sdmg) * 0.7 + sta * 0.9 + crit * 1.6 + hit * 1.6 + mp5 * 1.2
        elseif role == "caster" or role == "shadow" or role == "ele" then
            score = (sp + sdmg) * 2.4 + int * 1.5 + spi * 0.9 + mp5 * 2.0 + sta * 0.7 + crit * 1.8 + hit * 2.0
        end

        return math.floor(score * 10 + 0.5) / 10
    end

    local function BuildBaselines()
        local cf = GetPlayerClassFile()
        local roles = GetClassRoles(cf)
        local sets = GetCharSets(false)
        local baselines = {}
        local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

        for _, role in ipairs(roles) do
            baselines[role] = {}
            local set = sets and sets[role]
            local mhIs2H = false
            for slot = 1, 18 do
                local itemID = (set and set[slot]) or GetInventoryItemID("player", slot)
                if itemID then
                    local okI, _, itemLink, _, _, _, _, subType, _, equipLoc = pcall(getInfo, itemID)
                    if slot == 16 and okI and equipLoc == "INVTYPE_2HWEAPON" then
                        mhIs2H = true
                    end
                    local link = (okI and itemLink) or GetInventoryItemLink("player", slot) or itemID
                    local stats = GetStatsTable(link)
                    if not next(stats) then
                        stats = GetItemKeyTooltipAndStats({ itemID = itemID, itemLevel = 0, itemSuffix = 0 }, link)
                    end
                    baselines[role][slot] = { id = itemID, score = ScoreItem(stats, subType, role, cf) }
                else
                    baselines[role][slot] = { id = 0, score = 0 }
                end
            end
            baselines[role].mhIs2H = mhIs2H
            baselines[role].weaponCombined = (baselines[role][16].score or 0) + (baselines[role][17].score or 0)
        end
        return baselines
    end

    local function ComputeBaseScore(roleBase, equipLoc, slots)
        if equipLoc == "INVTYPE_2HWEAPON" then
            return roleBase.weaponCombined or 0
        elseif (equipLoc == "INVTYPE_HOLDABLE" or equipLoc == "INVTYPE_SHIELD")
            and roleBase.mhIs2H and ((roleBase[17] and roleBase[17].id) or 0) == 0 then
            -- Avoid false-positive Off-Hand/Shield scores when wearing a 2H weapon
            return roleBase.weaponCombined or 0
        elseif #slots == 2 then
            return math.min(roleBase[slots[1]].score or 0, roleBase[slots[2]].score or 0)
        else
            return roleBase[slots[1]].score or 0
        end
    end

    local function FormatKeyStats(stats)
        local parts = {}
        if (stats.SPELL_HEALING_DONE or 0) > 0 then table.insert(parts, "+" .. stats.SPELL_HEALING_DONE .. " Heal") end
        if (stats.SPELL_POWER or 0) > 0 then table.insert(parts, "+" .. stats.SPELL_POWER .. " SP") end
        if (stats.MANA_REGENERATION or 0) > 0 then table.insert(parts, "+" .. stats.MANA_REGENERATION .. " MP5") end
        if (stats.INTELLECT or 0) > 0 then table.insert(parts, "+" .. stats.INTELLECT .. " Int") end
        if (stats.SPIRIT or 0) > 0 then table.insert(parts, "+" .. stats.SPIRIT .. " Spi") end
        if (stats.STAMINA or 0) > 0 then table.insert(parts, "+" .. stats.STAMINA .. " Sta") end
        if (stats.AGILITY or 0) > 0 then table.insert(parts, "+" .. stats.AGILITY .. " Agi") end
        if (stats.STRENGTH or 0) > 0 then table.insert(parts, "+" .. stats.STRENGTH .. " Str") end
        if (stats.ATTACK_POWER or 0) > 0 then table.insert(parts, "+" .. stats.ATTACK_POWER .. " AP") end
        if (stats.DEFENSE_SKILL_RATING or 0) > 0 then table.insert(parts, "+" .. stats.DEFENSE_SKILL_RATING .. " Def") end
        if (stats.ARMOR or 0) > 0 then table.insert(parts, stats.ARMOR .. " Arm") end
        return table.concat(parts, ", ")
    end

    local scanState = {
        active = false, roleFilter = "all", needMore = false,
        pagesFetched = 0, items = {}, totalSeen = 0, baselines = nil,
    }

    local function ProcessBrowseResults(results)
        if not results then return end
        local cf = GetPlayerClassFile()
        local roles = GetClassRoles(cf)
        local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        local maxReq = (UnitLevel("player") or 34) + 2

        for _, res in ipairs(results) do
            local key = res.itemKey
            if key and key.itemID then
                scanState.totalSeen = scanState.totalSeen + 1
                local keyStr = tostring(key.itemID) .. ":" .. tostring(key.itemLevel or 0) .. ":" .. tostring(key.itemSuffix or 0)
                local price = res.minPrice or 0

                local ok, itemName, itemLink, quality, iLvl, reqLevel, itemType, subType, _, equipLoc = pcall(getInfo, key.itemID)
                local keyInfo = C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.GetItemKeyInfo(key)
                local displayName = (keyInfo and keyInfo.itemName) or itemName
                local q = (keyInfo and keyInfo.quality) or quality or 0

                if ok and displayName and q >= 2 and IsClassEquippable(itemType, subType, equipLoc, cf) and (reqLevel or 0) <= maxReq then
                    local existing = scanState.items[keyStr]
                    if not existing or (price > 0 and (existing.price == 0 or price < existing.price)) then
                        local stats, tooltip = GetItemKeyTooltipAndStats(key, itemLink)
                        local slots = EQUIP_LOC_TO_SLOTS[equipLoc]
                        local primarySlot = slots[1]

                        local scores, deltas = {}, {}
                        local bestDelta, bestRole = -9999, nil

                        for _, role in ipairs(roles) do
                            local sc = ScoreItem(stats, subType, role, cf)
                            scores[role] = sc
                            local baseScore = ComputeBaseScore(scanState.baselines[role], equipLoc, slots)
                            local d = math.floor((sc - baseScore) * 10 + 0.5) / 10
                            deltas[role] = d
                            if d > bestDelta then
                                bestDelta = d
                                bestRole = role
                            end
                        end

                        if bestDelta >= -3 then
                            scanState.items[keyStr] = {
                                id = key.itemID, suffix = key.itemSuffix or 0,
                                name = displayName, link = itemLink or displayName,
                                slot = SLOT_LABELS[primarySlot] or equipLoc, equipLoc = equipLoc,
                                subType = subType or "", quality = q,
                                iLvl = (key.itemLevel and key.itemLevel > 0) and key.itemLevel or (iLvl or 0),
                                reqLevel = reqLevel or 0,
                                buyout = price, price = price, qty = res.totalQuantity or 1,
                                stats = stats, tooltip = tooltip,
                                scores = scores, deltas = deltas,
                                bestRole = bestRole, bestDelta = bestDelta,
                            }
                        end
                    end
                end
            end
        end
    end

    local function IsValidRole(role)
        if not role or role == "" then return false end
        for _, r in ipairs(GetClassRoles()) do
            if r == role then return true end
        end
        return false
    end

    local function PrintReport(roleFilter)
        local playerName = UnitName("player") or "Unknown"
        local db = CoPilotExportDB and CoPilotExportDB._ahScans and CoPilotExportDB._ahScans[playerName]
        if not db and CoPilotExportDB and CoPilotExportDB._ahScan and CoPilotExportDB._ahScan.player == playerName then
            db = CoPilotExportDB._ahScan
        end
        if not db or not db.upgrades or #db.upgrades == 0 then
            AHPrint("No AH upgrades saved for " .. playerName .. ". Open the Auction House and run /ahscan.")
            return
        end

        local roles = IsValidRole(roleFilter) and { roleFilter } or GetClassRoles()

        AHPrint(string.format("AH Upgrade Report for %s (%s | %d scanned, %d candidates saved):",
            playerName, db.scannedAt or "?", db.totalSeen or 0, #db.upgrades))

        for _, role in ipairs(roles) do
            local list = {}
            for _, it in ipairs(db.upgrades) do
                if it.deltas and (it.deltas[role] or 0) > 0.5 then
                    table.insert(list, it)
                end
            end
            table.sort(list, function(a, b) return (a.deltas[role] or 0) > (b.deltas[role] or 0) end)

            local tag = "|cff55ff55[" .. GetRoleLabel(role):upper() .. "]|r"
            if #list == 0 then
                AHPrint("  " .. tag .. " No upgrades found.")
            else
                AHPrint("  " .. tag .. " Top upgrades:")
                for idx = 1, math.min(#list, 6) do
                    local it = list[idx]
                    AHPrint(string.format("    %d. [%s] %s (+%.1f) - %s (%s)",
                        idx, it.slot, it.name, it.deltas[role], FormatMoney(it.buyout), FormatKeyStats(it.stats)))
                end
            end
        end
        AHPrint("Tip: /reload and tell Co-Pilot 'review AH' for exact stat-delta buy/skip advice!")
    end

    local function FinishScan()
        scanState.active = false
        scanState.needMore = false

        local list = {}
        for _, it in pairs(scanState.items) do table.insert(list, it) end
        table.sort(list, function(a, b) return (a.bestDelta or 0) > (b.bestDelta or 0) end)

        local saved = {}
        for i = 1, math.min(#list, 60) do saved[i] = list[i] end

        local playerName = UnitName("player") or "Unknown"
        local payload = {
            scannedAt = date and date("%Y-%m-%d %H:%M:%S") or "",
            player = playerName,
            level = UnitLevel("player") or 0,
            totalSeen = scanState.totalSeen,
            upgrades = saved,
        }

        CoPilotExportDB = CoPilotExportDB or {}
        CoPilotExportDB._ahScans = CoPilotExportDB._ahScans or {}
        CoPilotExportDB._ahScans[playerName] = payload
        CoPilotExportDB._ahScan = payload
        PrintReport(scanState.roleFilter)
    end

    local function IsAHOpen()
        return (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (AuctionFrame and AuctionFrame:IsShown())
    end

    local ahFrame = CreateFrame("Frame")
    local pollTimer = 0

    ahFrame:SetScript("OnUpdate", function(_, elapsed)
        if not scanState.active or not scanState.needMore then return end
        pollTimer = pollTimer + elapsed
        if pollTimer >= 0.4 then
            pollTimer = 0
            if not IsAHOpen() then
                AHPrint("Auction House closed — saving partial scan.")
                FinishScan()
                return
            end
            if C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady and C_AuctionHouse.IsThrottledMessageSystemReady() then
                scanState.needMore = false
                C_AuctionHouse.RequestMoreBrowseResults()
            end
        end
    end)

    pcall(ahFrame.RegisterEvent, ahFrame, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    pcall(ahFrame.RegisterEvent, ahFrame, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
    pcall(ahFrame.RegisterEvent, ahFrame, "AUCTION_HOUSE_CLOSED")
    ahFrame:SetScript("OnEvent", function(_, event, addedResults)
        if event == "AUCTION_HOUSE_CLOSED" then
            if scanState.active then
                AHPrint("Auction House closed — saving partial scan.")
                FinishScan()
            end
            return
        end

        if not scanState.active then return end

        if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
            scanState.pagesFetched = scanState.pagesFetched + 1
            ProcessBrowseResults(C_AuctionHouse.GetBrowseResults())
        elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
            scanState.pagesFetched = scanState.pagesFetched + 1
            ProcessBrowseResults(addedResults or C_AuctionHouse.GetBrowseResults())
        end

        if C_AuctionHouse.HasFullBrowseResults() or scanState.pagesFetched >= 10 then
            FinishScan()
        else
            scanState.needMore = true
        end
    end)

    local function StartScan(roleFilter)
        if not C_AuctionHouse or not C_AuctionHouse.SendBrowseQuery then
            AHPrint("C_AuctionHouse API unavailable.")
            return
        end
        if not IsAHOpen() then
            AHPrint("Open the Auction House window first, then run /ahscan.")
            return
        end
        if scanState.active then
            AHPrint("Scan already running... use /ahscan stop to cancel.")
            return
        end

        scanState.active = true
        scanState.roleFilter = roleFilter or "all"
        scanState.needMore = false
        scanState.pagesFetched = 0
        scanState.items = {}
        scanState.totalSeen = 0
        scanState.baselines = BuildBaselines()
        pollTimer = 0

        local lvl = UnitLevel("player") or 34
        local minLvl = math.max(1, lvl - 8)
        local maxLvl = lvl + 1

        local filters = {}
        if Enum and Enum.AuctionHouseFilter then
            if Enum.AuctionHouseFilter.UncommonQuality then table.insert(filters, Enum.AuctionHouseFilter.UncommonQuality) end
            if Enum.AuctionHouseFilter.RareQuality then table.insert(filters, Enum.AuctionHouseFilter.RareQuality) end
            if Enum.AuctionHouseFilter.EpicQuality then table.insert(filters, Enum.AuctionHouseFilter.EpicQuality) end
        end

        local roleLabels = {}
        for _, r in ipairs(GetClassRoles()) do table.insert(roleLabels, GetRoleLabel(r)) end
        AHPrint(string.format("Scanning AH Armor & Weapons (Green+, Lv %d-%d) for %s...", minLvl, maxLvl, table.concat(roleLabels, "/")))
        C_AuctionHouse.SendBrowseQuery({
            searchString = "",
            minLevel = minLvl,
            maxLevel = maxLvl,
            filters = filters,
            itemClassFilters = { { classID = 4 }, { classID = 2 } },
            sorts = {},
        })
    end

    local function ScanCurrentPageOnly(roleFilter)
        if not IsAHOpen() or not (C_AuctionHouse and C_AuctionHouse.GetBrowseResults) then
            AHPrint("Open the Auction House window first.")
            return
        end
        scanState.active = false
        scanState.roleFilter = roleFilter or "all"
        scanState.items = {}
        scanState.totalSeen = 0
        scanState.baselines = BuildBaselines()
        ProcessBrowseResults(C_AuctionHouse.GetBrowseResults())
        FinishScan()
    end

    local cachedBaselines = nil

    local function InvalidateBaselines()
        cachedBaselines = nil
    end

    local function EvaluateItem(linkOrID, tooltipLines)
        if not linkOrID then return { equippable = false } end
        local cf = GetPlayerClassFile()
        local roles = GetClassRoles(cf)
        local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        local ok, _, itemLink, _, _, _, itemType, subType, _, equipLoc = pcall(getInfo, linkOrID)
        if not ok or not equipLoc or not IsClassEquippable(itemType, subType, equipLoc, cf) then
            return { equippable = false }
        end

        local itemID = nil
        if type(linkOrID) == "number" then
            itemID = linkOrID
        elseif type(linkOrID) == "string" then
            local idStr = string.match(linkOrID, "item:(%d+)")
            itemID = idStr and tonumber(idStr) or nil
        end

        local slots = EQUIP_LOC_TO_SLOTS[equipLoc]
        local primarySlot = slots[1]

        -- Skip if this exact item is already equipped in the target slot(s)
        local alreadyEquipped = false
        if itemID then
            for _, s in ipairs(slots) do
                if GetInventoryItemID("player", s) == itemID then
                    alreadyEquipped = true
                    break
                end
            end
        end

        if not cachedBaselines then
            cachedBaselines = BuildBaselines()
        end

        local stats = ParseStatsFromTooltipLines(tooltipLines, itemLink or linkOrID)
        if not next(stats) then
            return { equippable = false }
        end

        local scores, deltas = {}, {}
        local bestDelta, bestRole = -9999, nil
        for _, role in ipairs(roles) do
            local sc = ScoreItem(stats, subType, role, cf)
            scores[role] = sc
            local baseScore = ComputeBaseScore(cachedBaselines[role], equipLoc, slots)
            local d = math.floor((sc - baseScore) * 10 + 0.5) / 10
            deltas[role] = d
            if d > bestDelta then
                bestDelta = d
                bestRole = role
            end
        end

        return {
            equippable = true,
            alreadyEquipped = alreadyEquipped,
            slot = SLOT_LABELS[primarySlot] or equipLoc,
            equipLoc = equipLoc,
            roles = roles,
            scores = scores,
            deltas = deltas,
            bestRole = bestRole,
            bestDelta = bestDelta,
        }
    end

    ns.Scoring.GetClassRoles = GetClassRoles
    ns.Scoring.GetRoleLabel = GetRoleLabel
    ns.Scoring.ParseStatsFromTooltipLines = ParseStatsFromTooltipLines
    ns.Scoring.ScoreItem = ScoreItem
    ns.Scoring.BuildBaselines = BuildBaselines
    ns.Scoring.InvalidateBaselines = InvalidateBaselines
    ns.Scoring.IsClassEquippable = IsClassEquippable
    ns.Scoring.IsDruidEquippable = IsClassEquippable
    ns.Scoring.EQUIP_LOC_TO_SLOTS = EQUIP_LOC_TO_SLOTS
    ns.Scoring.SLOT_LABELS = SLOT_LABELS
    ns.Scoring.EvaluateItem = EvaluateItem

    SLASH_COPILOTAH1 = "/ahscan"
    SlashCmdList["COPILOTAH"] = function(msg)
        local arg1, arg2 = (msg or ""):match("^%s*(%S*)%s*(%S*)")
        arg1 = arg1 and arg1:lower() or ""
        arg2 = arg2 and arg2:lower() or ""

        if arg1 == "stop" or arg1 == "cancel" then
            if scanState.active then FinishScan() else AHPrint("No active scan.") end
        elseif arg1 == "page" then
            ScanCurrentPageOnly(arg2 ~= "" and arg2 or "all")
        elseif arg1 == "report" then
            PrintReport(arg2 ~= "" and arg2 or "all")
        elseif arg1 == "help" then
            AHPrint("Usage: /ahscan [" .. table.concat(GetClassRoles(), "|") .. "] | /ahscan page | /ahscan report [role] | /ahscan stop")
        elseif IsValidRole(arg1) then
            StartScan(arg1)
        else
            StartScan("all")
        end
    end
end
