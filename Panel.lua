local _, ns = ...

-- The Beasts page: a panel laid over Blizzard's spellbook pages, switched to
-- with a "Beasts" tab under the spellbook (next to a "Spellbook" tab that
-- switches back). It is drawn like the spellbook: icon tabs at the top, group
-- headers, two columns of framed icons per page and page arrows. Blizzard's
-- frames are only hooked, never changed.

local BEASTS_TAB = "Beasts"
local CHECK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:%d|t"
local RARE_COLOR = CreateColor(0, 0.44, 0.87)
local NEW_COLOR = "|cff40ff40"
local UNLEARNED_ALPHA = 0.6

local CATEGORY_BEASTS, CATEGORY_ABILITIES = 1, 2

local Panel
local bottomTabs = {}
local beastsSelected = false

local function FontColor()
    return SPELLBOOK_FONT_COLOR or CreateColor(0.2, 0.12, 0.05)
end

-- "1 beast", "5 beasts".
local function Beasts(count)
    return count == 1 and "1 beast" or (count .. " beasts")
end

-- Data ---------------------------------------------------------------------------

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

-- True when the beast teaches a rank above the one the hunter knows.
local function TeachesNew(beast)
    for _, spellID in ipairs(beast[ns.SPELLS]) do
        local info = ns.spellRank[spellID]
        if info and info.rank > ns.KnownRank(info.ability) then
            return true
        end
    end
    return false
end

local function BeastItem(npcID, newRank)
    return { templateKey = "ITEM", kind = "beast", npcID = npcID, newRank = newRank }
end

-- The beasts of one family that match the search (all of them without one).
local function FamilyBeasts(family, query)
    local familyMatches = query and Matches(family.name, query)
    local elements = {}
    for _, npcID in ipairs(ns.beastsByFamily[family.id] or {}) do
        if not query or familyMatches or BeastMatches(npcID, query) then
            elements[#elements + 1] = BeastItem(npcID)
        end
    end
    return elements
end

-- The first Beasts page: one tile per family. While searching, the matching
-- beasts instead, grouped by family.
local function BuildFamilyGroups(query)
    local groups = {}
    if not query then
        local elements = {}
        for _, family in ipairs(ns.FAMILIES) do
            if ns.beastsByFamily[family.id] then
                elements[#elements + 1] = { templateKey = "ITEM", kind = "family", family = family }
            end
        end
        groups[1] = { header = { templateKey = "HEADER", text = "Families" }, elements = elements }
        return groups
    end
    for _, family in ipairs(ns.FAMILIES) do
        local elements = FamilyBeasts(family, query)
        if #elements > 0 then
            groups[#groups + 1] = { header = { templateKey = "HEADER", text = family.name }, elements = elements }
        end
    end
    return groups
end

local function BuildBeastGroups(family, query)
    local elements = FamilyBeasts(family, query)
    if #elements == 0 then
        return {}
    end
    return { { header = { templateKey = "HEADER", text = family.name }, elements = elements } }
end

local function FamilyLevels(family)
    local low, high
    for _, npcID in ipairs(ns.beastsByFamily[family.id] or {}) do
        local beast = ns.BEASTS[npcID]
        low = math.min(low or beast[ns.MIN], beast[ns.MIN])
        high = math.max(high or beast[ns.MAX], beast[ns.MAX])
    end
    return low, high
end

local function FamilyTeachesNew(family)
    for _, npcID in ipairs(ns.beastsByFamily[family.id] or {}) do
        if TeachesNew(ns.BEASTS[npcID]) then
            return true
        end
    end
    return false
end

local function BuildAbilityGroups(query)
    local elements = {}
    for _, ability in ipairs(ns.abilityList) do
        if not query or Matches(ability.name, query) or Matches(FamilyNames(ability.families), query) then
            elements[#elements + 1] = { templateKey = "ITEM", kind = "ability", ability = ability }
        end
    end
    if #elements == 0 then
        return {}
    end
    return { { header = { templateKey = "HEADER", text = "Abilities" }, elements = elements } }
end

local function RankTeachers(rankInfo, query)
    local count = 0
    for _, npcID in ipairs(rankInfo.teachers) do
        if not query or BeastMatches(npcID, query) then
            count = count + 1
        end
    end
    return count
end

-- One ability: a tile per rank.
local function BuildRankGroups(ability, query)
    local elements = {}
    for rank = 1, ability.topRank do
        local rankInfo = ability.ranks[rank]
        if rankInfo and RankTeachers(rankInfo, query) > 0 then
            elements[#elements + 1] = { templateKey = "ITEM", kind = "rank", ability = ability, rank = rank }
        end
    end
    if #elements == 0 then
        return {}
    end
    return { { header = { templateKey = "HEADER", text = ability.name }, elements = elements } }
end

local function RankTitle(ability, rank)
    return ability.name .. " - Rank " .. rank
end

-- One rank: every beast that teaches it.
local function BuildTeacherGroups(ability, rank, query)
    local rankInfo = ability.ranks[rank]
    local new = rank > ns.KnownRank(ability)
    local elements = {}
    for _, npcID in ipairs(rankInfo and rankInfo.teachers or {}) do
        if not query or BeastMatches(npcID, query) then
            elements[#elements + 1] = BeastItem(npcID, new)
        end
    end
    if #elements == 0 then
        return {}
    end
    local text = RankTitle(ability, rank)
    if ns.IsRankKnown(ability, rank) then
        text = text .. " " .. CHECK:format(20)
    end
    return { { header = { templateKey = "HEADER", text = text }, elements = elements } }
end

-- Tooltips -----------------------------------------------------------------------

local function BeastTooltip(owner, npcID)
    local beast = ns.BEASTS[npcID]
    local family = ns.FAMILY_BY_ID[beast[ns.FAMILY]]
    local tooltip = GameTooltip
    tooltip:SetOwner(owner, "ANCHOR_RIGHT")

    if bit.band(beast[ns.FLAGS], ns.FLAG_RARE) ~= 0 then
        tooltip:AddLine(beast[ns.NAME], RARE_COLOR:GetRGB())
    else
        tooltip:AddLine(beast[ns.NAME], HIGHLIGHT_FONT_COLOR:GetRGB())
    end
    local line = "Level " .. ns.LevelText(beast) .. " " .. (family and family.name or "")
    if bit.band(beast[ns.FLAGS], ns.FLAG_RARE) ~= 0 then
        line = line .. ", rare"
    end
    if bit.band(beast[ns.FLAGS], ns.FLAG_ELITE) ~= 0 then
        line = line .. ", elite"
    end
    tooltip:AddLine(line, 1, 1, 1)
    if beast[ns.SPEED] then
        tooltip:AddLine(string.format("Attack speed %.2f", beast[ns.SPEED] / 100), 1, 1, 1)
    end
    tooltip:AddLine(ns.ZoneList(beast), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)

    tooltip:AddLine(" ")
    local any = false
    for _, spellID in ipairs(beast[ns.SPELLS]) do
        local info = ns.spellRank[spellID]
        if info then
            if not any then
                tooltip:AddLine("Teaches")
                any = true
            end
            local name = info.ability.topRank > 1 and (info.ability.name .. " (Rank " .. info.rank .. ")") or info.ability.name
            local status = ""
            if ns.IsRankKnown(info.ability, info.rank) then
                status = CHECK:format(14)
            elseif info.rank > ns.KnownRank(info.ability) then
                status = NEW_COLOR .. "New|r"
            end
            tooltip:AddDoubleLine(name, status, 1, 1, 1, 1, 1, 1)
        end
    end
    if not any then
        tooltip:AddLine(ns.abilitiesLoaded and "Teaches nothing" or "Loading...", GRAY_FONT_COLOR:GetRGB())
    end
    tooltip:Show()
end

local function FamilyAbilityNames(familyID)
    local names = {}
    for _, ability in ipairs(ns.abilityList) do
        if ability.families[familyID] then
            names[#names + 1] = ability.name
        end
    end
    return table.concat(names, ", ")
end

local function FamilyTooltip(owner, family)
    local tooltip = GameTooltip
    tooltip:SetOwner(owner, "ANCHOR_RIGHT")
    tooltip:AddLine(family.name, HIGHLIGHT_FONT_COLOR:GetRGB())
    local low, high = FamilyLevels(family)
    tooltip:AddLine(string.format("%d tameable beasts, level %d-%d", #ns.beastsByFamily[family.id], low, high), 1, 1, 1)
    local abilities = FamilyAbilityNames(family.id)
    if abilities ~= "" then
        tooltip:AddLine("Abilities: " .. abilities, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
    end
    tooltip:AddLine("Click to see every " .. family.name:lower() .. ".", GREEN_FONT_COLOR:GetRGB())
    tooltip:Show()
end

local function AbilityTooltip(owner, ability)
    local tooltip = GameTooltip
    tooltip:SetOwner(owner, "ANCHOR_RIGHT")
    local known = ns.KnownRank(ability)
    local shown = ability.ranks[math.min(known + 1, ability.topRank)] or ability.ranks[ability.topRank]
    if shown then
        tooltip:SetSpellByID(shown.spellID)
    else
        tooltip:AddLine(ability.name, HIGHLIGHT_FONT_COLOR:GetRGB())
    end
    tooltip:AddLine(" ")
    tooltip:AddLine(string.format("Your rank: %d / %d", known, ability.topRank), 1, 1, 1)
    tooltip:AddLine("Learned by: " .. FamilyNames(ability.families), NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
    tooltip:AddLine("Click to see its ranks.", GREEN_FONT_COLOR:GetRGB())
    tooltip:Show()
end

local function RankTooltip(owner, ability, rank)
    local tooltip = GameTooltip
    tooltip:SetOwner(owner, "ANCHOR_RIGHT")
    local rankInfo = ability.ranks[rank]
    tooltip:SetSpellByID(rankInfo.spellID)
    tooltip:AddLine(" ")
    if ns.IsRankKnown(ability, rank) then
        tooltip:AddLine(CHECK:format(14) .. " Learned", 1, 1, 1)
    elseif rank > ns.KnownRank(ability) then
        tooltip:AddLine(NEW_COLOR .. "New|r")
    end
    local level = ns.TRAINING_LEVEL[rankInfo.spellID]
    if level then
        tooltip:AddLine("Pet level " .. level, 1, 1, 1)
    end
    tooltip:AddLine("Taught by " .. Beasts(#rankInfo.teachers), 1, 1, 1)
    tooltip:AddLine("Click to see the beasts that teach it.", GREEN_FONT_COLOR:GetRGB())
    tooltip:Show()
end

-- Page elements ------------------------------------------------------------------

local function InitHeader(frame, data)
    frame.Text:SetText(data.text)
    frame.Text:SetTextColor(FontColor():GetRGB())
end

local function ItemEnter(button)
    local item = button:GetParent()
    button.IconHighlight:Show()
    item.Backplate:SetAlpha(1)
    local data = item.data
    if data.kind == "beast" then
        BeastTooltip(button, data.npcID)
    elseif data.kind == "family" then
        FamilyTooltip(button, data.family)
    elseif data.kind == "rank" then
        RankTooltip(button, data.ability, data.rank)
    else
        AbilityTooltip(button, data.ability)
    end
end

local function ItemLeave(button)
    button.IconHighlight:Hide()
    button:GetParent().Backplate:SetAlpha(0.25)
    GameTooltip:Hide()
end

local function ItemClick(button)
    local data = button:GetParent().data
    if data.kind == "ability" then
        PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
        Panel:ShowAbility(data.ability)
    elseif data.kind == "rank" then
        PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
        Panel:ShowRank(data.ability, data.rank)
    elseif data.kind == "family" then
        PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
        Panel:ShowFamily(data.family)
    end
end

-- As the spellbook does: size each line to its text so the lines stack and
-- center, and hide empty ones.
local function TrimTextSpace(text)
    if not text:GetText() or text:GetText() == "" then
        text:SetHeight(1)
        text:Hide()
    else
        text:SetHeight(math.min(text:GetStringHeight(), text:GetLineHeight() * text:GetMaxLines()))
        text:Show()
    end
end

-- The nameplate dragons: silver for rare (rare elites too, as on nameplates),
-- gold for elite.
local function ClassificationAtlas(beast)
    if bit.band(beast[ns.FLAGS], ns.FLAG_RARE) ~= 0 then
        return "nameplates-icon-elite-silver"
    elseif bit.band(beast[ns.FLAGS], ns.FLAG_ELITE) ~= 0 then
        return "nameplates-icon-elite-gold"
    end
end

local function InitItem(frame, data)
    frame.data = data
    local button = frame.Button
    local r, g, b = FontColor():GetRGB()
    local name, subName, extra, icon = "", "", "", nil
    local unlearned, trainable = false, false
    local classification
    frame.TextContainer.Name:SetTextColor(r, g, b)

    if data.kind == "beast" then
        local beast = ns.BEASTS[data.npcID]
        local family = ns.FAMILY_BY_ID[beast[ns.FAMILY]]
        name = beast[ns.NAME]
        icon = family and family.icon
        subName = "Level " .. ns.LevelText(beast)
        local zone = beast[ns.ZONES][1]
        extra = zone and ns.ZoneName(zone) or ""
        classification = ClassificationAtlas(beast)
        if data.newRank == nil then
            trainable = TeachesNew(beast)
        else
            trainable = data.newRank
        end
    elseif data.kind == "family" then
        local family = data.family
        local low, high = FamilyLevels(family)
        name, icon = family.name, family.icon
        subName = Beasts(#ns.beastsByFamily[family.id])
        extra = string.format("Level %d-%d", low, high)
        trainable = FamilyTeachesNew(family)
    elseif data.kind == "rank" then
        local ability, rank = data.ability, data.rank
        local rankInfo = ability.ranks[rank]
        local known = ns.IsRankKnown(ability, rank)
        name, icon = "Rank " .. rank, ability.icon
        local level = ns.TRAINING_LEVEL[rankInfo.spellID]
        subName = level and ("Pet level " .. level) or ""
        extra = Beasts(#rankInfo.teachers)
        if known then
            name = name .. " " .. CHECK:format(14)
        end
        unlearned = not known
    else
        local ability = data.ability
        local known = ns.KnownRank(ability)
        name, icon = ability.name, ability.icon
        if known > 0 then
            subName = string.format("Rank %d / %d", known, ability.topRank)
        else
            subName = string.format("Not learned (%d ranks)", ability.topRank)
        end
        extra = FamilyNames(ability.families)
        unlearned = known == 0
    end

    frame.TextContainer.Name:SetText(name)
    frame.TextContainer.SubName:SetText(subName)
    frame.TextContainer.SubName:SetTextColor(r, g, b)
    frame.TextContainer.Extra:SetText(extra)
    frame.TextContainer.Extra:SetTextColor(r, g, b)
    frame.TextContainer:SetAlpha(unlearned and UNLEARNED_ALPHA or 1)
    TrimTextSpace(frame.TextContainer.Name)
    TrimTextSpace(frame.TextContainer.SubName)
    TrimTextSpace(frame.TextContainer.Extra)
    frame.TextContainer:Layout()

    button.Icon:SetTexture(icon or 134400)
    button.Icon:SetDesaturated(unlearned)
    button.Icon:SetAlpha(unlearned and UNLEARNED_ALPHA or 1)
    button.TrainableShadow:SetShown(trainable)
    button.TrainableBackplate:SetShown(trainable)
    button.IconHighlight:Hide()
    if classification then
        button.Classification:SetAtlas(classification)
    end
    button.Classification:SetShown(classification ~= nil)
    frame.Backplate:SetAlpha(0.25)

    button:SetScript("OnEnter", ItemEnter)
    button:SetScript("OnLeave", ItemLeave)
    button:SetScript("OnClick", ItemClick)
end

-- Panel --------------------------------------------------------------------------

local PanelMixin = {}

function PanelMixin:Refresh(retainPage)
    local groups
    if self.view == "rank" then
        groups = BuildTeacherGroups(self.ability, self.rank, self.query)
    elseif self.view == "ability" then
        groups = BuildRankGroups(self.ability, self.query)
    elseif self.view == "abilities" then
        groups = BuildAbilityGroups(self.query)
    elseif self.view == "family" then
        groups = BuildBeastGroups(self.family, self.query)
    else
        groups = BuildFamilyGroups(self.query)
    end
    self.Paged:SetDataProvider(CreateDataProvider(groups), retainPage)
    self.BackButton:SetShown(self.view ~= "families" and self.view ~= "abilities")
    self.Empty:SetShown(#groups == 0)
    if #groups == 0 then
        local loading = self.view ~= "families" and self.view ~= "family" and not ns.abilitiesLoaded
        self.Empty:SetText(loading and "Loading..." or "Nothing found.")
    end
end

function PanelMixin:SetCategory(tabID)
    self.view = tabID == CATEGORY_ABILITIES and "abilities" or "families"
    self.family, self.ability, self.rank = nil, nil, nil
    self:Refresh(false)
end

function PanelMixin:ShowFamily(family)
    self.view = "family"
    self.family = family
    self:Refresh(false)
end

function PanelMixin:ShowAbility(ability)
    self.view = "ability"
    self.ability = ability
    self:Refresh(false)
end

function PanelMixin:ShowRank(ability, rank)
    self.view = "rank"
    self.ability, self.rank = ability, rank
    self:Refresh(false)
end

-- One step up: rank to ability, ability to abilities, family to families.
function PanelMixin:Back()
    PlaySound(SOUNDKIT.IG_ABILITY_PAGE_TURN)
    if self.view == "rank" then
        self:ShowAbility(self.ability)
    else
        self:SetCategory(self.view == "ability" and CATEGORY_ABILITIES or CATEGORY_BEASTS)
    end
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
    local narrow = book:GetWidth() < 800

    CopyTexture(self.BGLeft, book.BookBGLeft)
    CopyTexture(self.BGRight, book.BookBGRight)
    CopyTexture(self.BGHalved, book.BookBGHalved)
    self.BGLeft:SetShown(not narrow)
    self.BGRight:SetShown(not narrow)
    self.BGHalved:SetShown(narrow)

    local views = narrow and 1 or 2
    if self.Paged.viewsPerPage ~= views then
        self.Paged:SetViewsPerPage(views, true)
    end
    self.Paged.View2:SetShown(not narrow)
end

local function CreatePanel(book)
    local psf = PlayerSpellsFrame
    local panel = Mixin(CreateFrame("Frame", "ForgedForeverHuntingCompanionPanel", book), PanelMixin)
    Panel = panel -- the code below uses it while the panel is built
    panel:Hide()
    panel:SetAllPoints(book)
    -- Above the spell pages, below the window's border and close button.
    local level = book:GetFrameLevel() + 50
    if psf.NineSlice then
        level = math.min(level, psf.NineSlice:GetFrameLevel() - 1)
    end
    panel:SetFrameLevel(level)
    panel:EnableMouse(true)
    panel.view = "families"

    panel.BGLeft = panel:CreateTexture(nil, "BACKGROUND")
    panel.BGLeft:SetPoint("TOPLEFT")
    panel.BGLeft:SetPoint("BOTTOMRIGHT", panel, "BOTTOM")
    panel.BGRight = panel:CreateTexture(nil, "BACKGROUND")
    panel.BGRight:SetPoint("TOPLEFT", panel, "TOP")
    panel.BGRight:SetPoint("BOTTOMRIGHT")
    panel.BGHalved = panel:CreateTexture(nil, "BACKGROUND")
    panel.BGHalved:SetAllPoints()

    -- Pages.
    local paged = CreateFrame("Frame", nil, panel, "ForgedForeverHuntingCompanionPagedTemplate")
    paged:SetPoint("TOPLEFT", 0, -50)
    paged:SetPoint("BOTTOMRIGHT")
    paged:SetElementTemplateData({
        HEADER = { template = "ForgedForeverHuntingCompanionHeaderTemplate", initFunc = InitHeader },
        ITEM = { template = "ForgedForeverHuntingCompanionItemTemplate", initFunc = InitItem },
    })
    paged.PagingControls.PageText:SetTextColor(FontColor():GetRGBA())
    panel.Paged = paged

    local empty = panel:CreateFontString(nil, "ARTWORK", "SystemFont_Large")
    empty:SetPoint("TOPLEFT", paged.View1, "TOPLEFT", 0, -10)
    empty:SetTextColor(FontColor():GetRGB())
    empty:Hide()
    panel.Empty = empty

    -- Back, at the bottom left where the page arrows are at the bottom right.
    local back = CreateFrame("Button", nil, paged, "ForgedForeverHuntingCompanionBackButtonTemplate")
    back:SetPoint("BOTTOMLEFT", 85, 40)
    back.Text:SetText("Back")
    back.Text:SetTextColor(FontColor():GetRGB())
    back:SetWidth(back.Arrow:GetWidth() + 8 + back.Text:GetStringWidth())
    local function GoBack()
        panel:Back()
    end
    back:SetScript("OnClick", GoBack)
    back.Arrow:SetScript("OnClick", GoBack)
    back:Hide()
    panel.BackButton = back

    -- Beasts / Abilities icon tabs, where the spellbook has its category tabs.
    local tabSystem = CreateFrame("Frame", nil, panel, "ForgedForeverHuntingCompanionTabSystemTemplate")
    tabSystem:SetPoint("TOPLEFT", 70, -26)
    tabSystem:SetTabSelectedCallback(function(tabID)
        panel:SetCategory(tabID)
        return false
    end)
    local beastsTab = tabSystem:AddTab(nil, "Interface\\Icons\\Ability_Hunter_BeastTaming")
    tabSystem:GetTabButton(beastsTab):SetTooltipText("Families")
    local abilitiesIcon = C_Spell.GetSpellTexture(5149) or "Interface\\Icons\\Ability_Hunter_BeastTraining"
    local abilitiesTab = tabSystem:AddTab(nil, abilitiesIcon)
    tabSystem:GetTabButton(abilitiesTab):SetTooltipText("Abilities")
    tabSystem:SetTabVisuallySelected(beastsTab)
    panel.TabSystem = tabSystem

    -- Search: the spellbook's search box, laid exactly over it.
    local search = CreateFrame("EditBox", nil, panel, "ForgedForeverHuntingCompanionSearchBoxTemplate")
    if book.SearchBox then
        search:SetAllPoints(book.SearchBox)
    else
        search:SetPoint("TOPRIGHT", -50, -23)
    end
    search.Instructions:SetText(COOLDOWN_VIEWER_SETTINGS_SEARCH_INSTRUCTIONS or SEARCH)
    search:HookScript("OnTextChanged", function(box)
        local text = strtrim(box:GetText() or ""):lower()
        local query = text ~= "" and text or nil
        if query ~= panel.query then
            panel.query = query
            panel:Refresh(false)
        end
    end)
    panel.SearchBox = search

    panel:SetScript("OnShow", function(self)
        self:Layout()
        self:Refresh(true)
        ns:LoadAbilities(function()
            if self:IsShown() then
                self:Refresh(true)
            end
        end)
    end)
    book:HookScript("OnSizeChanged", function()
        if panel:IsShown() then
            panel:Layout()
        end
    end)

    return panel
end

-- Spellbook / Beasts tabs under the window -------------------------------------

local function SelectBottomTab(index)
    for i, tab in ipairs(bottomTabs) do
        if i == index then
            PanelTemplates_SelectTab(tab)
        else
            PanelTemplates_DeselectTab(tab)
        end
    end
    beastsSelected = index == 2
    Panel:SetShown(beastsSelected)
    -- Window title: "Beasts" on the Beasts page, back to "Spellbook" after.
    local psf = PlayerSpellsFrame
    if beastsSelected then
        psf:SetTitle(BEASTS_TAB)
    elseif psf:GetTab() == psf.spellBookTabID then
        psf:SetTitle(SPELLBOOK)
    end
end

function ns:SetupPanel()
    local psf = PlayerSpellsFrame
    local book = psf and psf.SpellBookFrame
    if not book or Panel then
        return
    end
    CreatePanel(book)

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
            tab:SetPoint("TOPLEFT", bottomTabs[i - 1], "TOPRIGHT", 3, 0)
        end
        tab:SetScript("OnClick", function()
            PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
            SelectBottomTab(i)
        end)
        bottomTabs[i] = tab
    end
    SelectBottomTab(1)

    -- Only under the spellbook, not under talents.
    local function UpdateTabs()
        local onSpellBook = psf:GetTab() == psf.spellBookTabID
        tabHolder:SetShown(onSpellBook)
        if not onSpellBook then
            SelectBottomTab(1)
        end
    end
    EventRegistry:RegisterCallback("PlayerSpellsFrame.TabSet", UpdateTabs, Panel)
    psf:HookScript("OnShow", UpdateTabs)
    psf:HookScript("OnHide", function()
        SelectBottomTab(1)
    end)
    UpdateTabs()

    -- Blizzard sets the title again when it changes tabs; keep "Beasts".
    hooksecurefunc(psf, "UpdateFrameTitle", function()
        if beastsSelected and psf:GetTab() == psf.spellBookTabID then
            psf:SetTitle(BEASTS_TAB)
        end
    end)

    ns.OnKnownRanksChanged = function()
        if Panel:IsShown() then
            Panel:Refresh(true)
        end
    end
end
