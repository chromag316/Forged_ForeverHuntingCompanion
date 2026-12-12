local addonName, ns = ...

-- Beast fields (Data/Beasts.lua rows).
ns.NAME, ns.FAMILY, ns.MIN, ns.MAX, ns.FLAGS, ns.SPEED, ns.ZONES, ns.SPELLS = 1, 2, 3, 4, 5, 6, 7, 8
ns.FLAG_RARE, ns.FLAG_ELITE = 1, 2

-- CreatureFamily IDs of hunter pets, in the order the browser lists them.
ns.FAMILIES = {
    { id = 24,  name = "Bat",           icon = "Interface\\Icons\\Ability_Hunter_Pet_Bat" },
    { id = 4,   name = "Bear",          icon = "Interface\\Icons\\Ability_Hunter_Pet_Bear" },
    { id = 5,   name = "Boar",          icon = "Interface\\Icons\\Ability_Hunter_Pet_Boar" },
    { id = 7,   name = "Carrion Bird",  icon = "Interface\\Icons\\Ability_Hunter_Pet_Vulture" },
    { id = 2,   name = "Cat",           icon = "Interface\\Icons\\Ability_Hunter_Pet_Cat" },
    { id = 8,   name = "Crab",          icon = "Interface\\Icons\\Ability_Hunter_Pet_Crab" },
    { id = 6,   name = "Crocolisk",     icon = "Interface\\Icons\\Ability_Hunter_Pet_Crocolisk" },
    { id = 319, name = "Fox",           icon = "Interface\\Icons\\Ability_Hunter_Pet_Fox" },
    { id = 9,   name = "Gorilla",       icon = "Interface\\Icons\\Ability_Hunter_Pet_Gorilla" },
    { id = 25,  name = "Hyena",         icon = "Interface\\Icons\\Ability_Hunter_Pet_Hyena" },
    { id = 26,  name = "Owl",           icon = "Interface\\Icons\\Ability_Hunter_Pet_Owl" },
    { id = 11,  name = "Raptor",        icon = "Interface\\Icons\\Ability_Hunter_Pet_Raptor" },
    { id = 20,  name = "Scorpid",       icon = "Interface\\Icons\\Ability_Hunter_Pet_Scorpid" },
    { id = 3,   name = "Spider",        icon = "Interface\\Icons\\Ability_Hunter_Pet_Spider" },
    { id = 12,  name = "Tallstrider",   icon = "Interface\\Icons\\Ability_Hunter_Pet_TallStrider" },
    { id = 21,  name = "Turtle",        icon = "Interface\\Icons\\Ability_Hunter_Pet_Turtle" },
    { id = 27,  name = "Wind Serpent",  icon = "Interface\\Icons\\Ability_Hunter_Pet_WindSerpent" },
    { id = 1,   name = "Wolf",          icon = "Interface\\Icons\\Ability_Hunter_Pet_Wolf" },
}
ns.FAMILY_BY_ID = {}
for _, family in ipairs(ns.FAMILIES) do
    ns.FAMILY_BY_ID[family.id] = family
    -- The game's own family icon, the one the stable shows, when it has one:
    -- the Fox has no Ability_Hunter_Pet_ icon in this client.
    local info = C_CreatureInfo and C_CreatureInfo.GetCreatureFamilyInfo
        and C_CreatureInfo.GetCreatureFamilyInfo(family.id)
    if info and info.iconFile and info.iconFile ~= 0 then
        family.icon = info.iconFile
    end
end

function ns:Print(msg)
    print("|cfff07d30Forged|r Hunting Companion: " .. tostring(msg))
end

-- Beasts by family -------------------------------------------------------------

-- ns.beastsByFamily[familyID] = { npcID, ... } sorted by level, then name.
ns.beastsByFamily = {}
for npcID, beast in pairs(ns.BEASTS) do
    local list = ns.beastsByFamily[beast[ns.FAMILY]]
    if not list then
        list = {}
        ns.beastsByFamily[beast[ns.FAMILY]] = list
    end
    list[#list + 1] = npcID
end

local function CompareBeasts(a, b)
    local ba, bb = ns.BEASTS[a], ns.BEASTS[b]
    if ba[ns.MIN] ~= bb[ns.MIN] then
        return ba[ns.MIN] < bb[ns.MIN]
    end
    return ba[ns.NAME] < bb[ns.NAME]
end
ns.CompareBeasts = CompareBeasts

for _, list in pairs(ns.beastsByFamily) do
    table.sort(list, CompareBeasts)
end

-- Zones ------------------------------------------------------------------------

local zoneNames = {}

-- A zone in the data is an AreaTable ID, "m<uiMapID>" or "i<instance map ID>".
function ns.ZoneName(zone)
    local name = zoneNames[zone]
    if name then
        return name
    end
    if type(zone) == "number" then
        name = C_Map.GetAreaInfo(zone)
    else
        local kind, id = zone:sub(1, 1), tonumber(zone:sub(2))
        if kind == "m" then
            local info = C_Map.GetMapInfo(id)
            name = info and info.name
        elseif kind == "i" then
            name = GetRealZoneText(id)
        end
    end
    if not name or name == "" then
        name = UNKNOWN
    end
    zoneNames[zone] = name
    return name
end

-- "Elwynn Forest, Westfall" (the first few zones, most spawns first).
function ns.ZoneList(beast, max)
    local names = {}
    for i, zone in ipairs(beast[ns.ZONES]) do
        if max and i > max then
            names[#names + 1] = "..."
            break
        end
        names[#names + 1] = ns.ZoneName(zone)
    end
    return table.concat(names, ", ")
end

function ns.LevelText(beast)
    if beast[ns.MIN] == beast[ns.MAX] then
        return tostring(beast[ns.MIN])
    end
    return beast[ns.MIN] .. "-" .. beast[ns.MAX]
end

-- Abilities --------------------------------------------------------------------
-- Names, ranks and icons come from the game's spell data, so they are in the
-- client's language. They load asynchronously; ns:LoadAbilities calls back once
-- every ability spell is in.

-- ns.abilities[name] = { name, icon, topRank, ranks = { [rank] = { spellID, teachers = { npcID, ... } } }, families = { [familyID] = true } }
-- ns.abilityList = { ability, ... } sorted by name
-- ns.spellRank[spellID] = { ability, rank }
ns.abilities, ns.abilityList, ns.spellRank = {}, {}, {}
ns.abilitiesLoaded = false

local function BuildAbilities()
    local abilities, spellRank = {}, {}
    for npcID, beast in pairs(ns.BEASTS) do
        for _, spellID in ipairs(beast[ns.SPELLS]) do
            local info = spellRank[spellID]
            if not info then
                local name = C_Spell.GetSpellName(spellID)
                if name then
                    local subtext = C_Spell.GetSpellSubtext(spellID)
                    local rank = tonumber(subtext and subtext:match("(%d+)")) or 1
                    local ability = abilities[name]
                    if not ability then
                        ability = { name = name, icon = C_Spell.GetSpellTexture(spellID), topRank = 0, ranks = {}, families = {} }
                        abilities[name] = ability
                    end
                    ability.topRank = math.max(ability.topRank, rank)
                    ability.ranks[rank] = ability.ranks[rank] or { spellID = spellID, teachers = {} }
                    info = { ability = ability, rank = rank }
                    spellRank[spellID] = info
                end
            end
            if info then
                local teachers = info.ability.ranks[info.rank].teachers
                teachers[#teachers + 1] = npcID
                info.ability.families[beast[ns.FAMILY]] = true
            end
        end
    end

    local list = {}
    for _, ability in pairs(abilities) do
        for _, rankInfo in pairs(ability.ranks) do
            table.sort(rankInfo.teachers, CompareBeasts)
        end
        list[#list + 1] = ability
    end
    table.sort(list, function(a, b) return a.name < b.name end)

    ns.abilities, ns.abilityList, ns.spellRank = abilities, list, spellRank
    ns.abilitiesLoaded = true
end

local loadCallbacks
function ns:LoadAbilities(callback)
    if ns.abilitiesLoaded then
        callback()
        return
    end
    if loadCallbacks then
        table.insert(loadCallbacks, callback)
        return
    end
    loadCallbacks = { callback }

    local pending, seen = 0, {}
    local function Done()
        pending = pending - 1
        if pending == 0 then
            BuildAbilities()
            local callbacks = loadCallbacks
            loadCallbacks = nil
            for _, fn in ipairs(callbacks) do
                fn()
            end
        end
    end

    pending = 1 -- held until every load is queued
    for _, beast in pairs(ns.BEASTS) do
        for _, spellID in ipairs(beast[ns.SPELLS]) do
            if not seen[spellID] and C_Spell.DoesSpellExist(spellID) then
                seen[spellID] = true
                pending = pending + 1
                Spell:CreateFromSpellID(spellID):ContinueOnSpellLoad(Done)
            end
        end
    end
    Done()
end

-- Known ranks ------------------------------------------------------------------
-- A rank counts as known when the game says the hunter knows its spell, or when
-- Beast Training last showed it as learned (ForgedForeverHuntingCompanionCharDB.ranks,
-- by ability name).

local function PlayerKnows(spellID)
    return C_SpellBook.IsSpellKnown(spellID, Enum.SpellBookSpellBank.Player)
end

function ns.IsRankKnown(ability, rank)
    local rankInfo = ability.ranks[rank]
    if rankInfo and PlayerKnows(rankInfo.spellID) then
        return true
    end
    local trained = ns.charDB and ns.charDB.ranks[ability.name]
    return trained ~= nil and trained >= rank
end

function ns.KnownRank(ability)
    local known = ns.charDB and ns.charDB.ranks[ability.name] or 0
    for rank, rankInfo in pairs(ability.ranks) do
        if rank > known and PlayerKnows(rankInfo.spellID) then
            known = rank
        end
    end
    return known
end

-- Reads Beast Training (the trainer window in pet mode) for learned ranks.
-- Beast Training lists only abilities the hunter has learned: "available" and
-- "unavailable" ones the pet can still be taught, "used" ones it knows. All of
-- them count, whatever their type.
local FILTERS = { "available", "unavailable", "used" }

local function ReadServices()
    local changed = false
    for i = 1, GetNumTrainerServices() do
        local name, _, _, _, subText = GetTrainerServiceInfo(i)
        if name and name ~= "" then
            local rank = tonumber(subText and subText:match("(%d+)")) or 1
            if (ns.charDB.ranks[name] or 0) < rank then
                ns.charDB.ranks[name] = rank
                changed = true
            end
        end
    end
    return changed
end

local scanning = false

local function ScanBeastTraining(fullScan)
    if scanning or not ns.charDB or C_Trainer.GetTrainerType() ~= Enum.TrainerType.Pet then
        return
    end
    local changed = ReadServices()
    -- The window's filters hide some of the list (learned ones by default).
    -- When it opens, show everything for a moment, read it, and put the
    -- filters back as they were.
    if fullScan then
        local hidden = {}
        for _, filter in ipairs(FILTERS) do
            if not GetTrainerServiceTypeFilter(filter) then
                hidden[#hidden + 1] = filter
            end
        end
        if #hidden > 0 then
            scanning = true
            for _, filter in ipairs(hidden) do
                SetTrainerServiceTypeFilter(filter, true)
            end
            changed = ReadServices() or changed
            for _, filter in ipairs(hidden) do
                SetTrainerServiceTypeFilter(filter, false)
            end
            scanning = false
        end
    end
    if changed and ns.OnKnownRanksChanged then
        ns.OnKnownRanksChanged()
    end
end

-- Setup ------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_LOADED" and arg1 == addonName then
        self:UnregisterEvent("ADDON_LOADED")
        if UnitClassBase("player") ~= "HUNTER" then
            return
        end
        ForgedForeverHuntingCompanionCharDB = ForgedForeverHuntingCompanionCharDB or {}
        ns.charDB = ForgedForeverHuntingCompanionCharDB
        ns.charDB.ranks = ns.charDB.ranks or {}

        self:RegisterEvent("TRAINER_SHOW")
        self:RegisterEvent("TRAINER_UPDATE")
        EventUtil.ContinueOnAddOnLoaded("Blizzard_PlayerSpells", function()
            ns:SetupPanel()
        end)
    elseif event == "TRAINER_SHOW" then
        ScanBeastTraining(true)
    elseif event == "TRAINER_UPDATE" then
        ScanBeastTraining(false)
    end
end)
