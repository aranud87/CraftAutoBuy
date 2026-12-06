-- Usage: lua5.1 run.lua <addon dir>
local dir = arg[1]
local H = dofile(arg[0]:gsub("run%.lua$", "wow_stubs.lua"))
local ns = {}
local function load(file)
    local chunk = assert(loadfile(dir .. "/" .. file))
    chunk("CraftAutoBuy", ns)
end
load("Localization.lua")
for _, code in ipairs({"enUS", "enGB", "frFR", "deDE", "itIT", "esES", "esMX", "ptBR", "ruRU", "koKR", "zhCN", "zhTW"}) do
    load("Locales/" .. code .. ".lua")
end
load("RecipeIndex.lua")
load("API.lua")
local printed = {}
ns.Print = function(m) table.insert(printed, m); print("PRINT: " .. m) end
ns.InCombat = function() return H.combat end
ns.IsProfessionClosed = function() return false end
ns.ItemName = function(id) return "Item" .. id end
ns.Sidebar = {IsGamepadMode = function() return H.gamepad end}
ns.NativeUI = {FormatSources = function(bank, vendor) return "bank=" .. tostring(bank) .. "\nvendor=" .. tostring(vendor) end}
ns.Merchant = {GetReagentSourceStock = function(id) return id == 2589 or nil end}
load("NativeRecipeFilter.lua")
local L, Filter = ns.L, ns.NativeRecipeFilter

local failures = 0
local function check(cond, msg)
    if cond then print("ok   " .. msg) else failures = failures + 1; print("FAIL " .. msg) end
end

-- Data: skill line 2485 (classic alchemy), root 171.
H.categories = {
    [10] = {name = "Potions", uiOrder = 2, parentCategoryID = 1},
    [11] = {name = "Élixirs", uiOrder = 1, parentCategoryID = 1},
    [1] = {name = "Alchimie", uiOrder = 0},
}
local function recipe(id, fields) H.recipes[id] = fields end
recipe(100, {name = "Potion de soins mineure", learned = true, categoryID = 10, difficulty = 0, maxTrivialLevel = 55, itemLevel = 5})
recipe(101, {name = "Potion de mana", learned = false, categoryID = 10, difficulty = 1, maxTrivialLevel = 100, itemLevel = 20, canSkillUp = true, relativeDifficulty = 0, source = "Formateur"})
recipe(102, {name = "Élixir de force", learned = false, categoryID = 11, difficulty = 1, maxTrivialLevel = 80, itemLevel = 15})
recipe(103, {name = "Élixir d'acier", learned = false, categoryID = 11, difficulty = 2, maxTrivialLevel = 90, itemLevel = 30, disabled = true, disabledReason = "Requiert 150"})
recipe(104, {name = "Recette autre ligne", learned = false, categoryID = 10, line = 9999})
recipe(105, {name = "Rang 1 appris", learned = true, categoryID = 10})
recipe(106, {name = "Rang 2", learned = false, categoryID = 10, previousRecipeID = 105})
recipe(107, {name = "Chaîne R1", learned = false, categoryID = 10})
recipe(108, {name = "Chaîne R2", learned = false, categoryID = 10, previousRecipeID = 107})
recipe(109, {name = "Factice", learned = false, categoryID = 10, isDummyRecipe = true})
recipe(110, {name = "Connu du grimoire", learned = false, categoryID = 10})
recipe(111, {name = "Sans catégorie", learned = false, categoryID = 999})
H.categories[2592] = {name = "SAISON DE LA DÉCOUVERTE", uiOrder = 9999}
recipe(112, {name = "Flacon de folie", learned = false, categoryID = 2592})
H.spellsKnown[110] = true

-- API reader
local result = ns.API.ReadUnlearnedRecipes(2485)
check(result and result.complete and result.categoriesPending == true,
    "read is complete; the unknown category 999 is read again later")
check(result.unlearned == 5, "five unlearned kept (101,102,103,107,111): " .. tostring(result.unlearned))
check(result.byID[107] and not result.byID[108], "rank chain folded to its first rank")
check(result.excluded.otherLine == 1 and result.excluded.firstRankLearned == 1 and result.excluded.dummy == 1
    and result.excluded.knownBySpellbook == 1 and result.excluded.season == 1, "exclusions counted, Season of Discovery included")
check(not result.byID[112] and not result.categories[2592], "Season of Discovery recipe and category left out")
check(result.learned == 2, "two learned")
local det = ns.API.ReadUnlearnedRecipeDetails(101)
check(det.sourceText == "Formateur" and det.outputItemID == 1101 and #det.reagents == 1 and det.reagents[1].quantity == 2,
    "details: source, output and basic reagent")
check(ns.API.ProfessionSourceState() == "own", "source own")

-- Saved settings
CraftAutoBuyDB = {recipeFilter = {mode = 42, sectionCollapsed = "x"}}
Filter.LoadSettings()
check(CraftAutoBuyDB.recipeFilter.mode == "learned" and CraftAutoBuyDB.recipeFilter.sectionCollapsed == nil,
    "damaged settings repaired; default learned")
CraftAutoBuyDB.recipeFilter.mode = "all"
Filter.LoadSettings()
check(CraftAutoBuyDB.recipeFilter.mode == "learned", "alpha 'all' mode falls back to learned")

-- Install
H.makePage()
local page, list = ProfessionsFrame.CraftingPage, ProfessionsFrame.CraftingPage.RecipeList
H.log = {}
H.measured = 0
check(Filter.Install(), "install")
H.frames(3)
check(not CraftAutoBuyUnlearnedOverlay:IsShown() and CraftAutoBuyUnlearnedSection == nil, "learned: nothing shown, no section")
check(#H.log == 0, "learned: no native write")
check(printed[#printed] == L.NATIVE_RECIPES_TIP, "one-time tip printed")

-- Menu
local root = H.openMenu(list.FilterDropdown)
check(root.items[1].kind == "title" and root.items[2].data == "learned" and root.items[3].data == "unlearned"
    and root.items[4].kind == "divider" and root.items[5].text == "skillup",
    "menu: title, two radios and divider first")
check(root.items[2].isSelected("learned") and not root.items[3].isSelected("unlearned"), "menu: learned selected")
local other = H.openMenu({})
check(#other.items == 2, "menu: other owners untouched")

-- Unlearned
check(root.items[3].setSelected("unlearned") == MenuResponse.Refresh, "radio returns Refresh")
H.frames(2)
local overlay = CraftAutoBuyUnlearnedOverlay
check(overlay:IsShown(), "unlearned: overlay shown")
check(Filter.CoversNativeList(), "unlearned: covers native list")
check(overlay:GetFrameLevel() == list:GetFrameLevel() + 50, "overlay above native rows")
local content = CraftAutoBuyUnlearnedContent
local header
for _, child in ipairs(content.children) do if child.template == "ProfessionsRecipeListCategoryTemplate" then header = child break end end
check(header and header.Text:GetText() == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(5), "header count: " .. tostring(header and header.Text:GetText()))
check(not header.CollapseButton.shown, "header has no collapse button")
local box
for _, child in ipairs(content.children) do if child.dp then box = child end end
check(box, "scroll box found")
local order = {}
local function walk(node, depth)
    for _, n in ipairs(node.nodes) do
        local d = n:GetData()
        if d.categoryInfo then table.insert(order, string.rep(" ", depth) .. "[" .. d.categoryInfo.name .. "]")
        elseif d.record then table.insert(order, string.rep(" ", depth) .. d.record.name) end
        walk(n, depth + 1)
    end
end
walk(box.dp:GetRootNode(), 0)
print(table.concat(order, " | "))
check(order[1] == "[Élixirs]" and order[4] == "[Potions]" and order[#order - 1] == "[" .. L.CATALOG_UNCATEGORIZED .. "]",
    "categories ordered by uiOrder, uncategorized last")
check(order[2] == " Élixir de force" and order[3] == " Élixir d'acier", "recipes ordered by difficulty")

-- Row behaviour
local row
local function findRow(node)
    for _, n in ipairs(node.nodes) do
        if n.data.record and n.data.record.recipeID == 101 then row = n.frame end
        findRow(n)
    end
end
findRow(box.dp:GetRootNode())
check(row and row.Label:GetText() == "Potion de mana", "row label")
row.scripts.OnEnter(row)
local tip = table.concat(GameTooltip.lines, "\n")
check(tip:find("Formateur", 1, true) and tip:find(L.NATIVE_RECIPES_TOOLTIP_TITLE, 1, true)
    and tip:find("2 × Item2589", 1, true), "tooltip has source, title and reagents")
row.scripts.OnLeave(row)
H.shift = true; row.scripts.OnClick(row); H.shift = false
check(H.linked == "|Hrecipe:101|h[r]|h", "shift-click links")
local sheet = CraftAutoBuyUnlearnedSheet
check(sheet and not sheet:IsShown(), "shift-click does not open the sheet")

-- Recipe sheet
H.bags[2589], H.bank[2589] = 1, 3
row.scripts.OnClick(row); H.frames(2)
check(sheet:IsShown(), "click opens the sheet")
check(sheet:GetFrameLevel() >= page:GetFrameLevel() + 20 and sheet:GetFrameStrata() == "MEDIUM", "sheet above the schematic")
-- Another add-on's line over the schematic (Auctionator's cost and profit, for example).
local addonLine = CreateFrame("Frame", "OtherAddonCraftingInfo", page.SchematicForm)
addonLine:SetFrameLevel(900)
Filter.RefreshSheet(); H.frames(2)
check(sheet:GetFrameLevel() == 920 and sheet:GetFrameStrata() == "MEDIUM", "sheet above another add-on's frame level: " .. sheet:GetFrameLevel())
addonLine:SetFrameStrata("HIGH"); addonLine:SetFrameLevel(12)
Filter.RefreshSheet(); H.frames(2)
check(sheet:GetFrameStrata() == "HIGH" and sheet:GetFrameLevel() == 32, "sheet follows another add-on's strata")
local windowLine = CreateFrame("Frame", nil, ProfessionsFrame)
windowLine:SetFrameStrata("HIGH"); windowLine:SetFrameLevel(50)
Filter.RefreshSheet(); H.frames(2)
check(sheet:GetFrameLevel() == 70, "sheet above add-on frames on the window")
windowLine:Hide(); addonLine:Hide()
Filter.RefreshSheet(); H.frames(2)
check(sheet:GetFrameStrata() == "MEDIUM", "hidden add-on frames are ignored")
local anchored = CreateFrame("Frame", nil, UIParent)
anchored:SetPoint("TOPLEFT", page.SchematicForm, "BOTTOMLEFT", 0, 0)
anchored:SetFrameStrata("DIALOG"); anchored:SetFrameLevel(3)
local docked = CreateFrame("Frame", nil, UIParent)
docked:SetPoint("TOPLEFT", ProfessionsFrame, "TOPRIGHT", 0, 0)
docked:SetFrameStrata("FULLSCREEN")
Filter.RefreshSheet(); H.frames(2)
check(sheet:GetFrameStrata() == "DIALOG" and sheet:GetFrameLevel() == 23, "sheet above add-on frames anchored to the schematic")
anchored:Hide()
Filter.RefreshSheet(); H.frames(2)
check(sheet:GetFrameStrata() == "MEDIUM", "frames docked to the window are not followed")
local rankBar = CreateFrame("Frame", nil, page); rankBar:SetFrameStrata("HIGH"); page.RankBar = rankBar
Filter.RefreshSheet(); H.frames(2)
check(sheet:GetFrameStrata() == "MEDIUM", "Blizzard's rank bar is not followed")
check(row.Selected.shown, "clicked row marked selected")
local function sheetTexts()
    local texts = {}
    local function collect(region)
        if region.kind == "FontString" and region.shown and region.text and region.text ~= "" then texts[#texts + 1] = region.text end
        for _, child in ipairs(region.children) do if child.shown then collect(child) end end
    end
    collect(sheet)
    return table.concat(texts, " | ")
end
local shownText = sheetTexts()
print("SHEET: " .. shownText)
check(shownText:find("Potion de mana", 1, true) and shownText:find(L.NATIVE_RECIPES_TOOLTIP_TITLE, 1, true),
    "sheet: name and status")
check(shownText:find("1 / 2 Item2589", 1, true) and shownText:find("bank=3   vendor=true", 1, true),
    "sheet: reagent count and sources")
check(shownText:find(L.NATIVE_RECIPES_SHEET_SOURCE, 1, true) and shownText:find("Formateur", 1, true), "sheet: source text")
check(shownText:find("Item1101", 1, true), "sheet: output item")
check(#H.log == 0, "sheet: no native write")
-- Bags change: counts follow.
H.bags[2589] = 2
local eventFrameEarly
for _, f in ipairs(H.allFrames) do if f.events and f.events.BAG_UPDATE_DELAYED and f.scripts.OnEvent then eventFrameEarly = f end end
eventFrameEarly.scripts.OnEvent(eventFrameEarly, "BAG_UPDATE_DELAYED"); H.frames(2)
check(sheetTexts():find("2 / 2 Item2589", 1, true), "sheet: counts refresh after bag update")
-- A recipe Blizzard selects replaces the sheet.
-- Blizzard calls SelectRecipe only for a new selection: any call closes the
-- sheet, even before CAB has seen a first native selection.
page:SelectRecipe({recipeID = 105})
row = nil; findRow(box.dp:GetRootNode())
check(not sheet:IsShown() and not row.Selected.shown, "native selection closes the sheet")
-- Close button
row.scripts.OnClick(row); H.frames(2)
check(sheet:IsShown(), "sheet reopened")
-- Objective tracker opening the recipe already selected natively: Init only.
local stored = page.professionInfo
page:Init(stored)
check(sheet:IsShown(), "refresh with the stored profession info keeps the sheet")
page:Init({professionID = 2485, openRecipeID = 105})
check(not sheet:IsShown(), "a recipe opened by Blizzard closes the sheet")
row.scripts.OnClick(row); H.frames(2)
-- Merchant or bank change: ns.Refresh reaches the open sheet.
ns.Merchant.GetReagentSourceStock = function(id) return id == 2589 and "here" or nil end
Filter.RefreshSheet(); H.frames(2)
check(sheetTexts():find("vendor=here", 1, true), "sheet follows CAB refreshes")
local sheetClose
for _, child in ipairs(sheet.children) do if child.scripts.OnClick and child.scripts.OnEnter and not child.Icon then sheetClose = child end end
sheetClose.scripts.OnClick(sheetClose); H.frames(2)
check(not sheet:IsShown(), "sheet close button")
row.scripts.OnClick(row); H.frames(2)

-- Search
list.SearchBox:SetSearch("elixir")
H.frames(2)
check(box.retain == false, "new search scrolls back to the top: " .. tostring(box.retain))
check(header.Text:GetText() == L.NATIVE_RECIPES_UNLEARNED_FILTERED:format(2, 5), "search filters accent-insensitively: " .. header.Text:GetText())
list.SearchBox:SetSearch("~15")
H.frames(2)
check(header.Text:GetText() == L.NATIVE_RECIPES_UNLEARNED_FILTERED:format(1, 5), "item level search")
list.SearchBox:SetSearch("")
H.makeable = true; H.frames(2)
local empty
for _, child in ipairs(content.children) do if child.kind == "FontString" and child.text == L.NATIVE_RECIPES_MAKEABLE then empty = child end end
check(empty and empty.shown, "makeable filter explains empty list")
H.makeable = false
-- Slot note: wraps and pushes the list down.
H.slots = true; Filter.Refresh(); H.frames(2)
local note
for _, child in ipairs(content.children) do if child.kind == "FontString" and child.text == L.NATIVE_RECIPES_SLOT_NOTE then note = child end end
check(note and note.shown and box.points[1][2] == note, "slot note shown, list anchored below it")
H.slots = false; Filter.Refresh(); H.frames(2)
check(not note.shown and box.points[1][2] == content, "slot note hidden, list back under the header")

-- Closing the professions window closes the sheet, as Blizzard resets its selection.
local closeFrame
for _, f in ipairs(H.allFrames) do if f.events and f.events.TRADE_SKILL_CLOSE and f.scripts.OnEvent then closeFrame = f end end
row = nil; findRow(box.dp:GetRootNode())
row.scripts.OnClick(row); H.frames(2)
check(sheet:IsShown() and row.Selected.shown, "sheet open before closing the window")
closeFrame.scripts.OnEvent(closeFrame, "TRADE_SKILL_CLOSE")
check(not sheet:IsShown() and not row.Selected.shown, "window close closes the sheet")
closeFrame.scripts.OnEvent(closeFrame, "TRADE_SKILL_SHOW"); H.frames(3)
check(not sheet:IsShown(), "reopening shows the native schematic")
row = nil; findRow(box.dp:GetRootNode())
row.scripts.OnClick(row); H.frames(2)
check(sheet:IsShown(), "sheet available again after reopening")

-- Combat: the panel is CAB's own, so switching works in combat too.
H.combat = true
check(sheet:IsShown(), "sheet open before leaving unlearned")
check(Filter.SetMode("learned"), "combat: leaving unlearned allowed")
H.frames(2)
check(not overlay:IsShown(), "combat: overlay hidden")
check(not sheet:IsShown(), "leaving unlearned closes the sheet")
check(Filter.SetMode("unlearned"), "combat: entering unlearned allowed")
H.frames(2)
check(overlay:IsShown(), "combat: overlay shown")
H.combat = false

-- Native Reset (X)
list.FilterDropdown.ResetButton.scripts.OnClick()
H.frames(2)
check(Filter.GetMode() == "learned" and not overlay:IsShown(), "reset returns to learned")

-- The event frame has no parent; find it by its OnEvent script.
local eventFrame
for _, f in ipairs(H.allFrames) do if f.events and f.events.TRADE_SKILL_SHOW and f.scripts.OnEvent then eventFrame = f end end
check(H.openMenu(list.FilterDropdown).items[3].text == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(5), "menu shows a current count")
eventFrame.scripts.OnEvent(eventFrame, "NEW_RECIPE_LEARNED", 999)
H.frames(2)
check(H.openMenu(list.FilterDropdown).items[3].text == L.NATIVE_RECIPES_UNLEARNED, "menu drops a stale count in learned mode")

-- External source
Filter.SetMode("unlearned"); H.frames(3)
check(overlay:IsShown(), "unlearned again")
H.linked_source = true
eventFrame.scripts.OnEvent(eventFrame, "TRADE_SKILL_DATA_SOURCE_CHANGED")
H.frames(3)
check(not overlay:IsShown(), "linked profession: native list shown")
check(#H.openMenu(list.FilterDropdown).items == 2, "linked profession: no menu entries")
H.linked_source = false
eventFrame.scripts.OnEvent(eventFrame, "TRADE_SKILL_DATA_SOURCE_CHANGED")
H.frames(3)
check(overlay:IsShown(), "own profession: panel back")

-- Gamepad
H.gamepad = true; Filter.Refresh(); H.frames(2)
check(not overlay:IsShown(), "gamepad: feature off")
H.gamepad = false; Filter.Refresh(); H.frames(3)
check(overlay:IsShown(), "gamepad off: panel back")

-- Learning a recipe
H.recipes[102].learned = true
eventFrame.scripts.OnEvent(eventFrame, "NEW_RECIPE_LEARNED", 102)
H.frames(3)
check(header.Text:GetText() == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(4), "learned recipe leaves the list: " .. header.Text:GetText())
check(box.retain == true, "same search keeps the scroll position")
H.spellsKnown[101] = true
eventFrame.scripts.OnEvent(eventFrame, "TRADE_SKILL_LIST_UPDATE")
H.frames(2)
check(header.Text:GetText() == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(3), "spellbook recheck after list update")

-- Language change
ns.Locale.SetLocale("deDE")
H.frames(2)
check(header.Text:GetText() == "Nicht erlernt (3)", "language change redraws: " .. header.Text:GetText())
ns.Locale.SetLocale("frFR")
H.frames(2)

-- Debug
local debugLines = Filter.DebugLines()
for _, line in ipairs(debugLines) do print("DEBUG: " .. line) end
check(debugLines[#debugLines] == L.DEBUG_NATIVE_RECIPES_BLOCKED:format("-"), "debug: last blocked action line")

-- Close button
local closeButton
for _, child in ipairs(header.children or {}) do if child.scripts and child.scripts.OnClick then closeButton = child end end
check(closeButton, "close button found")
closeButton.scripts.OnClick(closeButton); H.frames(2)
check(Filter.GetMode() == "learned" and not overlay:IsShown(), "close button returns to learned")

check(#H.log == 0, "the native list is never written")
check(H.measured == 0, "no native measurement by the filter")

-- Counter-audit scenarios (Codex, 039db58)
local function rowFor(recipeID)
    local found
    local function walkRows(node)
        for _, n in ipairs(node.nodes) do
            if n.data.record and n.data.record.recipeID == recipeID then found = n.frame end
            walkRows(n)
        end
    end
    walkRows(box.dp:GetRootNode())
    return found
end
local function fire(event, ...) eventFrame.scripts.OnEvent(eventFrame, event, ...) end
local function wait(seconds) H.time = H.time + seconds; H.frames(2) end
Filter.SetMode("unlearned"); H.frames(3)
local function headerCount() return header.Text:GetText() end
local before = headerCount()
check(before == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(3), "scenario start: three unlearned: " .. before)

-- 1. A recipe the client cannot read yet comes back without a profession change.
H.recipes[120] = {name = "Elixir tardif", learned = false, categoryID = 11, difficulty = 1, maxTrivialLevel = 50, itemLevel = 10}
H.unreadable = {[120] = true}
fire("SKILL_LINES_CHANGED"); H.frames(3)
check(headerCount() == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(3), "partial read: readable recipes shown")
local partialNote
for _, child in ipairs(content.children) do
    if child.kind == "FontString" and type(child.text) == "string" and child.text:find(L.NATIVE_RECIPES_PARTIAL, 1, true) then partialNote = child end
end
check(partialNote and partialNote.shown, "partial read: the panel says the list is incomplete")
for _ = 1, 9 do wait(1.1) end
check(headerCount() == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(3), "partial read: still three while unreadable")
H.unreadable = nil
fire("TRADE_SKILL_LIST_UPDATE"); H.frames(3)
check(headerCount() == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(4), "partial read: a list update brings it back: " .. headerCount())
check(not partialNote.shown, "partial read: note gone once complete")
-- Same, with no event at all: the slower retries find it.
H.recipes[121] = {name = "Elixir tres tardif", learned = false, categoryID = 11, difficulty = 1, maxTrivialLevel = 50, itemLevel = 10}
H.unreadable = {[121] = true}
fire("SKILL_LINES_CHANGED"); H.frames(3)
for _ = 1, 9 do wait(1.1) end
H.unreadable = nil
wait(5.1)
check(headerCount() == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(5), "partial read: late retry without event: " .. headerCount())
-- Leaving and coming back to Unlearned also reads again.
H.recipes[122] = {name = "Elixir du retour", learned = false, categoryID = 11, difficulty = 1, maxTrivialLevel = 50, itemLevel = 10}
H.unreadable = {[122] = true}
fire("SKILL_LINES_CHANGED"); H.frames(3)
for _ = 1, 40 do wait(5.1) end
H.unreadable = nil
Filter.SetMode("learned"); H.frames(2); Filter.SetMode("unlearned"); H.frames(3)
check(headerCount() == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(6), "partial read: Learned then Unlearned reads again: " .. headerCount())
-- Every record unreadable: loading, not "no recipe".
H.unreadable = {}
for id in pairs(H.recipes) do H.unreadable[id] = true end
fire("SKILL_LINES_CHANGED"); H.frames(3)
local emptyShown
for _, child in ipairs(content.children) do if child.kind == "FontString" and child.shown and child.text == L.NATIVE_RECIPES_NONE then emptyShown = true end end
check(not emptyShown, "all records unreadable: never 'no unlearned recipe'")
H.unreadable = nil
fire("TRADE_SKILL_LIST_UPDATE"); H.frames(3)

-- 2. A sheet opened before its schematic exists fills in once it arrives.
H.noSchematic = {[120] = true}
local lateRow = rowFor(120)
check(lateRow, "row for the late recipe")
lateRow.scripts.OnEnter(lateRow); lateRow.scripts.OnLeave(lateRow)
lateRow.scripts.OnClick(lateRow); H.frames(2)
check(sheet:IsShown() and not sheetTexts():find("Item1120", 1, true), "sheet without schematic: no output yet")
H.noSchematic = nil
H.frames(3)
check(sheetTexts():find("Item1120", 1, true) and sheetTexts():find("Item2589", 1, true),
    "sheet without schematic: output and reagents once it arrives")
-- An unreadable bag count is "?", not 0.
local itemCount = C_Item.GetItemCount
C_Item.GetItemCount = function() return nil end
Filter.RefreshSheet(); H.frames(2)
check(sheetTexts():find("? / 2 Item2589", 1, true), "unreadable bag count shown as ?")
C_Item.GetItemCount = itemCount

-- 3. While the source changes, the previous sheet waits hidden.
H.changing = true
fire("TRADE_SKILL_DATA_SOURCE_CHANGING"); H.frames(2)
check(not sheet:IsShown(), "source changing: sheet hidden")
H.changing = false
fire("TRADE_SKILL_DATA_SOURCE_CHANGED"); H.frames(3)
check(sheet:IsShown(), "same profession back: sheet shown again")

-- 4. Gamepad: a menu opened without entries also hides the panel and sheet.
H.gamepad = true
local padMenu = H.openMenu(list.FilterDropdown)
H.frames(2)
check(#padMenu.items == 2 and not overlay:IsShown() and not sheet:IsShown(), "gamepad: menu, panel and sheet agree")
H.gamepad = false; Filter.Refresh(); H.frames(3)

-- 5. Learned mode: a recipe learned through the spellbook leaves the count.
local count = #ns.API.ReadUnlearnedRecipes(2485).records
Filter.SetMode("learned"); H.frames(2)
H.spellsKnown[122] = true
fire("TRADE_SKILL_LIST_UPDATE"); H.frames(2)
check(H.openMenu(list.FilterDropdown).items[3].text == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(count - 1),
    "learned mode: count after a spellbook change")
Filter.SetMode("unlearned"); H.frames(3)

-- 6. Skill-up colour follows the skill without a new read.
H.skillup = true; H.frames(1); Filter.Refresh(); H.frames(2)
local skillBefore = headerCount()
H.recipes[120].canSkillUp, H.recipes[120].relativeDifficulty = true, 0
fire("TRADE_SKILL_LIST_UPDATE"); H.frames(3)
check(headerCount() ~= skillBefore and rowFor(120) ~= nil, "skill-up filter follows a list update: " .. headerCount())
H.skillup = false; Filter.Refresh(); H.frames(2)

-- 7. A failed name load keeps the name pending.
H.spellNames = {}
H.recipes[123] = {learned = false, categoryID = 11, difficulty = 1, maxTrivialLevel = 50, itemLevel = 10}
fire("SKILL_LINES_CHANGED"); H.frames(3)
check(rowFor(123) and rowFor(123).Label:GetText() == L.RECIPE_FALLBACK:format(123), "name not loaded: fallback")
fire("SPELL_DATA_LOAD_RESULT", 123, false); H.frames(2)
H.spellNames[123] = "Potion nommee"
fire("SPELL_DATA_LOAD_RESULT", 123, true); H.frames(2)
check(rowFor(123).Label:GetText() == "Potion nommee", "name arrives after a failed load")

-- 9. Review of 69e8aa9: tooltips, layers, item events, slow retries.
-- A setter with nothing to show hides the tooltip; the fallback owns it again.
H.tooltipFails = true
local tipRow = rowFor(120)
tipRow.scripts.OnEnter(tipRow)
check(GameTooltip.owner == tipRow and GameTooltip.shown and table.concat(GameTooltip.lines, "|"):find(L.NATIVE_RECIPES_TOOLTIP_TITLE, 1, true),
    "failed result tooltip: spell fallback shown with CAB lines")
tipRow.scripts.OnLeave(tipRow)
H.tooltipFails = false
-- A rebuilt tooltip gets CAB's lines back through UpdateTooltip.
tipRow.scripts.OnEnter(tipRow)
GameTooltip.lines = {"item for 120"}
tipRow:UpdateTooltip()
check(table.concat(GameTooltip.lines, "|"):find(L.NATIVE_RECIPES_TOOLTIP_TITLE, 1, true) ~= nil, "UpdateTooltip redraws CAB lines")
tipRow.scripts.OnLeave(tipRow)
-- A sheet reagent whose item tooltip fails still shows its name.
tipRow.scripts.OnClick(tipRow); H.frames(2)
local reagentRow
for _, child in ipairs(sheet.children) do if child.itemID == 2589 then reagentRow = child end end
H.tooltipFails = true
reagentRow.scripts.OnEnter(reagentRow)
check(GameTooltip.owner == reagentRow and GameTooltip.lines[1] == "Item2589", "failed item tooltip: name fallback shown")
reagentRow.scripts.OnLeave(reagentRow)
H.tooltipFails = false
-- Tooltips and menus never set the sheet's layer.
local passing = CreateFrame("Frame", nil, page); passing:SetFrameStrata("TOOLTIP")
Filter.RefreshSheet(); H.frames(2)
check(sheet:GetFrameStrata() == "MEDIUM", "a tooltip strata is not followed")
passing:Hide()
-- Item data for items the sheet does not show schedules nothing.
H.frames(2)
local queued = #H.timers
fire("GET_ITEM_INFO_RECEIVED", 999999)
check(#H.timers == queued, "unrelated item data: no render")
fire("GET_ITEM_INFO_RECEIVED", 2589)
check(#H.timers == queued + 1, "a reagent's item data: one render")
H.frames(2)
-- After the two-minute retries, reads continue every 30 s while shown.
H.recipes[124] = {name = "Elixir patient", learned = false, categoryID = 11, difficulty = 1, maxTrivialLevel = 50, itemLevel = 10}
H.unreadable = {[124] = true}
fire("SKILL_LINES_CHANGED"); H.frames(3)
for _ = 1, 9 do wait(1.1) end
for _ = 1, 25 do wait(5.1) end
H.unreadable = nil
wait(30.1)
check(rowFor(124) ~= nil, "slow retries find a recipe after two minutes")

-- 10. Verification of 0aaf19a.
-- A recipe ID added to the client's list without a new source is read.
local reads = 0
local readUnlearned = ns.API.ReadUnlearnedRecipes
ns.API.ReadUnlearnedRecipes = function(...) reads = reads + 1; return readUnlearned(...) end
-- Codex's case needs a fully complete read: give category 999 a name first.
H.categories[999] = {name = "Divers", uiOrder = 50}
fire("SKILL_LINES_CHANGED"); H.frames(3)
for _ = 1, 3 do wait(1.1) end
local shownBefore = #ns.API.ReadUnlearnedRecipes(2485).records
H.recipes[125] = {name = "Elixir ajoute", learned = false, categoryID = 11, difficulty = 1, maxTrivialLevel = 50, itemLevel = 10}
fire("TRADE_SKILL_LIST_UPDATE"); H.frames(3)
check(rowFor(125) ~= nil and headerCount() == L.NATIVE_RECIPES_UNLEARNED_COUNT:format(shownBefore + 1),
    "a recipe ID added without a source change is shown: " .. headerCount())
-- Learned mode: no stale count while the list changed.
Filter.SetMode("learned"); H.frames(2)
H.recipes[126] = {name = "Elixir ajoute bis", learned = false, categoryID = 11, difficulty = 1, maxTrivialLevel = 50, itemLevel = 10}
fire("TRADE_SKILL_LIST_UPDATE"); H.frames(2)
check(H.openMenu(list.FilterDropdown).items[3].text == L.NATIVE_RECIPES_UNLEARNED, "learned mode: no count after the list changed")
Filter.SetMode("unlearned"); H.frames(3)
check(rowFor(126) ~= nil, "the added recipe appears when Unlearned opens")
-- Pending categories only: list updates do not read everything again.
-- (Let the quick timed retries pass first: the next one is 5 s away.)
H.categories[999] = nil
fire("SKILL_LINES_CHANGED"); H.frames(3)
for _ = 1, 9 do wait(1.1) end
local readsBefore = reads
for _ = 1, 5 do fire("TRADE_SKILL_LIST_UPDATE"); H.frames(3) end
check(reads == readsBefore, "list updates with only a category pending: no full read (" .. (reads - readsBefore) .. ")")
-- A state that cannot be read on the update: on a settled cache, the record
-- and the open sheet stay as they were, and only the state is asked again.
H.categories[999] = {name = "Divers", uiOrder = 50}
fire("SKILL_LINES_CHANGED"); H.frames(3)
for _ = 1, 9 do wait(1.1) end
local stateRow = rowFor(125)
stateRow.scripts.OnClick(stateRow); H.frames(2)
local countBefore, readsAtUpdate = headerCount(), reads
H.unreadable = {[125] = true}
H.recipes[125].canSkillUp, H.recipes[125].relativeDifficulty = true, 0
fire("TRADE_SKILL_LIST_UPDATE"); H.frames(1)
check(headerCount() == countBefore and rowFor(125) ~= nil and sheet:IsShown() and reads == readsAtUpdate,
    "failed state read on a settled cache: list, sheet and reads unchanged")
H.unreadable = nil
H.frames(3)
H.skillup = true; Filter.Refresh(); H.frames(2)
check(rowFor(125) ~= nil and reads == readsAtUpdate, "the state is read again later, without a full read")
H.skillup = false; Filter.Refresh(); H.frames(2)
ns.API.ReadUnlearnedRecipes = readUnlearned
-- A source text arriving after the schematic shows on the sheet.
local sourceRow = rowFor(126)
sourceRow.scripts.OnClick(sourceRow); H.frames(2)
check(not sheetTexts():find(L.NATIVE_RECIPES_SHEET_SOURCE, 1, true), "no source yet")
H.recipes[126].source = "Maitre tardif"
Filter.RefreshSheet(); H.frames(2)
check(sheetTexts():find("Maitre tardif", 1, true) ~= nil, "a late source text is shown")
-- A reagent tooltip that started on the fallback name redraws itself.
local reagentLine
for _, child in ipairs(sheet.children) do if child.itemID == 2589 then reagentLine = child end end
H.tooltipFails = true
reagentLine.scripts.OnEnter(reagentLine)
H.tooltipFails = false
reagentLine:UpdateTooltip()
check(GameTooltip.owner == reagentLine and GameTooltip.lines[1] == "item 2589", "reagent tooltip redraws once item data exists")
reagentLine.scripts.OnLeave(reagentLine)

-- 8. /cab debug: recipe IDs in the sample, partial reads flagged.
local sampleLine
for _, line in ipairs(Filter.DebugLines()) do if line:find("%(%d+%)") then sampleLine = line end end
check(sampleLine ~= nil, "debug sample shows recipe IDs")
H.unreadable = {[121] = true}
local partialLine
for _, line in ipairs(Filter.DebugLines()) do if line == L.DEBUG_NATIVE_RECIPES_PARTIAL then partialLine = true end end
check(partialLine, "debug flags a partial read")
H.unreadable = nil

-- Error containment. The first error turns the feature off for the session,
-- so the menu variant runs in a second process (see the end of this file).
if arg[2] == "menu-error" then
    -- An error while building the menu entries also hides the panel at once.
    local createRadio = MenuUtil.CreateRadio
    MenuUtil.CreateRadio = function() error("menu boom") end
    check(overlay:IsShown(), "menu error: panel shown before")
    H.openMenu(list.FilterDropdown)
    check(H.errors and #H.errors == 1 and not overlay:IsShown() and not sheet:IsShown(),
        "menu error: reported once, panel and sheet hidden")
    MenuUtil.CreateRadio = createRadio
else
    local getText = list.SearchBox.GetText
    list.SearchBox.GetText = function() error("boom") end
    Filter.SetMode("learned"); Filter.SetMode("unlearned"); H.frames(3)
    check(H.errors and #H.errors == 1, "error reported once: " .. table.concat(H.errors or {}, " / "))
    check(not overlay:IsShown(), "error: feature hidden")
    list.SearchBox.GetText = getText
    check(not sheet:IsShown(), "error: sheet hidden too")
    -- Quoted paths and the platform's null device, so this also runs on Windows.
    local interpreter = arg[-1] or "lua5.1"
    local null = package.config:sub(1, 1) == "\\" and "NUL" or "/dev/null"
    local command = string.format('%q %q %q menu-error > %s 2>&1', interpreter, arg[0], dir, null)
    if package.config:sub(1, 1) == "\\" then command = '"' .. command .. '"' end
    local status = os.execute(command)
    check(status == 0 or status == true, "menu error variant passes (" .. arg[0] .. " " .. dir .. " menu-error)")
end

print(failures == 0 and "ALL PASSED" or (failures .. " FAILURE(S)"))
os.exit(failures == 0 and 0 or 1)
