-- Goals Forever: API probe (step 0)
-- Records which API functions, namespaces and events the Forever client exposes,
-- plus this character's bags, professions and spellbook, and full trainer lists.
-- Nothing here changes game state, except that trainer filters are briefly set to
-- "show all" during a trainer dump and then restored.
local _, ns = ...

local MAX_TRAINER_DUMPS = 40
local MAX_SERVICES = 400
local MAX_SPELLBOOK_ITEMS = 400

-- Function names worth checking directly (both Classic-era and Mainline spellings).
local CANDIDATES = {
  -- environment
  "GetBuildInfo", "GetMaxPlayerLevel", "GetMaxLevelForPlayerExpansion", "GetExpansionLevel",
  "GetServerTime", "C_Timer.After",
  -- xp / rest
  "UnitXP", "UnitXPMax", "GetXPExhaustion", "IsResting", "GetRestState", "GetTimeToWellRested",
  -- money
  "GetMoney", "GetMoneyString", "GetCoinTextureString",
  -- bags
  "GetContainerNumSlots", "C_Container.GetContainerNumSlots",
  "ContainerIDToInventoryID", "C_Container.ContainerIDToInventoryID",
  "GetBagName", "C_Container.GetBagName", "GetInventoryItemLink",
  -- professions
  "GetProfessions", "GetProfessionInfo", "GetNumSkillLines", "GetSkillLineInfo",
  "GetTradeSkillLine", "C_TradeSkillUI.GetAllProfessionTradeSkillLines",
  "C_TradeSkillUI.GetProfessionInfoBySkillLineID", "C_TradeSkillUI.GetBaseProfessionInfo",
  "C_TradeSkillUI.GetTradeSkillLine", "C_TradeSkillUI.GetAllRecipeIDs",
  -- trainer
  "GetNumTrainerServices", "GetTrainerServiceInfo", "GetTrainerServiceCost",
  "GetTrainerServiceLevelReq", "GetTrainerServiceSkillReq", "GetTrainerServiceSkillLine",
  "GetTrainerServiceNumAbilityReq", "GetTrainerServiceAbilityReq", "GetTrainerServiceDescription",
  "GetTrainerServiceItemLink", "GetTrainerServiceTypeFilter", "SetTrainerServiceTypeFilter",
  "IsTradeskillTrainer", "GetTrainerGreetingText", "BuyTrainerService",
  -- spells
  "GetNumSpellTabs", "GetSpellTabInfo", "GetSpellBookItemInfo", "GetSpellBookItemName",
  "C_SpellBook.GetNumSpellBookSkillLines", "C_SpellBook.GetSpellBookSkillLineInfo",
  "C_SpellBook.GetSpellBookItemInfo", "C_SpellBook.GetSpellBookItemLevelLearned",
  "C_SpellBook.IsSpellKnown", "C_SpellBook.IsSpellInSpellBook",
  "GetSpellLevelLearned", "C_Spell.GetSpellLevelLearned",
  "IsSpellKnown", "IsPlayerSpell", "GetSpellInfo", "C_Spell.GetSpellInfo",
}

-- Name fragments that make a global or C_ namespace interesting.
local PATTERNS = {
  "Trainer", "Legacy", "Rest", "Exhaustion", "Profession", "TradeSkill", "Skill",
  "XP", "Experience", "Container", "SpellBook", "Perk",
}

-- Events we may want to listen to later.
local EVENTS = {
  "TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_CLOSED", "SKILL_LINES_CHANGED",
  "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "PLAYER_XP_UPDATE", "UPDATE_EXHAUSTION",
  "PLAYER_UPDATE_RESTING", "PLAYER_MONEY", "BAG_UPDATE", "BAG_UPDATE_DELAYED",
  "BAG_CONTAINER_UPDATE", "LEARNED_SPELL_IN_TAB", "LEARNED_SPELL_IN_SKILL_LINE",
  "SPELLS_CHANGED", "PLAYER_LEVEL_UP", "CHAT_MSG_SKILL", "NEW_RECIPE_LEARNED",
}

local function matchesPattern(name)
  for _, p in ipairs(PATTERNS) do
    if string.find(name, p, 1, true) then return true end
  end
  return false
end

local function sortedList(t)
  table.sort(t)
  return t
end

---------------------------------------------------------------------------
-- Environment (account-wide)
---------------------------------------------------------------------------

local function probeEnvironment()
  local env = { time = time(), char = ns.charKey(), addonVersion = ns.VERSION }
  env.build = ns.call("GetBuildInfo")

  -- Direct candidates
  env.candidates = {}
  local found = 0
  for _, path in ipairs(CANDIDATES) do
    local t = type(ns.resolve(path))
    env.candidates[path] = t
    if t == "function" then found = found + 1 end
  end
  env.candidatesFound = found

  -- Scan _G for WOW_PROJECT_* constants, C_ namespaces and matching globals
  env.projectConstants = {}
  env.namespaces = {}
  env.namespaceFunctions = {}
  env.matchingGlobals = {}
  local nsNames, globals = {}, {}
  for key, value in pairs(_G) do
    if type(key) == "string" then
      if string.sub(key, 1, 11) == "WOW_PROJECT" then
        env.projectConstants[key] = ns.sanitize(value)
      elseif string.sub(key, 1, 2) == "C_" and type(value) == "table" then
        nsNames[#nsNames + 1] = key
        if matchesPattern(key) then
          local fns = {}
          for fname, fval in pairs(value) do
            if type(fval) == "function" and type(fname) == "string" then fns[#fns + 1] = fname end
          end
          env.namespaceFunctions[key] = sortedList(fns)
        end
      elseif type(value) == "function" and matchesPattern(key) and #globals < 400 then
        globals[#globals + 1] = key
      end
    end
  end
  env.namespaces = sortedList(nsNames)
  env.matchingGlobals = sortedList(globals)

  -- Enums that matter for spellbook / professions
  env.enums = {}
  if type(Enum) == "table" then
    for key, value in pairs(Enum) do
      if type(key) == "string" and matchesPattern(key) then
        env.enums[key] = ns.sanitize(value)
      end
    end
  end

  -- Which events the client accepts
  env.events = {}
  local testFrame = CreateFrame("Frame")
  for _, ev in ipairs(EVENTS) do
    env.events[ev] = pcall(testFrame.RegisterEvent, testFrame, ev) and true or false
  end
  testFrame:UnregisterAllEvents()

  return env
end

---------------------------------------------------------------------------
-- Character-specific probes
---------------------------------------------------------------------------

local function probeBags()
  local bags = {}
  for bag = 0, 5 do
    local entry = { bag = bag }
    local slots = ns.call("C_Container.GetContainerNumSlots", bag)
    if slots.missing then slots = ns.call("GetContainerNumSlots", bag) end
    entry.slots = slots
    if bag >= 1 then
      local inv = ns.first("C_Container.ContainerIDToInventoryID", bag)
        or ns.first("ContainerIDToInventoryID", bag)
      entry.inventoryID = inv
      if inv then
        local link = ns.first("GetInventoryItemLink", "player", inv)
        entry.link = link
        entry.itemName = link and string.match(link, "%[(.-)%]") or nil
      end
    end
    bags[#bags + 1] = entry
  end
  return bags
end

local function probeProfessions()
  local out = {}
  out.getProfessions = ns.call("GetProfessions")
  out.professionInfo = {}
  if not out.getProfessions.missing and not out.getProfessions.error then
    for i = 1, (out.getProfessions.n or 0) do
      local index = out.getProfessions[i]
      if type(index) == "number" then
        out.professionInfo[#out.professionInfo + 1] = {
          slot = i, index = index, info = ns.call("GetProfessionInfo", index),
        }
      end
    end
  end
  -- Classic-style skill list
  out.skillLines = {}
  local n = tonumber(ns.first("GetNumSkillLines")) or 0
  for i = 1, math.min(n, 80) do
    out.skillLines[i] = ns.call("GetSkillLineInfo", i)
  end
  out.allTradeSkillLines = ns.call("C_TradeSkillUI.GetAllProfessionTradeSkillLines")
  return out
end

local function probeSpellbook()
  local out = { route = "none", items = {} }
  local bank = (type(Enum) == "table" and type(Enum.SpellBookSpellBank) == "table")
    and Enum.SpellBookSpellBank.Player or nil

  local numLines = tonumber(ns.first("C_SpellBook.GetNumSpellBookSkillLines"))
  if numLines then
    out.route = "C_SpellBook"
    out.lines = {}
    for line = 1, numLines do
      local info = ns.first("C_SpellBook.GetSpellBookSkillLineInfo", line)
      out.lines[line] = info
      if type(info) == "table" then
        local offset = tonumber(info.itemIndexOffset) or 0
        local count = tonumber(info.numSpellBookItems) or 0
        for slot = offset + 1, offset + count do
          if #out.items >= MAX_SPELLBOOK_ITEMS then break end
          out.items[#out.items + 1] = {
            line = line,
            slot = slot,
            info = ns.call("C_SpellBook.GetSpellBookItemInfo", slot, bank),
            levelLearned = ns.call("C_SpellBook.GetSpellBookItemLevelLearned", slot, bank),
          }
        end
      end
    end
  else
    local numTabs = tonumber(ns.first("GetNumSpellTabs"))
    if numTabs then
      out.route = "classic"
      out.lines = {}
      for tab = 1, numTabs do
        local r = ns.call("GetSpellTabInfo", tab)
        out.lines[tab] = r
        local offset, count = tonumber(r[3]) or 0, tonumber(r[4]) or 0
        for slot = offset + 1, offset + count do
          if #out.items >= MAX_SPELLBOOK_ITEMS then break end
          out.items[#out.items + 1] = {
            line = tab,
            slot = slot,
            info = ns.call("GetSpellBookItemInfo", slot, "spell"),
            name = ns.call("GetSpellBookItemName", slot, "spell"),
          }
        end
      end
    end
  end

  -- If items carry a spellID, check the level-learned helpers on the first few.
  out.levelLearnedSamples = {}
  for i = 1, math.min(#out.items, 15) do
    local info = out.items[i].info and out.items[i].info[1]
    local spellID = type(info) == "table" and (info.spellID or info.actionID) or nil
    if type(spellID) == "number" then
      out.levelLearnedSamples[#out.levelLearnedSamples + 1] = {
        spellID = spellID,
        global = ns.call("GetSpellLevelLearned", spellID),
        cSpell = ns.call("C_Spell.GetSpellLevelLearned", spellID),
      }
    end
  end
  return out
end

local function probeCharacter()
  local _, classFile = UnitClass("player")
  return {
    time = time(),
    level = UnitLevel("player"),
    class = classFile,
    fullName = ns.call("UnitFullName", "player"),
    restState = ns.call("GetRestState"),
    exhaustion = ns.call("GetXPExhaustion"),
    xp = ns.call("UnitXP", "player"),
    xpMax = ns.call("UnitXPMax", "player"),
    bags = probeBags(),
    professions = probeProfessions(),
    spellbook = probeSpellbook(),
  }
end

function ns.runProbe()
  local okEnv, env = pcall(probeEnvironment)
  ns.db.probe.env = okEnv and env or { error = tostring(env) }

  local okChar, char = pcall(probeCharacter)
  ns.db.probe.chars[ns.charKey()] = okChar and char or { error = tostring(char) }

  if okEnv then
    local nsCount = #env.namespaces
    ns.msg(string.format("Environment: %d/%d known functions found, %d C_ namespaces.",
      env.candidatesFound, #CANDIDATES, nsCount))
  else
    ns.msg("Environment probe failed: " .. tostring(env))
  end
  if okChar then
    local profCount = #char.professions.professionInfo
    ns.msg(string.format("Character: %d bag entries, %d professions, spellbook via %s (%d items).",
      #char.bags, profCount, char.spellbook.route, #char.spellbook.items))
  else
    ns.msg("Character probe failed: " .. tostring(char))
  end
  ns.msg("Probe saved. /reload or log out to write it to disk.")
end

---------------------------------------------------------------------------
-- Trainer dump (runs automatically on TRAINER_SHOW)
---------------------------------------------------------------------------

local FILTER_TYPES = { "available", "unavailable", "used" }
local dumping = false

local function dumpServices(count)
  local services = {}
  for i = 1, math.min(count, MAX_SERVICES) do
    services[i] = {
      info = ns.call("GetTrainerServiceInfo", i),
      cost = ns.call("GetTrainerServiceCost", i),
      levelReq = ns.call("GetTrainerServiceLevelReq", i),
      skillReq = ns.call("GetTrainerServiceSkillReq", i),
      skillLine = ns.call("GetTrainerServiceSkillLine", i),
      itemLink = ns.call("GetTrainerServiceItemLink", i),
      numAbilityReq = ns.call("GetTrainerServiceNumAbilityReq", i),
    }
  end
  return services
end

local function doDump()
  local d = {
    time = time(),
    char = ns.charKey(),
    level = UnitLevel("player"),
    npc = UnitName("npc"),
    isTradeskill = ns.first("IsTradeskillTrainer") and true or false,
    isTradeskillRaw = ns.call("IsTradeskillTrainer"),
    greeting = ns.call("GetTrainerGreetingText"),
  }

  -- Record current filters and the count the player currently sees
  d.filtersBefore = {}
  for _, ft in ipairs(FILTER_TYPES) do
    d.filtersBefore[ft] = ns.call("GetTrainerServiceTypeFilter", ft)
  end
  d.countVisible = tonumber(ns.first("GetNumTrainerServices")) or 0

  -- Show everything, dump, then restore
  local canSet = type(ns.resolve("SetTrainerServiceTypeFilter")) == "function"
  d.canSetFilter = canSet
  if canSet then
    for _, ft in ipairs(FILTER_TYPES) do pcall(SetTrainerServiceTypeFilter, ft, 1) end
  end
  d.countAll = tonumber(ns.first("GetNumTrainerServices")) or 0
  d.services = dumpServices(d.countAll)

  if canSet then
    for _, ft in ipairs(FILTER_TYPES) do
      local before = d.filtersBefore[ft]
      if before and not before.missing and not before.error then
        local v = before[1]
        local on = (v == true) or (type(v) == "number" and v ~= 0)
        pcall(SetTrainerServiceTypeFilter, ft, on and 1 or 0)
      end
    end
  end

  -- Replace an earlier dump of the same trainer by the same character
  local list = ns.db.probe.trainers
  for i = #list, 1, -1 do
    if list[i].npc == d.npc and list[i].char == d.char then table.remove(list, i) end
  end
  list[#list + 1] = d
  while #list > MAX_TRAINER_DUMPS do table.remove(list, 1) end

  ns.msg(string.format("Recorded trainer %s (%d services, %d visible).",
    tostring(d.npc), d.countAll, d.countVisible))
end

function ns.dumpTrainer()
  if dumping then return end
  dumping = true
  local ok, err = pcall(doDump)
  dumping = false
  if not ok then
    ns.msg("Trainer dump failed: " .. tostring(err))
    local list = ns.db.probe.trainers
    list[#list + 1] = { time = time(), char = ns.charKey(), npc = UnitName("npc"), error = tostring(err) }
  end
end
