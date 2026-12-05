local _, ns = ...
local L = ns.L
local Guide = ns.Guide

--[[ Guide compendium: a movable window with every profession guide, step by step, grouped into foldable
     rank sections (Apprentice, Journeyman, ...), each with its nearest trainer. It follows the player's route like the panel does: own
     faction, the chosen route per group, the smart pick per step (alternatives below, click [use] to pick
     one). Done steps are dimmed, the current one is marked with "N to go". Hovering a recipe shows its item
     and how to learn it, hovering a section heading the materials for that section.
     Gathering professions get their own layout: what you can gather from which skill, then the same rank
     sections, each with its trainer and the guide's ranges (resources and the spots to farm them).
     Opened by a side tab on the profession window (above WhatsTraining's tab) or /ipg guides. ]]

local WIDTH, HEIGHT = 580, 640
local RANGE_X, CONTENT_X, ICON, REAGENT_ICON = 10, 74, 18, 14
local HEADER_HEIGHT = 26

-- primary crafts, gathering, then secondary skills; the player's own come first
local ORDER = { 171, 164, 333, 202, 165, 197, 186, 182, 393, 185, 129 }
local FALLBACK_ICONS = {
    [171] = "Interface\\Icons\\Trade_Alchemy",
    [164] = "Interface\\Icons\\Trade_BlackSmithing",
    [333] = "Interface\\Icons\\Trade_Engraving",
    [202] = "Interface\\Icons\\Trade_Engineering",
    [165] = "Interface\\Icons\\Trade_LeatherWorking",
    [197] = "Interface\\Icons\\Trade_Tailoring",
    [185] = "Interface\\Icons\\INV_Misc_Food_15",
    [129] = "Interface\\Icons\\Spell_Holy_SealOfSacrifice",
    [186] = "Interface\\Icons\\Trade_Mining",
    [182] = "Interface\\Icons\\Trade_Herbalism",
    [393] = "Interface\\Icons\\INV_Misc_Pelt_Wolf_01",
}
local LINK = "|cff66aaff%s|r"
local GREY, GOLD, GREEN, RED = { 0.7, 0.7, 0.7 }, { 1, 0.82, 0 }, { 0.2, 1, 0.2 }, { 1, 0.35, 0.35 }

local Compendium = {}
ns.Compendium = Compendium

local frame, scroll, content, sideTabs
local selected
local blocks, blocksUsed = {}, 0
local expandedNotes = setmetatable({}, { __mode = "k" }) -- step table -> true, this session
local scrollToCurrent
local renderCrafting, renderGathering -- the two layouts, defined below

-- a guide for this skill line, crafting or gathering
local function hasGuide(skillLine)
    return ns.Guides[skillLine] ~= nil or ns.Gathering[skillLine] ~= nil
end

local function hasTemplate(name)
    return C_XMLUtil and C_XMLUtil.GetTemplateInfo and C_XMLUtil.GetTemplateInfo(name) ~= nil
end

local function professionName(skillLine)
    local name = Guide.GetName(skillLine)
    if name == tostring(skillLine) then name = L["PROFESSION_" .. skillLine] end
    return name
end

local function professionIcon(skillLine)
    local texture = C_TradeSkillUI.GetTradeSkillTexture and C_TradeSkillUI.GetTradeSkillTexture(skillLine)
    return texture or FALLBACK_ICONS[skillLine] or 134400
end

-- guides in display order, the player's professions first
local function professions()
    local mine, others = {}, {}
    for _, skillLine in ipairs(ORDER) do
        if hasGuide(skillLine) then tinsert(Guide.GetSkill(skillLine) and mine or others, skillLine) end
    end
    for _, list in ipairs({ ns.Guides, ns.Gathering }) do
        for skillLine in pairs(list) do
            if not tContains(ORDER, skillLine) then tinsert(Guide.GetSkill(skillLine) and mine or others, skillLine) end
        end
    end
    for _, skillLine in ipairs(others) do tinsert(mine, skillLine) end
    return mine
end

local function itemLabel(item, size)
    local name = C_Item.GetItemNameByID(item)
    if not name then C_Item.RequestLoadItemDataByID(item) end -- GET_ITEM_INFO_RECEIVED refreshes
    local texture = C_Item.GetItemIconByID(item)
    size = size or 14
    return (texture and ("|T" .. texture .. ":" .. size .. ":" .. size .. "|t ") or "") .. (name or ("item " .. item))
end

local function money(copper)
    if not copper then return "?" end
    if copper >= 10000 then copper = math.floor(copper / 100) * 100 end -- hide copper above 1g
    return (GetCoinTextureString or GetMoneyString)(copper)
end

local function shorten(text, max)
    if #text <= max then return text end
    return text:sub(1, max - 3) .. "..."
end

---------------------------------------------------------------------------------------------------------
-- tooltips

local function addSourceLines(tooltip, spell, skillLine, step, option)
    local U = ns.PanelUtil
    local source = ns.Sources[spell]
    tooltip:AddLine(" ")
    tooltip:AddLine(L.HOW_TO_LEARN, unpack(GOLD))
    if not source or not source.source then
        tooltip:AddLine(L.SOURCE_UNKNOWN, unpack(GREY))
        return
    end
    local rank = Guide.GetSkill(skillLine)
    if source.skill then
        tooltip:AddLine(L.NEEDS_SKILL:format(source.skill), unpack((rank and rank >= source.skill) and GREY or RED))
    end
    local function npcLines(entries, shown)
        for i = 1, math.min(shown, #entries) do
            local entry = entries[i]
            tooltip:AddLine("  " .. entry.text, unpack(i == 1 and entry.distance and GREEN or GREY))
        end
        if #entries > shown then tooltip:AddLine("  " .. L.LIST_MORE:format(#entries - shown), unpack(GREY)) end
    end
    for _, kind in ipairs(source.source) do
        if kind == "trainer" then
            tooltip:AddLine(L.SOURCE_TRAINER:format(money(source.cost)), 1, 1, 1)
            npcLines(U.byDistance((U.trainersFor(ns.Guides[skillLine], step.bracket))), 3)
        elseif kind == "vendor" then
            tooltip:AddLine(L.SOURCE_VENDOR, 1, 1, 1)
            local vendors = {}
            for _, vendor in ipairs(source.vendors or {}) do
                local where = U.areaName(vendor)
                tinsert(vendors, {
                    text = (vendor.name or ("NPC " .. vendor.npc)) .. (where and (" - " .. where) or ""),
                    faction = vendor.faction,
                    npcs = vendor.x and { { name = vendor.name, area = vendor.area, x = vendor.x, y = vendor.y } },
                })
            end
            npcLines(U.byDistance(vendors), 4)
        elseif kind == "quest" then
            for _, quest in ipairs(source.quests or {}) do
                if U.forFaction(quest) then
                    local where = U.areaName(quest)
                    tooltip:AddLine(L.SOURCE_QUEST:format(quest.name or ("#" .. quest.id), quest.level or "?")
                        .. (where and (" - " .. where) or ""), 1, 1, 1, true)
                end
            end
        elseif kind == "drop" then
            tooltip:AddLine(L.SOURCE_DROP, 1, 1, 1)
        else
            tooltip:AddLine(kind, 1, 1, 1)
        end
    end
    local listsNpcs = (source.vendors and #source.vendors > 0) or tContains(source.source, "trainer")
    if option and option.sourceText and not listsNpcs then
        tooltip:AddLine(shorten(option.sourceText, 90), GREY[1], GREY[2], GREY[3], true)
    end
    if source.reputation then
        local factionID, standing = source.reputation[1], source.reputation[2]
        local data = C_Reputation.GetFactionDataByID and C_Reputation.GetFactionDataByID(factionID)
        tooltip:AddLine(L.REQUIRES_REP:format(data and data.name or ("#" .. factionID),
            _G["FACTION_STANDING_LABEL" .. standing] or standing), unpack(RED))
    end
    if source.bound then tooltip:AddLine(L.BIND_ON_PICKUP, GREY[1], GREY[2], GREY[3], true) end
    if source.faction and source.faction ~= UnitFactionGroup("player") then
        tooltip:AddLine(L.OTHER_FACTION, unpack(RED))
    end
end

local function recipeTooltip(owner, craft, skillLine, step, option)
    local spell = craft.spell
    local source = ns.Sources[spell]
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if source and source.creates then
        GameTooltip:SetItemByID(source.creates)
    else
        GameTooltip:SetSpellByID(spell)
    end
    if craft.reagents and next(craft.reagents) then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.CMP_REAGENTS:format(craft.count), unpack(GOLD))
        for item, per in pairs(craft.reagents) do
            local need, have = per * craft.count, ns.Inventory.Have(item)
            GameTooltip:AddDoubleLine(itemLabel(item), have .. "/" .. need, 1, 1, 1,
                unpack(have >= need and GREEN or { 1, 1, 1 }))
        end
    end
    if Guide.IsKnown(spell) then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.CMP_KNOWN, unpack(GREEN))
    else
        addSourceLines(GameTooltip, spell, skillLine, step, option)
    end
    GameTooltip:Show()
end

local function reagentTooltip(owner, item, need)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(item)
    local have = ns.Inventory.Have(item)
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(L.CMP_HAVE_NEED, have .. "/" .. need, GOLD[1], GOLD[2], GOLD[3],
        unpack(have >= need and GREEN or { 1, 1, 1 }))
    GameTooltip:Show()
end

-- estimates (Shopping.EstimateRoute) summed into one: rows per item, total cost, items without a price
local function sumEstimates(list)
    local total, byItem = { cost = 0, unpriced = 0, rows = {} }, {}
    for _, estimate in ipairs(list) do
        total.cost = total.cost + estimate.cost
        for _, r in ipairs(estimate.rows) do
            local row = byItem[r.item]
            if not row then
                row = { item = r.item, need = 0, have = 0, made = 0, crafted = 0, buy = 0, unit = r.unit,
                    source = r.source }
                byItem[r.item] = row
                tinsert(total.rows, row)
            end
            row.need, row.have, row.buy = row.need + r.need, row.have + r.have, row.buy + r.buy
            row.crafted, row.made = row.crafted + (r.crafted or 0), row.made + (r.made or 0)
        end
    end
    for _, row in ipairs(total.rows) do
        if row.buy > 0 and not row.unit then total.unpriced = total.unpriced + 1 end
    end
    table.sort(total.rows, function(a, b)
        local ca, cb = (a.unit or 0) * a.buy, (b.unit or 0) * b.buy
        if ca ~= cb then return ca > cb end
        return a.item < b.item
    end)
    return total
end

-- compact amounts for estimates: "444g" from 10g, "7g 19s" from 1g, else silver and copper
local function coins(copper)
    if copper >= 100000 then copper = math.floor(copper / 10000 + 0.5) * 10000
    elseif copper >= 10000 then copper = math.floor(copper / 100 + 0.5) * 100 end
    return (GetCoinTextureString or GetMoneyString)(copper)
end

-- short cost for a row: money, "+?" when some items have no price; nil when there are no mats
local function costText(estimate)
    if not estimate or #estimate.rows == 0 then return end
    if estimate.cost == 0 and estimate.unpriced == 0 then return "|cff33ff33" .. L.CMP_HAVE_ALL .. "|r" end
    if estimate.cost == 0 then return "|cffaaaaaa" .. L.CMP_NO_PRICE .. "|r" end
    return coins(estimate.cost) .. (estimate.unpriced > 0 and " |cffaaaaaa+?|r" or "")
end

-- what to buy: item and amount on the left, its cost on the right; owned items greyed out; then the total
local function costTooltip(owner, title, estimate)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(title)
    for _, r in ipairs(estimate.rows) do
        local crafted, made = r.crafted or 0, r.made or 0
        local notes = {}
        if made > 0 then tinsert(notes, L.CMP_PART_MADE:format(made)) end
        if r.have > 0 then tinsert(notes, L.CMP_PART_OWNED:format(r.have)) end
        if crafted > 0 then tinsert(notes, L.CMP_PART_CRAFT:format(crafted)) end
        if r.buy == 0 then
            -- nothing to buy: say where it comes from
            GameTooltip:AddDoubleLine(itemLabel(r.item), table.concat(notes, ", "), GREY[1], GREY[2], GREY[3],
                unpack(GREEN))
        else
            local left = itemLabel(r.item) .. "  |cffaaaaaa×" .. r.buy
                .. (#notes > 0 and ("  (" .. table.concat(notes, ", ") .. ")") or "") .. "|r"
            GameTooltip:AddDoubleLine(left, r.unit and coins(r.unit * r.buy) or "|cffaaaaaa?|r", 1, 1, 1, 1, 1, 1)
        end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(L.CMP_TOTAL, coins(estimate.cost) .. (estimate.unpriced > 0 and " |cffaaaaaa+?|r" or ""),
        GOLD[1], GOLD[2], GOLD[3], 1, 1, 1)
    if estimate.unpriced > 0 then
        GameTooltip:AddLine(L.CMP_UNPRICED:format(estimate.unpriced), unpack(GREY))
    end
    local lastScan = ns.Prices.LastScan()
    if lastScan and time() - lastScan > 3 * 86400 then
        GameTooltip:AddLine(L.CMP_OLD_PRICES:format(math.floor((time() - lastScan) / 86400)), unpack(RED))
    end
    GameTooltip:Show()
end

-- materials of a rank section; the section in progress counts from the player's skill. With Auctionator
-- prices (estimate) it's what's still to buy, priced.
local function materialsTooltip(owner, skillLine, section, collapsed, estimate)
    local rank = Guide.GetSkill(skillLine)
    if estimate and #estimate.rows > 0 then
        local from = (rank and rank > section.from and rank < section.to) and rank or section.from
        costTooltip(owner, L.CMP_TO_BUY:format(from, section.to), estimate)
        return
    end
    local from = (rank and rank > section.from and rank < section.to) and rank or section.from
    local consumed, produced = Guide.PlanRange(skillLine, from, section.to)
    local rows = {}
    for item, amount in pairs(consumed) do
        local need = amount - (produced[item] or 0) -- intermediates the section crafts itself
        if need > 0 then tinsert(rows, { item = item, need = need }) end
    end
    table.sort(rows, function(a, b)
        if a.need ~= b.need then return a.need > b.need end
        return a.item < b.item
    end)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(L.CMP_MATERIALS_HEADER:format(from, section.to))
    if from ~= section.from then GameTooltip:AddLine(L.CMP_FROM_SKILL, unpack(GREY)) end
    for _, r in ipairs(rows) do
        local have = ns.Inventory.Have(r.item)
        GameTooltip:AddDoubleLine(itemLabel(r.item), have .. "/" .. r.need, 1, 1, 1,
            unpack(have >= r.need and GREEN or { 1, 1, 1 }))
    end
    if #rows == 0 then GameTooltip:AddLine(L.CMP_NO_MATERIALS, unpack(GREY)) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L.CMP_MATERIALS_HINT, GREY[1], GREY[2], GREY[3], true)
    GameTooltip:AddLine(collapsed and L.SECTION_EXPAND or L.SECTION_COLLAPSE, GREY[1], GREY[2], GREY[3], true)
    GameTooltip:Show()
end

---------------------------------------------------------------------------------------------------------
-- blocks: one frame per heading / route line / step, holding pooled font strings, icons and hover buttons

local function newBlock()
    local block = CreateFrame("Frame", nil, content)
    block.bg = block:CreateTexture(nil, "BACKGROUND")
    block.bg:SetAllPoints()
    block.texts, block.icons, block.buttons = {}, {}, {}
    return block
end

local function resetBlock(block)
    block.nTexts, block.nIcons, block.nButtons = 0, 0, 0
    for _, list in ipairs({ block.texts, block.icons, block.buttons }) do
        for _, region in ipairs(list) do region:Hide() end
    end
    block.bg:Hide()
    block.bg:ClearAllPoints()
    block.bg:SetAllPoints()
    block.bg:SetVertexColor(1, 1, 1, 1)
    block.bg:SetDesaturated(false)
    block.bg:SetBlendMode("BLEND")
    block:SetAlpha(1)
end

local function nextBlock(y, height)
    blocksUsed = blocksUsed + 1
    local block = blocks[blocksUsed] or newBlock()
    blocks[blocksUsed] = block
    resetBlock(block)
    block:ClearAllPoints()
    block:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
    block:SetWidth(content:GetWidth())
    block:SetHeight(height or 1)
    block:Show()
    return block
end

-- font string at x, y (from the block's top left); width caps it (truncated, or wrapped with wrap)
local function text(block, str, font, x, y, width, color, wrap)
    block.nTexts = block.nTexts + 1
    local fs = block.texts[block.nTexts]
    if not fs then
        fs = block:CreateFontString(nil, "OVERLAY")
        fs:SetJustifyH("LEFT")
        block.texts[block.nTexts] = fs
    end
    fs:SetFontObject(font)
    fs:SetTextColor(unpack(color or { _G[font]:GetTextColor() }))
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", block, "TOPLEFT", x, -y)
    fs:SetWordWrap(wrap and true or false)
    fs:SetWidth(width or 0)
    fs:SetText(str)
    if width and not wrap and fs:GetUnboundedStringWidth() < width then fs:SetWidth(0) end
    fs:Show()
    return fs
end

local function icon(block, texture, x, y, size)
    block.nIcons = block.nIcons + 1
    local tex = block.icons[block.nIcons]
    if not tex then
        tex = block:CreateTexture(nil, "ARTWORK")
        block.icons[block.nIcons] = tex
    end
    tex:SetTexture(texture or 134400)
    tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    tex:SetAlpha(1)
    tex:SetDesaturated(false)
    tex:SetSize(size, size)
    tex:ClearAllPoints()
    tex:SetPoint("TOPLEFT", block, "TOPLEFT", x, -y)
    tex:Show()
    return tex
end

-- invisible button from `first`'s top left to `last`'s bottom right; onEnter shows a tooltip
local function hover(block, first, last, onEnter, onClick, highlight)
    block.nButtons = block.nButtons + 1
    local button = block.buttons[block.nButtons]
    if not button then
        button = CreateFrame("Button", nil, block)
        button.highlight = button:CreateTexture(nil, "HIGHLIGHT")
        button.highlight:SetAllPoints()
        button.highlight:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        button.highlight:SetBlendMode("ADD")
        button:SetScript("OnEnter", function(self) if self.onEnter then self.onEnter(self) end end)
        button:SetScript("OnLeave", GameTooltip_Hide)
        button:SetScript("OnClick", function(self) if self.onClick then self.onClick(self) end end)
        block.buttons[block.nButtons] = button
    end
    button.onEnter, button.onClick = onEnter, onClick
    button.highlight:SetShown(highlight and true or false)
    button:ClearAllPoints()
    button:SetPoint("TOPLEFT", first, "TOPLEFT", -2, 1)
    button:SetPoint("BOTTOMRIGHT", last or first, "BOTTOMRIGHT", 2, -1)
    button:SetFrameLevel(block:GetFrameLevel() + 2)
    button:Show()
    return button
end

-- a "[label]" link right of `anchor`
local function link(block, anchor, label, onClick, title, hint)
    local fs = text(block, LINK:format("[" .. label .. "]"), "GameFontHighlightSmall", 0, 0)
    fs:ClearAllPoints()
    fs:SetPoint("LEFT", anchor, "RIGHT", 6, 0)
    hover(block, fs, fs, function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title)
        if hint then GameTooltip:AddLine(hint, 1, 1, 1, true) end
        GameTooltip:Show()
    end, onClick, true)
    return fs
end

---------------------------------------------------------------------------------------------------------
-- rendering

local function isCollapsed(skillLine, section, done)
    local saved = IPG_Settings.compendiumCollapsed and IPG_Settings.compendiumCollapsed[skillLine]
    local value = saved and saved[section.name]
    if value == nil then return done end -- finished sections start folded
    return value
end

local function setCollapsed(skillLine, section, collapsed)
    IPG_Settings.compendiumCollapsed = IPG_Settings.compendiumCollapsed or {}
    IPG_Settings.compendiumCollapsed[skillLine] = IPG_Settings.compendiumCollapsed[skillLine] or {}
    IPG_Settings.compendiumCollapsed[skillLine][section.name] = collapsed
end

local function renderHeader(y, skillLine, section, rank, estimate)
    local done = rank and rank >= section.to
    local collapsed = isCollapsed(skillLine, section, done)
    local block = nextBlock(y, HEADER_HEIGHT)
    local toggle = icon(block, collapsed and "Interface\\Buttons\\UI-PlusButton-Up"
        or "Interface\\Buttons\\UI-MinusButton-Up", 4, 5, 16)
    toggle:SetTexCoord(0, 1, 0, 1)
    local name = text(block, section.name, "GameFontNormalLarge", 24, 5)
    local range = text(block, section.from .. "-" .. section.to, "GameFontHighlight", 0, 0, nil, GREY)
    range:ClearAllPoints()
    range:SetPoint("BOTTOMLEFT", name, "BOTTOMRIGHT", 8, 1)
    -- gathering sections have no materials: just fold on click
    local mats, onEnter = range, function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(section.name)
        GameTooltip:AddLine(collapsed and L.SECTION_EXPAND or L.SECTION_COLLAPSE, 1, 1, 1)
        GameTooltip:Show()
    end
    if not section.gathering then
        mats = text(block, LINK:format(L.CMP_MATERIALS), "GameFontHighlightSmall", 0, 0)
        mats:ClearAllPoints()
        mats:SetPoint("RIGHT", block, "TOPRIGHT", -8, -HEADER_HEIGHT / 2)
        onEnter = function(self) materialsTooltip(self, skillLine, section, collapsed, estimate) end
        local total = costText(estimate)
        if total then
            local cost = text(block, total, "GameFontHighlightSmall", 0, 0)
            cost:ClearAllPoints()
            cost:SetPoint("RIGHT", mats, "LEFT", -8, 0)
        end
    end
    if done then
        local check = icon(block, "Interface\\RaidFrame\\ReadyCheck-Ready", 0, 0, 14)
        check:SetTexCoord(0, 1, 0, 1)
        check:ClearAllPoints()
        check:SetPoint("LEFT", range, "RIGHT", 6, 0)
    end
    -- divider under the heading
    block.bg:ClearAllPoints()
    block.bg:SetPoint("BOTTOMLEFT", 4, 0)
    block.bg:SetPoint("BOTTOMRIGHT", -4, 0)
    block.bg:SetHeight(1)
    block.bg:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.35)
    block.bg:Show()
    local button = hover(block, toggle, mats, onEnter,
        function()
            setCollapsed(skillLine, section, not collapsed)
            Compendium.Render()
        end, true)
    button:ClearAllPoints()
    button:SetPoint("TOPLEFT", block, "TOPLEFT", 2, -2)
    button:SetPoint("BOTTOMRIGHT", block, "BOTTOMRIGHT", -2, 2)
    return HEADER_HEIGHT + 4, collapsed
end

local function renderRoute(y, skillLine, group)
    local block = nextBlock(y)
    local tracks = Guide.GetTracks(skillLine, group)
    local track, chosen = Guide.GetTrack(skillLine, group)
    local line = text(block, L.ROUTE:format(track, chosen and "" or L.ROUTE_AUTO), "GameFontNormalSmall",
        RANGE_X, 4)
    if #tracks > 1 then
        link(block, line, L.CMP_SWITCH, function()
            Guide.CycleTrack(skillLine, group)
            ns.Refresh()
        end, L.ROUTE_TITLE, L.ROUTE_HINT:format(table.concat(tracks, ", ")))
    end
    block:SetHeight(20)
    return 20
end

local function sortedReagents(craft)
    local list = {}
    for item, per in pairs(craft.reagents or {}) do tinsert(list, { item = item, per = per }) end
    table.sort(list, function(a, b) return a.item < b.item end)
    return list
end

-- a cost right-aligned on the line at h; hovering it shows the breakdown
local function addCost(block, h, height, estimate, title)
    local str = costText(estimate)
    if not str then return end
    local cost = text(block, str, "GameFontHighlightSmall", 0, 0)
    cost:ClearAllPoints()
    cost:SetPoint("RIGHT", block, "TOPRIGHT", -10, -(h + height / 2))
    hover(block, cost, cost, function(self) costTooltip(self, title, estimate) end)
end

local function renderStep(y, skillLine, step, rank, estimates)
    local target = Guide.PickFor(skillLine, step)
    if not target then return 0 end
    local block = nextBlock(y)
    local width = block:GetWidth()
    local done = rank and rank >= step.to
    local current = rank and rank >= step.from and rank < step.to
    local h = 6

    text(block, step.from .. "-" .. step.to, "GameFontNormal", RANGE_X, h + 3)
    if target.option.label then
        text(block, target.option.label, "GameFontNormalSmall", CONTENT_X, h, width - CONTENT_X - 8)
        h = h + 14
    end

    for rangeIndex, range in ipairs(Guide.CraftRanges(target.option, step)) do
        local craft = range.craft
        local known = Guide.IsKnown(craft.spell)
        local source = ns.Sources[craft.spell]
        local texture = source and source.creates and C_Item.GetItemIconByID(source.creates)
            or C_Spell.GetSpellTexture(craft.spell)
        local tex = icon(block, texture, CONTENT_X, h, ICON)
        local label = Guide.SpellName(craft.spell) .. "  |cffaaaaaa×" .. craft.count .. "|r"
        if craft.from or craft.to then label = label .. ("  |cffaaaaaa(%d-%d)|r"):format(range.from, range.to) end
        if rank and not done and not known then
            label = label .. "  |cffff5555" .. L.NOT_LEARNED_SHORT .. "|r"
        end
        local name = text(block, label, "GameFontHighlight", CONTENT_X + ICON + 6, h + 3,
            width - CONTENT_X - ICON - 6 - 76)
        hover(block, tex, name, function(self) recipeTooltip(self, craft, skillLine, step, target.option) end)
        -- "N to go" on the craft the player is making now
        if current and craft == target.crafts[1] then
            local toGo = text(block, L.TO_GO:format(target.toGo), "GameFontNormalSmall", 0, 0, nil, GREEN)
            toGo:ClearAllPoints()
            toGo:SetPoint("RIGHT", block, "TOPRIGHT", -10, -(h + ICON / 2))
        end
        h = h + ICON + 3

        -- the step's cost on its first reagent line
        if rangeIndex == 1 and estimates then
            addCost(block, h, REAGENT_ICON, estimates[target.option],
                L.CMP_TO_BUY:format(math.max(rank or step.from, step.from), step.to))
        end
        -- reagents for all crafts of this line, icon + amount, hover for the item
        local x = CONTENT_X + ICON + 6
        for _, reagent in ipairs(sortedReagents(craft)) do
            local need = reagent.per * craft.count
            local rtex = icon(block, C_Item.GetItemIconByID(reagent.item), x, h, REAGENT_ICON)
            local amount = text(block, need, "GameFontHighlightSmall", x + REAGENT_ICON + 3, h + 1)
            hover(block, rtex, amount, function(self) reagentTooltip(self, reagent.item, need) end)
            x = x + REAGENT_ICON + 3 + amount:GetStringWidth() + 12
            if x > width - 120 then -- wrap long reagent lists, clear of the cost on the right
                x = CONTENT_X + ICON + 6
                h = h + REAGENT_ICON + 3
            end
        end
        if craft.reagents and next(craft.reagents) and x > CONTENT_X + ICON + 6 then h = h + REAGENT_ICON + 4 end
    end

    if target.option.together then
        text(block, L.MAKE_ALL, "GameFontHighlightSmall", CONTENT_X, h, nil, GREY)
        h = h + 14
    end
    if rank and not target.isMain and not target.preferred then
        text(block, L.USING_ALTERNATIVE, "GameFontHighlightSmall", CONTENT_X, h, nil, GREY)
        h = h + 14
    end
    if target.preferred then
        local line = text(block, L.YOUR_CHOICE_TITLE, "GameFontHighlightSmall", CONTENT_X, h, nil, GREY)
        link(block, line, L.CMP_AUTO, function()
            Guide.SetPreferred(skillLine, step, nil)
            ns.Refresh()
        end, L.YOUR_CHOICE_TITLE, L.YOUR_CHOICE_HINT)
        h = h + 14
    end

    -- alternatives, dimmed: "or <recipe> ×N (range)  [use]"
    for index, option in ipairs(Guide.GetOptions(step)) do
        if option ~= target.option then
            h = h + 2
            for i, range in ipairs(Guide.CraftRanges(option, step)) do
                local craft = range.craft
                local source = ns.Sources[craft.spell]
                local texture = source and source.creates and C_Item.GetItemIconByID(source.creates)
                    or C_Spell.GetSpellTexture(craft.spell)
                local prefix = i == 1 and (L.CMP_OR .. " ") or ""
                local lead = text(block, prefix, "GameFontHighlightSmall", CONTENT_X, h + 1, nil, GREY)
                local tex = icon(block, texture, CONTENT_X + (i == 1 and lead:GetStringWidth() + 4 or 16), h,
                    REAGENT_ICON)
                tex:SetAlpha(0.8)
                local label = Guide.SpellName(craft.spell) .. "  ×" .. craft.count
                if craft.from or craft.to then label = label .. (" (%d-%d)"):format(range.from, range.to) end
                if i == 1 and option.label then label = label .. " - " .. option.label end
                if Guide.IsKnown(craft.spell) then label = label .. "  |cff33ff33" .. L.KNOWN .. "|r" end
                local name = text(block, label, "GameFontHighlightSmall", 0, 0, width - CONTENT_X - 180, GREY)
                name:ClearAllPoints()
                name:SetPoint("LEFT", tex, "RIGHT", 4, 0)
                hover(block, tex, name, function(self) recipeTooltip(self, craft, skillLine, step, option) end)
                if i == 1 and estimates then
                    addCost(block, h, REAGENT_ICON, estimates[option],
                        L.CMP_TO_BUY_WITH:format(Guide.SpellName(craft.spell)))
                end
                if i == 1 then
                    link(block, name, L.CMP_USE, function()
                        Guide.SetPreferred(skillLine, step, index)
                        ns.Refresh()
                    end, Guide.SpellName(craft.spell), L.USE_HINT)
                end
                h = h + REAGENT_ICON + 3
            end
        end
    end

    -- guide notes fold out under the step
    if step.notes and #step.notes > 0 then
        local open = expandedNotes[step]
        local line = text(block, L.NOTES, "GameFontNormalSmall", CONTENT_X, h + 2)
        link(block, line, open and "-" or "+", function()
            expandedNotes[step] = not open or nil
            Compendium.Render()
        end, L.NOTES, open and L.SECTION_COLLAPSE or L.SECTION_EXPAND)
        h = h + 16
        if open then
            for _, note in ipairs(step.notes) do
                local fs = text(block, note, "GameFontHighlightSmall", CONTENT_X + 8, h, width - CONTENT_X - 24,
                    GREY, true)
                h = h + fs:GetStringHeight() + 3
            end
        end
    end
    h = h + 6
    block:SetHeight(h)

    if current then
        -- Blizzard's list highlight, desaturated and tinted green like the recipe row mark
        block.bg:ClearAllPoints()
        block.bg:SetAllPoints()
        block.bg:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        block.bg:SetDesaturated(true)
        block.bg:SetBlendMode("ADD")
        block.bg:SetVertexColor(0.1, 0.9, 0.1, 0.35)
        block.bg:Show()
    elseif done then
        block:SetAlpha(0.5)
    end
    return h, current
end

local function sections(skillLine)
    local list = {}
    for _, step in ipairs(Guide.RouteSteps(skillLine)) do
        local last = list[#list]
        if not last or last.name ~= step.bracket then
            last = { name = step.bracket or "?", from = step.from, to = step.to, steps = {} }
            tinsert(list, last)
        end
        last.to = math.max(last.to, step.to)
        tinsert(last.steps, step)
    end
    return list
end

---------------------------------------------------------------------------------------------------------
-- gathering professions: what you can gather from which skill, then the guide's ranges

local UNLOCK_CELL, UNLOCK_ICON = 40, 22

-- a heading with the gold divider of the rank sections, not foldable
local function titleBlock(y, title)
    local block = nextBlock(y, HEADER_HEIGHT)
    text(block, title, "GameFontNormalLarge", RANGE_X, 5)
    block.bg:ClearAllPoints()
    block.bg:SetPoint("BOTTOMLEFT", 4, 0)
    block.bg:SetPoint("BOTTOMRIGHT", -4, 0)
    block.bg:SetHeight(1)
    block.bg:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.35)
    block.bg:Show()
    return HEADER_HEIGHT + 4
end

-- current range: Blizzard's list highlight tinted green, like the current step; done ones dimmed
local function markRow(block, current, done)
    if current then
        block.bg:ClearAllPoints()
        block.bg:SetAllPoints()
        block.bg:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        block.bg:SetDesaturated(true)
        block.bg:SetBlendMode("ADD")
        block.bg:SetVertexColor(0.1, 0.9, 0.1, 0.35)
        block.bg:Show()
    elseif done then
        block:SetAlpha(0.5)
    end
end

-- an ore, herb or leather: the item, the skill it needs and the guide's zones for it
local function resourceTooltip(owner, skillLine, unlock)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(unlock.item)
    GameTooltip:AddLine(" ")
    local skill = Guide.GetSkill(skillLine)
    if unlock.approx then
        GameTooltip:AddLine(L.GATHER_LEATHER_SKILL:format(unlock.skill), GREY[1], GREY[2], GREY[3], true)
    else
        local color = not skill and { 1, 1, 1 } or (skill >= unlock.skill and GREEN or RED)
        GameTooltip:AddLine(L.GATHER_NEEDS:format(professionName(skillLine), unlock.skill), unpack(color))
    end
    local zones = ns.GatheringGuide.ZonesFor(skillLine, unlock.item)
    if #zones > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.GATHER_WHERE, unpack(GOLD))
        GameTooltip:AddLine(table.concat(zones, ", "), 1, 1, 1, true)
    end
    GameTooltip:Show()
end

local function spotTooltip(owner, spot)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(spot.zone .. (spot.label and (" - " .. spot.label) or ""))
    if spot.mobs then GameTooltip:AddLine(L.GATHER_MOBS:format(spot.mobs), unpack(GREY)) end
    for _, note in ipairs(spot.notes or {}) do GameTooltip:AddLine(note, 1, 1, 1, true) end
    GameTooltip:Show()
end

-- "Name - City" from the nearest NPC; crafting guides' entries can be whole sentences
local function trainerLabel(entry)
    local info = entry.npc and entry.npc.map and C_Map.GetMapInfo(entry.npc.map)
    if info and info.name then return entry.npc.name .. " - " .. info.name end
    return entry.text
end

-- trainers for a rank, nearest first (green), the others below
local function trainersTooltip(owner, title, entries)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(title)
    local shown = math.min(#entries, 6)
    for i = 1, shown do
        local entry = entries[i]
        local r, g, b = unpack(i == 1 and entry.distance and GREEN or GREY)
        GameTooltip:AddDoubleLine(trainerLabel(entry), entry.distance and L.GATHER_YARDS:format(entry.distance) or "",
            1, 1, 1, r, g, b)
    end
    if #entries > shown then GameTooltip:AddLine(L.LIST_MORE:format(#entries - shown), unpack(GREY)) end
    GameTooltip:Show()
end

-- every resource with the skill it needs, in rows of icons; what you can't gather yet is greyed out
local function renderUnlocks(y, skillLine, data, skill)
    local block = nextBlock(y)
    local perRow = math.max(1, math.floor((block:GetWidth() - 2 * RANGE_X) / UNLOCK_CELL))
    local h = 6
    for i, unlock in ipairs(data.unlocks) do
        local column = (i - 1) % perRow
        if i > 1 and column == 0 then h = h + UNLOCK_ICON + 18 end
        local locked = skill and skill < unlock.skill
        local tex = icon(block, C_Item.GetItemIconByID(unlock.item),
            RANGE_X + column * UNLOCK_CELL + (UNLOCK_CELL - UNLOCK_ICON) / 2, h, UNLOCK_ICON)
        local label = text(block, unlock.skill, "GameFontHighlightSmall", 0, 0, nil,
            locked and GREY or nil)
        label:ClearAllPoints()
        label:SetPoint("TOP", tex, "BOTTOM", 0, -2)
        if locked then
            tex:SetDesaturated(true)
            tex:SetAlpha(0.6)
        end
        local button = hover(block, tex, tex, function(self) resourceTooltip(self, skillLine, unlock) end)
        button:SetPoint("BOTTOMRIGHT", tex, "BOTTOMRIGHT", 2, -16)
    end
    h = h + UNLOCK_ICON + 20
    block:SetHeight(h)
    return h
end

local function smeltTooltip(owner, row)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetSpellByID(row.spell)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(row.note, 1, 1, 1, true)
    if Guide.IsKnown(row.spell) then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.CMP_KNOWN, unpack(GREEN))
    end
    GameTooltip:Show()
end

-- Mining's optional route: smelt bought ore up to 175, folded by default
local function renderSmelting(y, data, skill)
    local block = nextBlock(y)
    local width = block:GetWidth()
    local open = expandedNotes[data.smelting]
    local line = text(block, L.GATHER_SMELTING, "GameFontNormal", RANGE_X, 6)
    local toggle = link(block, line, open and "-" or "+", function()
        expandedNotes[data.smelting] = not open or nil
        Compendium.Render()
    end, L.GATHER_SMELTING, L.GATHER_SMELTING_HINT)
    local hint = text(block, L.GATHER_SMELTING_NOTE, "GameFontHighlightSmall", 0, 0, nil, GREY)
    hint:ClearAllPoints()
    hint:SetPoint("LEFT", toggle, "RIGHT", 8, 0)
    local h = 26
    if open then
        for _, row in ipairs(data.smelting) do
            local done = skill and skill >= row.to
            local current = skill and skill >= row.from and skill < row.to
            text(block, row.from .. "-" .. row.to, "GameFontHighlightSmall", RANGE_X + 8, h + 2,
                nil, (done and GREY) or (current and GREEN) or nil)
            if row.spell then
                -- the bar it makes: Forever gives the smelt spells a placeholder icon
                local texture = row.bar and C_Item.GetItemIconByID(row.bar) or C_Spell.GetSpellTexture(row.spell)
                local tex = icon(block, texture, CONTENT_X, h, REAGENT_ICON)
                local name = text(block, Guide.SpellName(row.spell)
                    .. (row.count and ("  |cffaaaaaa×" .. row.count .. "|r") or ""), "GameFontHighlightSmall",
                    CONTENT_X + REAGENT_ICON + 4, h + 2, width - CONTENT_X - REAGENT_ICON - 16, done and GREY or nil)
                if done then tex:SetAlpha(0.5) end
                hover(block, tex, name, function(self) smeltTooltip(self, row) end)
            else
                local note = text(block, row.note, "GameFontHighlightSmall", CONTENT_X, h + 2, width - CONTENT_X - 16,
                    GREY)
                hover(block, note, note, function(self)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:SetText(row.from .. "-" .. row.to)
                    GameTooltip:AddLine(row.note, 1, 1, 1, true)
                    GameTooltip:Show()
                end)
            end
            h = h + REAGENT_ICON + 4
        end
        h = h + 4
    end
    block:SetHeight(h)
    return h
end

local function renderRange(y, skillLine, range, skill, requirement)
    local block = nextBlock(y)
    local width = block:GetWidth()
    local done = skill and skill >= range.to
    local current = skill and skill >= range.from and skill < range.to
    local h = 6
    text(block, range.from .. "-" .. range.to, "GameFontNormal", RANGE_X, h + 3)

    -- what you gather here: icons, with the name and the skill it needs in the tooltip
    if range.items then
        local x = CONTENT_X
        for _, item in ipairs(range.items) do
            local unlock = requirement[item] or { item = item, skill = 1 }
            local tex = icon(block, C_Item.GetItemIconByID(item), x, h, ICON)
            if skill and not done and skill < unlock.skill then tex:SetDesaturated(true) end
            hover(block, tex, tex, function(self) resourceTooltip(self, skillLine, unlock) end)
            x = x + ICON + 4
        end
    end
    if current then
        local toGo = text(block, L.TO_GO:format(range.to - skill), "GameFontNormalSmall", 0, 0, nil, GREEN)
        toGo:ClearAllPoints()
        toGo:SetPoint("RIGHT", block, "TOPRIGHT", -10, -(h + ICON / 2))
    end
    if range.items then h = h + ICON + 4 else h = h + 3 end
    -- where: zones in a row, or one spot per line when spots have their own range / mob level
    local spots = {}
    for _, spot in ipairs(range.spots) do
        if ns.GatheringGuide.ForFaction(spot) then tinsert(spots, spot) end
    end
    local perLine = false
    for _, spot in ipairs(spots) do
        if spot.label or spot.from or spot.mobs then perLine = true end
    end
    local x = CONTENT_X
    for i, spot in ipairs(spots) do
        local label = spot.zone .. (spot.label and (" - " .. spot.label) or "")
        local extra = {}
        if spot.from then tinsert(extra, spot.from .. "-" .. spot.to) end
        if spot.mobs then tinsert(extra, L.GATHER_MOBS:format(spot.mobs)) end
        if #extra > 0 then label = label .. "  |cffaaaaaa" .. table.concat(extra, ", ") .. "|r" end
        if not perLine and i < #spots then label = label .. "  |cffaaaaaa·|r" end
        local fs = text(block, label, "GameFontHighlightSmall", x, h + 1)
        local w = fs:GetStringWidth()
        if (perLine and i > 1) or (not perLine and x > CONTENT_X and x + w > width - 10) then
            h = h + 15
            x = CONTENT_X
            fs:ClearAllPoints()
            fs:SetPoint("TOPLEFT", block, "TOPLEFT", x, -(h + 1))
        end
        if spot.notes or spot.mobs then hover(block, fs, fs, function(self) spotTooltip(self, spot) end, nil, true) end
        x = x + w + 6
    end
    if #spots > 0 then h = h + 16 end

    -- guide notes fold out under the range
    if range.notes and #range.notes > 0 then
        local open = expandedNotes[range]
        local line = text(block, L.NOTES, "GameFontNormalSmall", CONTENT_X, h + 2)
        link(block, line, open and "-" or "+", function()
            expandedNotes[range] = not open or nil
            Compendium.Render()
        end, L.NOTES, open and L.SECTION_COLLAPSE or L.SECTION_EXPAND)
        h = h + 16
        if open then
            for _, note in ipairs(range.notes) do
                local fs = text(block, note, "GameFontHighlightSmall", CONTENT_X + 8, h, width - CONTENT_X - 24,
                    GREY, true)
                h = h + fs:GetStringHeight() + 3
            end
        end
    end
    h = h + 6
    block:SetHeight(h)
    markRow(block, current, done)
    return h, current
end

-- a rank section's trainer, nearest first, with a map link; while you still need the rank, the tooltip says
-- from which skill. Used by both layouts: `list` is the guide's trainer entries for the rank. For a rank that
-- comes from a book or a quest (`kind`), it names that NPC instead and the tooltip adds the guide's `note`.
local function renderTrainer(y, skillLine, rankName, list, skill, kind, note)
    local entries = ns.PanelUtil.byDistance(list or {})
    local nearest = entries[1]
    if not nearest then return 0 end
    local rank = ns.GatheringGuide.Rank(rankName)
    local needed = rank and not ns.GatheringGuide.IsLearned(skillLine, rank)
    local ready = needed and (rank.learnAt == 0 or (skill and skill >= rank.learnAt))
    local block = nextBlock(y)
    local learn = text(block, kind == "book" and L.RANK_BOOK or kind == "quest" and L.RANK_QUEST or L.GATHER_TRAINER,
        "GameFontNormalSmall", CONTENT_X, 4)
    -- green like the tooltip's line when you can learn the rank there now
    local who = text(block, trainerLabel(nearest) .. (nearest.distance and
        ("  |cffaaaaaa" .. L.GATHER_YARDS:format(nearest.distance) .. "|r") or ""), "GameFontHighlightSmall", 0, 0,
        nil, ready and GREEN or nil)
    who:ClearAllPoints()
    who:SetPoint("LEFT", learn, "RIGHT", 6, 0)
    hover(block, who, who, function(self)
        local title = kind == "book" and L.RANK_BOOKS or kind == "quest" and L.RANK_QUESTS or L.GATHER_TRAINERS
        trainersTooltip(self, title:format(rankName, professionName(skillLine)), entries)
        if note then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(note, GREY[1], GREY[2], GREY[3], true)
            GameTooltip:Show()
        end
        if needed then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(rank.learnAt > 0 and L.GATHER_LEARN_AT:format(rank.name, rank.learnAt)
                or L.GATHER_LEARN_FIRST:format(professionName(skillLine)), unpack(ready and GREEN or RED))
            GameTooltip:Show()
        end
    end)
    if nearest.npc and ns.Waypoint.CanShow(nearest.npc) then
        link(block, who, L.GATHER_MAP, function() ns.Waypoint.Show(nearest.npc) end, nearest.npc.name,
            L.MAP_LINK_TOOLTIP)
    end
    block:SetHeight(20)
    return 20
end

function renderGathering(skillLine)
    local data = ns.Gathering[skillLine]
    local skill = Guide.GetSkill(skillLine)
    local requirement = {}
    for _, unlock in ipairs(data.unlocks) do requirement[unlock.item] = unlock end
    local y, currentY = 0, nil
    y = y + titleBlock(y, L["GATHER_RESOURCES_" .. skillLine])
    y = y + renderUnlocks(y, skillLine, data, skill)
    if data.smelting then y = y + renderSmelting(y, data, skill) end
    y = y + 6
    -- rank sections like the crafting guides: header, the rank's trainer, then the ranges
    for _, section in ipairs(ns.GatheringGuide.Sections(skillLine)) do
        local h, collapsed = renderHeader(y, skillLine, section, skill)
        y = y + h
        if not collapsed then
            local rank = section.rank
            y = y + renderTrainer(y, skillLine, rank.name, ns.GatheringGuide.TrainersFor(skillLine, rank), skill)
            for _, range in ipairs(section.ranges) do
                local rangeHeight, isCurrent = renderRange(y, skillLine, range, skill, requirement)
                if isCurrent then currentY = y end
                y = y + rangeHeight
            end
        end
        y = y + 6
    end
    return y, currentY
end

-- the guides of professions you haven't learned, in a menu from the last tab (11 tabs don't fit the window)
local function otherGuidesMenu(owner, others)
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(owner, function(_, root)
            root:CreateTitle(L.CMP_OTHER_GUIDES)
            for _, skillLine in ipairs(others) do
                root:CreateButton(("|T%s:16|t %s"):format(professionIcon(skillLine), professionName(skillLine)),
                    function() Compendium.Show(skillLine) end)
            end
        end)
    else -- no menu API: step through them
        local index = tIndexOf(others, selected) or 0
        Compendium.Show(others[index % #others + 1])
    end
end

-- a tab per learned profession, the open unlearned guide, then one tab for the other guides
local function updateSideTabs()
    for _, tab in ipairs(sideTabs) do tab:Hide() end
    local shown, others = {}, {}
    for _, skillLine in ipairs(professions()) do
        if Guide.GetSkill(skillLine) or skillLine == selected then
            tinsert(shown, skillLine)
        else
            tinsert(others, skillLine)
        end
    end
    for i, skillLine in ipairs(shown) do
        local tab = sideTabs[i]
        if tab then
            tab.skillLine, tab.others = skillLine, nil
            tab.Icon:SetTexture(professionIcon(skillLine))
            local rank, maxRank = Guide.GetSkill(skillLine)
            tab.tooltipText = professionName(skillLine) .. (rank and (" " .. rank .. "/" .. maxRank) or "")
            tab:SetChecked(skillLine == selected)
            tab.Icon:SetDesaturated(rank == nil)
            tab:Show()
        end
    end
    local tab = #others > 0 and sideTabs[#shown + 1]
    if tab then
        tab.skillLine, tab.others = nil, others
        tab.Icon:SetTexture("Interface\\Icons\\INV_Misc_Book_11")
        tab.Icon:SetDesaturated(false)
        tab.tooltipText = L.CMP_OTHER_GUIDES
        tab:SetChecked(false)
        tab:Show()
    end
end

function Compendium.Render()
    if not frame or not frame:IsShown() or not selected then return end
    local skillLine = selected
    local name = professionName(skillLine)
    if frame.SetTitle then frame:SetTitle(L.CMP_TITLE:format(name)) end
    if frame.SetPortraitToAsset then frame:SetPortraitToAsset(professionIcon(skillLine)) end
    updateSideTabs()

    blocksUsed = 0
    local scrollWidth = scroll:GetWidth()
    content:SetWidth(scrollWidth > 100 and scrollWidth or WIDTH - 50)
    local y, currentY
    if ns.Gathering[skillLine] then
        y, currentY = renderGathering(skillLine)
    else
        y, currentY = renderCrafting(skillLine)
    end
    for i = blocksUsed + 1, #blocks do blocks[i]:Hide() end
    content:SetHeight(math.max(y, 1))

    if scrollToCurrent then
        scrollToCurrent = false
        local offset = currentY and math.max(0, currentY - 40) or 0
        RunNextFrame(function() scroll:SetVerticalScroll(math.min(offset, scroll:GetVerticalScrollRange())) end)
    end
end

-- the crafting guide: rank sections with their steps; returns the height and the current step's offset
function renderCrafting(skillLine)
    local rank = Guide.GetSkill(skillLine)
    -- costs are extra: if pricing fails, the guide still shows (the error is printed once)
    local estimates
    if ns.Prices.Available() then
        local ok, result = pcall(ns.Shopping.EstimateRoute, skillLine)
        if ok then
            estimates = result
        elseif not Compendium.estimateError then
            Compendium.estimateError = true
            ns.Print(L.CMP_ESTIMATE_ERROR, tostring(result))
        end
    end

    local y, currentY = 0, nil
    for _, section in ipairs(sections(skillLine)) do
        local sectionEstimate
        if estimates then
            local list = {}
            for _, step in ipairs(section.steps) do
                local byOption = estimates[step]
                local target = byOption and Guide.PickFor(skillLine, step)
                if target and byOption[target.option] then tinsert(list, byOption[target.option]) end
            end
            if #list > 0 then sectionEstimate = sumEstimates(list) end
        end
        local h, collapsed = renderHeader(y, skillLine, section, rank, sectionEstimate)
        y = y + h
        if not collapsed then
            local guide = ns.Guides[skillLine]
            local npcs, _, kind = ns.PanelUtil.rankSourcesFor(guide, section.name)
            y = y + renderTrainer(y, skillLine, section.name, npcs, rank, kind,
                kind and guide.rankNotes and guide.rankNotes[section.name])
            local group
            for _, step in ipairs(section.steps) do
                if step.group and step.group ~= group then y = y + renderRoute(y, skillLine, step.group) end
                group = step.group
                local stepHeight, isCurrent = renderStep(y, skillLine, step, rank, estimates and estimates[step])
                if isCurrent then currentY = y end
                y = y + stepHeight
            end
        end
        y = y + 6
    end
    return y, currentY
end

---------------------------------------------------------------------------------------------------------
-- window

local function savePosition()
    local point, _, relativePoint, x, y = frame:GetPoint(1)
    IPG_Settings.compendiumPoint = { point, relativePoint, x, y }
end

local function create()
    local template = hasTemplate("ButtonFrameTemplate") and "ButtonFrameTemplate" or "BasicFrameTemplateWithInset"
    frame = CreateFrame("Frame", "InlineProfessionGuidesCompendium", UIParent, template)
    frame:SetSize(WIDTH, HEIGHT)
    frame:SetToplevel(true)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        savePosition()
    end)
    local saved = IPG_Settings.compendiumPoint
    if saved then
        frame:SetPoint(saved[1], UIParent, saved[2], saved[3], saved[4])
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    end
    if ButtonFrameTemplate_HideButtonBar and template == "ButtonFrameTemplate" then
        ButtonFrameTemplate_HideButtonBar(frame)
    end
    tinsert(UISpecialFrames, frame:GetName()) -- Escape closes it
    frame:Hide()

    local inset = frame.Inset or frame
    local scrollTemplate = hasTemplate("ScrollFrameTemplate") and "ScrollFrameTemplate" or "UIPanelScrollFrameTemplate"
    scroll = CreateFrame("ScrollFrame", "$parentScroll", frame, scrollTemplate)
    scroll:SetPoint("TOPLEFT", inset, "TOPLEFT", 4, -4)
    scroll:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -24, 4)
    content = CreateFrame("Frame", nil, scroll)
    content:SetSize(WIDTH - 50, 1)
    scroll:SetScrollChild(content)

    -- profession side tabs, the profession window's own style
    sideTabs = {}
    if hasTemplate("LargeSideTabButtonTemplate") then
        for i = 1, #ORDER + 4 do
            local tab = CreateFrame("Frame", nil, frame, "LargeSideTabButtonTemplate")
            tab:EnableMouse(true)
            tab:SetChecked(false)
            if i == 1 then
                tab:SetPoint("TOPLEFT", frame, "TOPRIGHT", 0, -36)
            else
                tab:SetPoint("TOPLEFT", sideTabs[i - 1], "BOTTOMLEFT", 0, -3)
            end
            tab:SetCustomOnMouseUpHandler(function(self, button, upInside)
                if button ~= "LeftButton" or not upInside then return end
                if self.skillLine then
                    Compendium.Show(self.skillLine)
                elseif self.others then
                    otherGuidesMenu(self, self.others)
                    self:SetChecked(false)
                end
            end)
            tab:Hide()
            sideTabs[i] = tab
        end
    end

    frame:HookScript("OnShow", function()
        PlaySound(SOUNDKIT.IG_CHARACTER_INFO_OPEN)
        if Compendium.tab then Compendium.tab:SetChecked(true) end
    end)
    frame:HookScript("OnHide", function()
        PlaySound(SOUNDKIT.IG_CHARACTER_INFO_CLOSE)
        if Compendium.tab then Compendium.tab:SetChecked(false) end
    end)
    ns.OnRefresh(Compendium.Render)
end

-- the open profession, else the last one shown, else the first the player has
local function defaultProfession()
    local open = ProfessionsFrame and ProfessionsFrame:IsShown()
        and (Guide.GetOpenProfession() or Guide.GetOpenProfessionRaw()) -- Smelting reports Mining
    if open and hasGuide(open) then return open end
    local last = IPG_CharData.compendiumProfession
    if last and hasGuide(last) then return last end
    return professions()[1]
end

function Compendium.Show(skillLine)
    if not frame then create() end
    skillLine = skillLine or defaultProfession()
    if not skillLine or not hasGuide(skillLine) then return end
    if skillLine ~= selected or not frame:IsShown() then scrollToCurrent = true end
    selected = skillLine
    IPG_CharData.compendiumProfession = skillLine
    frame:Show()
    frame:Raise()
    Compendium.Render()
end

function Compendium.Toggle(skillLine)
    skillLine = skillLine or defaultProfession()
    if frame and frame:IsShown() and (skillLine == nil or skillLine == selected) then
        frame:Hide()
    else
        Compendium.Show(skillLine)
    end
end

-- name of a profession (any case, prefix ok) -> skill line, for /ipg guides <name>
function Compendium.Find(query)
    query = query and strtrim(query):lower()
    if not query or query == "" then return end
    for _, skillLine in ipairs(professions()) do
        if professionName(skillLine):lower():sub(1, #query) == query then return skillLine end
    end
end

---------------------------------------------------------------------------------------------------------
-- side tab on the profession window, stacked right above WhatsTraining's tab when that sits on the right

local function nativeGap(book)
    local tabs = book.rightProfessionTabs
    local a, b = tabs and tabs[1], tabs and tabs[2]
    if a and b and a:IsShown() and b:IsShown() and a:GetBottom() and b:GetTop() then
        local gap = a:GetBottom() - b:GetTop()
        if gap >= 0 and gap < 20 then return gap end
    end
    return 2
end

local function attachTab()
    local book = ProfessionsFrame
    if not book or not hasTemplate("LargeSideTabButtonTemplate") then return end
    local tab = CreateFrame("Frame", "InlineProfessionGuidesCompendiumTab", book, "LargeSideTabButtonTemplate")
    Compendium.tab = tab
    tab:EnableMouse(true)
    tab:SetChecked(false)
    tab.Icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
    tab.tooltipText = L.CMP_TAB
    tab:SetCustomOnMouseUpHandler(function(_, button, upInside)
        if button == "LeftButton" and upInside then Compendium.Toggle(Guide.GetOpenProfession()) end
    end)

    local hooked
    local function position()
        local wt = _G.WhatsTrainingCraftingTab
        if wt and not hooked then
            hooked = true
            local function later() RunNextFrame(position) end
            wt:HookScript("OnShow", later)
            wt:HookScript("OnHide", later)
            hooksecurefunc(wt, "SetPoint", later)
        end
        tab:ClearAllPoints()
        if wt and wt:IsShown() then
            local point, relativeTo, relativePoint = wt:GetPoint(1)
            if point == "BOTTOMLEFT" and relativeTo == book and relativePoint == "BOTTOMRIGHT" then
                tab:SetPoint("BOTTOMLEFT", wt, "TOPLEFT", 0, nativeGap(book))
                tab:SetFrameLevel(wt:GetFrameLevel())
                return
            end
        end
        -- WhatsTraining's usual spot when it's missing, hidden or moved to the top / bottom
        tab:SetPoint("BOTTOMLEFT", book, "BOTTOMRIGHT", 0, 10)
    end
    position()
    book:HookScript("OnShow", function()
        RunNextFrame(position)
        if frame then tab:SetChecked(frame:IsShown()) end
    end)
    EventRegistry:RegisterCallback("ProfessionsFrame.Show", function() RunNextFrame(position) end, tab)
end

EventUtil.ContinueOnAddOnLoaded("Blizzard_Professions", attachTab)
