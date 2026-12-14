local addonName, ns = ...
local L = ns.L
ns.name = addonName
ns.recipes = {}
ns.vendorItems = {}
ns.quantity = 1
ns.maxCrafts = 0
ns.status = L.OPEN_PROFESSION_SELECT_RECIPE

-- Only well-known vendor containers are assumed before visiting a merchant.
-- All recipe quantities and item outputs are read from the live client.
local defaultVendors = ns.VendorData and ns.VendorData.DefaultItems
    or { [3371] = true, [3372] = true, [8925] = true, [18256] = true }
local frame = CreateFrame("Frame")
ns.eventFrame = frame
local rescanAt, lastSelectionCheck = nil, 0
local scanAttempts = 0
-- Partial reads retry on their own count, re-armed only by profession events,
-- a complete read and the clicks that open or verify a profession: choosing
-- another recipe asks for one more read, not eight.
local partialAttempts = 0
local sameProfession
local professionClosed = false
local openOnMerchantVisit = false
local bankOverride, bankPreparationApproval
local learnVendors
local readinessSnapshot
local initialized = false
local quantityRecipeID, quantityProfessionKey
-- Uncertain abandonments require a new user choice for this recipe, even
-- across page switches. Neither a refresh nor StartNative's own SetQuantity
-- constitutes that choice. A confirmed stop can safely keep its remainder.
local needsQuantity, abandoned, stopping = {}, nil, nil
-- Seconds for which a late cast can be matched to the preceding closure.
local REOPEN_WINDOW = 30
local allQuantityRequest
-- BAG_UPDATE bookkeeping until the next BAG_UPDATE_DELAYED (see ns.OnEvent).
local bagUpdates, inventoryChanged = false, false

-- Create All borrows the input only while its explicit action is pending. A
-- refusal before its project exists, or a cancelled confirmation, must not turn
-- the next ordinary Create into a maximum batch. A launch of that project
-- (purchase, craft, or one refused by the client) commits the maximum.
local function settleAllQuantity()
    local request = allQuantityRequest
    if not request or request.executing then return end
    if request.committed then allQuantityRequest = nil; return end
    if ns.bankConfirmation or ns.pendingStart then return end
    allQuantityRequest = nil
    if ns.job == request.job and ns.job then
        ns.job.remaining, ns.job.total = request.remaining, request.total
        -- Restore the earlier source choice, never an old spending ceiling.
        -- Refresh immediately revokes it if current bags now require purchases.
        ns.job.ignoreBank, ns.job.bankApproval = request.ignoreBank == true, nil
    elseif not request.job and ns.job and not ns.job.pending and not ns.job.awaitingPurchase then
        ns.job = nil
    end
    if ns.selectedID == request.recipeID and ns.selectedProfessionKey == request.professionKey then
        ns.quantity = request.quantity
        quantityRecipeID, quantityProfessionKey = request.quantityRecipeID, request.quantityProfessionKey
    end
    -- The native page's own input showed the borrowed project: give it back too.
    -- A failure is reported, never allowed to break the settlement.
    if request.onRestore then
        local ok, err = pcall(request.onRestore)
        local handler = not ok and geterrorhandler and geterrorhandler()
        if type(handler) == "function" then pcall(handler, err) end
    end
end

local function commitAllQuantity()
    if allQuantityRequest then allQuantityRequest.committed = true end
end

-- Last messages shown in chat and given to pause(): a Create All that ends
-- without work uses them to explain itself once, without repeating a report.
local lastPrinted, lastPause

-- A status with arguments can outlive the click that produced it. Retain the
-- formatter for just that status so a language change never repeats the action.
local formattedStatus, formatStatus
local function unchanged(text) return text end
local function rememberStatus(makeText, text)
    formatStatus = makeText
    formattedStatus = text or makeText(unchanged)
    return formattedStatus
end

if ns.Locale and ns.Locale.OnChanged then
    ns.Locale.OnChanged(function(translate)
        local previousStatus = ns.status
        if formatStatus and previousStatus == formattedStatus then
            formattedStatus = formatStatus(translate)
            ns.status = formattedStatus
        else
            formattedStatus, formatStatus = nil, nil
            ns.status = translate(previousStatus)
        end
        ns.scanRefusal = ns.scanRefusal == previousStatus and ns.status or translate(ns.scanRefusal)
        ns.scanError = translate(ns.scanError)
        lastPause = lastPause == previousStatus and ns.status or translate(lastPause)
        lastPrinted = lastPrinted == previousStatus and ns.status or translate(lastPrinted)
        if ns.plan then ns.plan.craftLimitReason = translate(ns.plan.craftLimitReason) end
    end)
end

function ns.Print(message)
    lastPrinted = message
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage("|cffffcc66CraftAutoBuy|r : " .. tostring(message))
    end
end

local function cleanNumber(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return type(value) == "number" and value or nil
end

-- Diagnostics only (CraftTrace.lua, shown by /cab debug): a report never
-- decides anything and never raises here. Absent when Core is loaded alone.
local function trace(name, ...)
    local log = ns.CraftTrace
    local report = log and log[name]
    if type(report) == "function" then pcall(report, ...) end
end

local function validVendorItemID(id)
    return type(id) == "number" and id >= 1 and id <= 2147483647 and id == math.floor(id)
end

local function now() return GetTime() end
local function combat() return InCombatLockdown and InCombatLockdown() end

-- The client starts its combat lockdown only after PLAYER_REGEN_DISABLED and
-- ends it before PLAYER_REGEN_ENABLED: follow the events too, for display only.
local combatEvent = false
function ns.InCombat() return combatEvent or combat() == true end

-- TRADE_SKILL_CLOSE marks the profession window closed until the next
-- TRADE_SKILL_SHOW, even if the client still reports the last profession.
function ns.IsProfessionClosed() return professionClosed end

function ns.ItemName(itemID)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
    return name or L.ITEM_FALLBACK:format(tostring(itemID))
end

local partialScan
function ns.ActiveRecipes()
    if ns.job then return ns.job.recipes end
    if partialScan and partialScan.id == ns.selectedID and ns.selectedProfessionKey
        and (partialScan.key == ns.selectedProfessionKey or partialScan.selection == ns.selectedProfessionKey) then
        return partialScan.recipes
    end
    if ns.Catalogue and ns.selectedProfessionKey then
        return ns.Catalogue.GetRecipes(ns.selectedProfessionKey) or {}
    end
    return ns.recipes
end
local activeRecipes = ns.ActiveRecipes

local function invalidateCatalogue()
    if ns.Catalogue then ns.Catalogue.Invalidate() end
end

local function catalogueIncludesBank()
    -- An active project keeps the source choice made at its originating click,
    -- even when CAB is hidden or the player returns to the native profession.
    if ns.job then return ns.job.catalogueIncludeBank ~= false end
    if ns.pendingStart then return ns.pendingStart.catalogueIncludeBank ~= false end
    return not ns.catalogueActive or not ns.CatalogueView or ns.CatalogueView.Get().includeBank ~= false
end

local function planningStock(recipes)
    if ns.Bank and catalogueIncludesBank() and not bankOverride and not (ns.job and ns.job.ignoreBank)
        and not (ns.pendingStart and ns.pendingStart.ignoreBank) then return ns.Bank.Snapshot(recipes) end
    local inventory, unknown = ns.API.Inventory(recipes)
    return inventory, {}, unknown
end
-- CAB's component projection uses the same source decision as its Max and
-- action plan; a separate physical snapshot may still describe stored stock.
ns.PlanningStock = planningStock

-- The recipe plan remains complete. Only this explicit merchant phase is
-- limited to supplies offered here; another visit always needs a new click.
function ns.PurchaseQuote(purchases)
    if not ns.Merchant.AvailablePurchases then return ns.Merchant.Quote(purchases) end
    local basket, quote, deferred = ns.Merchant.AvailablePurchases(purchases)
    if basket then quote.basket = basket end
    quote.deferredPurchases = deferred
    quote.partial = basket ~= nil and next(deferred or {}) ~= nil
    return quote
end

local function bankPurchaseOverlap(recipes, plan, quote)
    if catalogueIncludesBank() or not ns.Bank or not ns.Bank.Snapshot or not ns.Bank.Message
        or not plan or not plan.craftable or not next(plan.purchases or {}) then return nil end
    local _, bank = ns.Bank.Snapshot(recipes)
    quote = quote or ns.PurchaseQuote(plan.purchases)
    local overlaps, retrievals = {}, {}
    for itemID, needed in pairs(quote and quote.basket or plan.purchases) do
        local purchased = quote and quote.purchaseQuantities and quote.purchaseQuantities[itemID] or needed
        local stored = bank and bank[itemID] or 0
        if type(purchased) == "number" and purchased > 0 and stored > 0 then
            overlaps[itemID] = math.min(stored, purchased)
            -- The confirmation prices the rounded merchant bundle, but only
            -- the missing recipe units need withdrawing to avoid that purchase.
            retrievals[itemID] = math.min(stored, needed)
        end
    end
    if not next(overlaps) then return nil end
    return ns.Bank.Message({bankWithdrawals = retrievals}), overlaps, retrievals
end

local function bankPurchasesApproved(overlaps, approval)
    if not overlaps then return true end
    local allowed = approval and approval.bankRepurchases
    for itemID, quantity in pairs(overlaps) do
        if not allowed or quantity > (allowed[itemID] or 0) then return false end
    end
    return true
end

-- Filtering out the bank changes the calculation, never the permission to buy
-- supplies the character already owns there. This read-only warning also lets
-- CAB/native controls describe the same confirmation as the execution guard.
function ns.BankPurchaseWarning(recipes, plan, quote)
    local message, overlaps, withdrawals = bankPurchaseOverlap(recipes, plan, quote)
    if message and not bankPurchasesApproved(overlaps, bankOverride or (ns.job and ns.job.bankApproval)) then
        return message, overlaps, withdrawals
    end
end

local function bankMessage()
    return ns.Bank and ns.Bank.Message(ns.plan)
end

local function withdrawalStatus(message, withdrawals, purchased)
    if not withdrawals then return message end
    return rememberStatus(function()
        local hint = ns.Bank.Message({bankWithdrawals = withdrawals})
        return purchased and (L.REAGENTS_PURCHASED .. "\n" .. hint) or hint
    end, message)
end

local function bankPurchasePlan()
    if ns.Bank and ns.Bank.Purchase then
        return ns.Bank.Purchase(activeRecipes(), ns.plan,
            bankPreparationApproval ~= nil or (ns.job and ns.job.bankPurchaseOnly) == true)
    end
end

local function clearBankApproval()
    bankOverride = nil
    bankPreparationApproval = nil
    if ns.job then ns.job.ignoreBank, ns.job.bankApproval = false, nil end
end

-- The monetary ceiling belongs to one purchase phase. The decision to use
-- bag materials instead of a bank intermediate lasts for this job, so the next
-- explicit click can actually craft that intermediate after approval expires.
local function clearSpendingApproval()
    bankOverride = nil
    bankPreparationApproval = nil
    if ns.job then ns.job.bankApproval = nil end
end

-- Readiness shown by the open CAB page, polled like Blizzard's required-tools
-- display: the selected recipe, or a project at rest awaiting its next click
-- (CAB hides the native page, whose own periodic validation then stops). Nil
-- while work is in flight, during a confirmation or for another profession.
local function readinessState()
    local job = ns.job
    local id = job and job.recipeID or ns.selectedID
    local key = job and job.professionKey or ns.selectedProfessionKey
    if not ns.catalogueActive or not id or ns.pendingStart or ns.bankConfirmation or ns.Merchant.IsBusy() then
        return nil
    end
    if job and (job.running or job.pending or job.awaitingPurchase or professionClosed) then return nil end
    if not ns.API.IsOwnProfession() or ns.API.GetProfessionKey() ~= key then return nil end
    local plan = ns.readinessPlan or ns.plan
    local state = {recipeID = id, professionKey = key}
    state.ready, state.reason, state.kind = ns.CraftReadiness(id, plan)
    if ns.readinessAllPlan and ns.readinessAllPlan ~= plan then
        state.allReady, state.allReason, state.allKind = ns.CraftReadiness(id, ns.readinessAllPlan)
    end
    return state
end

local READINESS_FIELDS = {"recipeID", "professionKey", "ready", "reason", "kind", "allReady", "allReason", "allKind"}
local function sameReadiness(a, b)
    if not a or not b then return false end
    for _, field in ipairs(READINESS_FIELDS) do
        if a[field] ~= b[field] then return false end
    end
    return true
end

-- Called at the end of every complete CAB render, including direct renders
-- (search, category toggle): the poll compares the live readiness with what
-- the page actually displays.
local renderedReadiness = 0
function ns.NoteRenderedReadiness()
    readinessSnapshot = readinessState()
    renderedReadiness = renderedReadiness + 1
end

function ns.Refresh()
    settleAllQuantity()
    if not ns.job and ns.selectedID and (quantityRecipeID ~= ns.selectedID
        or quantityProfessionKey ~= ns.selectedProfessionKey) then
        ns.quantity = 1
        quantityRecipeID, quantityProfessionKey = ns.selectedID, ns.selectedProfessionKey
    end
    -- Banking follows the displayed CAB request. Cancel the previous recipe
    -- before another transfer can run after any selection/quantity change.
    if ns.BankTransferUI and ns.BankTransferUI.OnContextChanged then ns.BankTransferUI.OnContextChanged() end
    if not ns.pendingStart and ns.UI and ns.UI.DeactivateIfHidden then ns.UI.DeactivateIfHidden() end
    local recipes = activeRecipes()
    local recipeID = ns.job and ns.job.recipeID or ns.selectedID
    local quantity = ns.job and ns.job.remaining or ns.quantity
    if recipeID and recipes[recipeID] then
        local inventory, bank, unknown = planningStock(recipes)
        local key = ns.job and ns.job.professionKey or ns.selectedProfessionKey or ns.professionKey
        -- Keep the reason from the same snapshot as the displayed quantity,
        -- including when the profession that owns this recipe is closed.
        local limitReasons = {}
        local limits = ns.API.RecipeLimits and ns.API.RecipeLimits(key, limitReasons)
        ns.maxCrafts = ns.Planner.MaxCrafts(recipes, inventory, ns.vendorItems, recipeID, 1000, bank, limits)
        ns.plan = ns.Planner.Plan(recipes, inventory, ns.vendorItems, recipeID, quantity, bank, limits)
        local job = ns.job
        if job and job.ignoreBank and not job.bankApproval and not bankOverride
            and not job.running and not job.pending and not job.awaitingPurchase
            and not ns.pendingStart and not ns.bankConfirmation and not ns.Merchant.IsBusy()
            and (not ns.plan.craftable or next(ns.plan.purchases or {})) then
            -- A bag-only choice cannot hide bank supplies behind a disabled
            -- button after the bags change. Replan once without spending or
            -- prompting; a later explicit click may request a new approval.
            clearBankApproval()
            inventory, bank, unknown = planningStock(recipes)
            ns.maxCrafts = ns.Planner.MaxCrafts(recipes, inventory, ns.vendorItems, recipeID, 1000, bank, limits)
            ns.plan = ns.Planner.Plan(recipes, inventory, ns.vendorItems, recipeID, quantity, bank, limits)
        end
        if limitReasons[recipeID] and quantity > limits[recipeID] then
            ns.plan.craftLimitReason = limitReasons[recipeID]
        end
        ns.plan.unknownBagCounts = unknown
        if ns.API.MarkUnknownPurchaseCounts then ns.API.MarkUnknownPurchaseCounts(ns.plan, recipes, unknown) end
        ns.quote = ns.PurchaseQuote(ns.plan.purchases)
    else
        ns.plan, ns.maxCrafts, ns.quote = nil, 0, nil
    end
    local renders = renderedReadiness
    if ns.UI then ns.UI.Render() end
    -- A complete render recorded what it displayed. Otherwise (CAB hidden or
    -- already rendering) remember the current state, so the poll does not
    -- refresh in vain. A failed render records nothing: the poll retries.
    if renderedReadiness == renders then readinessSnapshot = readinessState() end
    if ns.StockUI then ns.StockUI.Render() end
    if ns.NativeCraft then ns.NativeCraft.Refresh() end
    if ns.NativeUI then ns.NativeUI.Refresh() end
    if ns.NativeRecipeFilter and ns.NativeRecipeFilter.RefreshSheet then ns.NativeRecipeFilter.RefreshSheet() end
    if ns.Settings then ns.Settings.Sync() end
    -- Display only, and only while the basket view is shown.
    if ns.Basket and ns.Basket.Refresh then ns.Basket.Refresh() end
end

local function selectRecipe(recipeID, key)
    key = key or ns.professionKey
    if recipeID == ns.selectedID and key == ns.selectedProfessionKey then return end
    if ns.CancelBankConfirmation then ns.CancelBankConfirmation() end
    ns.selectedID, ns.selectedProfessionKey = recipeID, key
    -- The last read of the open profession was incomplete and aimed at the
    -- previous recipe: read it again for the one now shown on the CAB page.
    if ns.catalogueActive and recipeID and (partialScan or ns.scanError) and ns.API.IsOwnProfession()
        and sameProfession(key, ns.API.GetProfessionKey()) then
        scanAttempts, rescanAt = 0, now() + 0.2
    end
    local recipes = activeRecipes()
    if not ns.job and recipeID and recipes[recipeID] then
        ns.quantity = 1
        quantityRecipeID, quantityProfessionKey = recipeID, key
        ns.status = L.CHOOSE_QUANTITY
    end
    ns.Refresh()
end

function ns.CancelBankConfirmation()
    ns.bankConfirmation = nil
    if ns.Bank and ns.Bank.CancelConfirmation then ns.Bank.CancelConfirmation() end
    settleAllQuantity()
end

function ns.CancelPendingStart()
    -- A dropped switch must not keep announcing that a profession is opening:
    -- a resting project then derives its usual reopen/resume instruction.
    if ns.pendingStart and ns.status == L.CATALOGUE_SWITCHING then
        ns.status = ns.job and L.PROJECT_PAUSED_REOPEN or nil
    end
    ns.pendingStart = nil
    ns.CancelBankConfirmation()
end

function ns.CanSelectRecipe()
    if ns.pendingStart or ns.bankConfirmation or ns.Merchant.IsBusy() then return false end
    local job = ns.job
    return not job or (not job.pending and not job.running and not job.awaitingPurchase)
end

function ns.SelectCatalogRecipe(recipeID, key)
    if not ns.CanSelectRecipe() then return false end
    local recipes = ns.Catalogue and ns.Catalogue.GetRecipes(key)
    if not recipes or not recipes[recipeID] then return false end
    if ns.job and (recipeID ~= ns.job.recipeID or key ~= ns.job.professionKey) then ns.Cancel() end
    selectRecipe(recipeID, key)
    return true
end

function sameProfession(left, right)
    if not left or not right then return false end
    if left == right then return true end
    if not ns.API.GetProfessionParentKey then return false end
    local parent = ns.API.GetProfessionParentKey(left)
    return parent ~= nil and parent == ns.API.GetProfessionParentKey(right)
end

function ns.QuantityChoiceRequired(recipeID, key)
    -- Spell IDs identify recipes across the parent/child profession views.
    -- Do not let an unreadable profession during a rescan bypass the guard.
    return recipeID ~= nil and needsQuantity[recipeID] == true
end

function ns.AbandonedQuantity(recipeID, key)
    if abandoned and recipeID == abandoned.recipeID and sameProfession(key or ns.selectedProfessionKey, abandoned.key) then
        return abandoned.remaining, abandoned
    end
end

-- A refresh after the profession reopened can select the first native row.
-- It is not a request to discard the paused project or act on that row.
function ns.PausedSelectionConflict(recipeID, key)
    local job = ns.job
    return not not (job and job.pauseOnClose and recipeID
        and (job.recipeID ~= recipeID or job.professionKey ~= (key or ns.professionKey)))
end

-- A partial scan omits the recipes that are still loading. For display and
-- planning only, keep their saved records so a loading producer does not make
-- its product look uncraftable. Every Create or Buy click rescans with the
-- plan's steps required (ns.Scan) and refuses a plan that needs one of them
-- (ns.Start): purchases and crafts always use live records. A bank withdrawal
-- follows the page (ns.TransferRecipes), as it followed the saved catalogue
-- before.
-- keepAll: the background read of the displayed recipe keeps every saved
-- record, so the page shows the saved catalogue completed by the live records
-- and its maximum does not drop while one of two producers loads.
local function withSavedRecords(recipes, unreadable, key, keepAll)
    if type(unreadable) ~= "table" or not next(unreadable) or not ns.Catalogue or not key then return recipes end
    local saved = ns.Catalogue.GetRecipes(key) or {}
    -- Everywhere else (clicks, native page), a live producer of the same item
    -- wins: a saved record must not divert the plan to a recipe that the
    -- click would then refuse.
    -- Only a producer the planner can use counts: an unsupported live recipe
    -- makes nothing, so it must not hide the saved record of the usable one.
    local usable = ns.Planner.IsUsableRecipe
    local liveOutputs = {}
    for _, recipe in pairs(recipes) do
        if usable(recipe) then liveOutputs[recipe.outputItemID] = true end
    end
    local copy
    for id in pairs(unreadable) do
        local record = saved[id]
        if recipes[id] == nil and usable(record) and (keepAll or not liveOutputs[record.outputItemID]) then
            if not copy then
                copy = {}
                for known, recipe in pairs(recipes) do copy[known] = recipe end
            end
            copy[id] = record
        end
    end
    return copy or recipes
end

-- A catalogue known only by the background discovery is saved under the parent
-- profession key, and so is its selection. Its page keeps that whole catalogue
-- (it may hold producers the open specialization does not list), completed by
-- the records just read.
local function overSavedCatalogue(recipes, key)
    local saved = ns.Catalogue and ns.Catalogue.GetRecipes(key)
    if not saved or not next(saved) then return recipes end
    local copy = {}
    for id, record in pairs(saved) do copy[id] = record end
    for id, recipe in pairs(recipes) do copy[id] = recipe end
    return copy
end

-- A bank withdrawal follows the displayed request: it plans from the page's
-- own recipe map (project, partial live scan or saved catalogue), so the page
-- and the preview agree; a running transfer keeps the map of its click. Any
-- other request, or a recipe the page's map does not hold, keeps the saved
-- catalogue (nil).
function ns.TransferRecipes(key, recipeID)
    local job = ns.job
    local shownID = job and job.recipeID or ns.selectedID
    local shownKey = job and job.professionKey or ns.selectedProfessionKey or ns.professionKey
    if not shownID or shownID ~= recipeID or shownKey ~= key then return nil end
    local shown = activeRecipes()
    return shown and shown[recipeID] and shown or nil
end

function ns.Scan(preserveSelection, target)
    -- A rejected linked/new profession must not reuse an unprepared old recipe.
    -- A normal close keeps the previous selection for the visit to a merchant.
    local key = ns.API.GetProfessionKey()
    local own = ns.API.IsOwnProfession()
    if not ns.job and not ns.catalogueActive and not ns.pendingStart and not preserveSelection
        and key and (not own or (ns.professionKey and key ~= ns.professionKey)) then
        ns.selectedID = nil
    end
    target = target or (ns.pendingStart and ns.pendingStart.recipeID)
    if not target and own and not ns.catalogueActive then target = ns.API.SelectedRecipeID() end
    -- Background rescans from the catalogue keep the active project's recipe
    -- as their target instead of demanding every unrelated recipe.
    if not target and own and ns.catalogueActive and ns.job and sameProfession(ns.job.professionKey, key) then
        target = ns.job.recipeID
    end
    -- Likewise for the recipe displayed on the CAB page: an unrelated recipe
    -- still loading must not hide the live records of the open profession.
    -- Its planned steps come from the saved catalogue: they are not required
    -- here (a click still requires them), or one of them still loading would
    -- keep every live record out.
    local displayed = false
    if not target and own and ns.catalogueActive and not ns.job and ns.selectedID
        and sameProfession(ns.selectedProfessionKey, key) then
        target, displayed = ns.selectedID, true
    end
    local required
    if target then
        required = {[target] = true}
        if not displayed and ns.plan and ns.plan.recipeID == target then
            for _, step in ipairs(ns.plan.steps or {}) do required[step.recipeID] = true end
        end
    end
    local recipes, err, complete, unreadable = ns.API.ScanRecipes(required)
    if recipes then
        ns.professionKey = ns.API.GetProfessionKey()
        ns.recipes = recipes
        if complete == false then
            -- The selection may carry the parent key while the open window is
            -- one of its specializations: attach this read to that selection,
            -- once the displayed recipe was read in it, or the page would
            -- ignore the records just read. The selection key is not changed.
            -- The exact-parent test below is what keeps a sibling
            -- specialization on its own saved catalogue.
            local selection
            local shown = displayed and recipes[target]
            if shown and shown.supported ~= false and ns.selectedProfessionKey ~= ns.professionKey
                and ns.API.GetProfessionParentKey
                and ns.API.GetProfessionParentKey(ns.professionKey) == ns.selectedProfessionKey then
                selection = ns.selectedProfessionKey
            end
            partialScan = {id = target, key = ns.professionKey, selection = selection,
                recipes = selection and overSavedCatalogue(recipes, selection)
                    or withSavedRecords(recipes, unreadable, ns.professionKey, displayed)}
            partialAttempts = partialAttempts + 1
            if partialAttempts < 8 then rescanAt = now() + 0.6 end
        else
            partialScan = nil
            scanAttempts, partialAttempts = 0, 0
            if ns.Catalogue then ns.Catalogue.Record(ns.professionKey, recipes, nil, complete == true) end
        end
        if ns.Bootstrap then ns.Bootstrap.Wake() end
        -- A known catalogue may use the base profession while the freshly
        -- opened source identifies its child skill line. Adopt only a verified
        -- recipe of that same profession, preserving the user's chosen lot.
        -- A partial background read records nothing under the child key: the
        -- list would lose the selection. Only a complete read or a click adopts.
        local selected = ns.selectedID and recipes[ns.selectedID]
        if (complete ~= false or preserveSelection) and ns.catalogueActive and not ns.job
            and not ns.pendingStart and not ns.bankConfirmation
            and own and ns.API.IsOwnProfession() and selected and selected.supported ~= false
            and ns.selectedProfessionKey ~= ns.professionKey
            and sameProfession(ns.professionKey, ns.selectedProfessionKey) then
            ns.selectedProfessionKey = ns.professionKey
            quantityRecipeID, quantityProfessionKey = ns.selectedID, ns.professionKey
        end
        if ns.Merchant.IsOpen() and learnVendors then learnVendors() end
        ns.scanError = nil
        if not ns.catalogueActive and not ns.pendingStart and not preserveSelection then
            local id = ns.API.SelectedRecipeID()
            if ns.job and ns.job.pauseOnClose then
                if ns.PausedSelectionConflict(id, ns.professionKey) and not ns.job.pending
                    and not professionClosed and not ns.job.notedSelection then
                    ns.job.notedSelection = true
                    ns.Print(L.PROJECT_PAUSED_SELECTION)
                end
            else
                selectRecipe(id)
            end
        end
    else
        ns.scanError = err
        -- A background rescan must not hide a project's status. Every click
        -- rescans and refuses with the exact reason through refuseClick.
        if not ns.job or ns.pendingStart then ns.status = err or L.RECIPES_LOADING_STATUS end
        if partialScan and sameProfession(partialScan.key, key) then partialScan = nil end
        scanAttempts = scanAttempts + 1
        if scanAttempts < 8 and ns.API.IsOwnProfession() then rescanAt = now() + 0.6 end
    end
    -- The bank preview plans from these records: a scan replaces its source.
    ns.recipeRevision = (ns.recipeRevision or 0) + 1
    ns.Refresh()
    return recipes, err
end

function ns.CanEditQuantity()
    return ns.CanSelectRecipe()
end

function ns.SetQuantity(value)
    if not ns.CanEditQuantity() then return end
    local quantity = math.max(1, math.min(1000, math.floor(tonumber(value) or 1)))
    local job = ns.job
    if job and quantity ~= job.remaining then
        clearBankApproval()
        local completed = job.total - job.remaining
        job.remaining, job.total = quantity, completed + quantity
    end
    ns.quantity = quantity
    quantityRecipeID = job and job.recipeID or ns.selectedID
    quantityProfessionKey = job and job.professionKey or ns.selectedProfessionKey
    ns.Refresh()
end

function ns.ConfirmQuantity(recipeID, key, value)
    local quantity = tonumber(value)
    if not quantity or quantity ~= quantity or quantity < 1 or quantity > 1000 or quantity ~= math.floor(quantity)
        or not ns.QuantityChoiceRequired(recipeID, key) or ns.job or not ns.CanEditQuantity() then return false end
    key = key or ns.selectedProfessionKey or ns.professionKey
    local selected = recipeID == ns.selectedID and sameProfession(key, ns.selectedProfessionKey or ns.professionKey)
    local native = not ns.catalogueActive and recipeID == ns.API.SelectedRecipeID() and sameProfession(key, ns.professionKey)
    if not selected and not native then return false end
    needsQuantity[recipeID] = nil
    if stopping and stopping.recipeID == recipeID then stopping = nil end
    if selected then ns.SetQuantity(quantity) else ns.Refresh() end
    return true
end

-- liveRecipes (optional): the live map returned by the click's own scan. A
-- project never keeps the saved records used only to display a partial scan.
local function prepareJob(liveRecipes)
    if ns.job then return true end
    ns.Refresh()
    if not ns.plan or not ns.plan.craftable then
        ns.status = L.PLAN_UNAVAILABLE
        ns.Refresh()
        return false
    end
    local includeBank = catalogueIncludesBank()
    -- A confirmed Stop can leave a known remainder on either page. Retain
    -- its output baseline through a queued purchase until a fresh cast is
    -- accepted, just as on a normal resume.
    local closed = abandoned and abandoned.recipeID == ns.selectedID and abandoned.lastClosed or nil
    abandoned, stopping = nil, nil
    ns.job = {
        recipeID = ns.selectedID, remaining = ns.quantity, total = ns.quantity,
        lastClosed = closed,
        recipes = liveRecipes or activeRecipes(), professionKey = ns.selectedProfessionKey or ns.professionKey, running = false,
        ignoreBank = bankOverride ~= nil, bankApproval = bankOverride or bankPreparationApproval,
        catalogueIncludeBank = includeBank,
    }
    ns.Refresh()
    return true
end

-- A vendor-only preparation can reuse a partially completed project. Once its
-- temporary job ends, keep the displayed remainder rather than the original
-- quantity that created the project.
local function preserveBankPurchaseQuantity(job)
    if job and job.purchaseOnly and ns.selectedID == job.recipeID
        and ns.selectedProfessionKey == job.professionKey then
        ns.quantity = job.remaining
        quantityRecipeID, quantityProfessionKey = job.recipeID, job.professionKey
    end
end

-- A vendor-only click sometimes borrows a real interrupted project (e.g.
-- the player left the required station). Retire only the shopping phase.
-- Dropping the project here would discard its outstanding late craft events.
local function retirePurchaseOnly(job)
    if job.lastClosed then
        job.purchaseOnly, job.partialPurchaseOnly, job.bankPurchaseOnly = nil, nil, nil
        job.awaitingPurchase, job.running = nil, false
    else
        preserveBankPurchaseQuantity(job)
        ns.job = nil
    end
end

-- What an explicit Cancel (button or /cab stop) acts on now, shared by
-- ns.Cancel and the button's tooltip: "basket" (the merchant basket only),
-- "batch" (a submitted batch that may still craft: its stop is requested),
-- "pending" (a batch known to have ended, or past the confirmation delay,
-- whose last confirmation is still missing: the project is abandoned without
-- it) or "project". The second value is the basket state.
function ns.CancelTarget(stopRequested)
    local basketState = ns.Basket and ns.Basket.State and ns.Basket.State()
    local job = ns.job
    local phase = ns.PendingCraftPhase and ns.PendingCraftPhase()
    local mayContinue = phase == "running" or phase == "active"
    -- A real click that armed /stopcasting always acts on the project.
    local projectBusy = job and (mayContinue or job.awaitingPurchase or (phase and stopRequested == true))
    if basketState == "running" or (basketState == "stopping" and not projectBusy
        and not ns.pendingStart and not ns.bankConfirmation) then
        return "basket", basketState
    end
    if phase then return mayContinue and "batch" or "pending", basketState end
    return "project", basketState
end

-- Newly obtained outputs after an incomplete batch are not proof that we
-- crafted them. They do make the old remainder unsafe to spend against.
local function uncertainRemainder(job)
    local closed = job and job.lastClosed
    if not closed then return end
    local count = (ns.API.ReadBagCount or ns.API.CountItem)(closed.itemID)
    if count == nil or closed.lastCount == nil then return L.INVENTORY_UNAVAILABLE end
    if count > closed.lastCount then return L.CRAFT_PENDING_EXCESS, count end
end

-- Reuse the same batch for late spell events and newly visible items. A bag
-- change alone never credits a craft, and the same GUID cannot pay twice.
local function reopenBatch(job, count)
    local closed = job.lastClosed
    job.lastClosed, closed.closedAt, closed.reopened = nil, nil, true
    closed.phase, closed.notifiedTimeout = nil, nil
    closed.syncExpected, closed.syncShown = nil, nil
    if count then
        closed.received = closed.received + count - closed.lastCount
        closed.lastCount = count
    end
    job.pending, job.running = closed, false
    trace("Note", "REOPEN")
    -- The click priced a remainder that may no longer exist. The merchant
    -- guard itself halts the queue on a count change. An event must stop it
    -- immediately, even if the late craft settles again before Merchant.Tick.
    if job.awaitingPurchase or count then
        job.awaitingPurchase = nil
        job.purchaseOnly, job.partialPurchaseOnly, job.bankPurchaseOnly = nil, nil, nil
        clearBankApproval()
        if not count then ns.Merchant.Stop("recipe") end
    end
    if ns.bankConfirmation and ns.bankConfirmation.job == job then ns.CancelBankConfirmation() end
    -- Cancel the basket's remaining offer for the output before another
    -- receipt can complete the craft and make that overlap invisible.
    if ns.Basket and ns.Basket.OnCraftReopened then ns.Basket.OnCraftReopened(closed.itemID) end
end

local function checkRemainder(job)
    local closed = job and job.lastClosed
    if not closed then return end
    local reason, count = uncertainRemainder(job)
    if job ~= ns.job or job.lastClosed ~= closed then return L.ACTION_CHANGED end
    if count then
        reopenBatch(job, count)
        ns.status = ns.PendingCraftStatus() or L.WAIT_CRAFT_CONFIRMATION
        return ns.status
    end
    return reason
end

local function rememberRemainder(job, stopRequested)
    if not job or not job.recipeID or (job.purchaseOnly and not job.lastClosed) then return end
    local unclear = job.pending or not job.remaining or job.remaining <= 0 or uncertainRemainder(job)
    abandoned, stopping = nil, nil
    if unclear then
        needsQuantity[job.recipeID] = true
        local p = job.pending
        if stopRequested == true and p and p.castGUID and p.openCount == 1 and p.open[p.castGUID]
            and p.credited == p.successes and p.received <= p.successes * (p.unitOutputMax or p.unitOutput)
            and job.remaining and job.remaining > 0 then
            -- PostClick may precede the client's /stopcasting answer. Keep
            -- only enough information to recognize that one interruption.
            stopping = {recipeID = job.recipeID, key = job.professionKey, remaining = job.remaining,
                guid = p.castGUID, closedAt = now(), lastClosed = p}
        end
    else
        abandoned = {recipeID = job.recipeID, key = job.professionKey, remaining = job.remaining,
            lastClosed = job.lastClosed}
    end
    if ns.selectedID == job.recipeID and sameProfession(job.professionKey, ns.selectedProfessionKey or ns.professionKey) then
        -- Keep a valid planner input behind an empty editor. Only ConfirmQuantity
        -- can make it actionable after an uncertain abandonment.
        ns.quantity = unclear and 1 or job.remaining
        quantityRecipeID, quantityProfessionKey = job.recipeID, ns.selectedProfessionKey
    end
end

local function confirmStop(event, guid, spellID)
    if abandoned and abandoned.lastClosed and event == "UNIT_SPELLCAST_SUCCEEDED"
        and abandoned.lastClosed.recipeID == spellID
        and (not guid or abandoned.lastClosed.completedGUIDs[guid] ~= true) then
        -- A late success contradicts the idle remainder. Do not silently
        -- attach it to a new project or reuse the pre-success quantity.
        needsQuantity[abandoned.recipeID], abandoned = true, nil
        ns.Refresh()
        return
    end
    local request = stopping
    if not request or not guid or request.guid ~= guid or request.lastClosed.recipeID ~= spellID then return end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then stopping = nil; return end
    if event ~= "UNIT_SPELLCAST_FAILED" and event ~= "UNIT_SPELLCAST_INTERRUPTED" then return end
    stopping = nil
    if ns.job or now() - request.closedAt > REOPEN_WINDOW or uncertainRemainder(request)
        or not ns.QuantityChoiceRequired(request.recipeID) then return end
    local p = request.lastClosed
    p.completedGUIDs[guid], p.open[guid], p.openCount, p.castGUID = "failed", nil, 0, nil
    p.endedByFailure, p.stopped, p.stopAt, p.closedAt = true, true, now(), now()
    abandoned, needsQuantity[request.recipeID] = request, nil
    if ns.selectedID == request.recipeID and sameProfession(request.key, ns.selectedProfessionKey or ns.professionKey) then
        ns.quantity = request.remaining
        quantityRecipeID, quantityProfessionKey = request.recipeID, ns.selectedProfessionKey
    end
    ns.Refresh()
end

function ns.Cancel(stopRequested)
    -- All callers are explicit user actions (Cancel buttons or /cab stop).
    -- While a merchant basket buys, or checks the lot it sent after a stop,
    -- Cancel is shown because of it: stop the basket only (a second signal
    -- does nothing) and keep a resting project as it is. A project that only
    -- waits for a last confirmation of a batch that has ended is at rest for
    -- this rule: the second signal keeps it, and says how to abandon it.
    local target, basketState = ns.CancelTarget(stopRequested)
    if target == "basket" then
        ns.Basket.RequestStop(nil)
        if basketState == "stopping" and ns.job then ns.Print(L.BASKET_STOP_KEEPS_PROJECT) end
        return
    end
    -- Detach first: the client can synchronously emit interruption events.
    local pending = ns.job and ns.job.pending
    if pending then trace("Cancel", pending) end
    preserveBankPurchaseQuantity(ns.job)
    local cancelledID = ns.job and ns.job.recipeID
    rememberRemainder(ns.job, stopRequested)
    clearBankApproval()
    ns.job = nil
    ns.pendingStart = nil
    ns.CancelBankConfirmation()
    ns.Merchant.Stop()
    local stopStatus
    -- A real InsecureActionButtonTemplate click may already have requested the
    -- stop through /stopcasting. Never call the protected global from Lua.
    -- Escape is only advice for a batch that may still go on: an ended batch
    -- has nothing left to stop, only a missing confirmation.
    if stopRequested == true then stopStatus = L.CRAFT_STOP_REQUESTED
    elseif pending then
        stopStatus = target == "batch" and L.CRAFT_STOP_UNCONFIRMED or L.CRAFT_PENDING_ABANDONED
    end
    ns.status = stopStatus or L.PROJECT_CANCELLED
    ns.Refresh()
    -- Once detached, no status line shows the stop result (e.g. press Escape).
    -- Include the next step in the same chat line, even on the native
    -- page where the explanation would otherwise require a tooltip.
    if ns.QuantityChoiceRequired(cancelledID) then
        ns.Print((stopStatus or L.PROJECT_CANCELLED) .. " " .. L.CHOOSE_QUANTITY_AGAIN)
    elseif stopStatus then ns.Print(stopStatus) end
    -- The stop request covers the cast bar; the missing confirmation needs its own word.
    if stopRequested == true and pending and target == "pending" then ns.Print(L.CRAFT_PENDING_ABANDONED) end
end

learnVendors = function()
    local sold = ns.Merchant.Scan()
    local function learn(recipes)
        for _, recipe in pairs(recipes or {}) do
            for _, reagent in ipairs(recipe.reagents or {}) do
                if sold[reagent.itemID] and CraftAutoBuyDB.vendorItems[reagent.itemID] ~= false then
                    ns.vendorItems[reagent.itemID] = true
                    CraftAutoBuyDB.vendorItems[reagent.itemID] = true
                end
            end
        end
    end
    learn(activeRecipes())
    learn(ns.recipes)
    if ns.Catalogue and ns.API.GetProfessions then
        for _, profession in ipairs(ns.API.GetProfessions()) do
            learn(ns.Catalogue.GetRecipes(profession.key))
        end
    end
    invalidateCatalogue()
    return sold
end

local function openAtSupplier(sold)
    if not openOnMerchantVisit or not ns.Merchant.IsOpen() then return end
    if not CraftAutoBuyDB.openAtMerchant or combat() or ns.job or ns.pendingStart or ns.bankConfirmation or ns.Merchant.IsBusy() then
        openOnMerchantVisit = false
        return
    end
    local supplier = false
    for itemID in pairs(sold or {}) do
        if ns.vendorItems[itemID] then supplier = true; break end
    end
    if not supplier then return end -- Merchant inventory can arrive in MERCHANT_UPDATE.
    openOnMerchantVisit = false -- At most once, even when the user closes the book.
    if not ProfessionsFrame and ProfessionsFrame_LoadUI then
        local ok, loaded = pcall(ProfessionsFrame_LoadUI)
        if not ok or not loaded then return end
    end
    if ns.UI and ns.UI.Show then ns.UI.Show() end
end

-- The bank was checked at the click, but its contents can become known later
-- (a late transfer reply, a reading that becomes unverified). Merchant calls
-- this before each new order: a withdrawal that this job has not explicitly
-- bypassed stops the queue, and only a new click may show the confirmation.
-- It never buys, crafts, prompts or approves anything.
local function nativeCovered()
    return ns.NativeCraft and ns.NativeCraft.ActionCovered and ns.NativeCraft.ActionCovered()
end

local function purchaseGuard(job, native)
    return function(remainingBasket, remainingQuote)
        if ns.job ~= job or job.pending or not job.awaitingPurchase then return false, L.ACTION_CHANGED end
        local inventory, bank, unknown = planningStock(job.recipes)
        local plan = ns.Planner.Plan(job.recipes, inventory, ns.vendorItems, job.recipeID, job.remaining, bank,
            ns.API.RecipeLimits and ns.API.RecipeLimits(job.professionKey))
        if not plan.craftable then return false, L.PLAN_UNAVAILABLE end
        -- The merchant queue retains its original item targets. A newly gained
        -- intermediate can remove purchases from the project replan while that
        -- queue still has orders to send; consent must cover the actual cart.
        local purchasePlan = remainingBasket and {craftable = true, purchases = remainingBasket} or plan
        if ns.BankPurchaseWarning(job.recipes, purchasePlan, remainingQuote) then
            return false, L.BANK_OVERRIDE_CHANGED
        end
        if ns.API.MarkUnknownPurchaseCounts then ns.API.MarkUnknownPurchaseCounts(plan, job.recipes, unknown) end
        if plan.inventoryUnknown then return false, L.INVENTORY_UNAVAILABLE end
        -- Receiving an intermediate can remove an entire purchase without
        -- changing the bag count of the vendor item that was queued.
        for itemID, needed in pairs(remainingBasket or {}) do
            if needed > (plan.purchases[itemID] or 0) then return false, L.BANK_OVERRIDE_CHANGED end
        end
        -- The last two outputs may have arrived after Buy, before the first
        -- send or between later sends. Recheck even for vendor-only phases.
        local reason = checkRemainder(job)
        if reason then return false, reason end
        if native and nativeCovered() then return false, L.ACTION_COVERED end
        if job.bankPurchaseOnly or job.partialPurchaseOnly then return true end
        return not (ns.Bank and ns.Bank.Message(plan)), L.BANK_OVERRIDE_CHANGED
    end
end

local function buyForCraft(displayedQuote, native)
    if combat() then
        ns.status = L.PURCHASES_PAUSED_COMBAT
        ns.Refresh()
        return false
    end
    if ns.Merchant.IsBusy() or not ns.Merchant.IsOpen() then return false end
    learnVendors()
    if not ns.job then return false end
    if ns.job.pending then return false end
    ns.Refresh()
    if ns.plan and ns.plan.craftable then
        if ns.plan.inventoryUnknown then ns.status = L.INVENTORY_UNAVAILABLE; return false end
        if bankMessage() and not (ns.job.bankPurchaseOnly and bankPurchasePlan()) then
            ns.status = withdrawalStatus(bankMessage(), ns.plan.bankWithdrawals); ns.Refresh(); return false
        end
        if ns.BankPurchaseWarning(ns.job.recipes, ns.plan, ns.quote) then
            clearBankApproval(); ns.status = L.BANK_OVERRIDE_CHANGED; ns.Refresh(); return false
        end
        if native and nativeCovered() then ns.status = L.ACTION_COVERED; return false end
        local ok, reason = ns.Merchant.Start(ns.quote.basket or ns.plan.purchases, ns.job.bankApproval, purchaseGuard(ns.job, native), displayedQuote)
        if ok then commitAllQuantity() end
        if not ok then
            ns.status = reason or L.PURCHASES_CANNOT_START
            if reason == L.BANK_OVERRIDE_CHANGED then clearBankApproval(); ns.Print(reason) end
        end
        ns.Refresh()
        return ok
    end
    ns.Refresh()
    return false
end

function ns.PausePurchaseContinuation()
    if ns.job and ns.job.awaitingPurchase then
        local job = ns.job
        local purchaseOnly = job.purchaseOnly
        -- Inventory events can confirm the last delivery before OnUpdate has
        -- retired the purchase phase. Use fresh bags, not the cached plan, to
        -- keep the accepted source choice in that small interruption window.
        local bagsPlan = not purchaseOnly and ns.Planner.Plan(job.recipes, ns.API.Inventory(job.recipes),
            ns.vendorItems, job.recipeID, job.remaining, nil, ns.API.RecipeLimits and ns.API.RecipeLimits(job.professionKey))
        local complete = bagsPlan and bagsPlan.craftable and not next(bagsPlan.purchases)
        -- Supplies from another source can complete the bags while one order is
        -- still unacknowledged: never announce a receipt that was not observed.
        local inFlight = ns.Merchant.HasPending and ns.Merchant.HasPending()
        ns.job.awaitingPurchase = nil
        ns.job.running = false
        -- An approval covers one purchase phase, including money already sent.
        -- Restarting Merchant.Start would otherwise reset its spent ledger and
        -- reuse the original ceiling after a partial/interrupted basket.
        if complete then clearSpendingApproval() else clearBankApproval() end
        if purchaseOnly then
            retirePurchaseOnly(job)
            ns.Merchant.Stop("recipe")
        end
        ns.status = inFlight and L.LAST_PURCHASE_PENDING
            or (complete and L.PURCHASE_READY_CLICK or L.PURCHASE_CRAFT_PAUSED)
        if purchaseOnly then ns.Refresh() end
    end
end

local function pause(message, alreadyReported, formatReason)
    if message == L.ACTION_CHANGED and ns.ActionButtons and ns.ActionButtons.ActionRejected then
        ns.ActionButtons.ActionRejected()
    end
    if formatReason then message = rememberStatus(formatReason, message) end
    lastPause = message
    if ns.job then ns.job.running = false end
    if ns.job and ns.job.purchaseOnly then
        clearBankApproval()
        retirePurchaseOnly(ns.job)
        ns.Merchant.Stop("recipe")
    end
    ns.status = message
    if message == L.BANK_OVERRIDE_CHANGED and not alreadyReported then ns.Print(message) end
    ns.Refresh()
end

-- The resting status line derives its text from live state, so it may not show
-- why an explicit click was refused: report it once in chat when it does not.
local function refuseClick(message)
    pause(message)
    if not message or message == L.BANK_OVERRIDE_CHANGED then return end
    local shown = ns.UI and ns.UI.StatusText and ns.UI.StatusText()
    if shown ~= message then ns.Print(message) end
end

-- Display only: an unreadable profession refused a click and left its reason
-- as the project's status. The resting page replaces that reason by the resume
-- instruction once the project is readable again (UI restingJobStatus).
local function noteScanRefusal(recipes)
    ns.scanRefusal = not recipes and ns.job and ns.status or nil
end

-- True when the visible CAB status line already carries the message (the
-- native and Stock pages have none: UI.StatusText is nil there).
local function statusShows(message)
    local shown = ns.UI and ns.UI.StatusText and ns.UI.StatusText()
    return type(shown) == "string" and shown:find(message, 1, true) ~= nil
end

-- A refused launch or purchase start keeps or drops the project without any
-- other explanation outside the CAB page: say it once in chat. A changed quote
-- is printed by its own path.
local function explainRefusal(message)
    if type(message) ~= "string" or message == "" or message == L.BANK_OVERRIDE_CHANGED then return end
    if not statusShows(message) then ns.Print(message) end
end

-- A Create All that ends without starting any work drops the project it
-- created, and the resting status line no longer explains why (refused purchase,
-- recipe unavailable after a confirmation...): report the reason once in chat.
local function reportUnstartedAll(request)
    if request.committed or request.job or ns.bankConfirmation or ns.pendingStart then return end
    if type(lastPause) ~= "string" or lastPause == "" then return end
    if not statusShows(lastPause) and lastPause ~= lastPrinted then ns.Print(lastPause) end
end

-- Missing tools or stations allow a separate purchase-only action. Check every
-- dependency first: a cooldown or unavailable recipe must still prevent buying.
function ns.CraftReadiness(recipeID, plan)
    if ns.BankTransfer and ns.BankTransfer.IsBusy and ns.BankTransfer.IsBusy() then
        return false, L.BANK_TRANSFER_BUSY
    end
    if not recipeID then return false, L.SELECT_RECIPE end
    if plan and plan.inventoryUnknown then return false, L.INVENTORY_UNAVAILABLE end
    local seen, required = {}, {}
    local requirement, formatRequirement
    for _, step in ipairs(plan and plan.steps or {}) do
        required[step.recipeID] = (required[step.recipeID] or 0) + (step.crafts or 1)
    end
    local function check(id)
        if seen[id] then return true end
        seen[id] = true
        local ready, reason, kind, formatReason = ns.API.RecipeReady(id,
            required[id] or (id == recipeID and plan and plan.crafts) or 1)
        if ready then return true end
        if kind ~= "requirements" then
            return false, reason or L.RECIPE_TEMPORARILY_UNAVAILABLE, kind, formatReason
        end
        if not requirement then
            requirement, formatRequirement = reason or L.RECIPE_TEMPORARILY_UNAVAILABLE, formatReason
        end
        return true
    end
    local ready, reason, kind, formatReason = check(recipeID)
    if not ready then return false, reason, kind, formatReason end
    for _, step in ipairs(plan and plan.steps or {}) do
        ready, reason, kind, formatReason = check(step.recipeID)
        if not ready then return false, reason, kind, formatReason end
    end
    if requirement then return false, requirement, "requirements", formatRequirement end
    return true
end

local function approvedBasket(plan, quote, approval)
    if not approval then return true end
    if not quote or not quote.complete or quote.totalCost > approval.totalCost then return false end
    for itemID, quantity in pairs(quote.purchaseQuantities or plan.purchases or {}) do
        if quantity > (approval.purchaseQuantities[itemID] or 0) then return false end
    end
    return true
end

-- The smart action names what the user authorized, independently of whether
-- the recipe itself permits buying without its missing station or tool.
local function matchesActionIntent(actionIntent)
    if actionIntent == nil then return true end
    local plan = ns.plan
    if bankMessage() and ns.Bank then plan = bankPurchasePlan() or ns.Bank.Alternative(activeRecipes(), plan) end
    local needsPurchase = plan and next(plan.purchases or {}) ~= nil
    return actionIntent == (needsPurchase and "buy" or "craft")
end

local function runWithoutBank(approval, purchaseOnly, actionIntent)
    local previous = bankOverride
    bankOverride = approval
    if ns.job then ns.job.ignoreBank, ns.job.bankApproval = true, approval end
    local ok, err = pcall(ns.Start, purchaseOnly, false, actionIntent)
    bankOverride = previous
    if not ok then error(err) end
    ns.Refresh()
end

local function runBankPreparation(approval)
    local previous = bankPreparationApproval
    bankPreparationApproval = approval
    if ns.job then ns.job.ignoreBank, ns.job.bankApproval = false, approval end
    local ok, err = pcall(ns.Start, true, false, "buy")
    bankPreparationApproval = previous
    if not ok then error(err) end
    ns.Refresh()
end

local function purchaseApproval(quote, purchases)
    local approval = {totalCost = quote.totalCost, purchaseQuantities = {}}
    for id, quantity in pairs(quote.purchaseQuantities or purchases or {}) do
        approval.purchaseQuantities[id] = quantity
    end
    return approval
end

local function differentPurchaseCarts(left, leftPlan, right, rightPlan)
    local a = left.purchaseQuantities or left.basket or leftPlan.purchases or {}
    local b = right.purchaseQuantities or right.basket or rightPlan.purchases or {}
    for id, quantity in pairs(a) do if quantity ~= (b[id] or 0) then return true end end
    for id, quantity in pairs(b) do if quantity ~= (a[id] or 0) then return true end end
    return false
end

local function requestBankConfirmation(purchaseOnly, actionIntent)
    local recipes = activeRecipes()
    -- This action buys only the preferred plan's missing vendor supplies.
    -- A bank withdrawal is still needed afterwards, but does not authorize a
    -- bags-only replan or a repurchase of banked supplies.
    if bankPurchasePlan() and not ns.BankPurchaseWarning(recipes, ns.plan, ns.quote) then return false end
    local message, withdrawals = bankMessage(), ns.plan and ns.plan.bankWithdrawals
    if not message then
        local warning, _, retrievals = ns.BankPurchaseWarning(recipes, ns.plan, ns.quote)
        message, withdrawals = warning, retrievals
    end
    if not message then return false end
    local alternative, quote, allowed, reason = ns.Bank.Alternative(recipes, ns.plan)
    if not allowed then
        if not reason or reason == message then reason = withdrawalStatus(message, withdrawals) end
        pause(reason)
        return true
    end
    local approval = purchaseApproval(quote, alternative.purchases)
    local _, overlaps = bankPurchaseOverlap(recipes, alternative, quote)
    approval.bankRepurchases = overlaps
    local complementQuote, complementApproval
    if ns.Bank.Purchase then
        local plan, priced, canBuy = ns.Bank.Purchase(recipes, ns.plan, true)
        if plan and canBuy and differentPurchaseCarts(quote, alternative, priced, plan) then
            complementQuote = priced
            complementApproval = purchaseApproval(priced, plan.purchases)
        end
    end
    local context = {
        recipeID = ns.job and ns.job.recipeID or ns.selectedID,
        professionKey = ns.job and ns.job.professionKey or ns.selectedProfessionKey,
        quantity = ns.job and ns.job.remaining or ns.quantity,
        job = ns.job, quote = quote, approval = approval,
        native = not ns.catalogueActive,
        purchaseOnly = purchaseOnly == true,
        actionIntent = actionIntent,
        catalogueIncludeBank = catalogueIncludesBank(),
        complementQuote = complementQuote,
        complementApproval = complementApproval,
    }
    ns.bankConfirmation = context
    ns.status = withdrawalStatus(message, withdrawals)
    local function cancel()
        if ns.bankConfirmation == context then ns.bankConfirmation = nil; ns.Refresh() end
    end
    local function acceptAction(complementChoice)
        if ns.bankConfirmation ~= context then return end
        ns.CancelBankConfirmation()
        if context.native and nativeCovered() then
            refuseClick(L.ACTION_COVERED); return
        end
        local id = ns.job and ns.job.recipeID or ns.selectedID
        local key = ns.job and ns.job.professionKey or ns.selectedProfessionKey
        local quantity = ns.job and ns.job.remaining or ns.quantity
        if id ~= context.recipeID or key ~= context.professionKey or quantity ~= context.quantity
            or ns.job ~= context.job or combat() or ns.pendingStart or ns.Merchant.IsBusy()
            or catalogueIncludesBank() ~= context.catalogueIncludeBank
            or (context.native and ns.API.SelectedRecipeID() ~= id) then
            pause(L.BANK_OVERRIDE_CHANGED); return
        end
        if ns.API.IsOwnProfession() and ns.API.GetProfessionKey() == key then
            local fresh, err = ns.Scan(true, id)
            if not fresh or not fresh[id] then
                pause(err or L.CATALOGUE_RECIPE_CHANGED); noteScanRefusal(fresh); return
            end
            if ns.job then ns.job.recipes = fresh end
        end
        ns.Refresh()
        if context.native and nativeCovered() then refuseClick(L.ACTION_COVERED); return end
        if complementChoice then
            local plan, priced, canBuy, why = ns.Bank.Purchase(activeRecipes(), ns.plan, true)
            if not plan or not canBuy then pause(why or L.BANK_OVERRIDE_CHANGED); return end
            if not approvedBasket(plan, priced, context.complementApproval) then pause(L.BANK_OVERRIDE_CHANGED); return end
            runBankPreparation(context.complementApproval)
            return
        end
        local freshPlan, freshQuote, canProceed, why = ns.Bank.Alternative(activeRecipes(), ns.plan)
        if not canProceed then pause(why or L.PLAN_UNAVAILABLE); return end
        if not approvedBasket(freshPlan, freshQuote, approval) then pause(L.BANK_OVERRIDE_CHANGED); return end
        local _, freshOverlaps = bankPurchaseOverlap(activeRecipes(), freshPlan, freshQuote)
        if not bankPurchasesApproved(freshOverlaps, approval) then pause(L.BANK_OVERRIDE_CHANGED); return end
        runWithoutBank(approval, context.purchaseOnly, context.actionIntent)
    end
    local function accept(complementChoice)
        if ns.bankConfirmation ~= context then return end
        local request = allQuantityRequest
        if request then request.executing = true; lastPause, lastPrinted = nil, nil end
        local ok, err = pcall(acceptAction, complementChoice)
        if request then request.executing = false end
        settleAllQuantity()
        ns.Refresh()
        if not ok then error(err) end
        if request then reportUnstartedAll(request) end
    end
    local complement = complementQuote and {quote = complementQuote, onAccept = function() accept(true) end} or nil
    local shown = ns.Bank.RequestConfirmation(message, quote, function() accept(false) end, cancel, complement, withdrawals)
    if not shown then ns.bankConfirmation = nil; ns.status = message end
    ns.Refresh()
    return true
end

-- Hold only the current and previous submissions' cast identities. A delayed
-- notification from one batch must not close its successor before its START.
local lastBatch, previousBatch

local function castBatch(clickContext, native)
    local job = ns.job
    if not job or job.pending then return end
    if combat() then pause(L.CRAFT_PAUSED_COMBAT) return end
    if not ns.API.IsOwnProfession() or ns.API.GetProfessionKey() ~= job.professionKey then
        pause(L.REOPEN_PROFESSION_RESUME) return
    end
    if ns.Merchant.IsBusy() then
        pause(L.WAIT_PURCHASES_RESUME) return
    end
    if (UnitCastingInfo and UnitCastingInfo("player")) or (UnitChannelInfo and UnitChannelInfo("player")) then
        -- The launch was attempted: the visible project stays at rest with the
        -- quantity Create All chose, so "click Create" resumes exactly it.
        commitAllQuantity()
        pause(L.WAIT_ACTION_RESUME)
        explainRefusal(L.WAIT_ACTION_RESUME)
        return
    end
    ns.Refresh()
    if not ns.plan or not ns.plan.craftable then
        pause(L.INVENTORY_CHANGED_MISSING) return
    end
    local withdrawal = bankMessage()
    if withdrawal then pause(withdrawalStatus(withdrawal, ns.plan.bankWithdrawals)); return end
    if next(ns.plan.purchases) then
        pause(L.OPEN_MERCHANT_NEEDED) return
    end
    local step = ns.plan.steps[1]
    if not step then pause(L.NO_CRAFT_STEP) return end
    local recipe = job.recipes[step.recipeID]
    local batchCount = recipe.canCreateMultiple == false and 1 or step.crafts
    if clickContext and (clickContext.native and ns.API.SelectedRecipeID() ~= job.recipeID
        or clickContext.stepID and (step.recipeID ~= clickContext.stepID or batchCount ~= clickContext.batchCount)) then
        refuseClick(L.ACTION_CHANGED)
        return
    end
    local ready, reason, _, formatReason = ns.API.RecipeReady(step.recipeID, batchCount)
    if not ready then pause(reason or L.RECIPE_TEMPORARILY_UNAVAILABLE, nil, formatReason) return end
    local baseline = (ns.API.ReadBagCount or ns.API.CountItem)(recipe.outputItemID)
    if baseline == nil then pause(L.INVENTORY_UNAVAILABLE); return end
    local stale = checkRemainder(job)
    if stale then refuseClick(stale); return end
    if native and nativeCovered() then refuseClick(L.ACTION_COVERED); return end
    -- A real click submits one native batch of one recipe. Events can confirm
    -- its progress, but never authorize another recipe or another batch.
    job.pending = {
        recipeID = step.recipeID, itemID = recipe.outputItemID,
        before = baseline, lastCount = baseline, received = 0,
        unitOutput = recipe.outputCount, expected = recipe.outputCount * batchCount,
        requested = batchCount, successes = 0, credited = 0, completedGUIDs = {},
        started = now(), lastProgress = now(), succeeded = false, sawStart = false, castSerial = 0,
        phase = "running",
        -- Casts seen starting and not yet ended (success or failure), by cast
        -- GUID or by start order when the client gives none.
        open = {}, openCount = 0, failures = 0,
        unitOutputMax = recipe.outputCountMax or recipe.outputCount,
    }
    job.running = true
    trace("Click", job.pending)
    ns.status = rememberStatus(function() return L.CRAFTING_BATCH:format(recipe.name, batchCount) end)
    local prior = previousBatch
    previousBatch, lastBatch = lastBatch, job.pending
    local ok, err, kind, formatError = ns.API.Craft(step.recipeID, batchCount)
    trace("Craft", ok)
    -- An accepted submission ends the chance to reattach a late event to the
    -- previous batch: from now on it belongs to this one. A refused one keeps it.
    if ok then job.lastClosed = nil
    else lastBatch, previousBatch = previousBatch, prior end
    -- Started or refused by the client, this launch belongs to a visible project:
    -- a borrowed Create All quantity stays with it (Cancel abandons it).
    commitAllQuantity()
    if not ok then
        job.pending = nil
        pause(rememberStatus(function(translate)
            err = formatError and formatError() or translate(err)
            return L.CRAFT_REJECTED_RESUME:format(tostring(err))
        end))
        -- A blocked protected call was already reported by API.Craft.
        if kind ~= "protected" then explainRefusal(ns.status) end
    end
    ns.Refresh()
end

function ns.Start(purchaseOnlyIntent, allowCraft, actionIntent, clickContext)
    local native = (clickContext and clickContext.native) or not ns.catalogueActive
    if ns.BankTransfer and ns.BankTransfer.IsBusy and ns.BankTransfer.IsBusy() then
        ns.status = L.BANK_TRANSFER_BUSY
        return false
    end
    purchaseOnlyIntent = purchaseOnlyIntent == true
    local displayedQuote = clickContext and clickContext.quote
    if actionIntent == "buy" then
        allowCraft = false
        -- Legacy callers can pass the button's intent without a context. Bind
        -- them to the last quote before Refresh replaces it. Bank-dialog
        -- callbacks carry their own signed-off choice and ceiling.
        if not clickContext and not bankOverride and not bankPreparationApproval then displayedQuote = ns.quote end
    end
    if ns.pendingStart or ns.bankConfirmation then return end
    if ns.Merchant.IsBusy() or (ns.job and ns.job.awaitingPurchase) then
        ns.status = L.WAIT_PURCHASES_RESUME
        ns.Refresh()
        return
    end
    if ns.job and ns.job.pending then
        ns.status = ns.PendingCraftStatus() or L.WAIT_CRAFT_CONFIRMATION
        ns.Refresh()
        return
    end
    -- Without a project nothing was paused: use a neutral refusal.
    if combat() then refuseClick(ns.job and L.CRAFT_PAUSED_COMBAT or L.ACTION_BLOCKED_COMBAT); return end
    local id = ns.job and ns.job.recipeID or ns.selectedID
    local key = ns.job and ns.job.professionKey or ns.selectedProfessionKey or ns.professionKey
    if not id or not key then pause(L.SELECT_RECIPE); return end
    if not ns.job and abandoned and abandoned.recipeID == id and uncertainRemainder(abandoned) then
        needsQuantity[id], abandoned = true, nil
    end
    if ns.QuantityChoiceRequired(id, key) then refuseClick(L.CHOOSE_QUANTITY_AGAIN); return false end
    local stale = checkRemainder(ns.job)
    if stale then refuseClick(stale); return false end
    if clickContext and (clickContext.recipeID ~= id or not sameProfession(clickContext.professionKey, key)
        or clickContext.quantity ~= (ns.job and ns.job.remaining or ns.quantity)) then
        refuseClick(L.ACTION_CHANGED); return
    end
    ns.Refresh()
    local prebuy = bankPurchasePlan() ~= nil
    local partialPurchase = ns.quote and ns.quote.partial == true
    if prebuy or partialPurchase then purchaseOnlyIntent, allowCraft = true, false end
    -- Inventory may have changed since the action label was rendered. A Buy
    -- click never turns into a cast; a Craft click never authorizes a purchase.
    if not matchesActionIntent(actionIntent) then refuseClick(L.ACTION_CHANGED); return end
    -- Preserve the action the user clicked through a bank confirmation or a
    -- profession switch, even if a station becomes available while waiting.
    if not purchaseOnlyIntent and ns.API.IsOwnProfession() and ns.API.GetProfessionKey() == key then
        local readinessPlan = ns.plan
        if bankMessage() and ns.Bank then readinessPlan = bankPurchasePlan() or ns.Bank.Alternative(activeRecipes(), ns.plan) end
        if readinessPlan and next(readinessPlan.purchases or {}) then
            local _, _, kind = ns.CraftReadiness(id, readinessPlan)
            purchaseOnlyIntent = kind == "requirements"
        end
    end
    if requestBankConfirmation(purchaseOnlyIntent, actionIntent) then return end
    if ns.plan and next(ns.plan.purchases) and not CraftAutoBuyDB.autoBuy then
        pause(L.AUTO_BUY_DISABLED); return
    end
    if not ns.API.IsOwnProfession() or ns.API.GetProfessionKey() ~= key then
        if not ns.API.OpenProfession then pause(L.REOPEN_PROFESSION_RESUME); return end
        ns.pendingStart = {
            recipeID = id, professionKey = key, quantity = ns.job and ns.job.remaining or ns.quantity,
            started = now(), restoreCatalogue = ns.catalogueActive,
            requiresMerchant = ns.plan and next(ns.plan.purchases) ~= nil,
            ignoreBank = bankOverride ~= nil or (ns.job and ns.job.ignoreBank),
            bankApproval = bankOverride or (ns.job and ns.job.bankApproval),
            catalogueIncludeBank = catalogueIncludesBank(),
            purchaseOnly = purchaseOnlyIntent,
        }
        if ns.pendingStart.requiresMerchant and not ns.Merchant.IsOpen() then
            ns.pendingStart = nil; pause(L.OPEN_MERCHANT_NEEDED); return
        end
        ns.status = L.CATALOGUE_SWITCHING
        ns.Refresh()
        local ok, reason = ns.API.OpenProfession(key)
        if not ok then
            ns.pendingStart = nil
            refuseClick(reason or L.CATALOGUE_SWITCH_FAILED)
        else
            scanAttempts, partialAttempts = 0, 0
            rescanAt = now() + 0.2
        end
        return
    end
    -- Cached recipes are for browsing only. Re-read the live profession before
    -- any purchase, then plan from current bags, even without a BAG_UPDATE event.
    local recipes, err = ns.Scan(true, id)
    -- A recipe overlay can appear during the live rescan, including on
    -- Create All and a bank confirmation where there is no click context.
    if native and nativeCovered() then refuseClick(L.ACTION_COVERED); return end
    if not recipes or not recipes[id] or recipes[id].supported == false
        or (clickContext and clickContext.native and recipes[id].hasOptionalSlots) then
        refuseClick(err or L.CATALOGUE_RECIPE_CHANGED); noteScanRefusal(recipes); return
    end
    if ns.job then ns.job.recipes = recipes; ns.Refresh() end
    -- A partial scan returns only live records. The displayed plan may still
    -- rely on a saved record of a recipe that is loading: refuse the click.
    for _, step in ipairs(ns.plan and ns.plan.steps or {}) do
        if not recipes[step.recipeID] then refuseClick(L.LOADING_REAGENTS); return end
    end
    prebuy = bankPurchasePlan() ~= nil
    partialPurchase = ns.quote and ns.quote.partial == true
    if prebuy or partialPurchase then purchaseOnlyIntent, allowCraft = true, false end
    if not matchesActionIntent(actionIntent) then refuseClick(L.ACTION_CHANGED); return end
    if requestBankConfirmation(purchaseOnlyIntent, actionIntent) then return end
    if not approvedBasket(ns.plan, ns.quote, bankPreparationApproval or bankOverride or (ns.job and ns.job.bankApproval)) then
        clearBankApproval()
        pause(L.BANK_OVERRIDE_CHANGED); return
    end
    local existingProject = ns.job ~= nil and not ns.job.purchaseOnly
    if not ns.job and not prepareJob(recipes) then return end
    ns.job.pauseOnClose, ns.job.notedSelection = nil, nil
    if purchaseOnlyIntent then
        ns.job.purchaseOnly = true
        ns.job.bankPurchaseOnly = prebuy or nil
        ns.job.partialPurchaseOnly = partialPurchase or nil
    end
    local ready, reason, kind, formatReason = ns.CraftReadiness(id, ns.plan)
    if not ready and kind ~= "requirements" then pause(reason, nil, formatReason); return end
    if not matchesActionIntent(actionIntent) then refuseClick(L.ACTION_CHANGED); return end
    local purchaseOnly = purchaseOnlyIntent or (not ready and kind == "requirements")
    local nothingToBuy = not ns.plan or not ns.plan.craftable or not next(ns.plan.purchases)
    if purchaseOnly and nothingToBuy and existingProject and not purchaseOnlyIntent then
        -- The station or tool left before the page caught up: refuse this click
        -- but keep the project, its remaining count and its bags-only choice.
        -- Nothing is bought, so no spending ceiling may outlive this click.
        -- The page derives the missing requirement from live state.
        clearSpendingApproval()
        ns.Refresh()
        local shown = ns.UI and ns.UI.StatusText and ns.UI.StatusText()
        if reason and not (shown and shown:find(reason, 1, true)) then ns.Print(reason) end
        return
    end
    if purchaseOnly then
        ns.job.purchaseOnly = true
        if nothingToBuy then pause(ready and L.BUY_ONLY_READY or reason, nil, formatReason); return end
    end
    if ns.plan and ns.plan.craftable and next(ns.plan.purchases) then
        -- A changed live recipe can introduce purchases absent from the preview.
        if not CraftAutoBuyDB.autoBuy then pause(L.AUTO_BUY_DISABLED); return end
        if not ns.Merchant.IsOpen() then pause(L.OPEN_MERCHANT_NEEDED) return end
        if not ns.quote or not ns.quote.canBuy then
            pause(ns.quote and ns.Merchant.QuoteReason(ns.quote) or L.PURCHASES_CANNOT_START)
            return
        end
        ns.job.awaitingPurchase = true
        if not buyForCraft(displayedQuote, native) then
            ns.job.awaitingPurchase = nil
            -- A refused purchase start is a pause like any other refusal;
            -- buyForCraft already printed a changed quote.
            local reason = ns.status
            pause(reason, reason == L.BANK_OVERRIDE_CHANGED)
            explainRefusal(reason)
        else
            ns.status = ns.job.partialPurchaseOnly and L.ACTION_BUY_HERE_HELP
                or (ns.job.bankPurchaseOnly and L.BUY_THEN_CRAFT or (purchaseOnly and L.BUY_ONLY_HELP or L.BUY_THEN_CRAFT))
        end
        ns.Refresh()
        return
    end
    if allowCraft == false then
        -- Supplies may have reached the bags while the bank popup was open.
        -- Its now-unneeded spending approval must not survive this ready state.
        clearSpendingApproval()
        commitAllQuantity() -- The confirmed job is ready for its next click.
        pause(L.BANK_OVERRIDE_READY_CLICK)
    else castBatch(clickContext, native) end
end

-- Create All (CAB page or native page) borrows the maximum only while its
-- explicit action is pending. recipeID/key name the recipe the action selects
-- when it differs from the current CAB selection (native page); onRestore lets
-- that page restore its own input when nothing was committed.
local function borrowQuantity(start, recipeID, key, onRestore)
    local job = ns.job
    local request = {job = job, remaining = job and job.remaining, total = job and job.total,
        ignoreBank = job and job.ignoreBank, executing = true, onRestore = onRestore}
    if recipeID then
        local owned = quantityRecipeID == recipeID and quantityProfessionKey == key
        request.quantity = owned and ns.quantity or 1
        request.recipeID, request.professionKey = recipeID, key
        request.quantityRecipeID, request.quantityProfessionKey = recipeID, key
    else
        request.quantity, request.recipeID, request.professionKey = ns.quantity, ns.selectedID, ns.selectedProfessionKey
        request.quantityRecipeID, request.quantityProfessionKey = quantityRecipeID, quantityProfessionKey
    end
    allQuantityRequest = request
    lastPause, lastPrinted = nil, nil
    local ok, err = pcall(start)
    request.executing = false
    settleAllQuantity()
    ns.Refresh()
    if not ok then error(err) end
    reportUnstartedAll(request)
    return request.committed == true or ns.bankConfirmation ~= nil or ns.pendingStart ~= nil
end

function ns.StartAll(purchaseOnlyIntent)
    if not ns.CanEditQuantity() then return false end
    if ns.QuantityChoiceRequired(ns.selectedID) then return false end
    if combat() then ns.Start(purchaseOnlyIntent); return false end
    ns.Refresh()
    local maximum = tonumber(ns.maxCrafts)
    if not maximum or maximum < 1 then return false end
    return borrowQuantity(function()
        ns.SetQuantity(maximum)
        ns.Start(purchaseOnlyIntent)
    end)
end

-- The native Create All uses the same transaction: a cancelled confirmation or
-- a refusal before its project exists leaves CAB's quantity, and the native
-- input through onRestore, as they were for the next Create.
function ns.StartNativeAll(recipeID, maximum, purchaseOnlyIntent, onRestore)
    if nativeCovered() then
        ns.Print(L.ACTION_COVERED); return false
    end
    if ns.QuantityChoiceRequired(recipeID) then return false end
    if ns.job then return ns.StartNative(recipeID, maximum, purchaseOnlyIntent) end
    if not ns.CanEditQuantity() then return false end
    local started = false
    borrowQuantity(function()
        started = ns.StartNative(recipeID, maximum, purchaseOnlyIntent) == true
    end, recipeID, ns.professionKey, onRestore)
    return started
end

-- Explicit clicks in the native profession page use exactly the same live
-- planning, purchase and cast continuation as clicks in the catalogue.
function ns.StartNative(recipeID, quantity, purchaseOnlyIntent, actionIntent, clickContext)
    if nativeCovered() then
        ns.Print(L.ACTION_COVERED); return false
    end
    if ns.QuantityChoiceRequired(recipeID) then ns.Print(L.CHOOSE_QUANTITY_AGAIN); return false end
    if ns.catalogueActive or combat() or not ns.API.IsOwnProfession()
        or ns.API.GetProfessionKey() ~= ns.professionKey
        or ns.API.SelectedRecipeID() ~= recipeID then return false end
    if ns.pendingStart or ns.bankConfirmation or ns.Merchant.IsBusy() then return false end
    if ns.job then
        if ns.job.recipeID ~= recipeID or ns.job.professionKey ~= ns.professionKey then return false end
        ns.Start(purchaseOnlyIntent, nil, actionIntent, clickContext)
        return true
    end
    local recipe = ns.recipes[recipeID]
    if not recipe or recipe.supported == false or recipe.hasOptionalSlots then return false end
    quantity = tonumber(quantity)
    if not quantity or quantity ~= quantity or quantity == math.huge or quantity == -math.huge then return false end
    ns.selectedID, ns.selectedProfessionKey = recipeID, ns.professionKey
    ns.SetQuantity(quantity)
    ns.Start(purchaseOnlyIntent, nil, actionIntent, clickContext)
    return true
end

-- Called by the native spell-action overlay's click notification. Opening is
-- performed by that button, never by a protected API from this Lua callback.
-- Schedule a data refresh only: a failed open must not leave a fake busy job.
function ns.ProfessionOpenClicked(recipeID, key)
    if ns.job or ns.pendingStart or ns.bankConfirmation or ns.Merchant.IsBusy() or ns.InCombat() then return false end
    local selectedKey = ns.selectedProfessionKey or ns.professionKey
    local recipe = activeRecipes()[recipeID]
    if recipeID ~= ns.selectedID or not sameProfession(key, selectedKey)
        or not recipe or recipe.supported == false then return false end
    scanAttempts, partialAttempts, rescanAt = 0, 0, now() + 0.2
    ns.status = L.CATALOG_VERIFY_HELP
    ns.Refresh()
    return true
end

-- Verification may rescan an already open profession. Opening another source
-- requires the native spell-action button or the profession's own native tab.
function ns.VerifySelectedRecipe()
    if ns.job or ns.pendingStart or ns.bankConfirmation or ns.Merchant.IsBusy() then return false end
    if combat() then refuseClick(L.ACTION_BLOCKED_COMBAT); return false end
    local id, key = ns.selectedID, ns.selectedProfessionKey or ns.professionKey
    if not id or not key then pause(L.SELECT_RECIPE); return false end
    if ns.API.IsOwnProfession() and sameProfession(ns.API.GetProfessionKey(), key) then
        local recipes, reason = ns.Scan(true, id)
        if not recipes or not recipes[id] or recipes[id].supported == false then
            refuseClick(reason or L.CATALOGUE_RECIPE_CHANGED); return false
        end
        ns.status = L.VERIFY_READY_CLICK
        ns.Refresh()
        return true
    end
    refuseClick(L.CATALOG_VERIFY_HELP)
    return false
end

local function finishProfessionSwitch()
    local pending = ns.pendingStart
    if not pending then return end
    if now() - pending.started > 10 then
        ns.pendingStart = nil
        pause(L.CATALOGUE_SWITCH_TIMEOUT)
        return
    end
    if not ns.API.IsOwnProfession() or ns.API.GetProfessionKey() ~= pending.professionKey
        or ns.professionKey ~= pending.professionKey or ns.scanError then return end
    if pending.requiresMerchant and not ns.Merchant.IsOpen() then
        ns.pendingStart = nil; pause(L.OPEN_MERCHANT_NEEDED); return
    end
    ns.pendingStart = nil
    local recipe = ns.recipes[pending.recipeID]
    if not recipe or recipe.supported == false then pause(L.CATALOGUE_RECIPE_CHANGED); return end
    ns.selectedID, ns.selectedProfessionKey = pending.recipeID, pending.professionKey
    ns.quantity = pending.quantity
    quantityRecipeID, quantityProfessionKey = pending.recipeID, pending.professionKey
    if ns.job then ns.job.recipes = ns.recipes end
    clearBankApproval()
    if pending.restoreCatalogue and ns.UI and ns.UI.Show then ns.UI.Show() end
    ns.status = L.VERIFY_READY_CLICK
    ns.Refresh()
end

-- Seconds without any progress after which a submitted batch is held to have
-- ended with a confirmation missing.
local CONFIRMATION_TIMEOUT = 45
-- Seconds an incomplete batch (fewer reported successes than requested, all
-- of them delivered, none reported failed) stays open after the client
-- reported the end of its series, or after its last success when that came
-- later: a late success or a late start of that batch still belongs to it,
-- before any new click can use its remainder. Not a measure of the game: a
-- margin.
local LATE_SETTLE = 0.7

-- Display and Cancel only: where a submitted batch stands. "running" while
-- the launch's own message is exact (job.running); "active" while the batch
-- may still craft or deliver after that flag was cleared (profession closed,
-- combat, settling delay: ns.CraftBatchActive); "waiting" once the client
-- reported the end of the batch but a reported success has not delivered its
-- items yet; "excess" once the batch has ended with more items than its
-- reported successes can give (no cast left open); "missing" after the
-- confirmation delay. Nil without a record.
-- Nothing here buys, crafts, credits or clears a record.
local function pendingPhase()
    local job = ns.job
    local pending = job and job.pending
    if not pending then return nil end
    if job.running then return "running" end
    -- An incomplete record (castBatch always sets it) or an unknown batch
    -- activity may still go on.
    local batchActive = ns.CraftBatchActive
    if type(pending.lastProgress) ~= "number" or type(batchActive) ~= "function" or batchActive() then
        return "active"
    end
    -- The items may come from mail, the bank, a trade, or a craft the game
    -- did not report: finishPending keeps the record, and says so.
    if (pending.openCount or 0) == 0
        and pending.received > pending.successes * (pending.unitOutputMax or pending.unitOutput) then
        return "excess"
    end
    if pending.notifiedTimeout or now() - pending.lastProgress > CONFIRMATION_TIMEOUT then return "missing" end
    return "waiting"
end
ns.PendingCraftPhase = pendingPhase

-- The status of a project whose batch is no longer running, derived from
-- live state like the resting statuses: reopening the profession never
-- resumes such a project, so no stored "paused" text may describe it.
-- Returns the status line and its hover detail, or nil while job.running.
local function basketBusy()
    local state = ns.Basket and ns.Basket.State and ns.Basket.State()
    return state == "running" or state == "stopping"
end

function ns.PendingCraftStatus()
    local phase = pendingPhase()
    if phase == "active" then return L.WAIT_CRAFT_CONFIRMATION end
    if phase ~= "waiting" and phase ~= "missing" and phase ~= "excess" then return nil end
    local job, pending = ns.job, ns.job.pending
    local recipe = job.recipes and job.recipes[pending.recipeID]
    local name = recipe and recipe.name or ns.ItemName(pending.itemID)
    local detail = L.CRAFT_PENDING_COUNTS:format(tostring(name),
        tonumber(pending.credited) or 0, tonumber(pending.requested) or 0)
    -- What each confirmation reported, so a contradiction can be read.
    detail = detail .. "\n" .. L.CRAFT_PENDING_EVIDENCE:format(tonumber(pending.successes) or 0,
        tonumber(pending.received) or 0)
    if phase == "waiting" then return L.CRAFT_PENDING_WAITING, detail end
    if phase == "excess" then
        local extra = (tonumber(pending.received) or 0)
            - (tonumber(pending.successes) or 0) * (pending.unitOutputMax or pending.unitOutput)
        detail = detail .. "\n" .. L.CRAFT_PENDING_EXCESS_DETAIL:format(extra, tonumber(job.remaining) or 0)
        if basketBusy() then return L.CRAFT_PENDING_EXCESS_BASKET, detail end
        return L.CRAFT_PENDING_EXCESS, detail
    end
    -- While the basket buys or checks its last lot, /cab stop and Stop act on
    -- the purchase first: the advice must not promise an abandon.
    if basketBusy() then return L.CRAFT_CONFIRMATION_MISSING_BASKET, detail end
    return L.CRAFT_CONFIRMATION_MISSING, detail
end

-- A full-bag craft on Forever can end with FAILED_QUIET and a stopped
-- series, but no ordinary FAILED or INTERRUPTED. Neither signal alone
-- identifies an interrupted batch. Allow the normal late events first.
local function settleQuietCast(pending, count)
    local guid = pending.quietGUID
    if not guid or not pending.seriesStopAt or not pending.stopped
        or pending.openCount ~= 1 or pending.castGUID ~= guid or not pending.open[guid]
        or now() <= math.max(pending.quietAt, pending.seriesStopAt) + LATE_SETTLE
        or count == nil or pending.credited < pending.successes
        or pending.received > pending.successes * (pending.unitOutputMax or pending.unitOutput) then return end
    local read = C_TradeSkillUI and C_TradeSkillUI.GetRemainingRecasts
    if type(read) ~= "function" then return end
    local ok, remaining = pcall(read)
    if not ok or cleanNumber(remaining) ~= 0 or not ns.ActionButtons
        or not ns.ActionButtons.ProfessionCastIdle or not ns.ActionButtons.ProfessionCastIdle() then return end
    -- Keep this exact identity for the normal correction path if a late
    -- success arrives. A failure never credits an item or starts a retry.
    pending.completedGUIDs[guid] = "failed"
    pending.open[guid], pending.openCount, pending.castGUID = nil, 0, nil
    pending.quietGUID, pending.quietAt = nil, nil
    pending.failures = pending.failures + 1
    trace("Note", "QUIET-END")
end

local function finishPending()
    local job = ns.job
    local pending = job and job.pending
    if not pending then return end
    local count = (ns.API.ReadBagCount or ns.API.CountItem)(pending.itemID)
    local lastCount = pending.lastCount
    -- Count receipts cumulatively: depositing an already received output in the
    -- bank must not erase its confirmation or prevent the rest of a batch ending.
    if count ~= nil then
        pending.received = pending.received + math.max(0, count - pending.lastCount)
        pending.lastCount = count
    end
    local received = math.floor(pending.received / pending.unitOutput)
    local confirmed = math.min(pending.requested, pending.successes, received)
    if confirmed > pending.credited then
        local added = confirmed - pending.credited
        pending.credited, pending.lastProgress, pending.notifiedTimeout = confirmed, now(), nil
        if pending.recipeID == job.recipeID then job.remaining = math.max(0, job.remaining - added) end
        ns.Refresh()
    end
    trace("Bag", count, lastCount, pending)
    if pending.quietGUID then settleQuietCast(pending, count) end
    -- More items than the reported successes can give: a craft may have been
    -- made without its success being seen. That is no proof of a craft (mail,
    -- a trade), so nothing is credited, but the record cannot close on it.
    local unexplained = pending.received > pending.successes * (pending.unitOutputMax or pending.unitOutput)
    local settled = pending.stopped and pending.credited >= pending.successes
        and (pending.openCount or 0) == 0 and not unexplained and not ns.CraftBatchActive()
    if pending.credited >= pending.requested or settled then
        trace("Settle", pending)
        job.pending, job.running = nil, false
        -- An incomplete batch keeps its record a while: a late event of the
        -- same recipe reopens it before a new click can use its remainder.
        if pending.credited < pending.requested and job.remaining > 0 then
            pending.closedAt = now()
            job.lastClosed = pending
        end
        if job.remaining <= 0 then
            local total = job.total
            ns.status = rememberStatus(function() return L.PROJECT_COMPLETE:format(total) end)
            ns.Print(ns.status)
            ns.job = nil
            ns.Refresh()
        else
            ns.status = (pending.stopped and pending.credited < pending.requested)
                and L.CRAFT_INTERRUPTED or L.CRAFT_NEXT_CLICK
            ns.Refresh()
        end
    elseif not pending.notifiedTimeout and now() - pending.lastProgress > CONFIRMATION_TIMEOUT then
        pending.notifiedTimeout = true
        trace("Timeout", pending)
        -- Keep the pending record: an ambiguous operation must not be retried.
        job.running = false
        local advice = ns.PendingCraftStatus() or L.CRAFT_CONFIRMATION_MISSING
        ns.status = advice
        pending.phase = pendingPhase()
        ns.Refresh()
        -- The native page has no status line and the window may be closed:
        -- say once in chat how this project ends (an excess is said once).
        if pending.phase == "excess" then
            if pending.notifiedExcess then return end
            pending.notifiedExcess = true
        end
        if not statusShows(advice) then ns.Print(advice) end
        -- Advice given during a basket purchase, or while the batch still
        -- settles, is followed once by the plain advice of the phase reached.
        pending.adviceAfterBasket = (basketBusy() or (pending.phase ~= "missing" and pending.phase ~= "excess")) or nil
    else
        -- A phase can change without an event of its own (a delay ends, a late
        -- cast): redraw once per change, so no page keeps an earlier text.
        local phase = pendingPhase()
        if phase ~= pending.phase then
            -- A reopened record replaces a resting action even on its first draw.
            local first = pending.phase == nil
            pending.phase = phase
            if not first or pending.reopened then
                ns.status = ns.PendingCraftStatus() or ns.status
                ns.Refresh()
            end
        end
        -- More items than the reported successes, and no cast of the player
        -- for a few seconds (a series may still go on): say once in chat how
        -- this project ends. The status line shows the phase at once.
        local castGap = ns.Basket and tonumber(ns.Basket.CAST_GAP) or 5
        if phase == "excess" and not pending.notifiedExcess
            and now() - (tonumber(pending.lastCast) or 0) >= castGap then
            pending.notifiedExcess = true
            local advice = ns.PendingCraftStatus()
            if advice and not statusShows(advice) then ns.Print(advice) end
            pending.adviceAfterBasket = basketBusy() or nil
        end
    end
end

-- For the bank deposit guard. True while the submitted batch may still craft
-- or deliver. The pending record alone does not say so: it is kept on purpose
-- when a confirmation is missing, so that nothing is retried, long after the
-- batch has ended. The batch has ended once the client reported its stop: at
-- once for a failed or interrupted cast, after the settling delay for a stopped
-- craft. It has also ended when nothing has progressed for the confirmation
-- delay; while the project is still flagged as running, finishPending clears
-- that flag at the same delay. A cast bar that is absent between two items of
-- a live batch is neither.
function ns.CraftBatchActive()
    local job = ns.job
    local pending = job and job.pending
    if not pending then return false end
    if job.running then return true end
    local quiet = now() - pending.lastProgress > CONFIRMATION_TIMEOUT
    -- A cast of this batch was seen starting and has not ended: it may still
    -- craft, whatever stop was reported meanwhile (it may be a previous one's).
    if (pending.openCount or 0) > 0 and not quiet then return true end
    if pending.stopped then
        local untilTime = pending.settleAt
        -- Only a failure at this end waives the margin. A later START or
        -- success can continue an interrupted series. Keep the cumulative
        -- failure count for diagnostics without shortening the new wait.
        if pending.stopAt and not pending.endedByFailure
            and pending.successes < pending.requested and pending.credited >= pending.successes then
            -- Keep the boundary itself: OnUpdate can precede START in that frame.
            if now() <= pending.stopAt + LATE_SETTLE then return true end
        end
        return untilTime ~= nil and now() < untilTime
    end
    return not quiet
end

local function castEvent(event, unit, castGUID, spellID)
    -- The client may hide another unit's cast: test for a secret before comparing.
    if (issecretvalue and issecretvalue(unit)) or unit ~= "player" then return end
    -- Any successful cast: a recipe with a cooldown of its own starts it now.
    if event == "UNIT_SPELLCAST_SUCCEEDED" and ns.API.NoteRecipeCast then ns.API.NoteRecipeCast(cleanNumber(spellID)) end
    local job = ns.job
    local pending = job and job.pending
    -- The values as received, for the diagnostics log only.
    local receivedGUID, receivedSpell = castGUID, spellID
    if issecretvalue and issecretvalue(castGUID) then castGUID = nil end
    if type(castGUID) ~= "string" or castGUID == "" then castGUID = nil end
    if event == "UNIT_SPELLCAST_FAILED_QUIET" then
        -- Only a known open cast of this recipe and this player. The
        -- separate trace listener records raw events, including duplicates.
        if pending and castGUID and cleanNumber(spellID) == pending.recipeID
            and pending.castGUID == castGUID and pending.open[castGUID]
            and pending.openCount == 1 and not pending.quietGUID then
            pending.quietGUID, pending.quietAt = castGUID, now()
        end
        return
    end
    if castGUID and previousBatch and cleanNumber(spellID) == previousBatch.recipeID
        and (previousBatch.completedGUIDs[castGUID] or previousBatch.open[castGUID]) then
        trace("Spell", event, receivedGUID, receivedSpell, "duplicate")
        return
    end
    if not job then confirmStop(event, castGUID, cleanNumber(spellID)) end
    -- A success can supersede an earlier interruption of the very same
    -- identifiable cast. It still needs its products before it earns credit.
    -- Never infer that two anonymous notifications describe the same cast.
    local record = pending or (job and job.lastClosed)
    local corrected = castGUID and record and event == "UNIT_SPELLCAST_SUCCEEDED"
        and record.completedGUIDs[castGUID] == "failed"
    local reopened = false
    if not pending then
        -- A start or a success of the recipe of a batch closed incomplete a
        -- moment ago: that batch went on, or its success came late. Reopen its
        -- record, counts kept, before a new click can use its remainder.
        local closed = job and job.lastClosed
        if closed and (event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_SUCCEEDED")
            and cleanNumber(spellID) == closed.recipeID and closed.closedAt
            and now() - closed.closedAt <= REOPEN_WINDOW then
            -- A repeat of an already counted spell must not cancel a valid purchase.
            if castGUID and closed.completedGUIDs[castGUID] and not corrected then
                trace("Spell", event, receivedGUID, receivedSpell, "duplicate"); return
            end
            reopenBatch(job)
            pending = closed
            reopened = true
        else
            trace("Spell", event, receivedGUID, receivedSpell, "idle"); return
        end
    end
    -- Any cast event of the player, whatever its spell: the basket waits a
    -- few seconds after it while the batch was not reported stopped
    -- (Basket.CAST_GAP). It counts nothing and authorizes nothing.
    pending.lastCast = now()
    -- If the bar is already clear at the end event, this is our first
    -- idle sample. Otherwise the basket or the next poll observes it.
    if pending.barObserved and event ~= "UNIT_SPELLCAST_START" and ns.Basket and ns.Basket.SampleCraftBar then
        ns.Basket.SampleCraftBar(pending, pending.lastCast)
    end
    spellID = cleanNumber(spellID)
    if spellID ~= pending.recipeID then trace("Spell", event, receivedGUID, receivedSpell, "other"); return end
    pending.open = pending.open or {}
    pending.openCount = pending.openCount or 0
    if event == "UNIT_SPELLCAST_START" then
        if pending.completedGUIDs[castGUID or ""] then
            trace("Spell", event, receivedGUID, spellID, "duplicate"); return
        end
        pending.castGUID, pending.sawStart, pending.endedByFailure = castGUID, true, nil
        pending.quietGUID, pending.quietAt, pending.seriesStopAt = nil, nil, nil
        pending.castSerial, pending.lastProgress = pending.castSerial + 1, now()
        -- A cast of the recipe after a reported stop: the series goes on, or
        -- that stop belonged to a previous one. Either way it ends nothing.
        if pending.stopped then pending.stopped, pending.settleAt, pending.stopAt = false, nil, nil end
        local key = castGUID or ("serial:" .. pending.castSerial)
        if not pending.open[key] then pending.open[key], pending.openCount = now(), pending.openCount + 1 end
        trace("Spell", event, receivedGUID, spellID, "used", pending)
        if reopened then
            pending.phase = pendingPhase()
            ns.status = ns.PendingCraftStatus() or ns.status
            ns.Refresh()
        end
        return
    end
    if event ~= "UNIT_SPELLCAST_SUCCEEDED" and event ~= "UNIT_SPELLCAST_FAILED"
        and event ~= "UNIT_SPELLCAST_INTERRUPTED" then return end
    -- An end already counted for its cast.
    if castGUID and pending.completedGUIDs[castGUID] and not corrected then
        trace("Spell", event, receivedGUID, spellID, "duplicate"); return
    end
    -- The open cast this end belongs to: its own GUID, else the oldest one
    -- started without a readable GUID, else (no GUID here) the oldest open
    -- cast. An end with another GUID while casts of this batch are open is
    -- another cast's (a previous batch's): it counts nothing here.
    local key, oldest, oldestUnknown
    for open, started in pairs(pending.open) do
        if not oldest or started < pending.open[oldest] then oldest = open end
        if open:sub(1, 7) == "serial:" and (not oldestUnknown or started < pending.open[oldestUnknown]) then
            oldestUnknown = open
        end
    end
    if corrected then key = nil -- Its failure already removed this cast.
    elseif castGUID and pending.open[castGUID] then key = castGUID
    elseif oldestUnknown then key = oldestUnknown
    elseif oldest and not castGUID then key = oldest
    elseif oldest then
        trace("Spell", event, receivedGUID, spellID, "guid", pending)
        return
    end
    local identity = castGUID or key or ("serial:" .. pending.castSerial)
    if pending.completedGUIDs[identity] and not corrected then
        trace("Spell", event, receivedGUID, spellID, "duplicate"); return
    end
    pending.completedGUIDs[identity] = event == "UNIT_SPELLCAST_SUCCEEDED" or "failed"
    if key then
        pending.completedGUIDs[key] = pending.completedGUIDs[identity]
        pending.open[key], pending.openCount = nil, math.max(0, pending.openCount - 1)
    end
    if pending.castGUID == castGUID or key == pending.castGUID then pending.castGUID = nil end
    if key and key == pending.quietGUID then pending.quietGUID, pending.quietAt = nil, nil end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        pending.successes = math.min(pending.requested, pending.successes + 1)
        pending.succeeded, pending.lastProgress, pending.endedByFailure = true, now(), nil
        -- A stop reported while this cast was open (or before a late success)
        -- may belong to a previous batch: the late delay counts from this end.
        if pending.stopped then pending.stopAt = now() end
        trace("Spell", event, receivedGUID, spellID, "used", pending)
        finishPending()
    else
        pending.failures = (pending.failures or 0) + 1
        pending.endedByFailure = true
        pending.stopped, pending.stopAt = true, now()
        job.running = false
        ns.status = L.CRAFT_INTERRUPTED
        trace("Spell", event, receivedGUID, spellID, "used", pending)
        finishPending()
        ns.Refresh()
    end
end

function ns.OnEvent(event, ...)
    if event == "ADDON_LOADED" then
        if ... == addonName then
            -- An edited or damaged saved file can hold any type: repair it here,
            -- before the rest of the initialization and every later read.
            if type(CraftAutoBuyDB) ~= "table" then CraftAutoBuyDB = {} end
            if type(CraftAutoBuyDB.vendorItems) ~= "table" then CraftAutoBuyDB.vendorItems = {} end
            if CraftAutoBuyDB.autoBuy == nil then CraftAutoBuyDB.autoBuy = true end
            if CraftAutoBuyDB.openAtMerchant == nil then CraftAutoBuyDB.openAtMerchant = false end
            -- A preference that is not a boolean is off, as the purchase buttons
            -- already read it: an unreadable value never allows spending.
            if CraftAutoBuyDB.autoBuy ~= true then CraftAutoBuyDB.autoBuy = false end
            if CraftAutoBuyDB.openAtMerchant ~= true then CraftAutoBuyDB.openAtMerchant = false end
            -- Opening the basket with the merchant is on unless explicitly off:
            -- a damaged value only ever opens a window, it never spends.
            if CraftAutoBuyDB.basketAutoOpen ~= false then CraftAutoBuyDB.basketAutoOpen = true end
            -- Apply this character's saved language before creating the UI.
            if ns.Settings then ns.Settings.Install()
            else ns.Locale.SetLocale(ns.Locale.GetClientLocale()) end
            if ns.Merchant.RestoreOrder then ns.Merchant.RestoreOrder() end
            ns.status = L.OPEN_PROFESSION_SELECT_RECIPE
            initialized = true
            for id in pairs(defaultVendors) do ns.vendorItems[id] = true end
            for id, enabled in pairs(CraftAutoBuyDB.vendorItems) do
                -- Only an item ID with an explicit choice is a vendor entry;
                -- anything else leaves the saved list too.
                if validVendorItemID(id) and type(enabled) == "boolean" then ns.vendorItems[id] = enabled
                else CraftAutoBuyDB.vendorItems[id] = nil end
            end
            if ns.NativeRecipeFilter then ns.NativeRecipeFilter.LoadSettings() end
            if ns.Catalogue then ns.Catalogue.Load() end
            if ns.Stock then ns.Stock.Init() end
            if ns.BankTransferAPI then ns.BankTransferAPI.Init() end
            if ns.BankTransferUI then ns.BankTransferUI.Init() end
            if ns.Bootstrap then ns.Bootstrap.Init() end
            if ns.BootstrapUI then ns.BootstrapUI.Init() end
        elseif not initialized then return end
        if ns.NativeCraft then ns.NativeCraft.Install() end
        if ns.NativeUI then ns.NativeUI.Install() end
        if ns.NativeRecipeFilter then ns.NativeRecipeFilter.Install() end
        if ns.UI and ns.UI.Install then ns.UI.Install() end
        if ns.StockUI then ns.StockUI.Install() end
        if ... ~= addonName then
            if ns.Settings then ns.Settings.Install() end
            return
        end
    elseif event == "PLAYER_ENTERING_WORLD" or event == "SKILL_LINES_CHANGED" then
        if ns.Catalogue then ns.Catalogue.Load() end
        if ns.Catalogue and ns.Catalogue.RefreshMetadata then ns.Catalogue.RefreshMetadata() end
        if ns.Bootstrap then ns.Bootstrap.Wake() end
        if ns.Transmutations then
            ns.Transmutations.InvalidateProfessions()
            if event == "PLAYER_ENTERING_WORLD" then ns.Transmutations.Start() end
        end
        if ns.API.IsOwnProfession() then scanAttempts, partialAttempts = 0, 0; rescanAt = now() + 0.2 end
        if ns.UI and ns.UI.Install then ns.UI.Install() end
        if ns.StockUI then ns.StockUI.Install() end
        ns.Refresh()
    elseif event == "TRADE_SKILL_FAVORITES_CHANGED" then
        -- Favorite changes only update browsing metadata. They neither open a
        -- profession nor schedule another scan/purchase/cast.
        if ns.Catalogue and ns.Catalogue.RefreshMetadata then ns.Catalogue.RefreshMetadata(...) end
        ns.Refresh()
    elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" or event == "TRADE_SKILL_DETAILS_UPDATE"
        or event == "TRADE_SKILL_DATA_SOURCE_CHANGED" or event == "NEW_RECIPE_LEARNED" then
        if event == "NEW_RECIPE_LEARNED" and ns.Bootstrap and ns.Bootstrap.OnRecipeLearned then
            local recipeID, _, baseRecipeID = ...
            ns.Bootstrap.OnRecipeLearned(recipeID, baseRecipeID)
        end
        if event == "TRADE_SKILL_SHOW" then professionClosed = false end
        local closedSource = event == "TRADE_SKILL_DATA_SOURCE_CHANGED" and professionClosed and not ns.API.GetProfessionKey()
        if (event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_DATA_SOURCE_CHANGED")
            and not ns.job and not closedSource and not ns.catalogueActive and not ns.pendingStart then
            ns.selectedID = nil
        end
        scanAttempts, partialAttempts = 0, 0
        rescanAt = now() + 0.2
        if ns.NativeUI then ns.NativeUI.Install() end
        if ns.NativeCraft then ns.NativeCraft.Install() end
        if ns.NativeRecipeFilter then ns.NativeRecipeFilter.Install() end
        if ns.UI and ns.UI.Install then ns.UI.Install() end
        if ns.StockUI then ns.StockUI.Install() end
    elseif event == "TRADE_SKILL_CLOSE" then
        ns.CancelBankConfirmation()
        professionClosed = true
        if ns.job then ns.job.pauseOnClose, ns.job.notedSelection = true, nil end
        local dropped = partialScan ~= nil
        partialScan = nil -- A partial live map never outlives the open window.
        ns.recipeRevision = (ns.recipeRevision or 0) + 1
        if ns.NativeCraft then ns.NativeCraft.Refresh() end
        ns.PausePurchaseContinuation()
        if ns.job then
            if ns.job.pending then trace("Note", "CLOSE") end
            -- The project's purchases only: a merchant basket goes on.
            ns.Merchant.Stop("recipe")
            ns.job.running = false
            -- Reopening resumes a resting project, never one whose batch still
            -- awaits its confirmation: keep that wait's own message.
            ns.status = ns.PendingCraftStatus() or L.PROJECT_PAUSED_REOPEN
            ns.Refresh()
        elseif dropped then
            -- The page was planned from the map just dropped: show the saved
            -- catalogue now, as the next withdrawal plans from it.
            ns.Refresh()
        end
    elseif event == "MERCHANT_SHOW" then
        if not ns.Merchant.IsOpen() then
            openOnMerchantVisit = CraftAutoBuyDB.openAtMerchant == true
        end
        ns.Merchant.Open()
        local sold = learnVendors()
        ns.Refresh()
        if ns.Settings then ns.Settings.Install() end
        -- The basket view is created under the CraftAutoBuy merchant button.
        if ns.BasketUI and ns.BasketUI.Install then ns.BasketUI.Install() end
        if ns.Basket and ns.Basket.OnMerchantShow then ns.Basket.OnMerchantShow() end
        openAtSupplier(sold)
    elseif event == "MERCHANT_CLOSED" then
        -- Closing the merchant is one of the basket's stop signals.
        if ns.Basket and ns.Basket.OnMerchantClosed then ns.Basket.OnMerchantClosed() end
        ns.CancelBankConfirmation()
        openOnMerchantVisit = false
        if ns.pendingStart and ns.pendingStart.requiresMerchant then
            ns.pendingStart = nil
            ns.status = L.OPEN_MERCHANT_NEEDED
        end
        ns.PausePurchaseContinuation()
        ns.Merchant.Close()
        ns.Refresh()
    elseif event == "BANKFRAME_OPENED" or event == "BANKFRAME_CLOSED" then
        invalidateCatalogue()
        ns.Refresh()
    elseif event == "BAG_UPDATE" then
        -- Personal bank containers are read and published by Stock, only when
        -- their counts change: a bank sort must not rebuild every frame.
        local bag = ...
        bagUpdates = true
        if not (ns.Stock and ns.Stock.IsPersonalBankContainer and ns.Stock.IsPersonalBankContainer(bag)) then
            inventoryChanged = true
        end
    elseif event == "BAG_UPDATE_DELAYED" then
        -- Without any BAG_UPDATE (other clients, synthetic updates) assume the bags changed.
        local refresh = inventoryChanged or not bagUpdates
        bagUpdates, inventoryChanged = false, false
        -- An earlier event of this frame may have cached the previous bag layout.
        if ns.Merchant.InvalidateBagLayout then ns.Merchant.InvalidateBagLayout() end
        if refresh then invalidateCatalogue() end
        finishPending()
        ns.Merchant.Tick(now())
        if refresh then ns.Refresh() end
    elseif event == "MERCHANT_UPDATE" or event == "PLAYER_MONEY" then
        ns.Merchant.Tick(now())
        if event == "MERCHANT_UPDATE" and ns.Merchant.IsOpen() then openAtSupplier(learnVendors()) end
        ns.Refresh()
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- Display only: a stack size or a name the basket waited for.
        if ns.Basket and ns.Basket.Refresh then ns.Basket.Refresh() end
    elseif event == "PLAYER_STARTED_MOVING" then
        -- Moving the character stops a running basket; it never resumes one.
        if ns.Basket and ns.Basket.OnPlayerMoving then ns.Basket.OnPlayerMoving() end
    elseif event == "PLAYER_REGEN_DISABLED" then
        if ns.job and ns.job.pending then trace("Note", "COMBAT") end
        combatEvent = true
        if ns.Basket and ns.Basket.RequestStop then ns.Basket.RequestStop(L.PURCHASES_STOPPED_COMBAT) end
        ns.CancelBankConfirmation()
        openOnMerchantVisit = false
        ns.pendingStart = nil
        ns.PausePurchaseContinuation()
        if ns.job then ns.job.running = false end
        ns.Merchant.Stop()
        ns.status = L.PROJECT_PAUSED_COMBAT
        ns.Refresh()
    elseif event == "PLAYER_REGEN_ENABLED" then
        -- Display only: a combat pause message is replaced by the resume
        -- instruction at rest. Nothing is bought or crafted without a click.
        combatEvent = false
        ns.Refresh()
    elseif event == "UPDATE_TRADESKILL_CAST_STOPPED" then
        local pending = ns.job and ns.job.pending
        trace("TradeSkillStop", (...), pending ~= nil)
        if not ... and pending then
            -- This event carries no batch identity. Before any signal for
            -- the new batch it could belong to the previous one. Wait for
            -- its cast events (or the existing missing-confirmation path).
            if previousBatch and not pending.sawStart and pending.successes == 0
                and (pending.failures or 0) == 0 then return end
            pending.stopped, pending.settleAt, pending.stopAt = true, now() + 0.2, now()
            pending.seriesStopAt = pending.stopAt
            ns.job.running = false
            ns.Refresh()
        end
    elseif event:find("UNIT_SPELLCAST_", 1, true) == 1 then
        castEvent(event, ...)
    end
end

frame:SetScript("OnEvent", function(_, event, ...) ns.OnEvent(event, ...) end)
local nextCatalogueChargeCheck = 0
frame:SetScript("OnUpdate", function()
    local time = now()
    if rescanAt and time >= rescanAt then rescanAt = nil; ns.Scan() end
    if ns.Bootstrap then ns.Bootstrap.Tick(time) end
    if ns.BootstrapUI then ns.BootstrapUI.Update(time) end
    if time - lastSelectionCheck < 0.2 then return end
    lastSelectionCheck = time
    if ns.catalogueActive and time >= nextCatalogueChargeCheck then
        nextCatalogueChargeCheck = time + 1
        if ns.Catalogue and ns.Catalogue.RecipeLimitsChanged and ns.Catalogue.RecipeLimitsChanged() then ns.Refresh() end
    end
    ns.Merchant.Tick(time)
    if ns.NativeCraft and ns.NativeCraft.CheckCover then ns.NativeCraft.CheckCover() end
    if not ns.catalogueActive and not ns.pendingStart and not ns.job
        and ns.API.IsOwnProfession() and ns.API.GetProfessionKey() == ns.professionKey then
        selectRecipe(ns.API.SelectedRecipeID())
    end
    -- Station proximity can change without a bag or recipe-list event: compare
    -- the live readiness with the one last displayed, and refresh on a change.
    -- The poll never buys, crafts or approves anything.
    local readiness = readinessState()
    if not readiness then readinessSnapshot = nil
    elseif not sameReadiness(readiness, readinessSnapshot) then ns.Refresh() end
    finishProfessionSwitch()
    local held = ns.job and ns.job.pending
    if held then
        -- The basket waits a few seconds after any cast of the player while the
        -- batch was not reported stopped (Basket.CAST_GAP): a busy bar counts
        -- as a cast, also while the basket is hidden or another guard holds it.
        if ns.Basket and ns.Basket.SampleCraftBar then ns.Basket.SampleCraftBar(held, time) end
    end
    finishPending()
    held = ns.job and ns.job.pending
    if held then
        -- A phase can change while the page shows an earlier text (a redraw
        -- made by another event in between): redraw once per difference.
        local expected = ns.PendingCraftStatus and ns.PendingCraftStatus()
        local shown = ns.UI and ns.UI.StatusText and ns.UI.StatusText()
        if not expected or not shown or shown == expected then
            held.syncExpected, held.syncShown = nil, nil
        elseif held.syncExpected ~= expected or held.syncShown ~= shown then
            held.syncExpected, held.syncShown = expected, shown
            ns.Refresh()
        end
        -- The advice given during a basket purchase, or while the batch still
        -- settled, is repeated once in its plain form when the purchase or the
        -- settling has ended.
        local phase = held.adviceAfterBasket and not basketBusy() and pendingPhase()
        if phase == "missing" or phase == "excess" then
            held.adviceAfterBasket = nil
            if phase == "excess" then held.notifiedExcess = true end
            local advice = ns.PendingCraftStatus()
            if advice and not statusShows(advice) then ns.Print(advice) end
        end
    end
    local job = ns.job
    if job and job.awaitingPurchase and not ns.Merchant.IsBusy() then
        job.awaitingPurchase = nil
        ns.Refresh()
        -- End the monetary approval in every case. Only a completed phase keeps
        -- the accepted bag-only choice for the next explicit craft click.
        -- Completed means the bags alone cover the plan: a phase stopped because
        -- the bank now holds the supplies did not deliver them to the bags.
        local readyWithoutPurchase = ns.plan and ns.plan.craftable and not next(ns.plan.purchases)
            and not next(ns.plan.bankWithdrawals or {})
        if job.purchaseOnly or not readyWithoutPurchase then clearBankApproval() else clearSpendingApproval() end
        if job.purchaseOnly then
            local complete = readyWithoutPurchase
            local bankComplete = job.bankPurchaseOnly and ns.plan and ns.plan.craftable
                and not next(ns.plan.purchases or {})
            local withdrawal = bankComplete and ns.Bank and ns.Bank.Message(ns.plan)
            local approvalChanged = ns.Merchant.GetStatus() == L.BANK_OVERRIDE_CHANGED
            -- Supplies from another source can complete the bags of an order that
            -- timed out, or of a phase that sent no order: never announce that
            -- a purchase was received then.
            local unconfirmed = ns.Merchant.HasUnconfirmedOrder and ns.Merchant.HasUnconfirmedOrder()
                or (ns.Merchant.PhaseOrdered and not ns.Merchant.PhaseOrdered())
            local partialComplete = job.partialPurchaseOnly and ns.plan and ns.plan.craftable
                and next(ns.plan.purchases or {}) and not unconfirmed
                and ns.Merchant.GetStatus() == L.REAGENTS_PURCHASED
            retirePurchaseOnly(job)
            if partialComplete then
                ns.status = rememberStatus(function() return L.REAGENTS_PURCHASED .. "\n" .. L.PURCHASE_OTHER_VENDOR end)
            elseif bankComplete and not unconfirmed then
                ns.status = withdrawal and withdrawalStatus(L.REAGENTS_PURCHASED .. "\n" .. withdrawal, ns.plan.bankWithdrawals, true)
                    or L.PURCHASE_READY_CLICK
            elseif complete then
                ns.status = unconfirmed and L.BUY_ONLY_READY or L.BUY_ONLY_COMPLETE
            else
                ns.status = approvalChanged and L.BANK_OVERRIDE_CHANGED or L.PURCHASE_CRAFT_INCOMPLETE
            end
            if complete or partialComplete or (bankComplete and not unconfirmed) then
                local message = ns.status
                -- The merchant already printed the receipt. Keep the whole
                -- status on the page and send only the remaining instructions to chat.
                local receipt = L.REAGENTS_PURCHASED
                if ns.Merchant.GetStatus() == receipt and message:sub(1, #receipt) == receipt then
                    message = message:sub(#receipt + 1):gsub("^%s+", "")
                end
                if message ~= "" then ns.Print(message) end
            end
            ns.Refresh()
        elseif readyWithoutPurchase then
            pause(L.PURCHASE_READY_CLICK)
        elseif ns.Merchant.GetStatus() == L.BANK_OVERRIDE_CHANGED then
            pause(L.BANK_OVERRIDE_CHANGED, true)
        else
            pause(L.PURCHASE_CRAFT_INCOMPLETE)
        end
    end
end)

for _, event in ipairs({
    "ADDON_LOADED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE",
    "TRADE_SKILL_DATA_SOURCE_CHANGED", "TRADE_SKILL_DETAILS_UPDATE", "TRADE_SKILL_FAVORITES_CHANGED",
    "NEW_RECIPE_LEARNED", "BAG_UPDATE_DELAYED",
    "MERCHANT_SHOW", "MERCHANT_CLOSED", "MERCHANT_UPDATE", "PLAYER_MONEY", "PLAYER_ENTERING_WORLD", "SKILL_LINES_CHANGED",
    "PLAYER_STARTED_MOVING", "GET_ITEM_INFO_RECEIVED",
    "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "BAG_UPDATE",
    "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET",
    "UNIT_SPELLCAST_INTERRUPTED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "UPDATE_TRADESKILL_CAST_STOPPED",
}) do
    pcall(frame.RegisterEvent, frame, event)
end

SLASH_CRAFTAUTOBUY1 = "/cab"
SLASH_CRAFTAUTOBUY2 = "/craftautobuy"
SlashCmdList.CRAFTAUTOBUY = function(message)
    local command, arg = (message or ""):match("^(%S*)%s*(.-)$")
    command = command:lower()
    if command == "stop" then
        if ns.Basket and ns.Basket.IsRunning and ns.Basket.IsRunning() then ns.Basket.RequestStop(nil)
        elseif ns.BankTransfer and ns.BankTransfer.IsBusy() then ns.BankTransfer.Cancel("BANK_TRANSFER_CANCELLED")
        elseif ns.Basket and ns.Basket.ConsumeChatStop and ns.Basket.ConsumeChatStop() then return
        else ns.Cancel() end
    elseif command == "reconcile" then ns.Merchant.RequestReconciliation()
    elseif command == "scan" then ns.Scan()
    elseif command == "config" or command == "options" then
        if ns.Settings then ns.Settings.Open() end
    elseif command == "debug" then
        local addonVersion = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(addonName, "Version")
        ns.Print(L.DEBUG_ADDON_VERSION:format(addonVersion or "?"))
        local version, build, _, interface = GetBuildInfo()
        ns.Print(L.DEBUG_CLIENT:format(tostring(version), tostring(build), tostring(interface)))
        -- The status computed from live state, then the page's text if it differs.
        local computed = ns.PendingCraftStatus and ns.PendingCraftStatus()
        local shown = ns.UI and ns.UI.StatusText and ns.UI.StatusText()
        ns.Print(L.DEBUG_RECIPE:format(tostring(ns.selectedID), tostring(ns.professionKey),
            tostring(computed or shown or ns.status)))
        if computed and shown and shown ~= computed then ns.Print(L.DEBUG_STATUS_SHOWN:format(shown)) end
        -- The status says that a confirmation is missing, not which one.
        -- Keep the two independent observations visible in /cab debug.
        -- "received" is a cumulative increase, not current stock.
        local pending = ns.job and ns.job.pending
        if pending then
            ns.Print(("recipeID=%d itemID=%d successes=%d/%d received=%d/%d credited=%d stopped=%s timeout=%s open=%d failed=%d reopened=%s"):format(
                pending.recipeID, pending.itemID, pending.successes, pending.requested,
                pending.received, pending.expected, pending.credited,
                tostring(pending.stopped == true), tostring(pending.notifiedTimeout == true),
                tonumber(pending.openCount) or 0, tonumber(pending.failures) or 0, tostring(pending.reopened == true)))
        end
        -- The last craft batches, event by event, while the add-on stays loaded.
        if ns.CraftTrace and ns.CraftTrace.DebugLines then
            local ok, lines = pcall(ns.CraftTrace.DebugLines)
            if ok and type(lines) == "table" then
                for _, line in ipairs(lines) do ns.Print(line) end
            end
        end
        local key = ns.API.GetProfessionKey() or ns.professionKey
        local parent = ns.API.GetProfessionParentKey and ns.API.GetProfessionParentKey(key) or key
        local function count(entries)
            local total = 0
            for _ in pairs(entries or {}) do total = total + 1 end
            return total
        end
        local cached = ns.Catalogue and ns.Catalogue.GetRecipes(key)
        -- With no native profession open, report the whole saved catalogue.
        -- Counting GetRecipes(nil) hides successful background discovery.
        if not key and ns.Catalogue and ns.API.GetProfessions then
            cached = {}
            for _, profession in ipairs(ns.API.GetProfessions()) do
                for id, recipe in pairs(ns.Catalogue.GetRecipes(profession.key)) do cached[id] = recipe end
            end
        end
        local visible = ns.Catalogue and ns.Catalogue.Rows and #ns.Catalogue.Rows() or 0
        ns.Print(L.DEBUG_CATALOGUE:format(tostring(key), tostring(parent), count(ns.recipes), count(cached), visible))
        if ns.Bootstrap then
            local status = ns.Bootstrap.StatusText()
            if status then ns.Print(status) end
            local discovery = ns.Bootstrap.GetState()
            if status and discovery.lastReason then
                local progress = string.format("%s (%d/%d)", tostring(discovery.professionKey),
                    discovery.progress or 0, discovery.recipeTotal or 0)
                ns.Print(L.DEBUG_RECIPE:format(tostring(discovery.recipeID), progress, discovery.lastReason))
            end
        end
        -- A partial read succeeds without an error: keep its reason visible.
        if ns.scanError then ns.Print(ns.scanError) elseif partialScan then ns.Print(L.LOADING_REAGENTS) end
        -- What the client lists as unlearned for the open profession, in any mode.
        if ns.NativeRecipeFilter then
            for _, line in ipairs(ns.NativeRecipeFilter.DebugLines()) do ns.Print(line) end
        end
        if ns.Merchant.PurchaseDiagnostic then
            local outside, reserved, item = ns.Merchant.PurchaseDiagnostic()
            if outside then ns.Print(L.DEBUG_PURCHASES:format(outside, reserved, item)) end
        end
        if ns.Merchant.NativeDiagnostic then
            local serial, id, result = ns.Merchant.NativeDiagnostic()
            if serial then ns.Print(L.DEBUG_NATIVE:format(serial, tostring(id), result)) end
        end
    elseif command == "vendor" and tonumber(arg) then
        local id = tonumber(arg)
        if validVendorItemID(id) then
            ns.vendorItems[id] = not ns.vendorItems[id] or nil
            CraftAutoBuyDB.vendorItems[id] = ns.vendorItems[id] or false
            ns.Print((ns.vendorItems[id] and L.VENDOR_ITEM_ENABLED or L.VENDOR_ITEM_DISABLED):format(ns.ItemName(id)))
            invalidateCatalogue()
            ns.Refresh()
        end
    else
        if ns.Settings then ns.Settings.Open() end
    end
end
