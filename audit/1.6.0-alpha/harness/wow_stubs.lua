-- Minimal World of Warcraft API stubs to execute CraftAutoBuy's unlearned
-- recipes filter outside the game. Only what the module touches is modelled.
local H = {log = {}, timers = {}, time = 0, combat = false, gamepad = false}
_G.H = H

function issecretvalue() return false end
function GetTime() return H.time end
function InCombatLockdown() return H.combat end
function geterrorhandler() return function(err) H.errors = H.errors or {}; table.insert(H.errors, tostring(err)); print("ERROR HANDLER: " .. tostring(err)) end end
function GetLocale() return H.locale or "frFR" end
function strcmputf8i(a, b) a, b = a:lower(), b:lower(); if a == b then return 0 end; return a < b and -1 or 1 end
function IsModifiedClick() return H.shift end
function IsShiftKeyDown() return H.shift end
function GetBuildInfo() return "1.60.1", "71309", "x", 16001 end

C_Timer = {After = function(delay, fn) table.insert(H.timers, fn) end}
function H.nextFrame()
    local queue = H.timers
    H.timers = {}
    H.time = H.time + 0.016
    for _, fn in ipairs(queue) do fn() end
    for _, frame in ipairs(H.updaters) do
        local script = frame.scripts.OnUpdate
        if script then script(frame, 0.016) end
    end
end
function H.frames(n) for _ = 1, n or 1 do H.nextFrame() end end

NORMAL_FONT_COLOR = {GetRGB = function() return 1, .82, 0 end, GetRGBA = function() return 1, .82, 0, 1 end}
DISABLED_FONT_COLOR = {GetRGB = function() return .5, .5, .5 end}
HIGHLIGHT_FONT_COLOR = {GetRGB = function() return 1, 1, 1 end}
GRAY_FONT_COLOR = {GetRGB = function() return .5, .5, .5 end}
RED_FONT_COLOR = {GetRGB = function() return 1, .1, .1 end}
Enum = {SpellBookSpellBank = {Player = 0}, TradeskillRelativeDifficulty = {Optimal = 0, Medium = 1, Easy = 2, Trivial = 3},
    CraftingReagentType = {Basic = 1}}
MenuResponse = {Open = 1, Refresh = 2, Close = 3, CloseAll = 4}
ScrollBoxConstants = {RetainScrollPosition = true, DiscardScrollPosition = false}

H.updaters = {}
local Region = {}
Region.__index = Region
local function newRegion(kind, parent)
    local r = setmetatable({kind = kind, parent = parent, shown = true, points = {}, scripts = {}, level = 0,
        children = {}}, Region)
    if parent then r.level = (parent.level or 0) + 1; table.insert(parent.children, r) end
    return r
end
function Region:Show() self.shown = true; if self.scripts.OnShow and self:IsVisible() then self.scripts.OnShow(self) end end
function Region:Hide() local was = self:IsVisible(); self.shown = false; if was and self.scripts.OnHide then self.scripts.OnHide(self) end end
function Region:SetShown(v) if v then self:Show() else self:Hide() end end
function Region:IsShown() return self.shown end
function Region:IsVisible() local f = self; while f do if not f.shown then return false end f = f.parent end return true end
function Region:SetPoint(point, rel, relPoint, x, y)
    if type(rel) == "number" then rel, relPoint, x, y = nil, nil, rel, relPoint end
    if self.onSetPoint then self.onSetPoint(point, rel, relPoint, x, y) end
    for i, p in ipairs(self.points) do if p[1] == point then self.points[i] = {point, rel or self.parent, relPoint or point, x or 0, y or 0}; return end end
    table.insert(self.points, {point, rel or self.parent, relPoint or point, x or 0, y or 0})
end
function Region:ClearAllPoints() self.points = {} end
function Region:SetAllPoints(rel) self.points = {{"TOPLEFT", rel}, {"BOTTOMRIGHT", rel}} end
function Region:GetNumPoints() return #self.points end
function Region:GetPoint(i) local p = self.points[i]; if p then return p[1], p[2], p[3], p[4], p[5] end end
function Region:SetScript(name, fn) self.scripts[name] = fn; if name == "OnUpdate" then
    local found; for _, f in ipairs(H.updaters) do if f == self then found = true end end
    if not found then table.insert(H.updaters, self) end end end
function Region:GetScript(name) return self.scripts[name] end
function Region:HookScript(name, fn)
    local old = self.scripts[name]
    self.scripts[name] = function(...) if old then old(...) end fn(...) end
end
function Region:SetParent(p) self.parent = p end
function Region:GetParent() return self.parent end
function Region:SetFrameLevel(l) self.level = l end
function Region:SetFrameStrata(s) self.strata = s end
function Region:GetFrameStrata()
    local f = self
    while f do if f.strata then return f.strata end f = f.parent end
    return "MEDIUM"
end
function Region:GetChildren()
    local frames = {}
    for _, child in ipairs(self.children) do
        if child.kind ~= "Texture" and child.kind ~= "FontString" then frames[#frames + 1] = child end
    end
    return unpack(frames)
end
function Region:GetFrameLevel() return self.level end
function Region:CreateTexture() return newRegion("Texture", self) end
function Region:CreateFontString() local fs = newRegion("FontString", self); return fs end
function Region:SetText(t) self.text = t end
function Region:GetText() return self.text end
function Region:SetTextColor(...) self.color = {...} end
local noop = function() end
for _, name in ipairs({"SetClipsChildren", "EnableMouse", "EnableMouseWheel", "SetHeight", "SetWidth", "SetSize",
    "RegisterForClicks", "SetScale", "SetNormalTexture", "SetHighlightTexture", "SetAtlas", "SetColorTexture",
    "SetVertexColor", "SetAlpha", "SetBlendMode", "SetTexture", "SetJustifyH", "SetWordWrap", "SetMaxLines", "SetFormattedText",
    "LockHighlight", "UnlockHighlight", "SetFontObject"}) do
    Region[name] = Region[name] or noop
end
function Region:RegisterEvent(e) self.events = self.events or {}; self.events[e] = true end
function Region:UnregisterEvent(e) if self.events then self.events[e] = nil end end
function Region:GetWidth() H.measured = (H.measured or 0) + 1; return 300 end
function Region:GetHeight() H.measured = (H.measured or 0) + 1; return 300 end

H.allFrames = {}
local templates = {}
templates.ProfessionsRecipeListCategoryTemplate = function(f)
    f.CollapseButton = newRegion("Button", f)
    f.RankBar = newRegion("StatusBar", f)
    f.Text = f:CreateFontString()
    function f:SetHeaderText(t) self.Text:SetText(t) end
    function f:SetTitleColor(_, c) self.titleColor = c end
    function f:UpdateCollapsedState(c) self.collapsed = c end
    function f:GetCollapseButton() return self.CollapseButton end
    function f:SetTooltipText(t) self.tooltipText = t end
end
templates.UIPanelCloseButton = function() end
templates.WowScrollBoxList = function(f)
    function f:Init(view) self.view = view end
    function f:ForEachFrame(fn) for _, frame in ipairs(self.frames or {}) do fn(frame) end end
    function f:SetDataProvider(dp, retain)
        H.providerSets = (H.providerSets or 0) + 1
        self.dp, self.retain = dp, retain
        self.frames = {}
        -- Render every node, as a view would for visible rows.
        local view = self.view
        local function walk(node)
            for _, child in ipairs(node.nodes) do
                local frame
                view.factory(function(template, init)
                    frame = CreateFrame(template == "Button" and "Button" or "Frame", nil, self,
                        template ~= "Button" and template ~= "Frame" and template or nil)
                    if init then init(frame, child) end
                end, child)
                assert(view.extent(nil, child), "extent")
                child.frame = frame
                table.insert(self.frames, frame)
                if not child.collapsed then walk(child) end
            end
        end
        walk(dp:GetRootNode())
    end
end
templates.MinimalScrollBar = function() end

function CreateFrame(kind, name, parent, template)
    if template and not templates[template] then error("Couldn't find template " .. template) end
    local f = newRegion(kind, parent)
    f.name, f.template = name, template
    if template then templates[template](f) end
    if name then _G[name] = f end
    table.insert(H.allFrames, f)
    return f
end

UIParent = CreateFrame("Frame", "UIParent")

C_XMLUtil = {GetTemplateInfo = function(name) if templates[name] then return {type = "Frame"} end end}

function CreateScrollBoxListTreeListView()
    local view = {}
    function view:SetElementFactory(fn) self.factory = fn end
    function view:SetElementExtentCalculator(fn) self.extent = fn end
    return view
end
ScrollUtil = {InitScrollBoxListWithScrollBar = function(box, bar, view) box:Init(view) end}

local Node = {}
Node.__index = Node
local function newNode(data) return setmetatable({data = data, nodes = {}}, Node) end
function Node:Insert(data) local n = newNode(data); table.insert(self.nodes, n); return n end
function Node:GetData() return self.data end
function Node:SetCollapsed(c) self.collapsed = c end
function Node:IsCollapsed() return self.collapsed == true end
function Node:ToggleCollapsed() self.collapsed = not self.collapsed end
function CreateTreeDataProvider()
    local root = newNode({})
    return {GetRootNode = function() return root end}
end

function hooksecurefunc(tbl, name, fn)
    if type(tbl) == "string" then tbl, name, fn = _G, tbl, name end
    local old = tbl[name]
    tbl[name] = function(...) local r = {old(...)}; fn(...); return unpack(r) end
end

GameTooltip = newRegion("GameTooltip")
GameTooltip.lines = {}
function GameTooltip:SetOwner(o) self.owner = o; self.lines = {} end
function GameTooltip:IsOwned(o) return self.owner == o end
function GameTooltip:AddLine(t) table.insert(self.lines, t) end
function GameTooltip:SetText(t) self.lines = {t} end
function GameTooltip:NumLines() return #self.lines end
-- With H.tooltipFails, a setter behaves like the client's data handler with
-- nothing to show: it hides the tooltip (clearing its owner) and returns false.
function GameTooltip:SetRecipeResultItem(id)
    if H.tooltipFails then self:Hide(); self.lines = {}; return false end
    table.insert(self.lines, "item for " .. id); return true
end
function GameTooltip:SetSpellByID(id) table.insert(self.lines, "spell " .. id) end
function GameTooltip:Show() self.shown = true end
function GameTooltip:Hide() self.shown = false; self.owner = nil end
function GameTooltip_SetTitle(t, s) t:AddLine(s) end
function GameTooltip_AddNormalLine(t, s) t:AddLine(s) end

ChatFrameUtil = {InsertLink = function(link) H.linked = link end}

-- Menu system
H.menuCallbacks = {}
Menu = {ModifyMenu = function(tag, cb) H.menuCallbacks[tag] = cb end}
local function description(kind, text, isSelected, setSelected, data)
    local d = {kind = kind, text = text, isSelected = isSelected, setSelected = setSelected, data = data}
    function d:SetEnabled(fn) self.enabled = fn end
    function d:SetTooltip(fn) self.tooltip = fn end
    return d
end
MenuUtil = {
    CreateTitle = function(t) return description("title", t) end,
    CreateRadio = function(t, i, s, d) return description("radio", t, i, s, d) end,
    CreateDivider = function() return description("divider") end,
}
function H.openMenu(owner)
    local root = {items = {description("checkbox", "skillup"), description("checkbox", "makeable")}}
    function root:Insert(d, index) table.insert(self.items, index, d) end
    H.menuCallbacks.MENU_PROFESSIONS_FILTER(owner, root)
    return root
end

-- Trade skill data
H.recipes = {}
H.categories = {}
H.profession = {professionID = 2485, parentProfessionID = 171, sourceCounter = 1}
H.spellsKnown = {}
C_TradeSkillUI = {
    GetChildProfessionInfo = function() return {professionID = H.profession.professionID,
        parentProfessionID = H.profession.parentProfessionID, sourceCounter = H.profession.sourceCounter} end,
    GetBaseProfessionInfo = function() return {professionID = H.profession.parentProfessionID} end,
    GetProfessionInfoBySkillLineID = function(id) return {professionID = id, parentProfessionID = 171} end,
    IsTradeSkillLinked = function() return H.linked_source == true end,
    IsTradeSkillGuild = function() return false end,
    IsTradeSkillGuildMember = function() return false end,
    IsNPCCrafting = function() return false end,
    IsRuneforging = function() return false end,
    IsDataSourceChanging = function() return H.changing == true end,
    IsTradeSkillReady = function() return true end,
    GetAllRecipeIDs = function() local ids = {}; for id in pairs(H.recipes) do ids[#ids + 1] = id end; table.sort(ids); return ids end,
    GetRecipeInfo = function(id) local r = H.recipes[id]; if not r or (H.unreadable and H.unreadable[id]) then return nil end
        local copy = {}; for k, v in pairs(r) do copy[k] = v end; copy.recipeID = id; return copy end,
    IsRecipeInSkillLine = function(id, line) local r = H.recipes[id]; return r ~= nil and (r.line or 2485) == line end,
    GetCategoryInfo = function(id) return H.categories[id] end,
    GetRecipeSourceText = function(id) return H.recipes[id] and H.recipes[id].source end,
    GetRecipeSchematic = function(id) if H.noSchematic and H.noSchematic[id] then return nil end return {outputItemID = 1000 + id, reagentSlotSchematics = {
        {required = true, reagentType = 1, quantityRequired = 2, reagents = {{itemID = 2589}}},
        {required = false, reagentType = 0, quantityRequired = 1, reagents = {{itemID = 3}}},
    }} end,
    GetRecipeLink = function(id) return "|Hrecipe:" .. id .. "|h[r]|h" end,
    GetOnlyShowMakeableRecipes = function() return H.makeable == true end,
    GetOnlyShowSkillUpRecipes = function() return H.skillup == true end,
    AreAnyInventorySlotsFiltered = function() return H.slots == true end,
}
C_SpellBook = {IsSpellKnown = function(id) return H.spellsKnown[id] == true end}
C_Spell = {GetSpellName = function(id) return H.spellNames and H.spellNames[id] end, RequestLoadSpellData = function() end}
H.bags, H.bank = {}, {}
C_Item = {
    GetItemNameByID = function(id) return "Item" .. id end,
    GetItemIconByID = function(id) return 5000 + id end,
    GetItemQualityByID = function() return 1 end,
    GetItemCount = function(id, includeBank) return (H.bags[id] or 0) + (includeBank and H.bank[id] or 0) end,
}
ITEM_QUALITY_COLORS = {[1] = {r = 1, g = 1, b = 1}}
function GameTooltip:SetItemByID(id)
    if H.tooltipFails then self:Hide(); self.lines = {}; return false end
    table.insert(self.lines, "item " .. id); return true
end

-- The native professions page
local function makePage()
    local frame = CreateFrame("Frame", "ProfessionsFrame")
    local page = CreateFrame("Frame", nil, frame)
    frame.CraftingPage = page
    local list = CreateFrame("Frame", nil, page)
    list.level = 5
    page.RecipeList = list
    list:SetPoint("TOPLEFT", page, "TOPLEFT", 5, -72)
    list:SetPoint("BOTTOMLEFT", 0, 5)
    list.points[2][2] = page
    list.SearchBox = CreateFrame("EditBox", nil, list)
    list.SearchBox.text = ""
    list.SearchBox.scripts.OnTextChanged = function() end
    function list.SearchBox:SetSearch(t) self.text = t; self.scripts.OnTextChanged(self) end
    list.FilterDropdown = CreateFrame("DropdownButton", nil, list)
    list.FilterDropdown.ResetButton = CreateFrame("Button", nil, list.FilterDropdown)
    list.FilterDropdown.ResetButton.scripts.OnClick = function() H.resetClicked = true end
    list.ScrollBox = CreateFrame("Frame", nil, list)
    page.professionInfo = {professionID = 2485}
    function page:Init(info) self.professionInfo = info end
    function page:SelectRecipe(info) self.selected = info end
    page.SchematicForm = CreateFrame("Frame", nil, page)
    page.SchematicForm.Background = page.SchematicForm:CreateTexture()
    function page.SchematicForm.Background:GetAtlas() return "Profession-background-card-Alchemy" end
    list.onSetPoint = function(point, rel, relPoint, x, y)
        table.insert(H.log, string.format("SetPoint %s %s %s", point, tostring(relPoint), tostring(y)))
        if H.combat then H.combatWrite = true end
    end
    return frame
end
H.makePage = makePage

return H
