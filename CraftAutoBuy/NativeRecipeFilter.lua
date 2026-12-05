local addonName, ns = ...
local L = ns.L
local Filter = {}
ns.NativeRecipeFilter = Filter

-- Shows the recipes of the open profession that the character has not learned
-- yet, inside Blizzard's own recipes page. The choice lives in the native
-- Filter menu: All / Learned / Unlearned, Learned by default.
--
-- Camelot removed the native learned/unlearned filters and resets the
-- unlearned flag after every list generation (Blizzard_ProfessionsTemplates/
-- Camelot/Blizzard_Professions.lua:1-25). CAB never calls a filter setter,
-- never writes to Blizzard's list, selection or schematic, and draws the
-- unlearned recipes in frames it owns:
-- - Unlearned: an opaque panel covers the native rows. Nothing native changes.
-- - All: a section below a shorter native list. Its single native write is the
--   BOTTOMLEFT anchor of RecipeList, made out of combat, as the last statement
--   of a deferred flush, then followed by a settle window (see applyGeometry).

local MODES = {all = true, learned = true, unlearned = true}
local MODE_ORDER = {"all", "learned", "unlearned"}
local DEFAULT_MODE = "learned"
local SECTION_EXPANDED, SECTION_COLLAPSED, SECTION_GAP = 200, 30, 2
local SETTLE_TIMEOUT = .5
local RETRY_DELAYS = {.2, .5, 1, 1, 1, 1, 1, 1}
local CATEGORY_TEMPLATE = "ProfessionsRecipeListCategoryTemplate"
local BACKGROUND_ATLAS = "Professions-background-summarylist"
local MAX_TOOLTIP_REAGENTS = 8
local DEBUG_SAMPLE = 5

local page, list
local overlay, overlayArt, section, content, header, closeButton, box, scrollBar, emptyText, noteText
local eventFrame, driver
local installed, hooksInstalled, failed, reported
local scheduled, flushPending
local settling, settleToken, settleStarted
local cache, cacheKey, attempts, retryAt = nil, nil, 0, nil
local recheckSpells
local learnedEpoch, sourceEpoch = 0, 0
local details = {}
local sessionCollapsed = {}
local rendered = {}
local layout = {applied = 0}
local pendingMode
local lastBlocked
local status = {}
local tooltipRow, refreshTooltip, unsupportedNoticed

local function inCombat()
    if ns.InCombat and ns.InCombat() then return true end
    return InCombatLockdown and InCombatLockdown() and true or false
end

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
    if type(saved.mode) ~= "string" or not MODES[saved.mode] then saved.mode = DEFAULT_MODE end
    if type(saved.sectionCollapsed) ~= "boolean" then saved.sectionCollapsed = false end
    if type(saved.tipShown) ~= "boolean" then saved.tipShown = false end
end

function Filter.GetMode()
    local saved = settings()
    local mode = saved and saved.mode
    return type(mode) == "string" and MODES[mode] and mode or DEFAULT_MODE
end

function Filter.IsSettling()
    return settling == true
end

-- True while the unlearned panel covers the native rows.
function Filter.CoversNativeList()
    return overlay ~= nil and overlay:IsShown()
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
-- next frame. Hooks, events, menu responders and clicks never touch native
-- geometry themselves.
---------------------------------------------------------------------------

local flush

local function onUpdate()
    local time = now()
    if settling and time - (settleStarted or time) >= SETTLE_TIMEOUT then
        settling, settleToken = false, nil
        flushPending = true
    end
    if retryAt and time >= retryAt then
        retryAt = nil
        flushPending = true
    end
    if flushPending and not settling then
        flushPending = nil
        flush()
    end
    if not (flushPending or settling or retryAt) and eventFrame then eventFrame:SetScript("OnUpdate", nil) end
end

local function wakeDriver()
    if eventFrame and (flushPending or settling or retryAt) then eventFrame:SetScript("OnUpdate", onUpdate) end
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

local function endSettle(token)
    if settleToken ~= token then return end
    settling, settleToken = false, nil
    schedule()
end

-- ScrollBox measurement APIs can dispatch OnSizeChanged synchronously
-- (Blizzard_SharedXML/Shared/Scroll/ScrollBox.lua:119-128, 155-158). That
-- handler re-initializes the native rows; inside CAB's execution their click
-- closures would be rebuilt tainted. After an anchor change, CAB therefore
-- measures nothing native until the engine has laid the page out itself.
local function beginSettle()
    local token = {}
    settling, settleToken, settleStarted = true, token, now()
    wakeDriver()
    if C_Timer and type(C_Timer.After) == "function" then
        pcall(C_Timer.After, 0, function()
            if settleToken ~= token then return end
            if not pcall(C_Timer.After, 0, function() endSettle(token) end) then endSettle(token) end
        end)
    end
end

---------------------------------------------------------------------------
-- Native geometry (All mode only)
---------------------------------------------------------------------------

local function bottomLeftAnchor()
    for index = 1, list:GetNumPoints() do
        local point, relative, relativePoint, x, y = list:GetPoint(index)
        if point == "BOTTOMLEFT" then return relative, relativePoint, x, y end
    end
end

local function markUnsupported()
    layout.unsupported = true
    if not unsupportedNoticed then
        unsupportedNoticed = true
        if ns.Print then ns.Print(L.NATIVE_RECIPES_LAYOUT_UNSUPPORTED) end
    end
end

-- GetNumPoints and GetPoint read anchor definitions and resolve no rectangle.
local function readAnchor()
    local relative, relativePoint, x, y = bottomLeftAnchor()
    if type(relative) ~= "table" or type(relativePoint) ~= "string"
        or type(x) ~= "number" or type(y) ~= "number" or secret(x) or secret(y) then
        return nil
    end
    return relative, relativePoint, x, y
end

-- True when the list is no longer where CAB's last change put it.
local function anchorMoved()
    local saved = layout.saved
    local relative, relativePoint, x, y = readAnchor()
    return not relative or relative ~= saved.relative or relativePoint ~= saved.relativePoint
        or math.abs(x - saved.x) > .5 or math.abs(y - (saved.y + layout.applied)) > .5
end

local function applyGeometry(height)
    local relative, relativePoint, x, y = readAnchor()
    if not relative then
        markUnsupported()
        return
    end
    local saved = layout.saved
    if not saved then
        if layout.applied ~= 0 then markUnsupported(); return end
        saved = {relative = relative, relativePoint = relativePoint, x = x, y = y}
        layout.saved = saved
    elseif anchorMoved() then
        -- Another add-on moved the list since CAB's last change. Leave it alone.
        markUnsupported()
        return
    end
    list:SetPoint("BOTTOMLEFT", saved.relative, saved.relativePoint, saved.x, saved.y + height)
    layout.applied = height
    beginSettle()
end

local function desiredHeight(mode, source)
    -- Once another add-on owns the anchor, CAB never writes it again.
    if layout.unsupported then return layout.applied end
    if failed or gamepad() or source == "external" or mode ~= "all" then return 0 end
    -- Keep the layout while a profession loads or the window is closed, so
    -- switching profession tabs does not move the list back and forth.
    if source ~= "own" then return layout.applied end
    local saved = settings()
    return saved and saved.sectionCollapsed and SECTION_COLLAPSED or SECTION_EXPANDED
end

---------------------------------------------------------------------------
-- Data
---------------------------------------------------------------------------

local function currentCacheKey(childKey)
    return table.concat({tostring(childKey), tostring(ns.API.ProfessionSourceCounter()),
        tostring(sourceEpoch), tostring(learnedEpoch)}, ":")
end

local function dropKnownRecipes()
    local kept, changed = {}, false
    for _, record in ipairs(cache.records) do
        if ns.API.IsRecipeSpellKnown(record.recipeID) == true then
            cache.byID[record.recipeID], changed = nil, true
        else
            kept[#kept + 1] = record
        end
    end
    if changed then
        cache.records, cache.unlearned = kept, #kept
        cache.version = (cache.version or 0) + 1
    end
end

local function ensureData(childKey)
    local key = currentCacheKey(childKey)
    if key ~= cacheKey then
        cache, cacheKey, attempts, retryAt, details = nil, key, 0, nil, {}
        recheckSpells = false
    end
    if cache and cache.complete then
        -- After a craft, only a newly learned spell can change the list.
        if recheckSpells then
            recheckSpells = false
            dropKnownRecipes()
        end
        return
    end
    if retryAt or attempts > #RETRY_DELAYS then return end
    attempts = attempts + 1
    local result = ns.API.ReadUnlearnedRecipes(childKey)
    if result then
        result.version = (cache and cache.version or 0) + 1
        cache, recheckSpells = result, false
    end
    if (not result or not result.complete) and attempts <= #RETRY_DELAYS then
        retryAt = now() + RETRY_DELAYS[attempts]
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

local function showRecipeTooltip(row)
    local record = row.record
    if not record or not GameTooltip then return end
    tooltipRow = row
    local info = details[record.recipeID]
    if not info then
        info = ns.API.ReadUnlearnedRecipeDetails(record.recipeID)
        details[record.recipeID] = info
    end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    local shown = false
    if info.outputItemID and GameTooltip.SetRecipeResultItem then
        shown = pcall(GameTooltip.SetRecipeResultItem, GameTooltip, record.recipeID)
    end
    if not shown and GameTooltip.SetSpellByID then
        shown = pcall(GameTooltip.SetSpellByID, GameTooltip, record.recipeID)
    end
    if not shown or GameTooltip:NumLines() == 0 then
        GameTooltip:SetText(record.name, colorRGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1))
    end
    local nr, ng, nb = colorRGB(NORMAL_FONT_COLOR, 1, .82, 0)
    local gr, gg, gb = colorRGB(GRAY_FONT_COLOR, .5, .5, .5)
    local hr, hg, hb = colorRGB(HIGHLIGHT_FONT_COLOR, 1, 1, 1)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L.NATIVE_RECIPES_TOOLTIP_TITLE, nr, ng, nb)
    if info.sourceText then
        GameTooltip:AddLine(info.sourceText, hr, hg, hb, true)
    else
        GameTooltip:AddLine(L.NATIVE_RECIPES_SOURCE_UNKNOWN, gr, gg, gb, true)
    end
    if record.disabledReason then
        local rr, rg, rb = colorRGB(RED_FONT_COLOR, 1, .1, .1)
        GameTooltip:AddLine(record.disabledReason, rr, rg, rb, true)
    end
    if #info.reagents > 0 then
        GameTooltip:AddLine(L.NATIVE_RECIPES_REAGENTS, nr, ng, nb)
        for index = 1, math.min(#info.reagents, MAX_TOOLTIP_REAGENTS) do
            local reagent = info.reagents[index]
            GameTooltip:AddLine(L.NATIVE_RECIPES_REAGENT_LINE:format(reagent.quantity, ns.ItemName(reagent.itemID)), hr, hg, hb)
        end
    end
    GameTooltip:AddLine(L.NATIVE_RECIPES_LINK_HINT, gr, gg, gb, true)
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

-- Shift-click links the recipe, like Blizzard's own link button. A plain
-- click does nothing: an unlearned recipe cannot be selected or crafted.
local function onRowClick(row)
    local record = row.record
    local linking
    if type(IsModifiedClick) == "function" then linking = IsModifiedClick("CHATLINK")
    else linking = IsShiftKeyDown and IsShiftKeyDown() end
    if not record or not linking or not C_TradeSkillUI then return end
    local ok, link = pcall(C_TradeSkillUI.GetRecipeLink, record.recipeID)
    if not ok or type(link) ~= "string" or secret(link) or link == "" then return end
    if ChatFrameUtil and type(ChatFrameUtil.InsertLink) == "function" then
        pcall(ChatFrameUtil.InsertLink, link)
    elseif type(ChatEdit_InsertLink) == "function" then
        pcall(ChatEdit_InsertLink, link)
    end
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
    local hover = row:CreateTexture(nil, "HIGHLIGHT")
    if not pcall(hover.SetAtlas, hover, "Professions_Recipe_Hover", true) then hover:SetAllPoints(row) end
    hover:SetAlpha(.5)
    hover:SetPoint("CENTER", row, "CENTER", 0, -1)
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

local function onHeaderClick()
    if not section or content:GetParent() ~= section then return end
    local saved = settings()
    if not saved or inCombat() then return end
    saved.sectionCollapsed = not saved.sectionCollapsed
    schedule()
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

    section = CreateFrame("Frame", "CraftAutoBuyUnlearnedSection", list)
    section:Hide()
    section:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 0, -SECTION_GAP)
    section:SetPoint("TOPRIGHT", list, "BOTTOMRIGHT", 0, -SECTION_GAP)
    section:SetHeight(SECTION_EXPANDED - SECTION_GAP)
    section:EnableMouse(true)
    local sectionArt = section:CreateTexture(nil, "BACKGROUND")
    if not pcall(sectionArt.SetAtlas, sectionArt, BACKGROUND_ATLAS) then sectionArt:SetColorTexture(.05, .05, .05, 1) end
    sectionArt:SetAllPoints(section)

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
    header:SetScript("OnClick", onHeaderClick)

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
    -- Some translations need a second line in the 280 px list.
    noteText:SetWordWrap(true)
    noteText:SetMaxLines(2)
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
end

local function placeContent(container)
    if content:GetParent() ~= container then
        content:SetParent(container)
        content:ClearAllPoints()
        content:SetAllPoints(container)
    end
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

-- Draws the shared content in its current container. Only CAB frames are
-- written or measured here.
local function renderContent(mode, source, childKey, inSection)
    local saved = settings()
    local collapsed = inSection and saved and saved.sectionCollapsed or false
    if header.GetCollapseButton and header:GetCollapseButton() then
        local collapse = header:GetCollapseButton()
        collapse:SetShown(inSection)
        if inSection and header.UpdateCollapsedState then header:UpdateCollapsedState(collapsed) end
    end
    closeButton:SetShown(not inSection)
    if header.SetTooltipText then
        header:SetTooltipText(inSection and (inCombat() and L.NATIVE_RECIPES_AFTER_COMBAT
            or L.NATIVE_RECIPES_SECTION_TOGGLE) or nil)
    end
    box:SetShown(not collapsed)
    scrollBar:SetShown(not collapsed)

    -- The section can outlive the feature until combat ends.
    if mode ~= "all" and mode ~= "unlearned" then
        setHeaderText(header, L.NATIVE_RECIPES_UNLEARNED, NORMAL_FONT_COLOR)
        noteText:Hide()
        setBoxTop(false)
        clearList("inactive")
        showEmpty(not collapsed and (source == "external" and L.NATIVE_RECIPES_OWN_ONLY
            or L.NATIVE_RECIPES_AFTER_COMBAT) or nil)
        return
    end
    if source ~= "own" or not cache or cache.key ~= childKey then
        setHeaderText(header, L.NATIVE_RECIPES_UNLEARNED, NORMAL_FONT_COLOR)
        noteText:Hide()
        setBoxTop(false)
        clearList("loading")
        showEmpty(not collapsed and L.NATIVE_RECIPES_LOADING or nil)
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
    noteText:SetText(L.NATIVE_RECIPES_SLOT_NOTE)
    noteText:SetShown(slotsFiltered and not collapsed)
    setBoxTop(slotsFiltered)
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
    elseif total == 0 then empty = L.NATIVE_RECIPES_NONE
    elseif #kept == 0 and search then empty = L.NATIVE_RECIPES_NO_MATCH
    elseif #kept == 0 and skillUpOnly then empty = L.NATIVE_RECIPES_SKILLUP_EMPTY end
    showEmpty(not collapsed and empty or nil)
end

local function hideFeature()
    if overlay then overlay:Hide() end
    if section then section:Hide() end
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
    if pendingMode and not inCombat() then
        local saved = settings()
        if saved then saved.mode = pendingMode end
        pendingMode, mode = nil, Filter.GetMode()
    end
    local source = ns.API.ProfessionSourceState()
    local childKey = ns.API.GetProfessionKey()
    if source == "own" then
        -- A tab switch is in progress until the page shows this skill line.
        local info = page.professionInfo
        if type(info) ~= "table" or info.professionID ~= childKey then source = "loading" end
    end
    local padMode = gamepad()
    local active = not failed and not padMode and source ~= "external"
    local effective = active and mode or "learned"
    -- Another add-on may move the list while CAB's layout is in place.
    if layout.saved and layout.applied > 0 and not layout.unsupported and anchorMoved() then
        markUnsupported()
    end
    if effective == "all" and layout.unsupported then effective = "learned" end
    local desired = desiredHeight(mode, source)
    local combat = inCombat()
    local applying = desired ~= layout.applied and not combat
    local visible = list:IsVisible()
    status.mode, status.effective, status.source, status.childKey = mode, effective, source, childKey
    status.shown = 0

    if visible and active then showTip(source) end

    -- A geometry change hides CAB's content for this flush: nothing measures
    -- CAB frames anchored to the list in the same execution as SetPoint.
    local showOverlay = effective == "unlearned" and not applying
    local showSection = layout.applied > 0 and not applying and not layout.unsupported
    if showOverlay then
        local level = list:GetFrameLevel()
        overlay:SetFrameLevel(level + 50)
        overlayArt:SetFrameLevel(level + 51)
        placeContent(overlay)
        content:SetFrameLevel(level + 53)
        overlay:Show()
        section:Hide()
    elseif showSection then
        section:SetFrameLevel(list:GetFrameLevel() + 2)
        section:SetHeight(layout.applied - SECTION_GAP)
        placeContent(section)
        content:SetFrameLevel(section:GetFrameLevel() + 1)
        section:Show()
        overlay:Hide()
    else
        hideFeature()
    end

    if visible and (showOverlay or showSection) then
        if source == "own" and (effective == "all" or effective == "unlearned") then ensureData(childKey) end
        renderContent(effective, source, childKey, showSection)
    end
    if refreshTooltip then
        refreshTooltip = nil
        if tooltipRow and tooltipRow.record and tooltipRow:IsVisible() and GameTooltip
            and GameTooltip:IsOwned(tooltipRow) then showRecipeTooltip(tooltipRow) end
    end

    -- Last statement: the only native write of the feature.
    if desired ~= layout.applied then
        layout.pending = combat or nil
        if not combat then applyGeometry(desired) end
    else
        layout.pending = nil
    end
end

flush = function()
    scheduled = nil
    if not installed then return end
    if settling then return end -- endSettle schedules the next flush
    local ok = xpcall(flushInner, report)
    if not ok and not failed then
        failed = true
        hideFeature()
        schedule() -- gives the native list its height back, out of combat
    end
end

---------------------------------------------------------------------------
-- Mode changes and the native Filter menu
---------------------------------------------------------------------------

local function canSelect(value)
    local current = Filter.GetMode()
    if value == current then return true end
    if value == "all" and layout.unsupported then return false end
    -- Entering or leaving All changes the native layout: never in combat.
    if (value == "all" or current == "all") and inCombat() then return false end
    return true
end

function Filter.SetMode(mode)
    if type(mode) ~= "string" or not MODES[mode] then return false end
    local saved = settings()
    if not saved then return false end
    if saved.mode == mode then return true end
    if not canSelect(mode) then return false end
    saved.mode, pendingMode = mode, nil
    schedule()
    return true
end

-- The native Reset (X) restores the default filters, CAB's included.
local function onReset()
    if Filter.GetMode() == DEFAULT_MODE then return end
    if not Filter.SetMode(DEFAULT_MODE) then pendingMode = DEFAULT_MODE end
    schedule()
end

local function radioLabel(value)
    if value == "all" then return L.NATIVE_RECIPES_ALL end
    if value == "learned" then return L.NATIVE_RECIPES_LEARNED end
    -- Only a read for the current skill line, recipes and source is counted.
    local key = ns.API.GetProfessionKey()
    if cache and key and cache.key == key and cacheKey == currentCacheKey(key) then
        return L.NATIVE_RECIPES_UNLEARNED_COUNT:format(#cache.records)
    end
    return L.NATIVE_RECIPES_UNLEARNED
end

local RADIO_HELP = {
    all = "NATIVE_RECIPES_ALL_HELP",
    learned = "NATIVE_RECIPES_LEARNED_HELP",
    unlearned = "NATIVE_RECIPES_UNLEARNED_HELP",
}

local function modifyMenu(owner, root)
    if not installed or failed or not list or owner ~= list.FilterDropdown then return end
    if gamepad() or ns.API.ProfessionSourceState() == "external" then return end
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
        if radio.SetEnabled then radio:SetEnabled(function() return canSelect(value) end) end
        if radio.SetTooltip and GameTooltip_SetTitle and GameTooltip_AddNormalLine then
            radio:SetTooltip(function(tooltip)
                GameTooltip_SetTitle(tooltip, label)
                GameTooltip_AddNormalLine(tooltip, L[RADIO_HELP[value]], true)
                if value == "all" and layout.unsupported then
                    GameTooltip_AddNormalLine(tooltip, L.NATIVE_RECIPES_LAYOUT_UNSUPPORTED, true)
                elseif not canSelect(value) then
                    GameTooltip_AddNormalLine(tooltip, L.NATIVE_RECIPES_AFTER_COMBAT, true)
                end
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
        if not ok then failed = true end
    end)
end

---------------------------------------------------------------------------
-- Events and installation
---------------------------------------------------------------------------

local EVENTS = {
    "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE",
    "TRADE_SKILL_DATA_SOURCE_CHANGING", "TRADE_SKILL_DATA_SOURCE_CHANGED",
    "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "SPELL_DATA_LOAD_RESULT",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
}

local function onEvent(_, event, ...)
    if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
        local source, functionName = ...
        if not secret(source) and source == addonName then
            lastBlocked = string.format("%s %s (%s, %d)", event, tostring(not secret(functionName) and functionName or "?"),
                Filter.GetMode(), layout.applied)
        end
        return
    elseif event == "SPELL_DATA_LOAD_RESULT" then
        local spellID, success = ...
        if secret(spellID) or not cache or not cache.pendingNames[spellID] then return end
        cache.pendingNames[spellID] = nil
        local record = cache.byID[spellID]
        local ok, name = pcall(C_Spell and C_Spell.GetSpellName, spellID)
        if not success or not record or not ok or type(name) ~= "string" or secret(name) or name == "" then return end
        record.name, record.searchKey = name, ns.Locale.SearchText(name)
        cache.version = (cache.version or 0) + 1
    elseif event == "NEW_RECIPE_LEARNED" or event == "SKILL_LINES_CHANGED" then
        learnedEpoch = learnedEpoch + 1
    elseif event == "TRADE_SKILL_LIST_UPDATE" then
        recheckSpells = true
    elseif event == "TRADE_SKILL_CLOSE" then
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
    if type(page.Init) == "function" then hooksecurefunc(page, "Init", function() schedule() end) end
    if list.SearchBox and list.SearchBox.HookScript then list.SearchBox:HookScript("OnTextChanged", schedule) end
    local reset = list.FilterDropdown and list.FilterDropdown.ResetButton
    if reset and reset.HookScript then reset:HookScript("OnClick", onReset) end
end

function Filter.Install()
    if installed then return true end
    if failed then return false end
    local craftingPage = ProfessionsFrame and ProfessionsFrame.CraftingPage
    local recipeList = craftingPage and craftingPage.RecipeList
    if not recipeList or not recipeList.SearchBox or not recipeList.FilterDropdown
        or type(CreateFrame) ~= "function" or type(hooksecurefunc) ~= "function"
        or type(CreateScrollBoxListTreeListView) ~= "function" or type(CreateTreeDataProvider) ~= "function"
        or not ScrollUtil or type(ScrollUtil.InitScrollBoxListWithScrollBar) ~= "function"
        or type(recipeList.GetNumPoints) ~= "function" then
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
        if not listed[id] and not result.byID[id] and ns.API.IsRecipeSpellKnown(id) == false then missing = missing + 1 end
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
            excluded.knownBySpellbook, excluded.dummy, excluded.recraft, excluded.gathering)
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
        local names, compare = {}, ns.Locale.NameComparator()
        for _, record in ipairs(result.records) do names[#names + 1] = record.name end
        table.sort(names, compare)
        local sample = {}
        for index = 1, math.min(DEBUG_SAMPLE, #names) do sample[index] = names[index] end
        lines[#lines + 1] = L.DEBUG_NATIVE_RECIPES_SAMPLE:format(#sample > 0 and table.concat(sample, ", ") or "-")
    end
    local layoutText = tostring(layout.applied)
    if layout.unsupported then layoutText = layoutText .. " (unsupported)"
    elseif layout.pending then layoutText = layoutText .. " (pending)" end
    if failed then layoutText = layoutText .. " (error)" end
    lines[#lines + 1] = L.DEBUG_NATIVE_RECIPES_LAYOUT:format(layoutText, tostring(settling == true), lastBlocked or "-")
    return lines
end
