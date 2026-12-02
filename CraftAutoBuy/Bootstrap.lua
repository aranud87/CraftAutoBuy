local _, ns = ...
local L = ns.L
local Bootstrap = {}
ns.Bootstrap = Bootstrap

local SCHEMA, INTERVAL, RETRY, CHUNK = 1, 0.10, 2, 5
local state, database, current, total, done = nil, nil, nil, 0, 0
local professions, missing = {}, {}
local dirty, waiting, nextStepAt, retryAt, lastReason = true, false, 0, 0, nil
local manualBuild, manualPending = false, false
local professionRetry = {}
local provisionalBuild, scanFinished, nativeReview = nil, false, {}
local provisionalFailures = {}
local lastKey, lastRecipe, lastProgress, lastTotal

if ns.Locale and ns.Locale.OnChanged then
    ns.Locale.OnChanged(function(translate)
        lastReason = translate(lastReason)
        if current then
            -- A provisional scan can span a language change. Its eventual
            -- catalogue update still needs to recognize temporary failures.
            current.failed = translate(current.failed)
            for _, recipe in pairs(current.recipes or {}) do
                if recipe.reason then recipe.reason = translate(recipe.reason) end
            end
        end
    end)
end

local function text(value)
    return type(value) == "string" and value ~= ""
        and not (issecretvalue and issecretvalue(value)) and value or nil
end

local function character()
    if type(UnitGUID) ~= "function" then return nil end
    local ok, value = pcall(UnitGUID, "player")
    return ok and text(value) or nil
end

local function clock()
    return type(GetTime) == "function" and GetTime() or 0
end

local function busy()
    return ns.job or ns.pendingStart or ns.bankConfirmation
        or (type(IsLoggedIn) == "function" and not IsLoggedIn())
        or (ns.InCombat and ns.InCombat())
        or (InCombatLockdown and InCombatLockdown())
        or (ns.Merchant and ns.Merchant.IsBusy and ns.Merchant.IsBusy())
end

local function ensureState()
    if type(CraftAutoBuyDB) ~= "table" then CraftAutoBuyDB = {} end
    local locale = ns.Locale.GetClientLocale()
    local guid = character()
    if database == CraftAutoBuyDB and state == CraftAutoBuyDB.initialization
        and state.clientLocale == locale and (not guid or state.character == guid) then return end
    local saved = CraftAutoBuyDB.initialization
    local valid = type(saved) == "table" and saved.schema == SCHEMA
        and saved.clientLocale == locale and (not guid or not saved.character or saved.character == guid)
    state = {schema = SCHEMA, clientLocale = locale, character = guid or (valid and saved.character or nil),
        complete = false, professions = {}}
    -- Existing recipe records remain authoritative. This marker is never a
    -- reason to clear a 1.0.0 catalogue, bank evidence or preferences.
    CraftAutoBuyDB.initialization, database = state, CraftAutoBuyDB
    current, total, done, professions, missing = nil, 0, 0, {}, {}
    dirty, waiting, nextStepAt, retryAt, lastReason = true, false, 0, 0, nil
    manualBuild, manualPending = false, false
    professionRetry = {}
    provisionalBuild, scanFinished, nativeReview, provisionalFailures = nil, false, {}, {}
    lastKey, lastRecipe, lastProgress, lastTotal = nil, nil, 0, 0
end

local function reconcile()
    local indexBuild, clientBuild, interface, candidates = ns.API.GetRecipeIndexBuild()
    local known, complete = ns.API.GetProfessions()
    professions = type(known) == "table" and known or {}
    local unscanned = ns.Catalogue.MissingProfessions(true, professions)
    provisionalBuild = candidates and clientBuild or nil
    nativeReview = provisionalBuild and unscanned or {}
    local wanted = {}
    for _, entry in ipairs(unscanned or {}) do wanted[entry.key] = true end
    missing, total, done = {}, #professions, 0
    local active
    for _, entry in ipairs(professions) do
        if wanted[entry.key] then
            state.professions[entry.key] = nil
            if provisionalBuild and (professionRetry[entry.key] == math.huge
                or ns.Catalogue.HasProvisionalRead(entry.key, clientBuild, interface, candidates)) then
                done = done + 1
            else
                missing[#missing + 1] = entry
                if current and current.professionKey == entry.key then active = true end
            end
        else
            done = done + 1
            state.professions[entry.key] = true
        end
    end
    if current and not active then current = nil end
    manualBuild = clientBuild ~= nil and indexBuild == nil and candidates == nil
    manualPending = manualBuild and (complete ~= true or #missing > 0)
    scanFinished = (indexBuild ~= nil or candidates ~= nil) and complete == true and #missing == 0
    state.complete = scanFinished and #nativeReview == 0
    dirty = false
    return complete == true
end

function Bootstrap.Init()
    ensureState()
    reconcile()
    return state
end

function Bootstrap.Wake()
    ensureState()
    dirty = true
    -- Waking can update the view, but cannot bypass an API retry delay.
    nextStepAt = 0
end

function Bootstrap.OnRecipeLearned(recipeID, baseRecipeID)
    local affected = ns.Catalogue.InvalidateLearnedRecipe(recipeID, baseRecipeID)
    if not affected or not next(affected) then return end
    Bootstrap.Wake()
    for key in pairs(affected) do
        professionRetry[key], provisionalFailures[key] = nil, nil
        if current and current.provisional and current.professionKey == key then current.restartRequested = true end
    end
end

function Bootstrap.IsPending()
    ensureState()
    return not scanFinished
end

local function missingNames(entries)
    local names = {}
    for _, entry in ipairs(entries or missing) do names[#names + 1] = text(entry.name) or ns.API.ProfessionName(entry.key) end
    return table.concat(names, ", ")
end

function Bootstrap.ManualStatusText()
    ensureState()
    if provisionalBuild and scanFinished and #nativeReview > 0 then
        return L.CATALOG_PROVISIONAL_BUILD:format(tostring(provisionalBuild), missingNames(nativeReview))
    end
    if not manualBuild then return nil end
    if #missing == 0 then return L.CATALOG_MANUAL_BUILD end
    return L.CATALOG_MANUAL_BUILD .. " " .. L.CATALOG_MANUAL_OPEN:format(missingNames())
end

function Bootstrap.StatusText()
    ensureState()
    if state.complete then return nil end
    if manualBuild or (provisionalBuild and scanFinished) then return Bootstrap.ManualStatusText() end
    if waiting then
        local names = missingNames()
        if lastReason == L.CATALOG_VERIFY_HELP then
            return L.CATALOG_OPEN_PROFESSIONS .. " " .. names
        end
        return L.INITIALIZATION_WAITING:format(names ~= "" and names or L.LOADING_PROFESSION)
    end
    return L.INITIALIZING_RECIPES:format(done, total)
end

function Bootstrap.GetState()
    ensureState()
    local workTotal = current and (current.total or 0) * 2 or 0
    local workDone = current and (current.phase == "verify"
        and (current.total + (current.verifyCursor or 1) - 1) or (current.progress or 0)) or 0
    return {complete = state.complete, done = done, total = total, waiting = waiting,
        manual = manualBuild, manualPending = manualPending, provisional = provisionalBuild ~= nil,
        scanFinished = scanFinished, needsNativeReview = #nativeReview > 0,
        workDone = workDone, workTotal = workTotal,
        professionKey = current and current.professionKey or lastKey,
        recipeID = current and current.ids and current.ids[current.cursor] or lastRecipe,
        progress = current and current.progress or lastProgress or 0,
        recipeTotal = current and current.total or lastTotal or 0,
        lastReason = lastReason}
end

local function refresh()
    if ns.Refresh then ns.Refresh() end
end

local function waitForData(time, reason, key, manual)
    local changed = not waiting or lastReason ~= reason
    key = key or (current and current.professionKey)
    if key then
        if provisionalBuild then
            provisionalFailures[key] = (provisionalFailures[key] or 0) + 1
            manual = manual or provisionalFailures[key] >= 3
        end
        -- An unavailable index for this build/profession needs a native scan.
        professionRetry[key] = manual and math.huge or time + RETRY
    else retryAt = time + RETRY end
    current, waiting, lastReason = nil, true, reason
    if changed then refresh() end
end

function Bootstrap.Tick(time)
    ensureState()
    if scanFinished and not dirty then return end
    time = type(time) == "number" and time or clock()
    if time < nextStepAt or busy() then return end
    nextStepAt = time + INTERVAL
    local previouslyFinished, previousDone, previousReview = scanFinished, done, #nativeReview
    local previousManual, previousPending, previousTotal = manualBuild, manualPending, total
    local completeList = reconcile()
    if manualBuild then
        current, waiting, lastReason = nil, false, nil
        -- Wake on native reads and changes to known professions. Retry only
        -- while the game still owes us the character's profession list.
        nextStepAt = completeList and math.huge or time + RETRY
        if not previousManual or previousPending ~= manualPending or previousDone ~= done or previousTotal ~= total then
            refresh()
        end
        return
    end
    if scanFinished then
        waiting, lastReason, current = false, nil, nil
        if not previouslyFinished or previousDone ~= done or previousReview ~= #nativeReview then refresh() end
        return
    end
    if time < retryAt then return end
    if not completeList or #missing == 0 then waitForData(time, L.LOADING_PROFESSION); return end
    if type(ns.API.BeginBackgroundScan) ~= "function" or type(ns.API.StepBackgroundScan) ~= "function" then
        waitForData(time, L.PROFESSION_API_UNAVAILABLE); return
    end
    if not current then
        local candidate
        for _, entry in ipairs(missing) do
            if time >= (professionRetry[entry.key] or 0) then candidate = entry; break end
        end
        if not candidate then
            local earliest = math.huge
            for _, entry in ipairs(missing) do earliest = math.min(earliest, professionRetry[entry.key]) end
            nextStepAt = earliest
            if earliest == math.huge and not waiting then
                waiting, lastReason = true, L.CATALOG_VERIFY_HELP
                refresh()
            end
            return
        end
        lastKey, lastRecipe, lastProgress, lastTotal = candidate.key, nil, 0, 0
        local ok, scan, reason, manual = pcall(ns.API.BeginBackgroundScan, candidate.key)
        if not ok or type(scan) ~= "table" then
            waitForData(time, ok and reason or L.RECIPES_LOADING, candidate.key, manual == true); return
        end
        current, waiting, lastReason = scan, false, nil
        refresh()
    end
    lastKey, lastRecipe = current.professionKey, current.ids and current.ids[current.cursor]
    lastProgress, lastTotal = current.progress or 0, current.total or 0
    local ok, recipes, complete, reason = pcall(ns.API.StepBackgroundScan, current, CHUNK)
    -- The synchronous learning event can also arrive inside a game API call.
    if current.restartRequested then current = nil; return end
    lastProgress = current.progress or lastProgress
    lastRecipe = current.ids and current.ids[current.cursor] or lastRecipe
    if not ok then waitForData(time, L.RECIPES_LOADING); return end
    if complete == true and type(recipes) == "table" then
        local key = current.professionKey
        local recorded
        if current.provisional then recorded = ns.Catalogue.RecordProvisional(current, recipes)
        else recorded = ns.Catalogue.Record(key, recipes, true) end
        if not recorded then waitForData(time, L.RECIPES_LOADING); return end
        professionRetry[key], provisionalFailures[key] = nil, nil
        current, waiting, lastReason = nil, false, nil
        reconcile()
        refresh()
    elseif reason then
        waitForData(time, reason)
    end
end
