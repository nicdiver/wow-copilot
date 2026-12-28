-- CoPilotUI: In-game Co-Pilot Advice panel (/cp), TooltipDataProcessor overlays
-- (explicit advice + live class/role delta scoring), TomTom waypoints,
-- wishlist loot drop alerts, and loadout drift reminders.

local _, ns = ...
ns = ns or {}

local PREFIX = "|cff33ff99[CoPilot]|r "

local function Print(msg)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(msg))
    end
end

local function GetCharAdvice()
    if ns.GetCharAdvice then
        return ns.GetCharAdvice()
    end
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

local function IsPlayerAdviceMatch()
    return GetCharAdvice() ~= nil
end

-- Build fast lookup indexes from active character's advice
local adviceByItemID = {}
local wishlistByItemID = {}
local materialByItemID = {}

local function RebuildAdviceIndex()
    adviceByItemID = {}
    wishlistByItemID = {}
    materialByItemID = {}
    local adv = GetCharAdvice()
    if type(adv) ~= "table" then return end
    if type(adv.gear) == "table" then
        for _, g in ipairs(adv.gear) do
            if g.id and tonumber(g.id) then
                adviceByItemID[tonumber(g.id)] = g
            end
        end
    end
    if type(adv.wishlist) == "table" then
        for _, w in ipairs(adv.wishlist) do
            if w.id and tonumber(w.id) then
                wishlistByItemID[tonumber(w.id)] = w
            end
        end
    end
    if type(adv.materials) == "table" then
        for _, m in ipairs(adv.materials) do
            if m.id and tonumber(m.id) then
                materialByItemID[tonumber(m.id)] = m
            end
        end
    end
end

RebuildAdviceIndex()

-- Dismissed route step persistence (scoped by character + advice updatedAt)
local function GetDismissedMap()
    CoPilotExportDB = CoPilotExportDB or {}
    CoPilotExportDB._dismissedSteps = CoPilotExportDB._dismissedSteps or {}
    local adv = GetCharAdvice()
    local playerName = UnitName("player") or "Unknown"
    local stamp = playerName .. ":" .. ((type(adv) == "table" and adv.updatedAt) or "default")
    CoPilotExportDB._dismissedSteps[stamp] = CoPilotExportDB._dismissedSteps[stamp] or {}
    return CoPilotExportDB._dismissedSteps[stamp]
end

-- Color helpers
local ACTION_COLORS = {
    EQUIP        = { 0.20, 1.00, 0.30, "|cff33ff4d" },
    KEEP         = { 0.40, 0.85, 1.00, "|cff66d9ff" },
    KEEP_IN_BAGS = { 0.40, 0.85, 1.00, "|cff66d9ff" },
    KEEP_QUEST   = { 0.90, 0.70, 1.00, "|cffe5b3ff" },
    VENDOR_OR_DE = { 1.00, 0.40, 0.30, "|cffff664d" },
    VENDOR_OR_AH = { 1.00, 0.65, 0.25, "|cffffa640" },
    CRAFT        = { 0.30, 0.95, 0.75, "|cff4df2bf" },
    COOK         = { 0.30, 0.95, 0.75, "|cff4df2bf" },
    SAVE         = { 0.55, 0.85, 1.00, "|cff8cd9ff" },
    WISHLIST     = { 1.00, 0.82, 0.00, "|cffffd100" },
}

local PRIORITY_COLORS = {
    HIGH   = "|cffff5555",
    MEDIUM = "|cffffcc44",
    LOW    = "|cffaaaaaa",
}

-- TomTom waypoint helper
local function SetWaypoint(step)
    if not step then return end
    if TomTom and TomTom.AddWaypoint and step.mapID and step.x and step.y then
        local title = step.title or "Co-Pilot Waypoint"
        if step.npc and step.npc ~= "" then
            title = title .. " (" .. step.npc .. ")"
        end
        local ok = pcall(TomTom.AddWaypoint, TomTom, step.mapID, step.x / 100, step.y / 100, {
            title = title,
            persistent = false,
            minimap = true,
            world = true,
            crazy = true,
        })
        if ok then
            Print(string.format("Waypoint set: %s (%s %.1f, %.1f)", step.title, step.zone or "", step.x, step.y))
            return
        end
    end
    local loc = step.zone or ""
    if step.x and step.y then
        loc = string.format("%s %.1f, %.1f", loc, step.x, step.y)
    end
    Print(string.format("%s — %s (%s)", step.title or "?", step.npc or "", loc))
end

-- Check whether an owner frame lives inside QuestFrame or LootFrame
local function IsInsideFrame(frame, target)
    if not frame or not target then return false end
    local cur = frame
    local depth = 0
    while cur and depth < 12 do
        if cur == target then return true end
        cur = cur.GetParent and cur:GetParent() or nil
        depth = depth + 1
    end
    return false
end

-- Format signed delta string
local function FormatDelta(val)
    val = tonumber(val) or 0
    if val > 0.5 then
        return string.format("|cff33ff4d+%.1f|r", val)
    elseif val < -0.5 then
        return string.format("|cffff7766%.1f|r", val)
    else
        return "|cffaaaaaa0.0|r"
    end
end

-- TooltipDataProcessor post-call hook (GameTooltip & ItemRefTooltip only)
local function OnTooltipSetItem(tooltip, data)
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then return end
    if not data then return end

    local itemID = data.id
    local link = nil
    if tooltip.GetItem then
        local ok, _, itemLink = pcall(tooltip.GetItem, tooltip)
        if ok and itemLink then
            link = itemLink
            if not itemID then
                local idStr = string.match(itemLink, "item:(%d+)")
                itemID = idStr and tonumber(idStr) or nil
            end
        end
    end

    -- A. Explicit CoPilotAdvice tags (only for the matching character)
    if itemID and IsPlayerAdviceMatch() then
        local adv = adviceByItemID[itemID]
        if adv then
            local c = ACTION_COLORS[adv.action] or ACTION_COLORS.KEEP
            local rolePart = (adv.role and adv.role ~= "") and (" (" .. adv.role .. ")") or ""
            tooltip:AddLine(
                string.format("[CoPilot] %s%s: %s", tostring(adv.action), rolePart, tostring(adv.note or "")),
                c[1], c[2], c[3], true
            )
        end
        local wl = wishlistByItemID[itemID]
        if wl then
            local c = ACTION_COLORS.WISHLIST
            local rolePart = (wl.role and wl.role ~= "") and (" (" .. wl.role .. ")") or ""
            tooltip:AddLine(
                string.format("[CoPilot] WISHLIST%s: %s — %s", rolePart, tostring(wl.source or ""), tostring(wl.note or "")),
                c[1], c[2], c[3], true
            )
        end
        local mat = materialByItemID[itemID]
        if mat then
            local c = ACTION_COLORS[mat.action] or ACTION_COLORS.CRAFT
            local profPart = (mat.profession and mat.profession ~= "") and (" (" .. mat.profession .. ")") or ""
            tooltip:AddLine(
                string.format("[CoPilot] %s%s: %s", tostring(mat.action or "MAT"), profPart, tostring(mat.note or "")),
                c[1], c[2], c[3], true
            )
        end
    end

    -- B. Live real-time class/role delta scoring (all 9 classes; uses rendered tooltip lines for Forever stats)
    if ns.Scoring and ns.Scoring.EvaluateItem and (link or itemID) then
        local lines = {}
        if type(data.lines) == "table" then
            for i, line in ipairs(data.lines) do
                if i > 1 and type(line.leftText) == "string" and line.leftText ~= "" then
                    table.insert(lines, line.leftText)
                end
            end
        end

        local okE, eval = pcall(ns.Scoring.EvaluateItem, link or itemID, lines)
        if okE and eval and eval.equippable and not eval.alreadyEquipped and eval.deltas then
            local owner = tooltip:GetOwner()
            local inQuestOrLoot = (QuestFrame and IsInsideFrame(owner, QuestFrame))
                or (LootFrame and IsInsideFrame(owner, LootFrame))
            local roles = eval.roles or (ns.Scoring.GetClassRoles and ns.Scoring.GetClassRoles()) or {}
            local hasUpgrade = false
            local parts = {}
            for _, r in ipairs(roles) do
                local d = eval.deltas[r] or 0
                if d > 0.5 then hasUpgrade = true end
                local lbl = (ns.Scoring.GetRoleLabel and ns.Scoring.GetRoleLabel(r)) or r
                table.insert(parts, lbl .. " " .. FormatDelta(d))
            end

            if #parts > 0 and (hasUpgrade or inQuestOrLoot) then
                tooltip:AddLine("CoPilot Live: " .. table.concat(parts, " | "), 0.85, 0.92, 1.0, true)
            end
        end
    end
end

if TooltipDataProcessor and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item then
    pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Item, OnTooltipSetItem)
end

-- ============================================================================
-- Compact Movable /cp Advice Frame (with pooled recyclable scroll rows)
-- ============================================================================
local adviceFrame
local activeTab = "route"
local rowPool = {}

local function AcquireRow(parent, index)
    local row = rowPool[index]
    if not row then
        row = CreateFrame("Frame", nil, parent)
        row:SetWidth(442)
        row:SetHeight(48)

        row.bg = row:CreateTexture(nil, "BACKGROUND")
        row.bg:SetAllPoints()
        row.bg:SetColorTexture(1, 1, 1, 0.04)

        row.title = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        row.title:SetPoint("TOPLEFT", 8, -6)
        row.title:SetWidth(330)
        row.title:SetJustifyH("LEFT")

        row.sub = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.sub:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -2)
        row.sub:SetWidth(350)
        row.sub:SetJustifyH("LEFT")
        row.sub:SetWordWrap(true)

        row.btn1 = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.btn1:SetSize(64, 22)
        row.btn1:SetPoint("TOPRIGHT", -6, -6)

        row.btn2 = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.btn2:SetSize(64, 22)
        row.btn2:SetPoint("RIGHT", row.btn1, "LEFT", -4, 0)

        row:EnableMouse(true)
        row:SetScript("OnEnter", function(self)
            self.bg:SetColorTexture(1, 1, 1, 0.09)
            if self.hoverItemID then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. tostring(self.hoverItemID))
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnLeave", function(self)
            self.bg:SetColorTexture(1, 1, 1, 0.04)
            if self.hoverItemID then
                GameTooltip:Hide()
            end
        end)

        rowPool[index] = row
    end
    row.hoverItemID = nil
    row.btn1:Hide()
    row.btn1:SetScript("OnClick", nil)
    row.btn2:Hide()
    row.btn2:SetScript("OnClick", nil)
    row:Show()
    return row
end

local function HideAllRows()
    for _, row in ipairs(rowPool) do
        row:Hide()
    end
end

local function RefreshUI()
    if not adviceFrame then return end

    local adv = GetCharAdvice()
    if adv then
        adviceFrame.subtitle:SetText(string.format("Updated: %s | %s", tostring(adv.updatedAt or "?"), tostring(adv.summary or "")))
    else
        adviceFrame.subtitle:SetText("No advice for " .. (UnitName("player") or "this character") .. " yet — type 'sync' in Gemini CLI (live tooltips still active!).")
    end

    -- Drift indicator & Save Loadout footer button
    local activeSet, diffs = nil, {}
    if ns.Gear and ns.Gear.GetLoadoutDrift then
        activeSet, diffs = ns.Gear.GetLoadoutDrift()
    end
    if activeSet and #diffs > 0 then
        adviceFrame.driftText:SetText(string.format("|cffffcc44Drift:|r %d slot(s) differ from '%s'", #diffs, activeSet))
        adviceFrame.saveSetBtn:SetText("Save " .. activeSet)
        adviceFrame.saveSetBtn:Enable()
        adviceFrame.saveSetBtn:Show()
        adviceFrame.saveSetBtn:SetScript("OnClick", function()
            if ns.Gear and ns.Gear.SaveCurrentSet then
                ns.Gear.SaveCurrentSet(activeSet)
            end
            RefreshUI()
        end)
    else
        adviceFrame.driftText:SetText(activeSet and ("|cff33ff4dLoadout synced:|r " .. activeSet) or "")
        adviceFrame.saveSetBtn:Hide()
    end

    -- Tab highlight
    for _, name in ipairs({ "route", "gear", "wishlist", "materials" }) do
        local b = adviceFrame.tabs[name]
        if b then
            if name == activeTab then
                b:Disable()
            else
                b:Enable()
            end
        end
    end

    HideAllRows()
    if not adv then return end

    local content = adviceFrame.scrollChild
    local yOffset = -4
    local idx = 0

    if activeTab == "route" then
        local dismissed = GetDismissedMap()
        local list = adv.route or {}
        for _, step in ipairs(list) do
            idx = idx + 1
            local row = AcquireRow(content, idx)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 2, yOffset)

            local isDone = dismissed[step.id] == true
            local pCol = PRIORITY_COLORS[step.priority] or "|cffffffff"
            local titleTxt = string.format("%s[%s]|r %s", pCol, tostring(step.priority or "INFO"), tostring(step.title or ""))
            if isDone then
                titleTxt = "|cff777777[DONE] " .. tostring(step.title or "") .. "|r"
            end
            row.title:SetText(titleTxt)

            local meta = tostring(step.npc or "")
            if step.zone and step.zone ~= "" then
                meta = (meta ~= "" and (meta .. " — ") or "") .. tostring(step.zone)
            end
            local subTxt = meta .. (step.note and ("\n" .. tostring(step.note)) or "")
            if isDone then subTxt = "|cff777777" .. subTxt .. "|r" end
            row.sub:SetText(subTxt)

            local h = math.max(46, (row.sub:GetStringHeight() or 18) + 28)
            row:SetHeight(h)

            -- Done toggle
            row.btn1:SetWidth(52)
            row.btn1:SetText(isDone and "Undo" or "Done")
            row.btn1:Show()
            row.btn1:SetScript("OnClick", function()
                local d = GetDismissedMap()
                if d[step.id] then d[step.id] = nil else d[step.id] = true end
                RefreshUI()
            end)

            -- TomTom Way button
            if step.mapID and step.x and step.y then
                row.btn2:SetWidth(46)
                row.btn2:SetText("Way")
                row.btn2:Show()
                row.btn2:SetScript("OnClick", function()
                    SetWaypoint(step)
                end)
            end

            yOffset = yOffset - h - 4
        end

    elseif activeTab == "gear" then
        local list = adv.gear or {}
        for _, g in ipairs(list) do
            idx = idx + 1
            local row = AcquireRow(content, idx)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 2, yOffset)
            row.hoverItemID = g.id

            local c = ACTION_COLORS[g.action] or ACTION_COLORS.KEEP
            local roleTxt = (g.role and g.role ~= "") and (" • " .. g.role) or ""
            row.title:SetText(string.format("%s[%s]|r %s", c[4], tostring(g.action or "NOTE"), tostring(g.name or ("Item #" .. tostring(g.id)))))
            row.sub:SetText(string.format("%s%s\n%s", tostring(g.slot or ""), roleTxt, tostring(g.note or "")))

            local h = math.max(46, (row.sub:GetStringHeight() or 18) + 28)
            row:SetHeight(h)

            -- Equip & Save button for EQUIP items still sitting in bags
            if g.action == "EQUIP" and g.id and ns.Gear and ns.Gear.FindItemInBags and ns.Gear.EquipItemByID then
                local bag = ns.Gear.FindItemInBags(g.id)
                if bag then
                    row.btn1:SetWidth(88)
                    row.btn1:SetText("Equip & Save")
                    row.btn1:Show()
                    row.btn1:SetScript("OnClick", function()
                        ns.Gear.EquipItemByID(g.id, g.role)
                        RefreshUI()
                    end)
                end
            end

            yOffset = yOffset - h - 4
        end

    elseif activeTab == "wishlist" then
        local list = adv.wishlist or {}
        for _, w in ipairs(list) do
            idx = idx + 1
            local row = AcquireRow(content, idx)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 2, yOffset)
            row.hoverItemID = w.id

            local roleTxt = (w.role and w.role ~= "") and (" (" .. w.role .. ")") or ""
            row.title:SetText(string.format("|cffffd100[WISHLIST%s]|r %s", roleTxt, tostring(w.name or ("Item #" .. tostring(w.id)))))
            row.sub:SetText(string.format("%s\n%s", tostring(w.source or ""), tostring(w.note or "")))

            local h = math.max(46, (row.sub:GetStringHeight() or 18) + 28)
            row:SetHeight(h)

            yOffset = yOffset - h - 4
        end

    elseif activeTab == "materials" then
        local list = adv.materials or {}
        for _, m in ipairs(list) do
            idx = idx + 1
            local row = AcquireRow(content, idx)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 2, yOffset)
            row.hoverItemID = m.id

            local c = ACTION_COLORS[m.action] or ACTION_COLORS.CRAFT
            local profTxt = (m.profession and m.profession ~= "") and (" • " .. m.profession) or ""
            row.title:SetText(string.format("%s[%s]|r %s%s", c[4], tostring(m.action or "MAT"), tostring(m.name or ("Item #" .. tostring(m.id))), profTxt))
            row.sub:SetText(tostring(m.note or ""))

            local h = math.max(46, (row.sub:GetStringHeight() or 18) + 28)
            row:SetHeight(h)

            yOffset = yOffset - h - 4
        end
    end

    content:SetHeight(math.max(200, math.abs(yOffset) + 10))
end

local function CreateAdviceFrame()
    if adviceFrame then return adviceFrame end
    local template = BackdropTemplateMixin and "BackdropTemplate" or nil
    adviceFrame = CreateFrame("Frame", "CoPilotAdviceFrame", UIParent, template)
    adviceFrame:SetSize(500, 380)
    adviceFrame:SetPoint("CENTER")
    adviceFrame:SetFrameStrata("DIALOG")
    adviceFrame:SetMovable(true)
    adviceFrame:EnableMouse(true)
    adviceFrame:RegisterForDrag("LeftButton")
    adviceFrame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    adviceFrame:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)

    if adviceFrame.SetBackdrop then
        adviceFrame:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true,
            tileSize = 32,
            edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
    end

    local title = adviceFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -14)
    title:SetText("Co-Pilot Advice")

    local closeBtn = CreateFrame("Button", nil, adviceFrame, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -4, -4)

    local subtitle = adviceFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subtitle:SetPoint("TOPLEFT", 16, -34)
    subtitle:SetWidth(460)
    subtitle:SetJustifyH("LEFT")
    subtitle:SetWordWrap(true)
    adviceFrame.subtitle = subtitle

    -- Tabs
    adviceFrame.tabs = {}
    local tabDefs = {
        { key = "route",     label = "Route",    x = 16 },
        { key = "gear",      label = "Gear",     x = 92 },
        { key = "wishlist",  label = "Wishlist", x = 168 },
        { key = "materials", label = "Mats",     x = 244 },
    }
    for _, td in ipairs(tabDefs) do
        local btn = CreateFrame("Button", nil, adviceFrame, "UIPanelButtonTemplate")
        btn:SetSize(72, 22)
        btn:SetPoint("TOPLEFT", td.x, -66)
        btn:SetText(td.label)
        btn:SetScript("OnClick", function()
            activeTab = td.key
            RefreshUI()
        end)
        adviceFrame.tabs[td.key] = btn
    end

    local scrollFrame = CreateFrame("ScrollFrame", "CoPilotAdviceScrollFrame", adviceFrame, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 16, -94)
    scrollFrame:SetPoint("BOTTOMRIGHT", -34, 38)

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(446, 200)
    scrollFrame:SetScrollChild(scrollChild)
    adviceFrame.scrollChild = scrollChild

    -- Footer drift bar
    local driftText = adviceFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    driftText:SetPoint("BOTTOMLEFT", 16, 15)
    adviceFrame.driftText = driftText

    local saveSetBtn = CreateFrame("Button", nil, adviceFrame, "UIPanelButtonTemplate")
    saveSetBtn:SetSize(96, 22)
    saveSetBtn:SetPoint("BOTTOMRIGHT", -16, 11)
    saveSetBtn:Hide()
    adviceFrame.saveSetBtn = saveSetBtn

    if UISpecialFrames then
        table.insert(UISpecialFrames, "CoPilotAdviceFrame")
    end

    adviceFrame:Hide()
    return adviceFrame
end

local function ToggleUI(tab)
    CreateAdviceFrame()
    if tab == "mats" then tab = "materials" end
    if tab and (tab == "route" or tab == "gear" or tab == "wishlist" or tab == "materials") then
        activeTab = tab
    end
    if adviceFrame:IsShown() and not tab then
        adviceFrame:Hide()
    else
        RefreshUI()
        adviceFrame:Show()
    end
end

-- Chat summary helper
local function PrintChatAdvice()
    local adv = GetCharAdvice()
    if type(adv) ~= "table" then
        Print("No matching advice loaded for this character.")
        return
    end
    Print(string.format("Advice (%s): %s", tostring(adv.updatedAt or "?"), tostring(adv.summary or "")))
    local dismissed = GetDismissedMap()
    for _, step in ipairs(adv.route or {}) do
        if not dismissed[step.id] then
            local pCol = PRIORITY_COLORS[step.priority] or "|cffffffff"
            Print(string.format("  %s[%s]|r %s — %s (%s)", pCol, tostring(step.priority or "INFO"), tostring(step.title or ""), tostring(step.npc or ""), tostring(step.zone or "")))
        end
    end
    for _, g in ipairs(adv.gear or {}) do
        if g.action == "EQUIP" then
            Print(string.format("  |cff33ff4d[EQUIP]|r %s (%s) — %s", tostring(g.name), tostring(g.slot), tostring(g.note)))
        end
    end
end

local function PrintDriftStatus()
    if not (ns.Gear and ns.Gear.GetLoadoutDrift) then
        Print("Gear drift check unavailable.")
        return
    end
    local activeSet, diffs = ns.Gear.GetLoadoutDrift()
    if not activeSet then
        Print("No active gear set selected yet. Use /gear <setname> or /gear save <setname>.")
        return
    end
    if #diffs == 0 then
        Print("Loadout '" .. activeSet .. "' matches currently equipped gear.")
    else
        local slots = {}
        for _, d in ipairs(diffs) do
            table.insert(slots, d.slotName)
        end
        Print(string.format(
            "Equipped gear differs from saved '%s' set (%s). Type |cff33ff99/gear save %s|r to lock in upgrades.",
            activeSet, table.concat(slots, ", "), activeSet
        ))
    end
end

-- Events: login banner, loadout drift reminder, wishlist loot alert, baseline cache invalidation
local uiEvents = CreateFrame("Frame")
uiEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
uiEvents:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
pcall(uiEvents.RegisterEvent, uiEvents, "CHAT_MSG_LOOT")
uiEvents:SetScript("OnEvent", function(_, event, msg)
    if event == "PLAYER_EQUIPMENT_CHANGED" then
        if ns.Scoring and ns.Scoring.InvalidateBaselines then
            ns.Scoring.InvalidateBaselines()
        end
        if adviceFrame and adviceFrame:IsShown() then
            RefreshUI()
        end
    elseif event == "CHAT_MSG_LOOT" then
        if type(msg) == "string" and IsPlayerAdviceMatch() then
            local idStr = string.match(msg, "item:(%d+)")
            local itemID = idStr and tonumber(idStr) or nil
            local wl = itemID and wishlistByItemID[itemID]
            if wl then
                local link = string.match(msg, "(|c.-|r)") or wl.name or ("Item #" .. tostring(itemID))
                Print(string.format("|cffffd100WISHLIST DROP:|r %s — %s", link, tostring(wl.note or wl.source or "")))
            end
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        RebuildAdviceIndex()
        if ns.Gear and ns.Gear.ApplyRecommendedSets then
            ns.Gear.ApplyRecommendedSets(false)
        end
        if C_Timer and C_Timer.After then
            C_Timer.After(3.2, function()
                local adv = GetCharAdvice()
                if type(adv) == "table" then
                    Print(string.format("Advice (%s): %s — |cff33ff99/cp|r to open.",
                        tostring(adv.updatedAt or "?"), tostring(adv.summary or "")))
                end
                if ns.Gear and ns.Gear.GetLoadoutDrift then
                    local activeSet, diffs = ns.Gear.GetLoadoutDrift()
                    if activeSet and #diffs > 0 then
                        local slots = {}
                        for _, d in ipairs(diffs) do
                            table.insert(slots, d.slotName)
                        end
                        if DEFAULT_CHAT_FRAME then
                            DEFAULT_CHAT_FRAME:AddMessage(string.format(
                                "|cff33ff99[CoPilotGear]|r Equipped gear differs from saved '%s' set (%s). Type |cff33ff99/gear save %s|r to lock in upgrades.",
                                activeSet, table.concat(slots, ", "), activeSet
                            ))
                        end
                    end
                end
            end)
        end
    end
end)

-- Slash commands
SLASH_COPILOTUI1 = "/cp"
SLASH_COPILOTUI2 = "/copilot"
SLASH_COPILOTUI3 = "/advice"
SlashCmdList["COPILOTUI"] = function(msg)
    local arg1 = (type(msg) == "string" and msg:lower():match("^%s*(%S+)")) or ""
    if arg1 == "" then
        ToggleUI()
    elseif arg1 == "route" or arg1 == "gear" or arg1 == "wishlist" or arg1 == "mats" or arg1 == "materials" then
        ToggleUI(arg1)
    elseif arg1 == "chat" then
        PrintChatAdvice()
    elseif arg1 == "way" then
        local adv = GetCharAdvice()
        if type(adv) == "table" then
            local dismissed = GetDismissedMap()
            for _, step in ipairs(adv.route or {}) do
                if not dismissed[step.id] and step.mapID and step.x and step.y then
                    SetWaypoint(step)
                    return
                end
            end
        end
        Print("No uncompleted route step with coordinates found.")
    elseif arg1 == "drift" then
        PrintDriftStatus()
    else
        Print("Usage: /cp [route|gear|wishlist|mats|chat|way|drift]")
    end
end
