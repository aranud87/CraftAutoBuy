local _, ns = ...
local L = ns.L
local Merchant = {}
ns.Merchant = Merchant

-- Forever still uses the global BuyMerchantItem(index, itemQuantity).
-- C_MerchantFrame.GetItemInfo supplies price per stackCount objects.
-- Blizzard's stack splitter passes OBJECTS, in multiples of stackCount.
-- Source: Gethe/wow-ui-source, forever branch, MerchantFrame.lua's
-- MerchantItemButton_BuyMultipleStacks and StackSplitFrame.lua's minSplit.
Merchant.AUTO_LEARN_MAX_UNIT_PRICE = 10000 -- 1 gold; learning is also filtered by recipe reagents.
local ACK_TIMEOUT, BUY_INTERVAL = 5, 0.20
local opened, active = false, false
local queue, cursor, pending = {}, 1, nil
local nextBuyAt, status = 0, L.OPEN_MERCHANT_PURCHASE
local approvalBudget
-- The quote of the click that armed this phase: a ceiling in objects and copper
-- even without a bank approval. phaseGuard is the caller's check run before
-- each new order (Core: bank supplies reported after the click).
local phaseBudget, phaseGuard
-- Orders actually sent by this phase: a phase whose needs were covered by
-- supplies from another source sent none and must not announce a purchase.
local phaseOrders = 0
local purchaseUnconfirmed = false
local unconfirmedOrder, reconciliationContext
local RECONCILE_POPUP = "CRAFTAUTOBUY_RECONCILE_PURCHASE"
-- Two kinds of order share this engine, one at a time: a recipe purchase
-- phase (Start) and a merchant basket (StartBasket). orderKind tells which
-- one armed `active`; a stop aimed at one kind never ends the other.
local orderKind, basketOrder
-- Each MERCHANT_SHOW that opens a closed merchant starts a new visit.
local visit = 0
-- A purchase made outside the engine (see noteNativePurchase at the end of
-- this file): its delivery could be taken for a basket lot or a recipe
-- order. ownCall marks
-- the engine's own BuyMerchantItem calls; natives lists, oldest first, the
-- outside purchases whose objects and payment have not both been seen yet.
-- buybackSeen is the buyback list as last read, before any click on it;
-- lastSeenMoney the balance at the last Tick (before any click since).
local ownCall, natives, buybackSeen, lastSeenMoney = false, {}, nil, nil
-- Recipe goods can precede their debit. Deduct that debit from the evidence
-- available to other orders, including orders already travelling when sent.
local recipeDebt, recipeBalance = 0, nil
local recipeSerial, debtReviewAt = 0, 0
local nativeSerial, lastNative, priorBuyback = 0, nil, nil
local moneyChangedAt, spaceRecheck = nil, {}
-- The native merchant asks to confirm a pack priced at 150 gold or more
-- (MerchantFrame.lua MERCHANT_HIGH_PRICE_COST); the basket leaves those
-- offers to the native window.
local HIGH_PRICE_COST = 1500000

local function clock()
    return GetTime and GetTime() or 0
end

local function notify(message, printMessage)
    status = message
    if printMessage and ns.Print then ns.Print(message) end
    if ns.Refresh then ns.Refresh() end
end

local function itemCount(itemID)
    if ns.API and ns.API.ReadBagCount then return ns.API.ReadBagCount(itemID) end
    if ns.API and ns.API.CountItem then return ns.API.CountItem(itemID) end
    if C_Item and C_Item.GetItemCount then
        local ok, count = pcall(C_Item.GetItemCount, itemID, false, false, false, false)
        if ok then return count end
    end
    return nil
end

local function itemInfo(index)
    if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
        return C_MerchantFrame.GetItemInfo(index)
    end
    if GetMerchantItemInfo then
        local name, texture, price, stackCount, numAvailable, isPurchasable, isUsable, hasExtendedCost = GetMerchantItemInfo(index)
        if name then
            return { name = name, texture = texture, price = price, stackCount = stackCount,
                numAvailable = numAvailable, isPurchasable = isPurchasable,
                isUsable = isUsable, hasExtendedCost = hasExtendedCost }
        end
    end
end

local function itemIDAt(index)
    if GetMerchantItemID then return GetMerchantItemID(index) end
    local link = GetMerchantItemLink and GetMerchantItemLink(index)
    return link and tonumber(link:match("item:(%d+)"))
end

local function finiteNumber(value)
    return type(value) == "number" and not (issecretvalue and issecretvalue(value))
        and value == value and value > -math.huge and value < math.huge
end

-- A merchant displays an integer pack price, but may discount the whole
-- transaction before rounding. E.g. 25 copper at 90% displays 23 per pack,
-- yet two packs cost 45 and four cost 90. Never infer a discount from a
-- short debit. Plan before sending, using only the item and the live offer.
-- If the displayed price cannot be related to the reference pack, keep the
-- normal stack size at ordinary merchants. Split fractional unit prices and
-- offers where a friendly vendor might discount the total. Reputation never
-- supplies a rate or authorizes a payment.
local function unpricedLot(pack, price, quantity)
    if price % pack ~= 0 then return pack end
    if UnitReaction then
        local ok, standing = pcall(UnitReaction, "npc", "player")
        if not ok or not finiteNumber(standing) or standing >= 5 then return pack end
    end
    return quantity
end

-- Hundredths of copper per pack, false for ambiguous rates, nil if unknown.
local function scaledPackCost(id, pack, price)
    local prices = ns.VendorPacks and ns.VendorPacks[pack]
    local base = prices and prices[id]
    if not base then return nil end
    local scaled
    -- Check possible 5-point discounts with integer arithmetic. Both
    -- rounding to nearest and up are consistent with an observed half.
    for rate = 100, 80, -5 do
        local value = base * rate
        if math.floor((value + 50) / 100) == price or math.ceil(value / 100) == price then
            if scaled then return false end
            scaled = value
        end
    end
    return scaled
end

local function planLot(id, pack, price, quantity)
    if quantity <= pack then return quantity end
    local scaled = scaledPackCost(id, pack, price)
    if scaled == nil then return unpricedLot(pack, price, quantity) end
    if not scaled or scaled > price * 100 then return pack end
    if scaled == price * 100 then return quantity end
    if recipeDebt > 0 or natives[1] then return pack end
    -- Use only groups with an integral total. Never guess which way the
    -- server rounds a fractional aggregate. One final pack uses its own price.
    local group = 2
    while group <= 20 and (scaled * group) % 100 ~= 0 do group = group + 1 end
    local packs = math.floor(quantity / pack / group) * group
    if packs == 0 then return pack end
    return packs * pack, scaled * packs / 100
end

local function accountRecipes(money)
    if not finiteNumber(money) then return end
    if recipeBalance and money < recipeBalance then
        recipeDebt = math.max(0, recipeDebt - (recipeBalance - money))
    end
    recipeBalance = money
end

local function rememberOrder(order)
    if type(CraftAutoBuyDB) ~= "table" then return end
    if not order then CraftAutoBuyDB.unconfirmedPurchase = nil; return end
    local saved = {itemID=order.itemID, expected=order.expected, quantity=order.quantity, cost=order.cost}
    -- A basket lot keeps, across /reload, its allowance for objects of the
    -- same item seen leaving the bags while it travelled (see lotArrived).
    if finiteNumber(order.baseline) and finiteNumber(order.low) then saved.baseline, saved.low = order.baseline, order.low end
    -- And what was seen of its payment (see lotPaid): the copper paid since
    -- the send and the last balance read. After /reload the count alone never
    -- settles it.
    if order.needsPayment or order.checkRecipePayment then
        if order.needsPayment then saved.basket = true else saved.moreOfItem = true end
        if order.paymentConflict then saved.paymentConflict = true end
        if (order.recipeReserve or 0) > 0 then saved.recipeReserve = order.recipeReserve end
        saved.debited = finiteNumber(order.debited) and order.debited or 0
        if finiteNumber(order.lastMoney) then saved.lastMoney = order.lastMoney end
        if order.foreignWhileAwaited then saved.foreignWhileAwaited = true end
        -- Outside purchases noted while it was awaited (watchNatives: a lot is
        -- proven by the chain only behind a single one).
        if finiteNumber(order.nativesNoted) and order.nativesNoted > 0 then saved.nativesNoted = order.nativesNoted end
    end
    CraftAutoBuyDB.unconfirmedPurchase = saved
end

-- A basket lot carries its order and line. Its outcome is reported to the
-- order's listener even after the order was stopped or the merchant closed.
local function tell(order, event, ...)
    local listener = order and order.listener
    local handler = type(listener) == "table" and listener[event]
    if type(handler) ~= "function" then return end
    local ok, err = pcall(handler, order, ...)
    if not ok and geterrorhandler then
        local report = geterrorhandler()
        if type(report) == "function" then pcall(report, err) end
    end
end

local function settleLot(lot, outcome)
    local order, line = lot and lot.order, lot and lot.line
    if not order or not line then return end
    local quantity, cost = lot.quantity, lot.cost
    if outcome == "confirmed" then
        line.inflight = math.max(0, line.inflight - quantity)
        line.confirmed = line.confirmed + quantity
        order.confirmedCost = order.confirmedCost + (lot.paidCost or cost)
    elseif outcome == "uncertain" then
        line.inflight = math.max(0, line.inflight - quantity)
        line.uncertain = line.uncertain + quantity
        order.uncertainCost = order.uncertainCost + cost
    elseif outcome == "delivered" then
        line.uncertain = math.max(0, line.uncertain - quantity)
        line.confirmed = line.confirmed + quantity
        order.uncertainCost = math.max(0, order.uncertainCost - cost)
        order.confirmedCost = order.confirmedCost + (lot.paidCost or cost)
    elseif outcome == "released" then
        line.uncertain = math.max(0, line.uncertain - quantity)
        line.released = line.released + quantity
        order.uncertainCost = math.max(0, order.uncertainCost - cost)
    end
    tell(order, "lot", outcome, lot)
end

function Merchant.RestoreOrder()
    if pending or unconfirmedOrder or type(CraftAutoBuyDB) ~= "table" then return end
    local saved = CraftAutoBuyDB.unconfirmedPurchase
    if type(saved) ~= "table" then return end
    for _, field in ipairs({"itemID", "expected", "quantity", "cost"}) do
        local n = saved[field]
        if not finiteNumber(n) or n < 1 or n ~= math.floor(n) then rememberOrder(nil); return end
    end
    if saved.expected < saved.quantity then rememberOrder(nil); return end
    unconfirmedOrder = {itemID=saved.itemID, expected=saved.expected, quantity=saved.quantity, cost=saved.cost}
    unconfirmedOrder.paymentConflict = saved.paymentConflict == true
    -- Only a consistent basket allowance is kept; anything else falls back
    -- to the plain rule (the whole lot above the count at the send).
    local baseline, low = saved.baseline, saved.low
    if finiteNumber(baseline) and finiteNumber(low) and baseline == math.floor(baseline) and low == math.floor(low)
        and low >= 0 and low <= baseline and baseline + saved.quantity == saved.expected then
        unconfirmedOrder.baseline, unconfirmedOrder.low = baseline, low
    end
    -- A basket lot (marked, or saved by an earlier 1.7.0 build: only basket
    -- lots carry a baseline) still needs its payment: the balance read after
    -- the reload must show the rest of its price paid since the last reading
    -- saved. Without that reading the payment is watched from the next one,
    -- and a lot that landed during the reload stays to check.
    if saved.moreOfItem == true and not saved.basket and not saved.baseline and not saved.low then
        local lot = unconfirmedOrder
        lot.checkRecipePayment, lot.restored = true, true
        if finiteNumber(saved.debited) and saved.debited >= 0 then lot.debited = saved.debited end
        if finiteNumber(saved.lastMoney) and saved.lastMoney >= 0 then lot.lastMoney = saved.lastMoney end
        if finiteNumber(saved.recipeReserve) and saved.recipeReserve > 0 then lot.recipeReserve = saved.recipeReserve end
    elseif saved.basket == true or saved.baseline ~= nil or saved.low ~= nil then
        local lot = unconfirmedOrder
        lot.needsPayment, lot.restored = true, true
        if finiteNumber(saved.recipeReserve) and saved.recipeReserve > 0 then lot.recipeReserve = saved.recipeReserve end
        local debited = saved.debited
        lot.debited = finiteNumber(debited) and debited >= 0 and debited or 0
        if finiteNumber(saved.lastMoney) and saved.lastMoney >= 0 then lot.lastMoney = saved.lastMoney end
        lot.foreignWhileAwaited = saved.foreignWhileAwaited == true or nil
        -- A save from before v3.4 may hold an exact-payment proof: it may have
        -- spared an outside purchase of the same item its mark, so the lot is
        -- marked as if it had one (it is then lifted by /cab reconcile).
        if saved.paidExact == true then lot.foreignWhileAwaited = true end
        local noted = saved.nativesNoted
        if noted ~= nil then
            -- Unreadable: as if one was noted.
            lot.nativesNoted = finiteNumber(noted) and noted >= 1 and noted == math.floor(noted) and noted or 1
        elseif lot.foreignWhileAwaited then
            -- Older saves did not keep the count: a mark means one at least.
            lot.nativesNoted = 1
        end
    end
    purchaseUnconfirmed = true
    status = L.PURCHASE_STILL_UNCONFIRMED
end

-- The count an order still awaited must reach: for a basket lot or an
-- outside purchase, lowered by what was seen leaving the bags since it left.
local function orderTarget(order)
    if finiteNumber(order.baseline) then
        local low = finiteNumber(order.low) and order.low or order.baseline
        return order.expected - (order.baseline - low)
    end
    return order.expected
end

-- A merchant lot arrives whole or not at all. For a basket lot, objects of
-- the same item used or sold while it travels lower the count it must
-- reach by what was seen leaving (a refused lot still never reaches it).
-- Only basket lots (and their saved copy after /reload) carry a baseline.
-- The count alone cannot tell a late lot from the same objects obtained
-- elsewhere: a basket lot also needs its payment (lotPaid), also after
-- /reload. Settling early spends nothing and leaves a smaller remainder.
local function lotArrived(lot, count)
    if not finiteNumber(count) then return false end
    -- A lot restored after /reload reads nothing while the game is still
    -- loading: a short count there would lower its allowance for good.
    if lot.restored and IsLoggedIn and not IsLoggedIn() then return false end
    if finiteNumber(lot.baseline) then
        local low = finiteNumber(lot.low) and lot.low or lot.baseline
        if count < low then
            low, lot.low = count, count
            if lot == pending or lot == unconfirmedOrder then rememberOrder(lot) end
        end
        -- A purchase of the same item made outside the engine while this lot
        -- was awaited, paid or not, brings its own payment and the same objects:
        -- only the chain (watchNatives) then proves this lot; otherwise it is
        -- left to the timeout (to check).
        if lot.foreignWhileAwaited then return false end
        return count >= orderTarget(lot)
    end
    return count >= lot.expected
end

-- The balance an order watches, reading by reading (Merchant.Tick runs on
-- every PLAYER_MONEY): each decrease is added to the copper it has seen
-- paid since it left, and a gain (a sale) is never subtracted, so a sale
-- made while it travels does not hide a payment. A decrease counts toward the
-- lot's payment only: none, even of exactly its price, proves that this lot
-- was processed (another order's late debit, another item at that price, a
-- repair), so an outside purchase of the same item noted while it is awaited
-- always leaves it to the chain (watchNatives).
-- Returns true on a change.
-- A lot restored after /reload waits for the game to be logged in: a
-- balance read during the loading is not a reading.
local function observeMoney(order, money)
    if not finiteNumber(money) then return false end
    if order.restored and IsLoggedIn and not IsLoggedIn() then return false end
    local last = finiteNumber(order.lastMoney) and order.lastMoney or nil
    if last == money then return false end
    -- For a discounted lot, never pool unrelated changes to reach either
    -- candidate (e.g. 90 for the item and 2 elsewhere would add up to 92).
    if order.roundedCost and (not last or (order.debited or 0) ~= 0
        or (last - money ~= order.roundedCost and last - money ~= order.cost)) then
        order.paymentConflict = true
    end
    if last and money < last then
        local decrease = last - money
        local withheld = math.min(decrease, order.recipeReserve or 0)
        order.recipeReserve = (order.recipeReserve or 0) - withheld
        local spend = decrease - withheld
        -- With no other tracked purchase, an unrelated large debit (e.g.
        -- repair) plus incoming goods must not by itself launch the next lot.
        local singleOutside = order.native and natives[1] == order and not natives[2]
            and not order.owedBy and not pending and not unconfirmedOrder
        local singleCAB = (order.needsPayment or order.checkRecipePayment) and not order.nativesNoted and not natives[1]
        if (singleOutside or singleCAB) and finiteNumber(order.cost)
            and (order.debited or 0) < order.cost and (order.debited or 0) + spend > order.cost then
            -- Overshoot is ambiguous. Start a new candidate payment at this
            -- reading, so the real debit after a smaller spend can still count.
            order.debited = 0
            if spend > order.cost then spend = 0 end
        end
        order.debited = (finiteNumber(order.debited) and order.debited or 0) + spend
    end
    order.lastMoney = money
    return true
end

local function reserveRecipe(price, cash)
    accountRecipes(cash)
    recipeDebt = recipeDebt + price
    recipeSerial, debtReviewAt = recipeSerial + 1, clock() + ACK_TIMEOUT
    for _, n in ipairs(natives) do
        observeMoney(n, cash)
        if n.roundedCost then n.paymentConflict = true end
        n.recipeReserve = (n.recipeReserve or 0) + price
    end
end

-- Full-price proof. A discounted debit must independently pass the exact
-- price and inventory checks below. Never resubmit an unconfirmed lot.
local function lotPaid(lot, money)
    if money == nil then money = GetMoney and GetMoney() end
    if observeMoney(lot, money) and (lot == pending or lot == unconfirmedOrder) then
        rememberOrder(lot)
    end
    if not lot.paid and finiteNumber(lot.cost) and finiteNumber(lot.debited) and lot.debited >= lot.cost then
        lot.paid = true
    end
    return lot.paid == true
end

local function watchRoundedCount(lot, count)
    if lot.roundedCost and finiteNumber(count) then
        if count > lot.expected or count < (lot.lastCount or lot.expected - lot.quantity) then
            lot.paymentConflict = true
        end
        lot.lastCount = count
    end
end

local function lotDelivered(lot, count)
    -- Read payment even before the bags move. Ordinary terminal recipe
    -- orders can still reserve a late debit instead of waiting for it.
    watchRoundedCount(lot, count)
    local paid = not (lot.needsPayment or lot.checkRecipePayment) or lotPaid(lot)
    if not lotArrived(lot, count) or lot.paymentConflict then return false end
    if paid then return true end
    -- A discounted lot needs its exact intact delivery AND one matching
    -- debit for this live order. The original ceiling stays spent, even
    -- when the server charged less. No discount proof survives a reload.
    if not lot.roundedCost or count ~= lot.expected or lot.low ~= lot.baseline
        or lot.debited ~= lot.roundedCost or lot.serial ~= nativeSerial or natives[1] then return false end
    if lot.recipeTracked then
        -- accountRecipes already deducted the actual debit. Only release
        -- this lot's rounding difference, never a previous recipe's reserve.
        if recipeDebt ~= lot.cost - lot.roundedCost then return false end
        recipeDebt = 0
    end
    lot.paidCost = lot.roundedCost
    return true
end

local function reconcileUnconfirmedOrder()
    if not unconfirmedOrder then return end
    local count = itemCount(unconfirmedOrder.itemID)
    if lotDelivered(unconfirmedOrder, count) then
        local lot = unconfirmedOrder
        unconfirmedOrder = nil
        rememberOrder(nil)
        if lot.owner == "basket" then settleLot(lot, "delivered") end
    end
    -- Elapsed time and reopening are not proof that the server rejected an
    -- order. Only observed supplies reconcile it; the current visit stays
    -- disarmed even after receipt until the player explicitly reopens.
end

local function copyApproval(approval)
    if type(approval) ~= "table" or not finiteNumber(approval.totalCost) or approval.totalCost < 0
        or approval.totalCost ~= math.floor(approval.totalCost) or type(approval.purchaseQuantities) ~= "table" then return nil end
    local copy = {totalCost = approval.totalCost, purchaseQuantities = {}, spent = 0, purchased = {}}
    for itemID, quantity in pairs(approval.purchaseQuantities) do
        if not finiteNumber(itemID) or itemID < 1 or itemID ~= math.floor(itemID)
            or not finiteNumber(quantity) or quantity < 0 or quantity ~= math.floor(quantity) then return nil end
        copy.purchaseQuantities[itemID] = quantity
    end
    return copy
end

local function withinApproval(approval, quote)
    if not approval then return true end
    if quote.totalCost > approval.totalCost - approval.spent then return false end
    for itemID, quantity in pairs(quote.purchaseQuantities) do
        if quantity > (approval.purchaseQuantities[itemID] or 0) - (approval.purchased[itemID] or 0) then return false end
    end
    return true
end

local function reserve(budget, itemID, quantity, price)
    if not budget then return end
    budget.spent = budget.spent + price
    budget.purchased[itemID] = (budget.purchased[itemID] or 0) + quantity
end

local function pricedInfo(info)
    return info and not info.hasExtendedCost
        and not info.currencyID and not info.spellID
        and finiteNumber(info.price) and info.price > 0 and info.price == math.floor(info.price)
        and finiteNumber(info.stackCount) and info.stackCount >= 1
        and info.stackCount == math.floor(info.stackCount)
end

local function validInfo(info)
    return pricedInfo(info) and info.isPurchasable == true
        and finiteNumber(info.numAvailable) and (info.numAvailable == -1 or info.numAvailable > 0)
end

local function priceCache(create)
    if type(CraftAutoBuyDB) ~= "table" then
        if not create then return {} end
        CraftAutoBuyDB = {}
    end
    if type(CraftAutoBuyDB.vendorPrices) ~= "table" then
        if not create then return {} end
        CraftAutoBuyDB.vendorPrices = {}
    end
    return CraftAutoBuyDB.vendorPrices
end

local function catalog()
    local result = {}
    if not opened or not GetMerchantNumItems then return result end
    for index = 1, GetMerchantNumItems() do
        local itemID, info = itemIDAt(index), itemInfo(index)
        if itemID and pricedInfo(info) then
            local previous = result[itemID]
            local offer = {index = index, info = info}
            local offers
            if previous then
                offers = previous.offers or {{index = previous.index, info = previous.info}}
                offers[#offers + 1] = offer
            end
            local usable, previousUsable = validInfo(info), previous and validInfo(previous.info)
            if not previous or (usable and not previousUsable)
                or (usable == previousUsable and info.price / info.stackCount < previous.info.price / previous.info.stackCount) then
                result[itemID] = {index = index, info = info}
            end
            result[itemID].offers = offers
        end
    end
    return result
end

-- true describes a known PNJ source with no complete merchant inventory open.
-- 'here' and false describe this vendor's actual offer; a number is its stock.
-- Reading stock must not learn vendors, cache prices, or start a purchase.
function Merchant.GetReagentSourceStock(itemID, includeUnclassified)
    if not finiteNumber(itemID) or itemID < 1 or itemID ~= math.floor(itemID) then return nil end
    local known = ns.vendorItems and ns.vendorItems[itemID] == true
    if not known and includeUnclassified ~= true then return nil end
    if opened and GetMerchantNumItems then
        local count = GetMerchantNumItems()
        local complete = finiteNumber(count) and count > 0 and count == math.floor(count)
        local stock
        for index = 1, complete and count or 0 do
            local offeredID = itemIDAt(index)
            if not finiteNumber(offeredID) or offeredID < 1 or offeredID ~= math.floor(offeredID) then
                complete = false
            elseif offeredID == itemID then
                local info = itemInfo(index)
                if info and finiteNumber(info.numAvailable) and info.numAvailable >= 0 then
                    stock = (stock or 0) + math.floor(info.numAvailable)
                else
                    return "here"
                end
            end
        end
        if stock ~= nil then return stock end
        if complete then return false end
    end
    return known or nil
end

function Merchant.GetLastVendorName(itemID)
    local entry = priceCache(false)[itemID]
    local name = type(entry) == "table" and entry.vendorName
    if type(name) == "string" and name ~= "" and not (issecretvalue and issecretvalue(name)) then return name end
end

local function relevantPriceItems()
    local items = {}
    for id, enabled in pairs(ns.vendorItems or {}) do if enabled then items[id] = true end end
    local function collect(recipes)
        for _, recipe in pairs(recipes or {}) do
            for _, reagent in ipairs(recipe.reagents or {}) do
                if reagent.itemID then items[reagent.itemID] = true end
            end
        end
    end
    collect(ns.recipes)
    if ns.ActiveRecipes then collect(ns.ActiveRecipes()) end
    local complete = false
    if ns.Catalogue and ns.API and ns.API.GetProfessions then
        local professions, known = ns.API.GetProfessions()
        complete = known == true
        for _, profession in ipairs(professions or {}) do
            collect(ns.Catalogue.GetRecipes(profession.key))
        end
    end
    return items, complete
end

local function rememberPrices(available)
    local cache = priceCache(true)
    local relevant, complete = relevantPriceItems()
    -- Do not keep a history of every weapon and piece of armour encountered.
    -- Prune old broad caches only when the profession inventory is authoritative.
    if complete then
        for id in pairs(cache) do if not relevant[id] then cache[id] = nil end end
    end
    -- Use the actual merchant unit, as Blizzard's merchant title does. This is
    -- an observation of a named seller, never a guess based on its profession.
    local vendorName = UnitName and UnitName("npc")
    if type(vendorName) ~= "string" or (issecretvalue and issecretvalue(vendorName)) or vendorName == "" then
        vendorName = nil
    end
    for itemID, entry in pairs(available) do
        if relevant[itemID] then
            local info, previous = entry.info, cache[itemID]
            local name = vendorName or Merchant.GetLastVendorName(itemID)
            if type(previous) ~= "table" or previous.price ~= info.price
                or previous.stackCount ~= info.stackCount or previous.vendorName ~= name then
                -- Copy numeric values, never the merchant's mutable catalog record.
                cache[itemID] = {price = info.price, stackCount = info.stackCount,
                    unitPrice = info.price / info.stackCount, vendorName = name}
            end
        end
    end
end

-- Compare complete baskets in copper, including pack rounding and limited
-- stock. For a single offer (the ordinary case) no search is needed.
local function priceOffers(entry, needed)
    local offers = entry.offers
    if not offers then return end
    local rows = {}
    for _, offer in ipairs(offers) do
        local info = offer.info
        if validInfo(info) then
            local packs = math.ceil(needed / info.stackCount)
            if info.numAvailable ~= -1 then packs = math.min(packs, math.floor(info.numAvailable / info.stackCount)) end
            if packs > 0 then rows[#rows + 1] = {offer = offer, packs = packs, size = info.stackCount, price = info.price} end
        end
    end
    table.sort(rows, function(a,b)
        local left, right = a.price*b.size, b.price*a.size
        if left ~= right then return left < right end
        return a.offer.index < b.offer.index
    end)
    local capacity = {[#rows + 1] = 0}
    for index = #rows, 1, -1 do
        local row = rows[index]
        capacity[index] = capacity[index + 1] + row.packs*row.size
    end
    if (capacity[1] or 0) < needed then return end
    local best, attempts = nil, 0
    local function search(index, remaining, cost, first, firstQuantity)
        if remaining <= 0 then
            local total = needed - remaining
            if not best or cost < best.cost or (cost == best.cost and total < best.quantity) then
                best = {cost = cost, quantity = total, offer = first, firstQuantity = firstQuantity}
            end
            return
        end
        local row = rows[index]
        if not row or capacity[index] < remaining then return end
        local maximum = math.min(row.packs, math.ceil(remaining / row.size))
        local minimum = math.max(0, math.ceil((remaining - capacity[index + 1]) / row.size))
        if index == #rows then minimum = maximum end
        for packs = maximum, minimum, -1 do
            local amount = packs*row.size
            local left, spent = remaining - amount, cost + packs*row.price
            local following = rows[index + 1]
            -- All later unit prices are at least the next one's. Once this
            -- bound loses, replacing more of this cheaper row cannot improve it.
            if left > 0 and following and best then
                local floorCost = spent + math.ceil(left*following.price / following.size)
                if floorCost > best.cost or (floorCost == best.cost and best.quantity == needed) then break end
            end
            search(index + 1, left, spent, first or (packs > 0 and row.offer),
                first and firstQuantity or amount)
            attempts = attempts + 1
            -- Pathological synthetic inventories must not stall a UI frame.
            -- The initial greedy route is always feasible; keep the best
            -- complete quote found under this work bound.
            if best and attempts >= 4096 then return end
        end
    end
    -- Always consider each single-row alternative before combining offers.
    for _, row in ipairs(rows) do
        local packs = math.ceil(needed / row.size)
        if packs <= row.packs then search(#rows + 1, needed - packs*row.size, packs*row.price, row.offer, packs*row.size) end
    end
    search(1, needed, 0, nil, 0)
    return best
end

local function familyMatches(item, bag)
    if bag == 0 then return true end
    if item == nil then return false end
    while item > 0 and bag > 0 do
        if item % 2 == 1 and bag % 2 == 1 then return true end
        item, bag = math.floor(item / 2), math.floor(bag / 2)
    end
    return false
end

local layout, layoutAt, beforeBags
local function readBagLayout(fresh)
    local time = clock()
    if layoutAt == time and not fresh then return layout end
    layout, layoutAt = nil, time
    local ids
    if ns.StockInventory and ns.StockInventory.GetBagIDs then
        ids = ns.StockInventory.GetBagIDs()
        if not ids then return end
    else
        ids = {}
        for bag = 0, (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) do ids[#ids + 1] = bag end
    end
    local result = {free = {}, stacks = {}, reagentFree = {}, locked = {}}
    -- The bag in the reagent bag slot (bagPlan, reagentFits): crafting reagents
    -- only, and only those its own family accepts (a reagent bag reports 0,
    -- a herb pouch placed there 32).
    local reagentBag = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag
    local function whole(value, maximum)
        return finiteNumber(value) and value >= 0 and value == math.floor(value) and (not maximum or value <= maximum)
    end
    for _, bag in ipairs(ids) do
        local slots, family = C_Container.GetContainerNumFreeSlots(bag)
        local size = C_Container.GetContainerNumSlots(bag)
        if not whole(size, 1000) then return end
        if size > 0 then
            -- A reading that contradicts itself is not a reading (it is read
            -- again at the next refresh): the free slots and the occupied ones,
            -- locked included, make the bag's size.
            if not whole(slots, size) then return end
            local occupied = 0
            for slot = 1,size do
                local info = C_Container.GetContainerItemInfo(bag,slot)
                if info then
                    occupied = occupied + 1
                    if not whole(info.itemID) or not whole(info.stackCount) or info.stackCount < 1 then return end
                    -- Only an unlocked stack offers its room to a new delivery.
                    if info.isLocked then
                        result.locked[info.itemID] = true
                    else
                        local stacks = result.stacks[info.itemID] or {count=0, units=0}
                        stacks.count, stacks.units = stacks.count + 1, stacks.units + info.stackCount
                        result.stacks[info.itemID] = stacks
                    end
                end
            end
            if occupied + slots ~= size then return end
            if slots > 0 then
                if not whole(family) then return end
                result.free[family] = (result.free[family] or 0) + slots
                if reagentBag ~= nil and bag == reagentBag then
                    result.reagentFree[family] = (result.reagentFree[family] or 0) + slots
                end
            end
        end
    end
    layout = result
    return layout
end

-- GetTime() does not move within a frame: the layout above is shared by the
-- quotes of one refresh. Core calls this on BAG_UPDATE_DELAYED, so that a
-- refresh made earlier in the same frame (money, merchant) cannot outlive
-- the bag change.
function Merchant.InvalidateBagLayout()
    layoutAt = nil
    beforeBags = nil
end

-- Simulate storing every object of a basket. For each item, partial stacks
-- already in the bags are filled first, then new stacks need free slots of
-- a compatible bag family, each free slot serving one stack only.
-- Returns fits, unknown, newSlots, noContainerAPI, usable. unknown means a
-- missing bag reading or stack size: the result is a pending calculation.
-- usable (display only): when the items fit, the free slots they could
-- take (ordinary bags, plus each specialty or reagent bag that one of them
-- fits); when they do not, how many of their new stacks find a slot.
-- reagentAware: the reagent bag slot's free slots only take crafting
-- reagents, and only those its own bag accepts: a herb pouch in that slot
-- (family 32 on Forever) takes herbs only. The basket and the recipe phases
-- both read it so.
local function bagPlan(quantities, fresh, reagentAware)
    local empty = next(quantities) == nil
    -- Clients without a container API still rely on the game's space check.
    -- A supported but incomplete read must not authorize the first payment.
    if not (C_Container and C_Container.GetContainerNumFreeSlots and C_Container.GetContainerNumSlots
        and C_Container.GetContainerItemInfo and C_Item and C_Item.GetItemInfo) then
        if empty then return true, false, 0 end
        return true, false, nil, true
    end
    local bags = readBagLayout(fresh)
    if not bags then
        if empty then return true, false, 0 end
        return false, true
    end
    local free, reagentPools, reagentFree = bags.free, {}, 0
    if reagentAware and next(bags.reagentFree) then
        free = {}
        for family, count in pairs(bags.free) do free[family] = count - (bags.reagentFree[family] or 0) end
        for family, count in pairs(bags.reagentFree) do
            if count > 0 then
                reagentPools[#reagentPools + 1] = {family = family, free = count}
                reagentFree = reagentFree + count
            end
        end
    end
    -- A crafting reagent that the bag in the reagent slot accepts.
    local function reagentFits(need, family)
        return need.reagent == true and familyMatches(need.family, family)
    end
    local needs, total, unknownFamily = {}, 0, false
    for id, quantity in pairs(quantities) do
        local max = select(8,C_Item.GetItemInfo(id))
        if not finiteNumber(max) or max < 1 then return false, true end
        local stacks = bags.stacks[id]
        local room = stacks and math.max(0,stacks.count*max - stacks.units) or 0
        local slots = math.max(0,math.ceil((quantity - room)/max))
        if slots > 0 then
            local family = C_Item.GetItemFamily and C_Item.GetItemFamily(id)
            if not finiteNumber(family) then family = nil; unknownFamily = true end
            local reagent = reagentFree > 0 and select(17, C_Item.GetItemInfo(id)) == true
            needs[#needs + 1] = {family=family, slots=slots, reagent=reagent}
            total = total + slots
        end
    end
    local usable = 0
    for family, count in pairs(free) do
        if count > 0 then
            local taken = family == 0
            for _, need in ipairs(needs) do
                if taken then break end
                taken = familyMatches(need.family, family)
            end
            if taken then usable = usable + count end
        end
    end
    for _, pool in ipairs(reagentPools) do
        for _, need in ipairs(needs) do
            if reagentFits(need, pool.family) then usable = usable + pool.free; break end
        end
    end
    if total <= (free[0] or 0) then return true, false, total, nil, usable end
    local pools, available = {}, 0
    for family, count in pairs(free) do
        if count > 0 then
            pools[#pools + 1] = {family=family, free=count, assigned={}}
            available = available + count
        end
    end
    for _, pool in ipairs(reagentPools) do
        pools[#pools + 1] = {reagentOnly=true, family=pool.family, free=pool.free, assigned={}}
        available = available + pool.free
    end
    -- Even with fewer free slots than stacks, the matching below counts the
    -- stacks that do find a slot (shown in red); that shortage is certain.
    local short = total > available
    local function compatible(need, pool)
        if pool.reagentOnly then return reagentFits(need, pool.family) end
        return familyMatches(need.family, pool.family)
    end
    -- Match every required stack to a compatible free slot. Reassigning
    -- existing matches handles overlapping specialty bag families.
    local function place(index, visited)
        for _, pool in ipairs(pools) do
            if not visited[pool] and compatible(needs[index], pool) then
                visited[pool] = true
                local fits = pool.free > 0
                if fits then
                    pool.free = pool.free - 1
                else
                    for other, count in pairs(pool.assigned) do
                        if count > 0 and place(other,visited) then
                            pool.assigned[other] = count - 1
                            fits = true
                            break
                        end
                    end
                end
                if fits then
                    pool.assigned[index] = (pool.assigned[index] or 0) + 1
                    return true
                end
            end
        end
        return false
    end
    -- Every stack is tried (a maximum matching): the count placed is shown
    -- when they do not all fit.
    local placed = 0
    for i, item in ipairs(needs) do
        -- A copy that finds no slot means no later copy of it will.
        for slot = 1, item.slots do
            if not place(i,{}) then break end
            placed = placed + 1
        end
    end
    if placed < total then return false, unknownFamily and not short, total, nil, placed end
    return true, false, total, nil, usable
end

-- The recipe phases' answer: true, false, or false plus unknown. They read
-- the reagent bag slot as the basket does (reagentAware).
local function basketFits(quantities, fresh)
    local fits, unknown = bagPlan(quantities, fresh, true)
    if fits then return true end
    if unknown then return false, true end
    return false
end

-- Where generic slots are scarce, let items which have nowhere else to
-- go claim them first. Keep the vendor/recipe order when room is ample.
local function slotPriorities(quantities)
    local priority = {}
    if not layout or not C_Item or not C_Item.GetItemFamily then return priority end
    local free = (layout.free[0] or 0) - (layout.reagentFree[0] or 0)
    local slots = 0
    for id, quantity in pairs(quantities) do
        local _, _, needed = bagPlan({[id] = quantity}, false, true)
        if not needed then return {} end
        if needed > 0 then
            slots = slots + needed
            local family = C_Item.GetItemFamily(id)
            if not finiteNumber(family) then return {} end
            local reagent = select(17, C_Item.GetItemInfo(id)) == true
            local choices = 0
            for f, count in pairs(layout.free) do
                if familyMatches(family, f) then
                    local special = layout.reagentFree[f] or 0
                    if f ~= 0 then choices = choices + count - special end
                    if reagent then choices = choices + special end
                end
            end
            priority[id] = choices - needed
        end
    end
    if slots <= free then return {} end
    return priority
end

local function retryNativeReason()
    return Merchant.NativePurchaseState() == "late" and L.BASKET_NATIVE_LATE or L.NATIVE_PENDING_RETRY
end

-- A pack that did not fit a partly filled stack may still be in flight
-- if space opened on the server first. Delay only a repeat of that item.
local function recentSpaceRefusal(quantities)
    for id, untilTime in pairs(spaceRecheck) do
        if quantities[id] and clock() < untilTime then return true end
    end
    return false
end

-- A recipe may continue past another item's uncertain delivery. Charge the
-- shared wallet and fit both orders together, including vendor pack rounding.
-- Unknown identities are bounded only by a complete, still valid buyback list.
local function conflictsWithNative(quantities, price, cash, fresh)
    if not natives[1] or not next(quantities) then return false end
    local combined, reserved, credited, observed = {}, recipeDebt, 0, 0
    local alternatives
    for id, amount in pairs(quantities) do combined[id] = amount end
    for _, n in ipairs(natives) do
        if not n.itemID then
            if not n.possible then return true end
            for id in pairs(n.possible) do if quantities[id] then return true end end
            -- One unknown row can occupy any one of these places. Bound
            -- additional unknown rows conservatively without a cartesian scan.
            if not alternatives then alternatives = n.possible
            else
                for id, amount in pairs(n.possible) do combined[id] = (combined[id] or 0) + amount end
            end
        elseif quantities[n.itemID] then
            return true
        elseif not n.moneyOnly then
            local have = itemCount(n.itemID)
            if not finiteNumber(have) then return true end
            -- A matching gain without an attributable payment can be
            -- unrelated. Keep room for the original delivery until settled.
            combined[n.itemID] = (combined[n.itemID] or 0) + (n.pack and n.pack.units or n.quantity)
        end
        if not n.cost then return true end
        reserved = reserved + n.cost
        local debit = math.max(0, (n.debited or 0) - (n.owedAmount or 0))
        credited = credited + math.min(n.cost, debit)
        observed = math.max(observed, n.debited or 0)
    end
    -- Different items may both be waiting for delivery after seeing the
    -- very same debit. Never free that part of the wallet twice.
    reserved = reserved - math.min(credited, observed)
    if not finiteNumber(cash) or cash < reserved + price then return true end
    -- Different items that only top up their existing stacks cannot take
    -- a slot needed by the outside order. The money check still applies.
    local read, fitsAlone, unknownAlone, slots, noBags = pcall(bagPlan, quantities, fresh, true)
    if not read or unknownAlone or noBags or not fitsAlone then return true end
    if slots == 0 then return false end
    fresh = false
    if alternatives then
        for id, amount in pairs(alternatives) do
            local original = combined[id]
            combined[id] = (original or 0) + amount
            local ok, fits, unknown, _, noAPI = pcall(bagPlan, combined, fresh, true)
            if not ok or not fits or unknown or noAPI then return true end
            combined[id], fresh = original, false
        end
        return false
    end
    local ok, fits, unknown, _, noAPI = pcall(bagPlan, combined, fresh, true)
    return not ok or not fits or unknown or noAPI
end

-- A price away from a vendor is only the last observed estimate. The caller
-- must label it as such. Purchases always require the complete LIVE quote.
local function quoteBasket(purchases, available, fresh)
    local money = GetMoney and GetMoney()
    local moneyKnown = finiteNumber(money) and money >= 0
    local result = {
        totalCost = 0, complete = true, live = true,
        money = moneyKnown and math.floor(money) or 0,
        affordable = false, shortfall = 0, canBuy = false,
        missingPrices = {}, unavailable = {}, insufficientStock = {},
        purchaseQuantities = {}, offers = {}, surplus = {}, hasSurplus = false,
        unconfirmed = purchaseUnconfirmed and type(purchases) == "table" and next(purchases) ~= nil or false,
    }
    if type(purchases) ~= "table" then
        result.invalid = true
        result.complete, result.live = false, false
        return result
    end
    available = available or catalog()
    local cache = priceCache(false)
    for itemID, quantity in pairs(purchases) do
        if not finiteNumber(itemID) or itemID < 1 or itemID ~= math.floor(itemID)
            or not finiteNumber(quantity) or quantity < 0 or quantity ~= math.floor(quantity) then
            result.invalid = true
            result.complete, result.live = false, false
        elseif quantity > 0 then
            local entry = available[itemID]
            local price = entry and entry.info or cache[itemID]
            -- A saved price that is not a record (edited or damaged file) is no price.
            if type(price) ~= "table" then price = nil end
            if not entry then result.live = false end
            if not entry or not validInfo(entry.info) then result.unavailable[itemID] = true end
            if not pricedInfo(price) then
                result.missingPrices[itemID] = true
                result.complete = false
            else
                local bundles = math.ceil(quantity / price.stackCount)
                local split = entry and entry.offers and priceOffers(entry, quantity)
                local purchased = split and split.quantity or bundles * price.stackCount
                if split then result.offers[itemID] = split end
                result.purchaseQuantities[itemID] = purchased
                result.totalCost = result.totalCost + (split and split.cost or price.price * bundles)
                if purchased > quantity then
                    result.surplus[itemID] = purchased - quantity
                    result.hasSurplus = true
                end
                if not split and entry and finiteNumber(entry.info.numAvailable) and entry.info.numAvailable >= 0
                    and entry.info.numAvailable < purchased then result.insufficientStock[itemID] = true end
            end
        end
    end
    if not finiteNumber(result.totalCost) then
        result.totalCost, result.complete, result.invalid = 0, false, true
    end
    result.affordable = result.complete and moneyKnown and result.totalCost <= result.money
    result.shortfall = math.max(0, result.totalCost - result.money)
    result.canBuy = opened and not result.unconfirmed and not result.invalid and result.complete and result.live and result.affordable
        and not next(result.unavailable) and not next(result.insufficientStock)
    if result.canBuy then
        for id in pairs(result.purchaseQuantities) do
            local count = itemCount(id)
            if not finiteNumber(count) or count < 0 then result.inventoryUnknown, result.canBuy = true, false; break end
        end
        if result.canBuy then
            local read, fits, unknown = pcall(basketFits, result.purchaseQuantities, fresh)
            if not read or unknown then result.inventoryUnknown, result.canBuy = true, false
            elseif not fits then result.insufficientSpace, result.canBuy = true, false end
        end
    end
    if result.canBuy and recentSpaceRefusal(result.purchaseQuantities) then
        result.canBuy, result.nativeReason = false, L.VERIFY_LAST_PURCHASE
    elseif result.canBuy and recipeDebt > 0 and result.totalCost > result.money - recipeDebt then
        result.canBuy, result.nativeReason = false, L.RECIPE_DEBIT_WAIT
    elseif result.canBuy and conflictsWithNative(result.purchaseQuantities, result.totalCost, result.money, fresh) then
        result.canBuy, result.nativeReason = false, retryNativeReason()
    end
    return result
end

function Merchant.Quote(purchases, fresh)
    return quoteBasket(purchases, nil, fresh)
end

-- A recipe can need supplies from several sellers. Return only this seller's
-- offered items for an explicit purchase phase, plus the untouched deficits
-- that must be bought elsewhere. Start remains strict about its given basket.
function Merchant.AvailablePurchases(purchases)
    local available = catalog()
    local fullQuote = quoteBasket(purchases, available)
    if fullQuote.invalid then return nil, fullQuote, {} end
    local basket, deferred = {}, {}
    for itemID, quantity in pairs(purchases) do
        if quantity > 0 then
            local entry = available[itemID]
            if entry and validInfo(entry.info) then basket[itemID] = quantity
            else deferred[itemID] = quantity end
        end
    end
    if not opened or not next(basket) then return nil, fullQuote, deferred end
    if not next(deferred) then return basket, fullQuote, deferred end
    -- Do not shrink a requested quantity to a vendor's limited stock. The live
    -- quote retains the usual stock, money, bundle and unconfirmed-order vetoes.
    return basket, quoteBasket(basket, available), deferred
end

function Merchant.QuoteReason(quote)
    if quote and quote.canBuy then return nil end
    if not opened then
        -- A timed-out order blocks every merchant until it is observed in bags,
        -- so a closed vendor must not hide it behind "open a merchant".
        if type(quote) == "table" and quote.unconfirmed and unconfirmedOrder then return L.PURCHASE_STILL_UNCONFIRMED end
        return L.MERCHANT_IS_CLOSED
    end
    if type(quote) ~= "table" then return L.INVALID_SHOPPING_LIST end
    if quote.invalid then return L.INVALID_SHOPPING_LIST end
    if quote.nativeReason then return quote.nativeReason end
    if quote.unconfirmed then
        return unconfirmedOrder and L.PURCHASE_STILL_UNCONFIRMED or L.PURCHASE_NOT_CONFIRMED
    end
    if not quote.live or next(quote.unavailable) then return L.MERCHANT_REAGENTS_UNAVAILABLE end
    if not quote.complete then return L.PURCHASE_PRICES_UNKNOWN end
    if next(quote.insufficientStock) then return L.MERCHANT_STOCK_INSUFFICIENT end
    if not quote.affordable then return L.PURCHASE_MONEY_INSUFFICIENT end
    if quote.inventoryUnknown then return L.INVENTORY_UNAVAILABLE end
    if quote.insufficientSpace then return L.PURCHASE_BAG_SPACE_INSUFFICIENT end
end

-- Merchant basket ----------------------------------------------------------
-- The player chooses offers and quantities in OBJECTS. An offer is identified
-- by item, pack price and pack size: every quote and every send finds its
-- current merchant index again, so a reordered or filtered list cannot make
-- the basket buy another line, and a changed price or pack is another offer.

local function wholeID(value)
    return finiteNumber(value) and value >= 1 and value == math.floor(value)
end

local function cleanText(value)
    if type(value) ~= "string" or (issecretvalue and issecretvalue(value)) or value == "" then return nil end
    return value
end

-- The character's own movement: IsPlayerMoving, and its speed for what the
-- movement events may miss (autorun started before a click).
local function playerMoving()
    if IsPlayerMoving then
        local ok, value = pcall(IsPlayerMoving)
        if ok and (issecretvalue and issecretvalue(value)) then return true end
        if ok and value == true then return true end
    end
    -- A speed the client hides (restricted unit stats) is no reading: then
    -- IsPlayerMoving and PLAYER_STARTED_MOVING decide alone.
    if GetUnitSpeed then
        local ok, speed = pcall(GetUnitSpeed, "player")
        if ok and finiteNumber(speed) and speed > 0 then return true end
    end
    return false
end
Merchant.PlayerMoving = playerMoving

function Merchant.MoneyText(copper)
    copper = finiteNumber(copper) and math.max(0, math.floor(copper)) or 0
    if GetMoneyString then
        local ok, text = pcall(GetMoneyString, copper, true)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return L.MONEY_AMOUNT:format(math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100)
end

local function highPriceCost()
    if finiteNumber(MERCHANT_HIGH_PRICE_COST) and MERCHANT_HIGH_PRICE_COST > 0 then return MERCHANT_HIGH_PRICE_COST end
    return HIGH_PRICE_COST
end

-- A coin offer has an identity even when it cannot be bought right now.
local function coinOffer(info)
    return type(info) == "table" and not info.hasExtendedCost and not info.currencyID and not info.spellID
        and finiteNumber(info.price) and info.price > 0 and info.price == math.floor(info.price)
        and finiteNumber(info.stackCount) and info.stackCount >= 1 and info.stackCount == math.floor(info.stackCount)
end

local function offerProblem(info)
    if type(info) ~= "table" then return "unknown" end
    if info.hasExtendedCost or info.currencyID then return "tokens" end
    if info.spellID then return "special" end
    if not coinOffer(info) then return "noPrice" end
    if not finiteNumber(info.numAvailable) or (info.numAvailable ~= -1 and info.numAvailable < 0) then return "unknown" end
    if info.isPurchasable ~= true then return "notPurchasable" end
    if info.numAvailable == 0 then return "soldOut" end
    if info.price >= highPriceCost() then return "highCost" end
end

-- Purchases the bag count cannot confirm: an heirloom goes to the collection,
-- a décor item to the housing storage. Their lot would always look lost.
local function untrackedItem(itemID)
    local function yes(api, ...)
        if type(api) ~= "function" then return false end
        local ok, value = pcall(api, ...)
        return ok and value == true and not (issecretvalue and issecretvalue(value))
    end
    if C_Heirloom and yes(C_Heirloom.IsItemHeirloom, itemID) then return true end
    if C_Item and yes(C_Item.IsDecorItem, itemID) then return true end
    local housing = Enum and Enum.ItemClass and Enum.ItemClass.Housing
    if housing ~= nil and C_Item and C_Item.GetItemInfoInstant then
        local ok, _, _, _, _, _, classID = pcall(C_Item.GetItemInfoInstant, itemID)
        if ok and classID == housing then return true end
    end
    return false
end

function Merchant.OfferProblemText(problem)
    if problem == "ambiguous" then return L.BASKET_OFFER_AMBIGUOUS end
    if problem == "untracked" then return L.BASKET_OFFER_UNTRACKED end
    if problem == "tokens" then return L.BASKET_OFFER_TOKENS end
    if problem == "special" then return L.BASKET_OFFER_SPECIAL end
    if problem == "noPrice" then return L.BASKET_OFFER_NO_PRICE end
    if problem == "notPurchasable" then return L.BASKET_OFFER_NOT_PURCHASABLE end
    if problem == "soldOut" then return L.BASKET_OFFER_SOLD_OUT end
    if problem == "highCost" then return L.BASKET_OFFER_HIGH_COST end
    return L.BASKET_OFFER_UNKNOWN
end

-- Objects one BuyMerchantItem may carry for this offer: the native quantity
-- selector's maximum, in whole packs, never less than one pack.
local function perOrderMaximum(index, stackCount)
    local maxStack = GetMerchantItemMaxStack and GetMerchantItemMaxStack(index)
    if not finiteNumber(maxStack) or maxStack < 1 then maxStack = stackCount end
    return math.max(stackCount, math.floor(maxStack / stackCount) * stackCount)
end

-- Every merchant offer, all pages, in merchant order.
function Merchant.ListOffers()
    local offers = {}
    if not opened or not GetMerchantNumItems then return offers end
    local count = GetMerchantNumItems()
    if not finiteNumber(count) or count < 0 then return offers end
    for index = 1, math.min(math.floor(count), 1000) do
        local itemID, info = itemIDAt(index), itemInfo(index)
        local offer = {index = index}
        if wholeID(itemID) then offer.itemID = itemID end
        if type(info) == "table" then
            offer.name = cleanText(info.name)
            if not (issecretvalue and issecretvalue(info.texture)) then offer.texture = info.texture end
            if finiteNumber(info.numAvailable) then offer.numAvailable = info.numAvailable end
        end
        if offer.itemID then offer.problem = offerProblem(info) else offer.problem = "unknown" end
        if offer.itemID and coinOffer(info) then
            offer.price, offer.stackCount = info.price, info.stackCount
            offer.key = offer.itemID .. ":" .. info.price .. ":" .. info.stackCount
            offer.maxPerOrder = perOrderMaximum(index, info.stackCount)
            if not offer.problem and untrackedItem(offer.itemID) then offer.problem, offer.key = "untracked", nil end
        end
        offers[#offers + 1] = offer
    end
    -- Two indexes with the same item, price and pack could be told apart by
    -- nothing the basket shows: both are left to the native window.
    local seen = {}
    for _, offer in ipairs(offers) do
        if offer.key then seen[offer.key] = (seen[offer.key] or 0) + 1 end
    end
    for _, offer in ipairs(offers) do
        if offer.key and seen[offer.key] > 1 then offer.problem, offer.key = "ambiguous", nil end
    end
    return offers
end

-- Offers that may be this item, of any kind, pack, price or state: keyed or
-- not (identical duplicates, tokens, sold out), plus any offer whose item is
-- not known yet. A price change is followed only where this count is 1.
local function sameItemOffers(offers, itemID)
    local count = 0
    for _, offer in ipairs(offers) do
        if offer.itemID == itemID or offer.itemID == nil then count = count + 1 end
    end
    return count
end

-- Only an explicit false is a refusal, as for recipe purchases.
local function merchantRefuses(index)
    if not CanAffordMerchantItem then return false end
    local ok, answer = pcall(CanAffordMerchantItem, index)
    return ok and answer == false
end

local function offersByKey(offers)
    local byKey = {}
    for _, offer in ipairs(offers) do
        if offer.key then byKey[offer.key] = offer end
    end
    return byKey
end

-- A unique item may be owned once, or up to its limit category's count
-- (the client does not tell an equip limit apart: the stricter reading
-- refuses, with its reason, rather than let the server refuse a lot).
-- Basket items reporting the same limit category share that limit: their
-- owned and requested counts add up before the first spend. Items of the
-- category that the basket does not hold are not counted (no API lists them).
-- Calls block(reason) for each limit exceeded or whose owned count is unknown.
local function checkUniqueLimits(perItem, names, block)
    if not (C_Item and C_Item.GetItemUniquenessByID) then return end
    local groups, keys = {}, {}
    for itemID, quantity in pairs(perItem) do
        local ok, isUnique, _, limitCount, categoryID = pcall(C_Item.GetItemUniquenessByID, itemID)
        if ok and not (issecretvalue and issecretvalue(isUnique)) and isUnique == true then
            local limit = 1
            if finiteNumber(limitCount) and limitCount >= 1 and limitCount == math.floor(limitCount) then limit = limitCount end
            local owned
            if C_Item.GetItemCount then
                local read, count = pcall(C_Item.GetItemCount, itemID, true, false, false, false)
                if read and finiteNumber(count) and count >= 0 then owned = count end
            end
            local key = wholeID(categoryID) and ("category:" .. categoryID) or ("item:" .. itemID)
            local group = groups[key]
            if not group then
                group = {limit = limit, total = 0, names = {}}
                groups[key], keys[#keys + 1] = group, key
            end
            group.limit = math.min(group.limit, limit)
            if owned == nil then group.unknown = true else group.total = group.total + owned + quantity end
            group.names[#group.names + 1] = names[itemID]
        end
    end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local group = groups[key]
        if group.unknown or group.total > group.limit then
            if #group.names > 1 then
                table.sort(group.names)
                local names = table.concat(group.names, ", ")
                block(L.BASKET_UNIQUE_SHARED:format(names, group.limit), "offer", names)
            elseif group.limit == 1 then
                block(L.BASKET_UNIQUE:format(group.names[1]), "offer", group.names[1])
            else
                block(L.BASKET_UNIQUE_LIMIT:format(group.names[1], group.limit), "offer", group.names[1])
            end
        end
    end
end

local function itemLabel(offer, itemID, key)
    if offer and offer.name then return offer.name end
    if ns.ItemName and itemID then return ns.ItemName(itemID) end
    return tostring(key)
end

-- request: offer key -> objects. Costs are in copper. canBuy is false with
-- the first blocking reason; newSlots is nil while the bag simulation waits
-- for information. running: the engine requotes the rest of its own order.
function Merchant.QuoteBasket(request, fresh, running)
    local quote = {lines = {}, totalCost = 0, count = 0, canBuy = false, slotsPending = true}
    local function block(reason, kind, value, count)
        if quote.reason then return end
        quote.reason = reason
        -- Only a running order can end in a report. Retain its original
        -- figures so a later language switch can reformat the explanation.
        if running and kind then quote.history = {kind = kind, value = value, count = count} end
    end
    if not opened then block(L.MERCHANT_IS_CLOSED); return quote end
    if type(request) ~= "table" then quote.invalid = true; block(L.INVALID_SHOPPING_LIST); return quote end
    -- Engine locks first: they hold whatever the basket contains. The lot to
    -- check is named with its amount, also when restored after /reload.
    if unconfirmedOrder then
        local lot = unconfirmedOrder
        local name = ns.ItemName and ns.ItemName(lot.itemID) or L.ITEM_FALLBACK:format(tostring(lot.itemID))
        quote.lock = L.BASKET_LOCKED_LOT:format(lot.quantity, name, Merchant.MoneyText(lot.cost))
    elseif purchaseUnconfirmed then quote.lock = L.BASKET_REOPEN
    elseif pending then quote.lock = L.VERIFY_LAST_PURCHASE
    elseif active and not running then quote.lock = L.BASKET_BUSY end
    if quote.lock then block(quote.lock) end
    local byKey = offersByKey(Merchant.ListOffers())
    local keys = {}
    for key, quantity in pairs(request) do
        if type(key) ~= "string" or not finiteNumber(quantity) or quantity < 0 or quantity ~= math.floor(quantity) then
            quote.invalid = true
        elseif quantity > 0 then
            keys[#keys + 1] = key
        end
    end
    if quote.invalid then block(L.INVALID_SHOPPING_LIST) end
    table.sort(keys, function(a, b)
        local left, right = byKey[a], byKey[b]
        if left and right and left.index ~= right.index then return left.index < right.index end
        if (left ~= nil) ~= (right ~= nil) then return left ~= nil end
        return a < b
    end)
    local perItem, names, refused = {}, {}, nil
    local money = GetMoney and GetMoney()
    for _, key in ipairs(keys) do
        local quantity, offer = request[key], byKey[key]
        local line = {key = key, quantity = quantity, offer = offer}
        quote.lines[key] = line
        quote.count = quote.count + 1
        local itemID = offer and offer.itemID or tonumber(key:match("^(%d+):"))
        local name = itemLabel(offer, itemID, key)
        if not offer then
            line.problem = "gone"
            block(L.BASKET_OFFER_GONE:format(name), "offer", name)
        else
            local stack = offer.stackCount
            if quantity % stack ~= 0 then
                line.problem = "pack"
                local lower = math.floor(quantity / stack) * stack
                block(lower == 0 and L.BASKET_SOLD_BY_ONE_CHOICE:format(name, stack, stack)
                    or L.BASKET_SOLD_BY:format(name, stack, lower, lower + stack), "offer", name)
            else
                line.packs = quantity / stack
                line.cost = line.packs * offer.price
                quote.totalCost = quote.totalCost + line.cost
                perItem[offer.itemID] = (perItem[offer.itemID] or 0) + quantity
                names[offer.itemID] = name
            end
            if offer.problem then
                line.problem = offer.problem
                block(L.BASKET_OFFER_LINE:format(name, Merchant.OfferProblemText(offer.problem)), "offer", name)
            elseif offer.numAvailable ~= -1 and offer.numAvailable < quantity then
                line.problem = "stock"
                block(L.BASKET_STOCK_LOW:format(name, offer.numAvailable), "stock", name, offer.numAvailable)
            elseif finiteNumber(money) and money >= offer.price and merchantRefuses(offer.index) then
                -- Coins for at least one pack, yet refused: not a lack of money.
                -- Named after the money check, so a real shortfall is told first.
                line.problem = "refused"
                refused = refused or name
            end
        end
    end
    for itemID in pairs(perItem) do
        local count = itemCount(itemID)
        if not finiteNumber(count) or count < 0 then block(L.INVENTORY_UNAVAILABLE) end
    end
    if recentSpaceRefusal(perItem) then block(L.VERIFY_LAST_PURCHASE) end
    checkUniqueLimits(perItem, names, block)
    if not finiteNumber(quote.totalCost) then
        quote.totalCost, quote.invalid = 0, true
        block(L.INVALID_SHOPPING_LIST)
    end
    if finiteNumber(money) and money >= 0 then
        quote.money = math.floor(money)
        if quote.totalCost > quote.money then
            local short = quote.totalCost - quote.money
            block(L.BASKET_MONEY_SHORT:format(Merchant.MoneyText(short)), "money", short)
        elseif recipeDebt > 0 and quote.totalCost > 0 and quote.totalCost > quote.money - recipeDebt then
            block(L.RECIPE_DEBIT_WAIT)
        end
    else
        block(L.INVENTORY_UNAVAILABLE)
    end
    if refused then block(L.BASKET_MERCHANT_REFUSED:format(refused), "offer", refused) end
    local read, fits, unknown, newSlots, noContainerAPI, usable = pcall(bagPlan, perItem, fresh, true)
    if not read or unknown or noContainerAPI or not finiteNumber(newSlots) then
        block(L.BASKET_SPACE_PENDING)
    else
        quote.slotsPending, quote.newSlots = false, newSlots
        -- Shown beside the slots the basket needs; red when they do not fit.
        quote.freeSlots, quote.slotsShort = finiteNumber(usable) and usable or nil, not fits
        if not fits then block(newSlots == 1 and L.BASKET_SPACE_SHORT_ONE or L.BASKET_SPACE_SHORT:format(newSlots), "space", newSlots) end
    end
    if quote.count == 0 then block(L.BASKET_EMPTY) end
    quote.canBuy = quote.reason == nil
    return quote
end

-- What the player saw must still be what the click would buy.
local function sameBasketQuote(shown, fresh)
    if type(shown) ~= "table" or type(shown.lines) ~= "table" then return false end
    if shown.totalCost ~= fresh.totalCost or shown.newSlots ~= fresh.newSlots or shown.count ~= fresh.count then
        return false
    end
    for key, line in pairs(fresh.lines) do
        local old = shown.lines[key]
        if type(old) ~= "table" or old.quantity ~= line.quantity or old.cost ~= line.cost then return false end
    end
    return true
end

function Merchant.Visit() return visit end
-- Purchases made outside the engine whose objects and payment have not both
-- been seen: nil, "pending" while one may still be travelling, "late" once
-- every one has waited ACK_TIMEOUT (only /cab reconcile lifts it then).
function Merchant.NativePurchaseState(now)
    if not natives[1] then return nil end
    now = now or clock()
    for _, n in ipairs(natives) do
        if now - n.at < ACK_TIMEOUT then return "pending" end
    end
    return "late"
end
function Merchant.NativePurchasePending() return natives[1] ~= nil end
local function nativeReason()
    return Merchant.NativePurchaseState() == "late" and L.BASKET_NATIVE_LATE or L.BASKET_NATIVE_PENDING
end
Merchant.NativePurchaseReason = function() return natives[1] and nativeReason() or nil end

-- Orders the player released with /cab reconcile: the outside purchases
-- noted after them stop waiting for what those orders never showed - their
-- objects if the bags do not hold them, their copper if it was not seen
-- paid - and so do those noted after these (each waited behind the
-- previous). What a released order did show stays counted: it is not the
-- later purchases' own. An order arrives whole or not at all (a basket lot,
-- an outside purchase alike): one whose target is not in the bags takes off
-- its whole share. The bags and the balance also hold the effects of the
-- purchases noted after it, so a partial figure would keep those waiting.
-- A confirmation of outside purchases lists all those kept when it opens; a
-- lot's confirmation names the lot only. In both, an outside purchase noted
-- while it is shown, and still kept at the acceptance, makes it stale
-- (RequestReconciliation): nothing is released.
local function releaseFromChains(released)
    local units, copper = {}, {}
    -- released: oldest first. A released order that did not show its
    -- objects (or copper) takes off only its own share, plus what it took
    -- over from a released order before it.
    for _, order in ipairs(released) do
        local inheritedUnits = order.aheadBy and units[order.aheadBy]
            and math.min(units[order.aheadBy], finiteNumber(order.aheadExtra) and order.aheadExtra or 0) or 0
        local inheritedCopper = order.owedBy and copper[order.owedBy]
            and math.min(copper[order.owedBy], finiteNumber(order.owedAmount) and order.owedAmount or 0) or 0
        local count = order.itemID ~= nil and finiteNumber(order.expected) and itemCount(order.itemID) or nil
        -- Its target (what came before it included) is in the bags: nothing
        -- is missing ahead of the purchases noted after it.
        if finiteNumber(count) and count >= orderTarget(order) then
            units[order] = nil
        else
            units[order] = (finiteNumber(order.quantity) and order.quantity or 0) + inheritedUnits
        end
        local need = order.native and order.required or order.cost
        if finiteNumber(need) and finiteNumber(order.debited) and order.debited >= need then
            copper[order] = nil
        else
            copper[order] = (finiteNumber(order.cost) and order.cost or 0) + inheritedCopper
        end
    end
    for _, n in ipairs(natives) do
        local du = n.aheadBy and units[n.aheadBy]
        if du and finiteNumber(n.aheadExtra) and n.aheadExtra > 0 then
            local d = math.min(du, n.aheadExtra)
            n.expected, n.aheadExtra, units[n] = n.expected - d, n.aheadExtra - d, d
        end
        local dc = n.owedBy and copper[n.owedBy]
        if dc and finiteNumber(n.required) and finiteNumber(n.owedAmount) and n.owedAmount > 0 then
            local d = math.min(dc, n.owedAmount)
            n.required, n.owedAmount, copper[n] = n.required - d, n.owedAmount - d, d
        end
    end
end
function Merchant.IsBasketActive() return active and orderKind == "basket" end
-- A late delivery reconciled the timed-out lot, but this visit stays
-- disarmed until the merchant is reopened (see reconcileUnconfirmedOrder).
function Merchant.HasVisitLock() return purchaseUnconfirmed and unconfirmedOrder == nil end

-- Arms a basket order from the displayed quote. Nothing is sent here: the
-- first lot leaves on the next Tick, after a fresh check.
function Merchant.StartBasket(request, shown, listener)
    if not opened then return false, L.MERCHANT_IS_CLOSED end
    if pending then return false, L.VERIFY_LAST_PURCHASE end
    if natives[1] then return false, nativeReason() end
    if active then return false, L.BASKET_BUSY end
    if InCombatLockdown and InCombatLockdown() then return false, L.BASKET_COMBAT end
    if playerMoving() then return false, L.BASKET_MOVING end
    local quote = Merchant.QuoteBasket(request, true)
    if not quote.canBuy then return false, quote.reason or L.PURCHASES_CANNOT_START, quote end
    if not sameBasketQuote(shown, quote) then return false, L.BASKET_QUOTE_CHANGED, quote end
    local order = {lines = {}, accepted = quote.totalCost, spent = 0, confirmedCost = 0, uncertainCost = 0,
        sent = 0, listener = listener}
    local keys = {}
    local amounts = {}
    for key, line in pairs(quote.lines) do
        keys[#keys + 1] = key
        local id = line.offer.itemID
        amounts[id] = (amounts[id] or 0) + line.quantity
    end
    local ok, priority = pcall(slotPriorities, amounts)
    if not ok then priority = {} end
    table.sort(keys, function(a, b)
        local x, y = priority[quote.lines[a].offer.itemID] or 0, priority[quote.lines[b].offer.itemID] or 0
        if x ~= y then return x < y end
        local left, right = quote.lines[a].offer.index, quote.lines[b].offer.index
        if left ~= right then return left < right end
        return a < b
    end)
    local offers = Merchant.ListOffers()
    for _, key in ipairs(keys) do
        local line = quote.lines[key]
        local offer = line.offer
        order.lines[#order.lines + 1] = {key = key, itemID = offer.itemID, name = offer.name,
            stackCount = offer.stackCount, price = offer.price, requested = line.quantity, index = offer.index,
            soleOffer = sameItemOffers(offers, offer.itemID) == 1,
            confirmed = 0, inflight = 0, uncertain = 0, released = 0}
    end
    basketOrder, orderKind = order, "basket"
    queue, cursor = {}, 1
    active = true
    return true, nil, quote, order
end

-- Ends the running basket order. A lot already sent stays pending and is
-- still settled by delivery or timeout; it is reported to the listener.
local function endBasket(reason, history)
    local order = basketOrder
    active, queue, cursor = false, {}, 1
    basketOrder = nil
    if not order then return false end
    order.stopReason = reason
    tell(order, "halted", reason, history)
    return true
end

local function finishBasket()
    local order = basketOrder
    active, queue, cursor = false, {}, 1
    basketOrder = nil
    if order then
        order.finished = true
        tell(order, "finished")
    end
end

-- The merchant index an order line last used still sells the same item and
-- pack at another price: name the change, and let the controller offer the
-- rest at the price now displayed (a new click is still needed).
-- Only when the chosen offer was, and still is, the merchant's single offer
-- of that item, counting identical duplicates, other packs, other currencies
-- and offers still loading: another offer moving into its index is not it.
local function priceChange(order, quote)
    local offers
    for _, line in ipairs(order.lines) do
        local entry = quote.lines[line.key]
        if entry and entry.problem == "gone" and line.index and line.soleOffer then
            offers = offers or Merchant.ListOffers()
            local current = offers[line.index]
            if current and current.key and current.itemID == line.itemID and current.stackCount == line.stackCount
                and current.price ~= line.price and sameItemOffers(offers, line.itemID) == 1 then
                line.replacementKey = current.key
                local name = itemLabel(current, line.itemID, line.key)
                return L.BASKET_PRICE_CHANGED:format(name, Merchant.MoneyText(line.price), Merchant.MoneyText(current.price)),
                    {kind = "price", value = name, old = line.price, new = current.price}
            end
        end
    end
end

local function basketTick(now)
    local order = basketOrder
    if not order then active = false; return end
    -- Inventory reads can run a hook that stops the order, possibly followed
    -- by another explicit order. The original tick must not spend either one.
    local function revoked()
        return basketOrder ~= order or not opened or not active or pending ~= nil
    end
    if InCombatLockdown and InCombatLockdown() then endBasket(L.PURCHASES_STOPPED_COMBAT); return end
    -- PLAYER_STARTED_MOVING normally stops the order first; this read
    -- covers a missed event before any new spend.
    if playerMoving() then endBasket(nil); return end
    -- The controller's own checks before each new lot (a text field holding
    -- the keyboard, a native purchase being prepared). A refusal or an error
    -- stops the order; a guard that stopped it itself leaves nothing to send.
    local guard = type(order.listener) == "table" and order.listener.guard
    if type(guard) == "function" then
        local ok, allowed, reason = pcall(guard, order)
        if revoked() then return end
        -- An error is a stop with the generic reason; a refusal gives its own (or none).
        if not ok then endBasket(L.BASKET_QUOTE_CHANGED); return end
        if not allowed then endBasket(reason); return end
    end
    local request, line = {}, nil
    for _, entry in ipairs(order.lines) do
        local left = entry.requested - entry.confirmed - entry.inflight - entry.uncertain - entry.released
        if left > 0 then
            request[entry.key] = left
            line = line or entry
        end
    end
    if not line then finishBasket(); return end
    -- The rest of the order, priced again from a fresh merchant and bag
    -- reading: a vanished offer, a new price or pack, short stock, money or
    -- room stops here with the partial report.
    local quote = Merchant.QuoteBasket(request, true, true)
    if revoked() then return end
    if not quote.canBuy then
        local changed, history = priceChange(order, quote)
        if not revoked() then endBasket(changed or quote.reason, history or quote.history) end
        return
    end
    if quote.totalCost > order.accepted - order.spent then endBasket(L.BASKET_QUOTE_CHANGED); return end
    local offer = quote.lines[line.key] and quote.lines[line.key].offer
    if not offer then endBasket(L.BASKET_QUOTE_CHANGED); return end
    local index, stack = offer.index, offer.stackCount
    local quantity = math.min(request[line.key], perOrderMaximum(index, stack))
    if revoked() then return end
    if offer.numAvailable and offer.numAvailable > 0 then quantity = math.min(quantity, offer.numAvailable) end
    quantity = math.floor(quantity / stack) * stack
    if quantity <= 0 then
        local name, count = itemLabel(offer, line.itemID, line.key), offer.numAvailable or 0
        endBasket(L.BASKET_STOCK_LOW:format(name, count), {kind = "stock", value = name, count = count})
        return
    end
    local roundedCost
    quantity, roundedCost = planLot(line.itemID, stack, offer.price, quantity)
    local price = offer.price * quantity / stack
    local cash = GetMoney and GetMoney()
    if revoked() then return end
    if not finiteNumber(cash) or cash < price then
        local short = price - (finiteNumber(cash) and cash or 0)
        endBasket(L.BASKET_MONEY_SHORT:format(Merchant.MoneyText(short)), {kind = "money", value = short})
        return
    end
    if not BuyMerchantItem then endBasket(L.PURCHASE_API_UNAVAILABLE); return end
    local before = itemCount(line.itemID)
    if revoked() then return end
    if not finiteNumber(before) or before < 0 then endBasket(L.INVENTORY_UNAVAILABLE); return end
    -- Its payment is watched from the balance read here (lotPaid).
    accountRecipes(cash)
    if quote.totalCost > cash - recipeDebt then endBasket(L.RECIPE_DEBIT_WAIT); return end
    if (spaceRecheck[line.itemID] or 0) > clock() then endBasket(L.VERIFY_LAST_PURCHASE); return end
    pending = {itemID = line.itemID, expected = before + quantity, quantity = quantity, cost = price, recipeReserve = recipeDebt,
        roundedCost = roundedCost, serial = nativeSerial,
        deadline = now + ACK_TIMEOUT, owner = "basket", order = order, line = line, baseline = before, low = before,
        needsPayment = true, lastMoney = cash, debited = 0}
    line.index = index
    rememberOrder(pending)
    -- Reserve the lot at once: an ambiguous client failure keeps it pending
    -- and never frees the money or the quantity it may have bought.
    line.inflight = line.inflight + quantity
    order.spent = order.spent + price
    order.sent = order.sent + 1
    ownCall = true
    local ok, result = pcall(BuyMerchantItem, index, quantity)
    ownCall = false
    if not ok or result == false then endBasket(L.PURCHASE_REFUSED) end
end

-- Only discover unlimited, ordinary, inexpensive items. The caller must
-- intersect this set with actual recipe reagents before storing it.
function Merchant.Scan()
    local vendors = {}
    local available = catalog()
    if opened then rememberPrices(available) end
    for itemID, entry in pairs(available) do
        for _, offer in ipairs(entry.offers or {entry}) do
            local info = offer.info
            if validInfo(info) and info.numAvailable == -1 and info.price / info.stackCount <= Merchant.AUTO_LEARN_MAX_UNIT_PRICE then
                vendors[itemID] = true
                break
            end
        end
    end
    return vendors
end

local function halt(message)
    active, queue, cursor = false, {}, 1
    notify(message, true)
end

function Merchant.IsOpen() return opened end
function Merchant.IsBusy() return active or pending ~= nil end
-- One sent order still awaits its acknowledgment (it may be preserved after Close).
function Merchant.HasPending() return pending ~= nil end
-- A timed-out order that was never reconciled by the expected bag count.
function Merchant.HasUnconfirmedOrder() return unconfirmedOrder ~= nil end
-- Whether the last armed phase sent at least one order.
function Merchant.PhaseOrdered() return phaseOrders > 0 end
function Merchant.GetStatus() return status end

local function itemName(itemID)
    return ns.ItemName and ns.ItemName(itemID) or L.ITEM_FALLBACK:format(tostring(itemID))
end

local function reconciliationText(request)
    if request.debt then return L.RECIPE_DEBIT_PROMPT:format(Merchant.MoneyText(request.debt)) end
    if request.natives then
        local parts = {}
        for _, n in ipairs(request.natives) do
            parts[#parts + 1] = n.itemID and ("%d × %s"):format(n.quantity, itemName(n.itemID)) or L.UNKNOWN_PURCHASE_ITEM
        end
        return L.NATIVE_RECONCILE_PROMPT:format(table.concat(parts, ", "))
    end
    local order = request.order
    local cost = L.MONEY_AMOUNT:format(math.floor(order.cost/10000),math.floor(order.cost/100)%100,order.cost%100)
    return L.PURCHASE_RECONCILE_PROMPT:format(order.quantity,itemName(order.itemID),cost)
end

-- A user who checked a missing delivery can unlock a fresh quote. The
-- confirmation releases only this specific order (or, without one, the
-- outside purchases all seen late) and never starts a purchase.
function Merchant.RequestReconciliation()
    accountRecipes(GetMoney and GetMoney())
    reconcileUnconfirmedOrder()
    local order = unconfirmedOrder
    -- Every outcome answers the command: a current lock first, then an order
    -- in flight, a delivery awaiting the merchant reopening, or nothing to do.
    local function nothingToReconcile()
        if ns.Print then ns.Print(unconfirmedOrder and L.PURCHASE_STILL_UNCONFIRMED or (pending and L.VERIFY_LAST_PURCHASE)
            or (purchaseUnconfirmed and L.PURCHASE_NOT_CONFIRMED) or L.NO_UNCONFIRMED_PURCHASE) end
    end
    local request
    if order then
        request = {order = order}
    elseif recipeDebt > 0 and not pending and not active and not purchaseUnconfirmed and not natives[1] then
        if clock() < debtReviewAt then
            if ns.Print then ns.Print(L.VERIFY_LAST_PURCHASE) end
            return false
        end
        request = {debt = recipeDebt, serial = recipeSerial, nativeSerial = nativeSerial}
    else
        local nativeState = Merchant.NativePurchaseState()
        if nativeState == "pending" then
            -- One may still be travelling: nothing is lifted before ACK_TIMEOUT.
            if ns.Print then ns.Print(L.NATIVE_PENDING_RETRY) end
            return false
        elseif nativeState ~= "late" then
            nothingToReconcile()
            return false
        end
        local list = {}
        for _, n in ipairs(natives) do list[#list + 1] = n end
        request = {natives = list}
    end
    -- The outside purchases known when the confirmation opens: one noted
    -- while it is shown, and still kept at the acceptance, makes it stale (its
    -- objects or copper could be taken for those of the released orders).
    request.known = {}
    for _, n in ipairs(natives) do request.known[n] = true end
    if not StaticPopupDialogs or not StaticPopup_Show then
        if ns.Print then ns.Print(L.RECONCILE_UNAVAILABLE) end
        return false
    end
    local function close(_, context)
        if context == reconciliationContext then reconciliationContext = nil end
    end
    if reconciliationContext and StaticPopup_Hide then StaticPopup_Hide(RECONCILE_POPUP, reconciliationContext) end
    reconciliationContext = request
    StaticPopupDialogs[RECONCILE_POPUP] = StaticPopupDialogs[RECONCILE_POPUP] or {
        text="%s", button1=ACCEPT or YES, button2=L.CANCEL, timeout=0, hideOnEscape=true, whileDead=true,
        OnCancel=close, OnHide=close,
        OnAccept=function(_, context)
            if not context or context ~= reconciliationContext then return end
            reconciliationContext = nil
            for _, n in ipairs(natives) do
                if not context.known[n] then
                    if ns.Print then ns.Print(L.RECONCILE_STALE) end
                    return
                end
            end
            if context.debt then
                local money = GetMoney and GetMoney()
                accountRecipes(money)
                if not finiteNumber(money) or pending or active or purchaseUnconfirmed or unconfirmedOrder
                    or natives[1] or nativeSerial ~= context.nativeSerial or recipeSerial ~= context.serial
                    or recipeDebt ~= context.debt then
                    if ns.Print then ns.Print(L.RECONCILE_STALE) end
                    return
                end
                recipeDebt = 0
                notify(L.PURCHASE_RECONCILED, true)
                if ns.Refresh then ns.Refresh() end
                if ns.Basket and ns.Basket.Refresh then ns.Basket.Refresh() end
                return
            end
            if context.natives then
                -- Only the outside purchases listed in this confirmation: one
                -- settled meanwhile is already gone. A newer one made it stale
                -- (above), so every kept purchase is listed here; the filter
                -- stays for a confirmation that would list only part of them.
                local listed, kept = {}, {}
                for _, n in ipairs(context.natives) do
                    listed[n] = true
                    if not n.outcome then n.outcome = "released" end
                    if lastNative and lastNative.order == n then lastNative.order, lastNative.outcome = nil, n.outcome end
                end
                for _, n in ipairs(natives) do if not listed[n] then kept[#kept + 1] = n end end
                if #kept == #natives then nothingToReconcile(); return end
                natives = kept
                releaseFromChains(context.natives)
                -- A reopening the merchant still owes keeps its own lock: say
                -- that rather than "lock lifted".
                notify(L.PURCHASE_RECONCILED, true)
                if purchaseUnconfirmed and ns.Print then ns.Print(L.BASKET_REOPEN) end
                if ns.Basket and ns.Basket.Refresh then ns.Basket.Refresh() end
                return
            end
            local expected = context.order
            -- Same delivery check as Merchant.Tick, before anything is lifted: a
            -- delivery already in the bags reconciles the order, whether or not
            -- its bag event was processed before this click.
            local locked = unconfirmedOrder
            reconcileUnconfirmedOrder()
            -- Keep purchaseUnconfirmed when the order was reconciled meanwhile:
            -- reopening the merchant remains the guard for that case.
            if expected ~= unconfirmedOrder then
                nothingToReconcile()
                if locked ~= unconfirmedOrder and ns.Refresh then ns.Refresh() end
                return
            end
            if active or pending then
                if ns.Print then ns.Print(L.PURCHASES_ALREADY_HANDLED) end
                return
            end
            local count = itemCount(expected.itemID)
            if not finiteNumber(count) or count < 0 or not GetMoney or not finiteNumber(GetMoney()) then
                notify(L.INVENTORY_UNAVAILABLE,true)
                return
            end
            unconfirmedOrder, purchaseUnconfirmed = nil, false
            if expected.recipeTracked then
                local released = math.min(expected.cost, recipeDebt)
                recipeDebt = recipeDebt - released
                for _, n in ipairs(natives) do n.recipeReserve = math.max(0, (n.recipeReserve or 0) - released) end
            end
            releaseFromChains({expected})
            rememberOrder(nil)
            notify(L.PURCHASE_RECONCILED,true)
            -- The basket counts this lot as not received: its remainder is
            -- offered again for the player to check and adjust.
            if expected.owner == "basket" then settleLot(expected, "released") end
            -- An outside purchase noted meanwhile may still wait (its own
            -- objects or price not seen): say so last, not "lifted" alone.
            if natives[1] and ns.Print then
                ns.Print(expected.owner == "basket" and nativeReason() or retryNativeReason())
            end
        end}
    StaticPopupDialogs[RECONCILE_POPUP].button2 = L.CANCEL
    if StaticPopup_Show(RECONCILE_POPUP,reconciliationText(request),nil,request) then return true end
    close(nil,request)
    if ns.Print then ns.Print(L.RECONCILE_UNAVAILABLE) end
    return false
end

if ns.Locale and ns.Locale.OnChanged then
    ns.Locale.OnChanged(function(translate)
        status = translate(status)
        if reconciliationContext and ns.Bank and ns.Bank.RefreshPopupText then
            ns.Bank.RefreshPopupText(RECONCILE_POPUP, reconciliationContext, reconciliationText(reconciliationContext),
                ACCEPT or YES, L.CANCEL)
        end
    end)
end

-- An outside purchase is over once its own effects are seen (see
-- noteNativePurchase): its objects, above the count every earlier order of
-- the same item still awaits, and its price, above the copper every earlier
-- order in its chain still owes. Independent orders share one wallet.
-- An unrelated payment matching the cost plus a matching gain is still
-- indistinguishable from delivery without an order ID.
-- Elapsed time never ends it: after ACK_TIMEOUT it is "late" and only
-- /cab reconcile (or /reload, which forgets it) lifts it.
local function nativeSettled(n)
    if not finiteNumber(n.required) or n.paymentConflict then return false end
    -- An heirloom or a décor item never reaches the bags (and is never in a
    -- basket): its price alone ends it.
    if n.moneyOnly then return finiteNumber(n.debited) and n.debited >= n.required end
    if n.itemID == nil then return false end
    local count = itemCount(n.itemID)
    if not finiteNumber(count) then return false end
    watchRoundedCount(n, count)
    if n.paymentConflict then return false end
    if count < n.low then n.low = count end
    local target = orderTarget(n)
    if count < target or not finiteNumber(n.debited) then return false end
    if n.roundedCost and n.debited == n.roundedCost and count == n.expected
        and n.serial == nativeSerial and not natives[2] and not pending and not unconfirmedOrder
        and recipeDebt == 0 then
        n.cost, n.required = n.roundedCost, n.roundedCost
    elseif n.pack then
        -- Another addon may request a fraction of a vendor pack. Until
        -- delivery we reserve the full pack. Match the count AND its price,
        -- never just any amount between the minimum and the reservation.
        local prefix = n.owedAmount or 0
        local paid = n.debited - prefix
        local delivered = count - target + n.quantity
        local charge
        if delivered == n.quantity then
            if not n.competing and paid == n.pack.low and paid > 0 then
                charge = paid
            elseif paid == n.pack.high or (n.competing and paid > n.pack.high) then
                charge = n.pack.high
            end
        elseif delivered >= n.pack.units and paid >= n.cost then
            charge = n.cost
        end
        if not charge or charge <= 0 then return false end
        -- watchNatives must deduct the price actually accounted for from
        -- other orders, including the rounding copper when shared.
        n.cost, n.required = charge, prefix + charge
    end
    return n.debited >= n.required
end

local function watchNatives(now)
    if not natives[1] then return end
    local money = GetMoney and GetMoney()
    for _, n in ipairs(natives) do observeMoney(n, money) end
    local kept, changed = {}, false
    for index, n in ipairs(natives) do
        if nativeSettled(n) then
            -- The same item already waits behind its own previous orders.
            -- Across other items share the wallet, not the item's queue.
            -- Spend the oldest eligible copper first: later orders cannot
            -- have seen payments made before they existed.
            if n.cost and n.cost > 0 then
                local after = math.max(0, n.debited - n.required)
                for j, other in ipairs(natives) do
                    if n.itemID ~= other.itemID and not other.outcome then
                        -- An outstanding same-item predecessor is losing this
                        -- debit as well. Protect only an already committed
                        -- prefix (settled natives, or a CAB basket lot).
                        local prefix = other.owedAmount or 0
                        local prior = other.owedBy
                        while prefix > 0 and prior and prior.native and not prior.outcome do
                            prefix = math.max(0, prefix - (prior.cost or 0))
                            prior = prior.owedBy
                        end
                        local shared = math.max(0, other.debited - prefix)
                        if j > index then shared = math.max(0, shared - after) end
                        other.debited = other.debited - math.min(n.cost, shared)
                    end
                end
            end
            n.outcome = "confirmed"
            if lastNative and lastNative.order == n then lastNative.order, lastNative.outcome = nil, n.outcome end
            changed = true
            -- It waited behind an awaited basket lot of the same item (its
            -- objects above that lot's, its copper above what that lot still
            -- owed): that lot's own objects and price are proven too - if it
            -- was the only outside purchase noted during that wait (a later
            -- one's objects and copper could fill a refused lot's share).
            local lot = n.aheadBy
            if lot and lot.foreignWhileAwaited and not lot.foreignUnnamed and lot.itemID == n.itemID
                and (lot.nativesNoted or 0) <= 1
                and (lot == pending or lot == unconfirmedOrder) and (n.owedBy == lot or n.chainPaid) then
                lot.foreignWhileAwaited = nil
                rememberOrder(lot)
            end
        else
            kept[#kept + 1] = n
            local late = now - n.at >= ACK_TIMEOUT
            if late ~= (n.late == true) then n.late, changed = late, true end
        end
    end
    natives = kept
    if changed then
        if ns.Refresh then ns.Refresh() end
        if ns.Basket and ns.Basket.Refresh then ns.Basket.Refresh() end
    end
end

-- The buyback list as it stands before any click on it: BuybackItem's
-- post-hook may run after the client moved the list (a following object
-- taking the bought one's place), so the hook reads this copy.
local function readBuyback()
    if not opened or not GetNumBuybackItems then buybackSeen = nil; return end
    local ok, total = pcall(GetNumBuybackItems)
    if not ok or not finiteNumber(total) or total < 0 then buybackSeen = nil; return end
    local entries = {}
    for index = 1, math.min(total, 24) do
        local link = GetBuybackItemLink and GetBuybackItemLink(index)
        local itemID = type(link) == "string" and not (issecretvalue and issecretvalue(link))
            and tonumber(link:match("item:(%d+)")) or nil
        local price, quantity
        if GetBuybackItemInfo then
            local _, _, p, q = GetBuybackItemInfo(index)
            price, quantity = p, q
        end
        entries[index] = {itemID = wholeID(itemID) and itemID or nil, quantity = quantity, price = price}
    end
    buybackSeen = entries
end

local function snapshotBags()
    if not opened or not C_Container then return end
    local ok, bags = pcall(readBagLayout, false)
    if ok then beforeBags = bags end
end

function Merchant.Open()
    if opened then return end -- duplicate MERCHANT_SHOW must not reset purchases
    opened, active = true, false
    visit = visit + 1
    priorBuyback, beforeBags, layoutAt = nil, nil, nil
    lastSeenMoney = GetMoney and GetMoney()
    moneyChangedAt = nil
    accountRecipes(lastSeenMoney)
    snapshotBags()
    readBuyback()
    Merchant.RestoreOrder()
    reconcileUnconfirmedOrder()
    purchaseUnconfirmed = unconfirmedOrder ~= nil
    queue, cursor, nextBuyAt = {}, 1, clock()
    rememberPrices(catalog())
    notify(pending and L.VERIFY_LAST_PURCHASE
        or (purchaseUnconfirmed and L.PURCHASE_STILL_UNCONFIRMED or L.MERCHANT_OPEN))
end

function Merchant.Close()
    -- The end of the visit is a stop for a basket order too.
    if active and orderKind == "basket" then endBasket(nil) end
    opened, active, queue, cursor = false, false, {}, 1
    -- Preserve one in-flight acknowledgment so closing/reopening cannot buy
    -- the same objects again while the first transaction reaches the bags.
    notify(pending and L.LAST_PURCHASE_PENDING or L.MERCHANT_CLOSED)
end

-- kind "recipe" or "basket" stops only an order of that kind; nil stops
-- whatever runs (combat, an explicit Cancel). A basket stop never rewrites
-- the recipe status that Core reads to retire a purchase phase.
function Merchant.Stop(kind, reason)
    if active and orderKind == "basket" then
        if kind ~= nil and kind ~= "basket" then return false end
        return endBasket(reason)
    end
    if kind == "basket" then return false end
    if kind ~= nil and not active and pending and pending.owner == "basket" then return false end
    active, queue, cursor = false, {}, 1
    notify(pending and L.STOP_REQUESTED_PENDING_PURCHASE or L.PURCHASES_STOPPED)
    return true
end

-- Only explicit creation actions start a fresh deficit. Passive events never
-- call Start, and a deliberate retry cannot replace an unacknowledged order.
-- guard (optional) is called before each new order; false stops the queue.
function Merchant.Start(purchases, approval, guard, displayedQuote)
    if not opened then return false, L.MERCHANT_IS_CLOSED end
    if pending or active then return false, L.PURCHASES_ALREADY_HANDLED end
    if guard ~= nil and type(guard) ~= "function" then return false, L.INVALID_SHOPPING_LIST end
    local quote = Merchant.Quote(purchases, true)
    if quote.nativeReason then return false, quote.nativeReason end
    local displayed = displayedQuote and copyApproval(displayedQuote)
    if displayedQuote and (not displayed or not withinApproval(displayed, quote)) then return false, L.ACTION_CHANGED end
    local approved = approval ~= nil and copyApproval(approval) or nil
    if (approval ~= nil and not approved) or not withinApproval(approved, quote) then
        return false, L.BANK_OVERRIDE_CHANGED
    end
    if not quote.canBuy then return false, Merchant.QuoteReason(quote) end
    -- The bag targets below follow later receipts, but a bag decrease after the
    -- click (sale, use, a late bank deposit) must not enlarge the basket shown.
    local shown = copyApproval(quote)
    if not shown then return false, L.INVALID_SHOPPING_LIST end
    local prepared = {}
    for itemID, quantity in pairs(purchases) do
        if quantity > 0 then
            local count = itemCount(itemID)
            if not finiteNumber(count) or count < 0 then return false, L.INVENTORY_UNAVAILABLE end
            prepared[#prepared + 1] = {
                itemID = itemID,
                requiredTarget = count + quantity,
            }
        end
    end
    local ok, priority = pcall(slotPriorities, quote.purchaseQuantities)
    if not ok then priority = {} end
    table.sort(prepared, function(a, b)
        local x, y = priority[a.itemID] or 0, priority[b.itemID] or 0
        if x ~= y then return x < y end
        return a.itemID < b.itemID
    end)
    queue, cursor = prepared, 1
    approvalBudget, phaseBudget, phaseGuard = approved, shown, guard
    phaseOrders = 0
    orderKind = "recipe"
    active = #queue > 0
    if not active then
        notify(L.NO_PURCHASES_NEEDED)
    else
        notify(L.PURCHASING_REAGENTS)
    end
    return true
end

function Merchant.Tick(now)
    now = now or clock()
    local money = GetMoney and GetMoney()
    accountRecipes(money)
    if finiteNumber(money) and money ~= lastSeenMoney then
        lastSeenMoney, moneyChangedAt = money, clock()
    end
    local expired
    for id, untilTime in pairs(spaceRecheck) do
        if now >= untilTime then spaceRecheck[id], expired = nil, true end
    end
    if expired then
        if ns.Refresh then ns.Refresh() end
        if ns.Basket and ns.Basket.Refresh then ns.Basket.Refresh() end
    end
    watchNatives(now)
    if opened and not beforeBags then snapshotBags() end
    readBuyback()
    reconcileUnconfirmedOrder()
    if pending then
        local count = itemCount(pending.itemID)
        if lotDelivered(pending, count) then
            local lot = pending
            pending = nil
            rememberOrder(nil)
            nextBuyAt = now + BUY_INTERVAL
            if lot.owner == "basket" then
                -- Counted for its own order line only, once.
                settleLot(lot, "confirmed")
            elseif not active then
                notify(opened and L.LAST_PURCHASE_CONFIRMED_REOPEN or L.LAST_PURCHASE_CONFIRMED)
            end
        elseif now >= pending.deadline then
            local lot = pending
            unconfirmedOrder = pending
            pending = nil
            purchaseUnconfirmed = true
            if lot.owner == "basket" then
                settleLot(lot, "uncertain")
                -- The basket's uncertain report already says why it stopped.
                if active and orderKind == "basket" and basketOrder == lot.order then
                    endBasket(nil)
                end
            else
                halt(L.PURCHASE_STILL_UNCONFIRMED)
            end
        end
        return
    end
    if not opened or not active or now < nextBuyAt then return end
    if orderKind == "basket" then basketTick(now); return end
    -- Capture the original queue before even the first bag read. Stop drops
    -- that queue, including the rest of a multi-item quote. The new state
    -- may be another active order by the time the read returns.
    local guardedQueue, guardedPhase = queue, phaseBudget
    local function revoked()
        return not opened or not active or pending ~= nil or queue ~= guardedQueue or phaseBudget ~= guardedPhase
    end
    if InCombatLockdown and InCombatLockdown() then halt(L.PURCHASES_STOPPED_COMBAT); return end
    if revoked() then return end
    -- A replacement merchant UI may hide Blizzard's frame while keeping the
    -- interaction open. MERCHANT_CLOSED, not frame visibility, ends the visit.
    -- Revalidate the whole remaining basket before every transaction. Changes
    -- to prices, cash, stock, or inventory may invalidate an earlier quote.
    local remainingBasket = {}
    for index = cursor, #queue do
        local request = queue[index]
        local count = itemCount(request.itemID)
        if revoked() then return end
        if not finiteNumber(count) or count < 0 then halt(L.INVENTORY_UNAVAILABLE); return end
        local needed = math.max(0, request.requiredTarget - count)
        if needed > 0 then remainingBasket[request.itemID] = needed end
    end
    -- One fresh catalog snapshot prices the whole basket and the transaction
    -- below consistently, including any changed merchant bundle sizes.
    local available = catalog()
    local quote = quoteBasket(remainingBasket, available, true)
    if revoked() then return end
    if not withinApproval(approvalBudget, quote) or not withinApproval(phaseBudget, quote) then
        halt(L.BANK_OVERRIDE_CHANGED); return
    end
    if not quote.canBuy then halt(Merchant.QuoteReason(quote)); return end
    while queue[cursor] do
        local request = queue[cursor]
        local count = itemCount(request.itemID)
        if revoked() then return end
        if not finiteNumber(count) then halt(L.INVENTORY_UNAVAILABLE); return end
        local remaining = request.requiredTarget - count
        if remaining <= 0 then
            cursor = cursor + 1
        else
            local split = quote.offers[request.itemID]
            local entry = split and split.offer or available[request.itemID]
            if not entry or not validInfo(entry.info) then halt(L.MERCHANT_REAGENT_SOLD_OUT); return end
            local info, index = entry.info, entry.index
            local rounded = split and split.firstQuantity or quote.purchaseQuantities[request.itemID]
            if not rounded or rounded <= 0 then halt(L.INVALID_SHOPPING_LIST); return end
            local maxStack = GetMerchantItemMaxStack and GetMerchantItemMaxStack(index) or info.stackCount
            if revoked() then return end
            if not finiteNumber(maxStack) or maxStack < 1 then maxStack = info.stackCount end
            local quantity = math.min(rounded, math.max(info.stackCount, maxStack))
            if info.numAvailable > 0 then quantity = math.min(quantity, info.numAvailable) end
            quantity = math.floor(quantity / info.stackCount) * info.stackCount
            if quantity <= 0 then halt(L.MERCHANT_STOCK_INSUFFICIENT); return end
            local roundedCost
            quantity, roundedCost = planLot(request.itemID, info.stackCount, info.price, quantity)
            local price = info.price * quantity / info.stackCount
            -- Match the native merchant UI: only an explicit false is a veto.
            -- An absent answer is not evidence of insufficient funds; the live
            -- basket and this transaction's copper price are checked separately.
            local cash = GetMoney and GetMoney()
            local unaffordable = not finiteNumber(cash) or cash < price or (CanAffordMerchantItem and CanAffordMerchantItem(index) == false)
            if revoked() then return end
            if unaffordable then
                halt(L.PURCHASE_MONEY_INSUFFICIENT)
                return
            end
            if not BuyMerchantItem then halt(L.PURCHASE_API_UNAVAILABLE); return end
            -- Last check before this order: what the caller learned since the
            -- click (bank supplies) may require its choice again. A refusal or an
            -- error stops the queue; only a new click may ask that question.
            if phaseGuard then
                local guardOK, allowed, reason = pcall(phaseGuard, remainingBasket, quote)
                -- A callback may synchronously close/cancel/rearm the phase.
                -- Its old transaction must not escape that cancellation.
                if revoked() then return end
                if not guardOK or not allowed then
                    halt(guardOK and reason or L.BANK_OVERRIDE_CHANGED); return
                end
            end
            -- A synchronous inventory hook may run during the project guard.
            -- A changed count requires a fresh plan; an unreadable count can
            -- never become the delivery baseline.
            local before = itemCount(request.itemID)
            -- A cast event or inventory hook can also revoke this phase in
            -- the last count read, after the project guard has returned.
            if revoked() then return end
            if not finiteNumber(before) or before < 0 then halt(L.INVENTORY_UNAVAILABLE); return end
            if before ~= count then return end
            -- Recheck after the project guard. Do not send against a quote
            -- invalidated while we were reading another order's inventory.
            local serial = nativeSerial
            if natives[1] or recipeDebt > 0 then
                cash = GetMoney and GetMoney()
                if revoked() then return end
                if not finiteNumber(cash) or quote.totalCost > cash - recipeDebt then
                    halt(L.RECIPE_DEBIT_WAIT)
                    return
                end
                if conflictsWithNative(quote.purchaseQuantities, quote.totalCost, cash, true) then
                    if not revoked() then halt(retryNativeReason()) end
                    return
                end
                if revoked() or serial ~= nativeSerial then return end
            end
            if recentSpaceRefusal(quote.purchaseQuantities) then halt(L.VERIFY_LAST_PURCHASE); return end
            reserveRecipe(price, cash)
            pending = {itemID=request.itemID, expected=count + quantity, quantity=quantity, cost=price,
                deadline=now + ACK_TIMEOUT, recipeTracked=true, roundedCost=roundedCost, serial=nativeSerial,
                checkRecipePayment=remaining > quantity or roundedCost ~= nil}
            if pending.checkRecipePayment then
                pending.lastMoney, pending.recipeReserve = cash, recipeDebt - price
            end
            rememberOrder(pending)
            -- Reserve submitted purchases immediately; an ambiguous client
            -- failure keeps the ACK pending and must never free a budget.
            reserve(approvalBudget, request.itemID, quantity, price)
            reserve(phaseBudget, request.itemID, quantity, price)
            phaseOrders = phaseOrders + 1
            ownCall = true
            local ok, result = pcall(BuyMerchantItem, index, quantity)
            ownCall = false
            if not ok or result == false then
                -- Keep the pending acknowledgment even after an error: the
                -- client may already have submitted part of the operation.
                halt(L.PURCHASE_REFUSED)
            end
            return
        end
    end
    active = false
    notify(phaseOrders > 0 and L.REAGENTS_PURCHASED or L.NO_PURCHASES_NEEDED, true)
end

-- Every purchase made outside the engine: a BuyMerchantItem call that is not
-- the engine's own (ownCall) - the native shop's split OK or Enter, its
-- right-click, its confirmations, another add-on or a macro calling the
-- global - and a buyback (BuybackItem). Secure post-hooks only observe; they
-- change nothing in Blizzard's call. A merchant item dropped from the cursor
-- on a bag slot is bought by the client without either call: not seen.
-- Uncertain purchases wait for goods and payment. Reserve their item,
-- space and cash for recipe quotes. The basket retains its stricter guard.
-- An unnamed buyback needs manual reconciliation. A basket lot
-- of the same item (or of an unnamed one), awaited, could be settled by that
-- purchase: it is left to the timeout (to check), and proven only by the
-- chain - that purchase settled behind it, the only one noted meanwhile.
local function noteNativePurchase(itemID, units, cost, moneyOnly, possible, pack, roundedCost)
    local money = GetMoney and GetMoney()
    -- Its payment is watched from the balance read before the call (a client
    -- that deducts the price inside the call would hide it otherwise).
    local before = finiteNumber(lastSeenMoney) and lastSeenMoney or money
    accountRecipes(before)
    -- What the earlier orders still await: the highest count target of this
    -- item, and the most copper one of them still owes (an outside
    -- purchase's figure already includes the orders before it). A lot that
    -- already timed out (to check) counts too: if it is only late, its
    -- objects come first. If the server refused it, /cab reconcile of that
    -- lot frees this purchase (releaseFromChains).
    local ahead, owed, aheadBy, owedBy = nil, 0, nil, nil
    local function consider(order)
        if not order then return end
        -- Read at the balance from before this call (a client that deducts
        -- the price inside the call would credit it to these orders).
        if order.needsPayment then lotPaid(order, before) elseif order.native then observeMoney(order, before) end
        if order.native and itemID ~= order.itemID then return end
        if itemID ~= nil and order.itemID == itemID and finiteNumber(order.expected) then
            local target = orderTarget(order)
            if not ahead or target > ahead then ahead, aheadBy = target, order end
        end
        local need = order.native and order.required or (order.needsPayment and order.cost) or nil
        if finiteNumber(need) then
            local left = need - (finiteNumber(order.debited) and order.debited or 0)
            if left > owed then owed, owedBy = left, order end
        end
    end
    consider(pending)
    if unconfirmedOrder ~= pending then consider(unconfirmedOrder) end
    for _, earlier in ipairs(natives) do
        consider(earlier)
        if earlier.roundedCost then earlier.paymentConflict = true end
        if earlier.pack then earlier.competing = true end
    end
    local n = {at = clock(), native = true, debited = 0, lastMoney = finiteNumber(before) and before or nil,
        possible = possible, recipeReserve = recipeDebt, pack = pack, competing = pack and natives[1] ~= nil}
    local count = itemID ~= nil and not moneyOnly and itemCount(itemID) or nil
    if moneyOnly then
        n.itemID, n.quantity, n.moneyOnly = itemID, units or 1, true
    elseif itemID ~= nil and finiteNumber(units) and units > 0 and finiteNumber(count) and count >= 0 then
        n.itemID, n.quantity = itemID, units
        n.baseline, n.low = count, count
        n.expected = math.max(count, ahead or count) + units
        if ahead and ahead > count then
            n.aheadBy, n.aheadExtra = aheadBy, ahead - count
            n.chainPaid = aheadBy.paid == true
        end
    end
    if finiteNumber(cost) and cost >= 0 then
        n.cost, n.required = cost, owed + cost
        if owed > 0 then n.owedBy, n.owedAmount = owedBy, owed end
    end
    if roundedCost and n.expected and n.lastMoney and not natives[1] and not pending
        and not unconfirmedOrder and recipeDebt == 0 then
        n.roundedCost, n.serial = roundedCost, nativeSerial
    end
    natives[#natives + 1] = n
    lastNative.order = n
    local lot = pending or unconfirmedOrder
    if lot and lot.roundedCost then
        lot.paymentConflict = true
        rememberOrder(lot)
    end
    if lot and lot.needsPayment then
        lot.nativesNoted = (lot.nativesNoted or 0) + 1
        rememberOrder(lot)
    end
    if lot and lot.needsPayment and (itemID == nil or itemID == lot.itemID) then
        lot.foreignWhileAwaited = true
        if itemID == nil then lot.foreignUnnamed = true end
        rememberOrder(lot)
    end
    if active and orderKind == "basket" then endBasket(L.BASKET_NATIVE_PENDING) end
    if ns.Refresh then ns.Refresh() end
    if ns.Basket and ns.Basket.Refresh then ns.Basket.Refresh() end
end

local function wholeCount(value)
    return finiteNumber(value) and value > 0 and value == math.floor(value) and value or nil
end

local function recordNative(itemID, outcome)
    nativeSerial = nativeSerial + 1
    lastNative = {serial = nativeSerial, itemID = itemID, outcome = outcome}
end

function Merchant.PurchaseDiagnostic()
    local order = pending or unconfirmedOrder
    if lastNative or recipeDebt > 0 or order then
        return #natives, Merchant.MoneyText(recipeDebt), order and itemName(order.itemID) or "-"
    end
end

function Merchant.NativeDiagnostic()
    if not lastNative then return end
    local d = lastNative
    local state = d.outcome
    if d.order then state = d.order.outcome or (d.order.late and "late" or "pending") end
    return d.serial, d.itemID or "-", state
end

-- Only a post-hook is available. A low balance AFTER a successful synchronous
-- debit, or an unrelated UI_ERROR_MESSAGE next to this call, proves nothing.
-- Require consistent observations on both sides and fail closed on unreadable
-- inventory. A locked stack could become usable before the server replies.
local function impossibleOrder(id, units, cost, moneyOnly)
    if not opened or not id or not units or not finiteNumber(cost) then return end
    local cash = GetMoney and GetMoney()
    if not finiteNumber(cash) or cash ~= lastSeenMoney or moneyChangedAt == clock() then return end
    if cost > cash then return "funds" end
    if moneyOnly or not beforeBags or beforeBags.locked[id] then return end
    local previous = beforeBags
    local fits, unknown, _, noAPI = bagPlan({[id] = units}, true, true)
    if fits or unknown or noAPI or not layout then return end
    if next(previous.locked) or next(layout.locked) then return end
    -- Check the previous snapshot with the same bag-family rules.
    local old = previous.stacks[id]
    local current = layout.stacks[id]
    if (old and old.units or 0) ~= (current and current.units or 0)
        or (old and old.count or 0) ~= (current and current.count or 0) then return end
    for family, count in pairs(previous.free) do
        if count ~= layout.free[family] then return end
    end
    for family, count in pairs(layout.free) do
        if count ~= previous.free[family] then return end
    end
    for family, count in pairs(previous.reagentFree) do
        if count ~= layout.reagentFree[family] then return end
    end
    for family, count in pairs(layout.reagentFree) do
        if count ~= previous.reagentFree[family] then return end
    end
    local partial = units > 1 and bagPlan({[id] = 1}, false, true)
    return "space", partial
end

local function onBuyMerchantItem(index, quantity)
    if ownCall then return end
    local itemID = itemIDAt(index)
    local info = itemInfo(index)
    local stack = info and info.stackCount
    -- Without a quantity the client buys one pack (MerchantFrame.lua,
    -- MerchantFrame_ConfirmExtendedItemCost: numToPurchase or stackCount).
    local units = wholeCount(quantity == nil and stack or quantity)
    local cost, pack, minimum, roundedCost
    if units and wholeCount(stack) and info and finiteNumber(info.price) and info.price >= 0 then
        cost = info.price * units / stack
        if pricedInfo(info) and units % stack ~= 0 then
            minimum = math.floor(cost)
            pack = {low = minimum, high = math.ceil(cost), units = stack * math.ceil(units / stack)}
            cost = info.price * math.ceil(units / stack)
        elseif cost ~= math.floor(cost) then cost = nil end
    end
    local named = wholeID(itemID) and itemID or nil
    local moneyOnly = named ~= nil and untrackedItem(named)
    if named and not moneyOnly and not pack and cost and pricedInfo(info) and units > stack then
        local scaled = scaledPackCost(named, stack, info.price)
        if scaled and scaled < info.price * 100 then
            local total = scaled * (units / stack)
            -- A player with 91 copper can buy four 23-copper packs for 90.
            -- A lower bound avoids declaring a possible purchase refused.
            minimum = math.floor(total / 100)
            if total % 100 == 0 then roundedCost = minimum end
        end
    end
    local ok, refusal, partial = pcall(impossibleOrder, named, units, pricedInfo(info) and (minimum or cost) or nil, moneyOnly)
    if ok and refusal then
        recordNative(named, refusal)
        if partial then
            spaceRecheck[named] = clock() + ACK_TIMEOUT
            if ns.Refresh then ns.Refresh() end
            if ns.Basket and ns.Basket.Refresh then ns.Basket.Refresh() end
        end
        return
    end
    recordNative(named, "pending")
    noteNativePurchase(named, units, cost, moneyOnly, nil, pack, roundedCost)
end

-- Both layouts are possible at post-hook time. Match the entire list,
-- including stack sizes and prices, with or without the purchased row.
local function sameBuyback(rows, total, index)
    if not rows or not total or (total ~= #rows and total ~= #rows - 1) then return false end
    for i = 1, total do
        local row = rows[total < #rows and i >= index and i + 1 or i]
        local link = GetBuybackItemLink and GetBuybackItemLink(i)
        local id = cleanText(link) and tonumber(link:match("item:(%d+)"))
        if not id or not row or id ~= row.itemID or not GetBuybackItemInfo then return false end
        local _, _, price, quantity = GetBuybackItemInfo(i)
        if not finiteNumber(price) or price ~= row.price or not wholeCount(quantity)
            or quantity ~= row.quantity then return false end
    end
    return true
end

local function onBuybackItem(index)
    if not wholeCount(index) or index > 24 then recordNative(nil, "invalid-index"); return end
    local entry = buybackSeen and buybackSeen[index]
    local rows = buybackSeen or priorBuyback
    local ok, total = pcall(GetNumBuybackItems)
    if not ok or not finiteNumber(total) then total = nil end
    local possible, ceiling
    -- A sale followed by an immediate buyback can leave *both* lists
    -- identical, even empty. Never infer an invalid index in that case.
    local cash = GetMoney and GetMoney()
    local stable = opened and finiteNumber(cash) and cash == lastSeenMoney
    local verified, same = pcall(sameBuyback, rows, total, index)
    if not stable or not verified or not same then
        entry = nil
    elseif not entry and buybackSeen and total == #rows and index > total then
        recordNative(nil, "invalid-index"); return
    elseif not entry and total > 0 then
        possible, ceiling = {}, 0
        for _, row in ipairs(rows) do
            if not row.itemID or not wholeCount(row.quantity) or not finiteNumber(row.price)
                or row.price < 0 then possible = nil; break end
            possible[row.itemID] = math.max(possible[row.itemID] or 0, row.quantity)
            ceiling = math.max(ceiling, row.price)
        end
    end
    -- Read again at the next Tick: a second click before it may act on a
    -- list the client has already moved.
    priorBuyback, buybackSeen = rows, nil
    local price = entry and entry.price or (possible and ceiling)
    recordNative(entry and entry.itemID, "pending")
    noteNativePurchase(entry and entry.itemID or nil, entry and wholeCount(entry.quantity),
        finiteNumber(price) and price >= 0 and price == math.floor(price) and price or nil, nil, possible)
end

if type(hooksecurefunc) == "function" then
    if type(BuyMerchantItem) == "function" then pcall(hooksecurefunc, "BuyMerchantItem", onBuyMerchantItem) end
    if type(BuybackItem) == "function" then pcall(hooksecurefunc, "BuybackItem", onBuybackItem) end
end
