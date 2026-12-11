local _, ns = ...

-- The Beasts page: a panel laid over Blizzard's spellbook pages, switched to
-- with a "Beasts" tab under the spellbook (next to a "Spellbook" tab that
-- switches back). Blizzard's frames are only hooked, never changed.

local BEASTS_TAB = "Beasts"
local CHECK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"
local LOADING = "Loading..."
local RARE_COLOR = "|cff0070dd"
local NEW_COLOR = "|cff40ff40"

local Panel
local tabs = {}

-- Rows -------------------------------------------------------------------------

local ROW_HEIGHT = {
    title = 30, header = 24, family = 22, beast = 20, ability = 20, rank = 22, spacer = 8,
}

local measure -- FontString used to size wrapping text rows

local function TextHeight(text, width)
    measure:SetWidth(width)
    measure:SetText(text)
    return math.ceil(measure:GetStringHeight()) + 6
end

local function BeastRight(beast)
    local zone = beast[ns.ZONES][1]
    return ns.LevelText(beast) .. (zone and "  " .. ns.ZoneName(zone) or "")
end

local function BeastName(beast)
    if bit.band(beast[ns.FLAGS], ns.FLAG_RARE) ~= 0 then
        return RARE_COLOR .. beast[ns.NAME] .. "|r"
    end
    return beast[ns.NAME]
end

local function RankStatus(ability, rank)
    if ns.IsRankKnown(ability, rank) then
        return CHECK
    elseif rank > ns.KnownRank(ability) then
        return NEW_COLOR .. "New|r"
    end
    return ""
end

local function RankText(ability, rank)
    if ability.topRank > 1 then
        return ability.name .. " (Rank " .. rank .. ")"
    end
    return ability.name
end

local function OnRowClick(button)
    local data = button.data
    if not data then
        return
    end
    if data.kind == "family" then
        if data.collapsible then
            Panel.collapsed[data.family.id] = not Panel.collapsed[data.family.id]
            Panel:RefreshList()
        end
        Panel:ShowDetail("family", data.family.id)
    elseif data.kind == "beast" then
        Panel:ShowDetail("beast", data.npcID)
    elseif data.kind == "ability" then
        Panel:ShowDetail("ability", data.ability.name)
    end
end

local function InitRow(button, data)
    button.data = data
    local kind = data.kind
    local text, right, icon, indent, font = "", "", nil, 0, GameFontHighlight
    local wrap = false

    if kind == "title" then
        text, icon, font = data.text, data.icon, GameFontNormalLarge
    elseif kind == "header" then
        text, right, font = data.text, data.right or "", GameFontNormal
    elseif kind == "text" then
        text, font, wrap = data.text, GameFontHighlight, true
    elseif kind == "family" then
        text, icon, font = data.family.name, data.family.icon, GameFontNormal
        right = tostring(data.count)
        if data.collapsible then
            text = (data.collapsed and "+ " or "- ") .. text
        end
    elseif kind == "beast" then
        local beast = ns.BEASTS[data.npcID]
        text, right, indent = BeastName(beast), BeastRight(beast), data.indent or 0
    elseif kind == "ability" then
        local ability = data.ability
        icon = ability.icon
        if data.rank then
            text = RankText(ability, data.rank)
            right = RankStatus(ability, data.rank)
        else
            text = ability.name
            local known = ns.KnownRank(ability)
            right = known .. " / " .. ability.topRank
            if known >= ability.topRank then
                right = CHECK .. " " .. right
            end
        end
    end

    button.Text:SetFontObject(font)
    button.Text:SetWordWrap(wrap)
    button.Text:SetText(text)
    button.Right:SetText(right)
    button.Icon:ClearAllPoints()
    button.Icon:SetPoint("LEFT", indent + 2, 0)
    if icon then
        button.Icon:SetTexture(icon)
        button.Icon:SetSize(kind == "title" and 24 or 16, kind == "title" and 24 or 16)
        button.Icon:Show()
    else
        button.Icon:SetSize(1, 16)
        button.Icon:Hide()
    end

    local clickable = kind == "family" or kind == "beast" or kind == "ability"
    button:SetEnabled(clickable)
    if clickable then
        button:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    else
        button:SetHighlightTexture(0)
    end
    button:SetScript("OnClick", OnRowClick)
end

local function CreateList(parent)
    local scrollBox = CreateFrame("Frame", nil, parent, "WowScrollBoxList")
    local scrollBar = CreateFrame("EventFrame", nil, parent, "MinimalScrollBar")
    scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", 6, 0)
    scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", 6, 0)

    local view = CreateScrollBoxListLinearView()
    view:SetElementInitializer("ForgedForeverHunterCompanionRowTemplate", InitRow)
    view:SetElementExtentCalculator(function(_, data)
        if data.kind == "text" then
            return TextHeight(data.text, scrollBox:GetWidth() - 14)
        end
        return ROW_HEIGHT[data.kind] or 20
    end)
    ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
    return scrollBox
end

-- List page --------------------------------------------------------------------

local function Matches(text, query)
    return text and text:lower():find(query, 1, true) ~= nil
end

local function BeastMatches(npcID, query)
    local beast = ns.BEASTS[npcID]
    if Matches(beast[ns.NAME], query) then
        return true
    end
    for _, zone in ipairs(beast[ns.ZONES]) do
        if Matches(ns.ZoneName(zone), query) then
            return true
        end
    end
    for _, spellID in ipairs(beast[ns.SPELLS]) do
        local info = ns.spellRank[spellID]
        if info and Matches(info.ability.name, query) then
            return true
        end
    end
    return false
end

local function FamilyAbilities(familyID)
    local list = {}
    for _, ability in ipairs(ns.abilityList) do
        if ability.families[familyID] then
            list[#list + 1] = ability
        end
    end
    return list
end

local function BuildList()
    local rows = {}
    local query = Panel.query
    if Panel.listView == "families" then
        for _, family in ipairs(ns.FAMILIES) do
            local beasts = ns.beastsByFamily[family.id] or {}
            local matches = beasts
            if query then
                matches = {}
                for _, npcID in ipairs(beasts) do
                    if BeastMatches(npcID, query) then
                        matches[#matches + 1] = npcID
                    end
                end
            end
            if #matches > 0 then
                local collapsed = not query and Panel.collapsed[family.id]
                rows[#rows + 1] = { kind = "family", family = family, count = #matches, collapsible = not query, collapsed = collapsed }
                if not collapsed then
                    for _, npcID in ipairs(matches) do
                        rows[#rows + 1] = { kind = "beast", npcID = npcID, indent = 22 }
                    end
                end
            end
        end
    elseif not ns.abilitiesLoaded then
        rows[#rows + 1] = { kind = "text", text = LOADING }
    else
        for _, ability in ipairs(ns.abilityList) do
            if not query or Matches(ability.name, query) then
                rows[#rows + 1] = { kind = "ability", ability = ability }
            end
        end
    end
    if #rows == 0 then
        rows[1] = { kind = "text", text = "Nothing found." }
    end
    return rows
end

-- Detail page ------------------------------------------------------------------

local function FamilyNames(families)
    local names = {}
    for familyID in pairs(families) do
        local family = ns.FAMILY_BY_ID[familyID]
        if family then
            names[#names + 1] = family.name
        end
    end
    table.sort(names)
    return table.concat(names, ", ")
end

local BuildDetail = {}

function BuildDetail.beast(npcID)
    local beast = ns.BEASTS[npcID]
    local family = ns.FAMILY_BY_ID[beast[ns.FAMILY]]
    local rows = {}
    rows[#rows + 1] = { kind = "title", text = BeastName(beast), icon = family and family.icon }

    local line = "Level " .. ns.LevelText(beast) .. " " .. (family and family.name or "")
    if bit.band(beast[ns.FLAGS], ns.FLAG_RARE) ~= 0 then
        line = line .. ", rare"
    end
    if bit.band(beast[ns.FLAGS], ns.FLAG_ELITE) ~= 0 then
        line = line .. ", elite"
    end
    rows[#rows + 1] = { kind = "text", text = line }
    if beast[ns.SPEED] then
        rows[#rows + 1] = { kind = "text", text = string.format("Attack speed: %.2f", beast[ns.SPEED] / 100) }
    end
    rows[#rows + 1] = { kind = "text", text = "Zones: " .. ns.ZoneList(beast) }

    rows[#rows + 1] = { kind = "spacer" }
    rows[#rows + 1] = { kind = "header", text = "Teaches" }
    local any = false
    for _, spellID in ipairs(beast[ns.SPELLS]) do
        local info = ns.spellRank[spellID]
        if info then
            rows[#rows + 1] = { kind = "ability", ability = info.ability, rank = info.rank }
            any = true
        end
    end
    if not any then
        rows[#rows + 1] = { kind = "text", text = ns.abilitiesLoaded and "Nothing." or LOADING }
    end
    return rows
end

function BuildDetail.ability(name)
    local ability = ns.abilities[name]
    if not ability then
        return { { kind = "text", text = LOADING } }
    end
    local rows = {}
    rows[#rows + 1] = { kind = "title", text = ability.name, icon = ability.icon }
    rows[#rows + 1] = { kind = "text", text = string.format("Your rank: %d / %d", ns.KnownRank(ability), ability.topRank) }
    rows[#rows + 1] = { kind = "text", text = "Learned by: " .. FamilyNames(ability.families) }
    for rank = 1, ability.topRank do
        local rankInfo = ability.ranks[rank]
        rows[#rows + 1] = { kind = "spacer" }
        local text = "Rank " .. rank
        local level = rankInfo and ns.TRAINING_LEVEL[rankInfo.spellID]
        if level then
            text = text .. "  (pet level " .. level .. ")"
        end
        rows[#rows + 1] = { kind = "header", text = text, right = RankStatus(ability, rank) }
        if rankInfo then
            for _, npcID in ipairs(rankInfo.teachers) do
                rows[#rows + 1] = { kind = "beast", npcID = npcID, indent = 8 }
            end
        else
            rows[#rows + 1] = { kind = "text", text = "No beast known to teach it." }
        end
    end
    return rows
end

function BuildDetail.family(familyID)
    local family = ns.FAMILY_BY_ID[familyID]
    local rows = {}
    rows[#rows + 1] = { kind = "title", text = family.name, icon = family.icon }
    rows[#rows + 1] = { kind = "text", text = string.format("%d tameable beasts", #(ns.beastsByFamily[familyID] or {})) }
    rows[#rows + 1] = { kind = "spacer" }
    rows[#rows + 1] = { kind = "header", text = "Abilities" }
    if not ns.abilitiesLoaded then
        rows[#rows + 1] = { kind = "text", text = LOADING }
    else
        local list = FamilyAbilities(familyID)
        for _, ability in ipairs(list) do
            rows[#rows + 1] = { kind = "ability", ability = ability }
        end
        if #list == 0 then
            rows[#rows + 1] = { kind = "text", text = "Nothing." }
        end
    end
    return rows
end

-- Panel ------------------------------------------------------------------------

local PanelMixin = {}

function PanelMixin:RefreshList()
    self.ListBox:SetDataProvider(CreateDataProvider(BuildList()), ScrollBoxConstants.RetainScrollPosition)
end

function PanelMixin:RefreshDetail()
    local detail = self.detail
    local rows
    if detail then
        rows = BuildDetail[detail.kind](detail.id)
    else
        rows = {
            { kind = "title", text = "Hunter Companion", icon = "Interface\\Icons\\Ability_Hunter_BeastTaming" },
            { kind = "text", text = "Pick a family, beast or ability on the left." },
            { kind = "spacer" },
            { kind = "text", text = "Known ranks come from the game and from your last visit to Beast Training. Open Beast Training with each pet family to keep them up to date." },
        }
    end
    self.DetailBox:SetDataProvider(CreateDataProvider(rows), ScrollBoxConstants.RetainScrollPosition)
end

function PanelMixin:ShowDetail(kind, id)
    if not (self.detail and self.detail.kind == kind and self.detail.id == id) then
        if self.detail then
            table.insert(self.history, self.detail)
        end
        self.detail = { kind = kind, id = id }
        self.DetailBox:SetDataProvider(CreateDataProvider({}))
    end
    self:RefreshDetail()
    self:Layout()
end

function PanelMixin:Back()
    self.detail = table.remove(self.history)
    self.DetailBox:SetDataProvider(CreateDataProvider({}))
    self:RefreshDetail()
    self:Layout()
end

function PanelMixin:SetListView(view)
    self.listView = view
    for _, tab in ipairs(self.viewTabs) do
        if tab.view == view then
            PanelTemplates_SelectTab(tab)
        else
            PanelTemplates_DeselectTab(tab)
        end
    end
    self:RefreshList()
end

function PanelMixin:IsNarrow()
    return self:GetParent():GetWidth() < 800
end

local function CopyTexture(dst, src)
    if not src then
        return
    end
    local atlas = src:GetAtlas()
    if atlas then
        dst:SetAtlas(atlas)
    else
        dst:SetTexture(src:GetTexture())
        dst:SetTexCoord(src:GetTexCoord())
    end
end

function PanelMixin:Layout()
    local book = self:GetParent()
    local narrow = self:IsNarrow()

    CopyTexture(self.BGLeft, book.BookBGLeft)
    CopyTexture(self.BGRight, book.BookBGRight)
    CopyTexture(self.BGHalved, book.BookBGHalved)
    self.BGLeft:SetShown(not narrow)
    self.BGRight:SetShown(not narrow)
    self.BGHalved:SetShown(narrow)

    self.DetailPage:ClearAllPoints()
    if narrow then
        self.DetailPage:SetPoint("TOPLEFT", self.ListPage)
        self.DetailPage:SetPoint("BOTTOMRIGHT", self.ListPage)
        local showDetail = self.detail ~= nil
        self.ListPage:SetShown(not showDetail)
        self.DetailPage:SetShown(showDetail)
        self.BackButton:SetShown(showDetail)
    else
        self.DetailPage:SetPoint("TOPRIGHT", -50, -28)
        self.DetailPage:SetSize(460, 590)
        self.ListPage:Show()
        self.DetailPage:Show()
        self.BackButton:SetShown(#self.history > 0)
    end
end

function PanelMixin:Refresh()
    self:RefreshList()
    self:RefreshDetail()
end

local function CreatePanel(book)
    local psf = PlayerSpellsFrame
    local panel = Mixin(CreateFrame("Frame", "ForgedForeverHunterCompanionPanel", book), PanelMixin)
    Panel = panel -- the list and row code below use it while the panel is built
    panel:Hide()
    panel:SetAllPoints(book)
    -- Above the spell pages, below the window's border and close button.
    local level = book:GetFrameLevel() + 50
    if psf.NineSlice then
        level = math.min(level, psf.NineSlice:GetFrameLevel() - 1)
    end
    panel:SetFrameLevel(level)
    panel:EnableMouse(true)
    panel:EnableMouseWheel(true)

    panel.listView = "families"
    panel.collapsed = {}
    for _, family in ipairs(ns.FAMILIES) do
        panel.collapsed[family.id] = true
    end
    panel.history = {}

    panel.BGLeft = panel:CreateTexture(nil, "BACKGROUND")
    panel.BGLeft:SetPoint("TOPLEFT")
    panel.BGLeft:SetPoint("BOTTOMRIGHT", panel, "BOTTOM")
    panel.BGRight = panel:CreateTexture(nil, "BACKGROUND")
    panel.BGRight:SetPoint("TOPLEFT", panel, "TOP")
    panel.BGRight:SetPoint("BOTTOMRIGHT")
    panel.BGHalved = panel:CreateTexture(nil, "BACKGROUND")
    panel.BGHalved:SetAllPoints()

    measure = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    measure:SetWordWrap(true)
    measure:Hide()

    -- List page: search, Families / Abilities tabs, list.
    local listPage = CreateFrame("Frame", nil, panel)
    listPage:SetPoint("TOPLEFT", 75, -28)
    listPage:SetSize(460, 590)
    panel.ListPage = listPage

    local search = CreateFrame("EditBox", nil, listPage, "SearchBoxTemplate")
    search:SetSize(200, 20)
    search:SetPoint("TOPLEFT", 8, -4)
    search:HookScript("OnTextChanged", function(box)
        local text = strtrim(box:GetText() or ""):lower()
        panel.query = text ~= "" and text or nil
        panel:RefreshList()
    end)
    panel.SearchBox = search

    panel.viewTabs = {}
    local previous
    for _, info in ipairs({ { view = "abilities", text = "Abilities" }, { view = "families", text = "Families" } }) do
        local tab = CreateFrame("Button", nil, listPage, "PanelTopTabButtonTemplate")
        tab.view = info.view
        tab:SetText(info.text)
        PanelTemplates_TabResize(tab, 0)
        if previous then
            tab:SetPoint("RIGHT", previous, "LEFT", -2, 0)
        else
            tab:SetPoint("TOPRIGHT", -14, 0)
        end
        tab:SetScript("OnClick", function()
            PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
            panel:SetListView(info.view)
        end)
        table.insert(panel.viewTabs, tab)
        previous = tab
    end

    panel.ListBox = CreateList(listPage)
    panel.ListBox:SetPoint("TOPLEFT", 0, -36)
    panel.ListBox:SetPoint("BOTTOMRIGHT", -18, 0)

    -- Detail page.
    local detailPage = CreateFrame("Frame", nil, panel)
    panel.DetailPage = detailPage
    panel.DetailBox = CreateList(detailPage)
    panel.DetailBox:SetPoint("TOPLEFT", 0, -36)
    panel.DetailBox:SetPoint("BOTTOMRIGHT", -18, 0)

    local back = CreateFrame("Button", nil, detailPage, "UIPanelButtonTemplate")
    back:SetSize(80, 22)
    back:SetPoint("TOPLEFT", 4, -4)
    back:SetText("Back")
    back:SetScript("OnClick", function()
        panel:Back()
    end)
    panel.BackButton = back

    panel:SetScript("OnShow", function(self)
        self:Layout()
        self:Refresh()
        ns:LoadAbilities(function()
            if self:IsShown() then
                self:Refresh()
            end
        end)
    end)
    book:HookScript("OnSizeChanged", function()
        if panel:IsShown() then
            panel:Layout()
        end
    end)

    panel:SetListView("families")
    return panel
end

-- Spellbook / Beasts tabs ------------------------------------------------------

local function SelectTab(index)
    for i, tab in ipairs(tabs) do
        if i == index then
            PanelTemplates_SelectTab(tab)
        else
            PanelTemplates_DeselectTab(tab)
        end
    end
    Panel:SetShown(index == 2)
end

function ns:SetupPanel()
    local psf = PlayerSpellsFrame
    local book = psf and psf.SpellBookFrame
    if not book or Panel then
        return
    end
    Panel = CreatePanel(book)

    -- The tabs live on a frame of our own, so PanelTabButtonTemplate's
    -- parentArray never writes into Blizzard's frame.
    local tabHolder = CreateFrame("Frame", nil, psf)
    tabHolder:SetSize(1, 1)
    tabHolder:SetPoint("TOPLEFT", psf, "BOTTOMLEFT")

    for i, text in ipairs({ SPELLBOOK, BEASTS_TAB }) do
        local tab = CreateFrame("Button", nil, tabHolder, "PanelTabButtonTemplate")
        tab:SetText(text)
        PanelTemplates_TabResize(tab, 0)
        if i == 1 then
            tab:SetPoint("TOPLEFT", psf, "BOTTOMLEFT", 12, 2)
        else
            tab:SetPoint("TOPLEFT", tabs[i - 1], "TOPRIGHT", 3, 0)
        end
        tab:SetScript("OnClick", function()
            PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
            SelectTab(i)
        end)
        tabs[i] = tab
    end
    SelectTab(1)

    -- Only under the spellbook, not under talents.
    local function UpdateTabs()
        local onSpellBook = psf:GetTab() == psf.spellBookTabID
        tabHolder:SetShown(onSpellBook)
        if not onSpellBook then
            SelectTab(1)
        end
    end
    EventRegistry:RegisterCallback("PlayerSpellsFrame.TabSet", UpdateTabs, Panel)
    psf:HookScript("OnShow", UpdateTabs)
    psf:HookScript("OnHide", function()
        SelectTab(1)
    end)
    UpdateTabs()

    ns.OnKnownRanksChanged = function()
        if Panel:IsShown() then
            Panel:Refresh()
        end
    end
end
