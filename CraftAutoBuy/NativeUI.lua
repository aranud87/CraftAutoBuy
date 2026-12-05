local _, ns = ...
local L = ns.L
local NativeUI = {}
ns.NativeUI = NativeUI

-- Decorate Blizzard's populated controls and keep long reagent lists within
-- the form. Recipe records, reagent allocations and protected buttons are untouched.
local rowStates, slotStates = setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "k"})
local installedForms, installedScrollBoxes = setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "k"})
local layoutArguments, pendingLayouts = setmetatable({}, {__mode = "k"}), setmetatable({}, {__mode = "k"})
local correctingLayouts = setmetatable({}, {__mode = "k"})
local reagentViewports = setmetatable({}, {__mode = "k"})
local deferredLayouts = setmetatable({}, {__mode = "k"})
local layoutHooked
local context
local GREEN, BLUE, GOLD, RESET = "|cff80ff80", "|cff59b3ff", "|cffffd100", "|r"
local LIMIT = 1000
local NATIVE_SLOT_HEIGHT, SOURCE_FONT_HEIGHT = 50, 12
local NAME_LEFT, TOP_PADDING, SOURCE_GAP, BOTTOM_PADDING = 46, 6, 2, 7
local SIZE_TOLERANCE = .01

local function active()
    if ns.Sidebar and ns.Sidebar.IsGamepadMode and ns.Sidebar.IsGamepadMode() then return false end
    return ns.API and ns.API.IsOwnProfession() and ns.professionKey
        and ns.API.GetProfessionKey() == ns.professionKey
end

local function snapshot()
    if not active() then return nil end
    if not context or context.recipes ~= ns.recipes or context.key ~= ns.professionKey then
        local inventory, bank
        if ns.Bank then inventory, bank = ns.Bank.Snapshot(ns.recipes)
        else inventory = ns.API.Inventory(ns.recipes) end
        -- One validated producer index per snapshot, as the catalogue rebuild
        -- does (Catalogue.lua:774): each row's maximum would otherwise copy
        -- the whole profession again. A new scan or refresh makes a new one.
        context = {recipes = ns.recipes, key = ns.professionKey,
            prepared = ns.Planner.Prepare and ns.Planner.Prepare(ns.recipes) or nil,
            limits = ns.API.RecipeLimits and ns.API.RecipeLimits(ns.professionKey),
            inventory = inventory, bank = bank, counts = {}, withdrawals = {}, needsBank = {}, projections = {}}
    end
    return context
end

local function recipeBank(current, id)
    local job = ns.job
    if job and job.ignoreBank and job.recipeID == id and job.professionKey == current.key then return {} end
    return current.bank
end

local function recipeStock(current, id)
    local job = ns.job
    if job and job.catalogueIncludeBank == false and job.recipeID == id and job.professionKey == current.key then
        -- Returning to the native page must not advertise bank ingredients for
        -- the bag-only project the player already started from CAB. Other
        -- recipes retain the native page's usual bank-aware projection.
        if not current.jobInventory then
            if ns.PlanningStock then current.jobInventory, current.jobBank = ns.PlanningStock(current.recipes)
            else current.jobInventory, current.jobBank = ns.API.Inventory(current.recipes), {} end
        end
        return current.jobInventory, current.jobBank
    end
    return current.inventory, recipeBank(current, id)
end

function NativeUI.FormatQuantity(owned, potential, required, colored)
    return tostring(owned) .. " / " .. tostring(required)
end

function NativeUI.FormatSources(bankCount, vendorSource, colored, toBuy, separatePurchaseLine)
    local parts = {}
    if type(bankCount) == "number" and bankCount > 0 then
        local unverified = ns.Stock and ns.Stock.IsBankUnverified and ns.Stock.IsBankUnverified()
        local bankText = (unverified and L.BANK_REAGENT_UNVERIFIED or L.BANK_REAGENT):format(bankCount)
        parts[#parts + 1] = colored and (BLUE .. bankText .. RESET) or bankText
    end
    local vendorText
    if vendorSource == true then
        vendorText = L.MERCHANT_REAGENT_AVAILABLE
    elseif vendorSource == "here" then
        vendorText = L.MERCHANT_REAGENT_HERE
    elseif vendorSource == false then
        vendorText = L.MERCHANT_REAGENT_NOT_HERE
    elseif type(vendorSource) == "number" and vendorSource >= 0 and vendorSource < math.huge then
        vendorText = L.MERCHANT_REAGENT_STOCK:format(vendorSource)
    end
    if vendorText then
        if type(toBuy) == "number" and toBuy >= 0 and toBuy < math.huge then
            vendorText = vendorText .. (separatePurchaseLine and "\n" or " — ") .. L.REAGENT_TO_BUY:format(toBuy)
        end
        parts[#parts + 1] = colored and (GOLD .. vendorText .. RESET) or vendorText
    elseif type(toBuy) == "number" and toBuy > 0 and toBuy < math.huge then
        local buyText = L.REAGENT_TO_BUY:format(toBuy)
        parts[#parts + 1] = colored and (GOLD .. buyText .. RESET) or buyText
    end
    return table.concat(parts, "\n")
end

function NativeUI.VendorHint(itemID)
    if not ns.Merchant or not ns.Merchant.GetLastVendorName then return nil end
    local name = ns.Merchant.GetLastVendorName(itemID)
    if type(name) ~= "string" or (issecretvalue and issecretvalue(name)) or not name:find("%S") then return nil end
    return L.MERCHANT_LAST_SEEN:format(name)
end

-- Per-component potential is evaluated independently. The recipe total below
-- always uses the full planner, which reserves shared materials exactly once.
-- Vendor potential is real stock plus the selected plan's total purchases,
-- including intermediate recipes. The denominator remains a per-craft need.
-- prepared (optional): Planner.Prepare(recipes), taken from the same map.
function NativeUI.Project(recipeID, recipes, inventory, vendors, crafts, purchaseQuantities, bank, limits, prepared)
    local recipe = recipes[recipeID]
    if not recipe or recipe.supported == false then return nil end
    local planned = prepared or recipes
    local maximum, maximumPlan = ns.Planner.MaxCrafts(planned, inventory, vendors, recipeID, LIMIT, bank, limits)
    crafts = crafts == nil and math.max(maximum, 1) or crafts
    local plan = crafts == math.max(maximum, 1) and maximumPlan
        or ns.Planner.Plan(planned, inventory, vendors, recipeID, crafts, bank, limits)
    if not purchaseQuantities and ns.Merchant and ns.Merchant.Quote then
        purchaseQuantities = ns.Merchant.Quote(plan.purchases).purchaseQuantities
    end
    local result = {count = maximum, reagents = {}, bankMessage = ns.Bank and ns.Bank.Message(plan)}
    local withProbe = {}
    for id, value in pairs(recipes) do withProbe[id] = value end
    local probeID = 2147483647
    while withProbe[probeID] do probeID = probeID - 1 end
    local probeLimits = limits and setmetatable({[probeID] = math.huge}, {__index = limits})
    local probeOutput = 2147483647
    local usedItems = {}
    for _, value in pairs(recipes) do
        if value.outputItemID then usedItems[value.outputItemID] = true end
        for _, reagent in ipairs(value.reagents or {}) do usedItems[reagent.itemID] = true end
    end
    while usedItems[probeOutput] do probeOutput = probeOutput - 1 end
    for _, reagent in ipairs(recipe.reagents or {}) do
        local owned = inventory[reagent.itemID] or 0
        local inBank = bank and bank[reagent.itemID] or 0
        local potential
        if vendors[reagent.itemID] then
            potential = owned + inBank + ((purchaseQuantities and purchaseQuantities[reagent.itemID])
                or plan.purchases[reagent.itemID] or 0)
        else
            withProbe[probeID] = {id = probeID, outputItemID = probeOutput, outputCount = 1,
                supported = true, reagents = {{itemID = reagent.itemID, quantity = 1}}}
            potential = math.max(owned + inBank, (ns.Planner.MaxCrafts(withProbe, inventory, vendors, probeID, LIMIT, bank, probeLimits)))
        end
        local vendorSource
        if vendors[reagent.itemID] then
            if ns.Merchant and ns.Merchant.GetReagentSourceStock then
                vendorSource = ns.Merchant.GetReagentSourceStock(reagent.itemID)
            else vendorSource = true end
        end
        result.reagents[reagent.itemID] = {itemID = reagent.itemID, owned = owned, bank = inBank, potential = potential,
            required = reagent.quantity, vendorSource = vendorSource,
            purchaseNeeded = plan.purchases[reagent.itemID] or 0}
    end
    return result
end

local function recipeCount(id)
    local current = snapshot()
    local recipe = current and current.recipes[id]
    if not recipe or recipe.supported == false or recipe.hasOptionalSlots then return nil end
    if current.counts[id] == nil then
        local inventory, bank = recipeStock(current, id)
        local planned = current.prepared or current.recipes
        local count, plan = ns.Planner.MaxCrafts(planned, inventory, ns.vendorItems, id, LIMIT, bank, current.limits)
        current.counts[id] = count
        if plan and next(plan.bankWithdrawals or {}) then
            current.withdrawals[id] = plan.bankWithdrawals
            -- The preferred plan can withdraw vials or an intermediate even
            -- though bags + PNJ can make the same displayed quantity. Blue
            -- describes a necessary withdrawal, not that preference.
            local bagsPlan = ns.Planner.Plan(planned, inventory, ns.vendorItems, id, count, nil, current.limits)
            current.needsBank[id] = not bagsPlan.craftable
        end
    end
    return current.counts[id], current.withdrawals[id], current.needsBank[id] == true
end

local function projectionBatch(id, key)
    if ns.job then
        if ns.job.recipeID == id and ns.job.professionKey == key then return ns.job.remaining, ns.quote end
        return
    end
    local crafts = ns.NativeCraft and ns.NativeCraft.GetQuantity(id)
    if crafts then return crafts, ns.NativeCraft.GetQuote(id) end
    -- When CAB restores Blizzard's controls, the catalogue can still hold the
    -- last batch. Read the quantity on the recipe being displayed.
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local input = page and page.CreateMultipleInputBox
    if input then
        local value = input:IsShown() and input:GetValue()
        if type(value) == "number" and not (issecretvalue and issecretvalue(value)) and value >= 1 and value < math.huge then
            return math.min(LIMIT, math.floor(value))
        end
        return 1
    end
    if ns.selectedID == id then return ns.quantity, ns.quote end
end

local function projection(id)
    local current = snapshot()
    if not current or not current.recipes[id] or current.recipes[id].hasOptionalSlots then return nil end
    local crafts, quote = projectionBatch(id, current.key)
    local cached = current.projections[id]
    if not cached or cached.crafts ~= crafts then
        local inventory, bank = recipeStock(current, id)
        cached = {crafts = crafts, data = NativeUI.Project(id, current.recipes, inventory, ns.vendorItems, crafts,
            quote and quote.purchaseQuantities, bank, current.limits, current.prepared)}
        current.projections[id] = cached
    end
    return cached.data
end

local function rowRecipeID(row)
    if not row.GetElementData then return nil end
    local node = row:GetElementData()
    local data = node and (node.GetData and node:GetData() or node.data or node)
    local info = data and data.recipeInfo
    if info and Professions and Professions.GetHighestLearnedRecipe then
        info = Professions.GetHighestLearnedRecipe(info) or info
    end
    return info and info.recipeID
end

local function restoreRow(row, state)
    if state.appliedLabel and row.Label:GetText() == state.appliedLabel then row.Label:SetText(state.label) end
    if state.appliedCount and row.Count:GetText() == state.appliedCount then
        row.Count:SetText(state.count)
        row.Count:SetShown(state.countShown)
    end
    if state.width and row.Label.GetWidth and row.Label:GetWidth() == state.appliedWidth then
        row.Label:SetWidth(state.width)
    end
    state.appliedLabel, state.appliedCount, state.appliedWidth, state.potential, state.withdrawals, state.needsBank = nil, nil, nil, nil, nil, nil
end

local function publicWidth(value)
    if type(value) == "number" and not (issecretvalue and issecretvalue(value)) then return value end
end

local function shownWidth(region, measure)
    local shown = region:IsShown()
    if issecretvalue and issecretvalue(shown) then return end
    if not shown then return 0 end
    return publicWidth(measure(region))
end

-- A newly acquired recipe can run Blizzard's Init before its row has a usable
-- width. Only its FontString needs laying out again once the anchors resolve.
local function repairLabelWidth(row, collapsedWidth)
    local state, label, count = rowStates[row], row.Label, row.Count
    if not state or not row.SkillUps or not row.LockedIcon or not label.GetUnboundedStringWidth then return end
    local shown, text = row:IsShown(), label:GetText()
    if issecretvalue and (issecretvalue(shown) or issecretvalue(text)) then return end
    if not shown or type(text) ~= "string" or not text:find("%S") or text:match("^|c%x%x%x%x%x%x%x%x%s*|r$") then return end
    local current, rowWidth = publicWidth(label:GetWidth()), publicWidth(row:GetWidth())
    if not current or current > collapsedWidth or not rowWidth then return end
    if rowWidth <= collapsedWidth then return true end -- try after the next layout

    local ink = publicWidth(label:GetUnboundedStringWidth())
    local skill = publicWidth(row.SkillUps:GetWidth())
    local locked = shownWidth(row.LockedIcon, row.LockedIcon.GetWidth)
    local countWidth = shownWidth(count, count.GetStringWidth)
    if not ink or ink <= collapsedWidth or not skill or not locked or not countWidth then return end
    local available = rowWidth - skill - locked - 10
    local nativeCount = countWidth
    if state.appliedCount then
        -- Restore the width for Blizzard's own count when CAB's count goes away.
        if issecretvalue and (issecretvalue(state.countShown) or issecretvalue(state.count)) then return end
        nativeCount = 0
        if state.countShown and state.count then
            nativeCount = publicWidth(count:GetUnboundedStringWidthForText(state.count))
            if not nativeCount then return end
        end
    end
    local nativeWidth = math.min(ink, available - nativeCount)
    local fitted = state.appliedCount and math.min(nativeWidth, available - countWidth - 4) or nativeWidth
    if fitted <= collapsedWidth then return end
    label:SetWidth(fitted)
    state.width = nativeWidth
    if state.appliedCount then state.appliedWidth = publicWidth(label:GetWidth()) end
end

local function applyRow(row, nativeCountUpdated, initialized)
    if not row or not row.Label or not row.Count then return end
    local state = rowStates[row]
    if not state then return end
    local label, count = row.Label:GetText(), row.Count:GetText()
    if label ~= state.appliedLabel then state.label = label end
    if nativeCountUpdated or count ~= state.appliedCount then
        state.count, state.countShown = count, row.Count:IsShown()
    end
    if row.Label.GetWidth and row.Label:GetWidth() ~= state.appliedWidth then state.width = row.Label:GetWidth() end
    if ns.NativeSearchViewport then ns.NativeSearchViewport.CheckLabelAfterLayout(row, initialized) end
    local id = rowRecipeID(row)
    local potential, withdrawals, needsBank
    if id then potential, withdrawals, needsBank = recipeCount(id) end
    if not potential or potential <= 0 then restoreRow(row, state); return end
    local direct = 0
    if C_TradeSkillUI and C_TradeSkillUI.GetCraftableCount then
        local ok, value = pcall(C_TradeSkillUI.GetCraftableCount, id)
        if ok and type(value) == "number" and not (issecretvalue and issecretvalue(value)) then direct = value end
    end
    state.direct, state.potential = direct, potential
    state.withdrawals, state.needsBank = withdrawals, needsBank
    local color = needsBank and BLUE or GREEN
    state.appliedCount = color .. " [" .. potential .. (potential >= LIMIT and "+" or "") .. "] " .. RESET
    row.Count:SetText(state.appliedCount)
    row.Count:Show()
    if state.label then
        state.appliedLabel = color .. state.label .. RESET
        row.Label:SetText(state.appliedLabel)
    elseif state.appliedLabel and row.Label:GetText() == state.appliedLabel then
        row.Label:SetText(state.label)
        state.appliedLabel = nil
    end
    -- Reserve room for the added count; the native Name and icon stay anchored.
    if row.GetWidth and row.Count.GetStringWidth and row.Label.SetWidth then
        local iconWidth = row.SkillUps and row.SkillUps.GetWidth and row.SkillUps:GetWidth() or 26
        local lockedWidth = row.LockedIcon and row.LockedIcon.IsShown and row.LockedIcon:IsShown() and 17 or 0
        state.appliedWidth = math.min(state.width or row:GetWidth(), math.max(20, row:GetWidth() - iconWidth - lockedWidth - row.Count:GetStringWidth() - 14))
        row.Label:SetWidth(state.appliedWidth)
    end
end

local function rowTooltip(tip, state)
    tip:AddLine("CraftAutoBuy", 1, .82, 0)
    tip:AddLine(L.CRAFTABLE_NOW:format(state.direct or 0), 1, 1, 1)
    local amount = L.CRAFTABLE_WITH_VENDORS:format(state.potential, state.potential >= LIMIT and "+" or "")
    if state.needsBank then
        tip:AddLine(amount, .35, .7, 1)
    else
        tip:AddLine(amount, .5, 1, .5)
    end
    if state.withdrawals then
        local message = ns.Bank and ns.Bank.Message({bankWithdrawals = state.withdrawals}) or L.BANK_NOTICE
        tip:AddLine(message, .35, .7, 1, true)
    end
end

local function reagentTooltip(tip, state)
    local projection = state.projection
    tip:AddLine(L.REAGENT_TOOLTIP_TITLE, 1, .82, 0)
    tip:AddLine(L.REAGENT_TOOLTIP_EXPLANATION, 1, 1, 1, true)
    tip:AddLine(L.NATIVE_QUANTITY_HELP, 1, 1, 1, true)
    local sources = NativeUI.FormatSources(projection.bank, projection.vendorSource, true, projection.purchaseNeeded, true)
    if sources ~= "" then
        tip:AddLine(sources, 1, .82, 0, true)
        tip:AddLine(L.REAGENT_SOURCE_HELP, 1, 1, 1, true)
    end
    local vendorHint = NativeUI.VendorHint(projection.itemID)
    if vendorHint then tip:AddLine(vendorHint, 1, 1, 1, true) end
end

local tipOwner, tipState, tipDraw, tipFirst, tipLast, tipHeader
local function appendTooltip(state, draw)
    if not GameTooltip or not GameTooltip.AddLine then return end
    if GameTooltip.GetLeftLine and GameTooltip.GetOwner and GameTooltip.NumLines then
        tipOwner, tipState, tipDraw, tipFirst = GameTooltip:GetOwner(), state, draw, GameTooltip:NumLines() + 1
    else
        tipOwner, tipFirst = nil, nil
    end
    draw(GameTooltip, state)
    GameTooltip:Show()
    if tipFirst then
        tipLast = GameTooltip:NumLines()
        tipHeader = draw == rowTooltip and "CraftAutoBuy" or L.REAGENT_TOOLTIP_TITLE
    end
end

local function refreshTooltip()
    if not tipOwner or not GameTooltip or not GameTooltip:IsShown() or GameTooltip:GetOwner() ~= tipOwner then return end
    if (tipDraw == rowTooltip and not tipState.potential) or (tipDraw == reagentTooltip and not tipState.projection) then return end
    local line = GameTooltip:GetLeftLine(tipFirst)
    local header = line and line:GetText()
    if (issecretvalue and issecretvalue(header)) or not header or header ~= tipHeader then return end
    -- Leave the native spell/item details and additions from other addons
    -- intact. Rewrite only the lines appended by the most recent CAB hover.
    local index = tipFirst
    tipDraw({AddLine = function(_, text)
        if index <= tipLast and index <= GameTooltip:NumLines() then GameTooltip:GetLeftLine(index):SetText(text) end
        index = index + 1
    end}, tipState)
    tipHeader = line:GetText()
    GameTooltip:Show()
end

local function attachRow(row, initialized)
    if not row or not row.Label or not row.Count or not row.GetElementData then return end
    if not rowStates[row] then
        rowStates[row] = {}
        if type(row.SetCraftableCount) == "function" then
            hooksecurefunc(row, "SetCraftableCount", function(self) applyRow(self, true) end)
        end
        if type(row.Init) == "function" then hooksecurefunc(row, "Init", function(self) applyRow(self, false, true) end) end
        if row.HookScript then
            row:HookScript("OnEnter", function(self)
                local state = rowStates[self]
                if active() and state and state.potential and GameTooltip then
                    if GameTooltip.IsShown and not GameTooltip:IsShown() then GameTooltip:SetOwner(self, "ANCHOR_RIGHT") end
                    appendTooltip(state, rowTooltip)
                end
            end)
        end
    end
    applyRow(row, false, initialized == true)
end

local function combatLayout()
    return type(InCombatLockdown)=="function" and InCombatLockdown()
end

local function restoreViewportSlot(slot,saved,content)
    if slot:GetParent()~=content then return end
    slot:SetParent(saved.parent)
    if saved.points then
        slot:ClearAllPoints()
        for _,point in ipairs(saved.points)do slot:SetPoint(unpack(point))end
    end
end

local function restoreViewport(container)
    local view=reagentViewports[container]
    if not view or not view.active then return false end
    if combatLayout() then view.deferred=true;return false end
    for slot,saved in pairs(view.parents) do
        restoreViewportSlot(slot,saved,view.content)
    end
    view.parents={};view.active=false;view.deferred=false
    view.scroll:Hide()
    return true
end

local function viewportBudget(form,container)
    -- Camelot's form is fixed-height and has no native scroll view. Leave room
    -- below the reagents for price lines and the tracking/footer controls.
    local height=230
    if form and form.GetBottom and container.GetTop then
        local top,bottom=container:GetTop(),form:GetBottom()
        if type(top)=="number" and type(bottom)=="number" then height=math.min(height,top-bottom-104) end
    end
    return math.max(40,height)
end

local function useViewport(slots,container,form,width,height,limit)
    if type(CreateFrame)~="function" or combatLayout() then return nil end
    for _,slot in ipairs(slots)do if not slot.GetParent or not slot.SetParent then return nil end end
    local view=reagentViewports[container]
    if not view then
        local scroll=CreateFrame("ScrollFrame",nil,container,"UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT",container,"TOPLEFT",1,-20)
        local content=CreateFrame("Frame",nil,scroll)
        scroll:SetScrollChild(content)
        view={scroll=scroll,content=content,parents={}}
        reagentViewports[container]=view
    end
    view.form=form;view.active=true;view.deferred=false
    -- Camelot narrows slots to 160 pixels. Preserve their full text width;
    -- the scrolling layout uses one column and leaves room for the scrollbar.
    view.scroll:SetSize(width,limit)
    view.content:SetSize(width,height)
    local current={}
    for _,slot in ipairs(slots)do
        current[slot]=true
        if not view.parents[slot]then
            local points
            if slot.GetNumPoints and slot.GetPoint then
                points={}
                for index=1,slot:GetNumPoints()do points[#points+1]={slot:GetPoint(index)}end
            end
            view.parents[slot]={parent=slot:GetParent(),points=points}
        end
        if slot:GetParent()~=view.content then slot:SetParent(view.content)end
    end
    for slot,saved in pairs(view.parents)do
        if not current[slot]then
            restoreViewportSlot(slot,saved,view.content)
            view.parents[slot]=nil
        end
    end
    view.scroll:SetVerticalScroll(math.min(view.scroll:GetVerticalScroll() or 0,math.max(0,height-limit)))
    view.scroll:Show()
    return view.content
end

local function correctGridHeight(slots, container, spacingX, spacingY, stride, direction)
    if not container or correctingLayouts[container] then return end
    if not slots or not slots[1] then
        if restoreViewport(container) and container.Layout then container:Layout()end
        return
    end
    if not AnchorUtil
        or not AnchorUtil.CreateGridLayout or not AnchorUtil.GridLayout then return end
    if combatLayout() then
        local view=reagentViewports[container]
        if view and view.active then view.deferred=true end
        for _,slot in ipairs(slots)do
            local state=slotStates[slot]
            if state and state.form then deferredLayouts[state.form]=true;break end
        end
        return
    end
    local firstHeight, maximum, decorated, form = slots[1]:GetHeight(), 0, false, nil
    for _, slot in ipairs(slots) do
        maximum = math.max(maximum, slot:GetHeight())
        local state = slotStates[slot]
        decorated = decorated or (state and state.appliedHeight ~= nil)
        form=form or state and state.form
    end
    if not active() then decorated=false end
    local vertical=type(direction)=="table" and direction.isVertical
    local rows=vertical and math.min(#slots,stride) or math.ceil(#slots/stride)
    local cols=vertical and math.ceil(#slots/stride) or math.min(#slots,stride)
    local height=rows*maximum+(rows-1)*(spacingY or 0)
    local width=cols*slots[1]:GetWidth()+(cols-1)*(spacingX or 0)
    local limit=viewportBudget(form,container)
    local content
    if decorated and height>limit then
        -- Only the overflow view uses one column. Two native 160-wide columns
        -- plus a scrollbar would exceed the fixed 360-wide Camelot form.
        height=#slots*maximum+(#slots-1)*(spacingY or 0)
        width=slots[1]:GetWidth()
        content=useViewport(slots,container,form,width,height,limit)
    end
    local restored=not content and restoreViewport(container)
    if not content and not restored and (not decorated or maximum <= firstHeight + SIZE_TOLERANCE) then return end
    local makeAnchor = AnchorUtil.CreateAnchor or CreateAnchor
    if not makeAnchor then return end
    -- Forever's AnchorUtil.GridLayout uses the FIRST slot's height as the
    -- uniform row stride. Source lines can make a later slot taller; supply
    -- the measured maximum explicitly instead of letting that slot overlap
    -- the following row. Preserve the native direction, columns and spacing.
    correctingLayouts[container] = true
    local ok, reason = pcall(function()
        local gridStride=content and (vertical and #slots or 1) or stride
        local layout = AnchorUtil.CreateGridLayout(direction, gridStride, spacingX, spacingY, nil, maximum)
        local anchor = makeAnchor("TOPLEFT", content or container, "TOPLEFT", content and 0 or 1, content and 0 or -20)
        AnchorUtil.GridLayout(slots, anchor, layout)
        if container.Layout then container:Layout() end
    end)
    correctingLayouts[container] = nil
    if not ok then error(reason) end
end

local function reflowSlots()
    for form in pairs(pendingLayouts) do
        pendingLayouts[form] = nil
        local container = form.Reagents
        if container and Professions and Professions.LayoutReagentSlots then
            local args = layoutArguments[container]
            if args then
                Professions.LayoutReagentSlots(unpack(args))
            elseif form.GetSlotsByReagentType and GridLayoutMixin and GridLayoutMixin.Direction then
                -- Initial installation may follow the first native Init. Later
                -- reflows reuse the exact native arguments captured below.
                local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic or 1
                local slots = form:GetSlotsByReagentType(basic)
                if slots then
                    Professions.LayoutReagentSlots(slots, container, form.forCraftingOrders and 35 or 5,
                        -5, form.isRecraft and 3 or 4, GridLayoutMixin.Direction.TopLeftToBottomRightVertical)
                end
            end
        end
    end
end

local function restoreSources(slot, state)
    if state.sourceLine then state.sourceLine:Hide(); state.sourceLine:SetText("") end
    if state.nameGeometry then
        local geometry = state.nameGeometry
        slot.Name:SetHeight(geometry.height)
        if geometry.points then
            slot.Name:ClearAllPoints()
            for _, point in ipairs(geometry.points) do slot.Name:SetPoint(unpack(point)) end
        end
        if geometry.justifyV then slot.Name:SetJustifyV(geometry.justifyV) end
        state.nameGeometry = nil
    end
    if state.appliedHeight and slot.GetHeight then
        if math.abs(slot:GetHeight() - state.baseHeight) > SIZE_TOLERANCE then
            slot:SetHeight(state.baseHeight)
        end
        if state.form and math.abs(state.appliedHeight - state.baseHeight) > SIZE_TOLERANCE then
            pendingLayouts[state.form] = true
        end
    end
    local view=state.form and reagentViewports[state.form.Reagents]
    if view and view.active then pendingLayouts[state.form]=true end
    state.appliedHeight = nil
end

local function textHeight(region)
    local height = region.GetStringHeight and region:GetStringHeight()
    return type(height) == "number" and height > 0 and math.ceil(height) or SOURCE_FONT_HEIGHT
end

local function saveNameGeometry(name)
    local points
    if name.GetNumPoints and name.GetPoint then
        points = {}
        for index = 1, name:GetNumPoints() do points[#points + 1] = {name:GetPoint(index)} end
    end
    return {height = name:GetHeight(), points = points,
        justifyV = name.GetJustifyV and name:GetJustifyV()}
end

local function applySources(slot, state, sources)
    if sources == "" or not slot.CreateFontString or not slot.GetHeight or not slot.SetHeight
        or not slot.Name.ClearAllPoints or not slot.Name.SetHeight then
        restoreSources(slot, state)
        return
    end
    if not state.sourceLine then
        local line = slot:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        line.ignoreInLayout = true
        line:SetPoint("TOPLEFT", slot.Name, "BOTTOMLEFT", 0, -SOURCE_GAP)
        line:SetJustifyH("LEFT")
        line:SetJustifyV("TOP")
        if line.SetWordWrap then line:SetWordWrap(true) end
        state.sourceLine, slot.CraftAutoBuySourceLine = line, line
    end
    if not state.baseHeight then
        -- Read the native baseline only once, before our first modification.
        -- WoW returns floating-point dimensions, so exact GetHeight comparisons
        -- must never turn an already decorated height into a new baseline.
        state.baseHeight = math.max(NATIVE_SLOT_HEIGHT, math.floor(slot:GetHeight() + .5))
    end
    if not state.nameGeometry then state.nameGeometry = saveNameGeometry(slot.Name) end
    slot.Name:ClearAllPoints()
    slot.Name:SetPoint("TOPLEFT", slot, "TOPLEFT", NAME_LEFT, -TOP_PADDING)
    slot.Name:SetJustifyV("TOP")
    slot.Name:SetHeight(0)
    local nameHeight = textHeight(slot.Name)
    slot.Name:SetHeight(nameHeight)
    state.sourceLine:SetWidth(slot.Name:GetWidth())
    state.sourceLine:SetText(sources)
    state.sourceLine:SetHeight(0)
    local sourceHeight = textHeight(state.sourceLine)
    state.sourceLine:SetHeight(sourceHeight)
    local target = math.max(state.baseHeight, TOP_PADDING + nameHeight + SOURCE_GAP + sourceHeight + BOTTOM_PADDING)
    if math.abs(slot:GetHeight() - target) > SIZE_TOLERANCE then
        slot:SetHeight(target)
        if state.form then pendingLayouts[state.form] = true end
    end
    state.appliedHeight = target
    state.sourceLine:Show()
end

local function restoreSlot(slot, state)
    if state.applied and slot.Name:GetText() == state.applied then slot.Name:SetText(state.original) end
    restoreSources(slot, state)
    state.applied, state.projection = nil, nil
end

local function nativeReagentText(slot, itemData, required, name)
    local value = tostring(itemData.owned) .. " / " .. tostring(required) .. " " .. name
    local ok, color = false, nil
    if type(slot.GetNameColor) == "function" then ok, color = pcall(slot.GetNameColor, slot) end
    if ok and color and type(color.WrapTextInColorCode) == "function" then
        return color:WrapTextInColorCode(value)
    end
    return value
end

local function applySlot(slot)
    local state = slotStates[slot]
    if not state or not slot.Name then return end
    local currentText = slot.Name:GetText()
    if currentText ~= state.applied then state.original = currentText end
    local form = ns.API.GetForm()
    state.form = form
    local info = form and form.GetRecipeInfo and form:GetRecipeInfo()
    local schematic = slot.GetReagentSlotSchematic and slot:GetReagentSlotSchematic()
    local data = info and projection(info.recipeID)
    local reagent = schematic and schematic.reagents and #schematic.reagents == 1 and schematic.reagents[1]
    local itemData = reagent and reagent.itemID and data and data.reagents[reagent.itemID]
    local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic or 1
    if not itemData or not schematic or not (schematic.required or schematic.reagentType == basic) then
        restoreSlot(slot, state)
        return
    end
    local required = schematic.quantityRequired
    if type(required) ~= "number" or required <= 0 then restoreSlot(slot, state); return end
    local name = ns.ItemName and ns.ItemName(reagent.itemID) or tostring(reagent.itemID)
    -- Keep the native font and text width. Source decoration measures the two
    -- text blocks and restores the original geometry when it is removed.
    state.applied = nativeReagentText(slot, itemData, required, name)
    slot.Name:SetText(state.applied)
    state.projection = itemData
    applySources(slot, state, NativeUI.FormatSources(itemData.bank, itemData.vendorSource, true, itemData.purchaseNeeded, true))
end

local function updateSlot(slot)
    applySlot(slot)
    reflowSlots()
end

local function attachSlot(slot)
    if not slot or not slot.Name or not slot.GetReagentSlotSchematic then return end
    if not slotStates[slot] then
        slotStates[slot] = {}
        if type(slot.Update) == "function" then hooksecurefunc(slot, "Update", updateSlot) end
        if type(slot.UpdateAllocationText) == "function" then hooksecurefunc(slot, "UpdateAllocationText", updateSlot) end
        if slot.Button and slot.Button.HookScript then
            slot.Button:HookScript("OnEnter", function()
                local state = slotStates[slot]
                if active() and state and state.projection then appendTooltip(state, reagentTooltip) end
            end)
        end
    end
    applySlot(slot)
end

local function updateSlots(form)
    if form and form.GetSlots then
        for _, slot in ipairs(form:GetSlots() or {}) do attachSlot(slot) end
    end
    reflowSlots()
end

local queuedScroll

-- The unlearned-recipes filter can move the native list. Until the engine has
-- laid it out, measuring a row could run Blizzard's row setup from CAB code.
local function settling()
    local filter = ns.NativeRecipeFilter
    return filter and filter.IsSettling and filter.IsSettling() or false
end

local function refreshQueuedRows()
    if settling() and C_Timer and C_Timer.After then
        C_Timer.After(0, refreshQueuedRows)
        return
    end
    local scroll = queuedScroll
    queuedScroll = nil
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    if scroll and page and page.RecipeList and page.RecipeList.ScrollBox == scroll
        and scroll:IsVisible() and active() then
        scroll:ForEachFrame(attachRow)
    end
end

function NativeUI.Install()
    if not hooksecurefunc or not ns.API then return false end
    local form = ns.API.GetForm()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local scroll = page and page.RecipeList and page.RecipeList.ScrollBox
    if not form or not scroll then return false end
    if ns.NativeSearchViewport then ns.NativeSearchViewport.Install(page, active, repairLabelWidth) end
    if not layoutHooked and Professions and type(Professions.LayoutReagentSlots) == "function" then
        layoutHooked = true
        hooksecurefunc(Professions, "LayoutReagentSlots", function(slots, container, ...)
            layoutArguments[container] = {slots, container, ...}
            correctGridHeight(slots, container, ...)
        end)
    end
    if not installedForms[form] then
        installedForms[form] = true
        if type(form.Init) == "function" then
            hooksecurefunc(form, "Init", function(self) updateSlots(self) end)
        end
        if type(form.UpdateAllSlots) == "function" then hooksecurefunc(form, "UpdateAllSlots", updateSlots) end
        local input = page.CreateMultipleInputBox
        if input and type(input.SetValue) == "function" then
            hooksecurefunc(input, "SetValue", function()
                -- Blizzard can reset the spinner after the final bag update.
                if not context or ns.job or not input:IsShown() then return end
                local info = form.GetRecipeInfo and form:GetRecipeInfo()
                local cached = info and context.projections[info.recipeID]
                if cached and cached.crafts ~= projectionBatch(info.recipeID, context.key) then updateSlots(form) end
            end)
        end
    end
    if not installedScrollBoxes[scroll] then
        installedScrollBoxes[scroll] = true
        if ScrollUtil and ScrollUtil.AddInitializedFrameCallback then
            ScrollUtil.AddInitializedFrameCallback(scroll, function(_, row) attachRow(row, true) end, NativeUI, false)
        elseif scroll.HookScript then
            scroll:HookScript("OnVerticalScroll", function(self)
                if self.ForEachFrame then self:ForEachFrame(attachRow) end
            end)
        end
    end
    if scroll.ForEachFrame then
        if settling() and C_Timer and C_Timer.After then
            if queuedScroll ~= scroll then
                queuedScroll = scroll
                C_Timer.After(0, refreshQueuedRows)
            end
        else
            scroll:ForEachFrame(attachRow)
        end
    end
    updateSlots(form)
    return true
end

local refreshDeferred
function NativeUI.Refresh()
    -- Restoring or painting rows measures their labels: wait for the engine.
    if settling() and C_Timer and C_Timer.After then
        if not refreshDeferred then
            refreshDeferred = true
            C_Timer.After(0, function()
                refreshDeferred = nil
                NativeUI.Refresh()
            end)
        end
        return
    end
    context = nil
    if not combatLayout() then
        for form in pairs(deferredLayouts)do pendingLayouts[form]=true;deferredLayouts[form]=nil end
        for _,view in pairs(reagentViewports)do
            if view.deferred and view.form then pendingLayouts[view.form]=true end
        end
    end
    if not active() then
        queuedScroll = nil
        for row, state in pairs(rowStates) do restoreRow(row, state) end
        for slot, state in pairs(slotStates) do restoreSlot(slot, state) end
        reflowSlots()
        return
    end
    local form = ns.API.GetForm()
    local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
    if not form or not page or (page.IsShown and not page:IsShown()) then
        queuedScroll = nil
        return
    end
    local scroll = page.RecipeList and page.RecipeList.ScrollBox
    if scroll and scroll.ForEachFrame then
        -- Starting a craft updates the job several times before WoW draws again.
        -- Paint the expanded list once with the latest counts. The form and
        -- action controls still refresh immediately at each transition.
        if ns.NativeSearchViewport and ns.NativeSearchViewport.IsExpanded(scroll) and C_Timer and C_Timer.After then
            if queuedScroll ~= scroll then
                queuedScroll = scroll
                C_Timer.After(0, refreshQueuedRows)
            end
        else
            queuedScroll = nil
            scroll:ForEachFrame(attachRow)
        end
    end
    updateSlots(form)
end

if ns.Locale and ns.Locale.OnChanged then
    ns.Locale.OnChanged(function()
        -- Localize the open form using its cached projection. List counts, the
        -- prepared recipe index and any pending scroll refresh remain valid.
        local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
        if context and page and (not page.IsVisible or page:IsVisible()) then updateSlots(ns.API.GetForm()) end
        refreshTooltip()
    end)
end
