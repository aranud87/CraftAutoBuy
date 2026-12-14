local addonName, ns = ...
local L = ns.L
local Filter = {}
ns.NativeRecipeFilter = Filter

-- Shows the recipes of the open profession that the character has not learned
-- yet, inside Blizzard's own recipes page. The choice lives in the native
-- Filter menu: Learned / Unlearned, Learned by default.
--
-- Camelot removed the native learned/unlearned filters and resets the
-- unlearned flag after every list generation (Blizzard_ProfessionsTemplates/
-- Camelot/Blizzard_Professions.lua:1-25). CAB never calls a filter setter and
-- never writes to Blizzard's list, selection or schematic. In Unlearned mode,
-- an opaque CAB panel covers the native rows and lists the unlearned recipes;
-- clicking one shows a CAB sheet over the native schematic. Nothing native
-- changes: both only anchor to Blizzard's frames and cover them.

local MODES = {learned = true, unlearned = true}
local MODE_ORDER = {"learned", "unlearned"}
local DEFAULT_MODE = "learned"
local RETRY_DELAYS = {.2, .5, 1, 1, 1, 1, 1, 1}
-- After those, an incomplete read is tried again at this pace while shown.
local LATE_RETRY_DELAY = 5
local LATE_RETRIES = 24 -- two minutes at LATE_RETRY_DELAY, then every SLOW_RETRY_DELAY
local SLOW_RETRY_DELAY = 30
local DETAIL_RETRY_DELAY = 1
local CATEGORY_TEMPLATE = "ProfessionsRecipeListCategoryTemplate"
local BACKGROUND_ATLAS = "Professions-background-summarylist"
local MAX_TOOLTIP_REAGENTS = 8
local SHEET_REAGENTS = 8
local SHEET_LEVEL = 20
local MAX_FRAME_LEVEL = 9990
local MAX_SCANNED_FRAMES = 3000
local STRATA_RANK = {BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6,
    FULLSCREEN_DIALOG = 7, TOOLTIP = 8}
local QUESTION_ICON = 134400
local DEBUG_SAMPLE = 5

local page, list
local overlay, overlayArt, content, header, closeButton, box, scrollBar, emptyText, noteText
local eventFrame, driver
local sheet, selectedID
local installed, hooksInstalled, failed, reported
local scheduled, flushPending
local cache, cacheKey, attempts, retryAt = nil, nil, 0, nil
local recheckSpells
local learnedEpoch, sourceEpoch = 0, 0
local details = {}
local sessionCollapsed = {}
local rendered = {}
local lastBlocked
local status = {}
local tooltipRow, refreshTooltip

local function gamepad()
    return ns.Sidebar and ns.Sidebar.IsGamepadMode and ns.Sidebar.IsGamepadMode() or false
end

local function now()
    return GetTime and GetTime() or 0
end

local function secret(value)
    return issecretvalue and issecretvalue(value) or false
end

local function settings()
    if type(CraftAutoBuyDB) ~= "table" then return nil end
    if type(CraftAutoBuyDB.recipeFilter) ~= "table" then CraftAutoBuyDB.recipeFilter = {} end
    return CraftAutoBuyDB.recipeFilter
end

function Filter.LoadSettings()
    local saved = settings()
    if not saved then return end
    -- 1.6.0-alpha builds also offered "all"; any unknown mode falls back to Learned.
    if type(saved.mode) ~= "string" or not MODES[saved.mode] then saved.mode = DEFAULT_MODE end
    saved.sectionCollapsed = nil
    if type(saved.tipShown) ~= "boolean" then saved.tipShown = false end
end

function Filter.GetMode()
    local saved = settings()
    local mode = saved and saved.mode
    return type(mode) == "string" and MODES[mode] and mode or DEFAULT_MODE
end

-- True while the unlearned panel covers the native rows.
function Filter.CoversNativeList()
    return overlay ~= nil and overlay:IsShown()
end

-- A list can be open alongside the selected learned recipe. Only its detail
-- sheet obscures the recipe a native action would actually target.
function Filter.CoversNativeRecipe()
    return sheet ~= nil and sheet:IsShown() and (not sheet.IsVisible or sheet:IsVisible())
end

-- Errors are reported once, from the failing call so the stack is kept. The
-- feature then turns itself off and gives the native list back.
local function report(err)
    if not reported then
        reported = true
        local handler = geterrorhandler and geterrorhandler()
        if type(handler) == "function" then pcall(handler, err) end
    end
    return err
end

---------------------------------------------------------------------------
-- Scheduling: every trigger only marks state and asks for one flush on the
-- next frame. Hooks, events, menu responders and clicks never draw directly.
---------------------------------------------------------------------------

local flush

local function onUpdate()
    if retryAt and now() >= retryAt then
        retryAt = nil
        flushPending = true
    end
    if flushPending then
        flushPending = nil
        flush()
    end
    if not (flushPending or retryAt) and eventFrame then eventFrame:SetScript("OnUpdate", nil) end
end

local function wakeDriver()
    if eventFrame and (flushPending or retryAt) then eventFrame:SetScript("OnUpdate", onUpdate) end
end

local function schedule()
    if not installed or scheduled then return end
    scheduled = true
    if C_Timer and type(C_Timer.After) == "function" and pcall(C_Timer.After, 0, flush) then return end
    -- Without timers, the event frame's next OnUpdate gives the same deferral.
    scheduled = nil
    flushPending = true
    wakeDriver()
end

function Filter.Refresh()
    schedule()
end

-- Vendor and bank lines on the open sheet follow CAB's own refreshes
-- (merchant, bank and stock changes all end in ns.Refresh).
function Filter.RefreshSheet()
    if sheet and sheet:IsShown() then schedule() end
end

---------------------------------------------------------------------------
-- Data
---------------------------------------------------------------------------

local function currentCacheKey(childKey)
    return table.concat({tostring(childKey), tostring(ns.API.ProfessionSourceCounter()),
        tostring(sourceEpoch), tostring(learnedEpoch)}, ":")
end

-- After a list update: drop the recipes now learned (flag or spellbook) and
-- refresh what changes with the skill (skill-up colour, disabled state).
local VOLATILE_FIELDS = {"canSkillUp", "relativeDifficulty", "disabled", "disabledReason"}
-- States the client did not give on a list update are asked for again a
-- little later, records kept as they were: never a full read for this.
local STATE_RETRY_DELAYS = {.5, .5, 1, 1, 2, 2, 4, 4, 8, 8}
local stateRetryPending, stateRetries = false, 0
local function retryStatesLater()
    if stateRetryPending or not C_Timer or type(C_Timer.After) ~= "function" then return end
    stateRetries = stateRetries + 1
    local delay = STATE_RETRY_DELAYS[stateRetries]
    if not delay then return end
    stateRetryPending = true
    pcall(C_Timer.After, delay, function()
        stateRetryPending = false
        recheckSpells = true
        schedule()
    end)
end

local function refreshRecords()
    -- An ID added (or removed) without a new source: read everything again now.
    if ns.API.RecipeInventoryChanged and ns.API.RecipeInventoryChanged(cache) then
        cache.inventoryChanged, attempts, retryAt = true, 0, nil
        return
    end
    local kept, changed, unanswered = {}, false, false
    for _, record in ipairs(cache.records) do
        local state = ns.API.ReadUnlearnedRecipeState and ns.API.ReadUnlearnedRecipeState(record.recipeID)
        -- No answer now: keep the record and its old state, ask again later.
        if not state then unanswered = true end
        if (state and state.learned) or ns.API.IsRecipeSpellKnown(record.recipeID) == true then
            cache.byID[record.recipeID], changed = nil, true
        else
            if state then
                for _, field in ipairs(VOLATILE_FIELDS) do
                    if record[field] ~= state[field] then record[field], changed = state[field], true end
                end
            end
            kept[#kept + 1] = record
        end
    end
    if changed then
        cache.records, cache.unlearned = kept, #kept
        cache.version = (cache.version or 0) + 1
    end
    if unanswered then retryStatesLater() else stateRetries = 0 end
end

-- A partial read, or names or categories still loading: read again later.
local function needsReread()
    return cache == nil or not cache.complete or cache.inventoryChanged == true
        or cache.namesPending == true or cache.categoriesPending == true
end

-- What the list shows from a read: records and the categories they use.
local function contentSignature(result)
    local parts = {}
    for _, record in ipairs(result.records) do
        parts[#parts + 1] = table.concat({record.recipeID, record.name, record.categoryID,
            tostring(record.canSkillUp), tostring(record.disabled)}, ":")
    end
    for id, category in pairs(result.categories) do
        parts[#parts + 1] = table.concat({id, category.name, tostring(category.parentID)}, ":")
    end
    table.sort(parts)
    return table.concat(parts, "\031")
end

-- New evidence that the client may now answer: start a fresh retry cycle.
-- Only for missing recipes: names, categories and states still loading keep
-- their timed retries, so frequent list updates do not read everything again.
local function kickReread()
    if cache == nil or not cache.complete or cache.inventoryChanged then attempts, retryAt = 0, nil end
end

local function ensureData(childKey)
    local key = currentCacheKey(childKey)
    if key ~= cacheKey then
        cache, cacheKey, attempts, retryAt, details = nil, key, 0, nil, {}
        stateRetries = 0
        recheckSpells = false
    end
    if cache and recheckSpells then
        recheckSpells = false
        refreshRecords()
    end
    if not needsReread() or retryAt then return end
    attempts = attempts + 1
    local result = ns.API.ReadUnlearnedRecipes(childKey)
    if result then
        -- A retry that reads the same thing does not rebuild the list.
        local signature = contentSignature(result)
        local same = cache and cache.key == result.key and cache.signature == signature
        result.signature = signature
        result.version = same and cache.version or ((cache and cache.version or 0) + 1)
        cache, recheckSpells = result, false
    end
    -- Keep trying while the list is shown, more slowly over time: the client
    -- can answer late. Nothing is read while the panel is hidden.
    if needsReread() then
        local delay = RETRY_DELAYS[attempts]
            or (attempts <= #RETRY_DELAYS + LATE_RETRIES and LATE_RETRY_DELAY or SLOW_RETRY_DELAY)
        retryAt = now() + delay
        wakeDriver()
    end
end

local function nativeFlag(name)
    local func = C_TradeSkillUI and C_TradeSkillUI[name]
    if type(func) ~= "function" then return false end
    local ok, value = pcall(func)
    return ok and not secret(value) and value == true
end

-- Mirrors the item-level syntax of Professions.OnRecipeListSearchTextChanged
-- (Blizzard_Professions.lua:1365-1388); otherwise matches the recipe name.
local function readSearch()
    local raw = list.SearchBox and list.SearchBox:GetText()
    if type(raw) ~= "string" or secret(raw) then raw = "" end
    local text = ns.Locale.TrimSearch(raw)
    if text == "" then return nil end
    local minLevel, maxLevel
    local approximate = raw:match("^~(%d+)")
    if approximate then
        minLevel, maxLevel = tonumber(approximate) - 2, tonumber(approximate) + 2
    else
        local low, high = raw:match("^(%d+)%s*-*%s*(%d*)$")
        if low then minLevel, maxLevel = tonumber(low), tonumber(high) or tonumber(low) end
    end
    if minLevel then
        minLevel = math.max(1, math.min(10000, minLevel))
        maxLevel = math.max(1, math.min(10000, math.max(minLevel, maxLevel)))
        return {raw = raw, minLevel = minLevel, maxLevel = maxLevel}
    end
    return {raw = raw, key = ns.Locale.SearchText(text)}
end

local function matches(record, search, skillUpOnly)
    if skillUpOnly and record.canSkillUp ~= true then return false end
    if not search then return true end
    if search.minLevel then
        return record.itemLevel >= search.minLevel and record.itemLevel <= search.maxLevel
    end
    return record.searchKey:find(search.key, 1, true) ~= nil
end

local function compareNames(left, right, fallback)
    if type(strcmputf8i) == "function" then
        local ok, order = pcall(strcmputf8i, left, right)
        if ok and type(order) == "number" then return order < 0 end
    end
    return fallback(left, right)
end

---------------------------------------------------------------------------
-- List widget
---------------------------------------------------------------------------

local UNCATEGORIZED_ORDER = math.huge

local function categoryInfo(id)
    local category = cache and cache.categories[id]
    if category then return category end
    return {id = id, name = L.CATALOG_UNCATEGORIZED, uiOrder = UNCATEGORIZED_ORDER}
end

-- Same order and nesting as the native list (Blizzard_Professions.lua:766-839,
-- 897-1003): a category nests under its parent only when the parent itself
-- holds recipes; categories come before recipes; then difficulty, maximum
-- trivial level, item level and name.
local function buildProvider(records, searching, childKey)
    local provider = CreateTreeDataProvider()
    local fallback = ns.Locale.NameComparator()
    local byCategory, categoryIDs = {}, {}
    for _, record in ipairs(records) do
        local id = record.categoryID
        if not byCategory[id] then
            byCategory[id] = {}
            categoryIDs[#categoryIDs + 1] = id
        end
        table.insert(byCategory[id], record)
    end
    local function sortCategories(ids)
        table.sort(ids, function(a, b)
            local left, right = categoryInfo(a), categoryInfo(b)
            if left.uiOrder ~= right.uiOrder then return left.uiOrder < right.uiOrder end
            if left.name ~= right.name then return compareNames(left.name, right.name, fallback) end
            return a < b
        end)
        return ids
    end
    local function sortRecipes(entries)
        table.sort(entries, function(a, b)
            if a.difficulty ~= b.difficulty then return a.difficulty < b.difficulty end
            if a.maxTrivialLevel ~= b.maxTrivialLevel then return a.maxTrivialLevel > b.maxTrivialLevel end
            if a.itemLevel ~= b.itemLevel then return a.itemLevel > b.itemLevel end
            if a.name ~= b.name then return compareNames(a.name, b.name, fallback) end
            return a.recipeID < b.recipeID
        end)
        return entries
    end
    local children, roots = {}, {}
    for _, id in ipairs(categoryIDs) do
        local parentID = id ~= 0 and categoryInfo(id).parentID or nil
        if parentID and parentID ~= id and byCategory[parentID] then
            children[parentID] = children[parentID] or {}
            table.insert(children[parentID], id)
        else
            roots[#roots + 1] = id
        end
    end
    local depth, inserted = 0, {}
    local function insert(parentNode, id)
        depth = depth + 1
        inserted[id] = true
        local category = categoryInfo(id)
        local node = parentNode:Insert({categoryInfo = category, childKey = childKey})
        if not searching and sessionCollapsed[childKey .. ":" .. id] then node:SetCollapsed(true, false, true) end
        if depth < 16 then
            for _, childID in ipairs(sortCategories(children[id] or {})) do insert(node, childID) end
        end
        node:Insert({topPadding = true})
        for _, record in ipairs(sortRecipes(byCategory[id])) do node:Insert({record = record}) end
        node:Insert({bottomPadding = true})
        depth = depth - 1
    end
    local root = provider:GetRootNode()
    for _, id in ipairs(sortCategories(roots)) do insert(root, id) end
    -- A parent cycle in client data must not hide its recipes.
    local orphans = {}
    for _, id in ipairs(categoryIDs) do if not inserted[id] then orphans[#orphans + 1] = id end end
    for _, id in ipairs(sortCategories(orphans)) do if not inserted[id] then insert(root, id) end end
    return provider
end

local SKILL_UP_ATLAS
local function skillUpAtlas(record)
    if record.canSkillUp ~= true or record.relativeDifficulty == nil then return nil end
    if not SKILL_UP_ATLAS then
        local difficulty = Enum and Enum.TradeskillRelativeDifficulty or {}
        SKILL_UP_ATLAS = {
            [difficulty.Optimal or 0] = "Professions-Icon-Skill-High",
            [difficulty.Medium or 1] = "Professions-Icon-Skill-Medium",
            [difficulty.Easy or 2] = "Professions-Icon-Skill-Low",
        }
    end
    return SKILL_UP_ATLAS[record.relativeDifficulty]
end

local function colorRGB(color, r, g, b)
    if color and color.GetRGB then return color:GetRGB() end
    return r, g, b
end

-- Only a complete read is kept: a schematic the client has not given yet is
-- asked for again on the next hover or sheet render.
local function recipeDetails(recipeID)
    local info = details[recipeID]
    if not info then
        info = ns.API.ReadUnlearnedRecipeDetails(recipeID)
        if info.complete then details[recipeID] = info end
    elseif not info.sourceText and ns.API.ReadRecipeSourceText then
        -- The source text can arrive after the schematic: ask again, cheaply.
        info.sourceText = ns.API.ReadRecipeSourceText(recipeID)
    end
    return info
end

-- Tooltip setters return false when the client has nothing to show yet; the
-- data handler then hides the tooltip, which clears its owner. Own it again
-- for the fallback, as Blizzard's ItemUtil.DisplayEquipSlotTooltip does.
local function tooltipSet(owner, method, ...)
    local setter = GameTooltip[method]
    if type(setter) == "function" then
        local ok, result = pcall(setter, GameTooltip, ...)
        if ok and result ~= false and GameTooltip:NumLines() > 0 then return true end
    end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    return false
end

local function showRecipeTooltip(row)
    local record = row.record
    if not record or not GameTooltip then return end
    tooltipRow = row
    local info = recipeDetails(record.recipeID)
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    local shown = info.outputItemID ~= nil and tooltipSet(row, "SetRecipeResultItem", record.recipeID)
    if not shown then shown = tooltipSet(row, "SetSpellByID", record.recipeID) end
    if not shown then
        GameTooltip:SetText(record.name, colorRGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1))
    end
    local nr, ng, nb = colorRGB(NORMAL_FONT_COLOR, 1, .82, 0)
    local gr, gg, gb = colorRGB(GRAY_FONT_COLOR, .5, .5, .5)
    local hr, hg, hb = colorRGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L.NATIVE_RECIPES_TOOLTIP_TITLE, nr, ng, nb)
    if info.sourceText then GameTooltip:AddLine(info.sourceText, hr, hg, hb, true) end
    if record.disabledReason then
        local rr, rg, rb = colorRGB(RED_FONT_COLOR, 1, .1, .1)
        GameTooltip:AddLine(record.disabledReason, rr, rg, rb, true)
    end
    if #info.reagents > 0 then
        GameTooltip:AddLine(L.NATIVE_RECIPES_REAGENTS, nr, ng, nb)
        for index = 1, math.min(#info.reagents, MAX_TOOLTIP_REAGENTS) do
            local reagent = info.reagents[index]
            local line = L.NATIVE_RECIPES_REAGENT_LINE:format(reagent.quantity, ns.ItemName(reagent.itemID))
            GameTooltip:AddLine(line, hr, hg, hb)
        end
    end
    GameTooltip:AddLine(L.NATIVE_RECIPES_ROW_HINT, gr, gg, gb, true)
    GameTooltip:Show()
end

local function onRowEnter(row)
    if row.Label then row.Label:SetTextColor(colorRGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1)) end
    showRecipeTooltip(row)
end

local function onRowLeave(row)
    if row.Label then row.Label:SetTextColor(colorRGB(DISABLED_FONT_COLOR, .5, .5, .5)) end
    if tooltipRow == row then tooltipRow = nil end
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(row) then GameTooltip:Hide() end
end

local function linking()
    if type(IsModifiedClick) == "function" then return IsModifiedClick("CHATLINK") end
    return IsShiftKeyDown and IsShiftKeyDown() or false
end

-- Like Blizzard's own link button.
local function linkRecipe(recipeID)
    if not recipeID or not C_TradeSkillUI then return end
    local ok, link = pcall(C_TradeSkillUI.GetRecipeLink, recipeID)
    if not ok or type(link) ~= "string" or secret(link) or link == "" then return end
    if ChatFrameUtil and type(ChatFrameUtil.InsertLink) == "function" then
        pcall(ChatFrameUtil.InsertLink, link)
    elseif type(ChatEdit_InsertLink) == "function" then
        pcall(ChatEdit_InsertLink, link)
    end
end

local function updateSelectedRows()
    if not box or type(box.ForEachFrame) ~= "function" then return end
    box:ForEachFrame(function(frame)
        if frame.Selected then frame.Selected:SetShown(frame.record ~= nil and frame.record.recipeID == selectedID) end
    end)
end

local function selectRecipe(recipeID)
    selectedID = recipeID
    updateSelectedRows()
    schedule()
end

-- A plain click shows the recipe sheet; Shift-click links the recipe. An
-- unlearned recipe is never selected in Blizzard's list or schematic.
local function onRowClick(row)
    local record = row.record
    if not record then return end
    if linking() then linkRecipe(record.recipeID) else selectRecipe(record.recipeID) end
end

local function buildRow(row)
    row.cabBuilt = true
    row:RegisterForClicks("LeftButtonUp")
    local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight_NoShadow")
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetHeight(12)
    label:SetPoint("LEFT", row, "LEFT", 21, 0)
    label:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    row.Label = label
    local skill = row:CreateTexture(nil, "OVERLAY")
    skill:SetPoint("RIGHT", row, "LEFT", 17, -1)
    row.SkillUp = skill
    local lock = row:CreateTexture(nil, "OVERLAY")
    lock:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-LOCK")
    lock:SetSize(16, 16)
    lock:SetPoint("RIGHT", row, "RIGHT", -1, -1)
    row.Lock = lock
    local selected = row:CreateTexture(nil, "OVERLAY", nil, 2)
    if not pcall(selected.SetAtlas, selected, "Professions_Recipe_Active", true) then selected:SetAllPoints(row) end
    selected:SetPoint("CENTER", row, "CENTER", 0, -1)
    selected:Hide()
    row.Selected = selected
    local hover = row:CreateTexture(nil, "HIGHLIGHT")
    if not pcall(hover.SetAtlas, hover, "Professions_Recipe_Hover", true) then hover:SetAllPoints(row) end
    hover:SetAlpha(.5)
    hover:SetPoint("CENTER", row, "CENTER", 0, -1)
    -- GameTooltip_OnUpdate calls the owner's UpdateTooltip instead of its own
    -- data refresh, whose rebuild would drop CAB's lines (Blizzard's pattern,
    -- e.g. Blizzard_ProfessionsBook.lua). Never after the feature turned off.
    row.UpdateTooltip = function(self) if not failed then showRecipeTooltip(self) end end
    row:SetScript("OnEnter", onRowEnter)
    row:SetScript("OnLeave", onRowLeave)
    row:SetScript("OnClick", onRowClick)
end

local function initRecipe(row, node)
    if not row.cabBuilt then buildRow(row) end
    local record = node:GetData().record
    row.record = record
    row.Label:SetText(record.name)
    row.Label:SetTextColor(colorRGB(DISABLED_FONT_COLOR, .5, .5, .5))
    row.Lock:SetShown(record.disabled)
    row.Selected:SetShown(record.recipeID == selectedID)
    row.Label:SetPoint("RIGHT", row, "RIGHT", record.disabled and -21 or -4, 0)
    local atlas = not record.disabled and skillUpAtlas(record)
    if atlas and pcall(row.SkillUp.SetAtlas, row.SkillUp, atlas, true) then row.SkillUp:Show()
    else row.SkillUp:Hide() end
end

local function buildPlainHeader(button)
    local text = button:CreateFontString(nil, "OVERLAY", "GameFontNormal_NoShadow")
    text:SetPoint("LEFT", button, "LEFT", 8, 0)
    text:SetPoint("RIGHT", button, "RIGHT", -24, 0)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    button.cabText = text
end

local function setHeaderText(button, text, color)
    if button.SetHeaderText and button.SetTitleColor then
        button:SetTitleColor(false, color)
        button:SetHeaderText(text)
    else
        if not button.cabText then buildPlainHeader(button) end
        button.cabText:SetText(text)
        button.cabText:SetTextColor(colorRGB(color, 1, .82, 0))
    end
end

local function hideRankBar(button)
    if button.RankBar then
        button.RankBar.currentRank, button.RankBar.maxRank = nil, nil
        button.RankBar:Hide()
    end
end

local function initCategory(button, node)
    local data = node:GetData()
    setHeaderText(button, data.categoryInfo.name, DISABLED_FONT_COLOR)
    hideRankBar(button)
    if button.UpdateCollapsedState then button:UpdateCollapsedState(node:IsCollapsed()) end
    button:SetScript("OnClick", function(self)
        node:ToggleCollapsed()
        local collapsed = node:IsCollapsed()
        if self.UpdateCollapsedState then self:UpdateCollapsedState(collapsed) end
        sessionCollapsed[data.childKey .. ":" .. data.categoryInfo.id] = collapsed or nil
    end)
end

local categoryTemplate
local function hasTemplate(name)
    if not C_XMLUtil or type(C_XMLUtil.GetTemplateInfo) ~= "function" then return false end
    local ok, info = pcall(C_XMLUtil.GetTemplateInfo, name)
    return ok and info ~= nil
end

local function createHeader(parent)
    if categoryTemplate then
        local ok, button = pcall(CreateFrame, "Button", nil, parent, categoryTemplate)
        if ok and button then return button end
    end
    local button = CreateFrame("Button", nil, parent)
    buildPlainHeader(button)
    return button
end

local function createCloseButton(parent)
    for _, template in ipairs({"UIPanelCloseButtonNoScripts", "UIPanelCloseButton"}) do
        if hasTemplate(template) then
            local ok, button = pcall(CreateFrame, "Button", nil, parent, template)
            if ok and button then
                button:SetScale(.7)
                return button
            end
        end
    end
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(20, 20)
    button:SetNormalTexture("Interface\\Buttons\\UI-StopButton")
    button:SetHighlightTexture("Interface\\Buttons\\UI-StopButton", "ADD")
    return button
end

---------------------------------------------------------------------------
-- Recipe sheet: CAB's card for one unlearned recipe, over the native
-- schematic and its Create buttons. It only anchors to Blizzard's frames.
---------------------------------------------------------------------------

local sheetParts = {}

local function hideOwnedTooltip(frame)
    if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
end

local function itemIcon(itemID)
    local get = C_Item and C_Item.GetItemIconByID
    if type(get) == "function" then
        local ok, icon = pcall(get, itemID)
        if ok and icon ~= nil and not secret(icon) then return icon end
    end
    return QUESTION_ICON
end

local function itemColor(itemID)
    local get = C_Item and C_Item.GetItemQualityByID
    if type(get) == "function" then
        local ok, quality = pcall(get, itemID)
        local color = ok and type(quality) == "number" and not secret(quality)
            and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
        if type(color) == "table" and type(color.r) == "number" then return color.r, color.g, color.b end
    end
    return colorRGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1)
end

local function showItemTooltip(frame)
    if not frame.itemID or not GameTooltip then return end
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    if not tooltipSet(frame, "SetItemByID", frame.itemID) then GameTooltip:SetText(ns.ItemName(frame.itemID)) end
    GameTooltip:Show()
end

local function showResultTooltip(frame)
    local recipeID = selectedID
    if not recipeID or not GameTooltip then return end
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    local shown = tooltipSet(frame, "SetRecipeResultItem", recipeID) or tooltipSet(frame, "SetSpellByID", recipeID)
    if not shown then
        local record = cache and cache.byID[recipeID]
        GameTooltip:SetText(record and record.name or "", colorRGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1))
    end
    GameTooltip:AddLine(L.NATIVE_RECIPES_LINK_HINT, colorRGB(GRAY_FONT_COLOR, .5, .5, .5))
    GameTooltip:Show()
end

local function sheetText(template, wrap)
    local text = sheet:CreateFontString(nil, "OVERLAY", template)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(wrap == true)
    return text
end

local function createItemRow()
    local row = CreateFrame("Button", nil, sheet)
    row:SetHeight(34)
    local icon = row:CreateTexture(nil, "ARTWORK")
    icon:SetSize(30, 30)
    icon:SetPoint("LEFT", row, "LEFT", 0, 0)
    local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    name:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, -3)
    name:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    name:SetJustifyH("LEFT")
    name:SetWordWrap(false)
    local sources = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    sources:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -3)
    sources:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    sources:SetJustifyH("LEFT")
    sources:SetWordWrap(false)
    row.Icon, row.Name, row.Sources = icon, name, sources
    -- Redrawn while hovered, so item data arriving late replaces the fallback name.
    row.UpdateTooltip = function(self) if not failed then showItemTooltip(self) end end
    row:SetScript("OnEnter", showItemTooltip)
    row:SetScript("OnLeave", hideOwnedTooltip)
    return row
end

local function closeSheet()
    selectedID = nil
    updateSelectedRows()
    if sheet then sheet:Hide() end
end

local function buildSheet()
    local form = page.SchematicForm
    if not form then return end
    sheet = CreateFrame("Frame", "CraftAutoBuyUnlearnedSheet", page)
    sheet:Hide()
    sheet:SetScript("OnShow", function()
        local quantity = ns.NativeCraft and ns.NativeCraft.QuantityInput
        if quantity and quantity:HasFocus() then quantity:ClearFocus() end
    end)
    -- The schematic area down to the bottom of the page, Create buttons included.
    sheet:SetPoint("TOPLEFT", form, "TOPLEFT", 0, 0)
    sheet:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -4, 4)
    sheet:EnableMouse(true)
    sheet:EnableMouseWheel(true)
    sheet:SetScript("OnMouseWheel", function() end)
    local base = sheet:CreateTexture(nil, "BACKGROUND", nil, -8)
    base:SetColorTexture(.05, .05, .05, 1)
    base:SetAllPoints(sheet)
    local art = sheet:CreateTexture(nil, "BACKGROUND", nil, -7)
    art:SetAllPoints(form)
    art:Hide()

    local parts = sheetParts
    parts.art = art
    parts.close = createCloseButton(sheet)
    parts.close:SetPoint("TOPRIGHT", sheet, "TOPRIGHT", -4, -4)
    parts.close:SetScript("OnClick", closeSheet)
    parts.close:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.NATIVE_RECIPES_SHEET_CLOSE)
        GameTooltip:Show()
    end)
    parts.close:SetScript("OnLeave", hideOwnedTooltip)

    local iconButton = CreateFrame("Button", nil, sheet)
    iconButton:SetSize(44, 44)
    iconButton:SetPoint("TOPLEFT", sheet, "TOPLEFT", 16, -16)
    iconButton:RegisterForClicks("LeftButtonUp")
    local icon = iconButton:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints(iconButton)
    iconButton.Icon = icon
    iconButton.UpdateTooltip = function(self) if not failed then showResultTooltip(self) end end
    iconButton:SetScript("OnEnter", showResultTooltip)
    iconButton:SetScript("OnLeave", hideOwnedTooltip)
    iconButton:SetScript("OnClick", function() if linking() then linkRecipe(selectedID) end end)
    parts.icon = iconButton

    parts.title = sheetText("GameFontHighlightLarge", true)
    parts.title:SetMaxLines(2)
    parts.title:SetPoint("LEFT", iconButton, "RIGHT", 10, 0)
    parts.title:SetPoint("RIGHT", sheet, "RIGHT", -34, 0)
    parts.status = sheetText("GameFontNormal")
    parts.reason = sheetText("GameFontNormalSmall", true)
    parts.outputLabel = sheetText("GameFontNormal")
    parts.output = createItemRow()
    parts.reagentsLabel = sheetText("GameFontNormal")
    parts.rows = {}
    for index = 1, SHEET_REAGENTS do parts.rows[index] = createItemRow() end
    parts.more = sheetText("GameFontDisableSmall")
    parts.sourceLabel = sheetText("GameFontNormal")
    parts.source = sheetText("GameFontHighlightSmall", true)
    parts.frames = {parts.close, iconButton, parts.output}
    for _, row in ipairs(parts.rows) do parts.frames[#parts.frames + 1] = row end
end

-- Stacks the shown regions under the icon. Nothing is measured: each one
-- anchors to the bottom of the previous one.
local function stack(regions)
    local previous, gap = sheetParts.icon, 12
    for _, entry in ipairs(regions) do
        local region = entry[1]
        if entry[2] then
            region:ClearAllPoints()
            region:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -(entry[3] or gap))
            region:SetPoint("RIGHT", sheet, "RIGHT", -16, 0)
            region:Show()
            previous = region
        else
            region:Hide()
        end
    end
end

local function fillItemRow(row, itemID, text, sources, enough)
    row.itemID = itemID
    row.Icon:SetTexture(itemIcon(itemID))
    row.Name:SetText(text)
    if enough == nil then row.Name:SetTextColor(itemColor(itemID))
    elseif enough then row.Name:SetTextColor(colorRGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1))
    else row.Name:SetTextColor(colorRGB(GRAY_FONT_COLOR, .5, .5, .5)) end
    row.Sources:SetText(sources or "")
end

local function reagentSources(itemID)
    local nativeUI = ns.NativeUI
    if not nativeUI or not nativeUI.FormatSources then return "" end
    local bank = ns.API.BankCount and ns.API.BankCount(itemID) or 0
    local vendor = ns.Merchant and ns.Merchant.GetReagentSourceStock and ns.Merchant.GetReagentSourceStock(itemID)
    return (nativeUI.FormatSources(bank, vendor, true):gsub("\n", "   "))
end

local function frameMethod(frame, method)
    local func = frame[method]
    if type(func) ~= "function" then return nil end
    local ok, value = pcall(func, frame)
    if ok and not secret(value) then return value end
end

-- The sheet must hide everything drawn over the schematic: Blizzard's frames
-- and those other add-ons parent to the page (price or profit lines, for
-- example), whatever their layer. This only reads strata, levels and
-- children; nothing is measured. Frames far from the schematic are skipped.
local function coverLayer()
    local strata = frameMethod(page, "GetFrameStrata") or "MEDIUM"
    local rank, level = STRATA_RANK[strata] or STRATA_RANK.MEDIUM, frameMethod(page, "GetFrameLevel") or 0
    local skip = {[sheet] = true}
    for _, key in ipairs({"RecipeList", "RankBar", "CraftingOutputLog", "MinimizedSearchResults",
        "MinimizedSearchBox", "GuildFrame"}) do
        if page[key] then skip[page[key]] = true end
    end
    local visited, seen = 0, {[page] = true}
    local function consider(frame)
        if skip[frame] or seen[frame] or visited >= MAX_SCANNED_FRAMES then return end
        visited, seen[frame] = visited + 1, true
        if frameMethod(frame, "IsShown") ~= true then return end
        local frameStrata, frameLevel = frameMethod(frame, "GetFrameStrata"), frameMethod(frame, "GetFrameLevel")
        local frameRank = type(frameStrata) == "string" and STRATA_RANK[frameStrata]
        -- Tooltips and menus (FULLSCREEN and above) come and go: never follow them.
        if frameRank and frameRank < STRATA_RANK.FULLSCREEN and type(frameLevel) == "number"
            and (frameRank > rank or (frameRank == rank and frameLevel > level)) then
            strata, rank, level = frameStrata, frameRank, frameLevel
        end
        if type(frame.GetChildren) == "function" then
            local ok, children = pcall(function() return {frame:GetChildren()} end)
            if ok then for _, child in ipairs(children) do consider(child) end end
        end
    end
    local ok, children = pcall(function() return {page:GetChildren()} end)
    if ok then for _, child in ipairs(children) do consider(child) end end
    -- Frames other add-ons attach to the window itself. Blizzard's own children
    -- of the window (pages, tabs, border) are all stored under a key.
    local window = frameMethod(page, "GetParent")
    if type(window) == "table" then
        local known = {}
        for _, value in pairs(window) do if type(value) == "table" then known[value] = true end end
        ok, children = pcall(function() return {window:GetChildren()} end)
        if ok then
            for _, child in ipairs(children) do if not known[child] then consider(child) end end
        end
    end
    -- And add-on frames parented elsewhere but anchored to the page or the schematic.
    if UIParent and type(UIParent.GetChildren) == "function" then
        ok, children = pcall(function() return {UIParent:GetChildren()} end)
        local checked = 0
        for _, child in ipairs(ok and children or {}) do
            checked = checked + 1
            if checked > MAX_SCANNED_FRAMES then break end
            if not seen[child] and child ~= window and frameMethod(child, "IsShown") == true
                and type(child.GetNumPoints) == "function" then
                local count = frameMethod(child, "GetNumPoints") or 0
                for index = 1, math.min(count, 8) do
                    local pointOK, _, relative = pcall(child.GetPoint, child, index)
                    if pointOK and seen[relative] then consider(child); break end
                end
            end
        end
    end
    return strata, math.min(level + SHEET_LEVEL, MAX_FRAME_LEVEL)
end

local detailRetryPending
local function retryDetailsLater()
    if detailRetryPending or not C_Timer or type(C_Timer.After) ~= "function" then return end
    detailRetryPending = true
    pcall(C_Timer.After, DETAIL_RETRY_DELAY, function()
        detailRetryPending = nil
        if sheet and sheet:IsShown() then schedule() end
    end)
end

local function bagCountText(itemID)
    local bags = ns.API.ReadBagCount and ns.API.ReadBagCount(itemID)
    if type(bags) ~= "number" then return "?", nil end
    return tostring(bags), bags
end

local function renderSheet(childKey, source)
    if not sheet then return end
    -- While the page changes profession or source, the sheet waits hidden.
    if source ~= "own" then
        if sheet:IsShown() then sheet:Hide() end
        return
    end
    local record = selectedID and cache and cache.key == childKey and cache.byID[selectedID]
    if not record then
        if selectedID then closeSheet() end
        if sheet:IsShown() then sheet:Hide() end
        return
    end
    local parts, info = sheetParts, recipeDetails(record.recipeID)
    -- Keep Stop reachable while the player reads an unrelated recipe.
    local cancel = ns.NativeCraft and ns.NativeCraft.CancelButton
    local bottom = cancel and cancel:IsShown() and 40 or 4
    if parts.bottom ~= bottom then
        sheet:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -4, bottom)
        parts.bottom = bottom
    end
    -- No schematic yet: show what is known and read it again shortly.
    if not info.complete then retryDetailsLater() end
    -- A failed scan must not turn the whole feature off: fall back to the page.
    local scanned, strata, level = pcall(coverLayer)
    if not scanned then strata, level = page:GetFrameStrata(), page:GetFrameLevel() + SHEET_LEVEL end
    sheet:SetFrameStrata(strata)
    sheet:SetFrameLevel(level)
    for _, frame in ipairs(parts.frames) do
        frame:SetFrameStrata(strata)
        frame:SetFrameLevel(level + 2)
    end

    local atlas
    local background = page.SchematicForm.Background
    if background and background.GetAtlas then
        local ok, value = pcall(background.GetAtlas, background)
        if ok and type(value) == "string" and not secret(value) and value ~= "" then atlas = value end
    end
    parts.art:SetShown(atlas ~= nil and pcall(parts.art.SetAtlas, parts.art, atlas))

    parts.icon.Icon:SetTexture(record.icon or (info.outputItemID and itemIcon(info.outputItemID)) or QUESTION_ICON)
    parts.title:SetText(record.name)
    parts.status:SetText(L.NATIVE_RECIPES_TOOLTIP_TITLE)
    parts.outputLabel:SetText(L.NATIVE_RECIPES_SHEET_OUTPUT)
    parts.reagentsLabel:SetText(L.NATIVE_RECIPES_REAGENTS)
    parts.sourceLabel:SetText(L.NATIVE_RECIPES_SHEET_SOURCE)
    parts.status:SetTextColor(colorRGB(RED_FONT_COLOR, 1, .1, .1))
    parts.reason:SetText(record.disabledReason or "")
    parts.reason:SetTextColor(colorRGB(RED_FONT_COLOR, 1, .1, .1))

    local regions = {{parts.status, true}, {parts.reason, record.disabledReason ~= nil, 4}}
    local outputID = info.outputItemID
    if outputID then
        local name = ns.ItemName(outputID)
        if info.outputMin and info.outputMax and info.outputMax > 1 then
            name = name .. (info.outputMin == info.outputMax and (" ×" .. info.outputMin)
                or (" ×" .. info.outputMin .. "-" .. info.outputMax))
        end
        local _, bags = bagCountText(outputID)
        fillItemRow(parts.output, outputID, name, bags and bags > 0 and L.NATIVE_RECIPES_SHEET_OWNED:format(bags) or "")
    end
    regions[#regions + 1] = {parts.outputLabel, outputID ~= nil, 14}
    regions[#regions + 1] = {parts.output, outputID ~= nil, 6}
    local reagents = info.reagents
    regions[#regions + 1] = {parts.reagentsLabel, #reagents > 0, 14}
    for index, row in ipairs(parts.rows) do
        local reagent = reagents[index]
        if reagent then
            -- An unreadable bag count shows "?", never a misleading 0.
            local text, bags = bagCountText(reagent.itemID)
            fillItemRow(row, reagent.itemID,
                text .. " / " .. tostring(reagent.quantity) .. " " .. ns.ItemName(reagent.itemID),
                reagentSources(reagent.itemID), bags ~= nil and bags >= reagent.quantity)
        end
        regions[#regions + 1] = {row, reagent ~= nil, index == 1 and 6 or 4}
    end
    local hidden = #reagents - SHEET_REAGENTS
    parts.more:SetText(hidden > 0 and L.NATIVE_RECIPES_SHEET_MORE:format(hidden) or "")
    regions[#regions + 1] = {parts.more, hidden > 0, 4}
    parts.source:SetText(info.sourceText or "")
    regions[#regions + 1] = {parts.sourceLabel, info.sourceText ~= nil, 14}
    regions[#regions + 1] = {parts.source, info.sourceText ~= nil, 4}
    stack(regions)
    sheet:Show()
end

local function build()
    categoryTemplate = hasTemplate(CATEGORY_TEMPLATE) and CATEGORY_TEMPLATE or nil

    overlay = CreateFrame("Frame", "CraftAutoBuyUnlearnedOverlay", list)
    overlay:Hide()
    overlay:SetPoint("TOPLEFT", list, "TOPLEFT", 4, -33)
    overlay:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", -4, 4)
    overlay:SetClipsChildren(true)
    overlay:EnableMouse(true)
    overlay:EnableMouseWheel(true)
    -- The wheel stops here, so it never reaches the covered native rows.
    overlay:SetScript("OnMouseWheel", function() end)
    -- Same art as the native list, clipped to the panel.
    overlayArt = CreateFrame("Frame", nil, overlay)
    overlayArt:SetAllPoints(list)
    local art = overlayArt:CreateTexture(nil, "BACKGROUND")
    if not pcall(art.SetAtlas, art, BACKGROUND_ATLAS) then art:SetColorTexture(.05, .05, .05, 1) end
    art:SetAllPoints(overlayArt)

    content = CreateFrame("Frame", "CraftAutoBuyUnlearnedContent", overlay)
    content:SetAllPoints(overlay)

    header = createHeader(content)
    header:SetHeight(25)
    header:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -2)
    header:SetPoint("TOPRIGHT", content, "TOPRIGHT", -4, -2)
    hideRankBar(header)
    for _, alpha in ipairs({1, .5}) do
        local line = header:CreateTexture(nil, "ARTWORK")
        if pcall(line.SetAtlas, line, "Options_HorizontalDivider") then
            line:SetHeight(2)
            line:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 5, 1)
            line:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", -5, 1)
            line:SetVertexColor(colorRGB(NORMAL_FONT_COLOR, 1, .82, 0))
            line:SetAlpha(alpha)
            if alpha < 1 then line:SetBlendMode("ADD") end
        else
            line:Hide()
        end
    end
    -- A plain title: the template's collapse control is not used.
    header:SetScript("OnClick", nil)
    if header.GetCollapseButton and header:GetCollapseButton() then header:GetCollapseButton():Hide() end

    closeButton = createCloseButton(header)
    closeButton:SetPoint("RIGHT", header, "RIGHT", -2, 0)
    closeButton:SetScript("OnClick", function() Filter.SetMode("learned") end)
    closeButton:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.NATIVE_RECIPES_BACK)
        GameTooltip:Show()
    end)
    closeButton:SetScript("OnLeave", function(self)
        if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)

    noteText = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    noteText:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 6, -1)
    noteText:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", -6, -1)
    noteText:SetJustifyH("LEFT")
    -- Some translations need more lines in the 280 px list.
    noteText:SetWordWrap(true)
    noteText:SetMaxLines(4)
    noteText:Hide()

    box = CreateFrame("Frame", nil, content, "WowScrollBoxList")
    scrollBar = CreateFrame("EventFrame", nil, content, "MinimalScrollBar")
    scrollBar:SetPoint("TOPLEFT", box, "TOPRIGHT", 0, 0)
    scrollBar:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 0, 0)
    -- Same parameters as the native list (Blizzard_ProfessionsRecipeList.lua:16-20, 108-134).
    local view = CreateScrollBoxListTreeListView(10, 5, 5, 0, 5, 1)
    view:SetElementFactory(function(factory, node)
        local data = node:GetData()
        if data.categoryInfo then
            factory(categoryTemplate or "Button", initCategory)
        elseif data.record then
            factory("Button", initRecipe)
        else
            factory("Frame")
        end
    end)
    view:SetElementExtentCalculator(function(_, node)
        local data = node:GetData()
        if data.record then return 20 end
        if data.categoryInfo then return 25 end
        if data.topPadding then return 1 end
        return 10
    end)
    ScrollUtil.InitScrollBoxListWithScrollBar(box, scrollBar, view)

    emptyText = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    emptyText:SetWidth(200)
    emptyText:SetPoint("TOP", box, "TOP", 0, -25)
    emptyText:Hide()

    -- A child of the list: its OnShow and OnHide follow the page.
    driver = CreateFrame("Frame", nil, list)
    driver:SetScript("OnShow", schedule)
    driver:SetScript("OnHide", schedule)

    buildSheet()
end

local function setBoxTop(withNote)
    box:ClearAllPoints()
    if withNote then
        -- Below the note, which takes one or two lines: -41 for one line.
        box:SetPoint("TOPLEFT", noteText, "BOTTOMLEFT", -6, -3)
    else
        box:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -29)
    end
    box:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -16, 1)
end

-- ScrollBoxConstants.DiscardScrollPosition is false: a false or nil flag
-- scrolls back to the top, as the native list does on a new search.
local function setProvider(provider, discard)
    box:SetDataProvider(provider, not discard)
end

local function showEmpty(text)
    emptyText:SetText(text or "")
    emptyText:SetShown(text ~= nil)
end

local function clearList(signature)
    if rendered.signature ~= signature then
        rendered.signature, rendered.childKey, rendered.search = signature, nil, nil
        setProvider(CreateTreeDataProvider(), true)
    end
end

-- Draws the panel. Only CAB frames are written or measured here.
local function renderContent(source, childKey)
    if source ~= "own" or not cache or cache.key ~= childKey then
        setHeaderText(header, L.NATIVE_RECIPES_UNLEARNED, NORMAL_FONT_COLOR)
        noteText:Hide()
        setBoxTop(false)
        clearList("loading")
        showEmpty(L.NATIVE_RECIPES_LOADING)
        return
    end

    local search = readSearch()
    local makeable = nativeFlag("GetOnlyShowMakeableRecipes")
    local skillUpOnly = nativeFlag("GetOnlyShowSkillUpRecipes")
    local slotsFiltered = nativeFlag("AreAnyInventorySlotsFiltered")
    local kept = {}
    if not makeable then
        for _, record in ipairs(cache.records) do
            if matches(record, search, skillUpOnly) then kept[#kept + 1] = record end
        end
    end
    local total = #cache.records
    if search or skillUpOnly or makeable then
        setHeaderText(header, L.NATIVE_RECIPES_UNLEARNED_FILTERED:format(#kept, total), NORMAL_FONT_COLOR)
    else
        setHeaderText(header, L.NATIVE_RECIPES_UNLEARNED_COUNT:format(total), NORMAL_FONT_COLOR)
    end
    -- A partial read is said so while it is read again (ensureData).
    local partial = not cache.complete
    local notes = {}
    if partial then notes[#notes + 1] = L.NATIVE_RECIPES_PARTIAL end
    if slotsFiltered then notes[#notes + 1] = L.NATIVE_RECIPES_SLOT_NOTE end
    noteText:SetText(table.concat(notes, " "))
    noteText:SetShown(#notes > 0)
    setBoxTop(#notes > 0)
    status.shown = #kept

    local signature = table.concat({cacheKey or "", tostring(cache.version), search and search.raw or "",
        tostring(makeable), tostring(skillUpOnly), ns.Locale.GetLocale and ns.Locale.GetLocale() or ""}, "\031")
    if rendered.signature ~= signature then
        local searchText = search and search.raw or ""
        local discard = rendered.childKey ~= childKey or rendered.search ~= searchText
        rendered.signature, rendered.childKey, rendered.search = signature, childKey, searchText
        setProvider(buildProvider(kept, search ~= nil, childKey), discard)
    end

    local empty
    if makeable then empty = L.NATIVE_RECIPES_MAKEABLE
    elseif total == 0 then empty = partial and L.NATIVE_RECIPES_LOADING or L.NATIVE_RECIPES_NONE
    elseif #kept == 0 and search then empty = L.NATIVE_RECIPES_NO_MATCH
    elseif #kept == 0 and skillUpOnly then empty = L.NATIVE_RECIPES_SKILLUP_EMPTY end
    showEmpty(empty)
end

local function hideFeature()
    if overlay then overlay:Hide() end
    closeSheet()
    if tooltipRow and GameTooltip and GameTooltip:IsOwned(tooltipRow) then GameTooltip:Hide() end
    tooltipRow = nil
end

local function showTip(source)
    local saved = settings()
    if not saved or saved.tipShown or source ~= "own" then return end
    saved.tipShown = true
    if ns.Print then ns.Print(L.NATIVE_RECIPES_TIP) end
end

local function flushInner()
    local mode = Filter.GetMode()
    local source = ns.API.ProfessionSourceState()
    local childKey = ns.API.GetProfessionKey()
    if source == "own" then
        -- A tab switch is in progress until the page shows this skill line.
        local info = page.professionInfo
        if type(info) ~= "table" or info.professionID ~= childKey then source = "loading" end
    end
    local active = not failed and not gamepad() and source ~= "external"
    local effective = active and mode or "learned"
    local visible = list:IsVisible()
    status.mode, status.effective, status.source, status.childKey = mode, effective, source, childKey
    status.shown = 0

    if visible and active then showTip(source) end

    if effective == "unlearned" then
        local level = list:GetFrameLevel()
        overlay:SetFrameLevel(level + 50)
        overlayArt:SetFrameLevel(level + 51)
        content:SetFrameLevel(level + 53)
        overlay:Show()
        if visible then
            if source == "own" then ensureData(childKey) end
            renderContent(source, childKey)
            renderSheet(childKey, source)
        end
    else
        hideFeature()
    end
    if refreshTooltip then
        refreshTooltip = nil
        if tooltipRow and tooltipRow.record and tooltipRow:IsVisible() and GameTooltip
            and GameTooltip:IsOwned(tooltipRow) then showRecipeTooltip(tooltipRow) end
    end
end

flush = function()
    scheduled = nil
    if not installed then return end
    local ok = xpcall(flushInner, report)
    if not ok and not failed then
        failed = true
        hideFeature()
    end
end

---------------------------------------------------------------------------
-- Mode changes and the native Filter menu
---------------------------------------------------------------------------

-- Showing or hiding CAB's panel changes nothing native: allowed in combat too.
function Filter.SetMode(mode)
    if type(mode) ~= "string" or not MODES[mode] then return false end
    local saved = settings()
    if not saved then return false end
    if saved.mode == mode then return true end
    saved.mode = mode
    if mode == "unlearned" then kickReread() end
    schedule()
    return true
end

-- The native Reset (X) restores the default filters, CAB's included.
local function onReset()
    Filter.SetMode(DEFAULT_MODE)
end

local function radioLabel(value)
    if value == "learned" then return L.NATIVE_RECIPES_LEARNED end
    -- Only a read for the current skill line, recipes and source is counted.
    local key = ns.API.GetProfessionKey()
    if cache and key and cache.key == key and cacheKey == currentCacheKey(key) and cache.complete then
        -- A list update since the read may have taught a recipe: count after it.
        if recheckSpells then
            recheckSpells = false
            refreshRecords()
        end
        -- The client's list changed since the read: no count until it is read again.
        if cache.inventoryChanged then return L.NATIVE_RECIPES_UNLEARNED end
        return L.NATIVE_RECIPES_UNLEARNED_COUNT:format(#cache.records)
    end
    return L.NATIVE_RECIPES_UNLEARNED
end

local function radioHelp(value)
    if value == "learned" then return L.NATIVE_RECIPES_LEARNED_HELP end
    return L.NATIVE_RECIPES_UNLEARNED_HELP
end

local function modifyMenu(owner, root)
    if not installed or failed or not list or owner ~= list.FilterDropdown then return end
    if gamepad() or ns.API.ProfessionSourceState() == "external" then
        -- No entries: make sure the panel and the sheet agree with the menu.
        schedule()
        return
    end
    if not MenuUtil or type(MenuUtil.CreateTitle) ~= "function" or type(MenuUtil.CreateRadio) ~= "function"
        or type(root) ~= "table" or type(root.Insert) ~= "function" then return end
    local entries = {MenuUtil.CreateTitle(L.NATIVE_RECIPES_FILTER_TITLE)}
    local function isSelected(value) return Filter.GetMode() == value end
    local function setSelected(value)
        Filter.SetMode(value)
        return MenuResponse and MenuResponse.Refresh or nil
    end
    for _, value in ipairs(MODE_ORDER) do
        local label = radioLabel(value)
        local radio = MenuUtil.CreateRadio(label, isSelected, setSelected, value)
        if radio.SetTooltip and GameTooltip_SetTitle and GameTooltip_AddNormalLine then
            radio:SetTooltip(function(tooltip)
                GameTooltip_SetTitle(tooltip, label)
                GameTooltip_AddNormalLine(tooltip, radioHelp(value), true)
            end)
        end
        entries[#entries + 1] = radio
    end
    if type(MenuUtil.CreateDivider) == "function" then entries[#entries + 1] = MenuUtil.CreateDivider() end
    for index, entry in ipairs(entries) do root:Insert(entry, index) end
end

-- Registered while the add-on loads, before Blizzard_Professions can build its
-- menu: ModifyMenu then never calls back or signals the dropdown from CAB code.
if Menu and type(Menu.ModifyMenu) == "function" then
    pcall(Menu.ModifyMenu, "MENU_PROFESSIONS_FILTER", function(owner, root)
        local ok = xpcall(function() modifyMenu(owner, root) end, report)
        if not ok then
            failed = true
            pcall(hideFeature)
        end
    end)
end

---------------------------------------------------------------------------
-- Events and installation
---------------------------------------------------------------------------

local EVENTS = {
    "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE",
    "TRADE_SKILL_DATA_SOURCE_CHANGING", "TRADE_SKILL_DATA_SOURCE_CHANGED",
    "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "SPELL_DATA_LOAD_RESULT",
    "BAG_UPDATE_DELAYED", "GET_ITEM_INFO_RECEIVED",
    "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
}

-- Whether an arriving item is one the sheet shows for this recipe. Without a
-- complete schematic yet, any arrival may help: read again.
local function showsItem(recipeID, itemID)
    local info = recipeID and details[recipeID]
    if not info or itemID == nil or info.outputItemID == itemID then return true end
    for _, reagent in ipairs(info.reagents) do
        if reagent.itemID == itemID then return true end
    end
    return false
end

local function onEvent(_, event, ...)
    if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        local source, functionName = ...
        if not secret(source) and source == addonName then
            lastBlocked = string.format("%s %s (%s)", event, tostring(not secret(functionName) and functionName or "?"),
                Filter.GetMode())
        end
        return
    elseif event == "BAG_UPDATE_DELAYED" then
        -- Counts on the open sheet.
        if sheet and sheet:IsShown() then schedule() end
        return
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- Names and icons of the items the open sheet shows. Hovered rows
        -- redraw themselves through UpdateTooltip.
        local itemID = ...
        if secret(itemID) then itemID = nil end
        if sheet and sheet:IsShown() and showsItem(selectedID, itemID) then schedule() end
        return
    elseif event == "SPELL_DATA_LOAD_RESULT" then
        local spellID, success = ...
        if secret(spellID) or not cache or not cache.pendingNames[spellID] then return end
        local record = cache.byID[spellID]
        local ok, name = pcall(C_Spell and C_Spell.GetSpellName, spellID)
        -- A failed load keeps the name pending: the next read asks again.
        if not success or not record or not ok or type(name) ~= "string" or secret(name) or name == "" then return end
        cache.pendingNames[spellID] = nil
        cache.namesPending = next(cache.pendingNames) ~= nil
        record.name, record.searchKey = name, ns.Locale.SearchText(name)
        cache.version = (cache.version or 0) + 1
    elseif event == "NEW_RECIPE_LEARNED" or event == "SKILL_LINES_CHANGED" then
        learnedEpoch = learnedEpoch + 1
    elseif event == "TRADE_SKILL_LIST_UPDATE" then
        recheckSpells = true
        -- The client may now answer what a partial read missed.
        kickReread()
    elseif event == "TRADE_SKILL_CLOSE" then
        -- Blizzard resets its own selection when the window closes; so does the sheet.
        closeSheet()
        cache, cacheKey, details, retryAt = nil, nil, {}, nil
        sourceEpoch = sourceEpoch + 1
    elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_DATA_SOURCE_CHANGED"
        or event == "TRADE_SKILL_DATA_SOURCE_CHANGING" then
        sourceEpoch = sourceEpoch + 1
    end
    schedule()
end

eventFrame = CreateFrame("Frame")
eventFrame:SetScript("OnEvent", onEvent)
for _, event in ipairs(EVENTS) do pcall(eventFrame.RegisterEvent, eventFrame, event) end

local function installHooks()
    if hooksInstalled then return end
    hooksInstalled = true
    -- Post-hooks only read and schedule (same pattern as NativeUI.lua's form hooks).
    if type(page.Init) == "function" then
        local lastInfo
        hooksecurefunc(page, "Init", function(_, info)
            -- A recipe Blizzard opens (objective tracker, OPEN_RECIPE_RESPONSE) replaces the
            -- sheet, even when it is already the list's selection and SelectRecipe is not
            -- called. Refresh passes the stored professionInfo again: new tables only.
            if type(info) == "table" and info ~= lastInfo then
                local id = info.openRecipeID
                if selectedID and type(id) == "number" and not secret(id) then closeSheet() end
            end
            lastInfo = info
            schedule()
        end)
    end
    if list.SearchBox and list.SearchBox.HookScript then list.SearchBox:HookScript("OnTextChanged", schedule) end
    local reset = list.FilterDropdown and list.FilterDropdown.ResetButton
    if reset and reset.HookScript then reset:HookScript("OnClick", onReset) end
    -- Blizzard calls the page's SelectRecipe only for a new selection: the list
    -- fires OnRecipeSelected when the recipe changes, and the objective
    -- tracker or a new-recipe toast select explicitly. Any such call replaces
    -- the sheet. A rebuild that keeps the same recipe does not call it.
    if type(page.SelectRecipe) == "function" then
        hooksecurefunc(page, "SelectRecipe", function()
            if selectedID then closeSheet() end
        end)
    end
end

function Filter.Install()
    if installed then return true end
    if failed then return false end
    local craftingPage = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local recipeList = craftingPage and craftingPage.RecipeList
    if not recipeList or not recipeList.SearchBox or not recipeList.FilterDropdown
        or type(CreateFrame) ~= "function" or type(hooksecurefunc) ~= "function"
        or type(CreateScrollBoxListTreeListView) ~= "function" or type(CreateTreeDataProvider) ~= "function"
        or not ScrollUtil or type(ScrollUtil.InitScrollBoxListWithScrollBar) ~= "function" then
        return false
    end
    page, list = craftingPage, recipeList
    if not xpcall(build, report) then
        failed = true
        hideFeature()
        return false
    end
    installHooks()
    installed = true
    schedule()
    return true
end

if ns.Locale and ns.Locale.OnChanged then
    ns.Locale.OnChanged(function()
        rendered.signature, refreshTooltip = nil, true
        schedule()
    end)
end

---------------------------------------------------------------------------
-- /cab debug: a read-only probe of what the client lists, in any mode.
---------------------------------------------------------------------------

local function indexComparison(childKey, result)
    local verified = ns.API.GetRecipeIndexBuild and ns.API.GetRecipeIndexBuild()
    local index = ns.RecipeIndex
    if not verified or type(index) ~= "table" or type(index.professions) ~= "table" then return nil end
    local parent = ns.API.GetProfessionParentKey(childKey)
    local ids = index.professions[parent]
    if type(ids) ~= "table" then return nil end
    local listed = {}
    local ok, all = pcall(C_TradeSkillUI.GetAllRecipeIDs)
    if ok and type(all) == "table" then
        for _, id in ipairs(all) do listed[id] = true end
    end
    local missing = 0
    for _, id in ipairs(ids) do
        if not listed[id] and not result.byID[id] and ns.API.IsRecipeSpellKnown(id) == false then
            missing = missing + 1
        end
    end
    return tostring(verified), missing
end

function Filter.DebugLines()
    local lines = {}
    local source = ns.API.ProfessionSourceState()
    local childKey = ns.API.GetProfessionKey()
    local result = source == "own" and childKey and ns.API.ReadUnlearnedRecipes(childKey) or nil
    lines[#lines + 1] = L.DEBUG_NATIVE_RECIPES:format(Filter.GetMode(), tostring(source),
        tostring(childKey), result and result.total or 0, result and result.learned or 0,
        result and result.unlearned or 0, status.shown or 0)
    if result then
        local excluded = result.excluded
        lines[#lines + 1] = L.DEBUG_NATIVE_RECIPES_EXCLUDED:format(excluded.otherLine, excluded.firstRankLearned,
            excluded.knownBySpellbook, excluded.dummy, excluded.recraft, excluded.gathering, excluded.season)
        if not result.complete then lines[#lines + 1] = L.DEBUG_NATIVE_RECIPES_PARTIAL end
        local withSource, types, typeList = 0, {}, {}
        for _, record in ipairs(result.records) do
            local info = ns.API.ReadUnlearnedRecipeDetails(record.recipeID)
            if info.sourceText then withSource = withSource + 1 end
            local key = record.sourceType and tostring(record.sourceType) or "nil"
            if not types[key] then types[key] = 0; typeList[#typeList + 1] = key end
            types[key] = types[key] + 1
        end
        table.sort(typeList)
        for index, key in ipairs(typeList) do typeList[index] = key .. "=" .. types[key] end
        lines[#lines + 1] = L.DEBUG_NATIVE_RECIPES_SOURCES:format(withSource,
            #typeList > 0 and table.concat(typeList, ", ") or "-")
        local indexBuild, missing = indexComparison(childKey, result)
        if indexBuild then lines[#lines + 1] = L.DEBUG_NATIVE_RECIPES_INDEX:format(indexBuild, missing) end
        -- Names with their recipe IDs: two recipes can share a translated name.
        local records, compare = {}, ns.Locale.NameComparator()
        for _, record in ipairs(result.records) do records[#records + 1] = record end
        table.sort(records, function(a, b)
            if a.name ~= b.name then return compare(a.name, b.name) end
            return a.recipeID < b.recipeID
        end)
        local sample = {}
        for index = 1, math.min(DEBUG_SAMPLE, #records) do
            sample[index] = records[index].name .. " (" .. records[index].recipeID .. ")"
        end
        lines[#lines + 1] = L.DEBUG_NATIVE_RECIPES_SAMPLE:format(#sample > 0 and table.concat(sample, ", ") or "-")
    end
    local blocked = lastBlocked or "-"
    if failed then blocked = blocked .. " (error)" end
    lines[#lines + 1] = L.DEBUG_NATIVE_RECIPES_BLOCKED:format(blocked)
    return lines
end
