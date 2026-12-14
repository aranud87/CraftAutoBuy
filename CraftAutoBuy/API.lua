local _, ns = ...
local L = ns.L
local API = {}
ns.API = API

-- Signatures verified against Blizzard's WoW Forever (Camelot) UI source.
-- Ordinary item recipes come from the live profession or a scoped passive scan.
local function ordinaryNumber(value)
    return type(value) == "number" and not (issecretvalue and issecretvalue(value))
        and value == value and value > -math.huge and value < math.huge
end

local function positiveInteger(value)
    return ordinaryNumber(value) and value > 0 and value == math.floor(value)
end

local function nonnegativeInteger(value)
    return ordinaryNumber(value) and value >= 0 and value == math.floor(value)
end

local function readableName(name)
    return type(name) == "string" and not (issecretvalue and issecretvalue(name)) and name ~= ""
end

local function call(func, ...)
    if type(func) ~= "function" then return false end
    return pcall(func, ...)
end

-- Client arrays are dense. A hole while data is incomplete must fail the
-- complete read, rather than let ipairs silently omit a recipe or ingredient.
local function arraySize(value)
    if type(value) ~= "table" or (issecretvalue and issecretvalue(value)) then return nil end
    local count = 0
    for index in pairs(value) do
        -- Table keys themselves cannot be secret values.
        if type(index) ~= "number" or index < 1 or index >= math.huge
            or index ~= math.floor(index) then return nil end
        count = count + 1
    end
    for index = 1, count do if value[index] == nil then return nil end end
    return count
end

local craftObserver, craftDispatch
local function observeCraftRejections()
    if craftObserver or type(CreateFrame) ~= "function" then return end
    craftObserver = CreateFrame("Frame")
    for _, event in ipairs({"ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN"}) do
        pcall(craftObserver.RegisterEvent, craftObserver, event)
    end
    craftObserver:SetScript("OnEvent", function(_, event, source, functionName)
        -- These client events are synchronous. Attribute only a CraftRecipe
        -- rejection inside our own dispatch, never an unrelated addon's error.
        if craftDispatch and type(functionName) == "string"
            and not (issecretvalue and issecretvalue(functionName))
            and functionName:find("CraftRecipe", 1, true) then
            craftDispatch.blocked = true
        end
    end)
end

function API.GetForm()
    return ProfessionsFrame and ProfessionsFrame.CraftingPage
        and ProfessionsFrame.CraftingPage.SchematicForm
end

function API.SelectedRecipeID()
    local form = API.GetForm()
    if not form or type(form.GetRecipeInfo) ~= "function" then return nil end
    local ok, info = pcall(form.GetRecipeInfo, form)
    if ok and type(info) == "table" and positiveInteger(info.recipeID) then
        return info.recipeID
    end
end

function API.GetProfessionKey()
    if not C_TradeSkillUI then return nil end
    local ok, info = call(C_TradeSkillUI.GetChildProfessionInfo)
    if ok and type(info) == "table" and positiveInteger(info.professionID) then
        return info.professionID
    end
    ok, info = call(C_TradeSkillUI.GetBaseProfessionInfo)
    if ok and type(info) == "table" and positiveInteger(info.professionID) then
        return info.professionID
    end
end

-- The active recipe skill line can be a child (for example classic alchemy
-- 2485) while GetProfessionInfo and the native tabs identify its parent (171).
-- Keep GetProfessionKey unchanged for recipe membership checks; normalize only
-- when matching known professions, naming them or opening their native window.
function API.GetProfessionParentKey(key)
    if not positiveInteger(key) then return nil end
    if not C_TradeSkillUI then return key end
    local ok, info = call(C_TradeSkillUI.GetChildProfessionInfo)
    if ok and type(info) == "table" and info.professionID == key then
        if positiveInteger(info.parentProfessionID) then return info.parentProfessionID end
        local baseOK, base = call(C_TradeSkillUI.GetBaseProfessionInfo)
        if baseOK and type(base) == "table" and positiveInteger(base.professionID) then
            return base.professionID
        end
    end
    ok, info = call(C_TradeSkillUI.GetProfessionInfoBySkillLineID, key)
    if ok and type(info) == "table" and positiveInteger(info.parentProfessionID) then
        return info.parentProfessionID
    end
    -- An unavailable relation is not evidence that the skill is unknown.
    return key
end

-- Forever's right profession tabs use these global profession indices, followed
-- by the profession spell to exclude skills without a crafting window. The
-- seven return slots may contain holes (for example, no second primary skill).
-- The second result tells cache consumers whether absence is authoritative.
function API.GetProfessions()
    if type(GetProfessions) ~= "function" or type(GetProfessionInfo) ~= "function" then return {}, false end
    local indices = {call(GetProfessions)}
    if not indices[1] then return {}, false end
    local result, seen, complete = {}, {}, true
    local spellBank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
    local canCheckSpell = spellBank ~= nil and C_SpellBook and type(C_SpellBook.GetSpellBookItemInfo) == "function"
        and C_TradeSkillUI and type(C_TradeSkillUI.CanTradeSkillShowCraftingUI) == "function"
    for slot = 2, 8 do
        local index = indices[slot]
        if issecretvalue and issecretvalue(index) then
            complete = false
        elseif index ~= nil then
            local ok, name, texture, _, _, _, spellOffset, key = call(GetProfessionInfo, index)
            if ok and positiveInteger(key) and type(name) == "string"
                and not (issecretvalue and issecretvalue(name)) and name ~= "" then
                local include, openingSpell = true, nil
                if canCheckSpell then
                    if not ordinaryNumber(spellOffset) or spellOffset < 0 or spellOffset ~= math.floor(spellOffset) then
                        include, complete = false, false
                    else
                        local spellOK, spell = call(C_SpellBook.GetSpellBookItemInfo, spellOffset + 1, spellBank)
                        if not spellOK or type(spell) ~= "table" or (issecretvalue and issecretvalue(spell))
                            or not positiveInteger(spell.spellID) then
                            include, complete = false, false
                        else
                            local showOK, canShow = call(C_TradeSkillUI.CanTradeSkillShowCraftingUI, spell.spellID)
                            if not showOK or (issecretvalue and issecretvalue(canShow)) or type(canShow) ~= "boolean" then
                                include, complete = false, false
                            else
                                include = canShow
                                if canShow then openingSpell = spell.spellID end
                            end
                        end
                    end
                end
                if include and not seen[key] then
                    result[#result + 1] = {key = key, name = name, icon = texture, spellID = openingSpell}
                    seen[key] = true
                end
            else
                complete = false
            end
        end
    end
    return result, complete
end

-- Resolve the learned profession's own grimoire spell. The normal out-of-combat
-- action template may cast it; this lookup never opens a source or casts a spell.
function API.GetProfessionOpenSpell(key)
    if not positiveInteger(key) then return nil, L.PROFESSION_OPEN_FAILED end
    local parentKey = API.GetProfessionParentKey(key)
    for _, profession in ipairs(API.GetProfessions()) do
        if profession.key == key or profession.key == parentKey then
            if positiveInteger(profession.spellID) then return profession.spellID end
            return nil, L.CATALOG_VERIFY_HELP
        end
    end
    return nil, L.CATALOG_VERIFY_HELP
end

function API.ProfessionName(key)
    local parentKey = API.GetProfessionParentKey(key)
    for _, profession in ipairs(API.GetProfessions()) do
        if profession.key == key or profession.key == parentKey then return profession.name end
    end
    if positiveInteger(key) and C_TradeSkillUI then
        local ok, info = call(C_TradeSkillUI.GetProfessionInfoBySkillLineID, key)
        if ok and type(info) == "table" then
            local name = info.professionName or info.parentProfessionName
            if type(name) == "string" and name ~= "" then return name end
        end
    end
    return L.PROFESSION_FALLBACK:format(tostring(key))
end

-- Legacy Lua callers cannot use the Blizzard-only OpenTradeSkill route on
-- Forever. Profession buttons use their native spell action instead.
function API.OpenProfession(key)
    if not positiveInteger(key) then return false, L.PROFESSION_OPEN_FAILED end
    if InCombatLockdown and InCombatLockdown() then return false, L.PROFESSION_OPEN_COMBAT end
    if not C_TradeSkillUI then
        return false, L.PROFESSION_API_UNAVAILABLE
    end
    local parentKey = API.GetProfessionParentKey(key)
    local professions, complete = API.GetProfessions()
    if complete then
        local known = false
        for _, profession in ipairs(professions) do if profession.key == parentKey then known = true; break end end
        if not known then return false, L.PROFESSION_NOT_KNOWN end
    end
    return false, L.CATALOG_VERIFY_HELP
end

function API.IsOwnProfession()
    if not C_TradeSkillUI then return false, L.PROFESSION_API_UNAVAILABLE end
    for _, name in ipairs({"IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting"}) do
        if C_TradeSkillUI[name] then
            local ok, external = call(C_TradeSkillUI[name])
            if not ok or external then return false, L.OPEN_OWN_PROFESSION end
        end
    end
    if C_TradeSkillUI.IsDataSourceChanging then
        local ok, changing = call(C_TradeSkillUI.IsDataSourceChanging)
        if not ok or changing then return false, L.LOADING_RECIPES end
    end
    if C_TradeSkillUI.IsTradeSkillReady then
        local ok, ready = call(C_TradeSkillUI.IsTradeSkillReady)
        if not ok or not ready then return false, L.OPEN_PROFESSION_WAIT end
    end
    if not API.GetProfessionKey() then return false, L.OPEN_PROFESSION end
    return true
end

local function unsupported(recipe, reason)
    recipe.supported = false
    recipe.reason = reason
    return recipe
end

local function ordinaryBoolean(value)
    return type(value) == "boolean" and not (issecretvalue and issecretvalue(value))
end

local metadataContextToken = {}

-- This snapshot belongs to one synchronous metadata pass. Keep no global
-- context: opening another profession must be reflected by the next pass.
function API.BeginRecipeMetadataRead()
    local context = {token = metadataContextToken, source = C_TradeSkillUI, categories = {}}
    if not C_TradeSkillUI then return context end
    for _, name in ipairs({"IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting"}) do
        if C_TradeSkillUI[name] then
            local ok, external = call(C_TradeSkillUI[name])
            if not ok or not ordinaryBoolean(external) or external then return context end
        end
    end
    context.available = true
    context.own = API.IsOwnProfession() and not (ns.IsProfessionClosed and ns.IsProfessionClosed())
    if context.own then context.professionKey = API.GetProfessionKey() end
    return context
end

-- Optional metadata is read independently of schematics. A cold recipe-info
-- result is contextual (including false learned/favorite/skill-up fields), so
-- only the current, ready, personal profession can authoritatively clear it.
-- A positive native favorite is useful even before its profession is opened.
function API.GetRecipeMetadata(recipeID, professionKey, suppliedInfo, context)
    local metadata = {}
    if not positiveInteger(recipeID) or not C_TradeSkillUI then return metadata end
    if type(context) ~= "table" or context.token ~= metadataContextToken or context.source ~= C_TradeSkillUI then
        context = API.BeginRecipeMetadataRead()
    end
    if not context.available then return metadata end
    local scoped = context.own and context.professionKey == professionKey
    local info = suppliedInfo
    if not info and scoped then
        local ok, value = call(C_TradeSkillUI.GetRecipeInfo, recipeID)
        if ok and type(value) == "table" and not (issecretvalue and issecretvalue(value)) then info = value end
    end
    scoped = scoped and type(info) == "table" and not (issecretvalue and issecretvalue(info))
        and ordinaryBoolean(info.learned) and info.learned
        and (info.recipeID == nil or positiveInteger(info.recipeID) and info.recipeID == recipeID)
    if scoped and C_TradeSkillUI.IsRecipeInSkillLine then
        local ok, belongs = call(C_TradeSkillUI.IsRecipeInSkillLine, recipeID, professionKey)
        scoped = ok and ordinaryBoolean(belongs) and belongs
    end
    local ok, favorite = call(C_TradeSkillUI.IsRecipeFavorite, recipeID)
    if ok and ordinaryBoolean(favorite) and (scoped or favorite) then
        metadata.favorite = favorite
    elseif scoped and ordinaryBoolean(info.favorite) then
        metadata.favorite = info.favorite
    end
    if not scoped then return metadata end
    -- A current learned recipe is authoritative even when one optional field
    -- is absent. Consumers must replace this tuple, not keep an old difficulty
    -- beside a newly read canSkillUp flag.
    metadata.progressionRead = true
    if ordinaryBoolean(info.canSkillUp) then metadata.canSkillUp = info.canSkillUp end
    if ordinaryBoolean(info.disabled) and info.disabled then metadata.canSkillUp = false end
    if nonnegativeInteger(info.relativeDifficulty) and info.relativeDifficulty <= 3 then
        metadata.relativeDifficulty = info.relativeDifficulty
    end
    if nonnegativeInteger(info.numSkillUps) then metadata.numSkillUps = info.numSkillUps end
    local categoryID, path, seen = info.categoryID, {}, {}
    while positiveInteger(categoryID) and not seen[categoryID] and #path < 16 do
        seen[categoryID] = true
        local category = context.categories[categoryID]
        if category == nil then
            local categoryOK, value = call(C_TradeSkillUI.GetCategoryInfo, categoryID)
            if categoryOK and type(value) == "table" and not (issecretvalue and issecretvalue(value))
                and type(value.name) == "string" and not (issecretvalue and issecretvalue(value.name))
                and value.name ~= "" then category = value
            else category = false end
            context.categories[categoryID] = category
        end
        if not category then return metadata end
        table.insert(path, 1, {id = categoryID, name = category.name,
            sortIndex = nonnegativeInteger(category.uiOrder) and category.uiOrder or nil})
        local parent = category.parentCategoryID
        if parent == nil or nonnegativeInteger(parent) and parent == 0 then
            metadata.categoryPath = path
            return metadata
        end
        if not positiveInteger(parent) then return metadata end
        categoryID = parent
    end
    return metadata
end

local function readRecipeReagents(recipe, slots)
    local basicType = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic or 1
    local itemSlotType = Enum and Enum.TradeskillSlotDataType and Enum.TradeskillSlotDataType.Reagent or 1
    local byItem = {}
    for _, slot in ipairs(slots) do
        if type(slot) ~= "table" or (issecretvalue and issecretvalue(slot))
            or (issecretvalue and (issecretvalue(slot.required) or (slot.required ~= true and issecretvalue(slot.reagentType))))
            or (slot.required ~= nil and type(slot.required) ~= "boolean") then
            return nil, L.LOADING_REAGENTS
        end
        -- Basic slots are mandatory even when older exports omit the required flag.
        local required = slot.required == true or slot.reagentType == basicType
        if required then
            if issecretvalue and (issecretvalue(slot.dataSlotType) or issecretvalue(slot.variableQuantities)) then
                return nil, L.LOADING_REAGENTS
            end
            if slot.dataSlotType and slot.dataSlotType ~= itemSlotType then
                return unsupported(recipe, L.SPECIAL_REAGENT_UNSUPPORTED)
            end
            local reagentCount = arraySize(slot.reagents)
            if not reagentCount or reagentCount == 0 then
                return nil, L.LOADING_REAGENTS
            end
            local variableCount = 0
            if slot.variableQuantities ~= nil then variableCount = arraySize(slot.variableQuantities) end
            if variableCount == nil then
                return nil, L.LOADING_REAGENT_QUANTITIES
            end
            if reagentCount ~= 1 or variableCount > 0 then
                return unsupported(recipe, L.RECIPE_REQUIRES_REAGENT_CHOICE)
            end
            local reagent = slot.reagents[1]
            if type(reagent) ~= "table" or (issecretvalue and (issecretvalue(reagent) or issecretvalue(reagent.currencyID))) then
                return nil, L.LOADING_REAGENTS
            end
            if not positiveInteger(reagent.itemID) or reagent.currencyID then
                return unsupported(recipe, L.REQUIRED_REAGENT_UNSUPPORTED)
            end
            if not positiveInteger(slot.quantityRequired) or not positiveInteger(slot.dataSlotIndex) then
                return nil, L.LOADING_REAGENT_QUANTITIES
            end
            byItem[reagent.itemID] = (byItem[reagent.itemID] or 0) + slot.quantityRequired
            recipe.craftingReagents[#recipe.craftingReagents + 1] = {
                reagent = {itemID = reagent.itemID},
                dataSlotIndex = slot.dataSlotIndex, quantity = slot.quantityRequired,
            }
        elseif slot.required == nil and slot.reagentType == nil then
            return nil, L.REAGENT_TYPE_UNAVAILABLE
        else
            -- CAB plans the basic recipe. Native crafting must retain the
            -- player's optional allocations for this form.
            recipe.hasOptionalSlots = true
        end
    end
    for itemID, quantity in pairs(byItem) do
        recipe.reagents[#recipe.reagents + 1] = {itemID = itemID, quantity = quantity}
    end
    table.sort(recipe.reagents, function(a, b) return a.itemID < b.itemID end)
    -- An empty or incomplete schematic must never become an unlimited free recipe.
    if #recipe.reagents == 0 then
        return unsupported(recipe, L.RECIPE_NO_VERIFIABLE_REAGENTS)
    end
    return recipe
end

local function readRecipe(recipeID, info, professionKey, suppliedSchematic)
    local recipe = {
        id = recipeID, learned = info.learned,
        name = readableName(info.name) and info.name or ns.Locale.CachedName(nil, "RECIPE_FALLBACK", recipeID),
        reagents = {}, craftingReagents = {}, professionKey = professionKey,
        supported = true, canCreateMultiple = info.canCreateMultiple ~= false,
    }
    -- Optional progression metadata is independent of the item's output yield.
    -- Missing or invalid fields must not make an otherwise valid recipe unusable.
    if type(info.canSkillUp) == "boolean" and not (issecretvalue and issecretvalue(info.canSkillUp)) then
        recipe.canSkillUp = info.canSkillUp
    end
    if type(info.disabled) == "boolean" and not (issecretvalue and issecretvalue(info.disabled)) and info.disabled then
        recipe.canSkillUp = false
    end
    if nonnegativeInteger(info.relativeDifficulty) and info.relativeDifficulty <= 3 then
        recipe.relativeDifficulty = info.relativeDifficulty
    end
    if nonnegativeInteger(info.numSkillUps) then recipe.numSkillUps = info.numSkillUps end
    for field, value in pairs(API.GetRecipeMetadata(recipeID, professionKey, info)) do recipe[field] = value end
    if not info.learned then return unsupported(recipe, L.RECIPE_NOT_LEARNED) end
    if info.isRecraft or info.isDummyRecipe or info.isGatheringRecipe
        or info.isEnchantingRecipe or info.isSalvageRecipe then
        return unsupported(recipe, L.RECIPE_NOT_SIMPLE_ITEM)
    end
    if info.supportsQualities then
        return unsupported(recipe, L.QUALITY_RECIPES_UNSUPPORTED)
    end
    local ok, schematic = true, suppliedSchematic
    if schematic == nil then ok, schematic = call(C_TradeSkillUI.GetRecipeSchematic, recipeID, false) end
    if not ok or type(schematic) ~= "table" or arraySize(schematic.reagentSlotSchematics) == nil then
        return nil, L.LOADING_REAGENTS
    end
    if not readableName(info.name) and readableName(schematic.name) then recipe.name = schematic.name end
    local itemRecipeType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Item or 1
    if schematic.recipeType and schematic.recipeType ~= itemRecipeType then
        return unsupported(recipe, L.RECIPE_NOT_SIMPLE_ITEM)
    end
    recipe.outputItemID = schematic.outputItemID
    if not positiveInteger(recipe.outputItemID) and C_TradeSkillUI.GetRecipeOutputItemData then
        local outputOK, output = call(C_TradeSkillUI.GetRecipeOutputItemData, recipeID)
        if outputOK and type(output) == "table" then recipe.outputItemID = output.itemID end
    end
    if not positiveInteger(recipe.outputItemID) then
        return nil, L.LOADING_OUTPUT
    end
    recipe.outputCount = schematic.quantityMin
    if not positiveInteger(recipe.outputCount) then return nil, L.RECIPE_YIELD_UNAVAILABLE end
    if positiveInteger(schematic.quantityMax) and schematic.quantityMax >= recipe.outputCount then
        recipe.outputCountMax = schematic.quantityMax
    end
    return readRecipeReagents(recipe, schematic.reagentSlotSchematics)
end

function API.GetRecipe(recipeID)
    local own, reason = API.IsOwnProfession()
    if not own then return nil, reason end
    if not positiveInteger(recipeID) then return nil, L.INVALID_RECIPE end
    local key = API.GetProfessionKey()
    if C_TradeSkillUI.IsRecipeInSkillLine then
        local ok, belongs = call(C_TradeSkillUI.IsRecipeInSkillLine, recipeID, key)
        if not ok or type(belongs) ~= "boolean" or (issecretvalue and issecretvalue(belongs)) then return nil, L.LOADING_PROFESSION end
        if not belongs then return nil, L.RECIPE_OTHER_PROFESSION end
    end
    local ok, info = call(C_TradeSkillUI.GetRecipeInfo, recipeID)
    if not ok or type(info) ~= "table" or (issecretvalue and issecretvalue(info))
        or type(info.learned) ~= "boolean" or (issecretvalue and issecretvalue(info.learned)) then return nil, L.LOADING_RECIPE end
    return readRecipe(recipeID, info, key)
end

-- Background discovery still requires every recipe. A fresh action scan can
-- proceed with its selected recipe and planned steps while unrelated records
-- load. Partial scans must not replace the saved profession catalogue.
function API.ScanRecipes(required)
    local own, reason = API.IsOwnProfession()
    if not own then return nil, reason end
    local key = API.GetProfessionKey()
    local ok, ids = call(C_TradeSkillUI.GetAllRecipeIDs)
    local count = ok and arraySize(ids)
    if not count or count == 0 then return nil, L.RECIPES_LOADING end
    local recipes, complete, unreadable = {}, true, {}
    for _, recipeID in ipairs(ids) do
        local infoOK, info = call(C_TradeSkillUI.GetRecipeInfo, recipeID)
        local err
        if not infoOK or type(info) ~= "table" or (issecretvalue and issecretvalue(info))
            or type(info.learned) ~= "boolean" or (issecretvalue and issecretvalue(info.learned)) then
            err = L.RECIPES_LOADING
        elseif info.learned then
            local belongsOK, belongs = true, true
            if C_TradeSkillUI.IsRecipeInSkillLine then
                belongsOK, belongs = call(C_TradeSkillUI.IsRecipeInSkillLine, recipeID, key)
            end
            if not belongsOK or type(belongs) ~= "boolean" or (issecretvalue and issecretvalue(belongs)) then
                err = L.LOADING_PROFESSION
            elseif belongs then
                recipes[recipeID], err = readRecipe(recipeID, info, key)
            end
        end
        if err then
            if not required or required[recipeID] then return nil, err end
            complete, unreadable[recipeID] = false, true
        end
    end
    if key ~= API.GetProfessionKey() or not API.IsOwnProfession() then return nil, L.PROFESSION_CHANGED end
    return recipes, nil, complete, unreadable
end

-- Unlearned recipes come only from the live list of the open profession, so
-- the client's own race, class and faction rules apply. The generated recipe
-- index has none of these rules and is never displayed.
local EXTERNAL_SOURCES = {"IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember",
    "IsNPCCrafting", "IsRuneforging"}

-- "own": the player's own profession is ready. "loading": it is changing or
-- not ready yet. "external": a linked, guild, NPC or runeforging source.
-- "closed": no profession window.
function API.ProfessionSourceState()
    if type(C_TradeSkillUI) ~= "table" then return "closed" end
    if ns.IsProfessionClosed and ns.IsProfessionClosed() then return "closed" end
    for _, name in ipairs(EXTERNAL_SOURCES) do
        if C_TradeSkillUI[name] then
            local ok, external = call(C_TradeSkillUI[name])
            if not ok or (issecretvalue and issecretvalue(external)) or external then return "external" end
        end
    end
    if C_TradeSkillUI.IsDataSourceChanging then
        local ok, changing = call(C_TradeSkillUI.IsDataSourceChanging)
        if not ok or (issecretvalue and issecretvalue(changing)) or changing then return "loading" end
    end
    if C_TradeSkillUI.IsTradeSkillReady then
        local ok, ready = call(C_TradeSkillUI.IsTradeSkillReady)
        if not ok or (issecretvalue and issecretvalue(ready)) or not ready then return "loading" end
    end
    if not API.GetProfessionKey() then return "loading" end
    return "own"
end

-- Bumped by the client each time the data source changes. Nil when unreadable.
function API.ProfessionSourceCounter()
    if not C_TradeSkillUI then return nil end
    local ok, info = call(C_TradeSkillUI.GetChildProfessionInfo)
    if ok and type(info) == "table" and not (issecretvalue and issecretvalue(info))
        and nonnegativeInteger(info.sourceCounter) then
        return info.sourceCounter
    end
    return nil -- One return value even when used as the last argument to tostring.
end

local function readRecipeInfo(recipeID)
    local ok, info = call(C_TradeSkillUI.GetRecipeInfo, recipeID)
    if not ok or type(info) ~= "table" or (issecretvalue and issecretvalue(info))
        or not ordinaryBoolean(info.learned)
        or (info.recipeID ~= nil and info.recipeID ~= recipeID) then return nil end
    return info
end

-- An optional flag is a boolean or absent. Anything else is an incomplete read.
local function optionalFlag(value)
    if value == nil then return true, false end
    if ordinaryBoolean(value) then return true, value end
    return false
end

local function unlearnedCategory(categoryID, cache)
    if not positiveInteger(categoryID) then return nil end
    local category = cache[categoryID]
    if category == nil then
        local ok, value = call(C_TradeSkillUI.GetCategoryInfo, categoryID)
        if ok and type(value) == "table" and not (issecretvalue and issecretvalue(value))
            and readableName(value.name) then
            local parent = value.parentCategoryID
            category = {id = categoryID, name = value.name,
                uiOrder = ordinaryNumber(value.uiOrder) and value.uiOrder or 0,
                parentID = positiveInteger(parent) and parent ~= categoryID and parent or nil}
        else
            category = false
        end
        cache[categoryID] = category
    end
    return category or nil
end

local function recordName(recipeID, info, pendingNames)
    if readableName(info.name) then return info.name end
    local ok, name = call(C_Spell and C_Spell.GetSpellName, recipeID)
    if ok and readableName(name) then return name end
    call(C_Spell and C_Spell.RequestLoadSpellData, recipeID)
    pendingNames[recipeID] = true
    return L.RECIPE_FALLBACK:format(recipeID)
end

-- Reads every unlearned recipe of the child skill line the page shows.
-- Returns a result table, or nil and a reason. A result whose complete field
-- is false missed some records and should be read again shortly.
-- Root categories named "SEASON OF DISCOVERY" in TradeSkillCategory of
-- Forever 1.60.1.71309 (one per profession: 171, 164, 185, 333, 202, 165, 197).
-- The client still lists their Classic Season of Discovery recipes (287
-- SkillLineAbility rows, 285 distinct spells) as unlearned, but Forever does
-- not offer them.
local SEASON_CATEGORIES = {
    [2592] = true, [2593] = true, [2594] = true, [2595] = true, [2596] = true, [2597] = true, [2598] = true,
}

local function seasonalCategory(categoryID, cache)
    local id, guard = categoryID, 0
    while positiveInteger(id) and guard < 16 do
        if SEASON_CATEGORIES[id] then return true end
        local category = unlearnedCategory(id, cache)
        id, guard = category and category.parentID, guard + 1
    end
    return false
end

function API.ReadUnlearnedRecipes(childKey)
    if not positiveInteger(childKey) or API.ProfessionSourceState() ~= "own"
        or API.GetProfessionKey() ~= childKey then
        return nil, L.PROFESSION_CHANGED
    end
    local counter = API.ProfessionSourceCounter()
    local ok, ids = call(C_TradeSkillUI.GetAllRecipeIDs)
    local count = ok and arraySize(ids)
    if not count or count == 0 then return nil, L.RECIPES_LOADING end
    local excluded = {otherLine = 0, firstRankLearned = 0, knownBySpellbook = 0, dummy = 0, recraft = 0, gathering = 0,
        season = 0}
    local result = {key = childKey, sourceCounter = counter, total = count, learned = 0, unlearned = 0,
        complete = true, excluded = excluded, records = {}, byID = {}, categories = {}, pendingNames = {},
        inventory = {}}
    local processed, categoryCache = {}, {}
    local checkLine = type(C_TradeSkillUI.IsRecipeInSkillLine) == "function"
    for index = 1, count do
        local recipeID = ids[index]
        if positiveInteger(recipeID) then result.inventory[recipeID] = true end
        local info = positiveInteger(recipeID) and readRecipeInfo(recipeID)
        if not info then
            result.complete = false
        else
            local belongs = true
            if checkLine then
                local lineOK, value = call(C_TradeSkillUI.IsRecipeInSkillLine, recipeID, childKey)
                if lineOK and ordinaryBoolean(value) then belongs = value else belongs = nil end
            end
            if belongs == nil then
                -- A learned recipe is never listed, whatever its line.
                if not info.learned then result.complete = false end
            elseif not belongs then
                if not info.learned then excluded.otherLine = excluded.otherLine + 1 end
            elseif info.learned then
                -- Learned recipes of the open skill line only.
                result.learned = result.learned + 1
            else
                -- A rank chain is listed by its first rank, as the native
                -- list does. Bounded and cycle-safe, unlike GetFirstRecipe.
                local head, headInfo, seen, broken = recipeID, info, {[recipeID] = true}, false
                local previous = info.previousRecipeID
                for _ = 1, 16 do
                    if previous == nil or not positiveInteger(previous) or seen[previous] then break end
                    local previousInfo = readRecipeInfo(previous)
                    if not previousInfo then broken = true; break end
                    seen[previous] = true
                    head, headInfo, previous = previous, previousInfo, previousInfo.previousRecipeID
                end
                local dummyOK, dummy = optionalFlag(headInfo.isDummyRecipe)
                local recraftOK, recraft = optionalFlag(headInfo.isRecraft)
                local gatheringOK, gathering = optionalFlag(headInfo.isGatheringRecipe)
                if broken or not (dummyOK and recraftOK and gatheringOK) then
                    result.complete = false
                elseif headInfo.learned then
                    excluded.firstRankLearned = excluded.firstRankLearned + 1
                elseif not processed[head] then
                    processed[head] = true
                    if dummy then excluded.dummy = excluded.dummy + 1
                    elseif recraft then excluded.recraft = excluded.recraft + 1
                    elseif gathering then excluded.gathering = excluded.gathering + 1
                    elseif seasonalCategory(headInfo.categoryID, categoryCache) then
                        excluded.season = excluded.season + 1
                    elseif API.IsRecipeSpellKnown(head) == true then
                        -- A stale learned flag right after learning a recipe.
                        excluded.knownBySpellbook = excluded.knownBySpellbook + 1
                    else
                        local name = recordName(head, headInfo, result.pendingNames)
                        local category = unlearnedCategory(headInfo.categoryID, categoryCache)
                        -- An unreadable category is read again later instead of staying
                        -- "uncategorized"; the recipe itself is listed.
                        if positiveInteger(headInfo.categoryID) and not category then
                            result.categoriesPending = true
                        end
                        local _, disabled = optionalFlag(headInfo.disabled)
                        local record = {
                            recipeID = head, name = name, searchKey = ns.Locale.SearchText(name),
                            icon = (ordinaryNumber(headInfo.icon) or readableName(headInfo.icon))
                                and headInfo.icon or nil,
                            categoryID = category and category.id or 0,
                            difficulty = nonnegativeInteger(headInfo.difficulty) and headInfo.difficulty or 0,
                            maxTrivialLevel = ordinaryNumber(headInfo.maxTrivialLevel)
                                and headInfo.maxTrivialLevel or 0,
                            itemLevel = ordinaryNumber(headInfo.itemLevel) and headInfo.itemLevel or 0,
                            relativeDifficulty = nonnegativeInteger(headInfo.relativeDifficulty)
                                and headInfo.relativeDifficulty <= 3 and headInfo.relativeDifficulty or nil,
                            canSkillUp = ordinaryBoolean(headInfo.canSkillUp) and headInfo.canSkillUp or nil,
                            disabled = disabled == true,
                            disabledReason = readableName(headInfo.disabledReason) and headInfo.disabledReason or nil,
                            sourceType = nonnegativeInteger(headInfo.sourceType) and headInfo.sourceType or nil,
                        }
                        result.records[#result.records + 1] = record
                        result.byID[head] = record
                        -- Keep the whole parent chain so the list can nest
                        -- categories as the native list does.
                        local guard = 0
                        while category and not result.categories[category.id] and guard < 16 do
                            result.categories[category.id] = category
                            local parentID = category.parentID
                            category, guard = unlearnedCategory(parentID, categoryCache), guard + 1
                            if parentID and not category then result.categoriesPending = true end
                        end
                    end
                end
            end
        end
    end
    result.unlearned = #result.records
    result.namesPending = next(result.pendingNames) ~= nil
    if API.GetProfessionKey() ~= childKey or API.ProfessionSourceState() ~= "own"
        or API.ProfessionSourceCounter() ~= counter then
        return nil, L.PROFESSION_CHANGED
    end
    return result
end

-- True when the client's recipe IDs are no longer those a read went through:
-- an ID was added or removed without a new source. Reads the ID list only.
function API.RecipeInventoryChanged(result)
    if type(result) ~= "table" or type(result.inventory) ~= "table" or not C_TradeSkillUI then return false end
    local ok, ids = call(C_TradeSkillUI.GetAllRecipeIDs)
    local count = ok and arraySize(ids)
    if not count then return false end
    if count ~= result.total then return true end
    for index = 1, count do
        if not result.inventory[ids[index]] then return true end
    end
    return false
end

-- The source text alone, for details already cached without one.
function API.ReadRecipeSourceText(recipeID)
    if not positiveInteger(recipeID) or not C_TradeSkillUI then return nil end
    local ok, text = call(C_TradeSkillUI.GetRecipeSourceText, recipeID)
    if ok and readableName(text) then return text end
end

-- The fields of an unlearned recipe that change with the character's skill,
-- read again on list updates. Nil when the client gives no usable answer.
function API.ReadUnlearnedRecipeState(recipeID)
    local info = positiveInteger(recipeID) and C_TradeSkillUI and readRecipeInfo(recipeID)
    if not info then return nil end
    local disabledOK, disabled = optionalFlag(info.disabled)
    if not disabledOK then return nil end
    return {
        learned = info.learned,
        canSkillUp = ordinaryBoolean(info.canSkillUp) and info.canSkillUp or nil,
        relativeDifficulty = nonnegativeInteger(info.relativeDifficulty)
            and info.relativeDifficulty <= 3 and info.relativeDifficulty or nil,
        disabled = disabled == true,
        disabledReason = readableName(info.disabledReason) and info.disabledReason or nil,
    }
end

-- Details for the tooltip and the recipe sheet, read when a recipe is hovered
-- or clicked. complete is false while the client has no schematic for it yet:
-- NativeRecipeFilter then reads it again instead of keeping an empty sheet.
function API.ReadUnlearnedRecipeDetails(recipeID)
    local details = {reagents = {}}
    if not positiveInteger(recipeID) or not C_TradeSkillUI then return details end
    local ok, text = call(C_TradeSkillUI.GetRecipeSourceText, recipeID)
    if ok and readableName(text) then details.sourceText = text end
    local schematicOK, schematic = call(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if schematicOK and type(schematic) == "table" and not (issecretvalue and issecretvalue(schematic)) then
        if positiveInteger(schematic.outputItemID) then details.outputItemID = schematic.outputItemID end
        if positiveInteger(schematic.quantityMin) then
            details.outputMin = schematic.quantityMin
            local maximum = schematic.quantityMax
            details.outputMax = positiveInteger(maximum) and maximum >= schematic.quantityMin
                and maximum or schematic.quantityMin
        end
        -- Required (or basic, unless explicitly optional) slots, by their first
        -- item. This is a display aid: nothing is planned or bought from it.
        local slots = schematic.reagentSlotSchematics
        local count = arraySize(slots)
        if not count then return details end -- Retry incomplete schematics, cache a true empty list.
        details.complete = true
        local basicType = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic or 1
        local byItem, order = {}, {}
        for index = 1, count do
            local slot = slots[index]
            local reagent = type(slot) == "table" and not (issecretvalue and issecretvalue(slot))
                and not (issecretvalue and (issecretvalue(slot.required) or issecretvalue(slot.reagentType)))
                and (slot.required == true or (slot.required ~= false and slot.reagentType == basicType))
                and type(slot.reagents) == "table"
                and not (issecretvalue and issecretvalue(slot.reagents)) and slot.reagents[1]
            if type(reagent) == "table" and not (issecretvalue and issecretvalue(reagent))
                and positiveInteger(reagent.itemID) and positiveInteger(slot.quantityRequired) then
                if not byItem[reagent.itemID] then order[#order + 1] = reagent.itemID end
                byItem[reagent.itemID] = (byItem[reagent.itemID] or 0) + slot.quantityRequired
            end
        end
        for _, itemID in ipairs(order) do
            details.reagents[#details.reagents + 1] = {itemID = itemID, quantity = byItem[itemID]}
        end
    end
    return details
end

-- A passive catalogue read never changes the active profession, selects a
-- recipe or calls a crafting API. Explicit profession/recipe identifiers are
-- used instead of the active-source GetAllRecipeIDs/IsRecipeInSkillLine pair.
local function backgroundContext()
    if type(C_TradeSkillUI) ~= "table" then return false, L.PROFESSION_API_UNAVAILABLE end
    for _, name in ipairs({"IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting"}) do
        if C_TradeSkillUI[name] then
            local ok, external = call(C_TradeSkillUI[name])
            if not ok or (issecretvalue and issecretvalue(external)) or external then
                return false, L.OPEN_OWN_PROFESSION
            end
        end
    end
    return true
end

local function explicitProfessionParent(key)
    local ok, info = call(C_TradeSkillUI.GetProfessionInfoBySkillLineID, key)
    if ok and type(info) == "table" and not (issecretvalue and issecretvalue(info))
        and positiveInteger(info.professionID) and info.professionID == key
        and positiveInteger(info.parentProfessionID) and info.parentProfessionID ~= key then
        return info.parentProfessionID
    end
end

local function backgroundKnownProfession(key)
    if not positiveInteger(key) then return nil, L.PROFESSION_NOT_KNOWN end
    local professions, complete = API.GetProfessions()
    if not complete then return nil, L.LOADING_PROFESSION end
    for _, profession in ipairs(professions) do
        if profession.key == key then return key end
    end
    -- Only an explicitly addressed relation may resolve a cold child key. A
    -- linked or unrelated active source must never supply its parent instead.
    local parent = explicitProfessionParent(key)
    if parent then
        for _, profession in ipairs(professions) do
            if profession.key == parent then return parent end
        end
    end
    return nil, L.PROFESSION_NOT_KNOWN
end

-- The spell book answers for a recipe whether or not its profession is open.
-- Returns true or false, or nil when it cannot answer.
function API.IsRecipeSpellKnown(recipeID)
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
    if not positiveInteger(recipeID) or bank == nil then return nil end
    local ok, known = call(C_SpellBook and C_SpellBook.IsSpellKnown, recipeID, bank)
    if not ok or (issecretvalue and issecretvalue(known)) or type(known) ~= "boolean" then return nil end
    return known
end

-- A newer build on the same Forever patch may use the fourth result as
-- candidates only. Only the first result certifies a complete data set.
function API.GetRecipeIndexBuild()
    local ok, version, build, _, interface = call(GetBuildInfo)
    if not ok or (issecretvalue and (issecretvalue(build) or issecretvalue(interface))) then return nil end
    if type(build) == "string" and build:match("^%d+$") then build = tonumber(build) end
    if not positiveInteger(build) or not positiveInteger(interface) then return nil end
    -- Keep all readers (including catalogue invalidation) on the same data.
    -- An old SavedVariables backgroundBuild remains valid on its own index.
    local indexes = ns.RecipeIndexes
    if indexes then
        ns.RecipeIndex = build >= indexes.current.firstBuild and indexes.current or indexes.previous
        -- Newest eligible profile first. A patch can change schematics without changing spell IDs.
        for _, patch in ipairs(indexes.patches or {}) do
            if build >= patch.firstBuild then
                ns.RecipeIndex = patch
                break
            end
        end
    end
    local index = ns.RecipeIndex
    local compatible = type(index) == "table" and index.compatibleBuilds
    if type(index) ~= "table" or index.schema ~= 1 or type(index.professions) ~= "table"
        or not positiveInteger(index.build) or interface ~= index.interface then
        return nil, build, interface
    end
    if (build == index.build and index.buildVerified ~= false)
        or (type(compatible) == "table" and compatible[build] == true) then
        return index.build, build, interface
    end
    if type(version) ~= "string" or (issecretvalue and issecretvalue(version))
        or not version:match("^%d+%.%d+%.%d+$") or index.version ~= version .. "." .. index.build
        or (compatible ~= nil and type(compatible) ~= "table") then
        return nil, build, interface
    end
    local latest = index.build
    for verifiedBuild, verified in pairs(compatible or {}) do
        if not positiveInteger(verifiedBuild) or verified ~= true then return nil, build, interface end
        latest = math.max(latest, verifiedBuild)
    end
    local withinUpdatedData = index.firstBuild and build >= index.firstBuild
    return nil, build, interface, (withinUpdatedData or build > latest) and index.build or nil
end

local function backgroundSpellIDs(spells)
    local total = arraySize(spells)
    if total == nil then return nil, nil, L.CATALOG_VERIFY_HELP, true end
    local ids, seen = {}, {}
    for index = 1, total do
        local id = spells[index]
        if not positiveInteger(id) or seen[id] then return nil, nil, L.RECIPES_LOADING end
        ids[index], seen[id] = id, true
    end
    return ids, seen
end

function API.BeginBackgroundScan(key)
    local allowed, reason = backgroundContext()
    if not allowed then return nil, reason end
    local parent, why = backgroundKnownProfession(key)
    if not parent then return nil, why end
    if not C_SpellBook or type(C_SpellBook.IsSpellKnown) ~= "function"
        or not Enum or not Enum.SpellBookSpellBank or Enum.SpellBookSpellBank.Player == nil then
        return nil, L.PROFESSION_API_UNAVAILABLE
    end
    local verified, clientBuild, interface, candidates = API.GetRecipeIndexBuild()
    if not clientBuild then return nil, L.RECIPES_LOADING end
    if not verified and not candidates then return nil, L.CATALOG_VERIFY_HELP, true end
    local index = ns.RecipeIndex
    local ids, idSet, failure, manual = backgroundSpellIDs(index.professions[parent])
    if not ids then return nil, failure, manual or (candidates and true) end
    return {professionKey = key, parentProfessionKey = parent, index = index, indexBuild = verified or candidates,
        clientBuild = clientBuild, interface = interface, provisional = verified == nil, ids = ids,
        excluded = candidates and {} or nil,
        idSet = idSet, cursor = 1, progress = 0, total = #ids, recipes = {}, known = {},
        phase = "read", verifyCursor = 1}
end

local function backgroundMembership(job, id)
    if not job.provisional and type(C_TradeSkillUI.GetProfessionInfoByRecipeID) ~= "function" then return true end
    local ok, profession = call(C_TradeSkillUI.GetProfessionInfoByRecipeID, id)
    if not ok or (issecretvalue and issecretvalue(profession)) then return nil, L.LOADING_PROFESSION end
    if profession == nil then
        if job.provisional then return nil, L.LOADING_PROFESSION end
        return true
    end
    if type(profession) ~= "table" or not nonnegativeInteger(profession.professionID)
        or (issecretvalue and issecretvalue(profession.parentProfessionID))
        or (profession.parentProfessionID ~= nil and not nonnegativeInteger(profession.parentProfessionID)) then
        return nil, L.LOADING_PROFESSION
    end
    if job.provisional and profession.professionID == 0 then return nil, L.LOADING_PROFESSION end
    local key = profession.professionID
    local parent = positiveInteger(profession.parentProfessionID) and profession.parentProfessionID or key
    if job.provisional and parent == key and key ~= job.parentProfessionKey then
        -- A missing parent can mean a child skill line. An unresolved line
        -- cannot disprove an older observation for this profession.
        parent = explicitProfessionParent(key)
        if not parent then
            local roots, complete = API.GetProfessions()
            if complete then
                for _, root in ipairs(roots) do
                    if root.key == key then parent = key; break end
                end
            end
        end
        if not parent then return nil, L.LOADING_PROFESSION end
    end
    if parent == 0 or parent == job.parentProfessionKey then return true end
    if job.provisional then return nil, L.RECIPE_OTHER_PROFESSION, true end
    -- A certified index can list a spell under two professions. The client
    -- identifies which one actually owns this character's recipe.
    local named = ns.RecipeIndex.professions[parent]
    for _, candidate in ipairs(type(named) == "table" and named or {}) do
        if candidate == id then return nil, L.RECIPE_OTHER_PROFESSION, true end
    end
    return nil, L.RECIPE_OTHER_PROFESSION
end

local function backgroundRecipe(job, id)
    local belongs, why, otherProfession = backgroundMembership(job, id)
    if not belongs then return nil, why, otherProfession end
    local info
    if type(C_TradeSkillUI.GetRecipeInfo) == "function" then
        local ok, value = call(C_TradeSkillUI.GetRecipeInfo, id)
        if not ok then return nil, L.LOADING_RECIPE end
        if value ~= nil then
            if type(value) ~= "table" or (issecretvalue and issecretvalue(value))
                or (issecretvalue and issecretvalue(value.learned))
                or (value.learned ~= nil and type(value.learned) ~= "boolean")
                or (value.recipeID ~= nil and (not positiveInteger(value.recipeID) or value.recipeID ~= id)) then
                return nil, L.LOADING_RECIPE
            end
            -- Cold contextual metadata cannot override the independently
            -- verified learned spell or provide reliable progression flags.
            if value.learned == true then
                info = {}
                for key, field in pairs(value) do info[key] = field end
            end
            for _, key in ipairs({"isRecraft", "isDummyRecipe", "isGatheringRecipe", "isEnchantingRecipe",
                "isSalvageRecipe", "supportsQualities", "canCreateMultiple"}) do
                local field = info and info[key]
                if field ~= nil and ((issecretvalue and issecretvalue(field)) or type(field) ~= "boolean") then
                    return nil, L.LOADING_RECIPE
                end
            end
        end
    end
    local schematic
    local needsName = not info or type(info.name) ~= "string" or (issecretvalue and issecretvalue(info.name)) or info.name == ""
    do
        local ok, value = call(C_TradeSkillUI.GetRecipeSchematic, id, false)
        if not ok or type(value) ~= "table" or (issecretvalue and issecretvalue(value))
            or ((job.provisional or value.recipeID ~= nil) and (not positiveInteger(value.recipeID) or value.recipeID ~= id)) then
            return nil, L.LOADING_REAGENTS
        end
        schematic = value
    end
    if needsName then
        if type(schematic.name) ~= "string" or (issecretvalue and issecretvalue(schematic.name)) or schematic.name == ""
            or (schematic.isRecraft ~= nil and ((issecretvalue and issecretvalue(schematic.isRecraft))
                or type(schematic.isRecraft) ~= "boolean")) then return nil, L.LOADING_RECIPE end
        -- The client-data index supplies membership, IsSpellKnown supplies
        -- ownership, and the live schematic supplies name, output and slots.
        info = info or {learned = true, isRecraft = schematic.isRecraft}
        info.name = schematic.name
    end
    local ok, recipe, reason = pcall(readRecipe, id, info, job.professionKey, schematic)
    if not ok then return nil, L.LOADING_REAGENTS end
    if not recipe then return nil, reason or L.LOADING_RECIPE end
    recipe.learned = true
    return recipe
end

local function verifyProvisionalRecipe(job, id, known)
    if not known then
        job.recipes[id] = nil
        -- A missing spell-book result is inconclusive on either pass.
        if known == false and job.known[id] == false then job.excluded[id] = true end
        return
    end
    local belongs, reason, foreign
    if job.recipes[id] then
        belongs, reason, foreign = backgroundMembership(job, id)
        if not belongs then job.recipes[id] = nil end
    else
        -- Retry missing evidence once within the same budget as a spell check.
        job.recipes[id], reason, foreign = backgroundRecipe(job, id)
    end
    if foreign then job.excluded[id] = true end
end

local function failBackgroundScan(job, reason)
    job.failed, job.recipes, job.complete = reason or L.RECIPES_LOADING, {}, nil
    if job.excluded then job.excluded = {} end
    return nil, false, job.failed
end

local function backgroundIndexMatches(job)
    local verified, build, interface, candidates = API.GetRecipeIndexBuild()
    if (verified or candidates) ~= job.indexBuild or (verified == nil) ~= job.provisional
        or build ~= job.clientBuild or interface ~= job.interface or ns.RecipeIndex ~= job.index then
        return false
    end
    local spells = job.index.professions[job.parentProfessionKey]
    if arraySize(spells) ~= job.total then return false end
    for position = 1, job.total do
        local id = spells[position]
        if id ~= job.ids[position] or not job.idSet[id] then return false end
    end
    return true
end

local function completeBackgroundScan(job)
    -- A client callback during the last read can change or close the source.
    -- Recheck ownership before publishing even an empty or unsupported map.
    local allowed, reason = backgroundContext()
    if not allowed then return failBackgroundScan(job, reason) end
    local parent, why = backgroundKnownProfession(job.professionKey)
    if parent ~= job.parentProfessionKey then return failBackgroundScan(job, why or L.PROFESSION_CHANGED) end
    if not backgroundIndexMatches(job) then return failBackgroundScan(job, L.RECIPES_LOADING) end
    job.complete = true
    return job.recipes, true
end

function API.StepBackgroundScan(job, limit)
    if type(job) ~= "table" or not positiveInteger(job.professionKey) or not positiveInteger(job.indexBuild)
        or not nonnegativeInteger(job.total) or not positiveInteger(job.cursor)
        or job.cursor > job.total + 1 or type(job.ids) ~= "table"
        or type(job.idSet) ~= "table" or type(job.recipes) ~= "table"
        or type(job.known) ~= "table" or not positiveInteger(job.verifyCursor)
        or (job.phase ~= "read" and job.phase ~= "verify") then
        return nil, false, L.RECIPES_LOADING
    end
    if job.failed then return nil, false, job.failed end
    if job.complete then return completeBackgroundScan(job) end
    limit = limit == nil and 5 or limit
    if not positiveInteger(limit) then return failBackgroundScan(job, L.RECIPES_LOADING) end
    local allowed, reason = backgroundContext()
    if not allowed then return failBackgroundScan(job, reason) end
    local parent, why = backgroundKnownProfession(job.professionKey)
    if not parent or parent ~= job.parentProfessionKey then
        return failBackgroundScan(job, why or L.PROFESSION_CHANGED)
    end
    -- Validate the index independently of the active profession. No client
    -- calls are made per candidate here; both live passes below share a budget.
    if not backgroundIndexMatches(job) then return failBackgroundScan(job, L.RECIPES_LOADING) end
    local processed = 0
    while processed < limit do
        if job.phase == "read" and job.cursor > job.total then job.phase = "verify" end
        local cursor = job.phase == "read" and job.cursor or job.verifyCursor
        if cursor > job.total then
            return completeBackgroundScan(job)
        end
        local id = job.ids[cursor]
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
        if bank == nil then return failBackgroundScan(job, L.PROFESSION_API_UNAVAILABLE) end
        local ok, known = call(C_SpellBook and C_SpellBook.IsSpellKnown, id, bank)
        if not ok or (issecretvalue and issecretvalue(known)) or type(known) ~= "boolean" then
            if not job.provisional then return failBackgroundScan(job, L.RECIPES_LOADING) end
            known = nil
        end
        if job.phase == "read" then
            job.known[id] = known
            if known then
                local recipe, failure, shared = backgroundRecipe(job, id)
                -- A shared candidate the client attributes to its other profession
                -- is never recorded here, and does not fail this profession's read.
                if not recipe and not shared and not job.provisional then return failBackgroundScan(job, failure) end
                job.recipes[id] = recipe
            end
            job.cursor = cursor + 1
            job.progress = cursor
        else
            if job.provisional then
                verifyProvisionalRecipe(job, id, known)
            elseif known ~= job.known[id] then
                return failBackgroundScan(job, L.RECIPES_LOADING)
            end
            job.verifyCursor = cursor + 1
        end
        processed = processed + 1
    end
    if job.phase == "verify" and job.verifyCursor > job.total then
        return completeBackgroundScan(job)
    end
    return nil, false
end

local function itemCount(itemID, includeBank)
    if not positiveInteger(itemID) then return nil end
    local countFunction = C_Item and C_Item.GetItemCount
    if type(countFunction) ~= "function" then return nil end
    -- Forever ItemDocumentation.lua: item, bank, uses, reagent bank, account bank.
    -- Include only this character's storage; never count charges or account items.
    local ok, count = call(countFunction, itemID, includeBank, false, includeBank, false)
    if not ok or not ordinaryNumber(count) or count < 0 then return nil end
    return math.floor(count)
end

-- Purchase authorization and acknowledgments must distinguish an unreadable
-- inventory from a verified empty stack. Legacy display callers expect zero.
function API.ReadBagCount(itemID)
    return itemCount(itemID, false)
end

function API.CountItem(itemID)
    return API.ReadBagCount(itemID) or 0
end

local function bankCount(itemID, bags)
    -- The saved personal-bank scan and the client's own count are both evidence
    -- for the withdrawal/repurchase decision. The client can forget its bank
    -- counts after /reload, and a saved scan can miss a change CAB could not
    -- read (crash before saving, reply during /reload, another computer).
    -- Never let one hide items the other still reports: an over-estimate only
    -- asks for a bank visit or the existing confirmation, an under-estimate
    -- would buy reagents the player already owns.
    local client
    -- An unavailable bags count cannot safely be subtracted from a combined count.
    if bags ~= nil then
        local combined = itemCount(itemID, true)
        client = combined and math.max(0, combined - bags) or nil
    end
    if positiveInteger(itemID) and ns.Stock and ns.Stock.BankCount then
        local stored = (ns.Stock.BankEvidence or ns.Stock.BankCount)(itemID)
        if ordinaryNumber(stored) and stored >= 0 then
            stored = math.floor(stored)
            -- A higher client count is recorded as evidence to check, so the
            -- protection survives a later session where the client forgets it.
            if client and client > stored and ns.Stock.NoteClientBankCount then
                ns.Stock.NoteClientBankCount(itemID, client)
            end
            return math.max(stored, client or 0)
        end
    end
    return client or 0
end

function API.BankCount(itemID)
    return bankCount(itemID, itemCount(itemID, false))
end

function API.Inventory(recipes)
    local inventory, unknown = {}, {}
    local function add(itemID)
        if positiveInteger(itemID) and inventory[itemID] == nil then
            local bags = API.ReadBagCount(itemID)
            inventory[itemID] = bags or 0
            if bags == nil then unknown[itemID] = true end
        end
    end
    for _, recipe in pairs(recipes or {}) do
        add(recipe.outputItemID)
        for _, reagent in ipairs(recipe.reagents or {}) do add(reagent.itemID) end
    end
    return inventory, unknown
end

function API.InventoryWithBank(recipes)
    local inventory, bank, unknown = {}, {}, {}
    local function add(itemID)
        if positiveInteger(itemID) and inventory[itemID] == nil then
            local bags = API.ReadBagCount(itemID)
            if bags == nil then unknown[itemID] = true end
            bank[itemID] = bankCount(itemID, bags)
            inventory[itemID] = (bags or 0) + bank[itemID]
        end
    end
    for _, recipe in pairs(recipes or {}) do
        add(recipe.outputItemID)
        for _, reagent in ipairs(recipe.reagents or {}) do add(reagent.itemID) end
    end
    -- Bag counts are always live; only the personal bank may use its saved scan.
    return inventory, bank, unknown
end

-- A later successful read cannot certify an earlier zero. Only unreadable
-- reagents in the selected material chain invalidate its purchase plan.
function API.MarkUnknownPurchaseCounts(plan, recipes, unknown)
    if not unknown or not next(unknown) or not plan or not next(plan.purchases or {}) then return end
    local intermediateOutputs = {}
    for _, step in ipairs(plan.steps or {}) do
        local recipe = recipes[step.recipeID]
        for _, reagent in ipairs(recipe and recipe.reagents or {}) do
            if unknown[reagent.itemID] then plan.inventoryUnknown = true; return end
        end
        if recipe and step.recipeID ~= plan.recipeID then
            intermediateOutputs[recipe.outputItemID] = step.recipeID
        end
    end
    if not next(intermediateOutputs) then return end
    -- An unreadable ingredient can make the first producer appear unusable
    -- and divert the plan to a second producer that requires a purchase.
    -- Examine alternate branches only for intermediates actually being made.
    local producers, queue, seen = {}, {}, {}
    for id, recipe in pairs(recipes) do
        if recipe.supported ~= false and recipe.learned ~= false and recipe.outputItemID then
            local output = recipe.outputItemID
            producers[output] = producers[output] or {}
            producers[output][#producers[output] + 1] = id
            if intermediateOutputs[output] and id ~= intermediateOutputs[output] then queue[#queue + 1] = id end
        end
    end
    while #queue > 0 do
        local id = table.remove(queue)
        if not seen[id] then
            seen[id] = true
            for _, reagent in ipairs(recipes[id].reagents or {}) do
                if unknown[reagent.itemID] then plan.inventoryUnknown = true; return end
                if not (ns.vendorItems and ns.vendorItems[reagent.itemID]) then
                    for _, producer in ipairs(producers[reagent.itemID] or {}) do
                        if not seen[producer] then queue[#queue + 1] = producer end
                    end
                end
            end
        end
    end
end

-- A cooldown of the recipe's own, read from the spell itself, in seconds. The
-- client's answer for a ready recipe carries neither a duration nor charges
-- (Transmute: Iron to Gold answers nil, false, 0, 0), so it sets no limit, yet
-- the first craft starts the cooldown again. GetSpellBaseCooldown answers in
-- milliseconds, 0 for an ordinary recipe; spell data does not change during a
-- session, so each readable answer is kept. An unreadable one limits nothing,
-- as before, and is asked again later.
local baseCooldowns = {}
-- Display-only. A zero current and maximum charge count is the live answer
-- for Iron to Gold. Keep that observation when viewing another profession.
local observedNoCharges = {}
local function baseCooldown(id)
    if baseCooldowns[id] then return baseCooldowns[id] end
    if type(GetSpellBaseCooldown) ~= "function" or not positiveInteger(id) then return 0 end
    local ok, value = call(GetSpellBaseCooldown, id)
    if not ok or not ordinaryNumber(value) or value < 0 then return 0 end
    baseCooldowns[id] = value / 1000
    return baseCooldowns[id]
end

-- The same duration for the recipe sheet, which shows it before any click.
function API.RecipeBaseCooldown(id)
    return baseCooldown(id), observedNoCharges[id] == true
end

local function now()
    local ok, value = call(GetTime)
    if ok and ordinaryNumber(value) then return value end
end

-- When a recipe's cooldown ends, by GetTime(): as last read in its open
-- profession, or started by a successful cast. A profession that is not open
-- is never asked, so without this memory its recipe on cooldown was listed at
-- its full count while another profession was open.
local cooldownEnds, castAt = {}, {}

-- Forever SpellCategories (310) and SpellCooldowns.CategoryRecoveryTime,
-- in seconds, for Alchemy recipes. Refined Scale of Onyxia starts the category
-- too. Iron to Gold and Mithril to Truesilver each have an individual cooldown.
local ONYXIA_SCALE = 22430
local categoryDurationBuilds = { [71037] = true, [71091] = true }
local categorySeconds = {
    [17187] = 169200, [17559] = 82800, [17560] = 82800, [17561] = 82800,
    [17562] = 82800, [17563] = 82800, [17564] = 82800, [17565] = 82800,
    [17566] = 82800, [ONYXIA_SCALE] = 7200, [25146] = 600, [1317279] = 169200,
}
local transmutationIDs = {[11479] = true, [11480] = true}
for id in pairs(categorySeconds) do
    if id ~= ONYXIA_SCALE then transmutationIDs[id] = true end
end
local estimatedTransmutations = {}

local function hasCategoryDurationData()
    local ok, _, build, _, interface = call(GetBuildInfo)
    return ok and not (issecretvalue and (issecretvalue(build) or issecretvalue(interface)))
        and interface == 16001 and categoryDurationBuilds[tonumber(build)] == true
end

-- The same ends are saved for the character, so that a /reload or a new login
-- keeps them: this memory starts again with each /reload, and GetTime() counts
-- from the computer's start, so the saved ends use the server's clock, or the
-- local one when it cannot be read. Without a readable clock nothing is saved,
-- and the memory lasts for the session only, as before.
local function readClock(clock)
    if type(clock) ~= "function" then return end
    local ok, value = call(clock)
    if ok and ordinaryNumber(value) and value > 0 then return value end
end

local function serverTime() return readClock(GetServerTime) or readClock(time) end

-- Only used for the widget when the successful spell has no readable base
-- cooldown. One source record survives reload without inventing deadlines or
-- completion notifications for any of the other recipes in the category.
local categoryCastAt
local function categoryEstimate(moment, cast, liveReady, liveRunning)
    if not cast then return end
    local duration = categorySeconds[cast.recipeID]
    local server = serverTime()
    local elapsed = categoryCastAt and moment - categoryCastAt
    if server then
        if elapsed and not ordinaryNumber(cast.serverTime) then cast.serverTime = server - elapsed
        elseif not elapsed and ordinaryNumber(cast.serverTime) then elapsed = server - cast.serverTime end
    end
    local expired = elapsed and elapsed >= duration
    if liveRunning or expired or (liveReady and (not elapsed or elapsed >= 2)) then
        CraftAutoBuyDB.transmutationCategoryCast, categoryCastAt = nil, nil
        if expired and not liveRunning then return nil, false, cast.recipeID end
        return
    end
    -- A missing clock after reload leaves the category unknown until a live read.
    return elapsed and duration - math.max(0, elapsed), true
end

-- The widget does not read the Onyxia Scale recipe itself. Once a learned
-- transmutation supplies the real category state, its own timer takes over.
-- Remember which scale deadline it superseded without changing the planner's
-- record. A subsequent successful scale cast can start a new projection.
local supersededScaleEnd
local function scaleRemaining(moment, saved, liveReady, liveRunning)
    local ends = cooldownEnds[ONYXIA_SCALE]
    local savedEnd = saved and saved[ONYXIA_SCALE]
    if not ends and ordinaryNumber(savedEnd) then return 0 end -- restoration still awaits a clock
    if not ends or ends <= moment then
        CraftAutoBuyDB.transmutationScaleEndRead, supersededScaleEnd = nil, nil
        return 0
    end
    local remaining = ends - moment
    local cast = castAt[ONYXIA_SCALE]
    local sinceCast = cast and moment - cast or categorySeconds[ONYXIA_SCALE] - remaining
    if liveRunning or (liveReady and (sinceCast < 0 or sinceCast >= 2)) then
        supersededScaleEnd = ends
        CraftAutoBuyDB.transmutationScaleEndRead = savedEnd
        return 0
    end
    local previous = CraftAutoBuyDB.transmutationScaleEndRead
    if (supersededScaleEnd and math.abs(ends - supersededScaleEnd) < 2)
        or (ordinaryNumber(previous) and ordinaryNumber(savedEnd) and math.abs(previous - savedEnd) < 2) then
        return 0
    end
    return remaining
end

-- The saved table, once its entries still running are back in the session's
-- memory. Keep elapsed transmutations until the notification reader consumes
-- them. Other elapsed entries and invalid data are dropped. Without a clock
-- the table is left as it is and read again at the next use. unsavedEnds marks
-- an end from this session that could not be saved without a clock.
local restoredFrom, unsavedEnds
local function savedEnds()
    if type(CraftAutoBuyDB) ~= "table" then return nil end
    local saved = CraftAutoBuyDB.recipeCooldowns
    if type(saved) ~= "table" then
        saved = {}
        CraftAutoBuyDB.recipeCooldowns = saved
    end
    if saved ~= restoredFrom or unsavedEnds then
        local server, moment = serverTime(), now()
        if server and moment then
            if saved ~= restoredFrom then
                restoredFrom = saved
                for id, ends in pairs(saved) do
                    local left = positiveInteger(id) and ordinaryNumber(ends) and ends - server
                    if not left or (left <= 0 and not transmutationIDs[id]) then saved[id] = nil
                    elseif not cooldownEnds[id] then cooldownEnds[id] = moment + left end
                end
            end
            -- An end read or noted in this session while no clock answered is
            -- fresher than the saved one: it wins, and is saved now, whether the
            -- outage began before or after the saved table was first read.
            unsavedEnds = nil
            for id, ends in pairs(cooldownEnds) do saved[id] = server + (ends - moment) end
        end
    end
    return saved
end

local function rememberedEnd(id)
    savedEnds()
    return cooldownEnds[id]
end

local function setCooldownEnd(id, ends)
    local saved = savedEnds()
    cooldownEnds[id] = ends
    if not saved then return end
    if not ends then saved[id] = nil; return end
    -- Without a readable clock the end cannot be converted: the last one saved
    -- for this recipe stays, rather than leaving the next session with none.
    local server, moment = serverTime(), now()
    if server and moment then saved[id] = server + (ends - moment) else unsavedEnds = true end
end

local function observeCooldown(id, seconds)
    local moment = now()
    if not moment then return end
    estimatedTransmutations[id] = nil
    setCooldownEnd(id, moment + seconds)
end

local function observeAvailable(id)
    if transmutationIDs[id] then
        local saved = savedEnds()
        local ends, moment = cooldownEnds[id], now()
        if not ends and saved and saved ~= restoredFrom and ordinaryNumber(saved[id]) then return end
        if ends and moment then
            local estimated = estimatedTransmutations[id]
            estimatedTransmutations[id] = nil
            if ends <= moment then return end
            if not estimated then
                -- The game can reset a real cooldown before the estimated end.
                -- Keep the completed deadline until the notification reader runs.
                setCooldownEnd(id, moment)
                return
            end
            -- A cast estimate alone does not prove availability fell to zero.
        end
    end
    setCooldownEnd(id, nil)
end

local function singleCraftReason(id)
    return observedNoCharges[id] and L.CRAFT_ONE_BEFORE_COOLDOWN or L.CRAFT_LIMIT_EXCEEDED
end

-- For a profession that is not open: none while a remembered cooldown runs,
-- one craft for a recipe with a cooldown of its own, otherwise no limit.
local function rememberedLimit(id)
    local ends = rememberedEnd(id)
    if ends then
        local time = now()
        if not time or time < ends then return 0, L.RECIPE_ON_COOLDOWN end
        if not transmutationIDs[id] then setCooldownEnd(id, nil) end
    end
    if baseCooldown(id) > 0 then return 1, singleCraftReason(id) end
end

-- A successful cast of a recipe with a cooldown of its own starts that
-- cooldown, whoever launched it (CAB or the native window).
function API.NoteRecipeCast(id)
    if not positiveInteger(id) then return end
    local seconds = baseCooldown(id)
    if categorySeconds[id] and type(CraftAutoBuyDB) == "table" then
        if id == ONYXIA_SCALE then
            CraftAutoBuyDB.transmutationScaleEndRead, supersededScaleEnd = nil, nil
        end
        if seconds == 0 and hasCategoryDurationData() then
            categoryCastAt = now()
            CraftAutoBuyDB.transmutationCategoryCast = {recipeID = id, serverTime = serverTime()}
        else
            CraftAutoBuyDB.transmutationCategoryCast, categoryCastAt = nil, nil
        end
    end
    local time = seconds > 0 and now()
    if not time then return end
    castAt[id] = time
    local ends = rememberedEnd(id)
    if (ends or 0) < time + seconds then
        if transmutationIDs[id] and (not ends or ends <= time) then estimatedTransmutations[id] = true end
        setCooldownEnd(id, time + seconds)
    end
end

local function recipeLimit(id)
    if not C_TradeSkillUI or not C_TradeSkillUI.GetRecipeCooldown then return nil end
    local ok, cooldown, _, charges, maximum = call(C_TradeSkillUI.GetRecipeCooldown, id)
    if not ok or (issecretvalue and (issecretvalue(cooldown) or issecretvalue(charges) or issecretvalue(maximum)))
        or (maximum ~= nil and not nonnegativeInteger(maximum))
        or (cooldown ~= nil and not ordinaryNumber(cooldown)) then
        observedNoCharges[id] = nil
        return 0, L.COOLDOWN_UNAVAILABLE
    end
    observedNoCharges[id] = (charges == 0 and maximum == 0) or nil
    if maximum and maximum > 0 then
        if not nonnegativeInteger(charges) or charges > maximum then return 0, L.COOLDOWN_UNAVAILABLE end
        -- Charges left: the end a cast noted must not count the recipe as empty
        -- in the lists of another profession. None left: the cooldown read is
        -- when the recipe can be crafted again.
        if charges > 0 then observeAvailable(id)
        elseif ordinaryNumber(cooldown) and cooldown > 0 then
            observeCooldown(id, cooldown)
        end
        return charges, charges == 0 and L.RECIPE_ON_COOLDOWN or L.CRAFT_CHARGES_INSUFFICIENT, true
    end
    if ordinaryNumber(cooldown) and cooldown > 0 then
        if positiveInteger(charges) then
            if transmutationIDs[id] then observeAvailable(id) end
            return charges, L.CRAFT_CHARGES_INSUFFICIENT, true
        end
        observeCooldown(id, cooldown)
        return 0, L.RECIPE_ON_COOLDOWN
    end
    -- Ready. A cooldown of the recipe's own allows one craft before it starts
    -- again, although the answer carries no limit (F5). A ready answer in the
    -- two seconds after a noted cast may come before the client starts the
    -- cooldown: what the cast noted is kept.
    local time, cast = now(), castAt[id]
    if not (cast and time and time - cast < 2) then observeAvailable(id) end
    if baseCooldown(id) > 0 then return 1, singleCraftReason(id) end
end

local function transmutationInfo(id, key)
    local ok, info = call(C_TradeSkillUI.GetRecipeInfo, id)
    if not ok or type(info) ~= "table" or (issecretvalue and issecretvalue(info))
        or not ordinaryBoolean(info.learned) or not info.learned then return end
    local recipeID = info.recipeID
    if (issecretvalue and issecretvalue(recipeID)) or (recipeID ~= nil and recipeID ~= id) then return end
    if C_TradeSkillUI.IsRecipeInSkillLine then
        local belongsOK, belongs = call(C_TradeSkillUI.IsRecipeInSkillLine, id, key)
        if not belongsOK or not ordinaryBoolean(belongs) or not belongs then return end
    end
    return info
end

local function transmutationReagents(recipeID)
    local ok, schematic = call(C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if ok and type(schematic) == "table" and not (issecretvalue and issecretvalue(schematic)) then
        local id, kind, recraft = schematic.recipeID, schematic.recipeType, schematic.isRecraft
        local itemKind = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Item or 1
        local readable, slotCount = call(arraySize, schematic.reagentSlotSchematics)
        if not (issecretvalue and (issecretvalue(id) or issecretvalue(kind) or issecretvalue(recraft)))
            and (id == nil or id == recipeID) and (kind == nil or kind == itemKind)
            and (recraft == nil or recraft == false) and readable and slotCount ~= nil then
            local valid, recipe = call(readRecipeReagents, {supported = true, reagents = {}, craftingReagents = {}},
                schematic.reagentSlotSchematics)
            if valid and recipe then return recipe.supported and recipe.reagents or nil end
        end
    end
    local recipes = ns.Catalogue and ns.Catalogue.GetRecipes and ns.Catalogue.GetRecipes(171)
    local cached = recipes and recipes[recipeID]
    if cached and cached.supported ~= false then return cached.reagents end
end

-- Read-only stock of the basic components for one craft. Missing bag or bank
-- counts are unknown. Vendor availability describes the open vendor, when
-- readable, or the known source when no complete vendor inventory is available.
function API.ReadTransmutationReagentStock(recipeID)
    if not positiveInteger(recipeID) or not transmutationIDs[recipeID] then return nil end
    local reagents = transmutationReagents(recipeID)
    local count = arraySize(reagents)
    if not count or count == 0 then return nil end
    local merchantOpenOK, merchantOpen = call(ns.Merchant and ns.Merchant.IsOpen)
    local rows = {}
    for _, reagent in ipairs(reagents) do
        if type(reagent) ~= "table" or (issecretvalue and issecretvalue(reagent))
            or not positiveInteger(reagent.itemID) or not positiveInteger(reagent.quantity) then return nil end
        local itemID = reagent.itemID
        local ok, name = call(ns.ItemName, itemID)
        if not ok or not readableName(name) then name = L.ITEM_FALLBACK:format(tostring(itemID)) end
        local bankOK, bank = call(ns.Stock and ns.Stock.BankCount, itemID)
        if not bankOK or not nonnegativeInteger(bank) then bank = nil end
        local vendorKnown = ns.vendorItems and ns.vendorItems[itemID] == true or nil
        local merchantOK, merchant = call(ns.Merchant and ns.Merchant.GetReagentSourceStock, itemID, true)
        if not merchantOK then merchant = vendorKnown end
        local vendorQuantity = nonnegativeInteger(merchant) and merchant or nil
        local vendorHere = merchant == "here" or nil
        local vendor
        if vendorHere or merchant == true then vendor = true
        elseif vendorQuantity ~= nil then vendor = vendorQuantity > 0
        elseif merchant == false then vendor = false end
        local vendorUnverified = merchantOpenOK and merchantOpen == true
            and (merchant == nil or merchant == true) or nil
        rows[#rows + 1] = {
            itemID = itemID, name = name, needed = reagent.quantity, bags = API.ReadBagCount(itemID), bank = bank,
            vendor = vendor, vendorKnown = vendorKnown, vendorQuantity = vendorQuantity,
            vendorHere = vendorHere, vendorUnverified = vendorUnverified,
        }
    end
    return rows
end

-- The catalogue can identify learned recipes before Alchemy opens. Use the
-- open personal profession or remembered cooldowns to report availability.
-- A planner read can see a recipe as available before this pass consumes the
-- elapsed deadline. Reading it here takes that notification exactly once.
function API.ReadTransmutationCooldowns(readLive)
    local saved = savedEnds()
    local moment = now()
    if not moment or type(CraftAutoBuyDB) ~= "table" then return {} end
    local names = CraftAutoBuyDB.transmutationNames
    if type(names) ~= "table" then
        names = {}
        CraftAutoBuyDB.transmutationNames = names
    end
    local key
    if readLive and C_TradeSkillUI and C_TradeSkillUI.GetRecipeCooldown
        and not (ns.IsProfessionClosed and ns.IsProfessionClosed()) and API.IsOwnProfession() then
        local active = API.GetProfessionKey()
        if API.GetProfessionParentKey(active) == 171 then key = active end
    end
    local recipes = readLive and ns.Catalogue and ns.Catalogue.GetRecipes(171)
    local verifiedDurations = hasCategoryDurationData()
    local cast = verifiedDurations and CraftAutoBuyDB.transmutationCategoryCast
    if type(cast) ~= "table" or not positiveInteger(cast.recipeID) or not categorySeconds[cast.recipeID] then cast = nil end
    local liveCategoryReady, liveCategoryRunning
    local rows = {}
    for id in pairs(transmutationIDs) do
        local info = key and transmutationInfo(id, key)
        local cachedRecipe = recipes and recipes[id]
        local pendingRestore = saved and saved ~= restoredFrom and ordinaryNumber(saved[id])
        local blocked, hasCharges = pendingRestore, nil
        if info then
            local limit, reason, charged = recipeLimit(id)
            blocked, hasCharges = limit == 0, charged
            if categorySeconds[id] then
                if not blocked then liveCategoryReady = true
                elseif reason == L.RECIPE_ON_COOLDOWN and (cooldownEnds[id] or moment) > moment then
                    liveCategoryRunning = true
                end
            end
        end
        local ends = cooldownEnds[id]
        local previousName = names[id]
        local hasCooldown = (info or cachedRecipe) and (hasCharges or baseCooldown(id) > 0
            or (verifiedDurations and categorySeconds[id]))
        local remembered = ends or readableName(previousName)
        if remembered or pendingRestore or hasCooldown or (cast and cast.recipeID == id) then
            local availabilityKnown = remembered or (info and not blocked)
            local name = info and info.name or cachedRecipe and cachedRecipe.name
            if not readableName(name) and not readableName(previousName) then
                local ok, spellName = call(C_Spell and C_Spell.GetSpellName, id)
                if ok then name = spellName end
            end
            if not readableName(name) then
                name = ns.Locale.CachedName(previousName, "RECIPE_FALLBACK", id)
            elseif availabilityKnown then
                -- A catalogue name alone cannot establish a ready state on the
                -- next tick, or after reloading the interface.
                names[id] = name
            end
            local remaining = ends and ends - (now() or moment)
            local finished = remaining and remaining <= 0 and not blocked
            if finished then
                estimatedTransmutations[id] = nil
                setCooldownEnd(id, nil)
            end
            rows[#rows + 1] = {
                id = id, name = name, professionKey = 171, finished = finished,
                remaining = remaining and remaining > 0 and remaining or (availabilityKnown and not blocked and 0 or nil),
            }
        end
    end
    -- Complete all live reads before projecting a shared deadline. Only rows
    -- already identified for this character take part. Inferred time never
    -- enters recipeCooldowns, RecipeLimits or the completion alert queue.
    if not verifiedDurations then return rows end
    moment = now() or moment
    local estimate, unverified, completedCast = categoryEstimate(moment, cast, liveCategoryReady, liveCategoryRunning)
    local sharedRemaining = math.max(estimate or 0, scaleRemaining(moment, saved, liveCategoryReady, liveCategoryRunning))
    for _, row in ipairs(rows) do
        if categorySeconds[row.id] and row.remaining then sharedRemaining = math.max(sharedRemaining, row.remaining) end
    end
    if sharedRemaining > 0 or unverified or completedCast then
        for _, row in ipairs(rows) do
            if categorySeconds[row.id] and (sharedRemaining > 0 or unverified) then
                row.remaining = sharedRemaining > 0 and sharedRemaining or nil
                row.finished = nil
            elseif row.id == completedCast then
                -- Only the successful transmutation owns the estimate.
                -- Onyxia Scale has no widget row and cannot raise an alert.
                row.remaining, row.finished = 0, true
                names[row.id] = row.name
            end
        end
    end
    return rows
end

-- Snapshot on demand for one plan/maximum. Charges can change without a bag
-- event and belong to the active profession, never to saved recipe records.
-- A profession that is not open is not asked: its recipes are limited by what
-- the spells and this session's readings tell (rememberedLimit). Without the
-- spell cooldown API nothing is known of them, and there is no limit, as before.
function API.RecipeLimits(key, reasons)
    if not key then return nil end
    local live = C_TradeSkillUI and C_TradeSkillUI.GetRecipeCooldown and API.IsOwnProfession()
    if live then
        local active = API.GetProfessionKey()
        live = active and (key == active or API.GetProfessionParentKey(key) == API.GetProfessionParentKey(active))
    end
    if not live and type(GetSpellBaseCooldown) ~= "function" then return nil end
    return setmetatable({}, {__index = function(limits, id)
        local value, reason
        if live then value, reason = recipeLimit(id) else value, reason = rememberedLimit(id) end
        if reasons then reasons[id] = reason end
        if value == nil then value = math.huge end
        rawset(limits, id, value)
        return value
    end})
end

function API.RecipeReady(recipeID, executions)
    local recipe, reason = API.GetRecipe(recipeID)
    if not recipe then return false, reason end
    if not recipe.supported then return false, recipe.reason end
    local infoOK, info = call(C_TradeSkillUI.GetRecipeInfo, recipeID)
    if not infoOK or not info or not info.learned then return false, L.RECIPE_NOT_LEARNED end
    if info.disabled then return false, info.disabledReason or L.RECIPE_UNAVAILABLE end
    local limit, blocked = recipeLimit(recipeID)
    if limit and (executions or 1) > limit then return false, blocked end
    if C_TradeSkillUI.GetRecipeRequirements then
        local ok, requirements = call(C_TradeSkillUI.GetRecipeRequirements, recipeID)
        if not ok or arraySize(requirements) == nil then return false, L.CRAFT_REQUIREMENTS_UNAVAILABLE end
        local missingRequirement
        for _, requirement in ipairs(requirements) do
            if type(requirement) ~= "table" or type(requirement.met) ~= "boolean"
                or (issecretvalue and issecretvalue(requirement.met)) then
                return false, L.CRAFT_REQUIREMENTS_UNAVAILABLE
            end
            if requirement.met == false and not missingRequirement then
                missingRequirement = requirement
            end
        end
        -- Forever requirements cover SpellFocus (station), Totem (tool) and
        -- Area (location). This diagnostic never authorizes an actual craft;
        -- callers may use it solely to prepare purchases for a later click.
        if missingRequirement then
            local name = missingRequirement.name
            if type(name) ~= "string" or (issecretvalue and issecretvalue(name)) or name == "" then name = nil end
            local function formatReason()
                return L.REQUIREMENT_NEEDED:format(name or L.REQUIREMENT_TOOL_OR_LOCATION)
            end
            return false, formatReason(), "requirements", formatReason
        end
    end
    -- Forever's native validation rejects an explicitly uncraftable recipe.
    -- Keep missing station/tool diagnostics above so the purchase-only action
    -- remains available when those requirements are the reason it is blocked.
    if not (issecretvalue and issecretvalue(info.craftable)) and info.craftable == false then
        return false, info.disabledReason or L.RECIPE_UNAVAILABLE
    end
    return true
end

function API.Craft(recipeID, crafts)
    if ns.BankTransfer and ns.BankTransfer.IsBusy and ns.BankTransfer.IsBusy() then
        return false, L.BANK_TRANSFER_BUSY
    end
    if not positiveInteger(crafts) then return false, L.INVALID_QUANTITY end
    if InCombatLockdown and InCombatLockdown() then return false, L.CRAFT_SUSPENDED_COMBAT end
    local ready, reason, _, formatReason = API.RecipeReady(recipeID, crafts)
    if not ready then return false, reason, nil, formatReason end
    local recipe, readError = API.GetRecipe(recipeID)
    if not recipe then return false, readError end
    if crafts > 1 and not recipe.canCreateMultiple then return false, L.RECIPE_SINGLE_CRAFT_ONLY end
    for _, reagent in ipairs(recipe.reagents) do
        local held = (API.ReadBagCount or API.CountItem)(reagent.itemID)
        if held == nil then return false, L.INVENTORY_UNAVAILABLE end
        if held < reagent.quantity * crafts then return false, L.REAGENTS_MISSING_BAGS end
    end
    observeCraftRejections()
    local previous, dispatch = craftDispatch, {}
    craftDispatch = dispatch
    local ok, result = call(C_TradeSkillUI.CraftRecipe, recipeID, crafts, recipe.craftingReagents)
    craftDispatch = previous
    if dispatch.blocked then
        if ns.Print then ns.Print(L.CRAFT_CLIENT_BLOCKED) end
        return false, L.CRAFT_CLIENT_BLOCKED, "protected"
    end
    if not ok then
        local detail = result and tostring(result)
        local function formatError() return L.CRAFT_REFUSED_REASON:format(detail or L.API_UNAVAILABLE) end
        return false, formatError(), nil, formatError
    end
    if result == false then return false, L.CRAFT_REFUSED end
    -- Success means the call was accepted, not that the cast completed. The queue
    -- must await the player's spell and inventory events before advancing.
    return true
end

-- Read-only eligibility for the client's supported out-of-combat macro button.
-- Unknown cast identity must never authorize stopping an unrelated player spell.
function API.CanStopCraft(recipeID)
    if not positiveInteger(recipeID) or (ns.InCombat and ns.InCombat())
        or (InCombatLockdown and InCombatLockdown()) then
        return false, L.CRAFT_STOP_UNCONFIRMED, "unavailable"
    end
    local casting, channeling = {call(UnitCastingInfo, "player")}, {call(UnitChannelInfo, "player")}
    if not casting[1] or not channeling[1] then
        return false, L.CRAFT_STOP_UNCONFIRMED, "unavailable"
    end
    local active = false
    for index, info in ipairs({casting, channeling}) do
        local name, tradeskill, spellID = info[2], info[7], info[index == 1 and 10 or 9]
        if issecretvalue and (issecretvalue(name) or issecretvalue(tradeskill) or issecretvalue(spellID)) then
            return false, L.CRAFT_STOP_UNCONFIRMED, "unavailable"
        end
        if name ~= nil then
            if type(name) ~= "string" or name == "" or not positiveInteger(spellID)
                or type(tradeskill) ~= "boolean" then
                return false, L.CRAFT_STOP_UNCONFIRMED, "unavailable"
            end
            if not tradeskill or spellID ~= recipeID then
                return false, L.CRAFT_STOP_OTHER_ACTION, "other_action"
            end
            active = true
        end
    end
    if not active then return false, L.CRAFT_STOP_UNCONFIRMED, "unavailable" end
    return true
end

-- Retained for callers that need the failure diagnostic. An ordinary Lua
-- handler cannot stop a cast on Forever; only the native macro action may do it.
function API.StopCraft(recipeID)
    local eligible, reason, kind = API.CanStopCraft(recipeID)
    if not eligible then return false, reason, kind end
    return false, L.CRAFT_STOP_UNCONFIRMED, "secure_action_required"
end
