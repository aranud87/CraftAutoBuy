local _, ns = ...
local Viewport = {}
ns.NativeSearchViewport = Viewport

local installed
function Viewport.IsExpanded(box)
    return installed and installed.box == box and installed.saved ~= nil
end
-- A one-unit FontString can be reported as 0.999999 or 1.000001 at UI scale.
local collapsedWidth = 1.01

function Viewport.CheckLabelAfterLayout(row, initialized)
    if not installed or not installed.pendingLabels then return end
    local label = row.Label
    if not label or not label.GetWidth or not row.Count then return end
    if not initialized then
        local width = label:GetWidth()
        if type(width) ~= "number" or (issecretvalue and issecretvalue(width)) or width > collapsedWidth then return end
        if installed.pendingLabels[row] then return end
    end
    -- The width read during Init may still belong to the frame's previous use.
    installed.pendingLabels[row] = installed.labelPass + 1
end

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
    state.pendingLabels = nil
    if box:GetParent() == state.content then
        box:ClearAllPoints()
        box:SetParent(saved.parent)
        box:SetSize(saved.width, saved.height)
        anchorLike(box, saved.points)
        box:EnableMouseWheel(saved.wheel)
    end
    state.bar:SetShown(saved.barShown)
    state.slider:Hide()
    state.clip:Hide()
    state.query, state.professionID = nil, nil
end

local function updateArrows(slider)
    local _, maximum = slider:GetMinMaxValues()
    local value = slider:GetValue()
    slider.ScrollUpButton:SetEnabled(value > .005)
    slider.ScrollDownButton:SetEnabled(maximum - value > .005)
end

local function createViewport(state)
    local clip = CreateFrame("Frame", "CraftAutoBuySearchViewport", state.list)
    clip:Hide()
    clip:SetClipsChildren(true)
    local content = CreateFrame("Frame", nil, clip)
    content:SetPoint("TOPLEFT", clip, "TOPLEFT", 0, 0)

    -- The slider is outside the clipped rectangle; both it and its arrows
    -- remain clickable without covering the recipe buttons.
    local slider = CreateFrame("Slider", "CraftAutoBuySearchViewportScrollBar", state.list, "UIPanelScrollBarTemplate")
    slider:SetScript("OnValueChanged", function(self, value)
        content:SetPoint("TOPLEFT", clip, "TOPLEFT", 0, value)
        updateArrows(self)
    end)
    slider:Hide()
    slider:SetPoint("TOPLEFT", clip, "TOPRIGHT", 0, -15)
    slider:SetPoint("BOTTOMLEFT", clip, "BOTTOMRIGHT", 0, 15)

    local function onWheel(_, delta)
        local step = slider.scrollStep or slider:GetHeight() / 2
        slider:SetValue(slider:GetValue() + (delta > 0 and -step or step))
    end
    clip:EnableMouseWheel(true)
    clip:SetScript("OnMouseWheel", onWheel)
    slider:EnableMouseWheel(true)
    slider:SetScript("OnMouseWheel", onWheel)
    for _, arrow in ipairs({slider.ScrollUpButton, slider.ScrollDownButton}) do
        arrow:EnableMouseWheel(true)
        arrow:SetScript("OnMouseWheel", onWheel)
    end

    -- Keep the two read-only measurements used by the in-game MV macro.
    function clip:GetVerticalScroll() return slider:GetValue() end
    function clip:GetVerticalScrollRange()
        local _, maximum = slider:GetMinMaxValues()
        return maximum
    end
    state.clip, state.content, state.slider = clip, content, slider
end

local function layoutContent(state, width, height, extent, initialOffset)
    local clip, content, slider = state.clip, state.content, state.slider
    if math.abs(content:GetWidth() - width) > .5 or math.abs(content:GetHeight() - extent) > .5 then
        content:SetSize(width, extent)
    end
    local range = math.max(0, extent - height)
    local previousRange = clip:GetVerticalScrollRange()
    if initialOffset == nil and math.abs(range - previousRange) <= .5 then return end

    local position = initialOffset or clip:GetVerticalScroll()
    if initialOffset == nil and previousRange > 0 and position >= previousRange - .5 then position = range end
    slider:SetMinMaxValues(0, range)
    slider:SetValue(math.max(0, math.min(position, range)))
    -- A changed range can enable an arrow even when the value stays the same.
    updateArrows(slider)
end

local function enter(state, extent, resumeOffset)
    local box = state.box
    if not state.clip then createViewport(state) end
    local saved = {parent = box:GetParent(), width = box:GetWidth(), height = box:GetHeight(),
        points = {}, wheel = box:IsMouseWheelEnabled(), barShown = state.bar:IsShown()}
    local offset = resumeOffset or box:GetDerivedScrollOffset()
    for i = 1, box:GetNumPoints() do saved.points[i] = {box:GetPoint(i)} end
    if #saved.points == 0 then return end
    state.saved = saved
    if state.repairLabelWidth then state.pendingLabels = {} end
    -- Same distance per wheel notch as the native list (the template would
    -- otherwise move half of its height).
    state.slider.scrollStep = wheelStep(box, state.slider.scrollStep)
    state.clip:SetSize(saved.width, saved.height)
    anchorLike(state.clip, saved.points)
    layoutContent(state, saved.width, saved.height, extent, offset)
    state.clip:Show()
    box:EnableMouseWheel(false)
    box:ClearAllPoints()
    box:SetParent(state.content)
    box:SetAllPoints(state.content)
    state.bar:Hide()
    state.slider:Show()
    -- Include rows that were already initialized before the list was enlarged.
    if state.pendingLabels and box.GetFrames then
        for _, row in ipairs(box:GetFrames()) do Viewport.CheckLabelAfterLayout(row, true) end
    end
end

local function sync(state)
    if InCombatLockdown and InCombatLockdown() then return end
    local filter = ns.NativeRecipeFilter
    local list, info = state.list, state.page.professionInfo
    local query = list:IsVisible() and list.SearchBox:GetText()
    -- An explicit recipe opening belongs to Blizzard's own list until the next
    -- rebuild without openRecipeID (Blizzard_ProfessionsFrame.lua:176-195).
    -- The list is never expanded under CAB's unlearned-recipes panel. Its
    -- position is kept for the same search when the panel goes away.
    local covered = filter and filter.CoversNativeList and filter.CoversNativeList()
    if not query or query == "" or not info or info.openRecipeID or not state.active() or covered then
        if not covered then
            state.resume = nil
        elseif state.saved and state.clip then
            state.resume = {query = state.query, professionID = state.professionID,
                offset = state.clip:GetVerticalScroll()}
        end
        leave(state)
        return
    end
    local box = state.box
    if state.saved and (query ~= state.query or info.professionID ~= state.professionID) then leave(state) end
    local height = state.saved and state.clip:GetHeight() or box:GetHeight()
    local extent = math.ceil(box:GetDerivedExtent())
    if height < 1 or extent <= height or extent > maxExtent then leave(state); return end
    state.labelPass = state.labelPass + 1
    if not state.saved then
        local resume = state.resume
        state.resume = nil
        local offset = resume and resume.query == query and resume.professionID == info.professionID
            and resume.offset or nil
        enter(state, extent, offset)
        state.query, state.professionID = query, info.professionID
    else
        layoutContent(state, state.clip:GetWidth(), height, extent)
    end
    if state.pendingLabels then
        for row, ready in pairs(state.pendingLabels) do
            if ready <= state.labelPass then
                -- Drop a pooled row whose geometry never resolves. Its next Init
                -- will queue it again if Blizzard reuses it during the search.
                if not state.repairLabelWidth(row, collapsedWidth) or state.labelPass - ready >= 50 then
                    state.pendingLabels[row] = nil
                end
            end
        end
    end
end

function Viewport.Install(page, active, repairLabelWidth)
    local list = page.RecipeList
    if installed or not list or not list.ScrollBar or not list.SearchBox or not list.ScrollBox then return end
    local box = list.ScrollBox
    if not box.GetDerivedExtent or not box.GetDerivedScrollOffset or not box.IsMouseWheelEnabled
        or not box.SetParent or not box.GetNumPoints then return end
    local state = {page = page, list = list, box = box, bar = list.ScrollBar,
        active = active, repairLabelWidth = repairLabelWidth, labelPass = 0}
    local driver = CreateFrame("Frame", nil, list)
    driver:SetScript("OnHide", function()
        -- Closing the window ends the search position kept for the unlearned panel.
        state.resume = nil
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
