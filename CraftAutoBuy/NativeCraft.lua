local _, ns = ...
local L = ns.L
local NativeCraft = {}
ns.NativeCraft = NativeCraft

-- Forever: ProfessionsCraftingPageMixin creates CreateButton/CreateAllButton;
-- Create reads CreateMultipleInputBox:GetValue(), a NumericInputSpinnerTemplate.
-- Separate sibling controls leave native scripts and crafting APIs untouched.
local state, refreshing

-- Block native clicks too, including recipes CAB does not replace. Never
-- rewrite native OnClick handlers or their readiness/enablement state.
local function transferClickGuards()
    local blocked = ns.BankTransfer and ns.BankTransfer.IsBusy and ns.BankTransfer.IsBusy()
    if blocked and not state.transferGuards then
        state.transferGuards = {}
        for index=1,2 do
            local original = state.originals[index]
            local guard = CreateFrame("Frame", nil, original)
            guard:SetAllPoints(original)
            guard:SetFrameLevel(original:GetFrameLevel()+5)
            if guard.EnableMouse then guard:EnableMouse(true) end
            guard:SetScript("OnMouseDown",function() end)
            guard:SetScript("OnMouseUp",function() end)
            guard:SetScript("OnEnter",function(self)
                if GameTooltip then
                    GameTooltip:SetOwner(self,"ANCHOR_TOP")
                    GameTooltip:SetText(L.BANK_TRANSFER_BUSY)
                    GameTooltip:Show()
                end
            end)
            guard:SetScript("OnLeave",function() if GameTooltip then GameTooltip:Hide() end end)
            state.transferGuards[index]=guard
        end
    end
    for _, guard in ipairs(state.transferGuards or {}) do guard:SetShown(blocked and true or false) end
end

local function clamp(value, maximum)
    value = tonumber(value)
    if not value or value ~= value or value == math.huge or value == -math.huge
        or (issecretvalue and issecretvalue(value)) then value = 1 end
    return math.max(1, math.min(maximum or 1000, math.floor(value)))
end

local function shown(frame)
    return frame and (not frame.IsShown or frame:IsShown())
end

-- ForeverRecipes 2.12 masks the native schematic without changing its
-- selection. Read the mask on the native output icon without changing
-- its alpha or depending on the addon's private panel.
local function masked()
    local page = state and state.page
    if not page or type(ForeverRecipes) ~= "table" or ForeverRecipes.page ~= page then return false end
    local form = page.SchematicForm
    local icon = form and form.OutputIcon
    if not icon or not icon.GetAlpha then return false end
    local ok, alpha = pcall(icon.GetAlpha, icon)
    return ok and not (issecretvalue and issecretvalue(alpha)) and alpha == 0
end

local function canSyncMask(page)
    return type(ForeverRecipes) == "table" and ForeverRecipes.page == page
        and not (ns.InCombat and ns.InCombat()) and not (InCombatLockdown and InCombatLockdown())
end

function NativeCraft.ActionCovered()
    local filter = ns.NativeRecipeFilter
    return (filter and filter.CoversNativeRecipe and filter.CoversNativeRecipe()) or masked()
end

local function setText(button, value)
    if button.SetTextToFit then button:SetTextToFit(value) else button:SetText(value) end
end

local function captureVisibility()
    if masked() then return end -- Ignore another addon's temporary Hide calls.
    for index, original in ipairs(state.originals) do
        state.visible[index] = state.reshown[index] or shown(original)
        state.reshown[index] = nil
    end
end

local function restore()
    if not state then return end
    for _, control in ipairs(state.controls) do control:Hide() end
    if state.active then
        state.active = false
        local covered = masked()
        for index, original in ipairs(state.originals) do
            if not covered and (state.visible[index] or state.reshown[index]) then original:Show() else original:Hide() end
            state.reshown[index] = nil
        end
    end
    ns.ActionButtons.RequireQuantity(state.quantity, nil, nil)
    state.overrideQuantity = nil
    state.recipeID, state.createQuote, state.allQuote = nil, nil, nil
end

local function current()
    -- Combat lockdown only starts after PLAYER_REGEN_DISABLED: also follow the event.
    local inCombat = ns.InCombat and ns.InCombat() or (InCombatLockdown and InCombatLockdown())
    if not state or ns.catalogueActive or inCombat then return nil end
    if ns.Sidebar and ns.Sidebar.IsGamepadMode and ns.Sidebar.IsGamepadMode() then return nil end
    local page = state.page
    if not shown(page) or (page.IsVisible and not page:IsVisible()) then return nil end
    if not ns.API.IsOwnProfession() or ns.API.GetProfessionKey() ~= ns.professionKey then return nil end
    local id = ns.API.SelectedRecipeID()
    if not id then return nil end
    local recipe = id and ns.recipes and ns.recipes[id]
    return id, recipe
end

local function quotePlan(plan)
    if not plan or not plan.craftable then return false, L.PLAN_UNAVAILABLE, nil, nil, nil, plan end
    local bankMessage = ns.Bank and ns.Bank.Message(plan)
        or (ns.BankPurchaseWarning and ns.BankPurchaseWarning(ns.recipes, plan))
    if bankMessage then
        if ns.Bank.Purchase then
            local purchasePlan, quote, allowed, reason = ns.Bank.Purchase(ns.recipes, plan)
            if purchasePlan then return allowed, reason, quote, bankMessage, nil, purchasePlan, true end
        end
        local alternativePlan, alternativeQuote, allowed, reason = ns.Bank.Alternative(ns.recipes, plan)
        return allowed, allowed and L.BANK_OVERRIDE_NOTICE or reason,
            (ns.PurchaseQuote or ns.Merchant.Quote)(plan.purchases), bankMessage, alternativeQuote, alternativePlan
    end
    if not next(plan.purchases or {}) then return true, nil, nil, nil, nil, plan end
    local quote = (ns.PurchaseQuote or ns.Merchant.Quote)(plan.purchases)
    if not CraftAutoBuyDB or CraftAutoBuyDB.autoBuy ~= true then
        return false, L.CATALOG_AUTO_BUY_DISABLED, quote, nil, nil, plan
    end
    -- A timed-out order blocks every merchant: say so even with the vendor closed.
    if quote.unconfirmed and ns.Merchant.HasUnconfirmedOrder and ns.Merchant.HasUnconfirmedOrder() then
        return false, L.PURCHASE_STILL_UNCONFIRMED, quote, nil, nil, plan
    end
    if not ns.Merchant.IsOpen() then return false, L.OPEN_MERCHANT_NEEDED, quote, nil, nil, plan end
    return quote.canBuy == true, ns.Merchant.QuoteReason(quote), quote, nil, nil, plan
end

local function craftReadiness(id, plan)
    if ns.CraftReadiness then return ns.CraftReadiness(id, plan) end
    return ns.API.RecipeReady(id)
end

local function purchaseOnly(ready, kind, plan)
    return not ready and kind == "requirements" and plan and next(plan.purchases or {}) ~= nil or false
end

local function busy()
    return ns.pendingStart ~= nil or ns.bankConfirmation ~= nil or ns.Merchant.IsBusy()
        or (ns.job and (ns.job.running or ns.job.pending or ns.job.awaitingPurchase))
end

-- This page has no status line: the Stop tooltip names what a click does.
-- ActionButtons redraws it while the pointer rests on the button.
local function cancelTooltip(button, title, lines)
    GameTooltip:SetOwner(button, "ANCHOR_TOP")
    GameTooltip:SetText(title)
    if state.selectionConflict and button.cabCancelShown and button.cabCancelShown.announced == "operation" then
        GameTooltip:AddLine(L.PROJECT_PAUSED_SELECTION, 1, .82, 0, true)
    end
    for _, line in ipairs(lines) do GameTooltip:AddLine(line, 1, 1, 1, true) end
    GameTooltip:Show()
end

local function showTooltip(button)
    if not GameTooltip then return end
    if button == state.cancelButton then
        ns.ActionButtons.ShowCancelTooltip(button)
        return
    end
    local reason = button.reason
    local quote = button.alternativeQuote or state.createQuote
    GameTooltip:SetOwner(button, "ANCHOR_TOP")
    if state.quantity.choiceID then
        GameTooltip:SetText(L.ACTION_CRAFT)
        GameTooltip:AddLine(L.CHOOSE_QUANTITY_AGAIN, 1, .82, 0, true)
        GameTooltip:Show()
        return
    end
    if button == state.all then
        GameTooltip:SetText(L.MAX_QUANTITY)
        GameTooltip:AddLine(L.MAX_QUANTITY_HELP, 1, 1, 1, true)
        GameTooltip:Show()
        return
    end
    local buying = button.actionIntent == "buy"
    GameTooltip:SetText(button.partialPurchase and L.ACTION_BUY_HERE or buying and L.ACTION_BUY or ns.ActionButtons.CraftText(button.craftQuantity))
    GameTooltip:AddLine(button.partialPurchase and L.ACTION_BUY_HERE_HELP or buying and L.ACTION_BUY_HELP or L.ACTION_CRAFT_HELP, 1, 1, 1, true)
    if buying and button.clickContext then
        GameTooltip:AddLine(L.BUY_FOR_CRAFTS:format(button.clickContext.quantity), 1, 1, 1, true)
    end
    if not buying and button.clickContext and button.clickContext.nextStep then
        GameTooltip:AddLine(button.clickContext.nextStep, 1, 1, 1, true)
    end
    -- Reagent rows already identify bank stock. Keep the detailed warning in
    -- the action tooltip, where it cannot overlap reagent names, prices or tracking.
    if button.bankMessage then GameTooltip:AddLine(button.bankMessage, 1, .82, 0, true) end
    if button.requirementReason then GameTooltip:AddLine(button.requirementReason, 1, .4, .4, true) end
    if reason and reason ~= button.bankMessage and reason ~= button.requirementReason then
        GameTooltip:AddLine(reason, 1, .4, .4, true)
    end
    if quote and ns.UI and ns.UI.CostSummary then
        GameTooltip:AddLine(ns.UI.CostSummary(quote, reason, button.plan), 1, 1, 1, true)
    end
    GameTooltip:Show()
end

local function click()
    if NativeCraft.ActionCovered() then
        state.create.cabPress = nil
        if ns.Print then ns.Print(L.ACTION_COVERED) end
        return
    end
    if not ns.ActionButtons.AllowAction(state.create) then return end
    local intendedPurchaseOnly = state.create.buyOnly == true
    local intendedAction = state.create.actionIntent
    local rendered = state.create.clickContext
    NativeCraft.Refresh() -- Revalidate current form/stock/price before any action.
    if not state.active then
        ns.ActionButtons.ActionRejected()
        if ns.Print then ns.Print(L.ACTION_CHANGED) end
        return
    end
    -- A delivery or a removed reagent must not turn the label clicked into
    -- the opposite action. Core checks again after its own live recipe scan.
    local live = state.create.clickContext
    if intendedAction ~= state.create.actionIntent or not rendered or not live
        or rendered.recipeID ~= live.recipeID or rendered.professionKey ~= live.professionKey
        or rendered.quantity ~= live.quantity or (intendedAction == "craft" and
        (rendered.stepID ~= live.stepID or rendered.batchCount ~= live.batchCount)) then
        ns.ActionButtons.ActionRejected()
        if ns.Print then ns.Print(L.ACTION_CHANGED) end
        return
    end
    if not state.create:IsEnabled() then
        if state.create.reason and ns.Print then ns.Print(state.create.reason) end
        return
    end
    local id = ns.API.SelectedRecipeID()
    if id ~= state.recipeID then return end
    state.quantity:ClearFocus()
    ns.StartNative(id, rendered.quantity, intendedPurchaseOnly, intendedAction, rendered)
    ns.ActionButtons.ActionSubmitted()
end

local function selectMaximum()
    if NativeCraft.ActionCovered() then return end
    NativeCraft.Refresh()
    if not state.active or not state.all:IsEnabled() or NativeCraft.ActionCovered() then return end
    state.quantity:ClearFocus()
    state.quantity:SetValue(state.maximum)
    NativeCraft.Refresh()
end

function NativeCraft.GetQuantity(recipeID)
    if not state or not state.active or state.quantity.choiceID or state.recipeID ~= recipeID or ns.catalogueActive
        or ns.API.SelectedRecipeID() ~= recipeID then return nil end
    return clamp(state.quantity:GetValue())
end

function NativeCraft.GetQuote(recipeID)
    if NativeCraft.GetQuantity(recipeID) ~= nil then return state.createQuote end
end

function NativeCraft.Install()
    if state then return true end
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    if not page or not page.CreateButton or not page.CreateAllButton or not page.CreateMultipleInputBox
        or not hooksecurefunc or not ns.API then return false end
    state = {page = page, active = false, visible = {}, reshown = {},
        originals = {page.CreateButton, page.CreateAllButton, page.CreateMultipleInputBox}}
    local template = page.GetButtonTemplate and page:GetButtonTemplate() or "UIPanelButtonTemplate"
    local create = CreateFrame("Button", "CraftAutoBuyNativeCreateButton", page, template)
    local all = CreateFrame("Button", "CraftAutoBuyNativeCreateAllButton", page, template)
    local quantity = CreateFrame("EditBox", "CraftAutoBuyNativeQuantityInput", page, "NumericInputSpinnerTemplate")
    local cancel = CreateFrame("Button", "CraftAutoBuyNativeCancelButton", page, template .. ",InsecureActionButtonTemplate")
    state.create, state.all, state.quantity = create, all, quantity
    state.cancelButton = cancel
    state.controls = {create, all, quantity, cancel}
    NativeCraft.CreateButton, NativeCraft.CreateAllButton, NativeCraft.QuantityInput = create, all, quantity
    NativeCraft.MaxButton, NativeCraft.CancelButton = all, cancel
    for index, control in ipairs({create, all, quantity}) do
        local original = state.originals[index]
        control:SetAllPoints(original)
        control:SetFrameLevel(original:GetFrameLevel() + 1)
        control:Hide()
    end
    -- Quantity first, Max next, then an action fitted to the localized label.
    quantity:ClearAllPoints()
    quantity:SetPoint("LEFT", state.originals[2], "LEFT", 24, 0)
    quantity:SetSize(40, 24)
    all:ClearAllPoints()
    all:SetPoint("LEFT", state.originals[2], "LEFT", 98, 0)
    all:SetSize(44, 24)
    create:ClearAllPoints()
    create:SetPoint("LEFT", all, "RIGHT", 12, 0)
    create:SetHeight(24)
    cancel:SetPoint("LEFT", all, "RIGHT", 12, 0)
    cancel:SetHeight(24)
    cancel:SetFrameLevel(create:GetFrameLevel() + 1)
    cancel:Hide()
    quantity:SetAutoFocus(false)
    quantity:SetMaxLetters(4)
    quantity.clampIfInputExceedsRange = true
    quantity.highlightIfInputExceedsRange = true
    quantity:SetMinMaxValues(1, 1000)
    quantity:SetValue(1)
    -- Only the CAB-owned spinner. Arrows, wheel and repeat clicks all
    -- eventually call SetValue. Do not let them write a number which
    -- would look actionable but is not an explicit edit.
    local setValue = quantity.SetValue
    quantity.SetValue = function(self, value)
        if not self.choiceID then return setValue(self, value) end
    end
    -- The spinner normally clamps empty or invalid input to one. In the
    -- explicit-choice state leave the user's text intact until Enter instead.
    local spinnerChanged = quantity.GetScript and quantity:GetScript("OnTextChanged")
    quantity:SetScript("OnTextChanged", function(self, userInput)
        if self.choiceID then ns.ActionButtons.ReadChoice(self, userInput)
        elseif spinnerChanged then spinnerChanged(self, userInput) end
    end)
    quantity:HookScript("OnEditFocusLost", function(self)
        if self.choiceID then self.typedChoice = nil; self:SetText("") end
    end)
    quantity:SetOnValueChangedCallback(function()
        -- Forever's NumericInputSpinner invokes this after updating currentValue
        -- for both keyboard input and arrow SetValue calls. Avoid observing the
        -- nested OnTextChanged events generated by SetNumber.
        if not refreshing and not quantity.choiceID then
            state.overrideQuantity = nil
            local job = ns.job
            if job and state.active and job.recipeID == current()
                and job.professionKey == ns.professionKey and not busy()
                and ns.CanEditQuantity and ns.CanEditQuantity() and ns.SetQuantity then
                -- Once a job exists, its remaining quantity is authoritative.
                -- Forward an allowed edit before refreshing from that value.
                ns.SetQuantity(clamp(quantity:GetValue()))
            end
            NativeCraft.Refresh()
            if ns.NativeUI and ns.NativeUI.Refresh then ns.NativeUI.Refresh() end
        end
    end)
    quantity:HookScript("OnEnterPressed", function(self)
        if self.choiceID then
            if NativeCraft.ActionCovered() or self.choiceID ~= current() then self:ClearFocus(); return end
            local chosen = ns.ActionButtons.SubmitChoice(self, state.multiple and 1000 or 1)
            if not chosen then return end
            state.overrideQuantity = chosen
        end
        self:ClearFocus()
        NativeCraft.Refresh()
    end)
    quantity:HookScript("OnEscapePressed", function(self) self:ClearFocus() end)
    create:SetScript("OnClick", click)
    ns.ActionButtons.BindAction(create)
    all:SetScript("OnClick", selectMaximum)
    ns.ActionButtons.BindCancel(cancel)
    ns.ActionButtons.BindCancelTooltip(cancel, cancelTooltip)
    for _, button in ipairs({create, all, cancel}) do
        if button.SetMotionScriptsWhileDisabled then button:SetMotionScriptsWhileDisabled(true) end
        button:SetScript("OnEnter", showTooltip)
        button:SetScript("OnLeave", function(self)
            if GameTooltip and (not GameTooltip.IsOwned or GameTooltip:IsOwned(self)) then GameTooltip:Hide() end
        end)
    end
    if type(page.ValidateControls) == "function" then
        hooksecurefunc(page, "ValidateControls", function()
            -- Native validation has just recomputed all three visibility flags.
            if state.active then captureVisibility() end
            NativeCraft.Refresh()
        end)
    end
    local form = page.SchematicForm
    if form and type(form.Init) == "function" then hooksecurefunc(form, "Init", NativeCraft.Refresh) end
    -- ForeverRecipes can load later. Its mask has no Blizzard event. Catch
    -- the transition in the same frame when this method can be post-hooked.
    -- A failed hook still leaves both the click checks and the periodic check.
    local icon = form and form.OutputIcon
    if icon and type(icon.SetAlpha) == "function" then
        pcall(hooksecurefunc, icon, "SetAlpha", function()
            if canSyncMask(page) then NativeCraft.CheckCover() end
        end)
    end
    -- ForeverRecipes can show native controls after ValidateControls returns.
    -- Remember their intended visibility for restore, without exposing a
    -- second set of actions while the replacements own the same area.
    for index, original in ipairs(state.originals) do
        original:HookScript("OnShow", function(self)
            if state.active and not refreshing and canSyncMask(page) then
                state.visible[index], state.reshown[index] = true, true
                self:Hide()
                -- On first open under a mask, there was no native visibility
                -- to capture. The unmask can precede this final Show call.
                if index == 3 and state.multiple and not masked() then state.quantity:Show() end
            end
        end)
    end
    page:HookScript("OnShow", NativeCraft.Refresh)
    page:HookScript("OnHide", restore)
    return true
end

local function refresh(keepJob)
    if refreshing or not NativeCraft.Install() then return end
    transferClickGuards()
    refreshing = true
    local id, recipe = current()
    if not id then restore(); refreshing = false; return end
    local conflict = ns.PausedSelectionConflict and ns.PausedSelectionConflict(id, ns.professionKey)
    if not conflict and not keepJob and ns.job and not busy() and (ns.job.recipeID ~= id or ns.job.professionKey ~= ns.professionKey) then
        -- A different native selection abandons a resting project. No cast or
        -- purchase is in flight here, so this never invokes a stop action.
        ns.Cancel()
        id, recipe = current()
        if not id then restore(); refreshing = false; return end
    end
    if not recipe or recipe.supported == false or recipe.hasOptionalSlots then restore(); refreshing = false; return end
    local choice = ns.QuantityChoiceRequired and ns.QuantityChoiceRequired(id, ns.professionKey)
    state.selectionConflict, state.masked = conflict, masked()
    if state.masked and state.quantity:HasFocus() then state.quantity:ClearFocus() end
    local matchingJob = ns.job and ns.job.recipeID == id and ns.job.professionKey == ns.professionKey
    local matchingStart = ns.pendingStart and ns.pendingStart.recipeID == id
        and ns.pendingStart.professionKey == ns.professionKey
    local ignoreBank = (matchingJob and ns.job.ignoreBank) or (matchingStart and ns.pendingStart.ignoreBank)
    local catalogueBankOff = (matchingJob and ns.job.catalogueIncludeBank == false)
        or (matchingStart and ns.pendingStart.catalogueIncludeBank == false)
    local inventory, bank, unknown
    if catalogueBankOff and ns.PlanningStock then inventory, bank, unknown = ns.PlanningStock(ns.recipes)
    elseif ns.Bank and not ignoreBank and not catalogueBankOff then inventory, bank, unknown = ns.Bank.Snapshot(ns.recipes)
    else inventory, unknown = ns.API.Inventory(ns.recipes); bank = {} end
    local limits = ns.API.RecipeLimits and ns.API.RecipeLimits(ns.professionKey)
    local maximum, maximumPlan = ns.Planner.MaxCrafts(ns.recipes, inventory, ns.vendorItems, id, 1000, bank, limits)
    if maximum == 0 and not matchingJob and not choice and not conflict then restore(); refreshing = false; return end

    local changed = not state.active or state.recipeID ~= id
    if not state.active then captureVisibility() end
    local multiple = recipe.canCreateMultiple ~= false
    state.multiple = multiple
    local remaining, token
    if ns.AbandonedQuantity then remaining, token = ns.AbandonedQuantity(id, ns.professionKey) end
    if changed or matchingJob or choice then state.overrideQuantity = nil end
    if remaining and (changed or token ~= state.abandoned) then state.overrideQuantity = remaining end
    state.abandoned = token
    ns.ActionButtons.RequireQuantity(state.quantity, choice and id or nil, choice and ns.professionKey or nil)
    local quantity = changed and state.originals[3]:GetValue() or state.quantity:GetValue()
    if matchingJob then quantity = ns.job.remaining end
    quantity = multiple and clamp(quantity, math.max(maximum, 1)) or 1
    if multiple and state.overrideQuantity then quantity = state.overrideQuantity end
    if matchingJob then quantity = clamp(ns.job.remaining) end
    if choice then
        -- Changing the spinner limits can clamp the previous value and
        -- replace text still being typed. Apply them only after Enter.
        if not state.quantity:HasFocus() then state.quantity:SetText("") end
    else
        state.quantity:SetMinMaxValues(1, math.max(maximum, quantity, 1))
        if not state.quantity:HasFocus() or changed then
            state.quantity:SetValue(quantity)
            -- SetValue does not update text if the committed value was unchanged.
            if state.quantity.GetText and state.quantity:GetText() == "" then state.quantity:SetText(tostring(quantity)) end
        end
    end
    state.active, state.recipeID, state.maximum = true, id, maximum
    for _, original in ipairs(state.originals) do original:Hide() end

    local plan = quantity == maximum and maximumPlan
        or ns.Planner.Plan(ns.recipes, inventory, ns.vendorItems, id, quantity, bank, limits)
    if ns.API.MarkUnknownPurchaseCounts then ns.API.MarkUnknownPurchaseCounts(plan, ns.recipes, unknown) end
    local canCreate, createReason, createQuote, createBank, createAlternative, createPlan, prebuy = quotePlan(plan)
    local ready, reason, kind = craftReadiness(id, createPlan)
    -- A blocked replacement purchase is still priced in the tooltip. The
    -- disabled button describes the plan that uses the player's bank stock.
    local actionPlan = canCreate and createPlan or plan
    local actionQuote = canCreate and createAlternative or createQuote
    local partialPurchase = actionQuote and actionQuote.partial == true
    local buyOnly = ((prebuy or partialPurchase) and (ready or kind == "requirements")) or purchaseOnly(ready, kind, createPlan)
    local idle = not busy() and (not ns.job or matchingJob)
    local canEdit = idle and (not ns.CanEditQuantity or ns.CanEditQuantity())
    if matchingJob and canEdit and createReason == L.PLAN_UNAVAILABLE then
        createReason = ns.ActionButtons.MaterialShortfall(plan, maximum, quantity, ns.recipes, unknown) or createReason
    end
    state.createQuote, state.allQuote = createQuote, nil
    -- The tooltip prices the bags-only alternative only when it has a quote;
    -- otherwise it shows the bank-aware quote, which belongs to the bank plan.
    state.create.plan = createAlternative and createPlan or plan
    state.create.buyOnly = buyOnly
    state.create.partialPurchase = partialPurchase
    state.create.actionIntent = actionPlan and next(actionPlan.purchases or {}) and "buy" or "craft"
    state.create.requirementReason = buyOnly and reason or nil
    state.create.reason = buyOnly and not canCreate and createReason or (not ready and reason or createReason)
    -- An unacknowledged purchase disables the action: explain why in its tooltip.
    if ns.Merchant.IsBusy() and (not ns.job or matchingJob) then state.create.reason = L.WAIT_PURCHASES_RESUME end
    if choice then state.create.reason = L.CHOOSE_QUANTITY_AGAIN end
    if state.masked then state.create.reason = L.ACTION_COVERED end
    state.create.bankMessage, state.create.alternativeQuote = createBank, createAlternative
    state.cancel = (busy() or conflict) and true or false
    local context = ns.ActionButtons.ClickContext(id, ns.professionKey, quantity, actionPlan, ns.recipes, actionQuote, plan)
    context.native = true
    state.create.clickContext = context
    state.create.craftQuantity = context.batchCount or quantity
    local actionText = choice and L.ACTION_CRAFT or partialPurchase and L.ACTION_BUY_HERE or state.create.actionIntent == "buy" and L.ACTION_BUY or ns.ActionButtons.CraftText(state.create.craftQuantity)
    local cancelText = ns.job and ns.job.pending and L.STOP_BATCH or L.CANCEL
    if ns.UI and ns.UI.FitActionButton then
        ns.UI.FitActionButton(state.all, L.MAX_QUANTITY, 64, 40)
        local available = 188
        if state.originals[1].GetRight and state.all.GetRight then
            local right, afterMax = state.originals[1]:GetRight(), state.all:GetRight()
            if type(right) == "number" and type(afterMax) == "number" and right > afterMax + 12 then
                available = right - afterMax - 12
            end
        end
        ns.UI.FitActionButton(state.create, actionText, available)
        ns.UI.FitActionButton(state.cancelButton, cancelText, available)
    else
        setText(state.create, actionText); setText(state.all, L.MAX_QUANTITY); setText(state.cancelButton, cancelText)
    end
    state.create:SetEnabled(not choice and not state.masked and (ready or buyOnly) and canCreate and idle or false)
    state.all:SetEnabled(not choice and not state.masked and canEdit and multiple and maximum > 0 or false)
    state.cancelButton:SetEnabled(state.cancel)
    state.quantity:SetEnabled(not state.masked and canEdit and (multiple or choice) or false)
    if choice then
        if state.quantity.IncrementButton then state.quantity.IncrementButton:SetEnabled(false) end
        if state.quantity.DecrementButton then state.quantity.DecrementButton:SetEnabled(false) end
    end
    local wheel = state.quantity.MouseWheelCatcher
    if wheel and wheel.EnableMouseWheel then wheel:EnableMouseWheel(not choice) end
    ns.ActionButtons.TrackStop(state.create, state.cancelButton, state.cancel and ns.job and ns.job.pending)
    state.create:SetShown(not state.cancel)
    state.all:SetShown(multiple)
    state.cancelButton:SetShown(state.cancel)
    state.quantity:SetShown(choice or (multiple and state.visible[3]))
    ns.ActionButtons.RefreshTooltip(state.create, showTooltip)
    refreshing = false
end

function NativeCraft.Refresh()
    refresh(false)
end

-- A third-party sheet can appear or close without an event from Blizzard.
-- Core polls at 5 Hz. Rebuild only on transitions; clicks check immediately.
function NativeCraft.CheckCover()
    if state and state.active and state.masked ~= masked() then refresh(true) end
end

if ns.Locale and ns.Locale.OnChanged then
    ns.Locale.OnChanged(function()
        if state and state.active then refresh(true) end
        local owner = GameTooltip and GameTooltip.GetOwner and GameTooltip:GetOwner()
        if not state or not owner or not GameTooltip:IsShown() then return end
        if owner == state.create or owner == state.all or owner == state.cancelButton then
            showTooltip(owner)
        elseif state.transferGuards and (owner == state.transferGuards[1] or owner == state.transferGuards[2]) then
            GameTooltip:SetText(L.BANK_TRANSFER_BUSY)
        end
    end)
end
