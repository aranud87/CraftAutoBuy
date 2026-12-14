local _, ns = ...
local L = ns.L
local Basket = {}
ns.Basket = Basket

-- A merchant basket: one explicit purchase of several offers chosen by the
-- player, independent of any profession, recipe or crafting project.
-- Quantities are OBJECTS ("400" means buy 400 vials, whatever the bags hold).
-- Nothing in this file buys by itself: only Basket.Buy, called by the Buy
-- button, arms an engine order (Merchant.StartBasket), and every later send
-- is revalidated by the engine.
local MAX_QUANTITY = 10000
Basket.MAX_QUANTITY = MAX_QUANTITY

local texts = {}           -- offer key -> text typed for this visit
local state = "edit"       -- edit | running | stopping | uncertain
local order                -- engine order of the last basket purchase
local report               -- how that order ended, once it did
local reportVisit          -- the visit in which it ended (its report stays shown there)
local visit, merchantGUID  -- current merchant visit and its NPC
local carry                -- confirmed remainder kept for one merchant NPC
local displayed            -- quote of the last view shown to the player
local quoteHoldUntil       -- reject the rest of a double click on a changed quote
local stopField, stopProject -- the input session that already interrupted this order
local refusal              -- why the last Buy click was refused
local refusalAt            -- when the last Buy click was handled
local keyFrame             -- Escape catcher (BasketUI)
local renderer, deferredRenderer, focusClearer, focusOwner

local function clean(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return value
end

local function render()
    if renderer then renderer() end
end

local function readGUID()
    if not UnitGUID then return nil end
    local ok, guid = pcall(UnitGUID, "npc")
    guid = ok and clean(guid) or nil
    if type(guid) ~= "string" or guid == "" then return nil end
    return guid
end

local function combat() return InCombatLockdown and InCombatLockdown() == true end
local function moving()
    return ns.Merchant.PlayerMoving and ns.Merchant.PlayerMoving() or false
end

-- Another add-on's or Blizzard's text field (chat) would take Escape first.
local function focusedField()
    if not GetCurrentKeyBoardFocus then return end
    local ok, frame = pcall(GetCurrentKeyBoardFocus)
    if ok then return clean(frame) end
end

local function foreignFocus()
    local frame = focusedField()
    return frame ~= nil and not (focusOwner and focusOwner(frame))
end

-- Opening chat already interrupts the basket. The lot can settle before
-- Enter runs /cab stop. Keep the command attached to that interruption
-- only until this field loses focus (a slash handler can run in that same
-- frame), or until one command consumes it. Never swallow a real batch stop.
function Basket.FollowChatStop(hidden)
    if stopField and (hidden or focusedField() ~= stopField) then
        stopField, stopProject = nil, nil
    end
end

function Basket.ConsumeChatStop()
    if not stopField then return false end
    local field, project = stopField, stopProject
    stopField, stopProject = nil, nil
    local focus = focusedField()
    local job = ns.job
    if not job or (project and job ~= project) or (focus and focus ~= field)
        or state == "stopping" or ns.pendingStart or ns.bankConfirmation
        or job.running or job.awaitingPurchase then return false end
    local phase = ns.PendingCraftPhase and ns.PendingCraftPhase()
    if phase == "active" or phase == "running" then return false end
    if ns.Print then ns.Print(L.BASKET_CHAT_KEPT) end
    return true
end

-- The native shop's own purchase confirmations (MerchantFrame.lua).
local NATIVE_POPUPS = {"CONFIRM_HIGH_COST_ITEM", "CONFIRM_PURCHASE_TOKEN_ITEM",
    "CONFIRM_PURCHASE_NONREFUNDABLE_ITEM", "CONFIRM_PURCHASE_ITEM_DELAYED"}

-- A native purchase is being prepared: its quantity selector (Shift+click,
-- a child of UIParent beside the merchant grid), a merchant item
-- held on the cursor, or one of its confirmations. Each one buys with a
-- single click, outside the basket's lot tracking. CraftAutoBuy only reads
-- them: hiding the selector would replay its OnHide key releases
-- (RunBinding for the keys still held, the path of the 1.5.0 merchant
-- block) and cancel a purchase the player is preparing.
local function nativePurchaseOpen()
    local split = StackSplitFrame
    if type(split) == "table" and split.IsShown and split:IsShown() and split.owner ~= nil then
        -- Blizzard's own test (MerchantFrame_CloseStackSplitFrame).
        local buttons = math.max(tonumber(MERCHANT_ITEMS_PER_PAGE) or 10, tonumber(BUYBACK_ITEMS_PER_PAGE) or 12)
        for i = 1, buttons do
            if split.owner == _G["MerchantItem" .. i .. "ItemButton"] then return true end
        end
    end
    if GetCursorInfo then
        local ok, kind = pcall(GetCursorInfo)
        if ok and kind == "merchant" then return true end
    end
    if StaticPopup_Visible then
        for _, which in ipairs(NATIVE_POPUPS) do
            local ok, shown = pcall(StaticPopup_Visible, which)
            if ok and shown then return true end
        end
    end
    return false
end
Basket.NativePurchaseOpen = nativePurchaseOpen
Basket.ForeignFocus = foreignFocus

-- A native purchase already sent (Merchant's hooks on BuyMerchantItem and
-- BuybackItem) whose objects and payment have not both been seen: its
-- delivery could pass for a basket lot. Returns the reason to show, or nil.
local function nativePending()
    return ns.Merchant.NativePurchaseReason and ns.Merchant.NativePurchaseReason() or nil
end

function Basket.Money(copper)
    copper = math.max(0, math.floor(tonumber(copper) or 0))
    if GetMoneyString then
        local ok, text = pcall(GetMoneyString, copper, true)
        if ok and type(text) == "string" and text ~= "" then return text end
    end
    return L.MONEY_AMOUNT:format(math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100)
end

function Basket.SlotsText(slots)
    if slots == 0 then return L.BASKET_SLOTS_NONE end
    if slots == 1 then return L.BASKET_SLOTS_ONE end
    return L.BASKET_SLOTS:format(slots)
end

function Basket.PriceText(offer)
    if not offer or offer.problem == "tokens" or offer.problem == "special" or not offer.price then
        return L.BASKET_PRICE_OTHER
    end
    if offer.stackCount == 1 then return L.BASKET_PRICE_UNIT:format(Basket.Money(offer.price)) end
    return L.BASKET_PRICE_PACK:format(Basket.Money(offer.price), offer.stackCount)
end

-- Returns the quantity in objects, or nil with the reason ("invalid",
-- "tooMany" or "pack" plus the two nearest whole-pack quantities).
function Basket.Parse(text, stackCount)
    if text == nil then return 0 end
    text = tostring(text):match("^%s*(.-)%s*$")
    if text == "" then return 0 end
    if not text:match("^%d+$") then return nil, "invalid" end
    local n = tonumber(text)
    if not n or n ~= math.floor(n) then return nil, "invalid" end
    if n == 0 then return 0 end
    if n > MAX_QUANTITY then return nil, "tooMany" end
    if type(stackCount) == "number" and stackCount > 1 and n % stackCount ~= 0 then
        local lower = math.floor(n / stackCount) * stackCount
        return nil, "pack", lower, lower + stackCount
    end
    return n
end

local function itemName(itemID, name)
    name = clean(name)
    if type(name) == "string" and name ~= "" then return name end
    if ns.ItemName and itemID then return ns.ItemName(itemID) end
    return L.ITEM_FALLBACK:format(tostring(itemID))
end

local function parseProblem(name, why, stackCount, lower, upper)
    if why == "pack" then
        if lower == 0 then return L.BASKET_SOLD_BY_ONE_CHOICE:format(name, stackCount, upper) end
        return L.BASKET_SOLD_BY:format(name, stackCount, lower, upper)
    end
    if why == "tooMany" then return L.BASKET_TOO_MANY:format(name, MAX_QUANTITY) end
    return L.BASKET_INVALID_QUANTITY:format(name)
end

-- Seconds a cast of the player keeps the basket waiting once it has ended,
-- while an unresolved batch was never reported stopped: a batch whose cast
-- events CraftAutoBuy no longer recognizes (after Core's confirmation delay)
-- still leaves a gap between two of its casts, with an idle cast bar. The
-- gap is the client's own recast, not documented by the client code.
local CAST_GAP = 5
Basket.CAST_GAP = CAST_GAP
local function clock() return GetTime and GetTime() or 0 end

-- Share the observation across the Core poll, visible basket and pre-send
-- checks. A frame stall can hide the end of a bar. Count from the first idle
-- reading, never from a busy sample that might predate the end by seconds.
function Basket.SampleCraftBar(pending, time, peek)
    local idle = ns.ActionButtons and ns.ActionButtons.ProfessionCastIdle
    local last = type(pending.lastCast) == "number" and pending.lastCast or nil
    if type(idle) ~= "function" then return nil, last end
    local busy = not idle()
    if busy or pending.barObserved then
        if not peek then
            pending.barObserved = busy or nil
            pending.lastCast = time
        end
        last = time
    end
    return busy, last
end

-- Why a basket must wait for the project's unresolved craft, or nil. Core
-- keeps that craft after a batch stops, so it cannot be repeated by accident.
-- The whole batch (the gaps between its casts included) is a craft to
-- confirm. Then any spell on the player's cast or channel bar (unreadable
-- included) waits for its end: it may be that batch going on.
local function craftWait(peek)
    local job = ns.job
    local pending = job and job.pending
    if not pending then return nil end
    local time = clock()
    -- A busy bar is noted before any other wait is returned: the batch can
    -- still be held active (no stop reported, confirmation delay running)
    -- while its last cast ends, and the gap below must start at the end of
    -- that bar, not at the end of the wait that came first.
    local busy, last = Basket.SampleCraftBar(pending, time, peek)
    if job.running or type(ns.CraftBatchActive) ~= "function" or ns.CraftBatchActive() then
        return L.WAIT_CRAFT_CONFIRMATION, last
    end
    if busy == nil then return L.WAIT_CRAFT_CONFIRMATION, last end
    if busy then return L.BASKET_WAIT_CAST, last end
    -- The client reported the batch stopped: a later cast is not that batch.
    if not pending.stopped and last and time - last < CAST_GAP then return L.BASKET_WAIT_CAST_GAP, last end
    return nil, last
end
function Basket.CraftWaitReason() return (craftWait()) end
function Basket.PeekCraftWait() return craftWait(true) end
function Basket.WaitingForCraft() return craftWait() ~= nil end

-- Use the current quote when drawing and clicking, then the approved
-- order before each send.
local function cabBusy(basket)
    if combat() or (ns.InCombat and ns.InCombat()) then return L.BASKET_COMBAT end
    local job = ns.job
    if job and job.awaitingPurchase then return L.BASKET_BUSY end
    if ns.pendingStart or ns.bankConfirmation then return L.BASKET_BUSY end
    if ns.BankTransfer and ns.BankTransfer.IsBusy and ns.BankTransfer.IsBusy() then return L.BASKET_BUSY end
    if job and job.pending then
        local wait = craftWait()
        if wait then return wait end
        -- finishPending credits any later increase of this item, whatever
        -- its source (a native purchase, mail, a trade, a lot sent before
        -- the craft), up to the casts the game reported successful. Refuse
        -- new orders for that item, even as one line of a larger basket.
        -- A lot already sent may still arrive and count towards both.
        local output = job.pending.itemID
        if type(output) ~= "number" or not (output > 0 and output < math.huge and output == math.floor(output))
            or not (basket and basket.lines) then
            return L.CRAFT_CONFIRMATION_MISSING
        end
        for _, line in pairs(basket.lines) do
            local id = line.itemID or (line.offer and line.offer.itemID)
            if not id then return L.CRAFT_CONFIRMATION_MISSING end
            -- Named as its basket line is: the merchant's name for the offer
            -- (an order line keeps it), the item cache or its number without one.
            -- A completed line cannot add another item. A fresh quote has
            -- no confirmation counters and always needs the check.
            if id == output and not (line.confirmed and line.requested and line.confirmed >= line.requested) then
                local name = itemName(output, line.name or (line.offer and line.offer.name))
                return L.BASKET_CRAFT_ITEM_PENDING:format(name), line
            end
        end
    elseif job and job.running then return L.BASKET_BUSY end
end

-- A stop reason stays in the order's report after its cause is gone: there,
-- a passing state is told as what happened, not as something to wait for.
local function stopReason(reason)
    -- A cast or the gap after it: a cast started. The craft's own wait came
    -- back (a cast of the batch, a late item): the craft progressed.
    if reason == L.BASKET_WAIT_CAST or reason == L.BASKET_WAIT_CAST_GAP then return L.BASKET_STOPPED_CAST end
    if reason == L.WAIT_CRAFT_CONFIRMATION then return L.BASKET_STOPPED_CRAFT end
    if reason == L.BASKET_COMBAT then return L.PURCHASES_STOPPED_COMBAT end
    if reason == L.BASKET_TEXT_FOCUS then return L.BASKET_STOPPED_TEXT_FOCUS end
    if reason == L.BASKET_NATIVE_OPEN then return L.BASKET_STOPPED_NATIVE_OPEN end
    if reason == L.BASKET_NATIVE_PENDING or reason == L.BASKET_NATIVE_LATE then return L.BASKET_STOPPED_NATIVE_ORDER end
    return reason
end

local function lineOf(key)
    if not order then return nil end
    for _, line in ipairs(order.lines) do
        if line.key == key then return line end
    end
end

local function lineName(line)
    return itemName(line.itemID, line.name)
end

-- A late craft event can restore a project between two merchant ticks.
-- Its output might even arrive before the next guard. Cancel the remaining
-- order now if it still buys that item. Keep following the lot already sent.
function Basket.OnCraftReopened(itemID)
    if state ~= "running" or not order or not itemID then return end
    for _, line in ipairs(order.lines) do
        if line.itemID == itemID and line.confirmed < line.requested then
            order.reopenedLine = line
            Basket.RequestStop(L.BASKET_CRAFT_ITEM_PENDING:format(lineName(line)))
            return
        end
    end
end

local function historicalReason(reason, history)
    if not history then return reason end
    local kind, value = history.kind, history.value
    if kind == "price" then return L.BASKET_PRICE_CHANGED:format(value, Basket.Money(history.old), Basket.Money(history.new)) end
    if kind == "stock" then return L.BASKET_STOPPED_STOCK:format(value, history.count) end
    if kind == "money" then return L.BASKET_STOPPED_MONEY:format(Basket.Money(value)) end
    if kind == "space" then return L.BASKET_STOPPED_SPACE:format(value) end
    if kind == "offer" then return L.BASKET_STOPPED_OFFER:format(value) end
    return reason
end

-- Report lines of the last order: what was received, what is left and
-- what still has to be checked. Rebuilt at each call (language switch).
local function reportLines()
    if not order or not report then return {} end
    local lines = {}
    if report.complete then
        lines[1] = L.BASKET_DONE:format(Basket.Money(order.confirmedCost))
        return lines
    end
    -- The lot still to check comes first: the view shows only a few lines.
    local function checking(field)
        for _, line in ipairs(order.lines) do
            local count = line[field]
            if count > 0 then
                local share = line.price * count / line.stackCount
                lines[#lines + 1] = L.BASKET_REPORT_UNCERTAIN:format(lineName(line), line.confirmed, count, Basket.Money(share))
            end
        end
    end
    -- Lines still short of what was asked come first; finished lines add
    -- nothing while a lot is checked, and close the report otherwise.
    local function remaining(skipFinished, field)
        for pass = 1, skipFinished and 1 or 2 do
            for _, line in ipairs(order.lines) do
                local left = math.max(0, line.requested - line.confirmed)
                -- At a later visit, a rest the player cleared from the kept
                -- remainder (all of it once none is kept) is no longer
                -- announced as left to buy.
                local dropped = left > 0 and state == "edit" and not report.released and order.visit ~= visit
                    and (carry == nil or carry.quantities[line.replacementKey or line.key] == nil)
                if line[field] == 0 and ((pass == 1) == (left > 0)) and not dropped then
                    lines[#lines + 1] = L.BASKET_REPORT_LINE:format(lineName(line), line.confirmed, left)
                end
            end
        end
    end
    if state == "stopping" then
        -- The progress line shows the stop in progress. Nothing is "left" yet.
        checking("inflight")
        remaining(true, "inflight")
        return lines
    end
    if state == "uncertain" then
        lines[1] = L.BASKET_UNCERTAIN
    elseif report.released then
        lines[1] = L.BASKET_RELEASED
    elseif report.reopen and ns.Merchant.HasVisitLock and ns.Merchant.HasVisitLock() then
        lines[1] = L.BASKET_REOPEN
    else
        lines[1] = L.BASKET_STOPPED:format(Basket.Money(order.confirmedCost))
    end
    -- Why it stopped belongs to the visit where this report was produced:
    -- at a later one it may be stale.
    if report.visit == visit then
        if order.reopenedLine then
            lines[#lines + 1] = L.BASKET_STOPPED_CRAFT_ITEM:format(lineName(order.reopenedLine))
        elseif report.reason then
            lines[#lines + 1] = historicalReason(report.reason, report.history)
        end
    end
    -- A released lot may still arrive: it stays "to check", with its amount,
    -- and is never counted as left to buy (the player types what to buy).
    local field = report.released and state ~= "uncertain" and "released" or "uncertain"
    checking(field)
    remaining(state == "uncertain", field)
    return lines
end
Basket.ReportLines = reportLines

local function announce()
    if not ns.Print then return end
    for _, text in ipairs(reportLines()) do ns.Print(text) end
end

-- The Escape catcher holds the keyboard only while an order is running.
-- Every other key propagates to the game (movement keeps working).
local function release()
    if not keyFrame then return end
    keyFrame.releaseNext = nil
    keyFrame:EnableKeyboard(false)
    keyFrame:Hide()
end

local function disarm(deferred)
    if not keyFrame or not keyFrame.armed then return end
    keyFrame.armed = false
    -- The Escape press being handled stays consumed: release the keyboard on
    -- the catcher's next update rather than inside its own key handler.
    if deferred then keyFrame.releaseNext = true else release() end
end

local function arm()
    if not keyFrame or combat() then return end
    keyFrame.releaseNext = nil
    keyFrame:Show()
    keyFrame:SetPropagateKeyboardInput(true)
    keyFrame:EnableKeyboard(true)
    keyFrame.armed = true
end

-- Runs on the catcher's updates while it is shown. force: release at once.
-- The catcher never outlives its order: armed means a running basket order.
function Basket.ReleaseKeyboard(force)
    if not keyFrame then return end
    if keyFrame.armed and (force or state ~= "running"
        or not (ns.Merchant.IsBasketActive and ns.Merchant.IsBasketActive())) then
        keyFrame.armed = false
        release()
    elseif keyFrame.releaseNext then
        release()
    end
end

function Basket.IsKeyboardArmed() return keyFrame ~= nil and keyFrame.armed == true end

-- The order ended (completed, stopped, or its last lot settled).
local function finalize()
    local o = order
    disarm()
    if not o then state = "edit"; return end
    report = report or {}
    report.visit = report.visit or visit
    local uncertain = false
    for _, line in ipairs(o.lines) do
        if line.uncertain > 0 or line.inflight > 0 then uncertain = true end
    end
    if uncertain then
        state = "uncertain"
    elseif report.released then
        -- The player lifted the lock of a lot nobody saw arrive: it may still
        -- come. Nothing is prefilled, here or at a later visit; the fields of
        -- this order go back to empty and the player types what to buy.
        state, carry = "edit", nil
        if o.visit == visit then
            for _, line in ipairs(o.lines) do
                texts[line.key] = nil
                if line.replacementKey then texts[line.replacementKey] = nil end
            end
        end
    else
        state = "edit"
        local remaining = {}
        for _, line in ipairs(o.lines) do
            local left = line.requested - line.confirmed
            -- Same offer at a new price (seen at its merchant index when the
            -- order stopped): the rest is offered at the price now displayed.
            local key = line.replacementKey or line.key
            if left > 0 then remaining[key] = (remaining[key] or 0) + left end
        end
        report.complete = next(remaining) == nil
        carry = next(remaining) and {guid = o.guid, quantities = remaining} or nil
        -- Prefill the visit that placed the order. A later visit gets it only
        -- from the same merchant NPC, on lines the player has not typed:
        -- another merchant never inherits it, and a new click is always needed.
        if o.visit == visit and ns.Merchant.IsOpen() then
            texts = {}
            for key, left in pairs(remaining) do texts[key] = tostring(left) end
            -- A price change between the accepted click and a later send
            -- has rebound the remainder to another offer. Give it the same
            -- review time as a change during the mouse gesture.
            for _, line in ipairs(o.lines) do
                if line.replacementKey and remaining[line.replacementKey] then
                    quoteHoldUntil = clock() + 1
                    break
                end
            end
        elseif carry and carry.guid and carry.guid == merchantGUID and ns.Merchant.IsOpen() then
            for key, left in pairs(remaining) do
                if texts[key] == nil or texts[key] == "" then texts[key] = tostring(left) end
            end
        end
    end
    displayed = nil
    -- The report stays in view only at the order's own merchant NPC.
    local ownMerchant = o.visit == visit or (o.guid ~= nil and o.guid == merchantGUID)
    reportVisit = ns.Merchant.IsOpen() and ownMerchant and visit or nil
    announce()
    if ns.Refresh then ns.Refresh() end
end

local function newListener()
    local listener = {}
    -- Asked by the engine before each new lot. A text field that took the
    -- keyboard would receive Escape instead of the catcher; a native purchase
    -- in preparation would buy outside the lot tracking. Either stops here.
    function listener.guard(o)
        if not o or o ~= order then return false end
        -- An order stopped between two sends still has its original refusal.
        if state ~= "running" then return false, o.stopReason end
        -- The view left the screen (buyback tab, gamepad UI) in this very
        -- frame, before its own update stopped the order.
        if ns.BasketUI and ns.BasketUI.IsUnavailable and ns.BasketUI.IsUnavailable() then return false end
        if foreignFocus() then return false, L.BASKET_TEXT_FOCUS end
        if nativePurchaseOpen() then return false, L.BASKET_NATIVE_OPEN end
        local native = nativePending()
        if native then return false, native end
        local busy, blockedLine = cabBusy(o)
        -- The guard's refusal ends this order. Retain the line for its
        -- historical report just as for a stop between merchant ticks.
        if blockedLine then o.reopenedLine = blockedLine end
        if busy then return false, busy end
        return true
    end
    function listener.halted(o, reason, history)
        if o ~= order or state ~= "running" then return end
        if reason == L.BASKET_TEXT_FOCUS then
            stopField, stopProject = focusedField(), ns.job
        end
        disarm()
        -- Stops from the UI, the per-lot guard and the merchant all reach
        -- this point. Only the live refusal should still tell the player to wait.
        report = {reason = stopReason(reason), history = history}
        for _, line in ipairs(o.lines) do
            if line.inflight > 0 then
                state = "stopping"
                render()
                return
            end
        end
        finalize()
        render()
    end
    function listener.finished(o)
        if o ~= order then return end
        report = {complete = true}
        finalize()
        render()
    end
    function listener.lot(o, outcome)
        if o ~= order then return end
        if state == "stopping" and (outcome == "confirmed" or outcome == "uncertain") then
            finalize()
        elseif state == "uncertain" and (outcome == "delivered" or outcome == "released") then
            if outcome == "released" then report.released = true end
            if outcome == "delivered" and ns.Merchant.HasVisitLock and ns.Merchant.HasVisitLock() then
                report.reopen = true
            end
            finalize()
        end
        render()
    end
    return listener
end

function Basket.State() return state end
function Basket.IsRunning() return state == "running" end
function Basket.Order() return order end
function Basket.Text(key) return texts[key] end

function Basket.SetRenderer(now, deferred) renderer, deferredRenderer = now, deferred end
function Basket.SetFocusHelpers(clear, owns) focusClearer, focusOwner = clear, owns end
function Basket.SetKeyFrame(frame) keyFrame = frame end

local function editable() return state == "edit" end
Basket.IsEditable = editable

-- A line the player edits at the merchant of the kept remainder is no longer
-- that remainder: a later visit does not bring it back (zero included).
local function forgetCarried(key)
    if not (carry and carry.guid and carry.guid == merchantGUID and carry.quantities[key] ~= nil) then return end
    carry.quantities[key] = nil
    if next(carry.quantities) == nil then
        carry = nil
        -- At a later visit the kept report only explained that remainder.
        if state == "edit" and order and order.visit ~= visit then report, reportVisit = nil, nil end
    end
end

function Basket.SetText(key, text)
    if not editable() or type(key) ~= "string" then return end
    texts[key] = text ~= nil and tostring(text) or nil
    forgetCarried(key)
    refusal = nil
    render()
end

function Basket.Step(key, direction, stackCount)
    if not editable() or type(key) ~= "string" then return end
    stackCount = (type(stackCount) == "number" and stackCount >= 1) and stackCount or 1
    local top = math.floor(MAX_QUANTITY / stackCount) * stackCount
    local quantity, why, lower, upper = Basket.Parse(texts[key], stackCount)
    if quantity == nil then
        if why == "pack" then quantity = direction > 0 and upper or lower
        elseif why == "tooMany" then quantity = top
        else quantity = direction > 0 and stackCount or 0 end
    else
        quantity = quantity + (direction > 0 and stackCount or -stackCount)
    end
    quantity = math.max(0, math.min(top, quantity))
    texts[key] = tostring(quantity)
    forgetCarried(key)
    refusal = nil
    render()
end

local function orphanName(key)
    local itemID = tonumber(key:match("^(%d+):"))
    return itemName(itemID), itemID
end

-- Seconds a click refused for a passing cause keeps its reason at least: a
-- reason gone in the frame after the click would never be read.
local REFUSAL_SHOWN = 3
Basket.REFUSAL_SHOWN = REFUSAL_SHOWN

-- The character moving or another text field holding the keyboard refuse
-- the click itself (the view derives every other reason). Once that cause
-- is over and its reason was shown long enough, the next click may buy: the
-- reason goes by itself, without an edit. Display only.
local function refusalOver()
    if refusal ~= L.BASKET_MOVING and refusal ~= L.BASKET_TEXT_FOCUS then return false end
    if refusalAt and clock() - refusalAt < REFUSAL_SHOWN then return false end
    if refusal == L.BASKET_MOVING then return not moving() end
    return not foreignFocus()
end
Basket.RefusalOver = refusalOver

local function holdingQuote()
    return quoteHoldUntil and clock() + 0.000001 < quoteHoldUntil
end

function Basket.QuoteHoldOver()
    return quoteHoldUntil and not holdingQuote()
end

-- Each render builds a new quote. Keep the one visible at mouse-down,
-- before focus changes, typing or another frame can replace it.
function Basket.CaptureBuy()
    return {quote = displayed, visit = visit, cancelled = holdingQuote()}
end

-- Everything the panel shows, derived from the live merchant, the typed
-- texts and the last order. display=true records the quote as the one the
-- player sees: Buy only proceeds if a fresh quote still matches it.
function Basket.View(fresh, display)
    local M = ns.Merchant
    if display and Basket.QuoteHoldOver() then quoteHoldUntil = nil end
    if refusalOver() then refusal, refusalAt = nil, nil end
    local view = {rows = {}, state = state, request = {}, problems = {}}
    local open = M and M.IsOpen and M.IsOpen()
    local offers = open and M.ListOffers and M.ListOffers() or {}
    local seen = {}
    for _, offer in ipairs(offers) do
        if not offer.key or not seen[offer.key] then
            local row = {offer = offer, key = offer.key, itemID = offer.itemID,
                name = itemName(offer.itemID, offer.name), texture = offer.texture}
            row.priceText = Basket.PriceText(offer)
            if offer.key then seen[offer.key] = true end
            if offer.problem then
                row.problemText = M.OfferProblemText(offer.problem)
                row.quantity = 0
                -- A typed line whose offer became unbuyable (sold out, no
                -- longer purchasable) stays in the quote and blocks it, and
                -- the player can set it back to zero.
                local typed = offer.key and Basket.Parse(texts[offer.key], offer.stackCount)
                if offer.key and typed ~= 0 then
                    row.text, row.held = texts[offer.key], true
                    if typed then
                        row.quantity = typed
                        view.request[offer.key] = typed
                    else
                        -- Whatever was typed, the only way out is zero: name the cause.
                        row.invalid = L.BASKET_OFFER_LINE:format(row.name, row.problemText)
                        view.problems[#view.problems + 1] = row.invalid
                    end
                end
            else
                row.text = texts[offer.key] or ""
                local quantity, why, lower, upper = Basket.Parse(row.text, offer.stackCount)
                row.quantity = quantity
                if quantity == nil then
                    row.invalid = parseProblem(row.name, why, offer.stackCount, lower, upper)
                    view.problems[#view.problems + 1] = row.invalid
                elseif quantity > 0 then
                    view.request[offer.key] = quantity
                end
            end
            view.rows[#view.rows + 1] = row
        end
    end
    -- A typed line whose offer changed price or pack, or left the merchant.
    local orphans = {}
    for key, text in pairs(texts) do
        if not seen[key] then
            local quantity = Basket.Parse(text)
            if quantity ~= 0 then orphans[#orphans + 1] = key end
        end
    end
    table.sort(orphans)
    for _, key in ipairs(orphans) do
        local name, itemID = orphanName(key)
        local row = {key = key, itemID = itemID, name = name, gone = true, text = texts[key],
            problemText = L.BASKET_OFFER_GONE:format(name), priceText = ""}
        local quantity = Basket.Parse(row.text)
        row.quantity = quantity
        if quantity and quantity > 0 then view.request[key] = quantity
        elseif quantity == nil then
            -- Whatever was typed, this line can only go back to zero: name why.
            row.invalid = row.problemText
            view.problems[#view.problems + 1] = row.problemText
        end
        view.rows[#view.rows + 1] = row
    end
    local quote = open and M.QuoteBasket and M.QuoteBasket(view.request, fresh) or nil
    view.quote = quote
    if display then displayed = quote end
    -- The line total column shows the order's progress only while that order
    -- runs or settles at its own visit; otherwise it shows the line's cost.
    local showProgress = state ~= "edit" and order ~= nil and order.visit == visit
    for _, row in ipairs(view.rows) do
        local line = quote and row.key and quote.lines[row.key]
        row.cost = line and line.cost
        row.progress = showProgress and row.key and lineOf(row.key) or nil
    end
    view.totalCost = quote and quote.totalCost or 0
    view.newSlots = quote and quote.newSlots
    -- The free slots describe what the typed basket would need: shown only
    -- while it can be edited (during an order the bags already hold part of it).
    view.freeSlots = state == "edit" and quote and quote.freeSlots or nil
    view.slotsShort = state == "edit" and quote and quote.slotsShort or nil
    view.slotsPending = quote == nil or quote.slotsPending
    view.empty = next(view.request) == nil and #view.problems == 0
    local native = state == "edit" and nativePending() or nil
    local busy = state == "edit" and (cabBusy(quote) or (nativePurchaseOpen() and L.BASKET_NATIVE_OPEN)
        or native) or nil
    if state == "running" or state == "stopping" then
        view.reason = nil
    elseif not open then
        view.reason = L.MERCHANT_IS_CLOSED
    elseif quote and quote.lock then
        -- A lot to check, a visit to reopen: whatever the basket holds.
        view.reason = quote.lock
    elseif state ~= "edit" then
        view.reason = nil
    elseif native then
        -- Show the unresolved outside purchase before a player types a
        -- quantity, even if a pending payment also makes the quote too dear.
        view.reason = native
    elseif view.problems[1] then
        view.reason = view.problems[1]
    elseif view.empty then
        view.reason = L.BASKET_EMPTY
    elseif quote and not quote.canBuy then
        view.reason = quote.reason
    elseif busy then
        view.reason = busy
    elseif holdingQuote() then
        view.reason = L.BASKET_QUOTE_CHANGED
    elseif refusal ~= L.BASKET_SPACE_PENDING or view.slotsPending then
        -- The last click's refusal, unless it only said the bag reading was
        -- pending and the reading is now known.
        view.reason = refusal
    end
    view.canBuy = state == "edit" and open and not view.problems[1] and not view.empty
        and quote ~= nil and quote.canBuy == true and not busy and not holdingQuote()
    view.progressText = Basket.ProgressText()
    if order and report and (order.visit == visit or reportVisit == visit or state ~= "edit") then
        view.report = reportLines()
    elseif order and state == "stopping" then
        view.report = reportLines()
    end
    return view
end

function Basket.ProgressText()
    if not order then return nil end
    if state == "running" then
        local current
        for _, line in ipairs(order.lines) do
            if line.confirmed < line.requested then current = line; break end
        end
        current = current or order.lines[#order.lines]
        return L.BASKET_PROGRESS:format(current.confirmed, current.requested, lineName(current))
    elseif state == "stopping" then
        for _, line in ipairs(order.lines) do
            if line.inflight > 0 then return L.BASKET_STOPPING:format(line.inflight, lineName(line)) end
        end
    end
end

function Basket.Buy(press)
    if state ~= "edit" or holdingQuote() then return false end
    if ns.BasketUI and ns.BasketUI.IsUnavailable and ns.BasketUI.IsUnavailable() then return false end
    -- Release the quantity fields first: the character must be able to move
    -- at once, and Escape must reach the purchase, not an edit box.
    -- What the player saw, captured before releasing the fields: releasing a
    -- field renders the view again and must not replace that quote.
    local shown = displayed
    if press then shown = press.quote end
    if focusClearer then focusClearer() end
    refusal, refusalAt = nil, clock()
    if press and (press.cancelled or press.visit ~= visit or not shown) then
        refusal, quoteHoldUntil = L.BASKET_QUOTE_CHANGED, refusalAt + 1
        render()
        return false
    end
    if moving() then refusal = L.BASKET_MOVING; render(); return false end
    if foreignFocus() then refusal = L.BASKET_TEXT_FOCUS; render(); return false end
    -- A native purchase being prepared or still awaited: the view names it
    -- for as long as it lasts (busy), never longer.
    if nativePurchaseOpen() or nativePending() then render(); return false end
    local view = Basket.View(true, false)
    if not view.canBuy then
        -- Never pin a reason the view derives itself (combat, another
        -- CraftAutoBuy operation, a craft awaiting its confirmation, a cast,
        -- a native purchase, an engine lock, the quote): the render below
        -- shows it for as long as it holds. Pinned, it would outlive its
        -- cause beside an enabled Buy button. The fresh bag reading of this
        -- click is the one that render reads (same frame).
        render()
        return false
    end
    local listener = newListener()
    local ok, reason, _, engineOrder = ns.Merchant.StartBasket(view.request, shown, listener)
    if not ok or not engineOrder then
        refusal = reason or L.PURCHASES_CANNOT_START
        if refusal == L.BASKET_QUOTE_CHANGED then quoteHoldUntil = refusalAt + 1 end
        render()
        return false
    end
    engineOrder.guid, engineOrder.visit = merchantGUID, visit
    -- A new order replaces the remainder of the previous one.
    stopField, stopProject = nil, nil
    order, report, state, carry, reportVisit = engineOrder, nil, "running", nil, nil
    arm()
    render()
    if ns.Refresh then ns.Refresh() end
    return true
end

-- Escape, movement, closing the merchant or this view, combat and /cab stop
-- all end here. Only the first signal acts; the lot in flight, if any, is
-- still followed until it is confirmed or times out.
function Basket.RequestStop(reason, fromKey)
    if state ~= "running" then return false end
    disarm(fromKey)
    if ns.Merchant.Stop then ns.Merchant.Stop("basket", reason) end
    if state == "running" then
        -- The engine no longer held this order: settle it here.
        report = {reason = stopReason(reason)}
        finalize()
        render()
    end
    return true
end

function Basket.OnPlayerMoving()
    if state == "running" then Basket.RequestStop(nil) end
end

function Basket.OnMerchantShow()
    local current = ns.Merchant.Visit and ns.Merchant.Visit() or nil
    -- A repeated MERCHANT_SHOW is the same visit; a running order is never reset.
    if (current ~= nil and current == visit) or state == "running" then render(); return end
    visit, merchantGUID = current, readGUID()
    texts, displayed, refusal = {}, nil, nil
    -- Only a settled order has a remainder; one still settling prefills
    -- this visit itself when its lot is known (finalize).
    local ownRemainder = state == "edit" and carry and carry.guid and carry.guid == merchantGUID
    if ownRemainder then
        for key, left in pairs(carry.quantities) do texts[key] = tostring(left) end
    end
    -- The report lives as long as the remainder it explains: shown where
    -- that remainder is prefilled, kept out of view at another merchant.
    if state == "edit" then
        if ownRemainder and order and report then reportVisit = visit
        elseif carry then reportVisit = nil
        else report, reportVisit = nil, nil end
    end
    if ns.BasketUI and ns.BasketUI.OnMerchantShow then ns.BasketUI.OnMerchantShow() end
    render()
end

function Basket.OnMerchantClosed()
    if state == "running" then Basket.RequestStop(nil) end
    stopField, stopProject = nil, nil
    displayed, refusal = nil, nil
    render()
end

-- Game events: one render on the next frame, only while the view is shown.
function Basket.Refresh()
    if deferredRenderer then deferredRenderer() else render() end
end

if ns.Locale and ns.Locale.OnChanged then
    ns.Locale.OnChanged(function(translate)
        -- Display only, never an action. A refusal belongs to the last click;
        -- a stop reason that is a plain pack string follows the new language.
        refusal = nil
        if report and report.reason then report.reason = translate(report.reason) end
    end)
end
