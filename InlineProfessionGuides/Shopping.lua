local _, ns = ...

--[[ Shopping list for the rest of the current bracket, with craft-or-buy advice for intermediates.

  For every material the planned crafts use:
    missing = used - made by later guide steps (e.g. the bolt step) - have (bags + cached bank)
  For an intermediate you can craft (Bolt of Silk Cloth):
    1. craft from spare raw materials you own (owned mats count as free)
    2. the rest: buy the item, or buy the raw materials and craft it - whichever is cheaper per unit
       (if there's no price data, crafting is assumed when you know the recipe)
  Raw materials then need: used directly + used for the extra crafts - have. ]]

local Shopping = {}
ns.Shopping = Shopping

local Inventory, Prices, Guide = ns.Inventory, ns.Prices, ns.Guide

local function unitCraftCost(craft)
    local total = 0
    for item, per in pairs(craft.reagents) do
        local price = Prices.Get(item)
        if not price then return end
        total = total + price * per
    end
    return total
end

--[[ Returns rows sorted intermediates first:
  { item, used, made, have, missing, fromOwned, craftBought, buy, price, priceSource, priceAge,
    unitCraft, recipeKnown, intermediate }
  plus rank and untilSkill. ]]
function Shopping.Build(skillLine)
    local consumed, produced, rank, untilSkill = Guide.GetBracketPlan(skillLine)
    local rows, byItem, rawExtra = {}, {}, {}

    local function row(item)
        if not byItem[item] then
            local price, source, age = Prices.Get(item)
            byItem[item] = { item = item, used = 0, made = produced[item] or 0, have = Inventory.Have(item),
                fromOwned = 0, craftBought = 0, buy = 0, price = price, priceSource = source, priceAge = age }
            tinsert(rows, byItem[item])
        end
        return byItem[item]
    end

    for item, amount in pairs(consumed) do row(item).used = amount end

    -- intermediates first, so their extra raw needs are known before the raw rows are settled
    for _, r in ipairs(rows) do
        local craft = r.made == 0 and Guide.GetIntermediate(r.item) or nil
        if craft and craft.reagents then
            r.intermediate = true
            r.recipeKnown = Guide.IsKnown(craft.spell)
            local missing = math.max(0, r.used - r.have)
            if r.recipeKnown and missing > 0 then
                -- spare raw = owned minus what the plan already uses directly
                local possible = missing
                for raw, per in pairs(craft.reagents) do
                    local spare = Inventory.Have(raw) - (consumed[raw] or 0)
                    possible = math.min(possible, math.max(0, math.floor(spare / per)))
                end
                r.fromOwned = possible
                missing = missing - possible
                r.unitCraft = unitCraftCost(craft)
                local craftIsCheaper = r.unitCraft and (not r.price or r.unitCraft < r.price)
                    or (not r.unitCraft and not r.price)
                if craftIsCheaper then
                    r.craftBought = missing
                    missing = 0
                end
                for raw, per in pairs(craft.reagents) do
                    local extra = per * (r.fromOwned + r.craftBought)
                    if extra > 0 then
                        rawExtra[raw] = (rawExtra[raw] or 0) + extra
                        row(raw)
                    end
                end
            end
            r.buy = missing
        end
    end

    for _, r in ipairs(rows) do
        if not r.intermediate then
            r.used = r.used + (rawExtra[r.item] or 0)
            r.buy = math.max(0, r.used - r.made - r.have)
        end
    end

    table.sort(rows, function(a, b)
        if (a.intermediate or false) ~= (b.intermediate or false) then return a.intermediate == true end
        return a.item < b.item
    end)
    return rows, rank, untilSkill
end

function Shopping.TotalCost(rows)
    local total, unknown = 0, 0
    for _, r in ipairs(rows) do
        if r.buy > 0 then
            if r.price then total = total + r.buy * r.price else unknown = unknown + 1 end
        end
    end
    return total, unknown
end

-- itemID -> amount to buy, over every guided profession (vendor "need N" marks)
function Shopping.GetAllBuys()
    local all = {}
    for skillLine in pairs(ns.Guides) do
        for _, r in ipairs((Shopping.Build(skillLine))) do
            if r.buy > 0 then all[r.item] = (all[r.item] or 0) + r.buy end
        end
    end
    return all
end

-- the Auctionator list: everything to buy that isn't cheaper at a vendor
function Shopping.AuctionBuys(rows)
    local buys = {}
    for _, r in ipairs(rows) do
        if r.buy > 0 and r.priceSource ~= "vendor" then tinsert(buys, { item = r.item, quantity = r.buy }) end
    end
    return buys
end

--[[ Cost estimates for the compendium: walks the route from the player's skill (from the start without the
     profession), pricing what each step still has to buy. Owned mats (bags + bank) count as free and are used
     up step by step, and items earlier steps craft (bolts, ...) feed later ones, so nothing is counted twice.
     Every option of a step (main + alternatives) is priced against the same owned stock; only the option the
     player follows uses it up.
     Returns step -> { [option] = estimate }, estimate = { cost, unpriced, rows = { { item, need, buy,
     unit, source, made = from earlier steps, have = owned, crafted = made from your own raw mats } } }
     sorted by cost. ]]
local function unitPrice(item)
    local price, source = Prices.Get(item)
    local recipe = Guide.GetIntermediate(item)
    if recipe and recipe.reagents and source ~= "vendor" then
        local total = 0
        for raw, per in pairs(recipe.reagents) do
            local rawPrice = Prices.Get(raw)
            if not rawPrice then total = nil break end
            total = total + rawPrice * per
        end
        if total then
            total = math.floor(total / math.max(1, recipe.yield or 1) + 0.5)
            if not price or total < price then return total, "craft" end
        end
    end
    return price, source
end

-- itemID -> amount used, itemID -> amount made by an option from skill `at` to the step's end
local function optionNeeds(option, step, at)
    local used, made = {}, {}
    for _, range in ipairs(Guide.CraftRanges(option, step)) do
        if range.to > at then
            local count = range.craft.count
            if at > range.from then count = math.ceil(count * (range.to - at) / (range.to - range.from)) end
            for item, per in pairs(range.craft.reagents or {}) do used[item] = (used[item] or 0) + per * count end
            local source = ns.Sources[range.craft.spell]
            if source and source.creates then made[source.creates] = (made[source.creates] or 0) + count end
        end
    end
    return used, made
end

function Shopping.EstimateRoute(skillLine)
    local rank = Guide.GetSkill(skillLine)
    -- two pools: what the player owns (bags + bank), and what earlier steps of the route make (bolts, ...)
    local stock, fromSteps = {}, {}
    local function owned(item)
        if stock[item] == nil then stock[item] = Inventory.Have(item) end
        return stock[item]
    end
    local prices = {}
    local function price(item)
        if prices[item] == nil then prices[item] = { unitPrice(item) } end
        return prices[item][1], prices[item][2]
    end

    -- prices one option against both pools; what it uses up is collected (applied only for the option the
    -- player follows). Direct needs come first (items from earlier steps before owned ones), then
    -- intermediates still missing are crafted from the spare raw mats when the recipe is known.
    local function evaluate(used)
        local takenOwned, takenMade, leftovers = {}, {}, {}
        local function madeLeft(item) return (fromSteps[item] or 0) - (takenMade[item] or 0) end
        local function ownedLeft(item) return owned(item) - (takenOwned[item] or 0) end
        -- takes up to `amount`, earlier steps' items first; returns how many came from each pool
        local function take(item, amount)
            local made = math.min(amount, math.max(0, madeLeft(item)))
            local own = math.min(amount - made, math.max(0, ownedLeft(item)))
            takenMade[item] = (takenMade[item] or 0) + made
            takenOwned[item] = (takenOwned[item] or 0) + own
            return made, own
        end
        local estimate = { cost = 0, unpriced = 0, rows = {} }
        local intermediates = {}
        for item, need in pairs(used) do
            local made, own = take(item, need)
            local row = { item = item, need = need, made = made, have = own, crafted = 0, buy = need - made - own }
            row.unit, row.source = price(item)
            tinsert(estimate.rows, row)
            local recipe = row.buy > 0 and Guide.GetIntermediate(item)
            if recipe and recipe.reagents and next(recipe.reagents) and Guide.IsKnown(recipe.spell) then
                tinsert(intermediates, { row = row, recipe = recipe })
            end
        end
        for _, entry in ipairs(intermediates) do
            local row, recipe = entry.row, entry.recipe
            local yield = math.max(1, recipe.yield or 1)
            local crafts = math.ceil(row.buy / yield)
            for raw, per in pairs(recipe.reagents) do
                crafts = math.min(crafts, math.floor(math.max(0, madeLeft(raw) + ownedLeft(raw)) / per))
            end
            if crafts > 0 then
                for raw, per in pairs(recipe.reagents) do take(raw, per * crafts) end
                row.crafted = math.min(row.buy, crafts * yield)
                leftovers[row.item] = crafts * yield - row.crafted -- the rest of the last craft
                row.buy = row.buy - row.crafted
            end
        end
        for _, row in ipairs(estimate.rows) do
            if row.buy > 0 then
                if row.unit then estimate.cost = estimate.cost + row.unit * row.buy
                else estimate.unpriced = estimate.unpriced + 1 end
            end
        end
        table.sort(estimate.rows, function(a, b)
            local ca, cb = (a.unit or 0) * a.buy, (b.unit or 0) * b.buy
            if ca ~= cb then return ca > cb end
            return a.item < b.item
        end)
        return estimate, takenOwned, takenMade, leftovers
    end

    local estimates = {}
    for _, step in ipairs(Guide.RouteSteps(skillLine)) do
        if not rank or step.to > rank then
            local at = rank and math.max(rank, step.from) or step.from
            local chosen = Guide.PickFor(skillLine, step)
            local byOption = {}
            for _, option in ipairs(Guide.GetOptions(step)) do
                local used, produced = optionNeeds(option, step, at)
                local estimate, takenOwned, takenMade, leftovers = evaluate(used)
                byOption[option] = estimate
                if chosen and option == chosen.option then
                    for item, amount in pairs(takenOwned) do stock[item] = math.max(0, owned(item) - amount) end
                    for item, amount in pairs(takenMade) do
                        fromSteps[item] = math.max(0, (fromSteps[item] or 0) - amount)
                    end
                    for item, count in pairs(produced) do fromSteps[item] = (fromSteps[item] or 0) + count end
                    for item, count in pairs(leftovers) do
                        if count > 0 then fromSteps[item] = (fromSteps[item] or 0) + count end
                    end
                end
            end
            estimates[step] = byOption
        end
    end
    return estimates
end
