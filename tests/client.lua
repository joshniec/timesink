-- A stand-in for the game client: just enough of its API to run TimeSink, with
-- globals such as `combat`, `zone` or `obj` (the object under the cursor) to set
-- what is going on. adv(seconds) lets time pass, ev(event, ...) fires an event.
T = 1000
timers = {}
out = {}
H = nil
reg = {}
function GetTime()
  return T
end
date = os.date
time = os.time
function print(s)
  out[#out + 1] = s
end
function wipe(t)
  for k in pairs(t) do
    t[k] = nil
  end
end
function strsplit(d, s)
  local r = {}
  for x in (s .. d):gmatch("(.-)" .. d) do
    r[#r + 1] = x
  end
  return unpack(r)
end
C_Timer = {
  After = function(s, f)
    timers[#timers + 1] = { T + s, f }
  end,
  NewTicker = function(s, f)
    timers[#timers + 1] = { T + s, f, s }
  end,
}
function adv(s)
  local e = T + s
  while true do
    local b
    for i, t in ipairs(timers) do
      if t[1] <= e + 1e-9 and (not b or t[1] < timers[b][1]) then
        b = i
      end
    end
    if not b then
      break
    end
    local t = timers[b]
    T = t[1]
    if t[3] then
      t[1] = t[1] + t[3]
    else
      table.remove(timers, b)
    end
    t[2]()
  end
  T = e
end
OKM = {}
for w in
  ("CreateFontString CreateTexture SetText SetScript RegisterEvent RegisterUnitEvent IsShown GetPoint GetVerticalScroll HookScript GetChecked SetChecked SetHitRectInsets Hide Show SetShown SetSize SetPoint SetAllPoints SetTexture SetBlendMode SetVertexColor SetFontObject SetTexCoord SetHeight SetWidth SetFrameStrata SetBackdrop SetClampedToScreen SetMovable EnableMouse RegisterForDrag StartMoving StopMovingOrSizing SetScrollChild SetVerticalScroll SetJustifyH SetWordWrap SetHighlightTexture SetColorTexture OnClick"):gmatch(
    "%S+"
  )
do
  OKM[w] = true
end
local mt = {}
mt.__index = function(t, k)
  return function(self, ...)
    if k == "CreateFontString" or k == "CreateTexture" then
      return setmetatable({}, mt)
    end
    if k == "SetText" then
      rawset(self, "text", (...))
    end
    if k == "SetScript" and ({ ... })[1] == "OnEvent" then
      H = ({ ... })[2]
    elseif k == "SetScript" then
      rawset(self, ({ ... })[1], ({ ... })[2])
    end
    if k == "RegisterEvent" or k == "RegisterUnitEvent" then
      reg[({ ... })[1]] = true
    end
    if k == "IsShown" then
      return rawget(self, "hid") ~= true
    end
    if k == "GetVerticalScroll" then
      return rawget(self, "vs") or 0
    end
    if k == "SetVerticalScroll" then
      rawset(self, "vs", (...))
    end
    if k == "HookScript" then
      rawset(self, ({ ... })[1], ({ ... })[2])
    end
    if k == "GetChecked" then
      return rawget(self, "checked")
    end
    if k == "Hide" then
      rawset(self, "hid", true)
    end
    if k == "Show" then
      rawset(self, "hid", false)
    end
    if k == "SetShown" then
      rawset(self, "hid", not ({ ... })[1])
    end
    if k:match("^%u") then
      assert(OKM[k], "no such method " .. k)
    end
    if k == "GetPoint" then
      return "CENTER", nil, "CENTER", 0, 0
    end
  end
end
function CreateFrame(_, n)
  local f = setmetatable({}, mt)
  if n then
    _G[n] = f
  end
  return f
end
UIParent = {}
SlashCmdList = {}
-- `me` is the character's first name, `surname` the rest and `guid` its unique ID.
function UnitName(u)
  if u == "player" then
    return me or "Me", surname
  end
  return ({ target = "Boar" })[u]
end
function UnitGUID(u)
  if u == "player" then
    return guid or (me or "Me") .. "-R"
  end
  return ({ pet = "Pet-1" })[u]
end
function GetRealmName()
  return "R"
end
inst = nil
rest = false
dead = false
ghost = false
feign = false
function IsInInstance()
  return inst ~= nil, inst or "none"
end
function IsResting()
  return rest
end
function UnitIsDeadOrGhost()
  return dead or ghost or feign
end
function UnitIsGhost()
  return ghost
end
function UnitIsFeignDeath()
  return feign
end
grp = false
combat = false
speed = 0
mount = false
swim = false
meals = {}
NAMES = {
  [433] = "Food",
  [430] = "Drink",
  [7620] = "Fishing",
  [2366] = "Herbalism",
  [2575] = "Mining",
  [8613] = "Skinning",
}
function IsInGroup()
  return grp
end
function UnitAffectingCombat()
  return combat
end
function GetUnitSpeed()
  return speed, 7
end
function IsMounted()
  return mount
end
function IsSwimming()
  return swim
end
C_UnitAuras = {
  GetAuraDataBySpellName = function(_, nm)
    return meals[nm] and {} or nil
  end,
}
afk = false
function UnitIsAFK()
  return afk
end
taxi = false
function UnitOnTaxi()
  return taxi
end
function TakeTaxiNode() end
function TaxiNodeName()
  return "Orgrimmar"
end
function hooksecurefunc(n, f)
  local o = _G[n]
  _G[n] = function(...)
    o(...)
    f(...)
  end
end
cast = nil
function UnitCastingInfo()
  if cast then
    return "x", "x", 1, T * 1000, (T + cast) * 1000, trade
  end
end
UnitChannelInfo = UnitCastingInfo
book = { [133] = true }
known = { [133] = true, [205] = true }
C_SpellBook = {
  FindSpellBookSlotForSpell = function(id)
    return book[id] and 1
  end,
  IsSpellKnown = function(id)
    return known[id] or false
  end,
}
C_Spell = {
  GetSpellName = function(id)
    return NAMES[id] or "S" .. id
  end,
}
obj = nil
Enum = {
  TooltipDataType = { Object = 5 },
  PlayerInteractionType = {
    Merchant = 5,
    Banker = 8,
    Auctioneer = 21,
    MailInfo = 17,
    Trainer = 7,
    GuildBanker = 10,
  },
}
C_TooltipInfo = {
  GetWorldCursor = function()
    if obj then
      return { type = 5, lines = { { leftText = obj } } }
    end
  end,
}
n = 0
C_QuestLog = {
  GetNumQuestLogEntries = function()
    return 1
  end,
  GetTitleForQuestID = function(id)
    return id == 7 and "Crates!" or "Wolves"
  end,
  GetInfo = function()
    return { questID = 7, title = "Crates!" }
  end,
  GetQuestObjectives = function()
    return {
      { numFulfilled = n, finished = false, type = "object" },
      { numFulfilled = slain or 0, finished = false, type = "monster" },
      { numFulfilled = gathered or 0, finished = false, type = "item" },
    }
  end,
}
loot = {}
function GetNumLootItems()
  return #loot
end
function GetLootSourceInfo(i)
  return loot[i][1], 1
end
function GetLootSlotInfo(i)
  return 1, "n", 1, nil, 1, false, loot[i][2]
end
function ev(e, ...)
  assert(reg[e], e)
  H(nil, e, ...)
end
g = 0
function start(id, len, ch)
  g = g + 1
  cast = len
  ev("UNIT_SPELLCAST_SENT", "player", "", g, id)
  ev(ch and "UNIT_SPELLCAST_CHANNEL_START" or "UNIT_SPELLCAST_START", "player", g, id)
end
function fin(id)
  ev("UNIT_SPELLCAST_SUCCEEDED", "player", g, id)
  ev("UNIT_SPELLCAST_STOP", "player", g, id)
end
me = "Me"
function UnitClass()
  return cls or "Mage", cf or "MAGE", 8
end
function UnitRace()
  return race or "Troll", "Troll"
end
RAID_CLASS_COLORS = { MAGE = { colorStr = "ff3fc7eb" }, WARRIOR = { colorStr = "ffc69b6d" } }
UISpecialFrames = {}
zone = "Barrens"
function GetRealZoneText()
  return zone
end
lvl = 14
function UnitLevel()
  return lvl
end
function GetMinimapZoneText()
  return "Mini"
end
function NumTaxiNodes()
  return 3
end
function TaxiNodeCost(i)
  return i * 110
end
function TaxiNodeGetType(i)
  return i == 1 and "CURRENT" or "REACHABLE"
end
function TaxiNodeName(i)
  return ({ "Crossroads, The Barrens", "Ratchet, The Barrens", "Orgrimmar, Durotar" })[i]
end
-- Loads the addon the way logging in or /reload does.
function loadAll()
  ns = {}
  for _, s in ipairs({ SOURCES.Tracking, SOURCES.Stats }) do
    assert(loadstring(s))("TimeSink", ns)
  end
  ev("ADDON_LOADED", "TimeSink")
  ev("PLAYER_LOGIN")
  ev("PLAYER_ENTERING_WORLD")
  ev("QUEST_LOG_UPDATE")
  C = TimeSinkDB.chars[me .. "-R"]
end
