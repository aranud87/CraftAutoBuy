local _, ns = ...
local Viewport = {}
ns.NativeSearchViewport = Viewport

local installed
-- Expanding the real list makes Blizzard acquire every row that fits.
-- Keep native virtualization on long lists instead of allocating all recipes.
-- Worst case: 3200 units of rows (at most 150 recipes of 21 units under one
-- header), all re-initialized by Blizzard after each craft
-- (ScrollBoxListView.lua:692-760).
local maxExtent = 3200
-- The real list is only enlarged through its anchors (SetAllPoints); leaving
-- gives its own size back. A row reads its width when Blizzard initializes it
-- and sizes its name from it (Blizzard_ProfessionsRecipeList.lua:349-353).

local function wheelStep(box, previous)
    -- One native notch moves (panExtent + spacing) * wheelPanScalar, capped by
    -- the scroll range (ScrollController.lua:152-154, ScrollBoxListView.lua:
    -- 646-670). The view computes panExtent once, so the step does not depend
    -- on the search or on CAB's frame. Fields only: GetPanExtent() would create
    -- that cache from add-on code.
    local view = box.GetView and box:GetView()
    local pan, scalar = view and view.panExtent, box.wheelPanScalar
    local padding = view and view.padding
    local spacing = type(padding) == "table" and padding.spacing or 0
    if type(pan) == "number" and pan > 0 and type(scalar) == "number" and scalar > 0 and type(spacing) == "number" then
        return (pan + spacing) * scalar
    end
    return previous
end

local function anchorLike(frame, points)
    frame:ClearAllPoints()
    for _, point in ipairs(points) do frame:SetPoint(unpack(point, 1, 5)) end
end

local function leave(state)
    if not state.saved then return end
    local saved, box = state.saved, state.box
    state.saved = nil
    if box:GetParent() == state.content then
        box:ClearAllPoints()
        box:SetParent(saved.parent)
        box:SetSize(saved.width, saved.height)
        anchorLike(box, saved.points)
        box:EnableMouseWheel(saved.wheel)
    end
    state.bar:SetShown(saved.barShown)
    state.clip:Hide()
    state.query, state.professionID = nil, nil
end

local function createViewport(state)
    local clip = CreateFrame("ScrollFrame", "CraftAutoBuySearchViewport", state.list, "UIPanelScrollFrameTemplate")
    clip:Hide()
    local content = CreateFrame("Frame", nil, clip)
    clip:SetScrollChild(content)
    local bar = clip.ScrollBar
    if bar then
        bar:ClearAllPoints()
        bar:SetPoint("TOPLEFT", clip, "TOPRIGHT", 1, -15)
        bar:SetPoint("BOTTOMLEFT", clip, "BOTTOMRIGHT", 1, 15)
    end
    state.clip, state.content = clip, content
end

local function enter(state, extent)
    local box = state.box
    if not state.clip then createViewport(state) end
    local saved = {parent = box:GetParent(), width = box:GetWidth(), height = box:GetHeight(),
        points = {}, wheel = box:IsMouseWheelEnabled(), barShown = state.bar:IsShown()}
    local offset = box:GetDerivedScrollOffset()
    for i = 1, box:GetNumPoints() do saved.points[i] = {box:GetPoint(i)} end
    if #saved.points == 0 then return end
    state.saved = saved
    -- Same distance per wheel notch as the native list (the template would
    -- otherwise move half of its height).
    state.step = wheelStep(box, state.step)
    if state.clip.ScrollBar then state.clip.ScrollBar.scrollStep = state.step end
    state.clip:SetSize(saved.width, saved.height)
    anchorLike(state.clip, saved.points)
    state.content:SetSize(saved.width, extent)
    state.clip:Show()
    box:EnableMouseWheel(false)
    box:ClearAllPoints()
    box:SetParent(state.content)
    box:SetAllPoints(state.content)
    state.bar:Hide()
    state.clip:UpdateScrollChildRect()
    state.clip:SetVerticalScroll(math.min(offset, math.max(0, extent - saved.height)))
end

local function resizeViewport(state, width, extent)
    local clip, content = state.clip, state.content
    if math.abs(content:GetWidth() - width) <= .5 and math.abs(content:GetHeight() - extent) <= .5 then return end
    local position = clip:GetVerticalScroll()
    local previousRange = clip:GetVerticalScrollRange()
    local atBottom = previousRange > 0 and position >= previousRange - .5
    content:SetSize(width, extent)
    clip:UpdateScrollChildRect()
    local range = clip:GetVerticalScrollRange()
    local target = atBottom and range or math.min(position, range)
    if math.abs(clip:GetVerticalScroll() - target) > .5 then clip:SetVerticalScroll(target) end
end

local function sync(state)
    if InCombatLockdown and InCombatLockdown() then return end
    local list, info = state.list, state.page.professionInfo
    local query = list:IsVisible() and list.SearchBox:GetText()
    -- An explicit recipe opening belongs to Blizzard's own list until the next
    -- rebuild without openRecipeID (Blizzard_ProfessionsFrame.lua:176-195).
    if not query or query == "" or not info or info.openRecipeID or not state.active() then
        leave(state)
        return
    end
    local box = state.box
    if state.saved and (query ~= state.query or info.professionID ~= state.professionID) then leave(state) end
    local height = state.saved and state.clip:GetHeight() or box:GetHeight()
    local extent = math.ceil(box:GetDerivedExtent())
    if height < 1 or extent <= height or extent > maxExtent then leave(state); return end
    if not state.saved then
        enter(state, extent)
        state.query, state.professionID = query, info.professionID
    else
        resizeViewport(state, state.clip:GetWidth(), extent)
    end
end

function Viewport.Install(page, active)
    local list = page.RecipeList
    if installed or not list or not list.ScrollBar or not list.SearchBox or not list.ScrollBox then return end
    local box = list.ScrollBox
    if not box.GetDerivedExtent or not box.GetDerivedScrollOffset or not box.IsMouseWheelEnabled
        or not box.SetParent or not box.GetNumPoints then return end
    local state = {page = page, list = list, box = box, bar = list.ScrollBar, active = active}
    local driver = CreateFrame("Frame", nil, list)
    driver:SetScript("OnHide", function()
        if state.saved and InCombatLockdown and InCombatLockdown() then
            driver:RegisterEvent("PLAYER_REGEN_ENABLED")
        else
            leave(state)
        end
    end)
    -- Hidden frames still receive events when their OnUpdate is suspended.
    driver:SetScript("OnEvent", function(self)
        if InCombatLockdown and InCombatLockdown() then return end
        self:UnregisterEvent("PLAYER_REGEN_ENABLED")
        leave(state)
    end)
    local time = 0
    driver:SetScript("OnUpdate", function(_, elapsed)
        time = time + elapsed
        if time >= .1 then
            time = 0
            sync(state)
        end
    end)
    installed = state
end
