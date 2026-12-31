-- TimeSink, tracking half: watches what you do and stores it.
--   * cast bars while opening, looting or using quest things (instant loots
--     have no cast bar, so they never count; neither do cancelled casts)
--   * flight paths
-- Stats.lua displays the results.

local ADDON, ns = ...
local DB_VERSION = 2
local CONFIRM_WINDOW = 2     -- seconds after a cast (or after closing its loot) in which
                             -- quest progress is credited to it
local MAX_LOOTING = 60       -- longest a loot window can keep a cast waiting for credit
local MAX_LEVEL = 60         -- stats at this level are kept apart from those while leveling
local MAX_RECENT = 30        -- casts listed by /timesink log

local db, char               -- saved data (account) and this character's slice
local active, pending        -- cast in progress; finished cast awaiting quest confirmation
local sentTarget             -- target name from the latest UNIT_SPELLCAST_SENT
local chore                  -- town window that is open, such as "Mailbox"
local loadingSince           -- when the current loading screen started
local running                -- true once the character is in the world
local tick                   -- defined with the clock below
local lastKill               -- when something was last killed by you or your group
local objectives             -- last known quest objective counts
local taxiMap                -- names and prices from the last flight map opened
local booking                -- flight just chosen on the map
local lastTick

ns.recent = {}               -- newest first: keys

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- Returns nil for "secret" values, which addons may not compare or store.
local function clean(v)
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

-- Calls an API that may be missing or restricted; returns nil on any failure.
local function try(fn, ...)
  if not fn then return nil end
  local ok, a = pcall(fn, ...)
  if ok then return clean(a) end
end

local function presence(text)
  if text and text ~= "" then return text end
end

function ns.say(msg)
  print("|cff66ccffTimeSink:|r " .. msg)
end

---------------------------------------------------------------------------
-- Storage
--
-- A "book" is four stores: leveling, max, levelingGroup and maxGroup, for what
-- happened below level 60 or at it, alone or in a group. There is one for this
-- session (ns.session) and one for all time per character (char.stores).
--
-- A store holds:
--   store.online          seconds played (AFK is left out, unless on a flight)
--   store.playBy          the same, split by level, by zone and by solo or group
--   store.doing[kind]     a tally of playtime per activity; every second is in exactly
--                         one of them. by.detail is what exactly, such as "Mounted"
--   store.kills           a tally of kills by you or your pet; only n means anything
--   store.work[kind]      a tally of Gathering, Fishing or Crafting casts, by.name
--   store.quests[title]   a tally of quests turned in: t is playtime from accepting
--                         to turning in and xp the experience they gave. timedN and
--                         timedXp leave out those picked up before tracking began.
--   store.afk             { times, ground = tally, flying = tally }: times gone AFK,
--                         and the time split by whether you were on a flight
--   store.where[kind]     a tally of playtime per kind of place, "Dungeons" and so on
--   store.dead            a tally of deaths and time dead, by.kind = body or ghost
--   store.casts[key]      a tally per thing, key = "spellID|object name"
--   store.routes[route]   a tally per flight route, "Crossroads to Orgrimmar"
-- A tally is { n, t, cost, by = { breakdown = { value = { n, t } } } }.
--
-- Whether a key is a quest thing is looked up when reading, not when saving,
-- so casts made before a key was confirmed are counted once it is.
---------------------------------------------------------------------------

function ns.newTally() return { n = 0, t = 0, cost = 0, by = {} } end
local function newAfk() return { times = 0, ground = ns.newTally(), flying = ns.newTally() } end

function ns.newStore()
  return { online = 0, playBy = { level = {}, zone = {}, group = {} }, afk = newAfk(),
    where = {}, doing = {}, work = {}, quests = {}, kills = ns.newTally(), dead = ns.newTally(), casts = {}, routes = {} }
end

function ns.newBook()
  return { leveling = ns.newStore(), max = ns.newStore(),
    levelingGroup = ns.newStore(), maxGroup = ns.newStore() }
end

ns.session = ns.newBook()

function ns.bump(tally, breakdown, value, n, t)
  local group = tally.by[breakdown]
  if not group then group = {}; tally.by[breakdown] = group end
  local e = group[value]
  if not e then e = { n = 0, t = 0 }; group[value] = e end
  e.n, e.t = e.n + n, e.t + t
end

function ns.tallyFor(collection, key)
  if not collection[key] then collection[key] = ns.newTally() end
  return collection[key]
end

local function storeName()
  return ((char.level or 0) >= MAX_LEVEL and "max" or "leveling") .. (try(IsInGroup) and "Group" or "")
end

local function currentStores()
  local name = storeName()
  return { ns.session[name], char.stores[name] }
end

local function eachStore(fn)
  for _, store in ipairs(currentStores()) do fn(store) end
end

function ns.isQuest(key)
  local rule = db.rules[key]
  if rule then return rule == "include" end
  return db.confirmed[key] == true
end

function ns.resetCharacter()
  active, pending = nil, nil
  ns.session = ns.newBook()
  char.stores = ns.newBook()
  char.accepted = nil
  char.dead = nil      -- counts as a death again if you still are
  if char.flight then ns.tallyFor(char.stores[storeName()].routes, char.flight.route).n = 1 end
  ns.forget()
  ns.changed()
end

local function currentZone()
  char.zone = presence(try(GetRealZoneText)) or char.zone   -- blank for a moment after loading
  return char.zone or "Unknown"
end

local function commitWork(c)
  local zone, level = currentZone(), char.level or 0
  local name = c.work == "Crafting" and c.spell or c.work == "Fishing" and zone or c.object or c.spell
  for _, store in ipairs(c.stores) do
    local tally = ns.tallyFor(store.work, c.work)
    tally.n, tally.t = tally.n + 1, tally.t + c.elapsed
    ns.bump(tally, "name", name, 1, c.elapsed)
    ns.bump(tally, "zone", zone, 1, c.elapsed)
  end
  ns.refresh()
end

local function commit(c)
  -- "Slay" objectives also count things you use an item on. It was the cast unless
  -- something was killed at that moment.
  if c.killCredit and not c.quest and not (lastKill and math.abs(lastKill - c.killCredit) <= 1) then
    c.quest, c.questName = true, c.killQuest
  end
  -- A spell the character already knows only counts if it opened a quest object.
  if c.known and not (c.fromObject and c.quest) then return end

  local key = c.spellID .. "|" .. (c.object or "")
  -- Herbs, ore and fish are only quest loots if a quest wanted them just now.
  if c.work and (c.work == "Crafting" or not c.quest) then return commitWork(c) end
  db.names[key] = c.object or c.spell
  if c.quest and not db.confirmed[key] then
    db.confirmed[key] = true
    ns.forget()   -- earlier casts on it count now, for every character
  end
  -- No objective moved this time (it may be full already): use the quest this
  -- object counted for before.
  if c.questName then db.questOf[key] = c.questName end
  local quest = c.questName or db.questOf[key] or "Unknown quest"

  -- Group by the cast bar's listed length, to the nearest half second.
  local length = math.max(0.5, math.floor((c.duration or c.elapsed) * 2 + 0.5) / 2)
  local zone, level = currentZone(), try(UnitLevel, "player") or 0

  for _, store in ipairs(c.stores) do
    local tally = ns.tallyFor(store.casts, key)
    tally.n, tally.t = tally.n + 1, tally.t + c.elapsed
    ns.bump(tally, "length", length, 1, c.elapsed)
    ns.bump(tally, "zone", zone, 1, c.elapsed)
    ns.bump(tally, "level", level, 1, c.elapsed)
    ns.bump(tally, "zoneLength", zone .. "|" .. length, 1, c.elapsed)
    ns.bump(tally, "levelLength", level .. "|" .. length, 1, c.elapsed)
    ns.bump(tally, "quest", quest, 1, c.elapsed)
    -- Which activity its time was put under, so that Stats.lua can show it under
    -- "Quest Looting" for as long as the cast counts as one.
    for _, spent in ipairs(c.spent) do
      ns.bump(tally, "doingZone", spent.kind .. "|" .. spent.zone, spent.n, spent.t)
      ns.bump(tally, "doingLevel", spent.kind .. "|" .. spent.level, spent.n, spent.t)
      if spent.detail then
        ns.bump(tally, "doingDetail", spent.kind .. "|" .. spent.detail, spent.nDetail, spent.t)
      end
    end
  end

  for i = #ns.recent, 1, -1 do
    if ns.recent[i] == key then table.remove(ns.recent, i) end
  end
  table.insert(ns.recent, 1, key)
  ns.recent[MAX_RECENT + 1] = nil
  ns.refresh()
end

local function flushPending()
  local c = pending
  pending = nil
  if c then commit(c) end
end

---------------------------------------------------------------------------
-- Cast tracking
---------------------------------------------------------------------------

-- Name of the world object under the cursor, if there is one.
local function objectUnderCursor()
  local data = C_TooltipInfo and try(C_TooltipInfo.GetWorldCursor)
  if type(data) ~= "table" then return nil end
  local wanted = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Object
  if not wanted or clean(data.type) ~= wanted then return nil end
  local line = data.lines and data.lines[1]
  return line and presence(clean(line.leftText))
end

-- The cast's own target, unless it is a unit (we only want object names here).
local function objectFromSent()
  local name = presence(sentTarget)
  if not name then return nil end
  for _, unit in ipairs({ "player", "target", "mouseover", "pet" }) do
    if try(UnitName, unit) == name then return nil end
  end
  return name
end

-- Any rank gives the name, which all ranks share.
local GATHERING_SPELLS, FISHING_SPELL = { 2366, 2575, 8613 }, 7620   -- herbs, mining, skinning

local function professionFor(spell, tradeskill)
  if tradeskill then return "Crafting" end
  if spell == try(C_Spell.GetSpellName, FISHING_SPELL) then return "Fishing" end
  for _, id in ipairs(GATHERING_SPELLS) do
    if spell == try(C_Spell.GetSpellName, id) then return "Gathering" end
  end
end

local function beginCast(guid, spellID, channel)
  tick()
  flushPending()
  active = nil
  guid, spellID = clean(guid), clean(spellID)
  if not spellID then return end

  local info = channel and UnitChannelInfo or UnitCastingInfo
  local ok, _, _, _, startMS, endMS, tradeskill = pcall(info, "player")
  if not ok then startMS, endMS, tradeskill = nil, nil, nil end
  startMS, endMS, tradeskill = clean(startMS), clean(endMS), clean(tradeskill)

  local spell = try(C_Spell.GetSpellName, spellID) or "Spell " .. spellID
  local work = professionFor(spell, tradeskill)
  if not work and C_MountJournal and try(C_MountJournal.GetMountFromSpell, spellID) then return end
  if not work and C_SpellBook and try(C_SpellBook.FindSpellBookSlotForSpell, spellID, false) then return end

  local known = (C_SpellBook and try(C_SpellBook.IsSpellKnown, spellID))
    or try(IsPlayerSpell, spellID) or false
  local object = objectUnderCursor() or objectFromSent()

  active = {
    guid = guid,
    spellID = spellID,
    spell = spell,
    work = work,
    object = work ~= "Crafting" and object or nil,
    known = known and not object and not work,
    spent = {},
    channel = channel,
    start = GetTime(),
    duration = (startMS and endMS) and (endMS - startMS) / 1000 or nil,
  }
end

-- Saves the finished cast once `seconds` pass without anything extending the wait.
local FOLLOWED_AFTER = 0.2   -- spells set off by the cast itself come sooner than this

local function waitForCredit(c, seconds)
  local deadline = GetTime() + seconds
  c.creditUntil = deadline
  C_Timer.After(seconds, function()
    if pending == c and c.creditUntil == deadline then flushPending() end
  end)
end

local function endCast(completed)
  if active then tick() end
  local c = active
  active = nil
  if not (c and completed) then return end
  c.elapsed = GetTime() - c.start
  c.ended = GetTime()
  c.stores = currentStores()
  pending = c
  waitForCredit(c, CONFIRM_WINDOW)
end

-- Another spell went off after the cast, such as grabbing something without a cast
-- bar: what comes next isn't the cast's, unless its loot is still open.
local function onOtherSpell()
  if pending and not pending.looting and GetTime() - pending.ended > FOLLOWED_AFTER then flushPending() end
end

-- The cast that quest progress happening right now should be credited to.
local function creditedCast()
  if pending and GetTime() <= pending.creditUntil then return pending end
  -- Progress can arrive a moment before the "cast finished" event.
  if active and active.duration and GetTime() - active.start >= active.duration - 0.4 then
    return active
  end
end

---------------------------------------------------------------------------
-- Quest detection
---------------------------------------------------------------------------

local function readObjectives()
  local now = {}
  if not (C_QuestLog and C_QuestLog.GetNumQuestLogEntries) then return now end
  for i = 1, C_QuestLog.GetNumQuestLogEntries() do
    local info = C_QuestLog.GetInfo(i)
    if info and not info.isHeader and info.questID then
      for n, o in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
        now[info.questID .. ":" .. n] = {
          count = (clean(o.numFulfilled) or 0) + (clean(o.finished) and 0.5 or 0),
          quest = clean(info.title),
          type = clean(o.type),
        }
      end
    end
  end
  return now
end

local function onQuestLogUpdate()
  local before = objectives
  objectives = readObjectives()
  if not before then return end
  local c = creditedCast()
  if not c then return end
  for id, now in pairs(objectives) do
    if before[id] and now.count > before[id].count then
      if now.type == "monster" then
        c.killCredit, c.killQuest = GetTime(), now.quest   -- decided in commit
      elseif now.type == "item" and not c.object and not c.looting and try(IsInGroup) then
        -- Most likely an item won in a group roll.
      else
        c.quest, c.questName = true, now.quest
        return
      end
    end
  end
end

local function onLoot()
  local c = creditedCast()
  if not c then return end
  local source = GetNumLootItems() > 0 and try(GetLootSourceInfo, 1) or nil
  if c.looted and (not source or source ~= c.looted) then
    flushPending()   -- a second thing being looted
    return
  end
  c.looting, c.looted = true, source or "hidden"
  for slot = 1, GetNumLootItems() do
    local guid = try(GetLootSourceInfo, slot)
    local kind = type(guid) == "string" and strsplit("-", guid) or nil
    if kind == "Creature" or kind == "Vehicle" then
      flushPending()   -- a corpse: whatever quest progress it gives isn't the cast's
      return
    end
    if kind == "GameObject" then
      c.fromObject = true
      if not c.object then
        c.object = "Object #" .. (select(6, strsplit("-", guid)) or "?")
      end
    end
    if clean((select(7, GetLootSlotInfo(slot)))) then c.quest = true end
  end
  if c == pending then waitForCredit(c, MAX_LOOTING) end
end

local function onLootClosed()
  if pending then pending.looting = false end
  if pending and pending.creditUntil - GetTime() > CONFIRM_WINDOW then
    waitForCredit(pending, CONFIRM_WINDOW)
  end
end

---------------------------------------------------------------------------
-- Flight paths. Time is added as you fly, so a /reload or logout in the air
-- loses nothing. char.flight is the flight in progress.
---------------------------------------------------------------------------

-- "Crossroads, The Barrens" -> "Crossroads"
local function shortNode(name)
  return presence(name) and (name:match("^(.-),") or name)
end

local function readTaxiMap()
  taxiMap = { names = {}, costs = {} }
  for i = 1, try(NumTaxiNodes) or 0 do
    taxiMap.names[i] = shortNode(try(TaxiNodeName, i))
    taxiMap.costs[i] = try(TaxiNodeCost, i)
    if try(TaxiNodeGetType, i) == "CURRENT" then taxiMap.from = taxiMap.names[i] end
  end
end

local function onFlightChosen(node)
  local map = taxiMap or { names = {}, costs = {} }
  booking = {
    at = GetTime(),
    to = presence(map.names[node]) or shortNode(try(TaxiNodeName, node)) or "Unknown",
    from = presence(map.from) or presence(try(GetMinimapZoneText)) or "Unknown",
    cost = map.costs[node] or try(TaxiNodeCost, node) or 0,
  }
end

local function takeOff()
  local b = booking
  booking = nil
  if not b or GetTime() - b.at > 15 then b = { to = "Unknown", from = "Unknown", cost = 0 } end
  local level, zone = try(UnitLevel, "player") or 0, currentZone()
  char.flight = { route = b.from .. " to " .. b.to, level = level, zone = zone }
  eachStore(function(store)
    local route = ns.tallyFor(store.routes, char.flight.route)
    route.n, route.cost = route.n + 1, route.cost + b.cost
    ns.bump(route, "level", level, 1, 0)
    ns.bump(route, "zone", zone, 1, 0)
  end)
end

---------------------------------------------------------------------------
-- The clock: twice a second, adds the time since the last tick to whatever
-- you are doing.
---------------------------------------------------------------------------

local INSTANCE_KINDS = {
  party = "Dungeons", raid = "Raids", pvp = "Battlegrounds and arenas", arena = "Battlegrounds and arenas",
}

local function placeKind()
  local ok, inside, kind = pcall(IsInInstance)
  if ok and clean(inside) then return INSTANCE_KINDS[clean(kind) or ""] or "Other instances" end
  return try(IsResting) and "Cities and inns" or "Out in the world"
end

-- Keeps char.dead up to date: { zone, level } of the death, while you're dead.
-- Returns 1 on the tick you died.
local function checkDeath()
  local isDead = try(UnitIsDeadOrGhost, "player") and not try(UnitIsFeignDeath, "player")
  if not isDead then
    char.dead = nil
    return 0
  end
  if char.dead then return 0 end
  char.dead = { zone = currentZone(), level = char.level or 0 }
  return 1
end

-- Time dead belongs to the place you died, not the graveyard you woke up at.
local function trackDeath(died, elapsed)
  local dead = char.dead
  local kind = try(UnitIsGhost, "player") and "ghost" or "body"
  local entered = dead.kind ~= kind and 1 or 0
  dead.kind = kind
  eachStore(function(store)
    store.dead.n, store.dead.t = store.dead.n + died, store.dead.t + elapsed
    ns.bump(store.dead, "kind", kind, entered, elapsed)
    ns.bump(store.dead, "zone", dead.zone, died, elapsed)
    ns.bump(store.dead, "level", dead.level, died, elapsed)
  end)
end

-- Counts a visit when the place changes. Dying doesn't end a visit, so running
-- back into the same dungeon isn't a new one.
local function trackPlace(flight, died, zone, level, elapsed)
  local kind, newKind, newZone
  if char.dead then
    kind, newKind, newZone = "Dead or running back", died, died
  else
    kind = flight and "On flights" or placeKind()
    newKind = char.placeKind ~= kind and 1 or 0
    newZone = (newKind == 1 or char.placeZone ~= zone) and 1 or 0
    char.placeKind, char.placeZone = kind, zone
  end
  eachStore(function(store)
    local tally = ns.tallyFor(store.where, kind)
    tally.n, tally.t = tally.n + newKind, tally.t + elapsed
    ns.bump(tally, "zone", zone, newZone, elapsed)
    ns.bump(tally, "level", level, newKind, elapsed)
  end)
end

-- Food and drink are ordinary buffs. They can't be read in combat, but you
-- can't eat then either.
local FOOD, DRINK = 433, 430

local function mealDetail()
  if not (C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName) then return nil end
  local function has(id)
    local name = try(C_Spell.GetSpellName, id)
    return name and try(C_UnitAuras.GetAuraDataBySpellName, "player", name, "HELPFUL") ~= nil
  end
  local food, drink = has(FOOD), has(DRINK)
  return food and drink and "Eating and Drinking" or food and "Eating" or drink and "Drinking" or nil
end

-- What you're doing right now, and the detail of it. The first that fits wins.
local function currentActivity(flight)
  if flight then return "Flying" end
  if char.dead then return "Dead", char.dead.kind == "ghost" and "Running Back as a Ghost" or "Waiting to Release" end
  if active and active.work then return "Professions", active.work end
  if active and not active.known then return "Other Cast Bars", active.spell end
  if try(UnitAffectingCombat, "player") then return "Fighting" end
  local meal = mealDetail()
  if meal then return "Eating and Drinking", meal end
  if chore then return "Town Chores", chore end
  if (try(GetUnitSpeed, "player") or 0) > 0 then
    return "Traveling", try(IsMounted) and "Mounted" or try(IsSwimming) and "Swimming" or "On Foot"
  end
  return "Everything Else"
end

local function addActivity(kind, detail, zone, level, elapsed)
  local started = char.doing ~= kind and 1 or 0
  local newDetail = (started == 1 or char.doingDetail ~= detail) and 1 or 0
  char.doing, char.doingDetail = kind, detail
  eachStore(function(store)
    local tally = ns.tallyFor(store.doing, kind)
    tally.n, tally.t = tally.n + started, tally.t + elapsed
    ns.bump(tally, "zone", zone, started, elapsed)
    ns.bump(tally, "level", level, started, elapsed)
    if detail then ns.bump(tally, "detail", detail, newDetail, elapsed) end
  end)
  if active then
    table.insert(active.spent, { kind = kind, detail = detail,
      zone = zone, level = level, n = started, nDetail = newDetail, t = elapsed })
  end
end

-- The game hides the AFK flag in dungeons, raids and PvP. There, assume it hasn't
-- changed until you do something.
local function isAFK()
  local ok, afk = pcall(UnitIsAFK, "player")
  if ok and issecretvalue and issecretvalue(afk) then
    return char.afk ~= nil and not active and not try(UnitAffectingCombat, "player")
      and (try(GetUnitSpeed, "player") or 0) == 0
  end
  return ok and afk or false
end

local loaded = 0   -- seconds of loading screen not yet added to "Loading Screens"

local function onLoadingStart()
  tick()
  loadingSince = GetTime()
end

local function onLoadingEnd()
  chore = nil
  if loadingSince then loaded = loaded + GetTime() - loadingSince end
  loadingSince = nil
  tick()
end

function tick()
  if not running then return end
  if loadingSince then
    if GetTime() - loadingSince < 300 then return end
    loadingSince = nil   -- its end was never reported
  end
  local now = GetTime()
  local elapsed = lastTick and now - lastTick or 0
  lastTick = now

  char.level = try(UnitLevel, "player") or char.level
  local onTaxi = try(UnitOnTaxi, "player")
  if not onTaxi then char.flight = nil end
  if onTaxi and not char.flight then takeOff() end

  -- A flight belongs to the level and zone it started in, and so does its playtime.
  local flight = char.flight
  local died = checkDeath()
  local afk = isAFK()
  if afk then
    -- char.afk is saved, so a /reload while AFK isn't counted as going AFK again.
    -- Landing while AFK starts a "ground" stretch, but is still the same time AFK.
    local kind = flight and "flying" or "ground"
    local isNew, newStretch = not char.afk and 1 or 0, char.afk ~= kind and 1 or 0
    local zone = flight and flight.zone or currentZone()
    local level = flight and flight.level or char.level or 0
    eachStore(function(store)
      local tally = store.afk[kind]
      store.afk.times = store.afk.times + isNew
      tally.n, tally.t = tally.n + newStretch, tally.t + elapsed
      ns.bump(tally, "zone", zone, newStretch, elapsed)
      ns.bump(tally, "level", level, newStretch, elapsed)
      if flight then ns.bump(tally, "route", flight.route, newStretch, elapsed) end
    end)
    char.afk = kind
  else
    char.afk = nil
  end
  -- Dead and AFK at once counts as AFK, but the death itself still counts.
  if char.dead and (died == 1 or not afk) then trackDeath(died, afk and 0 or elapsed) end
  if flight or not afk then
    local from = flight or char.dead
    local level = from and from.level or char.level or 0
    local zone = from and from.zone or currentZone()
    trackPlace(flight, died, zone, level, elapsed)
    local loading = math.min(loaded, elapsed)
    if loaded > 0 then
      local before, beforeDetail = char.doing, char.doingDetail
      char.doing = nil
      addActivity("Loading Screens", nil, zone, level, loading)
      char.doing, char.doingDetail = before, beforeDetail
    end
    local kind, detail = currentActivity(flight)
    addActivity(kind, detail, zone, level, elapsed - loading)
    char.clock = (char.clock or 0) + elapsed
    local company = try(IsInGroup) and "In a Group" or "Solo"
    eachStore(function(store)
      local play = store.playBy
      store.online = store.online + elapsed
      play.level[level] = (play.level[level] or 0) + elapsed
      play.zone[zone] = (play.zone[zone] or 0) + elapsed
      play.group[company] = (play.group[company] or 0) + elapsed
    end)
  end
  loaded = 0
  if flight then
    eachStore(function(store)
      local route = ns.tallyFor(store.routes, flight.route)
      route.t = route.t + elapsed
      ns.bump(route, "level", flight.level, 0, elapsed)
      ns.bump(route, "zone", flight.zone, 0, elapsed)
    end)
  end
  ns.refresh()
end

---------------------------------------------------------------------------
-- Kills. In a group the event also covers other members, so check whose it was.
-- The game can hide who that was: alone, it can only have been you or your pet, and
-- in a group it is kept as `hidden`.
---------------------------------------------------------------------------

local function onKill(attacker)
  lastKill = GetTime()
  attacker = clean(attacker)
  local mine
  if attacker then
    mine = attacker == try(UnitGUID, "player") or attacker == try(UnitGUID, "pet") or not try(IsInGroup)
  else
    mine = not try(IsInGroup)
  end
  if not mine then
    if not attacker then
      eachStore(function(store)
        store.kills.hidden = (store.kills.hidden or 0) + 1
        ns.bump(store.kills, "hiddenLevel", char.level or 0, 1, 0)
      end)
    end
    return
  end
  local zone, level = currentZone(), char.level or 0
  eachStore(function(store)
    store.kills.n = store.kills.n + 1
    ns.bump(store.kills, "zone", zone, 1, 0)
    ns.bump(store.kills, "level", level, 1, 0)
  end)
  ns.refresh()
end

---------------------------------------------------------------------------
-- Time per quest, measured in playtime (char.clock) so logging out or going AFK
-- doesn't count.
---------------------------------------------------------------------------

local function onQuestAccepted(questID)
  char.accepted = char.accepted or {}
  char.accepted[questID] = char.clock or 0
end

local function onQuestTurnedIn(questID, xp)
  local since = char.accepted and char.accepted[questID]
  if since then char.accepted[questID] = nil end
  local title = presence(try(C_QuestLog.GetTitleForQuestID, questID)) or "Quest #" .. questID
  local seconds = since and math.max((char.clock or 0) - since, 0) or 0
  eachStore(function(store)
    local tally = ns.tallyFor(store.quests, title)
    tally.n, tally.t = tally.n + 1, tally.t + seconds
    tally.xp = (tally.xp or 0) + (clean(xp) or 0)
    tally.timedN = (tally.timedN or 0) + (since and 1 or 0)
    tally.timedXp = (tally.timedXp or 0) + (since and clean(xp) or 0)
    ns.bump(tally, "level", char.level or 0, 1, seconds)
  end)
  ns.refresh()
end

-- Turning a quest in also removes it, possibly first, so wait before forgetting it.
local function onQuestRemoved(questID)
  local since = char.accepted and char.accepted[questID]
  C_Timer.After(3, function()
    -- Unless it was picked up again meanwhile.
    if char.accepted and char.accepted[questID] == since then char.accepted[questID] = nil end
  end)
end

---------------------------------------------------------------------------
-- Town windows
---------------------------------------------------------------------------

local CHORES = {
  Auctioneer = "Auction House", Banker = "Bank", CharacterBanker = "Bank", AccountBanker = "Bank", GuildBanker = "Bank", MailInfo = "Mailbox",
  Merchant = "Vendor", Trainer = "Trainer",
}

local function choreFor(interaction)
  for name, label in pairs(CHORES) do
    local types = Enum and Enum.PlayerInteractionType
    if types and types[name] and types[name] == clean(interaction) then return label end
  end
end

local function onTownWindow(interaction, open)
  local which = choreFor(interaction)
  if not which then return end
  tick()
  if open then chore = which elseif chore == which then chore = nil end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local function load()
  if type(TimeSinkDB) ~= "table" or TimeSinkDB.version ~= DB_VERSION then
    TimeSinkDB = { version = DB_VERSION }
  end
  db = TimeSinkDB
  for _, field in ipairs({ "chars", "rules", "confirmed", "names", "questOf", "open" }) do
    db[field] = db[field] or {}
  end
  ns.db = db
end

-- Adds what newer versions store to a character saved by an older one.
local function fillStores(c)
  c.stores = c.stores or {}
  for name, empty in pairs(ns.newBook()) do
    local store = c.stores[name]
    if not store then
      c.stores[name] = empty
    else
      for field, value in pairs(empty) do
        if store[field] == nil then store[field] = value end
      end
      store.playBy.group = store.playBy.group or {}
      for _, tally in pairs(store.quests) do
        if not tally.timedN then
          tally.timedN = tally.t > 0 and tally.n or 0
          tally.timedXp = tally.t > 0 and tally.xp or 0
        end
      end
    end
  end
end

-- Who this character is, so it can be listed while you play another one. Names in
-- Forever are a first name and a surname; only the two together are unique.
local function saveIdentity()
  local class, classFile = UnitClass("player")
  local name, surname = UnitName("player")
  char.name, char.surname = clean(name), presence(clean(surname))
  char.class, char.classFile = clean(class), clean(classFile)
  char.race = try(UnitRace, "player")
  char.level = try(UnitLevel, "player")
end

local function hasTime(store) return store ~= nil and store.online > 0 end

-- Version 1.0.0 told characters apart by first name only, so two with the same one
-- shared an entry. Takes what can be this character's out of it. Nobody goes from,
-- say, level 19 straight to 60, so a gap like that means there were two characters.
local function claimSharedEntry(oldId, level)
  local old = db.chars[oldId]
  if not old then return end
  local highest = 0
  for _, name in ipairs({ "leveling", "levelingGroup" }) do
    for reached, seconds in pairs(old.stores[name].playBy.level) do
      if seconds > 0 then highest = math.max(highest, reached) end
    end
  end
  local atMax = hasTime(old.stores.max) or hasTime(old.stores.maxGroup)
  local shared = atMax and highest > 0 and highest < MAX_LEVEL - 1

  local mine
  if shared then
    mine = level >= MAX_LEVEL and { "max", "maxGroup" }
      or level >= highest and { "leveling", "levelingGroup" } or {}
  else
    local _, classFile = UnitClass("player")
    local fits = level >= (atMax and MAX_LEVEL or highest) and (not old.classFile or old.classFile == clean(classFile))
    mine = fits and { "max", "maxGroup", "leveling", "levelingGroup" } or {}
  end
  if #mine == 0 then return end

  local empty, left = ns.newBook(), false
  for _, name in ipairs(mine) do
    char.stores[name], old.stores[name] = old.stores[name], empty[name]
  end
  char.clock, char.accepted = old.clock, {}
  for questID, since in pairs(old.accepted or {}) do char.accepted[questID] = since end

  for _, store in pairs(old.stores) do left = left or hasTime(store) end
  if left then
    -- Until its owner logs in. Its class and race may have been this character's.
    old.class, old.classFile, old.race, old.level = nil, nil, nil, nil
  else
    db.chars[oldId] = nil
  end
end

local function login()
  local name = UnitName("player")
  local oldId = name .. "-" .. (GetRealmName() or "")
  local id = try(UnitGUID, "player") or oldId
  for _, c in pairs(db.chars) do
    fillStores(c)
  end
  local isNew = not db.chars[id]
  if isNew then db.chars[id] = { stores = ns.newBook() } end
  char = db.chars[id]
  ns.char, ns.charId = char, id
  if isNew and id ~= oldId then claimSharedEntry(oldId, try(UnitLevel, "player") or 0) end
  saveIdentity()
  if TakeTaxiNode then hooksecurefunc("TakeTaxiNode", onFlightChosen) end
end

-- Not at login: zone, flight and ghost state may not be known yet.
local function onEnteringWorld()
  if running then return end
  running = true
  tick()
  C_Timer.NewTicker(0.5, tick)
end

local function sameCast(guid)
  guid = clean(guid)
  return active and not active.channel and guid and guid == active.guid
end

local frame = CreateFrame("Frame")
local handlers = {
  ADDON_LOADED = function(name)
    if name == ADDON then load() end
  end,
  PLAYER_LOGIN = login,
  PLAYER_ENTERING_WORLD = onEnteringWorld,
  PLAYER_LOGOUT = flushPending,
  QUEST_LOG_UPDATE = onQuestLogUpdate,
  LOOT_READY = onLoot,
  LOOT_OPENED = onLoot,
  LOOT_CLOSED = onLootClosed,
  TAXIMAP_OPENED = readTaxiMap,
  LOADING_SCREEN_ENABLED = onLoadingStart,
  LOADING_SCREEN_DISABLED = onLoadingEnd,
  PARTY_KILL = onKill,
  QUEST_ACCEPTED = onQuestAccepted,
  QUEST_TURNED_IN = onQuestTurnedIn,
  QUEST_REMOVED = onQuestRemoved,
  PLAYER_INTERACTION_MANAGER_FRAME_SHOW = function(which) onTownWindow(which, true) end,
  PLAYER_INTERACTION_MANAGER_FRAME_HIDE = function(which) onTownWindow(which, false) end,
  UNIT_SPELLCAST_SENT = function(_, target) sentTarget = clean(target) end,
  UNIT_SPELLCAST_START = function(_, guid, spellID) beginCast(guid, spellID, false) end,
  UNIT_SPELLCAST_CHANNEL_START = function(_, guid, spellID) beginCast(guid, spellID, true) end,
  UNIT_SPELLCAST_SUCCEEDED = function(_, guid)
    if sameCast(guid) then endCast(true) else onOtherSpell() end
  end,
  UNIT_SPELLCAST_FAILED = function(_, guid) if sameCast(guid) then endCast(false) end end,
  UNIT_SPELLCAST_INTERRUPTED = function(_, guid) if sameCast(guid) then endCast(false) end end,
  -- SUCCEEDED comes before STOP, so a cast still active here did not finish.
  UNIT_SPELLCAST_STOP = function(_, guid) if sameCast(guid) then endCast(false) end end,
  UNIT_SPELLCAST_CHANNEL_STOP = function()
    if active and active.channel then
      -- Fishing always "ends early" when something bites.
      endCast(active.work == "Fishing" or not active.duration or GetTime() - active.start >= active.duration - 0.3)
    end
  end,
}

for event in pairs(handlers) do
  if event:find("^UNIT_") then
    frame:RegisterUnitEvent(event, "player")
  else
    pcall(frame.RegisterEvent, frame, event)   -- errors if this client lacks the event
  end
end
frame:SetScript("OnEvent", function(_, event, ...)
  if not char and event ~= "ADDON_LOADED" and event ~= "PLAYER_LOGIN" then return end
  handlers[event](...)
end)
