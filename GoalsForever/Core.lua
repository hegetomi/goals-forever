-- Goals Forever: core (saved data, character snapshots, slash commands, events)
local ADDON_NAME, ns = ...

ns.VERSION = "0.0.1"
ns.SCHEMA = 1

local MAX_SESSIONS = 100
local MAX_REST_SAMPLES = 50
local MIN_OFFLINE_SECONDS = 60 -- ignore /reload "logouts"

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

function ns.msg(text)
  DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffGoals Forever:|r " .. tostring(text))
end

-- Lua 5.1 has no table.pack
function ns.pack(...)
  return { n = select("#", ...), ... }
end

-- Resolve "C_Container.GetContainerNumSlots" style paths against _G.
function ns.resolve(path)
  local obj = _G
  for part in string.gmatch(path, "[^%.]+") do
    if type(obj) ~= "table" then return nil end
    obj = obj[part]
  end
  return obj
end

-- Make a value safe to store in SavedVariables.
function ns.sanitize(v, depth)
  depth = depth or 0
  local t = type(v)
  if t == "string" or t == "number" or t == "boolean" or t == "nil" then
    return v
  end
  if t == "table" then
    if depth >= 4 then return "<table: depth limit>" end
    local out, count = {}, 0
    for k, val in pairs(v) do
      count = count + 1
      if count > 200 then
        out["<truncated>"] = true
        break
      end
      local kt = type(k)
      if kt == "string" or kt == "number" then
        out[k] = ns.sanitize(val, depth + 1)
      end
    end
    return out
  end
  return "<" .. t .. ">"
end

-- Call a function by path without ever throwing.
-- Returns { missing = true } | { error = "..." } | { n = count, [1..n] = results }
function ns.call(path, ...)
  local fn = ns.resolve(path)
  if type(fn) ~= "function" then
    return { missing = true }
  end
  local res = ns.pack(pcall(fn, ...))
  if not res[1] then
    return { error = tostring(res[2]) }
  end
  local out = { n = res.n - 1 }
  for i = 2, res.n do
    out[i - 1] = ns.sanitize(res[i])
  end
  return out
end

-- First return value of ns.call, or nil if missing/error.
function ns.first(path, ...)
  local r = ns.call(path, ...)
  if r.missing or r.error then return nil end
  return r[1]
end

function ns.charKey()
  local name = UnitName("player") or "?"
  local realm = GetRealmName() or "?"
  return name .. "-" .. realm
end

function ns.formatMoney(copper)
  copper = tonumber(copper) or 0
  local g = math.floor(copper / 10000)
  local s = math.floor((copper % 10000) / 100)
  local c = copper % 100
  return string.format("%dg %ds %dc", g, s, c)
end

local function append(list, item, cap)
  list[#list + 1] = item
  while #list > cap do table.remove(list, 1) end
end

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------

local function initDB()
  GoalsForeverDB = GoalsForeverDB or {}
  local db = GoalsForeverDB
  db.schema = db.schema or ns.SCHEMA
  db.created = db.created or time()
  db.characters = db.characters or {}
  db.probe = db.probe or {}
  db.probe.chars = db.probe.chars or {}
  db.probe.trainers = db.probe.trainers or {}
  db.probe.sessions = db.probe.sessions or {}
  db.probe.restSamples = db.probe.restSamples or {}
  ns.db = db
end

---------------------------------------------------------------------------
-- Character snapshot
---------------------------------------------------------------------------

function ns.snapshot(reason)
  local key = ns.charKey()
  local c = ns.db.characters[key] or {}
  ns.db.characters[key] = c

  local _, classFile, classID = UnitClass("player")
  local _, raceFile = UnitRace("player")
  c.name = UnitName("player")
  c.realm = GetRealmName()
  c.class, c.classID, c.race = classFile, classID, raceFile
  c.level = UnitLevel("player")
  c.xp = UnitXP("player")
  c.xpMax = UnitXPMax("player")
  c.rested = GetXPExhaustion() or 0
  c.resting = IsResting() and true or false
  c.money = GetMoney()
  c.updated = time()
  c.updatedReason = reason
  return c
end

-- Remember rested state at logout so the next login can measure offline accrual.
local function recordLogout()
  local c = ns.snapshot("logout")
  c.logout = {
    time = time(),
    rested = c.rested,
    resting = c.resting,
    level = c.level,
    xp = c.xp,
    xpMax = c.xpMax,
  }
end

local function measureOfflineRest()
  local key = ns.charKey()
  local c = ns.db.characters[key]
  if not c or not c.logout then return end
  local before = c.logout
  c.logout = nil
  local offline = time() - (before.time or time())
  if offline < MIN_OFFLINE_SECONDS then return end
  local after = GetXPExhaustion() or 0
  append(ns.db.probe.restSamples, {
    char = key,
    offlineSec = offline,
    restingAtLogout = before.resting,
    level = before.level,
    xpMax = before.xpMax,
    restedBefore = before.rested,
    restedAfter = after,
    levelNow = UnitLevel("player"),
    xpMaxNow = UnitXPMax("player"),
  }, MAX_REST_SAMPLES)
end

local function recordSession()
  local count = 0
  for _ in pairs(ns.db.characters) do count = count + 1 end
  append(ns.db.probe.sessions, {
    time = time(),
    char = ns.charKey(),
    knownChars = count,
    dbCreated = ns.db.created,
  }, MAX_SESSIONS)
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------

local function sortedKeys(t)
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  return keys
end

local function listChars()
  local keys = sortedKeys(ns.db.characters)
  ns.msg(string.format("%d known character(s):", #keys))
  local total = 0
  for _, key in ipairs(keys) do
    local c = ns.db.characters[key]
    local restPct = 0
    if (c.xpMax or 0) > 0 then restPct = (c.rested or 0) / c.xpMax * 100 end
    total = total + (c.money or 0)
    ns.msg(string.format("  %s  L%s %s  rested %.0f%%  %s",
      key, tostring(c.level), tostring(c.class), restPct, ns.formatMoney(c.money)))
  end
  ns.msg("  Total gold: " .. ns.formatMoney(total))
end

local function listTrainers()
  local list = ns.db.probe.trainers
  ns.msg(string.format("%d trainer dump(s):", #list))
  for _, d in ipairs(list) do
    ns.msg(string.format("  %s @ %s: %s services (%s)",
      tostring(d.npc), tostring(d.char), tostring(d.countAll), d.isTradeskill and "profession" or "class"))
  end
end

local function help()
  ns.msg("v" .. ns.VERSION .. " commands:")
  ns.msg("  /gf chars - list known characters")
  ns.msg("  /gf snap - save this character's state now")
  ns.msg("  /gf probe - record what the game API exposes (run on 2 characters)")
  ns.msg("  /gf trainers - list recorded trainer dumps (recorded automatically)")
  ns.msg("  /gf resetprobe - clear probe data (keeps characters)")
  ns.msg("Data is written to disk on logout or /reload.")
end

SLASH_GOALSFOREVER1 = "/gf"
SLASH_GOALSFOREVER2 = "/goalsforever"
SlashCmdList.GOALSFOREVER = function(input)
  local cmd = string.lower(strtrim(input or ""))
  if cmd == "chars" then
    ns.snapshot("command")
    listChars()
  elseif cmd == "snap" then
    ns.snapshot("command")
    ns.msg("Saved " .. ns.charKey() .. ".")
  elseif cmd == "probe" then
    ns.runProbe()
  elseif cmd == "trainers" then
    listTrainers()
  elseif cmd == "resetprobe" then
    ns.db.probe = nil
    initDB()
    ns.msg("Probe data cleared.")
  else
    help()
  end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
ns.frame = frame

local function safeRegister(event)
  local ok = pcall(frame.RegisterEvent, frame, event)
  return ok
end

frame:SetScript("OnEvent", function(_, event, ...)
  if event == "ADDON_LOADED" then
    local name = ...
    if name == ADDON_NAME then
      initDB()
      frame:UnregisterEvent("ADDON_LOADED")
    end
  elseif event == "PLAYER_ENTERING_WORLD" then
    local isInitialLogin = ...
    if isInitialLogin then
      -- Give the client a moment so XP/rest values are populated.
      C_Timer.After(2, function()
        measureOfflineRest()
        ns.snapshot("login")
        recordSession()
      end)
      ns.msg("v" .. ns.VERSION .. " loaded. Type /gf for commands.")
    end
  elseif event == "PLAYER_LOGOUT" then
    recordLogout()
  elseif event == "PLAYER_LEVEL_UP" then
    C_Timer.After(1, function() ns.snapshot("levelup") end)
  elseif event == "TRAINER_SHOW" then
    -- Small delay so the trainer list is populated.
    C_Timer.After(0.3, function() ns.dumpTrainer() end)
  end
end)

frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_LOGOUT")
safeRegister("PLAYER_LEVEL_UP")
ns.trainerEventOk = safeRegister("TRAINER_SHOW")
