local _, ns = ...
local L = ns.L

-- /cab debug only: an in-memory log of the craft batches CAB submits, so that
-- a missing confirmation can be explained afterwards. It decides nothing and
-- changes nothing. Core reports each event it read and what it did with it.
-- Nothing is saved, so a reload or a logout clears it; newer batches push
-- older ones out (2 summaries, 32 entries). It holds no name, GUID, link or
-- money: spell and item IDs, counts, container indices (bags0-4/bag5) and the
-- bag slot of ITEM_PUSH (0 = backpack, otherwise the bag's equipment slot,
-- container + 30: the reagent bag is 35), seconds
-- since each batch's click and the last four characters of a cast GUID.
-- A value the client hides is shown as "sec"; a measure that a failed or
-- hidden read leaves unknown is shown as "?", never as a zero.
local Trace = {}
ns.CraftTrace = Trace

local CAPACITY = 32     -- entries kept; the oldest is dropped first
local PER_LINE = 8      -- entries per chat line
local KEPT_BATCHES = 2  -- batch summaries kept and shown
local WATCH = 30        -- seconds a closed batch's own spell stays logged
local MAX_SLOTS = 200   -- a larger container is not read slot by slot

local entries, last, total = {}, 0, 0
local batches, serial = {}, 0
-- A refusal gets its own summary, but the incomplete batch still belongs to
-- Core. Match the exact record, even on a retry of the same recipe. Weak keys
-- keep the log from retaining Core's records and the full GUIDs inside them.
local byRecord = setmetatable({}, {__mode = "k"})
local observed
local frame
local unheard = {}      -- codes of the events the client refused to the log's frame

local function clock()
    local ok, value = pcall(GetTime)
    return ok and type(value) == "number" and value or 0
end

local function secret(value) return issecretvalue ~= nil and issecretvalue(value) == true end

-- A printable value: "sec" for a secret, "nil", or the number or boolean.
local function show(value)
    if secret(value) then return "sec" end
    local kind = type(value)
    if kind == "number" or kind == "boolean" or kind == "nil" then return tostring(value) end
    return "?"
end

local function shortGUID(value)
    if secret(value) then return "sec" end
    if value == nil then return "-" end
    if type(value) ~= "string" then return "?" end
    return value:sub(-4)
end

local function current() return observed end

local function watched(batch)
    return batch and batch.watchUntil and clock() <= batch.watchUntil
end

local function previousBatch()
    local closed = ns.job and ns.job.lastClosed
    local batch = closed and byRecord[closed]
    return watched(batch) and batch or nil
end

local function add(text)
    local batch = current()
    local previous = entries[last]
    if previous and previous.batch == batch and previous.text == text then
        previous.times = previous.times + 1
        return
    end
    last = last % CAPACITY + 1
    entries[last] = {time = clock(), batch = batch, text = text, times = 1}
    total = total + 1
end

local function count(key, amount)
    local batch = current()
    if batch then batch.counts[key] = (batch.counts[key] or 0) + (amount or 1) end
end

local function watching()
    return (ns.job and ns.job.pending) ~= nil or watched(current())
end

-- The client's queue of repeats still to cast in the current series.
local function recasts()
    local read = C_TradeSkillUI and C_TradeSkillUI.GetRemainingRecasts
    if type(read) ~= "function" then return "-" end
    local ok, value = pcall(read)
    if not ok or value == nil then return "?" end
    return show(value)
end

-- A measure adds up several reads: one unknown read (nil) makes the whole
-- measure unknown, never a smaller number shown as certain.
local function plus(sum, value)
    if sum == nil or value == nil then return nil end
    return sum + value
end

local function known(value) return value == nil and "?" or tostring(value) end

-- The product's stack in one slot: 0 for an empty slot or another item, nil
-- when the slot cannot be read. A hidden table is never indexed.
local function slotCount(bag, slot, itemID)
    local info = C_Container.GetContainerItemInfo(bag, slot)
    if secret(info) then return nil end
    if info == nil then return 0 end
    if type(info) ~= "table" then return nil end
    local id = info.itemID
    if secret(id) or type(id) ~= "number" then return nil end
    if id ~= itemID then return 0 end
    local stack = info.stackCount
    if secret(stack) or type(stack) ~= "number" then return nil end
    return stack
end

-- The product held in one container, nil as soon as one slot is unknown.
-- Read under pcall by bagSplit, like freeIn: a read that raises is unknown.
local function heldIn(bag, itemID)
    local size = C_Container.GetContainerNumSlots(bag)
    if secret(size) or type(size) ~= "number" or size < 0 or size > MAX_SLOTS then return nil end
    local sum = 0
    for slot = 1, size do
        local held = slotCount(bag, slot, itemID)
        if held == nil then return nil end
        sum = sum + held
    end
    return sum
end

-- A container's free slots, nil when the read is hidden.
local function freeIn(bag)
    local slots = C_Container.GetContainerNumFreeSlots(bag)
    if secret(slots) or type(slots) ~= "number" then return nil end
    return slots
end

-- The product counted slot by slot, ordinary bags apart from the reagent bag,
-- and the free slots: compared with the client's own count, it shows whether
-- a container is left out, and whether the bags were full. Each of the four
-- measures is "?" alone when one of its own reads fails or is hidden.
local function bagSplit(itemID)
    local inventory = ns.StockInventory
    local list = inventory and inventory.GetBagIDs
    local okIDs, ids = false, nil
    if type(list) == "function" then okIDs, ids = pcall(list) end
    if not okIDs or type(ids) ~= "table" or type(C_Container) ~= "table" then return "bags=?" end
    local reagent = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag
    local ordinary, special, free, freeSpecial = 0, 0, 0, 0
    for _, bag in ipairs(ids) do
        local okHeld, held = pcall(heldIn, bag, itemID)
        local okFree, slots = pcall(freeIn, bag)
        if not okHeld then held = nil end
        if not okFree then slots = nil end
        if bag == reagent then special, freeSpecial = plus(special, held), plus(freeSpecial, slots)
        else ordinary, free = plus(ordinary, held), plus(free, slots) end
    end
    if reagent ~= nil then
        return ("bags0-4=%s bag5=%s free0-4=%s free5=%s"):format(known(ordinary), known(special),
            known(free), known(freeSpecial))
    end
    return ("bags=%s free=%s"):format(known(ordinary), known(free))
end

local CODES = {
    UNIT_SPELLCAST_START = "START", UNIT_SPELLCAST_SUCCEEDED = "SUCC",
    UNIT_SPELLCAST_FAILED = "FAIL", UNIT_SPELLCAST_INTERRUPTED = "INT",
}

-- The events of the log's own frame, with the codes its lines use.
local PLAYER_EVENTS = {
    {"UNIT_SPELLCAST_START", "START"}, {"UNIT_SPELLCAST_SUCCEEDED", "SUCC"},
    {"UNIT_SPELLCAST_FAILED", "FAIL"}, {"UNIT_SPELLCAST_INTERRUPTED", "INT"},
    {"UNIT_SPELLCAST_STOP", "STOP"}, {"UNIT_SPELLCAST_FAILED_QUIET", "QUIET"},
}
local CLIENT_EVENTS = {
    {"TRADE_SKILL_ITEM_CRAFTED_RESULT", "RES"}, {"ITEM_PUSH", "PUSH"}, {"TRADE_SKILL_CRAFT_BEGIN", "BEGIN"},
}

local function resultFields(data) return data.itemID, data.quantity, data.multicraft end

local function onEvent(_, event, ...)
    local batch = current()
    if not batch or not watching() then return end
    if CODES[event] then
        -- The client's own count of the recipe's cast events, received apart
        -- from Core: "raw" above Core's counts means Core lost some of them.
        local unit, _, spellID = ...
        -- This frame listens to the player alone (RegisterUnitEvent): a secret
        -- unit here is the player's own cast, which Core cannot read.
        if secret(unit) then count("raw" .. CODES[event] .. "-secret"); return end
        if unit ~= "player" or secret(spellID) or spellID ~= batch.recipeID then return end
        count("raw" .. CODES[event])
    elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_FAILED_QUIET" then
        local unit, castGUID, spellID = ...
        if secret(unit) or unit ~= "player" or secret(spellID) or spellID ~= batch.recipeID then return end
        if event == "UNIT_SPELLCAST_STOP" then count("STOP"); return end
        -- The raw notification is independent of Core's stricter decision.
        -- QUIET-END marks a confirmed interruption of this exact cast.
        count("QUIET")
        add("QUIET " .. shortGUID(castGUID) .. " rr" .. recasts())
    elseif event == "TRADE_SKILL_ITEM_CRAFTED_RESULT" then
        local data = ...
        if secret(data) or type(data) ~= "table" then count("RES?"); return end
        local ok, itemID, quantity, multicraft = pcall(resultFields, data)
        if not ok or secret(itemID) or secret(quantity) or secret(multicraft) then count("RES?"); return end
        -- RES and RESq add up the batch's product only; a result of another
        -- item is counted apart. Neither tells where a result came from.
        if itemID == batch.itemID then
            count("RES")
            if type(quantity) == "number" then count("RESq", quantity) end
        else
            count("RES-other")
        end
        if itemID ~= batch.itemID or quantity ~= batch.unit
            or (type(multicraft) == "number" and multicraft > 0) then
            add(("RES i%s q%s mc%s"):format(show(itemID), show(quantity), show(multicraft)))
        end
    elseif event == "ITEM_PUSH" then
        count("PUSH b" .. show((...)))
    elseif event == "TRADE_SKILL_CRAFT_BEGIN" then
        local spellID = ...
        if not secret(spellID) and spellID == batch.recipeID then count("BEGIN") end
    end
end

-- Created at the first batch: no frame, event or cost before CAB crafts.
-- Each event the client refuses to register is noted for /cab debug: its
-- absence from the log then says nothing about the batch.
local function ensureFrame()
    if frame then return end
    unheard = {}
    local ok, created = false, nil
    if type(CreateFrame) == "function" then ok, created = pcall(CreateFrame, "Frame") end
    -- A failed creation is tried again at the next batch.
    if ok then frame = created end
    if not (frame and frame.SetScript) then
        for _, list in ipairs({PLAYER_EVENTS, CLIENT_EVENTS}) do
            for _, event in ipairs(list) do unheard[#unheard + 1] = event[2] end
        end
        return
    end
    -- The player's casts only, never every unit's (raids).
    for _, event in ipairs(PLAYER_EVENTS) do
        if not (frame.RegisterUnitEvent and pcall(frame.RegisterUnitEvent, frame, event[1], "player")) then
            unheard[#unheard + 1] = event[2]
        end
    end
    for _, event in ipairs(CLIENT_EVENTS) do
        if not (frame.RegisterEvent and pcall(frame.RegisterEvent, frame, event[1])) then
            unheard[#unheard + 1] = event[2]
        end
    end
    frame:SetScript("OnEvent", function(...) pcall(onEvent, ...) end)
end

-- Core's reports. Each is called through pcall by Core.
function Trace.Click(pending)
    serial = serial + 1
    local previous = previousBatch()
    observed = {serial = serial, click = clock(), recipeID = pending.recipeID,
        itemID = pending.itemID, requested = pending.requested, unit = pending.unitOutput,
        counts = {}, logged = pending.lastCount}
    byRecord[pending] = observed
    batches[#batches + 1] = observed
    if #batches > KEPT_BATCHES then
        -- Repeated refusals replace each other, never the batch Core can reopen.
        table.remove(batches, batches[1] == previous and 2 or 1)
    end
    ensureFrame()
    add(("CLICK r%s n%s x%s c%s %s rr%s"):format(show(pending.recipeID), show(pending.requested),
        show(pending.unitOutput), show(pending.lastCount), bagSplit(pending.itemID), recasts()))
end

function Trace.Craft(accepted)
    local batch = current()
    if accepted or not batch then return end
    batch.result = "refused"
    add("REFUSED")
    -- Restore observation now, before the next raw event reaches either
    -- frame. A result or item push may even arrive before Core reopens it.
    observed = previousBatch() or batch
end

-- The last cast to start may already have ended while others remain open.
-- Keep the last-followed field distinct and list at most four open suffixes.
local function openCasts(pending)
    local open = pending and pending.open
    if not open or not next(open) then return "" end
    local ids = {}
    for key in pairs(open) do
        ids[#ids + 1] = key:sub(1, 7) == "serial:" and "?" or shortGUID(key)
    end
    table.sort(ids)
    local extra = #ids > 4 and ("+" .. (#ids - 4)) or ""
    return " open=" .. table.concat(ids, ",", 1, math.min(4, #ids)) .. extra
end

-- outcome: what Core did with one of the player's cast events. "used" moved
-- the batch on; "duplicate", "guid" (another cast than the one followed),
-- "other" (another or a hidden spell ID, as received) and "idle" (no batch
-- waiting) were ignored.
function Trace.Spell(event, castGUID, spellID, outcome, pending)
    local batch = current()
    if not batch then return end
    if outcome == "idle" then
        if not watched(batch) or secret(spellID) or spellID ~= batch.recipeID then return end
    elseif outcome == "other" then
        -- The success of the recipe could carry another spell ID: keep other
        -- spells while the batch may still cast, not once it has ended.
        if not (ns.CraftBatchActive and ns.CraftBatchActive()) then return end
    end
    local code = CODES[event] or "?"
    if outcome == "used" then count(code .. "+")
    elseif outcome == "other" then
        -- A hidden spell ID is counted apart from a readable other spell: the
        -- summary keeps the difference once the entries are pushed out.
        count(code .. (secret(spellID) and "-secret" or "-other"))
    else count(code .. "-" .. outcome) end
    local text = code .. " " .. shortGUID(castGUID)
    if outcome == "used" then
        if code == "SUCC" then text = text .. " s" .. show(pending and pending.successes) end
        text = text .. " rr" .. recasts()
    elseif outcome == "guid" then
        text = text .. " guid!" .. shortGUID(pending and pending.castGUID) .. openCasts(pending)
    elseif outcome == "other" then
        text = text .. " spell" .. show(spellID)
    else
        text = text .. " " .. outcome
    end
    add(text)
end

-- Every bag read of the product. Only a change is logged: the read runs
-- several times per second while a confirmation is awaited.
function Trace.Bag(value, lastCount, pending)
    local batch = current()
    if not batch then return end
    if value == nil then
        count("BAGnil")
        if batch.logged ~= "nil" then batch.logged = "nil"; add("BAG nil") end
        return
    end
    if value == batch.logged then return end
    batch.logged = value
    local delta = value - lastCount
    if delta > 0 then count("BAG+", delta) elseif delta < 0 then count("BAG-", -delta) end
    add(("BAG %d %+d r%s c%s"):format(value, delta, show(pending.received), show(pending.credited)))
end

local function closing(word, pending)
    local batch = current()
    if not batch then return end
    batch.watchUntil = clock() + WATCH
    -- A cancel after the confirmation delay keeps that delay in the summary.
    batch.result = batch.result == "timeout" and ("timeout+" .. word) or word
    add(("%s s%s r%s c%s %s rr%s"):format(word, show(pending.successes), show(pending.received),
        show(pending.credited), bagSplit(pending.itemID), recasts()))
end

function Trace.Settle(pending) closing(pending.stopped and "END-stop" or "END-done", pending) end
function Trace.Cancel(pending) closing("CANCEL", pending) end

function Trace.Timeout(pending)
    local batch = current()
    if batch then batch.result = "timeout" end
    add(("TIMEOUT s%s r%s c%s %s rr%s"):format(show(pending.successes), show(pending.received),
        show(pending.credited), bagSplit(pending.itemID), recasts()))
end

-- UPDATE_TRADESKILL_CAST_STOPPED, whether Core used it or not.
function Trace.TradeSkillStop(isScrapping, hadPending)
    if not current() or not (hadPending or watched(current())) then return end
    local scrapping = show(isScrapping)
    count(hadPending and "LOTSTOP" or "LOTSTOP-idle")
    add("LOTSTOP scrap=" .. scrapping .. (hadPending and "" or " idle"))
end

-- A Core event that changes the project while a confirmation is awaited.
function Trace.Note(word)
    if word == "REOPEN" then
        observed = ns.job and byRecord[ns.job.pending]
        if not observed then return end
        observed.result, observed.watchUntil = nil, nil
    end
    if current() then count(word); add(word) end
end

local function summary(batch)
    local keys = {}
    for key in pairs(batch.counts) do keys[#keys + 1] = key end
    table.sort(keys)
    local parts = {}
    for _, key in ipairs(keys) do parts[#parts + 1] = key .. "=" .. batch.counts[key] end
    return ("#%d r%s n%s x%s: %s; %s"):format(batch.serial, show(batch.recipeID), show(batch.requested),
        show(batch.unit), #parts > 0 and table.concat(parts, " ") or "-", batch.result or "open")
end

-- The client's count of the product, "?" when it cannot be read.
local function heldNow(itemID)
    local read = ns.API and ns.API.ReadBagCount
    if type(read) ~= "function" then return "?" end
    local ok, value = pcall(read, itemID)
    if not ok or value == nil then return "?" end
    return show(value)
end

local function barState(read)
    if type(read) ~= "function" then return "?" end
    local ok, name = pcall(read, "player")
    if not ok then return "?" end
    if secret(name) then return "sec" end
    return name ~= nil and "busy" or "idle"
end

-- The player's cast and channel bars: "busy" (a spell on either), "sec" (a
-- hidden one), "?" (a read failed) or "idle". CAB waits for all but "idle".
local function castBar()
    local cast, channel = barState(UnitCastingInfo), barState(UnitChannelInfo)
    for _, state in ipairs({"busy", "sec", "?"}) do
        if cast == state or channel == state then return state end
    end
    return "idle"
end

-- Read the basket's decision and the timestamp it actually used, without
-- remembering any bar seen only by /cab debug.
local function basketWait()
    local read = ns.Basket and ns.Basket.PeekCraftWait
    if type(read) ~= "function" then return "-" end
    local ok, reason, seen = pcall(read)
    if not ok then return "?" end
    if reason == nil then return "none", seen end
    if reason == L.WAIT_CRAFT_CONFIRMATION then return "craft", seen end
    if reason == L.BASKET_WAIT_CAST then return "bar", seen end
    if reason == L.BASKET_WAIT_CAST_GAP then return "gap", seen end
    return "other", seen
end

local function sinceCast(seen)
    if type(seen) ~= "number" then return "-" end
    return ("%.1f"):format(clock() - seen)
end

-- The live state of a batch's product and of the project, read now.
local function snapshot(batch)
    local pending = ns.job and ns.job.pending
    local reason, seen = basketWait()
    return (" | now +%.1f count=%s %s rr%s cast=%s pending=%s craftwait=%s sincecast=%s"):format(
        clock() - batch.click, heldNow(batch.itemID), bagSplit(batch.itemID), recasts(), castBar(),
        pending and "yes" or "no", reason, sinceCast(seen))
end

-- At most 7 lines: the header, 2 batch summaries, 32 entries 8 per line.
function Trace.DebugLines()
    local lines = {}
    local batch = current()
    if not batch then return lines end
    local kept = math.min(total, CAPACITY)
    lines[1] = L.DEBUG_CRAFT_LOG:format(kept, total)
    if #unheard > 0 then
        lines[1] = lines[1] .. " " .. L.DEBUG_CRAFT_LOG_UNHEARD:format(table.concat(unheard, " "))
    end
    for _, each in ipairs(batches) do
        local ok, text = pcall(summary, each)
        if not ok then text = "#" .. each.serial .. " ?" end
        if each == batch then
            -- Read apart from the history: if the live state raises, the
            -- summaries and entries are still shown.
            local read, live = pcall(snapshot, each)
            text = text .. (read and live or (" | now +%.1f ?"):format(clock() - each.click))
        end
        lines[#lines + 1] = text
    end
    local line, shown, seen = {}, nil, 0
    local first = total > CAPACITY and last % CAPACITY + 1 or 1
    for offset = 0, kept - 1 do
        local entry = entries[(first - 1 + offset) % CAPACITY + 1]
        local prefix = ""
        if entry.batch ~= shown then
            shown = entry.batch
            prefix = "#" .. (shown and shown.serial or 0) .. " "
        end
        local time = shown and entry.time - shown.click or 0
        line[#line + 1] = ("%s%+.1f %s%s"):format(prefix, time, entry.text,
            entry.times > 1 and (" x" .. entry.times) or "")
        seen = seen + 1
        if #line == PER_LINE or seen == kept then
            lines[#lines + 1] = table.concat(line, " | ")
            line = {}
        end
    end
    return lines
end
