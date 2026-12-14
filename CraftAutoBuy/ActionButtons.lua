local _, ns = ...
local ActionButtons = {}
ns.ActionButtons = ActionButtons

-- Use the selected number of crafts, including the remaining target of a
-- paused project, rather than the recipe's yield or the possible maximum.
function ActionButtons.CraftText(quantity)
    return ns.L.ACTION_CRAFT .. " × " .. tostring(quantity or 1)
end

-- After an ambiguous stop the old quantity is not a new order. Bind a
-- deliberate edit to the recipe and page where it was made. Focus changes,
-- automated SetValue calls and a click on the native button are not edits.
function ActionButtons.RequireQuantity(box, id, key)
    if box.choiceID ~= id or box.choiceKey ~= key then
        box.choiceID, box.choiceKey, box.typedChoice = id, key, nil
        if id then box:SetText("") end
    end
end

function ActionButtons.ReadChoice(box, userInput)
    box.typedChoice = userInput and box:HasFocus() and box:GetText() or nil
end

function ActionButtons.SubmitChoice(box, maximum)
    local text = box.typedChoice
    box.typedChoice = nil
    if not box:HasFocus() then return end
    if not text or box:GetText() ~= text then
        if ns.Print then ns.Print(ns.L.CHOOSE_QUANTITY_AGAIN) end
        return
    end
    local quantity = text:match("^%d+$") and tonumber(text)
    if not quantity or quantity < 1 or quantity > maximum then
        if box.HighlightText then box:HighlightText() end
        if ns.Print then ns.Print(ns.L.INVALID_QUANTITY .. " (" .. (maximum == 1 and "1" or "1–" .. maximum) .. ")") end
        return
    end
    if ns.ConfirmQuantity(box.choiceID, box.choiceKey, quantity) then return quantity end
end

-- A smaller feasible plan can explain a reagent shortfall without losing
-- diagnostics for cooldowns, missing recipe data or other plan errors.
function ActionButtons.MaterialShortfall(plan, maximum, requested, recipes, unknown)
    local errors = plan and plan.errors
    if not errors or #errors ~= 1 or errors[1] ~= "insufficient_reagents"
        or plan.inventoryUnknown or maximum < 1 or maximum >= requested then return nil end
    if unknown and next(unknown)
        and ns.Planner.HasUnknownReagentCount(recipes, ns.vendorItems, plan.recipeID, unknown) then return nil end
    return ns.L.PLAN_PARTIAL_AMOUNT:format(maximum, requested)
end

-- Keep the rendered action intact through focus loss and the live rescan.
function ActionButtons.ClickContext(id, key, quantity, plan, recipes, quote, bankPlan)
    local context = {recipeID = id, professionKey = key, quantity = quantity, quote = quote}
    context.purchases = plan and plan.purchases
    context.withdrawals = bankPlan and bankPlan.bankWithdrawals
    local project = ns.job or ns.pendingStart
    if project then
        context.includeBank = project.catalogueIncludeBank ~= false and not project.ignoreBank
    else
        context.includeBank = not ns.catalogueActive or not ns.CatalogueView or ns.CatalogueView.Get().includeBank ~= false
    end
    local step = plan and plan.steps and plan.steps[1]
    local recipe = step and recipes and recipes[step.recipeID]
    if recipe then
        context.stepID = step.recipeID
        context.batchCount = recipe.canCreateMultiple == false and 1 or step.crafts
        if context.batchCount and (context.stepID ~= id or context.batchCount ~= quantity) then
            context.nextStep = ns.L.CRAFT_NEXT_STEP:format(recipe.name or ns.L.RECIPE_FALLBACK:format(step.recipeID), context.batchCount)
        end
    end
    return context
end

-- The Stop/Cancel tooltip is drawn when the pointer enters, but what a click
-- does can change under a still pointer: the basket ends the check of its
-- lot, the batch passes its confirmation delay, a recipe cast starts. While
-- the button owns the tooltip, a light check redraws it when its text changes.
local TOOLTIP_CHECK = 0.1
-- A second click of a double click, or a click decided on a text that was
-- just replaced, comes within this delay of the first click or of the change
-- (Blizzard's store refuses a "lazy double-click" within 0.5 s). Not a
-- measure of the player: a margin.
local CLICK_HOLD = 1
-- A genuine new hover shows the current instruction. Still protect against
-- pointer jitter and direct Buy <-> Craft double clicks. A refused click
-- starts the full one-second hold, as stated in the chat message.
local DOUBLE_CLICK = 0.5
-- The last click on a Stop/Cancel button, on either page: when, and whether
-- it kept the project (it stopped the purchase, or did nothing).
local lastCancelClick

-- "keep" and "basket": the drawn text says that a click keeps the project.
local function keeps(announced) return announced == "keep" or announced == "basket" end
-- The client clock; without it no delay applies.
local function clock() return type(GetTime) == "function" and GetTime() or nil end

-- A spell interruption or the natural end of a batch can swap Stop for
-- another button under the pointer without any previous click on Stop.
-- Do not apply this delay on first opening a page or on a regular refresh.
function ActionButtons.TrackStop(button, cancel, stopping)
    if not stopping and button.cabHadStop and cancel:IsShown() and (not cancel.IsVisible or cancel:IsVisible()) then
        button.cabReplacedAt = clock()
    end
    button.cabHadStop = stopping and true or false
end

local function justReplaced(button)
    local time = button.cabReplacedAt and clock()
    return time and time - button.cabReplacedAt < DOUBLE_CLICK
end

-- True during the delay that follows a click on Stop/Cancel: the Create or
-- Buy button that takes its place under the pointer must not act on the
-- second click of a double click. A click refused by this delay starts it
-- again: a burst of clicks never turns into a craft or a purchase. The second
-- value is true for a refusal that follows another one (said once per burst).
local heldActionAt, lastAction
local function actionHeld(intent)
    local time = clock()
    if time == nil then return false end
    local repeated = heldActionAt ~= nil and time - heldActionAt < CLICK_HOLD
    local recent = repeated or (lastCancelClick ~= nil and time - lastCancelClick.at < CLICK_HOLD)
        or (lastAction and lastAction.rejected and time - lastAction.at < CLICK_HOLD)
        or (lastAction and lastAction.intent ~= intent and time - lastAction.at < DOUBLE_CLICK)
    if recent then heldActionAt = time end
    return recent, repeated
end

local function ownsTooltip(button)
    local tip = GameTooltip
    if not tip or type(tip.IsOwned) ~= "function" or not tip:IsOwned(button) then return false end
    if type(tip.IsShown) == "function" and not tip:IsShown() then return false end
    return true
end

-- Only redraw the tooltip this control still owns. A render can replace the
-- action, its quote or the whole button without generating another OnEnter.
function ActionButtons.RefreshTooltip(button, render)
    if not ownsTooltip(button) then return end
    if not render or (button.IsVisible and not button:IsVisible())
        or (button.IsShown and not button:IsShown()) then
        GameTooltip:Hide()
    else
        render(button)
    end
end

-- Mouse-down and OnClick can straddle a render. Copy only the player's
-- decision, never the mutable merchant catalogue or the entire recipe plan.
local function copyAmounts(items)
    if not items then return end
    local copy = {}
    for id, quantity in pairs(items) do copy[id] = quantity end
    return copy
end

local function sameAmounts(a, b)
    if not a or not b then return a == b end
    for id, quantity in pairs(a) do if b[id] ~= quantity then return false end end
    for id in pairs(b) do if not a[id] then return false end end
    return true
end

local function rememberPress(button, mouse)
    if mouse ~= "LeftButton" then return end
    local c = button.clickContext or {}
    local quote = c.quote or {}
    button.cabPress = {
        tooSoon = justReplaced(button),
        cancelled = (button.IsEnabled and not button:IsEnabled())
            or (ns.InCombat and ns.InCombat()) or (InCombatLockdown and InCombatLockdown()),
        intent = button.actionIntent, recipe = c.recipeID, profession = c.professionKey,
        quantity = c.quantity, step = c.stepID, batch = c.batchCount,
        buyOnly = button.buyOnly or button.purchaseOnly, partial = button.partialPurchase,
        bank = c.includeBank, warning = button.bankMessage, withdrawals = copyAmounts(c.withdrawals),
        requested = copyAmounts(c.purchases), items = copyAmounts(quote.purchaseQuantities),
        basket = copyAmounts(quote.basket), total = quote.totalCost,
    }
end

local function matchesPress(button, press)
    local c = button.clickContext
    local quote = c and c.quote or {}
    return c and press.intent == button.actionIntent and press.recipe == c.recipeID
        and press.profession == c.professionKey and press.quantity == c.quantity
        and press.step == c.stepID and press.batch == c.batchCount
        and press.buyOnly == (button.buyOnly or button.purchaseOnly) and press.partial == button.partialPurchase
        and press.bank == c.includeBank and press.warning == button.bankMessage
        and press.total == quote.totalCost and sameAmounts(press.items, quote.purchaseQuantities)
        and sameAmounts(press.basket, quote.basket) and sameAmounts(press.requested, c.purchases)
        and sameAmounts(press.withdrawals, c.withdrawals)
end

function ActionButtons.BindAction(button)
    button:HookScript("OnMouseDown", rememberPress)
    button:HookScript("OnMouseUp", function(self, mouse)
        if mouse ~= "LeftButton" or not self.cabPress then return end
        -- A release outside the control generates no click. Do not retain it
        -- for a later keyboard activation. OnClick can also precede this hook.
        self.cabPress.releasedAt = clock()
        if self.IsMouseOver and not self:IsMouseOver() then self.cabPress.cancelled = true end
    end)
    button:HookScript("OnHide", function(self)
        if self.cabPress then
            self.cabPress.cancelled = true
            self.cabPress.hiddenAt = self.cabPress.hiddenAt or clock()
        end
        ActionButtons.RefreshTooltip(self)
    end)
end

function ActionButtons.AllowAction(button)
    local press, time = button.cabPress, clock()
    button.cabPress = nil
    if (button.IsVisible and not button:IsVisible()) or (button.IsShown and not button:IsShown())
        or (button.IsEnabled and not button:IsEnabled()) then return false end
    local held, repeated = actionHeld(button.actionIntent)
    -- Check mouse-down as well as dispatch. Holding the button beyond the
    -- delay must not authorize the action that replaced Stop. Keyboard
    -- activation has no corresponding mouse-down.
    if held or justReplaced(button) or (press and press.tooSoon and
        (not press.releasedAt or press.releasedAt == time)) then
        heldActionAt = time -- The second half of a refused double click is still unsafe.
        if not repeated and ns.Print then ns.Print(ns.L.ACTION_HELD) end
        return false
    end
    -- Hiding can swallow MouseUp. A later keyboard click on the very same
    -- action is safe again after the hold. A different target still needs
    -- a fresh press, including when OnClick runs before the release hook.
    if press and (not press.releasedAt or press.releasedAt == time)
        and (not matchesPress(button, press) or (press.cancelled and
            not (press.hiddenAt and time and time - press.hiddenAt >= CLICK_HOLD))) then
        -- The next half of this double click must not authorize the
        -- replacement either, even when both actions have the same label.
        heldActionAt = time
        if ns.Print then ns.Print(ns.L.ACTION_HELD) end
        return false
    end
    -- Keyboard activations have no press. In all cases Core still checks the
    -- captured, displayed intent against current inventory and the live scan.
    lastAction = time and {intent = button.actionIntent, at = time,
        rejected = (ns.InCombat and ns.InCombat()) or (InCombatLockdown and InCombatLockdown())} or nil
    return true
end

function ActionButtons.ActionSubmitted()
    -- A bank choice is a separate explicit gesture in its own dialog. The
    -- next action after that approval is not the other half of a double click.
    if ns.bankConfirmation then lastAction = nil end
end

-- A live price/stock read can reject the old action without an intervening
-- render. Give that rejection the same hold as a change during a redraw.
function ActionButtons.ActionRejected()
    if lastAction then lastAction.rejected = true end
end

local function tooltipKey(title, lines, announced)
    return tostring(announced) .. "\n" .. tostring(title) .. "\n" .. table.concat(lines, "\n")
end

-- Note what the drawn text announces: a click compares it with its target.
-- The note lasts while the button owns the tooltip, and so does the check.
local function drawCancelTooltip(button, title, lines, announced)
    local previous = button.cabCancelShown
    local shown = {key = tooltipKey(title, lines, announced), announced = announced}
    -- A text that said the project is kept, replaced by another: a click that
    -- comes just after may still answer the earlier text.
    local time = clock()
    if previous and time and not keeps(announced) then
        if keeps(previous.announced) or previous.announced == "combat" then
            shown.keptUntil = time + CLICK_HOLD
            button.cabReentryUntil = time + DOUBLE_CLICK
        else shown.keptUntil = previous.keptUntil end
    end
    button.cabCancelShown = shown
    button.cabCancelRender(button, title, lines)
end

local function watchCancelTooltip(watcher, elapsed)
    local button = watcher.button
    local shown = button.cabCancelShown
    if not shown then return end
    if not ownsTooltip(button) then button.cabCancelShown = nil; return end
    watcher.wait = (watcher.wait or 0) - (tonumber(elapsed) or 0)
    if watcher.wait > 0 then return end
    watcher.wait = TOOLTIP_CHECK
    local title, lines, announced = ActionButtons.CancelTooltip()
    if shown.key ~= tooltipKey(title, lines, announced) then drawCancelTooltip(button, title, lines, announced) end
end

-- The button inherits InsecureActionButtonTemplate (Forever's supported macro
-- actions outside combat). Keep its native OnClick; hooks only manage CAB state.
function ActionButtons.BindCancel(button)
    if not button or button.cabCancelBound then return button ~= nil end
    button.cabCancelBound = true
    button:SetAttribute("type", "macro")
    button:SetAttribute("useOnKeyDown", false)
    button:SetAttribute("macrotext", "")
    button:RegisterForClicks("LeftButtonUp")
    button:HookScript("OnMouseDown", function(self, mouse)
        if mouse ~= "LeftButton" then return end
        -- A release outside combat must not turn a press that could do
        -- nothing into an abandon, even if the tooltip has since redrawn.
        self.cabCombatPress = (ns.InCombat and ns.InCombat()) or (InCombatLockdown and InCombatLockdown())
    end)
    button:HookScript("OnMouseUp", function(self, mouse)
        if mouse == "LeftButton" and self.IsMouseOver and not self:IsMouseOver() then self.cabCombatPress = nil end
    end)
    button:HookScript("OnHide", function(self) self.cabCombatPress = nil end)
    button:HookScript("PreClick", function(self)
        local combatPress = self.cabCombatPress
        self.cabCombatPress = nil
        self:SetAttribute("macrotext", "")
        self.cabCancelContext = nil
        if (self.IsShown and not self:IsShown()) or (self.IsVisible and not self:IsVisible())
            or (ns.InCombat and ns.InCombat()) or (InCombatLockdown and InCombatLockdown()) then return end
        local job = ns.job
        local context = {job = job, pendingStart = ns.pendingStart, confirmation = ns.bankConfirmation,
            active = job ~= nil or ns.pendingStart ~= nil or ns.bankConfirmation ~= nil
                or (ns.Merchant and ns.Merchant.IsBusy and ns.Merchant.IsBusy()),
            stopRequested = false}
        self.cabCancelContext = context
        if combatPress then context.active, context.changed = false, true; return end
        local pending = job and job.pending
        local eligible = false
        if pending and ns.API and ns.API.CanStopCraft then
            local ok, value = pcall(ns.API.CanStopCraft, pending.recipeID)
            eligible = ok and value == true
        end
        -- A click that would now abandon the project does not, and the new
        -- text asks for a new click, while the open tooltip says that the
        -- project is kept, during the delay after that text was replaced, and
        -- during the delay after a click that kept it (a double click). In
        -- those delays a click on a recipe cast still stops it, and keeps the
        -- project. Within a second of Create (the second click of a double
        -- click on Create lands here): before the first cast of the batch has
        -- started, no stop can be requested yet and the click would only drop
        -- the tracking of that batch, so it does nothing; once a recipe cast
        -- can be stopped, request that stop and keep the project. A start
        -- with no readable bar and no end still needs the same protection.
        -- Between completed casts the normal Stop behavior applies.
        local target = ns.CancelTarget and ns.CancelTarget(eligible)
        context.target = target
        local shown = ownsTooltip(self) and self.cabCancelShown or nil
        local time = clock()
        local heldByText = shown and (keeps(shown.announced) or shown.announced == "combat")
        local heldByDelay = (shown and time and shown.keptUntil and time < shown.keptUntil)
            -- GetTime is sampled by frame. Round this half-second comparison
            -- to milliseconds so exact boundaries survive fractional frames.
            or (shown and time and self.cabReentryUntil and math.floor((self.cabReentryUntil - time)*1000 + 0.5) > 0)
            or (time and lastCancelClick and lastCancelClick.kept and time - lastCancelClick.at < CLICK_HOLD)
        -- No cast of this batch seen yet (no start, no success), and the client
        -- has not reported its end.
        local notStarted = target == "batch" and pending and not eligible and not pending.sawStart
            and not pending.succeeded and not pending.stopped
        local launching = target == "batch" and pending
            and (eligible or not pending.sawStart or (pending.openCount or 0) > 0)
            and time and type(pending.started) == "number" and time - pending.started < CLICK_HOLD
        if target and ((shown and shown.announced == "combat")
            or (target ~= "basket" and (heldByText or heldByDelay or launching))) then
            context.active, context.changed = false, true
            if eligible and not heldByText then
                self:SetAttribute("macrotext", "/stopcasting")
                context.stopCast = true
            elseif notStarted and not heldByText then
                -- Nothing has changed on screen: say why the click did nothing.
                context.notStarted = true
            end
            return
        end
        if eligible then
            self:SetAttribute("macrotext", "/stopcasting")
            context.stopRequested = true
        end
    end)
    button:HookScript("PostClick", function(self)
        local context = self.cabCancelContext
        self.cabCancelContext = nil
        self:SetAttribute("macrotext", "")
        local time = clock()
        local refusedCombat = not context and ((ns.InCombat and ns.InCombat()) or (InCombatLockdown and InCombatLockdown()))
        lastCancelClick = time and {at = time,
            kept = refusedCombat or (context ~= nil and (context.changed == true or context.target == "basket"))} or nil
        -- In combat the button acts on nothing (PreClick): say so once per click.
        if refusedCombat then
            if ns.Print then ns.Print(ns.L.ACTION_BLOCKED_COMBAT) end
            return
        end
        if context and context.changed then
            -- Redraw only an open tooltip: a refused /click opens none.
            if ownsTooltip(self) then ActionButtons.ShowCancelTooltip(self) end
            if ns.Print then
                ns.Print(context.stopCast and ns.L.STOP_CAST_KEEPS_PROJECT
                    or context.notStarted and ns.L.STOP_BATCH_NOT_STARTED or ns.L.STOP_ACTION_CHANGED)
            end
            return
        end
        if not context or not context.active or ns.job ~= context.job
            or ns.pendingStart ~= context.pendingStart or ns.bankConfirmation ~= context.confirmation then return end
        ns.Cancel(context.stopRequested)
    end)
    return true
end

-- Title and lines of the Cancel/Stop button's tooltip on both pages: what a
-- click does now (Core.CancelTarget). The title is the button's own label.
-- The native page has no status line: a missing confirmation is explained here.
-- The third value names what the text announces; "keep" and "basket": the
-- project is kept (the purchase stops, or is already stopping).
function ActionButtons.CancelTooltip()
    local L = ns.L
    local job = ns.job
    local title = job and job.pending and L.STOP_BATCH or L.CANCEL
    -- In combat a click acts on nothing (PreClick).
    if (ns.InCombat and ns.InCombat()) or (InCombatLockdown and InCombatLockdown()) then
        return title, {L.ACTION_BLOCKED_COMBAT}, "combat"
    end
    local target, basketState
    local pending = job and job.pending
    -- The same question as the PreClick: a click on a recipe cast arms /stopcasting.
    local armed = false
    if pending and ns.API and ns.API.CanStopCraft then
        local ok, eligible = pcall(ns.API.CanStopCraft, pending.recipeID)
        armed = ok and eligible == true
    end
    if ns.CancelTarget then target, basketState = ns.CancelTarget(armed)
    elseif pending then target = "batch" end
    if target == "batch" then return title, {L.STOP_BATCH_HELP}, "batch" end
    -- The purchase is already stopping: a click keeps the project (ns.Cancel).
    if target == "basket" and basketState == "stopping" and job then
        return title, {L.BASKET_STOP_KEEPS_PROJECT}, "keep"
    end
    -- The basket buys: a click stops the purchase and keeps the project.
    if target == "basket" and job then return title, {L.BASKET_STOP_HELP}, "basket" end
    -- Without a project, a purchase already stopping has nothing left to stop.
    if target == "basket" and basketState == "stopping" then
        local progress = ns.Basket and ns.Basket.ProgressText and ns.Basket.ProgressText()
        if progress then return title, {progress}, "operation" end
    end
    if target == "pending" then
        local lines = {}
        local status, detail = ns.PendingCraftStatus()
        if status then lines[#lines + 1] = status end
        if detail then lines[#lines + 1] = detail end
        lines[#lines + 1] = L.STOP_PENDING_HELP
        return title, lines, "pending"
    end
    return title, {L.CANCEL_OPERATION_HELP}, "operation"
end

-- Draw the Stop tooltip with the renderer its page gave BindCancelTooltip: a
-- new reading (a new hover, or the redraw after a refused click, which holds
-- the next click by itself). A quick re-entry keeps the shorter jitter guard.
function ActionButtons.ShowCancelTooltip(button)
    if not button or type(button.cabCancelRender) ~= "function" or not GameTooltip then return end
    button.cabCancelShown = nil
    drawCancelTooltip(button, ActionButtons.CancelTooltip())
    if button.cabCancelWatcher then button.cabCancelWatcher.wait = TOOLTIP_CHECK end
end

-- render(button, title, lines) draws the tooltip in the page's style. The
-- check runs in a child frame, so only while the button is shown, and does
-- nothing unless the button owns the tooltip. Neither the button's type nor
-- its secure attributes change.
function ActionButtons.BindCancelTooltip(button, render)
    if not button or type(render) ~= "function" then return false end
    button.cabCancelRender = render
    if not button.cabCancelWatcher and CreateFrame then
        button:HookScript("OnLeave", function(self)
            -- The pointer may leave before the next tooltip poll notices
            -- that the order settled. Protect a rapid return in that case too.
            local shown, time = self.cabCancelShown, clock()
            if shown and (keeps(shown.announced) or shown.announced == "combat") and time then
                self.cabReentryUntil = time + DOUBLE_CLICK
            end
        end)
        local watcher = CreateFrame("Frame", nil, button)
        watcher.button = button
        watcher:SetScript("OnUpdate", watchCancelTooltip)
        button.cabCancelWatcher = watcher
    end
    return true
end

local function positiveID(value)
    return type(value) == "number" and not (issecretvalue and issecretvalue(value))
        and value > 0 and value < math.huge and value == math.floor(value)
end

function ActionButtons.ProfessionCastIdle()
    if type(UnitCastingInfo) ~= "function" or type(UnitChannelInfo) ~= "function" then return false end
    for _, read in ipairs({UnitCastingInfo, UnitChannelInfo}) do
        local ok, name = pcall(read, "player")
        if not ok or (issecretvalue and issecretvalue(name)) or name ~= nil then return false end
    end
    return true
end

local function professionClickAvailable()
    return not (ns.InCombat and ns.InCombat()) and not (InCombatLockdown and InCombatLockdown())
        and not ns.job and not ns.pendingStart and not ns.bankConfirmation
        and not (ns.Merchant and ns.Merchant.IsBusy and ns.Merchant.IsBusy())
        and not (ns.BankTransfer and ns.BankTransfer.IsBusy and ns.BankTransfer.IsBusy())
        and ActionButtons.ProfessionCastIdle()
end

local function professionParent(key)
    if not positiveID(key) then return nil end
    if ns.API and ns.API.GetProfessionParentKey then
        local ok, parent = pcall(ns.API.GetProfessionParentKey, key)
        if ok and positiveID(parent) then return parent end
        return nil
    end
    return key
end

local function usableProfessionControl(button)
    return not (button.IsShown and not button:IsShown())
        and not (button.IsVisible and not button:IsVisible())
        and not (button.IsEnabled and not button:IsEnabled())
end

local function matchesProfessionSelection(id, parent)
    return positiveID(ns.selectedID) and ns.selectedID == id
        and professionParent(ns.selectedProfessionKey or ns.professionKey) == parent
end

-- Selection happens before the native spell action. A render caused by that
-- selection can recycle the row, so retain the clicked identity and recheck it
-- before arming anything. Browsing remains available during combat/transfers.
local function selectProfessionRecipe(button, selectRecipe)
    if not usableProfessionControl(button)
        or (ns.CanSelectRecipe and not ns.CanSelectRecipe()) then return end
    local entry = button.entry
    if type(entry) ~= "table" or (issecretvalue and issecretvalue(entry)) then return end
    local id, key = entry.recipeID, entry.professionKey
    local parent = professionParent(key)
    if not positiveID(id) or not parent then return end
    if selectRecipe(button, id, key) ~= true then return end
    entry = button.entry
    if not usableProfessionControl(button) or not matchesProfessionSelection(id, parent)
        or type(entry) ~= "table" or (issecretvalue and issecretvalue(entry))
        or not positiveID(entry.recipeID) or entry.recipeID ~= id
        or professionParent(entry.professionKey) ~= parent then return end
    return id, key, parent
end

-- Both controls retain the client's native spell-action OnClick. No
-- OpenTradeSkill call, artificial pending switch or crafting intent is involved.
local function bindProfession(button, selectRecipe)
    if not button or button.cabProfessionBound then return button ~= nil end
    button.cabProfessionBound = true
    button:SetAttribute("type", "spell")
    button:SetAttribute("useOnKeyDown", false)
    button:SetAttribute("spell", nil)
    button:RegisterForClicks("LeftButtonUp")
    button:HookScript("PreClick", function(self)
        self:SetAttribute("spell", nil)
        self.cabProfessionContext = nil
        local id, key, parent
        if selectRecipe then
            id, key, parent = selectProfessionRecipe(self, selectRecipe)
        else
            id, key = ns.selectedID, ns.selectedProfessionKey or ns.professionKey
            parent = professionParent(key)
        end
        if not usableProfessionControl(self) or not professionClickAvailable() then return end
        if not positiveID(id) or not parent or not ns.API then return end
        local context = {recipeID = id, professionKey = key, parent = parent}
        local ownOK, own = pcall(ns.API.IsOwnProfession)
        local keyOK, currentKey = pcall(ns.API.GetProfessionKey)
        if not ownOK or (issecretvalue and issecretvalue(own)) or type(own) ~= "boolean" or not keyOK then return end
        if own and not professionParent(currentKey) then return end
        local closed = ns.IsProfessionClosed and ns.IsProfessionClosed()
        if not closed and ownOK and own == true and keyOK and professionParent(currentKey) == parent then
            -- Recasting an already open profession can close/toggle its source.
            -- Ordinary same-source recipe clicks need no scan. Parent/child
            -- selections can still require a real scan to normalize their key.
            if not selectRecipe or currentKey ~= key then self.cabProfessionContext = context end
            return
        end
        if not ns.API.GetProfessionOpenSpell then return end
        local ok, spell = pcall(ns.API.GetProfessionOpenSpell, key)
        if not ok or not positiveID(spell) then return end
        self:SetAttribute("spell", spell)
        context.restoreCatalogue = ns.catalogueActive == true
        context.quantity = ns.quantity
        self.cabProfessionContext = context
    end)
    button:HookScript("PostClick", function(self)
        local context = self.cabProfessionContext
        self.cabProfessionContext = nil
        self:SetAttribute("spell", nil)
        if not context or not professionClickAvailable() then return end
        -- A native source switch may synchronously close/show the book and
        -- clear its selection. Restore only this clicked CAB view; the UI
        -- validates its saved target before reclaiming the page and quantity.
        local ui = ns.UI
        if context.restoreCatalogue and ui and ui.RestoreAfterProfessionClick
            and (ns.catalogueActive ~= true or (ui.IsActive and not ui.IsActive())) then
            if not ui.RestoreAfterProfessionClick(context.recipeID, context.professionKey, context.quantity) then return end
        end
        if not matchesProfessionSelection(context.recipeID, context.parent) then return end
        if ns.ProfessionOpenClicked then ns.ProfessionOpenClicked(context.recipeID, context.professionKey) end
    end)
    return true
end

function ActionButtons.BindProfession(button)
    return bindProfession(button)
end

function ActionButtons.BindRecipeProfession(button, selectRecipe)
    if type(selectRecipe) ~= "function" then return false end
    return bindProfession(button, selectRecipe)
end
