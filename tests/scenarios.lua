-- Plays through situations in the stand-in client (client.lua) and checks what
-- TimeSink made of them. Runs top to bottom; an assert that fails stops it.
TimeSinkDB = { chars = { old = 1 } }
loadAll()
function near(a, b, e)
  assert(math.abs(a - b) < (e or 0.01), a .. " vs " .. b)
end
function E(k)
  return C.stores.leveling.casts[k]
end
-- cancelled crate, then success by quest loot
obj = "Crate"
start(3365, 5)
adv(2)
ev("UNIT_SPELLCAST_INTERRUPTED", "player", g, 3365)
ev("UNIT_SPELLCAST_STOP", "player", g, 3365)
start(3365, 5)
adv(1)
ev("UNIT_SPELLCAST_FAILED", "player", 999, 1)
adv(4)
fin(3365)
loot = { { "GameObject-0-1-1-1-555-AA", true } }
ev("LOOT_READY")
ev("LOOT_CLOSED")
adv(3)
near(E("3365|Crate").t, 5)
assert(E("3365|Crate").n == 1)
assert(TimeSinkDB.confirmed["3365|Crate"])
-- plain chest not quest
obj = "Chest"
start(3365, 5)
adv(5)
fin(3365)
loot = { { "GameObject-0-1-1-1-556-AA", false } }
ev("LOOT_READY")
ev("LOOT_CLOSED")
adv(3)
assert(not TimeSinkDB.confirmed["3365|Chest"])
-- quest item, objective progress
obj = nil
start(9000, 3)
adv(3)
fin(9000)
n = n + 1
ev("QUEST_LOG_UPDATE")
adv(3)
assert(TimeSinkDB.confirmed["9000|"])
-- channel
start(9001, 4, true)
ev("UNIT_SPELLCAST_SUCCEEDED", "player", g, 9001)
adv(4)
ev("UNIT_SPELLCAST_CHANNEL_STOP", "player", g, 9001)
n = n + 1
ev("QUEST_LOG_UPDATE")
adv(3)
near(E("9001|").t, 4)
assert(E("9001|").n == 1)
start(9002, 4, true)
adv(1)
ev("UNIT_SPELLCAST_CHANNEL_STOP", "player", g, 9002)
adv(3)
assert(not E("9002|"))
-- known spells that kill quest mobs never count
for _, id in ipairs({ 133, 205 }) do
  start(id, 2)
  adv(2)
  fin(id)
  n = n + 1
  ev("QUEST_LOG_UPDATE")
  adv(3)
  assert(not E(id .. "|"))
end
-- instant: no START
ev("UNIT_SPELLCAST_SUCCEEDED", "player", 77, 3365)
loot = { { "GameObject-0-1-1-1-555-AA", true } }
ev("LOOT_READY")
ev("LOOT_CLOSED")
adv(3)
-- unrelated corpse just after a hearth-like cast
start(8690, 10)
adv(10)
fin(8690)
loot = { { "Creature-0-1-1-1-3-A", true } }
ev("LOOT_READY")
ev("LOOT_CLOSED")
adv(3)
assert(not TimeSinkDB.confirmed["8690|"])
-- secret values
issecretvalue = function(v)
  return v == 31337
end
start(31337, 2)
adv(2)
fin(31337)
adv(3)
issecretvalue = nil

-- 2.5s and unnamed object
start(3365, 2.5)
adv(2.5)
fin(3365)
loot = { { "GameObject-0-1-1-1-777-AA", true } }
ev("LOOT_READY")
ev("LOOT_CLOSED")
adv(3)
assert(E("3365|Object #777").by.length[2.5].n == 1)
ev("TAXIMAP_OPENED")
TakeTaxiNode(3)
taxi = true
adv(60)
timers = {}
loadAll()
adv(65)
taxi = false
adv(2)
TakeTaxiNode(2)
taxi = true
adv(30)
taxi = false
adv(2)
R = C.stores.leveling.routes["Crossroads to Orgrimmar"]
assert(R.n == 1 and R.cost == 330)
near(R.t, 125, 1.1)
near(R.by.zone.Barrens.t, R.t)
assert(C.stores.leveling.routes["Mini to Ratchet"].n == 1)
obj = "Crate"
start(3365, 5)
adv(5)
fin(3365)
n = n + 1
ev("QUEST_LOG_UPDATE")
adv(3)
SlashCmdList.TIMESINK("")
-- Builds the whole window's contents, so anything that breaks in there shows up.
function dump()
  for _, row in ipairs(ns.visibleRows()) do
    ns.cellsFor(row.node)
  end
end
near(C.stores.leveling.playBy.level[14], C.stores.leveling.online)
-- slow manual looting: objective moves 8s after the cast, loot window still open
obj = "Barrel"
start(3365, 5)
adv(5)
fin(3365)
loot = { { "GameObject-0-1-1-1-9-AA", true } }
ev("LOOT_READY")
adv(8)
n = n + 1
ev("QUEST_LOG_UPDATE")
ev("LOOT_CLOSED")
adv(1)
assert(not E("3365|Barrel"))
adv(2)
assert(E("3365|Barrel").by.quest["Crates!"].n == 1)
-- objective already full: remembered quest
start(3365, 5)
adv(5)
fin(3365)
adv(3)
assert(E("3365|Barrel").by.quest["Crates!"].n == 2)
-- AFK
afk = true
local o = C.stores.leveling.online
adv(100)
near(C.stores.leveling.online, o)
assert(C.stores.leveling.afk.times == 1)
near(C.stores.leveling.afk.ground.t, 100, 1)
timers = {}
loadAll()
adv(50)
assert(C.stores.leveling.afk.times == 1)
afk = false
adv(5)
TakeTaxiNode(2)
taxi = true
adv(10)
afk = true
adv(20)
taxi = false
adv(30)
afk = false
adv(1)
assert(
  C.stores.leveling.afk.times == 2
    and C.stores.leveling.afk.flying.n == 1
    and C.stores.leveling.afk.ground.n == 2
)
near(C.stores.leveling.afk.flying.t, 20, 1)
near(C.stores.leveling.afk.ground.t, 180, 1)
adv(200)
zone = "Durotar"
obj = "Barrel"
start(3365, 5)
adv(5)
fin(3365)
adv(3)
-- dungeon: enter, die, release outside, run back; one visit, death credited to the dungeon
local z0 = zone
zone = "Wailing Caverns"
inst = "party"
adv(60)
dead = true
adv(10)
timers = {}
loadAll()
dead = false
ghost = true
inst = nil
zone = "Barrens"
adv(40)
ghost = false
inst = "party"
zone = "Wailing Caverns"
adv(30)
feign = true
adv(5)
feign = false
inst = nil
zone = z0
rest = true
adv(20)
rest = false
adv(1)
local D, W = C.stores.leveling.dead, C.stores.leveling.where
assert(D.n == 1)
near(D.t, 50, 1)
assert(D.by.zone["Wailing Caverns"].n == 1 and D.by.kind.ghost.n == 1 and D.by.kind.body.n == 1)
near(D.by.kind.ghost.t, 40, 1)
assert(W.Dungeons.n == 1)
near(W.Dungeons.t, 95, 1.1)
near(W["Cities and inns"].t, 20, 1)
do
  local w = 0
  for _, x in pairs(W) do
    w = w + x.t
  end
  near(w, C.stores.leveling.online, 0.01)
end
-- die while AFK
afk = true
dead = true
adv(10)
assert(D.n == 2)
near(D.t, 50, 1)
afk = false
dead = false
adv(1)
dump("DEFAULT")
for _, p in ipairs({
  "loot/length/5",
  "loot/quest",
  "loot/quest/Crates!",
  "loot/object",
  "loot/object/Barrel",
  "fly/route",
  "fly/route/Mini to Ratchet",
  "zone",
  "zone/Barrens",
  "zone/Barrens/loot",
  "zone/Barrens/loot/object",
  "zone/Barrens/fly",
  "dead/zone",
  "dead/level",
  "where/kind/Dungeons",
  "where/zone/Barrens",
  "where/zone/Wailing Caverns",
  "where/level",
  "level",
  "all/fly",
  "all/afk",
  "afk/flying",
  "afk/zone/Barrens",
  "afk/level/14",
  "afk/zone",
  "afk/level",
}) do
  ns.db.open[p] = true
end
dump("OPENED")
SHOT = ns.visibleRows()
TimeSinkWindow.rows[4].OnClick(TimeSinkWindow.rows[4])
assert(ns.db.open.overview == false)
k = ns.recent[1]
SlashCmdList.TIMESINK("log")
SlashCmdList.TIMESINK("ignore 1")
assert(not ns.isQuest(k))
for _, c in ipairs({ "help", "reset", "reset", "", "" }) do
  SlashCmdList.TIMESINK(c)
end
assert(not next(C.stores.leveling.routes))
dump("EMPTY")
do
  local st = ns.newStore()
  st.online = 500
  st.playBy.level[14] = 500
  st.playBy.zone.Barrens = 500
  st.group = nil
  local x = ns.tallyFor(st.casts, "1|Crate")
  x.n = 1
  x.t = 5
  for _, b in ipairs({
    { "quest", "Unknown quest" },
    { "zone", "Barrens" },
    { "level", 14 },
    { "length", 5 },
    { "zoneLength", "Barrens|5" },
    { "levelLength", "14|5" },
  }) do
    ns.bump(x, b[1], b[2], 1, 5)
  end
  local f = ns.tallyFor(st.routes, "A to C")
  f.n = 1
  f.t = 60
  f.cost = 5
  ns.bump(f, "level", 14, 1, 60)
  ns.bump(f, "zone", "Barrens", 1, 60)
  st.quests.Old = { n = 2, t = 100, cost = 0, xp = 50, by = {} }
  st.kills = nil
  st.doing = nil
  TimeSinkDB = {
    version = 2,
    chars = { ["Me-R"] = { stores = { leveling = st } } },
    rules = {},
    names = { ["1|Crate"] = "Crate" },
    confirmed = { ["1|Crate"] = true },
  }
end
timers = {}
loadAll()
adv(5)
SlashCmdList.TIMESINK("")
dump("UPGRADED")
assert(
  C.stores.max
    and C.stores.leveling.quests.Old.timedN == 2
    and C.stores.leveling.kills
    and C.stores.leveling.playBy.level[14] > 500
)
-- an alt, plus an old-build character that has not logged in since
TimeSinkDB.chars["Oldie-R"] = { stores = ns.newBook() }
TimeSinkDB.chars["Oldie-R"].stores.leveling.online = 100
me = "Alt"
cls = "Warrior"
cf = "WARRIOR"
race = "Orc"
timers = {}
loadAll()
adv(5)
obj = "Sack"
start(3365, 3)
adv(3)
fin(3365)
n = n + 1
ev("QUEST_LOG_UPDATE")
adv(3)
SlashCmdList.TIMESINK("")
print(TimeSinkWindow.who.text)
dump("ALT")
for i = 2, 6 do
  local r = TimeSinkWindow.rows[i]
  if r.node.id == "characters/Me-R" then
    r.OnClick(r)
    break
  end
end
print(TimeSinkWindow.who.text)
dump("VIEWING ME")
for i = 2, 6 do
  local r = TimeSinkWindow.rows[i]
  if r.node.id == "characters/Oldie-R" then
    r.OnClick(r)
    break
  end
end
print(TimeSinkWindow.who.text)
dump("VIEWING OLDIE")
for i = 2, 6 do
  local r = TimeSinkWindow.rows[i]
  if r.node.id == "characters/all characters" then
    r.OnClick(r)
    break
  end
end
print(TimeSinkWindow.who.text)
dump("VIEWING ALL")
assert(SLASH_TIMESINK2 == "/ts")
-- ding 60 on the alt, then play
local lev = C.stores.leveling.online
lvl = 60
adv(1)
obj = "Relic"
start(3365, 5)
adv(5)
fin(3365)
n = n + 1
ev("QUEST_LOG_UPDATE")
adv(3)
dead = true
adv(20)
dead = false
adv(1)
near(C.stores.leveling.online, lev, 0.6)
near(C.stores.max.online, 30, 1)
assert(
  C.stores.max.casts["3365|Relic"].n == 1
    and not C.stores.leveling.casts["3365|Relic"]
    and C.stores.max.dead.n == 1
)
function pick(id)
  for i = 1, 14 do
    local r = TimeSinkWindow.rows[i]
    if r.node.id == id then
      r.OnClick(r)
      return
    end
  end
  error(id)
end
pick("characters/Alt-R")
dump("ALT BOTH")
local ck = TimeSinkWindow.checks.hideMaxLevel
ck.checked = true
ck.OnClick(ck)
dump("ALT FILTERED")
pick("characters/all characters")
dump("ALL FILTERED")
ck.checked = false
ck.OnClick(ck)
dump("ALL UNFILTERED")
-- an existing level 60 saved by the previous build
timers = {}
loadAll()
adv(1)
assert(C.stores.max.casts["3365|Relic"].n == 1)
near(TimeSinkDB.chars["Me-R"].stores.leveling.online, 505)

-- fresh character: every new activity
TimeSinkDB = nil
lvl = 20
me = "New"
timers = {}
zone = "Ashenvale"
loadAll()
function P()
  return C.stores.leveling
end
function X(k)
  return P().doing[k]
end
ev("QUEST_ACCEPTED", 7)
ev("QUEST_ACCEPTED", 8)
combat = true
adv(20)
ev("PARTY_KILL", UnitGUID("player"), "Creature-1")
ev("PARTY_KILL", "Pet-1", "Creature-2")
combat = false
adv(1)
issecretvalue = function(v)
  return v == "hidden"
end
ev("PARTY_KILL", "hidden", "x")
grp = true
ev("PARTY_KILL", "hidden", "x")
ev("PARTY_KILL", "Player-2", "x")
ev("PARTY_KILL", UnitGUID("player"), "x")
grp = false
issecretvalue = nil
assert(P().kills.n == 3 and C.stores.levelingGroup.kills.n == 1)
combat = true
adv(10)
combat = false
meals = { Food = true, Drink = true }
adv(18)
meals = { Drink = true }
adv(6)
meals = {}
speed = 7
adv(30)
mount = true
adv(60)
mount = false
swim = true
adv(10)
swim = false
speed = 0
ev("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 21)
adv(40)
ev("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 21)
ev("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 99)
ev("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", 17)
adv(15.25)
ev("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", 17)
-- quest loot, chest, hearth, herb, quest herb, craft, fish
obj = "Crate"
start(3365, 5)
adv(5)
fin(3365)
n = n + 1
ev("QUEST_LOG_UPDATE")
adv(3)
obj = nil
start(8690, 10)
adv(10)
fin(8690)
adv(3)
obj = "Peacebloom"
start(2366, 5)
adv(5)
fin(2366)
loot = { { "GameObject-0-1-1-1-5-AA", false } }
ev("LOOT_READY")
ev("LOOT_CLOSED")
adv(3)
start(2366, 5)
adv(5)
fin(2366)
n = n + 1
ev("QUEST_LOG_UPDATE")
adv(3)
start(2366, 5)
adv(5)
fin(2366)
adv(3)
obj = nil
trade = true
start(2018, 3)
adv(3)
fin(2018)
n = n + 1
ev("QUEST_LOG_UPDATE")
adv(3)
trade = nil
start(7620, 30, true)
adv(12)
ev("UNIT_SPELLCAST_CHANNEL_STOP", "player", g, 7620)
adv(3)
start(3365, 5)
adv(2)
ev("UNIT_SPELLCAST_INTERRUPTED", "player", g, 3365)
-- loading screen of 9.3 s
ev("LOADING_SCREEN_ENABLED")
adv(9.3)
ev("LOADING_SCREEN_DISABLED")
zone = "Felwood"
adv(5)
near(X("Fighting").t, 30, 0.6)
assert(X("Fighting").n == 2)
near(X("Eating and Drinking").t, 24, 0.6)
near(X("Traveling").t, 100, 0.6)
near(X("Town Chores").by.detail.Mailbox.t, 15.25)
near(X("Town Chores").t, 55.25, 0.6)
function A(k)
  for _, r in ipairs(ns.visibleRows()) do
    if r.node.id == "doing/" .. k then
      return r.node
    end
  end
  return { t = 0, n = 0 }
end
near(A("Quest Looting").t, 10)
near(A("Other Cast Bars").t, 12)
near(A("Professions").t, 25)
near(X("Loading Screens").t, 9.3)
assert(X("Loading Screens").n == 1)
near(X("Professions").t, 5 + 5 + 5 + 3 + 12)
assert(
  P().work.Gathering.n == 2
    and P().work.Crafting.n == 1
    and P().work.Fishing.n == 1
    and P().casts["2366|Peacebloom"].n == 1
)
function total()
  local w = 0
  for _, b in pairs(C.stores) do
    for _, x in pairs(b.doing) do
      w = w + x.t
    end
  end
  return w
end
near(total(), P().online, 0.01)
-- group play is separate; turning in
grp = true
combat = true
adv(100)
combat = false
grp = false
near(C.stores.levelingGroup.online, 100, 0.6)
adv(1)
ev("QUEST_REMOVED", 7)
ev("QUEST_TURNED_IN", 7, 1250, 0)
ev("QUEST_REMOVED", 8)
adv(5)
assert(P().quests["Crates!"].xp == 1250 and not next(C.accepted))
near(P().quests["Crates!"].t, C.clock - 5, 1)
near(C.clock, C.stores.leveling.online + C.stores.levelingGroup.online)

-- review fixes ---------------------------------------------------------
slain, gathered = 0, 0
ev("QUEST_LOG_UPDATE")
-- bandage finishing as a mob dies is not a quest loot, whichever event is first
start(7777, 3, true)
adv(3)
ev("UNIT_SPELLCAST_CHANNEL_STOP", "player", g, 7777)
ev("PARTY_KILL", UnitGUID("player"), "x")
slain = slain + 1
ev("QUEST_LOG_UPDATE")
adv(3)
assert(not TimeSinkDB.confirmed["7777|"])
start(7777, 3, true)
adv(3)
ev("UNIT_SPELLCAST_CHANNEL_STOP", "player", g, 7777)
slain = slain + 1
ev("QUEST_LOG_UPDATE")
adv(0.3)
ev("PARTY_KILL", UnitGUID("player"), "x")
adv(3)
assert(not TimeSinkDB.confirmed["7777|"])
-- quest item used on a creature still is
start(7778, 3)
adv(3)
fin(7778)
slain = slain + 1
ev("QUEST_LOG_UPDATE")
adv(3)
assert(TimeSinkDB.confirmed["7778|"])
-- corpse looted right after a chest
obj = "Old Chest"
start(3365, 5)
adv(5)
fin(3365)
adv(0.5)
loot = { { "Creature-0-1-1-1-3-A", true } }
ev("LOOT_READY")
gathered = gathered + 1
ev("QUEST_LOG_UPDATE")
adv(3)
obj = nil
assert(not TimeSinkDB.confirmed["3365|Old Chest"])
-- abandon and pick up again within three seconds; quest accepted before tracking
ev("QUEST_ACCEPTED", 50)
adv(10)
ev("QUEST_REMOVED", 50)
adv(1)
ev("QUEST_ACCEPTED", 50)
adv(5)
assert(C.accepted[50])
ev("QUEST_TURNED_IN", 51, 500, 0)
assert(P().quests["Wolves"].n == 1 and P().quests["Wolves"].t == 0)
-- AFK flag hidden mid-AFK keeps its state and count
do
  local o, t0 = UnitIsAFK, C.stores.leveling.afk.times
  afk = true
  adv(5)
  issecretvalue = function(v)
    return v == "hid"
  end
  UnitIsAFK = function()
    return "hid"
  end
  adv(5)
  UnitIsAFK = o
  issecretvalue = nil
  adv(5)
  afk = false
  adv(1)
  assert(C.stores.leveling.afk.times == t0 + 1)
end
-- a loading screen that never ends must not stop tracking
do
  local o = P().online
  ev("LOADING_SCREEN_ENABLED")
  adv(400)
  assert(P().online - o > 300)
end
near(total(), P().online + C.stores.levelingGroup.online, 0.01)

-- independent review ----------------------------------------------------
local confirmed = TimeSinkDB.confirmed
function instantQuest(id)
  g = g + 1
  ev("UNIT_SPELLCAST_SUCCEEDED", "player", g, 3365)
  loot = { { "GameObject-0-1-1-1-" .. id .. "-AA", true } }
  ev("LOOT_READY")
  gathered = gathered + 1
  ev("QUEST_LOG_UPDATE")
  ev("LOOT_CLOSED")
end
start(7779, 8, true)
adv(8)
ev("UNIT_SPELLCAST_CHANNEL_STOP", "player", g, 7779)
adv(1.2)
instantQuest(600)
adv(3)
assert(not confirmed["7779|"] and not confirmed["7779|Object #600"])
obj = "Plain Chest"
start(3365, 5)
adv(5)
fin(3365)
loot = { { "GameObject-0-1-1-1-601-AB", false } }
ev("LOOT_READY")
ev("LOOT_CLOSED")
adv(0.5)
instantQuest(602)
adv(3)
obj = nil
assert(not confirmed["3365|Plain Chest"])
do
  local n0 = P().work.Gathering.n
  obj = "Silverleaf"
  start(2366, 5)
  adv(5)
  fin(2366)
  adv(0.2)
  loot = { { "GameObject-0-1-1-1-603-AB", false } }
  ev("LOOT_READY")
  ev("LOOT_CLOSED")
  adv(1)
  instantQuest(604)
  adv(3)
  obj = nil
  assert(not confirmed["2366|Silverleaf"] and P().work.Gathering.n == n0 + 1)
end
-- a spell set off by the cast itself doesn't end its credit
start(7780, 3)
adv(3)
fin(7780)
ev("UNIT_SPELLCAST_SUCCEEDED", "player", 9999, 1)
adv(0.1)
n = n + 1
ev("QUEST_LOG_UPDATE")
adv(3)
assert(confirmed["7780|"])
-- group roll after a bandage
grp = true
start(7781, 3, true)
adv(3)
ev("UNIT_SPELLCAST_CHANNEL_STOP", "player", g, 7781)
adv(0.5)
gathered = gathered + 1
ev("QUEST_LOG_UPDATE")
adv(3)
grp = false
assert(not confirmed["7781|"])
-- fishing with a catch is listed by zone
start(7620, 30, true)
adv(12)
ev("UNIT_SPELLCAST_CHANNEL_STOP", "player", g, 7620)
loot = { { "GameObject-0-1-1-1-35591-AA", false } }
ev("LOOT_READY")
ev("LOOT_CLOSED")
adv(3)
assert(P().work.Fishing.by.name["Felwood"])
for k in pairs(P().work.Fishing.by.name) do
  assert(not k:find("Object"))
end
-- totals agree for casts made before an object is confirmed, and after ignoring it
do
  local q0 = A("Quest Looting").t
  obj = "Shrine"
  for i = 1, 3 do
    start(3365, 5)
    adv(5)
    fin(3365)
    adv(3)
  end
  near(A("Quest Looting").t, q0)
  start(3365, 5)
  adv(5)
  fin(3365)
  n = n + 1
  ev("QUEST_LOG_UPDATE")
  adv(3)
  obj = nil
  near(A("Quest Looting").t, q0 + 20)
  SlashCmdList.TIMESINK("ignore 1")
  near(A("Quest Looting").t, q0)
  SlashCmdList.TIMESINK("include 1")
  near(A("Quest Looting").t, q0 + 20)
end
do
  local w = 0
  for _, r in ipairs(ns.visibleRows()) do
    if r.node.id:match("^doing/[^/]+$") then
      w = w + r.node.t
    end
  end
  near(w, P().online + C.stores.levelingGroup.online, 0.1)
end
-- quest pace: short quests get no rate, untimed ones don't skew the average
ev("QUEST_ACCEPTED", 60)
adv(2)
ev("QUEST_TURNED_IN", 60, 1250, 0)
local w = P().quests["Wolves"]
assert(w.n == 2 and w.timedN == 1 and w.timedXp == 1250 and w.xp == 1750)
-- AFK flag hidden for a whole dungeon run ends once you act
do
  local o, on = UnitIsAFK, P().online
  afk = true
  adv(5)
  issecretvalue = function(v)
    return v == "hid"
  end
  UnitIsAFK = function()
    return "hid"
  end
  adv(5)
  speed = 7
  adv(100)
  speed = 0
  adv(100)
  assert(P().online - on > 190)
  UnitIsAFK = o
  issecretvalue = nil
  afk = false
  adv(1)
end
-- hidden killers in a group
issecretvalue = function(v)
  return v == "hidden"
end
grp = true
ev("PARTY_KILL", "hidden", "x")
grp = false
issecretvalue = nil
assert(C.stores.levelingGroup.kills.hidden == 2)
near(total(), P().online + C.stores.levelingGroup.online, 0.01)
-- scrolling reuses a windowful of rows
SlashCmdList.TIMESINK("")
for k in pairs(ns.db.open) do
  ns.db.open[k] = true
end
ns.changed()
assert(#TimeSinkWindow.rows <= 26 and #TimeSinkWindow.entries > 40)
TimeSinkWindow.scroll:SetVerticalScroll(18 * 20)
TimeSinkWindow.scroll.OnVerticalScroll()
assert(TimeSinkWindow.rows[1].node == TimeSinkWindow.entries[21].node)
TimeSinkWindow.scroll:SetVerticalScroll(0)
SlashCmdList.TIMESINK("")
lvl = 21
adv(400)
ev("PARTY_KILL", UnitGUID("player"), "c")
adv(1)
for _, p in ipairs({
  "doing/Traveling",
  "doing/Other Cast Bars",
  "doing/Professions",
  "doing/Eating and Drinking",
  "doing/Town Chores",
  "quests",
  "quests/Crates!",
  "work",
  "work/Gathering",
  "pace",
  "where/group",
  "doing/Quest Looting",
}) do
  ns.db.open[p] = true
end
SlashCmdList.TIMESINK("")
dump("NEW")
local ck = TimeSinkWindow.checks.hideGroup
ck.checked = true
ck.OnClick(ck)
dump("NEW SOLO")

TakeTaxiNode(3)
taxi = true
adv(5)
SlashCmdList.TIMESINK("reset")
SlashCmdList.TIMESINK("reset")
adv(5)
do
  local k, x = next(C.stores.leveling.routes)
  assert(x.n == 1 and x.t > 4 and not next(C.stores.leveling.routes, k))
end
timers = {}
ns = {}
for _, s in ipairs({ SOURCES.Tracking, SOURCES.Stats }) do
  assert(loadstring(s))("TimeSink", ns)
end
taxi = false
zone = ""
ev("ADDON_LOADED", "TimeSink")
ev("PLAYER_LOGIN")
adv(1)
taxi = true
ev("PLAYER_ENTERING_WORLD")
adv(5)
zone = "Felwood"
adv(1)
C = TimeSinkDB.chars[me .. "-R"]
do
  local k, x = next(C.stores.leveling.routes)
  assert(x.n == 1 and not next(C.stores.leveling.routes, k))
  assert(not C.stores.leveling.playBy.zone.Unknown)
end
taxi = false
adv(1)

-- Version 1.0.0 told characters apart by first name only. Two sharing a first name
-- shared an entry; whichever logs in first, each gets its own stats back.
function sharedEntry()
  local stores = ns.newBook()
  local function played(name, level, seconds, zoneName)
    stores[name].online = seconds
    stores[name].playBy.level[level] = seconds
    stores[name].playBy.zone[zoneName] = seconds
  end
  played("leveling", 18, 700, "The Barrens")
  played("levelingGroup", 19, 100, "Ragefire Chasm")
  played("max", 60, 20, "Orgrimmar")
  played("maxGroup", 60, 300, "Dire Maul")
  local entry =
    { name = "Twin", realm = "R", class = "Mage", classFile = "MAGE", race = "Undead", level = 60 }
  entry.stores, entry.clock, entry.accepted = stores, 1120, { [7] = 1000 }
  TimeSinkDB = { version = 2, chars = { ["Twin-R"] = entry }, rules = {}, confirmed = {}, names = {} }
end
function logIn(id, last, class, classFile, level)
  timers, guid, surname, cls, cf, lvl, taxi, dead, ghost, afk =
    {}, id, last, class, classFile, level, false, false, false, false
  loadAll()
  C = TimeSinkDB.chars[id]
end
me = "Twin"
for _, order in ipairs({ { "old", "young" }, { "young", "old" } }) do
  sharedEntry()
  for i, who in ipairs(order) do
    if who == "old" then
      logIn("Player-60", "Elder", "Mage", "MAGE", 60)
      near(C.stores.max.online + C.stores.maxGroup.online, 320)
      assert(C.stores.leveling.online + C.stores.levelingGroup.online == 0)
    else
      logIn("Player-19", "Younger", "Warrior", "WARRIOR", 19)
      near(C.stores.leveling.online + C.stores.levelingGroup.online, 800)
      assert(C.stores.max.online + C.stores.maxGroup.online == 0 and C.accepted[7] == 1000)
    end
    -- What is left waits, without the other one's class, until its owner logs in.
    local rest = TimeSinkDB.chars["Twin-R"]
    if i == 1 then
      assert(rest and not rest.class)
      dump()
    else
      assert(not rest)
    end
  end
  SlashCmdList.TIMESINK("")
  local names = {}
  for _, row in ipairs(ns.visibleRows()) do
    if row.node.id:find("^characters/Player") then
      names[#names + 1] = row.node.name
    end
  end
  table.sort(names)
  assert(#names == 2 and table.concat(names):find("Twin Elder") and table.concat(names):find("Twin Younger"))
end

-- One character that went all the way to 60 keeps everything, and a third with the
-- same first name takes nothing.
sharedEntry()
TimeSinkDB.chars["Twin-R"].stores.leveling.playBy.level[59] = 50
logIn("Player-1", "Newcomer", "Warrior", "WARRIOR", 1)
assert(C.stores.leveling.online == 0 and TimeSinkDB.chars["Twin-R"])
logIn("Player-60", "Elder", "Mage", "MAGE", 60)
near(
  C.stores.leveling.online + C.stores.levelingGroup.online + C.stores.max.online + C.stores.maxGroup.online,
  1120
)
assert(not TimeSinkDB.chars["Twin-R"])

-- The line under the name follows the character and filters being looked at.
do
  local store = C.stores.leveling
  store.online, C.stores.levelingGroup.online = 7200, 0
  C.stores.max.online, C.stores.maxGroup.online = 3600, 0
  store.dead.n, store.dead.t = 1, 720
  store.routes, C.stores.max.routes = {}, {}
  ns.forget()
  SlashCmdList.TIMESINK("")
  assert(TimeSinkWindow.headline.text == "3h 0m tracked, 12m lost (6.7%)", TimeSinkWindow.headline.text)
  local check = TimeSinkWindow.checks.hideMaxLevel
  check.checked = true
  check.OnClick(check)
  assert(TimeSinkWindow.headline.text == "2h 0m tracked, 12m lost (10.0%)", TimeSinkWindow.headline.text)
  check.checked = false
  check.OnClick(check)
end
