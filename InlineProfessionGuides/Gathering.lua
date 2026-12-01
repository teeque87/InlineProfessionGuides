local _, ns = ...
local Guide = ns.Guide

--[[ Gathering professions (Mining, Herbalism, Skinning): no recipes, so the guide is ranges of skill with
     what to gather and where (ns.Gathering, from Data/), the trainer for each rank, and Mining's optional
     smelting route. Shown in the compendium; the trainer window marks the next rank and smelting spells. ]]

local Gathering = {}
ns.GatheringGuide = Gathering

local playerFaction = UnitFactionGroup("player")

-- rank -> skill cap it lifts, skill needed to learn it; spells are the classic rank spells per profession
local RANKS = {
    { name = "Journeyman", cap = 75, learnAt = 50 },
    { name = "Expert", cap = 150, learnAt = 125 },
    { name = "Artisan", cap = 225, learnAt = 200 },
}
local RANK_SPELLS = {
    [186] = { Journeyman = 2576, Expert = 3564, Artisan = 10248 },
    [182] = { Journeyman = 2368, Expert = 3570, Artisan = 11993 },
    [393] = { Journeyman = 8617, Expert = 8618, Artisan = 10768 },
}

function Gathering.ForFaction(entry)
    return not entry.faction or entry.faction == playerFaction
end

-- the rank that lifts the cap `cap` (75 -> Journeyman), or nil
function Gathering.RankForCap(cap)
    for _, rank in ipairs(RANKS) do
        if rank.cap == cap then return rank end
    end
end

local APPRENTICE = { name = "Apprentice", cap = 0, learnAt = 0 }

-- a rank by name (crafting sections are named after ranks too), or nil
function Gathering.Rank(name)
    if name == APPRENTICE.name then return APPRENTICE end
    for _, rank in ipairs(RANKS) do
        if rank.name == name then return rank end
    end
end

-- known: Apprentice once the profession is learned, a higher rank once the max skill is past its cap
function Gathering.IsLearned(skillLine, rank)
    local _, maxRank = Guide.GetSkill(skillLine)
    return maxRank ~= nil and maxRank > rank.cap
end

--[[ The guide's ranges grouped into rank sections like the crafting guides: a range belongs to the highest
     rank whose cap it goes past (65-125 is Journeyman, 1-75 still Apprentice).
     { name, from, to, rank, ranges, gathering = true } ]]
function Gathering.Sections(skillLine)
    local list, byRank = {}, {}
    for _, range in ipairs(ns.Gathering[skillLine].ranges) do
        local rank = APPRENTICE
        for _, r in ipairs(RANKS) do
            if r.cap < range.to then rank = r end
        end
        local section = byRank[rank]
        if not section then
            section = { name = rank.name, from = range.from, to = range.to, rank = rank, ranges = {}, gathering = true }
            byRank[rank] = section
            tinsert(list, section)
        end
        section.to = math.max(section.to, range.to)
        tinsert(section.ranges, range)
    end
    return list
end

-- trainers who teach a rank: Junior trainers (starting areas) only teach Apprentice
function Gathering.TrainersFor(skillLine, rank)
    local list = {}
    for _, entry in ipairs(ns.Gathering[skillLine].trainers or {}) do
        if not (entry.junior and rank and rank.name ~= "Apprentice") then tinsert(list, entry) end
    end
    return list
end

-- zones of the guide's ranges where an item is gathered (own faction, guide order, no repeats)
function Gathering.ZonesFor(skillLine, item)
    local zones, seen = {}, {}
    for _, range in ipairs(ns.Gathering[skillLine].ranges) do
        if range.items and tContains(range.items, item) then
            for _, spot in ipairs(range.spots) do
                if Gathering.ForFaction(spot) and not seen[spot.zone] then
                    seen[spot.zone] = true
                    tinsert(zones, spot.zone)
                end
            end
        end
    end
    return zones
end

--[[ Trainer services the player still needs, merged into Guide.GetNeededRecipes(): the next rank of each
     gathering profession, and Mining's smelting spells of the route ahead.
     spellID -> { skillLine, at, current, gathering = true, label = trainer row name, rank = rank name } ]]
function Gathering.AddNeeded(needed)
    for skillLine, data in pairs(ns.Gathering) do
        local skill, maxRank = Guide.GetSkill(skillLine)
        if skill and maxRank then
            local rank = Gathering.RankForCap(maxRank)
            local spell = rank and RANK_SPELLS[skillLine] and RANK_SPELLS[skillLine][rank.name]
            if spell and not needed[spell] then
                local profession = Guide.GetName(skillLine)
                needed[spell] = { skillLine = skillLine, at = rank.learnAt, current = skill >= rank.learnAt,
                    gathering = true, rank = rank.name, profession = profession,
                    label = rank.name .. " " .. profession }
            end
            for _, row in ipairs(data.smelting or {}) do
                if row.spell and row.to > skill and not needed[row.spell] and not Guide.IsKnown(row.spell) then
                    needed[row.spell] = { skillLine = skillLine, at = row.from, gathering = true,
                        current = skill >= row.from and skill < row.to }
                end
            end
        end
    end
end

-- a trainer row's name/subtext -> needed rank spell ("Journeyman Mining", or "Mining" + "Journeyman")
function Gathering.MatchRankService(needed, name, subText)
    if not name then return end
    for spell, info in pairs(needed) do
        if info.rank and (name == info.label or (name == info.profession and subText == info.rank)) then
            return spell
        end
    end
end
