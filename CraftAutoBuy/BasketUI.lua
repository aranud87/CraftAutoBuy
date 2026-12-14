local _, ns = ...
local L = ns.L
local UI = {}
ns.BasketUI = UI

-- The basket is its own window beside the merchant window: opaque, large
-- enough for a dozen offers without scrolling, one line per offer, movable
-- by its title (the place is kept per character, reset by double-clicking
-- the title). It belongs to the merchant window (a child of MerchantFrame),
-- so it closes with the visit; the "Basket" button under the merchant
-- window and its own close button show or hide it. The native shop, its
-- buyback tab and the money display stay visible and usable beside it: what
-- they buy is tracked by Merchant (noteNativePurchase). The window uses
-- neither ShowUIPanel nor UISpecialFrames: it stays out of Blizzard's panel
-- manager and Escape list. While a profession is open, keep its action
-- row clear without overwriting the player's saved basket position.
-- It wears the merchant window's own frame (Blizzard's ButtonFrameTemplate,
-- without the portrait: the merchant window beside it shows the NPC's): the
-- same gold border and title, stone background, marble inset under the list.
-- A template only builds the frame: it registers nothing with the panel
-- manager or the Escape list. Without it (another client), a plain opaque
-- backdrop.
local PANEL_WIDTH, PANEL_HEIGHT = 600, 520
local ROW_HEIGHT, ROW_WIDTH = 26, 554
local panel, toggle, keys, scroll, content, close, titleBar, cover, coverText
local title, headers, summary, reason, status, buy
-- The bottom zone (UI.Render): the list's inset (merchant window's frame) or
-- rule (plain window), the contents' shift, and the list's current bottom.
local listInset, plainRule, contentShift, listBottom
-- The bottom zone holds the report and the reason, just above the total
-- (BOTTOM_BASE); the list ends just above them.
local BOTTOM_BASE, BOTTOM_GAP = 40, 4
local rows = {}
local dirty = false
local renderedCraftWait = nil -- the craft wait reason the last render showed
local nativeOpen = false      -- whether the last render saw a native purchase being prepared
local press, dragging, positioned
local panelHeight, panelLift, atSavedPoint, droppedHeight = PANEL_HEIGHT, 0
local fittedBook, fitPending

local function Basket() return ns.Basket end

-- The basket's keyboard and Escape handling is built for the mouse UI (the
-- gamepad cursor reaches buttons under another frame): no basket window in
-- gamepad UI.
local function gamepad()
    return ns.Sidebar and ns.Sidebar.IsGamepadMode and ns.Sidebar.IsGamepadMode() or false
end

-- The basket lists the merchant's offers: it is never shown over the buyback
-- tab. MerchantFrame.selectedTab is only read (writing it would taint the
-- native merchant code that reads it).
local function onMerchantTab()
    local tab = MerchantFrame and MerchantFrame.selectedTab
    return tab == nil or tab == 1
end

-- Buy acts only from the shown view, on the merchant tab, in mouse UI.
function UI.IsUnavailable()
    return gamepad() or not (panel and panel:IsShown()) or not onMerchantTab()
end

local function text(parent, template, justify, width, height)
    local label = parent:CreateFontString(nil, "OVERLAY", template)
    label:SetJustifyH(justify or "LEFT")
    if width then label:SetWidth(width) end
    if height then label:SetHeight(height) end
    return label
end

local function colored(message, color)
    if not message or message == "" then return "" end
    return "|cff" .. color .. message .. "|r"
end

-- The merchant window's frame, when this client has it. C_XMLUtil says
-- whether a template exists without creating anything.
local function nativeFrameAvailable()
    if type(ButtonFrameTemplate_HidePortrait) ~= "function" then return false end
    local util = C_XMLUtil
    if type(util) ~= "table" or type(util.GetTemplateInfo) ~= "function" then return false end
    for _, name in ipairs({"ButtonFrameTemplate", "InsetFrameTemplate"}) do
        local ok, info = pcall(util.GetTemplateInfo, name)
        if not ok or info == nil then return false end
    end
    return true
end

-- The "Open the basket at merchants" option (CraftAutoBuy menu under the
-- merchant window): on unless the player unticked it.
local function autoOpen()
    return not (type(CraftAutoBuyDB) == "table" and CraftAutoBuyDB.basketAutoOpen == false)
end

local function savedShown(value)
    if type(CraftAutoBuyDB) ~= "table" then return end
    CraftAutoBuyDB.basketShown = value == true or nil
end

local function isEscape(key)
    if key == "ESCAPE" then return true end
    if GetBindingFromClick then
        local ok, action = pcall(GetBindingFromClick, key)
        return ok and action == "TOGGLEGAMEMENU"
    end
    return false
end

local function hideTooltip()
    if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
end

local function showRowTooltip(owner)
    local row = owner.row
    if not row or not row.view or not GameTooltip then return end
    local view = row.view
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if view.itemID and GameTooltip.SetItemByID then
        GameTooltip:SetItemByID(view.itemID)
    elseif GameTooltip.SetText then
        GameTooltip:SetText(view.name or "")
    end
    -- The full price and line total, also when a narrow column cuts them.
    if GameTooltip.AddDoubleLine then
        if view.priceText and view.priceText ~= "" then GameTooltip:AddDoubleLine(L.BASKET_COL_PRICE, view.priceText) end
        if view.cost and view.cost > 0 then GameTooltip:AddDoubleLine(L.BASKET_COL_TOTAL, Basket().Money(view.cost)) end
    end
    local extra = view.problemText or view.invalid
    if extra and GameTooltip.AddLine then GameTooltip:AddLine(extra, 1, 0.82, 0, true) end
    GameTooltip:Show()
end

local function step(row, direction)
    -- The offer under the button when it was pressed: losing the focus renders
    -- the list again, and a reordered merchant may put another offer on this
    -- row, also while the mouse button is held (pressedKey, OnMouseDown).
    local pressed = row.pressedKey
    row.pressedKey = nil
    local target = row.view and row.view.key
    -- A render still waiting for the next frame (a merchant update) is
    -- applied first: the checks below read the offer as it is now.
    if dirty then UI.Render() end
    -- The field shows the stepped value even if it still had the focus.
    if row.edit:HasFocus() then row.edit:ClearFocus() end
    local view = row.view
    if not target or not view or view.key ~= target then return end
    if pressed ~= nil and pressed ~= target then return end
    -- An offer that became unavailable meanwhile is not raised.
    if direction > 0 and view.problemText then return end
    Basket().Step(target, direction, view.offer and view.offer.stackCount)
end

-- One line per offer: icon and name, price, quantity field with its - and
-- + buttons, line total. Every other line is shaded.
local function createRow(index)
    local row = CreateFrame("Frame", nil, content)
    row:SetSize(ROW_WIDTH, ROW_HEIGHT)
    row:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row.shade = row:CreateTexture(nil, "BACKGROUND")
    row.shade:SetAllPoints(row)
    row.shade:SetColorTexture(1, 1, 1, index % 2 == 0 and 0.05 or 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(20, 20)
    row.icon:SetPoint("LEFT", row, "LEFT", 4, 0)
    row.name = text(row, "GameFontHighlight", "LEFT", 200, 20)
    row.name:SetPoint("LEFT", row, "LEFT", 30, 0)
    row.price = text(row, "GameFontHighlightSmall", "LEFT", 110, 20)
    row.price:SetPoint("LEFT", row, "LEFT", 236, 0)
    row.minus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.minus:SetSize(20, 20)
    row.minus:SetPoint("LEFT", row, "LEFT", 352, 0)
    row.minus:SetText("-")
    row.minus:SetScript("OnClick", function() step(row, -1) end)
    row.minus:HookScript("OnMouseDown", function(_, button)
        if button == nil or button == "LeftButton" then row.pressedKey = row.view and row.view.key end
    end)
    row.edit = CreateFrame("EditBox", nil, row, "InputBoxTemplate")
    row.edit:SetSize(46, 20)
    row.edit:SetPoint("LEFT", row, "LEFT", 380, 0)
    row.edit:SetAutoFocus(false)
    row.edit:SetMaxLetters(6)
    row.edit:SetJustifyH("CENTER")
    -- Typing goes to the offer the field had when it took the focus: if the
    -- list shifts under a focused field, its keys go nowhere until it is left.
    row.edit:SetScript("OnTextChanged", function(self, userInput)
        if userInput and row.view and row.view.key and row.view.key == self.focusKey then
            Basket().SetText(row.view.key, self:GetText())
        end
    end)
    row.edit:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    row.edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    row.edit:SetScript("OnEditFocusGained", function(self)
        self.focusKey = row.view and row.view.key
        if self.HighlightText then self:HighlightText() end
    end)
    row.edit:SetScript("OnEditFocusLost", function(self)
        self.focusKey = nil
        UI.Render()
    end)
    row.plus = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    row.plus:SetSize(20, 20)
    row.plus:SetPoint("LEFT", row, "LEFT", 430, 0)
    row.plus:SetText("+")
    row.plus:SetScript("OnClick", function() step(row, 1) end)
    row.plus:HookScript("OnMouseDown", function(_, button)
        if button == nil or button == "LeftButton" then row.pressedKey = row.view and row.view.key end
    end)
    row.total = text(row, "GameFontHighlightSmall", "RIGHT", 96, 20)
    row.total:SetPoint("RIGHT", row, "RIGHT", -4, 0)
    -- The item's tooltip over its icon and name, with the full price and total.
    row.hover = CreateFrame("Button", nil, row)
    row.hover:SetSize(230, ROW_HEIGHT)
    row.hover:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.hover.row = row
    row.hover:SetScript("OnEnter", showRowTooltip)
    row.hover:SetScript("OnLeave", hideTooltip)
    rows[index] = row
    return row
end

local function renderRow(row, view, editable)
    local before = row.view
    row.view = view
    row.icon:SetTexture(view.texture)
    row.name:SetText(view.gone and colored(view.name, "999999") or view.name)
    row.price:SetText(view.priceText or "")
    -- An unbuyable line can only be set back to zero (gone or held lines).
    local controls = editable and view.key ~= nil and (not view.problemText or view.gone or view.held)
    row.minus:SetEnabled(controls)
    row.plus:SetEnabled(controls and not view.problemText)
    -- A locked field can take no focus: Escape and movement keys go to the game.
    if not controls and row.edit:HasFocus() then row.edit:ClearFocus() end
    -- A focused field now showing another offer is released on the next frame.
    if row.edit:HasFocus() and row.edit.focusKey ~= view.key then row.releaseFocus = true end
    row.edit:SetEnabled(controls)
    -- A field showing another offer than the one it was focused on shows that
    -- offer's quantity now (its focus is released on the next frame).
    if not row.edit:HasFocus() or row.releaseFocus then
        local shown = view.text
        if shown == nil or shown == "" then shown = view.key and not view.problemText and "0" or "" end
        row.edit:SetText(shown)
    end
    local line = view.progress
    if line then
        row.total:SetText(("%d / %d"):format(line.confirmed, line.requested))
    elseif view.invalid then
        row.total:SetText(colored("—", "ff7777"))
    elseif view.problemText then
        row.total:SetText(colored(L.BASKET_NATIVE_ONLY, "999999"))
    elseif view.cost and view.cost > 0 then
        row.total:SetText(Basket().Money(view.cost))
    else
        row.total:SetText("")
    end
    row:Show()
    -- A tooltip shown over this row follows its offer (a merchant that
    -- reorders its offers under the mouse, a new price).
    if before and GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(row.hover)
        and (before.key ~= view.key or before.itemID ~= view.itemID or before.priceText ~= view.priceText
            or before.cost ~= view.cost or before.problemText ~= view.problemText or before.invalid ~= view.invalid) then
        showRowTooltip(row.hover)
    end
end

function UI.Render()
    dirty = false
    if not panel or not panel:IsShown() then return end
    if gamepad() then panel:Hide(); return end
    -- What this render reads, for the next frame to compare: a native
    -- purchase taken up and dropped between two frames (around a click that
    -- rendered it) changes nothing the frames see otherwise.
    nativeOpen = Basket().NativePurchaseOpen() == true
    renderedCraftWait = Basket().CraftWaitReason()
    local view = Basket().View(false, true)
    local editable = Basket().IsEditable()
    for index, rowView in ipairs(view.rows) do
        renderRow(rows[index] or createRow(index), rowView, editable)
    end
    for index = #view.rows + 1, #rows do
        if GameTooltip and GameTooltip.IsOwned and GameTooltip:IsOwned(rows[index].hover) then hideTooltip() end
        rows[index].view = nil
        rows[index]:Hide()
    end
    content:SetHeight(math.max(1, #view.rows * ROW_HEIGHT))
    local slots = view.slotsPending and L.BASKET_SPACE_PENDING or Basket().SlotsText(view.newSlots or 0)
    -- The free slots beside the ones the basket needs, in red when it does not fit.
    if not view.slotsPending and view.freeSlots then -- edit state only (Basket.View)
        slots = L.BASKET_SLOTS_FREE:format(slots, view.freeSlots)
        if view.slotsShort then slots = colored(slots, "ff7777") end
    end
    summary:SetText(L.BASKET_SUMMARY:format(Basket().Money(view.totalCost), slots))
    reason:SetText(colored(view.reason, "ff7777"))
    local lines = {}
    if view.progressText then lines[#lines + 1] = view.progressText end
    for _, line in ipairs(view.report or {}) do
        if #lines < 4 then lines[#lines + 1] = line end
    end
    status:SetText(table.concat(lines, "\n"))
    UI.LayoutBottom()
    buy:SetEnabled(view.canBuy == true)
end

-- The height of a label's text, 0 when it is empty. The labels have no
-- height of their own, so the client measures every wrapped line.
local function textHeight(label)
    local value = label:GetText()
    if value == nil or value == "" then return 0 end
    return math.ceil(label:GetStringHeight() or 0)
end

-- The zone between the list and the total is as tall as its text, with one
-- line always kept for the reason: the reason just above the total, the
-- report above that line, and the list (with its inset or rule) just above
-- both. Nothing moves when it is unchanged.
function UI.LayoutBottom()
    if not (panel and reason and status) then return end
    local x = 12 + (contentShift or 0)
    local reasonHeight, statusHeight = textHeight(reason), textHeight(status)
    local y = BOTTOM_BASE
    reason:ClearAllPoints()
    reason:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", x, y)
    -- The reason keeps one line even when empty: it comes and goes while the
    -- player types, and the list and the report must not move with it.
    local ok, line = pcall(reason.GetLineHeight, reason)
    line = ok and type(line) == "number" and line > 0 and math.ceil(line) or 12
    y = y + math.max(reasonHeight, line) + BOTTOM_GAP
    status:ClearAllPoints()
    status:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", x, y)
    if statusHeight > 0 then y = y + statusHeight + BOTTOM_GAP end
    local bottom = y + 2
    if bottom == listBottom then return end
    listBottom = bottom
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -32, bottom + 4)
    if listInset then listInset:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -6, bottom) end
    if plainRule then
        plainRule:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 8, bottom)
        plainRule:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -8, bottom)
    end
end

-- Game events ask for one render on the next frame; player actions render at once.
function UI.RequestRender()
    if panel and panel:IsShown() then dirty = true end
end

local function relabel()
    if title then title:SetText(L.BASKET) end
    if coverText then coverText:SetText(L.BASKET_COVER) end
    if toggle then toggle:SetText(L.BASKET) end
    if buy then buy:SetText(L.BASKET_BUY) end
    if headers then
        headers.item:SetText(L.BASKET_COL_ITEM)
        headers.price:SetText(L.BASKET_COL_PRICE)
        headers.quantity:SetText(L.BASKET_COL_QUANTITY)
        headers.total:SetText(L.BASKET_COL_TOTAL)
    end
end

local function clearFocus()
    for _, row in ipairs(rows) do
        if row.edit:HasFocus() then row.edit:ClearFocus() end
    end
end

local function ownsFocus(frame)
    for _, row in ipairs(rows) do
        if row.edit == frame then return true end
    end
    return false
end

local function createKeys()
    -- Holds the keyboard only while a basket order runs (Basket.lua arm()).
    -- A child of the view: closing the merchant or the view drops it too.
    keys = CreateFrame("Frame", "CraftAutoBuyBasketKeys", panel)
    keys:SetFrameStrata("FULLSCREEN_DIALOG")
    keys:SetSize(1, 1)
    keys:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, 0)
    keys:Hide()
    keys:SetScript("OnKeyDown", function(self, key)
        local lockdown = InCombatLockdown and InCombatLockdown()
        if not self.armed or not isEscape(key) then
            -- Every other key, and any key once released, goes to the game.
            if not lockdown then self:SetPropagateKeyboardInput(true) end
            return
        end
        -- Stop first; keep this Escape only if the order really stopped.
        -- Otherwise the game's Escape closes the merchant, a hard stop.
        local ok = pcall(Basket().RequestStop, nil, true)
        local stopped = ok and not (ns.Merchant.IsBasketActive and ns.Merchant.IsBasketActive())
        if not lockdown then self:SetPropagateKeyboardInput(not stopped) end
        if not stopped then Basket().ReleaseKeyboard(true) end
    end)
    -- Key releases always reach the game.
    keys:SetScript("OnKeyUp", function(self)
        if not (InCombatLockdown and InCombatLockdown()) then self:SetPropagateKeyboardInput(true) end
    end)
    keys:SetScript("OnUpdate", function() Basket().ReleaseKeyboard() end)
    Basket().SetKeyFrame(keys)
end

-- The window's place: beside the merchant window unless the player moved it.
local function savedPoint()
    local point = type(CraftAutoBuyDB) == "table" and CraftAutoBuyDB.basketPoint
    if type(point) ~= "table" then return nil end
    local anchor, relative, x, y = point[1], point[2], point[3], point[4]
    local valid = {TOPLEFT = true, TOP = true, TOPRIGHT = true, LEFT = true, CENTER = true, RIGHT = true,
        BOTTOMLEFT = true, BOTTOM = true, BOTTOMRIGHT = true}
    if not valid[anchor] or not valid[relative] or type(x) ~= "number" or type(y) ~= "number"
        or x ~= x or y ~= y or math.abs(x) > 10000 or math.abs(y) > 10000 then return nil end
    return anchor, relative, x, y
end

-- All profession action controls, on both pages, sit in the bottom 40
-- points of the book. Reserve the entire row, including its margins: the
-- button widths depend on the language and a click can land on any edge.
-- Coordinates returned by GetTop and GetBottom belong to each frame's
-- effective scale. A temporary short panel works before layout is ready.
local function roomAboveActions(book)
    if not book then return PANEL_HEIGHT end
    if MerchantFrame.GetTop and book.GetBottom and panel.GetEffectiveScale
        and MerchantFrame.GetEffectiveScale and book.GetEffectiveScale then
        local top, bottom = MerchantFrame:GetTop(), book:GetBottom()
        if type(top) == "number" and type(bottom) == "number"
            and not (issecretvalue and (issecretvalue(top) or issecretvalue(bottom))) then
            return math.floor((top * MerchantFrame:GetEffectiveScale()
                - (bottom + 48) * book:GetEffectiveScale()) / panel:GetEffectiveScale())
        end
    end
    -- The unscaled shop is 444 points tall. Leave a margin at its foot.
    return 420
end

local function fraction(anchor, low, high)
    if anchor:find(low) then return 0 end
    if anchor:find(high) then return 1 end
    return 0.5
end

local function coordinate(n)
    return type(n) == "number" and not (issecretvalue and issecretvalue(n)) and n == n
end

-- Reconstruct the unadjusted rectangle from the saved UIParent anchor,
-- never from the previous correction. Keep the title in place if possible,
-- shortening the list first. Only the displayed offset changes.
local function fitSavedPoint(book)
    if not book then return PANEL_HEIGHT, 0 end
    local screen = UIParent:GetHeight()
    local bottom = book.GetBottom and book:GetBottom()
    if not coordinate(screen) or screen <= 0 or not coordinate(bottom) then return end
    local scale = panel.GetEffectiveScale and panel:GetEffectiveScale() or 1
    local root = UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() / scale or 1
    local ratio = book.GetEffectiveScale and book:GetEffectiveScale() / scale or 1
    screen, bottom = screen * root, bottom * ratio
    local anchor, relative, x, y = unpack(positioned)
    local height = droppedHeight or PANEL_HEIGHT
    local row = math.ceil(bottom + 48 * ratio)
    local pivot = fraction(anchor, "BOTTOM", "TOP")
    local base = fraction(relative, "BOTTOM", "TOP") * screen + y
    local top = math.min(screen, math.max(height, base + (1 - pivot) * height))
    if top - height >= row or top < bottom then return height, 0 end
    local left, right = book.GetLeft and book:GetLeft(), book.GetRight and book:GetRight()
    local width = UIParent:GetWidth()
    if coordinate(left) and coordinate(right) and coordinate(width) and width * root >= PANEL_WIDTH then
        local w = width * root
        local edge = fraction(relative, "LEFT", "RIGHT") * w + x - fraction(anchor, "LEFT", "RIGHT") * PANEL_WIDTH
        edge = math.max(0, math.min(w - PANEL_WIDTH, edge))
        if edge > right * ratio or edge + PANEL_WIDTH < left * ratio then return height, 0 end
    end
    height = math.max(300, math.floor(top - row))
    return height, row + pivot * height - base
end

local function fitPanel(force, replace)
    if dragging then return end
    local book = ProfessionsFrame
    if book and (not book.IsVisible or not book:IsVisible()) then book = nil end
    if not force and not fitPending and book == fittedBook then return end
    fittedBook, fitPending = book, nil
    if not book then droppedHeight = nil end
    local height, lift
    if positioned then height, lift = fitSavedPoint(book) end
    local manual = height ~= nil
    if not manual then
        -- Includes the brief period before screen coordinates are readable.
        local room = roomAboveActions(book)
        height = math.min(PANEL_HEIGHT, math.max(300, room))
        lift = math.max(0, height - room)
    end
    if not replace and panelHeight == height and panelLift == lift and manual == atSavedPoint then return end
    -- No Hide, even briefly: hiding the panel stops an in-flight order.
    if press then press.moved = true end
    if panelHeight ~= height then panel:SetHeight(height) end
    if replace or panelLift ~= lift or manual ~= atSavedPoint then
        panel:ClearAllPoints()
        if manual then
            panel:SetPoint(positioned[1], UIParent, positioned[2], positioned[3], positioned[4] + lift)
        else
            panel:SetPoint("TOPLEFT", MerchantFrame, "TOPRIGHT", 4, lift)
        end
    end
    panelHeight, panelLift, atSavedPoint = height, lift, manual
end

local function place()
    local anchor, relative, x, y = savedPoint()
    positioned = anchor and UIParent and {anchor, relative, x, y}
    fitPanel(true, true)
end

local function createPanel()
    local native = nativeFrameAvailable()
    panel = CreateFrame("Frame", "CraftAutoBuyBasketFrame", MerchantFrame, native and "ButtonFrameTemplate" or "BackdropTemplate")
    panel:SetSize(PANEL_WIDTH, PANEL_HEIGHT)
    if MerchantFrame.GetFrameLevel then panel:SetFrameLevel(MerchantFrame:GetFrameLevel() + 20) end
    -- Clicks stay on the window: none reaches the world behind it.
    panel:EnableMouse(true)
    panel:SetClampedToScreen(true)
    panel:SetMovable(true)
    if native then
        -- No portrait: the border runs straight and the title is centred.
        pcall(ButtonFrameTemplate_HidePortrait, panel)
        -- The inset rises above the top streaks' strip: they go, as with
        -- Blizzard's ButtonFrameTemplate_HideAttic.
        if panel.TopTileStreaks then panel.TopTileStreaks:Hide() end
        -- The marble inset frames the list of offers, as the merchant's frames
        -- its item grid; x = 9 is Blizzard's inset edge without a portrait.
        if panel.Inset then
            listInset = panel.Inset
            listInset:ClearAllPoints()
            listInset:SetPoint("TOPLEFT", panel, "TOPLEFT", 9, -50)
            listInset:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -6, BOTTOM_BASE + 2)
        end
    elseif panel.SetBackdrop then
        panel:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = false, edgeSize = 16,
            insets = {left = 4, right = 4, top = 4, bottom = 4},
        })
        -- Opaque: nothing of the world or of another window shows through.
        if panel.SetBackdropColor then panel:SetBackdropColor(0.07, 0.07, 0.08, 1) end
        if panel.SetBackdropBorderColor then panel:SetBackdropBorderColor(0.55, 0.55, 0.55, 1) end
    end
    place()
    panel:Hide()
    -- The title bar moves the window; a double click puts it back beside the merchant.
    titleBar = CreateFrame("Button", nil, panel)
    if native then
        -- The frame's own title strip, left of its close button.
        titleBar:SetPoint("TOPLEFT", panel, "TOPLEFT", 2, -1)
        titleBar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -26, -1)
        titleBar:SetHeight(20)
    else
        titleBar:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
        titleBar:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -30, -4)
        titleBar:SetHeight(24)
    end
    titleBar:RegisterForDrag("LeftButton")
    titleBar:SetScript("OnDragStart", function()
        dragging = true
        if panel.StartMoving then panel:StartMoving() end
    end)
    titleBar:SetScript("OnDragStop", function()
        dragging = false
        if panel.StopMovingOrSizing then panel:StopMovingOrSizing() end
        -- CraftAutoBuy keeps the place itself, not the client's layout file.
        if panel.SetUserPlaced then panel:SetUserPlaced(false) end
        local anchor, _, relative, x, y = panel:GetPoint(1)
        droppedHeight = panelHeight
        if type(CraftAutoBuyDB) == "table" and anchor then
            CraftAutoBuyDB.basketPoint = {anchor, relative or anchor, math.floor((x or 0) + 0.5), math.floor((y or 0) + 0.5)}
        end
        place()
    end)
    titleBar:SetScript("OnDoubleClick", function()
        droppedHeight = nil
        if type(CraftAutoBuyDB) == "table" then CraftAutoBuyDB.basketPoint = nil end
        place()
    end)
    if native and panel.TitleContainer and panel.TitleContainer.TitleText then
        -- The frame's gold title.
        title = panel.TitleContainer.TitleText
    else
        local shade = panel:CreateTexture(nil, "ARTWORK")
        shade:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
        shade:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -4)
        shade:SetHeight(24)
        shade:SetColorTexture(1, 1, 1, 0.08)
        title = text(panel, "GameFontNormal", "LEFT", 400)
        title:SetPoint("TOPLEFT", panel, "TOPLEFT", 12, -10)
    end
    if native and panel.CloseButton then
        -- The frame's red close button: its Blizzard click, which goes through
        -- the panel manager, is replaced in UI.Install.
        close = panel.CloseButton
    else
        close = CreateFrame("Button", "CraftAutoBuyBasketCloseButton", panel, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -2, -2)
    end
    -- Inside the merchant window's frame, the contents follow its inset edge.
    local shift = native and 3 or 0
    contentShift = shift
    headers = {
        item = text(panel, "GameFontNormalSmall", "LEFT", 200),
        price = text(panel, "GameFontDisableSmall", "LEFT", 110),
        quantity = text(panel, "GameFontDisableSmall", "CENTER", 100),
        total = text(panel, "GameFontDisableSmall", "RIGHT", 96),
    }
    headers.item:SetPoint("TOPLEFT", panel, "TOPLEFT", 40 + shift, -38)
    headers.price:SetPoint("TOPLEFT", panel, "TOPLEFT", 246 + shift, -38)
    headers.quantity:SetPoint("TOPLEFT", panel, "TOPLEFT", 360 + shift, -38)
    headers.total:SetPoint("TOPLEFT", panel, "TOPLEFT", 464 + shift, -38)
    scroll = CreateFrame("ScrollFrame", nil, panel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", panel, "TOPLEFT", 10 + shift, -54)
    scroll:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -32, BOTTOM_BASE + 6)
    content = CreateFrame("Frame", nil, scroll)
    content:SetSize(ROW_WIDTH, 1)
    scroll:SetScrollChild(content)
    if not native then
        plainRule = panel:CreateTexture(nil, "ARTWORK")
        plainRule:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 8, BOTTOM_BASE + 2)
        plainRule:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -8, BOTTOM_BASE + 2)
        plainRule:SetHeight(1)
        plainRule:SetColorTexture(1, 1, 1, 0.15)
    end
    -- No height of their own: each label is as tall as its text (UI.LayoutBottom).
    status = text(panel, "GameFontHighlightSmall", "LEFT", PANEL_WIDTH - 24)
    status:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12 + shift, BOTTOM_BASE)
    reason = text(panel, "GameFontNormalSmall", "LEFT", PANEL_WIDTH - 24)
    reason:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12 + shift, BOTTOM_BASE)
    if native then
        -- The total sits in its own inset, as the merchant's money does.
        local totalInset = CreateFrame("Frame", nil, panel, "InsetFrameTemplate")
        totalInset:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 9, 4)
        totalInset:SetPoint("TOPRIGHT", panel, "BOTTOMRIGHT", -156, 36)
        summary = text(totalInset, "GameFontHighlight", "LEFT", PANEL_WIDTH - 180, 26)
        summary:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12 + shift, 8)
    else
        summary = text(panel, "GameFontHighlight", "LEFT", PANEL_WIDTH - 180, 26)
        summary:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 12, 8)
    end
    -- Over the native item grid while the basket buys (see the toggle's
    -- OnUpdate): it takes the clicks, dims the grid and says why.
    cover = CreateFrame("Frame", "CraftAutoBuyBasketCover", MerchantFrame)
    cover:SetPoint("TOPLEFT", MerchantFrame, "TOPLEFT", 6, -58)
    cover:SetPoint("BOTTOMRIGHT", MerchantFrame, "BOTTOMRIGHT", -6, 28)
    if MerchantFrame.GetFrameLevel then cover:SetFrameLevel(MerchantFrame:GetFrameLevel() + 20) end
    cover:EnableMouse(true)
    local dim = cover:CreateTexture(nil, "BACKGROUND")
    dim:SetAllPoints(cover)
    dim:SetColorTexture(0, 0, 0, 0.75)
    coverText = text(cover, "GameFontNormal", "CENTER", 260)
    coverText:SetPoint("CENTER", cover, "CENTER", 0, 0)
    -- It also leaves by itself once the order is over: the toggle that shows
    -- it does not run in gamepad UI.
    cover:SetScript("OnUpdate", function(self)
        local state = Basket().State()
        if state ~= "running" and state ~= "stopping" then self:Hide() end
    end)
    cover:Hide()
    buy = CreateFrame("Button", "CraftAutoBuyBasketBuyButton", panel, "UIPanelButtonTemplate")
    buy:SetSize(140, 26)
    buy:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -10, 8)
    buy:HookScript("OnMouseDown", function(self, mouse)
        if mouse and mouse ~= "LeftButton" then return end
        press = Basket().CaptureBuy()
        if not self:IsEnabled() then press.cancelled = true end
    end)
    buy:HookScript("OnMouseUp", function(self, mouse)
        if not press or (mouse and mouse ~= "LeftButton") then return end
        if not self:IsEnabled() or (self.IsMouseOver and not self:IsMouseOver()) then
            press.cancelled, press.discard = true, true
        end
    end)
    buy:SetScript("OnClick", function()
        fitPanel(true)
        local clicked = press
        press = nil
        if clicked and clicked.moved then return end
        Basket().Buy(clicked)
    end)
    panel:SetScript("OnShow", function()
        fitPanel(true)
        fitPending = true
        UI.Render()
    end)
    panel:SetScript("OnUpdate", function()
        -- Releasing elsewhere can omit OnClick. A later keyboard activation
        -- should then use its own displayed quote.
        if press and press.discard then press = nil end
        -- Switching to the gamepad UI or to the buyback tab closes the view
        -- (a stop if it buys).
        if gamepad() or not onMerchantTab() then panel:Hide(); return end
        -- Blizzard can finish placing either panel after the event. Only
        -- visibility is polled here. Geometry is read on a transition.
        fitPanel()
        Basket().FollowChatStop()
        -- A native purchase being prepared or dropped changes what Buy may do:
        -- no game event says so, the view follows it frame by frame.
        local native = Basket().NativePurchaseOpen() == true
        if native ~= nativeOpen then nativeOpen, dirty = native, true end
        -- The settling delay, a cast or the gap after it can begin or end
        -- without another bag event or edit: follow the wait and its reason.
        if not dirty and Basket().CraftWaitReason() ~= renderedCraftWait then dirty = true end
        -- A click refused while the character moved or another text field
        -- held the keyboard: no event says that cause is over.
        if not dirty and (Basket().RefusalOver() or Basket().QuoteHoldOver()) then dirty = true end
        -- A native purchase being prepared while the basket buys (another
        -- add-on's merchant window, a key binding): stop now, not only before
        -- the next lot.
        if native and Basket().IsRunning() then Basket().RequestStop(L.BASKET_NATIVE_OPEN) end
        -- A text field that takes the keyboard while the basket buys (Enter
        -- opens the chat) would get the next Escape: stop now, not only
        -- before the next lot.
        if Basket().IsRunning() and Basket().ForeignFocus() then
            Basket().RequestStop(L.BASKET_TEXT_FOCUS)
        end
        for _, row in ipairs(rows) do
            if row.releaseFocus then
                row.releaseFocus = nil
                if row.edit:HasFocus() then row.edit:ClearFocus() end
            end
        end
        if dirty then UI.Render() end
    end)
    -- Leaving the basket view while it buys is a stop, like Escape.
    panel:SetScript("OnHide", function()
        if press then press.cancelled = true end
        dragging = false
        Basket().FollowChatStop(true)
        clearFocus()
        hideTooltip()
        Basket().RequestStop(nil)
    end)
end

local function setShown(show, remember)
    if remember then savedShown(show) end
    if show and onMerchantTab() then panel:Show() else panel:Hide() end
end

local function createToggle()
    toggle = CreateFrame("Button", "CraftAutoBuyBasketButton", MerchantFrame, "UIPanelButtonTemplate")
    toggle:SetSize(132, 24)
    if CraftAutoBuyMerchantButton then
        toggle:SetPoint("TOPRIGHT", CraftAutoBuyMerchantButton, "BOTTOMRIGHT", 0, -2)
    else
        toggle:SetPoint("TOPRIGHT", MerchantFrame, "BOTTOMRIGHT", -5, -29)
    end
    toggle:SetScript("OnClick", function()
        if gamepad() then setShown(false); toggle:Hide(); return end
        -- Over the buyback tab the button is disabled; a click that still
        -- arrives changes nothing.
        if not onMerchantTab() then return end
        setShown(not panel:IsShown(), true)
    end)
    -- Disabled on the buyback tab, whatever switched it (tab click, script).
    toggle:SetScript("OnUpdate", function(self)
        -- The native grid is covered while a basket order buys or waits for
        -- its last lot: a click there would buy outside the lot tracking (and
        -- leave an awaited lot of the same item to check). Free otherwise.
        local buying = Basket().State() == "running" or Basket().State() == "stopping"
        if cover:IsShown() ~= buying then cover:SetShown(buying) end
        local available = onMerchantTab()
        if self:IsEnabled() ~= available then
            self:SetEnabled(available)
            -- Back on the merchant tab by any way (MerchantFrame_OnShow resets
            -- it without a tab click): the view the player left open returns.
            if available and not gamepad() and type(CraftAutoBuyDB) == "table" and CraftAutoBuyDB.basketShown == true then
                setShown(true)
            end
        end
    end)
    -- The buyback tab shows its own grid; the merchant tab shows the basket
    -- again if the player left it open. HookScript keeps Blizzard's handlers.
    if MerchantFrameTab2 and MerchantFrameTab2.HookScript then
        MerchantFrameTab2:HookScript("OnClick", function()
            if panel:IsShown() then setShown(false) end
            toggle:SetEnabled(onMerchantTab())
        end)
    end
    if MerchantFrameTab1 and MerchantFrameTab1.HookScript then
        MerchantFrameTab1:HookScript("OnClick", function()
            toggle:SetEnabled(onMerchantTab())
            if not gamepad() and type(CraftAutoBuyDB) == "table" and CraftAutoBuyDB.basketShown == true then setShown(true) end
        end)
    end
end

-- A live switch between mouse and gamepad UI while the merchant stays open.
local function followInputMode()
    if not panel or not (MerchantFrame and MerchantFrame:IsShown()) then return end
    if gamepad() then
        toggle:Hide()
        setShown(false)
    else
        toggle:Show()
        -- Back on the merchant tab only: the buyback grid stays uncovered.
        local tab = MerchantFrame.selectedTab
        if (tab == nil or tab == 1) and type(CraftAutoBuyDB) == "table" and CraftAutoBuyDB.basketShown == true then
            setShown(true)
        end
    end
end

-- Created on the first merchant visit, after the CraftAutoBuy merchant
-- button (Settings.Install) it is anchored under.
function UI.Install()
    if panel or not MerchantFrame or not CreateFrame then return end
    createPanel()
    createToggle()
    createKeys()
    -- The window's own close button hides it like the "Basket" button (a stop
    -- while it buys); it never goes through Blizzard's panel manager.
    close:SetScript("OnClick", function() setShown(false, true) end)
    -- Events reach hidden frames, so the button can come back by itself.
    local events = CreateFrame("Frame")
    for _, event in ipairs({"INPUT_DEVICE_INTERFACE_TRANSITION", "DISPLAY_SIZE_CHANGED",
        "UI_SCALE_CHANGED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "MERCHANT_SHOW"}) do
        pcall(events.RegisterEvent, events, event)
    end
    events:SetScript("OnEvent", function(_, event)
        fitPending = true
        if event == "INPUT_DEVICE_INTERFACE_TRANSITION" then followInputMode() end
    end)
    -- The merchant frame shown after this visit's MERCHANT_SHOW (the order of
    -- the two is not established): the tab (a script may have left the
    -- buyback tab selected) and the input mode (switched while the frame was
    -- hidden) are read again, with the player's choice, not the option.
    MerchantFrame:HookScript("OnShow", function()
        if ns.Merchant and ns.Merchant.IsOpen and ns.Merchant.IsOpen() then followInputMode() end
    end)
    relabel()
    Basket().SetRenderer(UI.Render, UI.RequestRender)
    Basket().SetFocusHelpers(clearFocus, ownsFocus)
end

-- Each visit opens on the merchant tab with the basket open or closed as the
-- "Open the basket at merchants" option says. Within the visit, the "Basket"
-- button and the close button decide (basketShown), and the merchant tab
-- brings back what the player left open.
function UI.OnMerchantShow()
    if not panel then return end
    -- Each visit starts on the first offer, like the merchant's own grid; the
    -- template's scroll bar is set too.
    scroll:SetVerticalScroll(0)
    if scroll.ScrollBar and scroll.ScrollBar.SetValue then scroll.ScrollBar:SetValue(0) end
    -- The visit starts as the option says, in gamepad UI too: a switch to the
    -- mouse (followInputMode) and the merchant tab read this state later.
    savedShown(autoOpen())
    -- Each visit checks the input mode: no basket button in gamepad UI.
    if gamepad() then toggle:Hide(); setShown(false); return end
    toggle:Show()
    setShown(autoOpen())
end

function UI.Panel() return panel end
function UI.Toggle() return toggle end
function UI.Rows() return rows end
function UI.Footer() return {summary = summary, reason = reason, status = status, buy = buy} end
function UI.KeyFrame() return keys end
function UI.TitleBar() return titleBar end
function UI.CloseButton() return close end
function UI.Title() return title end
function UI.Cover() return cover end
function UI.Scroll() return scroll end

if ns.Locale and ns.Locale.OnChanged then
    ns.Locale.OnChanged(function()
        -- Display only: every text is rebuilt from the basket state.
        relabel()
        UI.Render()
    end)
end
