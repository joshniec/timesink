-- TimeSink, display half: one window with collapsible sections, opened with
-- /timesink or /ts. The stats are built as a tree of nodes:
--   { id, name, n, t, share, play, children, text }
--     n, t      count and total time
--     share     total of the group this row belongs to, for "% of Group"
--     play      playtime to compare with, for "% of Playtime"
--     children  function returning the rows inside (only called when open)
--     timed     how many of n the time is for, if not all of them
--     countOnly has a count but no times
--     text      a plain sentence instead of numbers, in grey
--     onClick   what clicking does, for rows that don't open
--     checked   shows a check mark

local _, ns = ...
local window
local viewed                 -- id of the character shown, or ALL; nil for the one you're playing
local ALL = "all characters"

---------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------

local function duration(s)
  if s < 60 then return string.format("%.1fs", s) end
  s = math.floor(s + 0.5)
  local h, m = math.floor(s / 3600), math.floor(s % 3600 / 60)
  if h > 0 then return string.format("%dh %dm", h, m) end
  return string.format("%dm %ds", m, s % 60)
end

-- Whole minutes, for text that shouldn't tick every second.
local function minutes(s)
  local m = math.floor(s / 60)
  if m >= 60 then return string.format("%dh %dm", math.floor(m / 60), m % 60) end
  return m .. "m"
end

local function money(copper)
  copper = math.floor(copper + 0.5)
  local g, s, c = math.floor(copper / 10000), math.floor(copper % 10000 / 100), copper % 100
  if g > 0 then return string.format("%dg %ds", g, s) end
  if s > 0 then return string.format("%ds %dc", s, c) end
  return c .. "c"
end

local function percent(part, whole)
  return whole > 0 and string.format("%.1f%%", math.min(part / whole, 1) * 100) or "-"
end

local function castName(key)
  return key:match("|(.+)$") or ns.db.names[key] or key
end

local function sameName(key) return key end

-- For labels stored in lower case: "Cities and inns" -> "Cities and Inns".
local SMALL_WORDS = { ["and"] = true, ["or"] = true, ["the"] = true, ["in"] = true }
local function titleCase(text)
  return (text:gsub("%a+", function(word)
    return SMALL_WORDS[word] and word or word:sub(1, 1):upper() .. word:sub(2)
  end))
end

-- Quest names come from the game and are left alone.
local function questLabel(quest)
  return quest == "Unknown quest" and "Unknown Quest" or quest
end

---------------------------------------------------------------------------
-- Adding tallies up
---------------------------------------------------------------------------

local function addTally(into, from)
  into.n, into.t, into.cost = into.n + from.n, into.t + from.t, into.cost + from.cost
  for _, field in ipairs({ "xp", "timedN", "timedXp", "hidden" }) do
    if from[field] then into[field] = (into[field] or 0) + from[field] end
  end
  for breakdown, group in pairs(from.by) do
    for value, e in pairs(group) do ns.bump(into, breakdown, value, e.n, e.t) end
  end
end

-- One tally summing a whole collection, or just the entries called `only`.
local function sum(collection, nameOf, only)
  local total = ns.newTally()
  for key, tally in pairs(collection) do
    if not only or nameOf(key) == only then
      addTally(total, tally)
    end
  end
  return total
end

-- Everything below reads merged stores, which never change once made, so sums over
-- them are kept as long as the store is. Other characters' stores are kept too:
-- only the one being played changes. ns.forget() drops it all when what counts
-- changes, such as the filters or which casts are quest loots.
local sums, others = setmetatable({}, { __mode = "k" }), {}

function ns.forget()
  sums, others = setmetatable({}, { __mode = "k" }), {}
end

local function kept(store, name, make)
  local of = sums[store]
  if not of then of = {}; sums[store] = of end
  if not of[name] then of[name] = make(store) end
  return of[name]
end

-- The casts in a store that count as quest loots.
local function questCasts(store)
  return kept(store, "questCasts", function()
    local casts = {}
    for key, tally in pairs(store.casts) do
      if ns.isQuest(key) then casts[key] = tally end
    end
    return casts
  end)
end

local function lootTotal(store) return kept(store, "loot", function() return sum(questCasts(store)) end) end
local function flightTotal(store) return kept(store, "flights", function() return sum(store.routes) end) end
-- store.doing, with the time of casts that count as quest loots moved from the
-- activity it was put under to "Quest Looting".
local function activities(store)
  return kept(store, "activities", function()
    local doing = {}
    for kind, tally in pairs(store.doing) do addTally(ns.tallyFor(doing, kind), tally) end
    local looting = ns.tallyFor(doing, "Quest Looting")
    for _, cast in pairs(questCasts(store)) do
      for _, breakdown in ipairs({ "Zone", "Level", "Detail" }) do
        for both, e in pairs(cast.by["doing" .. breakdown] or {}) do
          local kind, value = both:match("^(.-)|(.*)$")
          local from, name = ns.tallyFor(doing, kind), breakdown:lower()
          if name == "level" then value = tonumber(value) end
          ns.bump(from, name, value, -e.n, -e.t)
          if name ~= "detail" then ns.bump(looting, name, value, e.n, e.t) end
          if name == "zone" then   -- every cast has a zone, so this covers its total
            from.n, from.t = from.n - e.n, from.t - e.t
            looting.n, looting.t = looting.n + e.n, looting.t + e.t
          end
        end
      end
    end
    return doing
  end)
end

local function questTotal(store) return kept(store, "quests", function() return sum(store.quests) end) end

-- Several stores added into a new one.
local function merge(stores)
  local all = ns.newStore()
  for _, store in ipairs(stores) do
    all.online = all.online + store.online
    for breakdown, group in pairs(store.playBy) do
      for value, seconds in pairs(group) do
        all.playBy[breakdown][value] = (all.playBy[breakdown][value] or 0) + seconds
      end
    end
    for _, collection in ipairs({ "casts", "routes", "where", "doing", "work", "quests" }) do
      for key, tally in pairs(store[collection]) do addTally(ns.tallyFor(all[collection], key), tally) end
    end
    addTally(all.dead, store.dead)
    addTally(all.kills, store.kills)
    addTally(all.afk.ground, store.afk.ground)
    addTally(all.afk.flying, store.afk.flying)
    all.afk.times = all.afk.times + store.afk.times
  end
  return all
end

-- Adds a book's stores to a list, minus those the checkboxes filter out.
local function addStores(list, book)
  local hideMax, hideGroup = ns.db.hideMaxLevel, ns.db.hideGroup
  list[#list + 1] = book.leveling
  if not hideMax then list[#list + 1] = book.max end
  if not hideGroup then list[#list + 1] = book.levelingGroup end
  if not (hideMax or hideGroup) then list[#list + 1] = book.maxGroup end
  return list
end

-- { name = { n, t } } for a collection. With a breakdown, only the part of each
-- entry that falls under that value, such as everything looted in one zone.
local function namesIn(collection, nameOf, breakdown, value)
  local group = ns.newTally()
  for key, tally in pairs(collection) do
    local e = tally
    if breakdown then e = tally.by[breakdown] and tally.by[breakdown][value] end
    if e then ns.bump(group, "name", nameOf(key), e.n, e.t) end
  end
  return group.by.name or {}
end

-- Whether an entry is worth a row, and how many in a group are.
local function shown(e) return e.t > 0.05 or (e.n or 0) > 0 end

local function size(group)
  local count = 0
  for _, e in pairs(group or {}) do
    if shown(e) then count = count + 1 end
  end
  return count
end

---------------------------------------------------------------------------
-- The tree
---------------------------------------------------------------------------

-- Turns { value = { n, t } } into nodes: most time first, or highest value first.
local function nodes(parent, group, play, options)
  options = options or {}
  local list, total = {}, 0
  for value, e in pairs(group or {}) do
    total = total + e.t
    if shown(e) then list[#list + 1] = {
      id = parent .. "/" .. value,
      value = value,
      name = options.label and options.label(value) or tostring(value),
      n = e.n, t = e.t, play = play,
      children = options.children and function() return options.children(value) end,
    } end
  end
  for _, node in ipairs(list) do node.share = total end
  table.sort(list, function(a, b)
    if options.highestFirst or a.t == b.t then
      if options.highestFirst then return a.value > b.value end
      return a.value < b.value
    end
    return a.t > b.t
  end)
  return list
end

local function lengthLabel(v) return v .. " Second Bar" end
local function levelLabel(v) return "Level " .. v end

-- AFK time split by whether you were flying, for the whole store or one zone or level.
local function afkSplit(id, afk, breakdown, value)
  local rows, total = {}, 0
  for _, kind in ipairs({ { "ground", "AFK, Not Flying" }, { "flying", "AFK While Flying" } }) do
    local e = afk[kind[1]]
    if breakdown then e = e.by[breakdown] and e.by[breakdown][value] or { n = 0, t = 0 } end
    total = total + e.t
    rows[#rows + 1] = { id = id .. "/" .. kind[1], name = kind[2], n = e.n, t = e.t }
  end
  for _, node in ipairs(rows) do node.share = total end
  return rows
end

local DEAD_KINDS = { body = "Waiting to Release", ghost = "Running Back as a Ghost" }

local function deathSplit(id, dead, play)
  return nodes(id, dead.by.kind, play, { label = function(kind) return DEAD_KINDS[kind] end })
end

-- Flight time split by whether you were there for it.
local function flightSplit(id, store, play)
  local total, away = flightTotal(store).t, store.afk.flying.t
  return {
    { id = id .. "/here", name = "Flying, At the Keyboard", t = math.max(total - away, 0), share = total, play = play },
    { id = id .. "/away", name = "Flying, AFK", t = away, share = total, play = play },
  }
end

-- "All Time" or "This Session": what was lost, split up.
local function overview(id, name, store)
  local loot, fly = lootTotal(store), flightTotal(store)
  local dead = store.dead
  local lost = loot.t + fly.t + dead.t
  local afkTime = store.afk.ground.t + store.afk.flying.t
  return {
    id = id, name = name, t = lost, play = store.online,
    children = function()
      return {
        { id = id .. "/loot", name = "Quest Looting", n = loot.n, t = loot.t, share = lost, play = store.online },
        { id = id .. "/fly", name = "Flight Paths", n = fly.n, t = fly.t, share = lost, play = store.online,
          children = fly.t > 0 and function() return flightSplit(id .. "/fly", store, store.online) end },
        { id = id .. "/dead", name = "Dead", n = dead.n, t = dead.t, share = lost, play = store.online,
          children = dead.t > 0 and function() return deathSplit(id .. "/dead", dead, store.online) end },
        { id = id .. "/afk", name = "AFK (Not in the Total)", n = store.afk.times, t = afkTime,
          children = afkTime > 0 and function() return afkSplit(id .. "/afk", store.afk) end },
      }
    end,
  }
end

local function lootSection(store)
  local casts, play = questCasts(store), store.online
  local total = lootTotal(store)
  local function objectsWith(breakdown)
    return function(value)
      return nodes("loot/" .. breakdown .. "/" .. value, namesIn(casts, castName, breakdown, value), play)
    end
  end
  local objects = namesIn(casts, castName)

  return {
    id = "loot", name = "Quest Looting", section = true, n = total.n, t = total.t, play = play,
    children = total.n > 0 and function()
      return {
        { id = "loot/length", name = "By Cast Bar Length", children = function()
          return nodes("loot/length", total.by.length, play, {
            label = lengthLabel,
            highestFirst = true, children = objectsWith("length"),
          })
        end },
        { id = "loot/quest", name = "By Quest (" .. size(total.by.quest) .. ")", children = function()
          return nodes("loot/quest", total.by.quest, play, { label = questLabel, children = objectsWith("quest") })
        end },
        { id = "loot/object", name = "By Object or Item (" .. size(objects) .. ")", children = function()
          return nodes("loot/object", objects, play, { children = function(object)
            local one = sum(casts, castName, object)
            local id = "loot/object/" .. object
            local rows = nodes(id .. "/quest", one.by.quest, play, { label = function(v) return "Quest: " .. questLabel(v) end })
            for _, node in ipairs(nodes(id .. "/zone", one.by.zone, play, { label = function(v) return "Zone: " .. v end })) do
              rows[#rows + 1] = node
            end
            return rows
          end })
        end },
      }
    end,
  }
end

local function flightSection(store)
  local routes, play = store.routes, store.online
  local total = flightTotal(store)
  local function goldRow(id, tally)
    return { id = id .. "/gold", text = string.format("Cost %s in total, %s per flight",
      money(tally.cost), money(tally.cost / math.max(tally.n, 1))) }
  end
  return {
    id = "fly", name = "Flight Paths", section = true, n = total.n, t = total.t, play = play,
    children = total.n > 0 and function()
      return {
        goldRow("fly", total),
        { id = "fly/afk", name = "At the Keyboard or AFK", children = function()
          return flightSplit("fly/afk", store, play)
        end },
        { id = "fly/route", name = "By Route (" .. size(routes) .. ")", children = function()
          return nodes("fly/route", namesIn(routes, sameName), play, { children = function(route)
            local id = "fly/route/" .. route
            local rows = nodes(id, routes[route].by.level, play, { label = levelLabel, highestFirst = true })
            table.insert(rows, 1, goldRow(id, routes[route]))
            return rows
          end })
        end },
      }
    end,
  }
end

local function deathSection(store)
  local dead, play = store.dead, store.online
  return {
    id = "dead", name = "Deaths", section = true, n = dead.n, t = dead.t, play = play,
    children = dead.n > 0 and function()
      local rows = deathSplit("dead", dead, play)
      rows[#rows + 1] = { id = "dead/zone", name = "By Zone (" .. size(dead.by.zone) .. ")", children = function()
        return nodes("dead/zone", dead.by.zone, play)
      end }
      rows[#rows + 1] = { id = "dead/level", name = "By Level (" .. size(dead.by.level) .. ")", children = function()
        return nodes("dead/level", dead.by.level, play, { label = levelLabel, highestFirst = true })
      end }
      return rows
    end,
  }
end

-- All playtime by activity. Every second is in exactly one of them. How often is
-- left out where starting and stopping means nothing.
local UNCOUNTED = { ["Traveling"] = true, ["Everything Else"] = true }

local function withoutCounts(list)
  for _, node in ipairs(list) do node.n = nil end
  return list
end

local function doingSection(store)
  local doing = activities(store)
  local kinds = namesIn(doing, sameName)
  local tracked = sum(doing).t
  return {
    id = "doing", name = "What You Were Doing", section = true, t = tracked,
    children = tracked > 0 and function()
      local list = nodes("doing", kinds, nil, { children = function(kind)
        local id, tally = "doing/" .. kind, doing[kind]
        local count = UNCOUNTED[kind] and withoutCounts or function(list) return list end
        local rows = count(nodes(id .. "/detail", tally.by.detail, nil))
        rows[#rows + 1] = { id = id .. "/zone", name = "By Zone (" .. size(tally.by.zone) .. ")", children = function()
          return count(nodes(id .. "/zone", tally.by.zone, nil))
        end }
        rows[#rows + 1] = { id = id .. "/level", name = "By Level (" .. size(tally.by.level) .. ")", children = function()
          return count(nodes(id .. "/level", tally.by.level, nil, { label = levelLabel, highestFirst = true }))
        end }
        return rows
      end })
      for _, node in ipairs(list) do
        if UNCOUNTED[node.value] then node.n = nil end
      end
      return list
    end,
  }
end

local function questSection(store)
  local total, looting = questTotal(store), lootTotal(store).by.quest or {}
  return {
    id = "quests", name = "Quests Completed", section = true, n = total.n, countOnly = true,
    children = total.n > 0 and function()
      local list = nodes("quests", namesIn(store.quests, sameName), nil, { children = function(title)
        local tally, loot, rows = store.quests[title], looting[title], {}
        local xp = tally.xp or 0
        rows[1] = { id = "quests/" .. title .. "/xp", text = xp == 0 and "Gave no experience"
          or tally.t < 300 and string.format("Gave %d XP", xp)
          or string.format("Gave %d XP, or %d per hour", xp, tally.timedXp / tally.t * 3600) }
        if loot then
          rows[2] = { id = "quests/" .. title .. "/loot", name = "Quest Looting", n = loot.n, t = loot.t }
        end
        return rows
      end })
      for _, node in ipairs(list) do
        node.share = nil
        node.timed = store.quests[node.value].timedN   -- the rest have no time to average
        node.countOnly = node.timed == 0
      end
      table.insert(list, 1, { id = "quests/hint",
        text = "Playtime from accepting to turning in" })
      return list
    end,
  }
end

local function workSection(store)
  local total, play = sum(store.work), store.online
  return {
    id = "work", name = "Professions", section = true, n = total.n, t = total.t, play = play,
    children = total.n > 0 and function()
      return nodes("work", namesIn(store.work, sameName), play, { children = function(kind)
        return nodes("work/" .. kind, store.work[kind].by[kind == "Fishing" and "zone" or "name"], play)
      end })
    end,
  }
end

-- What got done at each level and in total, and how often per hour so levels that
-- took different times compare. No rate until there are five minutes to go on.
local function paceSection(store)
  local levels, played = {}, 0
  for level, seconds in pairs(store.playBy.level) do
    if seconds > 0 then
      levels[level] = { t = seconds }
      played = played + seconds
    end
  end
  local things = {
    { "Kills", store.kills },
    { "Quests Completed", questTotal(store) },
    { "Quest Loots", lootTotal(store) },
    { "Flights", flightTotal(store) },
    { "Deaths", store.dead },
  }
  -- One row per thing, for a level, or for all of them without one.
  local function rowsFor(id, seconds, level)
    local rows = {}
    for i, thing in ipairs(things) do
      local label, tally = thing[1], thing[2]
      local n = tally.n
      if level then
        local group = tally.by.level
        n = group and group[level] and group[level].n or 0
      end
      local rate = seconds >= 300 and string.format(": %.1f per Hour", n / seconds * 3600) or ""
      rows[i] = { id = id .. "/" .. label, name = label .. rate, n = n, countOnly = true }
    end
    -- In a group the game doesn't tell who made a kill, so those are counted apart.
    if store.kills.hidden then
      local byLevel = store.kills.by.hiddenLevel or {}
      local n = not level and store.kills.hidden or byLevel[level] and byLevel[level].n or 0
      if n > 0 then
        local rate = seconds >= 300 and string.format(": %.1f per Hour", n / seconds * 3600) or ""
        table.insert(rows, 2, { id = id .. "/hidden", name = "Group Kills" .. rate, n = n, countOnly = true })
      end
    end
    return rows
  end
  return {
    id = "pace", name = "Pace by Level (" .. size(levels) .. ")", section = true, t = played,
    children = played > 0 and function()
      local list = nodes("pace", levels, nil, { label = levelLabel, highestFirst = true, children = function(level)
        return rowsFor("pace/" .. level, levels[level].t, level)
      end })
      table.insert(list, 1, { id = "pace/all", name = "All Levels", t = played, children = function()
        return rowsFor("pace/all", played)
      end })
      return list
    end,
  }
end

-- All playtime, by zone, level and kind of place.
local function whereSection(store)
  local function seconds(group)
    local list = {}
    for value, t in pairs(group) do
      if t > 0 then list[value] = { t = t } end
    end
    return list
  end
  local zones, levels = seconds(store.playBy.zone), seconds(store.playBy.level)
  local groups = seconds(store.playBy.group)

  return {
    id = "where", name = "Where You Spend Your Time", section = true, t = store.online,
    children = store.online > 0 and function()
      return {
        { id = "where/zone", name = "By Zone (" .. size(zones) .. ")", children = function()
          return nodes("where/zone", zones, nil, { children = function(zone)
            return nodes("where/zone/" .. zone, namesIn(store.where, sameName, "zone", zone), nil, { label = titleCase })
          end })
        end },
        { id = "where/kind", name = "By Kind of Place", children = function()
          return nodes("where/kind", namesIn(store.where, sameName), nil, { label = titleCase, children = function(kind)
            return nodes("where/kind/" .. kind, store.where[kind].by.zone, nil)
          end })
        end },
        { id = "where/group", name = "Solo or in a Group", children = size(groups) > 0 and function()
          return nodes("where/group", groups, nil)
        end },
        { id = "where/level", name = "By Level (" .. size(levels) .. ")", children = function()
          return nodes("where/level", levels, nil, { label = levelLabel, highestFirst = true })
        end },
      }
    end,
  }
end

-- AFK time isn't playtime (except on flights), so it is compared with all time
-- logged in instead.
local function afkSection(store)
  local afk = store.afk
  local both = sum({ ground = afk.ground, flying = afk.flying })
  local loggedIn = store.online + afk.ground.t
  local function by(breakdown, title, options)
    options.children = function(value)
      return afkSplit("afk/" .. breakdown .. "/" .. value, afk, breakdown, value)
    end
    return { id = "afk/" .. breakdown, name = title .. " (" .. size(both.by[breakdown]) .. ")", children = function()
      return nodes("afk/" .. breakdown, both.by[breakdown], nil, options)
    end }
  end
  return {
    id = "afk", name = "AFK", section = true, n = afk.times, t = both.t,
    children = both.t > 0 and function()
      local rows = afkSplit("afk", afk)
      if size(afk.flying.by.route) > 0 then
        rows[2].children = function() return nodes("afk/flying", afk.flying.by.route, nil) end
      end
      table.insert(rows, 1, {
        id = "afk/share", text = percent(both.t, loggedIn) .. " of the " .. duration(loggedIn) .. " you were logged in",
      })
      rows[#rows + 1] = by("zone", "By Zone", {})
      rows[#rows + 1] = by("level", "By Level", { label = levelLabel, highestFirst = true })
      return rows
    end,
  }
end

-- Cast bar lengths within one zone or level.
local function lengthsIn(loot, breakdown, value)
  local group = ns.newTally()
  for both, e in pairs(loot.by[breakdown .. "Length"] or {}) do
    local place, length = both:match("^(.*)|([%d.]+)$")
    if place == tostring(value) then ns.bump(group, "length", tonumber(length), e.n, e.t) end
  end
  return group.by.length
end

-- Zones or levels: looting, flying and dying together, against the time played there.
local function placeSection(id, name, store, breakdown, options)
  local casts, routes, played = questCasts(store), store.routes, store.playBy[breakdown]
  local allLoot = lootTotal(store)
  local loot, fly = allLoot.by[breakdown] or {}, flightTotal(store).by[breakdown] or {}
  local dead = store.dead.by[breakdown] or {}
  local both, total = ns.newTally(), 0
  for _, group in ipairs({ loot, fly, dead }) do
    for value, e in pairs(group) do
      ns.bump(both, "all", value, e.n, e.t)
      total = total + e.t
    end
  end
  local all = both.by.all or {}

  return {
    id = id, name = name .. " (" .. size(all) .. ")", section = true, t = total, play = store.online,
    children = size(all) > 0 and function()
      options.children = function(value)
        local path, rows = id .. "/" .. value, {}
        local here = played[value] or 0
        local function add(kind, label, e, children)
          if not e then return end
          rows[#rows + 1] = {
            id = path .. "/" .. kind, name = label, n = e.n, t = e.t, share = all[value].t, play = here,
            children = children,
          }
        end
        add("loot", "Quest Looting", loot[value], function()
          local inside = nodes(path .. "/loot/length", lengthsIn(allLoot, breakdown, value), here,
            { label = lengthLabel, highestFirst = true })
          local objects = namesIn(casts, castName, breakdown, value)
          inside[#inside + 1] = {
            id = path .. "/loot/object", name = "By Object or Item (" .. size(objects) .. ")",
            children = function() return nodes(path .. "/loot/object", objects, here) end,
          }
          return inside
        end)
        add("fly", "Flight Paths", fly[value], function()
          return nodes(path .. "/fly", namesIn(routes, sameName, breakdown, value), here)
        end)
        add("dead", "Dead", dead[value])
        rows[#rows + 1] = { id = path .. "/played", text = "Out of " .. duration(here) .. " played here" }
        return rows
      end
      local list = nodes(id, all, 0, options)
      for _, node in ipairs(list) do
        node.n = nil   -- loots, flights and deaths don't add up to a meaningful count
        node.play = played[node.value] or 0
      end
      return list
    end,
  }
end

local function playingId() return ns.charId end
local function viewedId() return viewed or playingId() end

-- "Thrall, Level 14 Orc Shaman", with the name in its class color. Just the name if
-- the character hasn't logged in since class and race were added.
local function describe(id)
  if id == ALL then return "All Characters" end
  local c = ns.db.chars[id]
  local color = c.classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.classFile]
  local name = c.name or id:match("^[^-]+")
  if c.surname then name = name .. " " .. c.surname end
  local text = "|c" .. (color and color.colorStr or "ffffffff") .. name .. "|r"
  if not c.class then return text end
  return string.format("%s, Level %d %s %s", text, c.level or 0, c.race or "", c.class)
end

-- All-time stats for a character or everyone.
local function statsFor(id)
  if id == playingId() then return merge(addStores({}, ns.char.stores)) end
  if not others[id] then
    local stores = {}
    for otherId, c in pairs(ns.db.chars) do
      if otherId ~= playingId() and (id == ALL or id == otherId) then addStores(stores, c.stores) end
    end
    others[id] = merge(stores)
  end
  if id ~= ALL then return others[id] end
  return merge(addStores({ others[ALL] }, ns.char.stores))
end

local function timeLost(store)
  return lootTotal(store).t + flightTotal(store).t + store.dead.t
end

local function characterSection(playing)
  local list, lost, online = {}, 0, 0
  local function add(id, t, play)
    list[#list + 1] = {
      id = "characters/" .. id, name = describe(id), t = t, play = play, checked = id == viewedId(),
      onClick = function()
        viewed = id
        window.scroll:SetVerticalScroll(0)
        ns.changed()
      end,
    }
  end
  for id in pairs(ns.db.chars) do
    local store = id == playingId() and playing or statsFor(id)
    local t = timeLost(store)
    lost, online = lost + t, online + store.online
    add(id, t, store.online)
  end
  local count = #list
  for _, node in ipairs(list) do node.share = lost end
  table.sort(list, function(a, b)
    if a.t == b.t then return a.id < b.id end
    return a.t > b.t
  end)
  if count > 1 then
    add(ALL, lost, online)
    table.insert(list, 1, table.remove(list))
  end
  table.insert(list, 1, { id = "characters/hint", text = count > 1
    and "Click a character to see their stats below"
    or "Your other characters will appear here once you log in on them" })
  return {
    id = "characters", name = "Characters (" .. count .. ")", section = true, t = lost, play = online,
    children = function() return list end,
  }
end

local headline   -- the line under the character's name

function ns.buildTree()
  local playing = statsFor(playingId())
  local all = viewedId() == playingId() and playing or statsFor(viewedId())
  local allTime = overview("all", "All Time", all)
  headline = string.format("%s tracked, %s lost (%s)", minutes(allTime.play), minutes(allTime.t), percent(allTime.t, allTime.play))
  return {
    characterSection(playing),
    { id = "overview", name = "Time Lost", section = true, t = allTime.t, play = allTime.play, children = function()
      local rows = { allTime }
      if viewedId() == playingId() then
        rows[2] = overview("session", "This Session", merge(addStores({}, ns.session)))
      end
      return rows
    end },
    doingSection(all),
    lootSection(all),
    flightSection(all),
    questSection(all),
    workSection(all),
    deathSection(all),
    afkSection(all),
    whereSection(all),
    paceSection(all),
    placeSection("zone", "Time Lost by Zone", all, "zone", {}),
    placeSection("level", "Time Lost by Level", all, "level", { label = levelLabel, highestFirst = true }),
  }
end

---------------------------------------------------------------------------
-- What is open. Remembered between sessions; these start open.
---------------------------------------------------------------------------

local OPEN_AT_FIRST = {
  characters = true, doing = true, overview = true, all = true, session = true, loot = true, ["loot/length"] = true, fly = true, ["fly/afk"] = true, afk = true, dead = true,
  where = true, ["where/zone"] = true, ["where/kind"] = true,
}

local function isOpen(id)
  local saved = ns.db.open[id]
  if saved == nil then return OPEN_AT_FIRST[id] or id:find("^pace/") ~= nil end
  return saved
end

-- Rows to show, in order, as { node, depth }.
function ns.visibleRows()
  local rows = {}
  local function walk(list, depth)
    for _, node in ipairs(list) do
      rows[#rows + 1] = { node = node, depth = depth }
      if node.children and isOpen(node.id) then walk(node.children(), depth + 1) end
    end
  end
  walk(ns.buildTree(), 0)
  return rows
end

local function playSound(name)
  if SOUNDKIT and SOUNDKIT[name] then PlaySound(SOUNDKIT[name]) end
end

local function click(node)
  playSound("IG_MAINMENU_OPTION_CHECKBOX_ON")
  if node.onClick then return node.onClick() end
  if not node.children then return end
  ns.db.open[node.id] = not isOpen(node.id)
  ns.changed()
end

-- Opens every section down to its lists, or closes everything.
local function setAll(open)
  wipe(ns.db.open)
  local function walk(list, depth)
    for _, node in ipairs(list) do
      if node.children then
        ns.db.open[node.id] = open
        if depth < 1 then walk(node.children(), depth + 1) end
      end
    end
  end
  walk(ns.buildTree(), 0)
  ns.changed()
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

local ROW_HEIGHT, LIST_WIDTH, INDENT = 18, 620, 16
local WINDOW_HEIGHT, LIST_TOP, LIST_BOTTOM = 580, 104, 48
local ROWS_IN_VIEW = math.ceil((WINDOW_HEIGHT - LIST_TOP - LIST_BOTTOM) / ROW_HEIGHT) + 1
local COLUMNS = {   -- right edge of each number column
  { "Count", 330 }, { "Average", 393 }, { "Total Time", 462 }, { "% of Group", 532 }, { "% of Playtime", 616 },
}

-- The five number columns for a node.
function ns.cellsFor(node)
  if node.countOnly then return { tostring(node.n) } end
  if node.text or not node.t then return {} end
  return {
    node.n and tostring(node.n) or "",
    node.n and node.n > 0 and duration(node.t / (node.timed or node.n)) or "",
    duration(node.t),
    node.share and percent(node.t, node.share) or "",
    node.play and percent(node.t, math.max(node.play, node.t)) or "",
  }
end

local function addCells(parent, font)
  local cells = {}
  for i, column in ipairs(COLUMNS) do
    local cell = parent:CreateFontString(nil, "OVERLAY", font)
    cell:SetPoint("RIGHT", parent, "LEFT", column[2], 0)
    cell:SetJustifyH("RIGHT")
    cells[i] = cell
  end
  return cells
end

local function createRow()
  local row = CreateFrame("Button", nil, window.list)
  row:SetSize(LIST_WIDTH, ROW_HEIGHT)
  row.bar = row:CreateTexture(nil, "BACKGROUND")   -- the old quest log's selection glow
  row.bar:SetAllPoints()
  row.bar:SetTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight")
  row.bar:SetBlendMode("ADD")
  row.bar:SetVertexColor(0.5, 0.36, 0.06)
  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(13, 13)
  row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.name:SetJustifyH("LEFT")
  row.name:SetWordWrap(false)
  row.cells = addCells(row, "GameFontHighlightSmall")
  row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  row:SetScript("OnClick", function(self) click(self.node) end)
  return row
end

local function drawRow(row, node, depth)
  row.node = node
  row:EnableMouse((node.children or node.onClick) and true or false)
  row.bar:SetShown(node.section or false)

  local font = node.section and "GameFontNormal" or "GameFontHighlightSmall"
  row.name:SetFontObject(font)
  for _, cell in ipairs(row.cells) do cell:SetFontObject(font) end

  local x = 4 + depth * INDENT
  row.icon:SetShown((node.children or node.checked) and true or false)
  row.icon:SetPoint("LEFT", x, 0)
  if node.checked then
    row.icon:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
  elseif node.children then
    row.icon:SetTexture(isOpen(node.id) and "Interface\\Buttons\\UI-MinusButton-Up"
      or "Interface\\Buttons\\UI-PlusButton-Up")
  end

  -- Gold: sections. Pale gold: headings without numbers. Grey: notes.
  local color = node.section and "ffffd100" or node.text and "ff999999" or not (node.t or node.countOnly) and "ffe6cc80" or "ffffffff"
  row.name:SetText("|c" .. color .. (node.text or node.name) .. "|r")
  row.name:SetPoint("LEFT", x + 17, 0)
  local cellsStart = (node.n and 290) or (node.t and 395) or LIST_WIDTH
  row.name:SetWidth(cellsStart - x - 17)

  local cells = ns.cellsFor(node)
  for i, cell in ipairs(row.cells) do
    cell:SetText("|c" .. (node.section and "ffffd100" or "ffffffff") .. (cells[i] or "") .. "|r")
  end
  row:Show()
end

-- Draws the rows in view. There are only as many row frames as fit in the window;
-- they move along as it scrolls.
local function drawVisible()
  local first = math.floor(window.scroll:GetVerticalScroll() / ROW_HEIGHT)
  for i = 1, ROWS_IN_VIEW do
    local entry = window.entries[first + i]
    if entry then
      local row = window.rows[i] or createRow()
      window.rows[i] = row
      row:SetPoint("TOPLEFT", 0, -(first + i - 1) * ROW_HEIGHT)
      drawRow(row, entry.node, entry.depth)
    elseif window.rows[i] then
      window.rows[i]:Hide()
    end
  end
end

local lastDraw = 0

function ns.changed()
  if not (window and window:IsShown()) then return end
  lastDraw = GetTime()
  window.who:SetText(describe(viewedId()))
  window.entries = ns.visibleRows()
  window.headline:SetText(headline)
  window.list:SetHeight(#window.entries * ROW_HEIGHT)
  drawVisible()
end

-- A column title drawn like the tabs on the classic Who list.
local function createColumnTab(parent, text, left, right, justify)
  local tab = CreateFrame("Frame", nil, parent)
  tab:SetPoint("TOPLEFT", left, 0)
  tab:SetSize(right - left, 24)
  local function piece(from, to)
    local texture = tab:CreateTexture(nil, "BACKGROUND")
    texture:SetTexture("Interface\\FriendsFrame\\WhoFrame-ColumnTabs")
    texture:SetTexCoord(from, to, 0, 0.75)
    texture:SetHeight(24)
    return texture
  end
  local first, middle, last = piece(0, 0.078125), piece(0.078125, 0.90625), piece(0.90625, 0.96875)
  first:SetWidth(5)
  first:SetPoint("TOPLEFT")
  last:SetWidth(4)
  last:SetPoint("TOPRIGHT")
  middle:SetPoint("TOPLEFT", first, "TOPRIGHT")
  middle:SetPoint("TOPRIGHT", last, "TOPLEFT")
  local label = tab:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint(justify, justify == "LEFT" and 8 or -4, 0)
  label:SetText(text)
end

-- The metal track behind the classic scroll bar: top, stretched middle, bottom.
local function addScrollTrack(scroll)
  local function piece(left, right, top, bottom)
    local texture = scroll:CreateTexture(nil, "BACKGROUND")
    texture:SetTexture("Interface\\PaperDollInfoFrame\\UI-Character-ScrollBar")
    texture:SetTexCoord(left, right, top, bottom)
    texture:SetWidth(31)
    return texture
  end
  local top = piece(0, 0.484375, 0, 0.75)
  top:SetHeight(192)
  top:SetPoint("TOPLEFT", scroll, "TOPRIGHT", -2, 5)
  local bottom = piece(0.515625, 1, 0, 0.4140625)
  bottom:SetHeight(106)
  bottom:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", -2, -2)
  local middle = piece(0, 0.484375, 0.5, 0.75)
  middle:SetPoint("TOPLEFT", top, "BOTTOMLEFT")
  middle:SetPoint("BOTTOMLEFT", bottom, "TOPLEFT")
end

-- For changes that just happen while playing: redraws at most once a second, and
-- less often when so much is open that adding it up takes a while.
function ns.refresh()
  if not (window and window:IsShown()) then return end
  if GetTime() - lastDraw >= (#window.entries > 300 and 3 or 1) then ns.changed() end
end

local function createWindow()
  local f = CreateFrame("Frame", "TimeSinkWindow", UIParent, "BackdropTemplate")
  window = f
  f.rows, f.entries = {}, {}
  f:Hide()
  f:SetSize(LIST_WIDTH + 70, WINDOW_HEIGHT)
  f:SetPoint("CENTER")
  f:SetFrameStrata("HIGH")
  f:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
  })
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetScript("OnShow", function() playSound("IG_QUEST_LOG_OPEN") end)
  f:SetScript("OnHide", function() playSound("IG_QUEST_LOG_CLOSE") end)
  table.insert(UISpecialFrames, "TimeSinkWindow")   -- Escape closes it

  local plate = f:CreateTexture(nil, "ARTWORK")
  plate:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
  plate:SetSize(256, 64)
  plate:SetPoint("TOP", 0, 12)
  local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("TOP", plate, "TOP", 0, -14)
  title:SetText("TimeSink")
  f.who = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  f.who:SetPoint("TOPLEFT", 26, -39)
  f.headline = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  f.headline:SetPoint("TOPLEFT", f.who, "BOTTOMLEFT", 0, -4)
  local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)

  local function addButton(text, point, x, onClick)
    local button = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    button:SetSize(100, 22)
    button:SetPoint(point, x, 17)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
  end
  addButton("Expand All", "BOTTOMLEFT", 18, function() setAll(true) end)
  addButton("Collapse All", "BOTTOMLEFT", 120, function() setAll(false) end)
  addButton("Close", "BOTTOMRIGHT", -18, function() f:Hide() end)

  -- These apply to everything in the window, so they sit above it all.
  f.checks = {}
  local function addFilter(field, text, y)
    local check = CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
    check:SetSize(24, 24)
    check:SetPoint("TOPLEFT", 372, y)
    check:SetHitRectInsets(0, -245, 0, 0)   -- the label is clickable too
    check:SetChecked(ns.db[field] or false)
    check:SetScript("OnClick", function(self)
      playSound("IG_MAINMENU_OPTION_CHECKBOX_ON")
      ns.db[field] = self:GetChecked() and true or nil
      ns.forget()
      ns.changed()
    end)
    local label = check:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("LEFT", check, "RIGHT", 2, 1)
    label:SetText(text)
    f.checks[field] = check
  end
  addFilter("hideMaxLevel", "Filter Out Stats Collected at Max Level", -32)
  addFilter("hideGroup", "Filter Out Stats Collected in a Group", -52)

  -- Column titles stay put while the list scrolls. Each ends just past its numbers.
  local head = CreateFrame("Frame", nil, f)
  head:SetSize(LIST_WIDTH, 24)
  head:SetPoint("TOPLEFT", 20, -78)
  local left = 288
  createColumnTab(head, "Activity", 0, left, "LEFT")
  for _, column in ipairs(COLUMNS) do
    createColumnTab(head, column[1], left, column[2] + 4, "RIGHT")
    left = column[2] + 4
  end

  local scroll = CreateFrame("ScrollFrame", "TimeSinkWindowScroll", f, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 20, -LIST_TOP)
  scroll:SetPoint("BOTTOMRIGHT", -50, LIST_BOTTOM)
  addScrollTrack(scroll)
  scroll:HookScript("OnVerticalScroll", drawVisible)
  f.scroll = scroll
  f.list = CreateFrame("Frame", nil, scroll)
  f.list:SetSize(LIST_WIDTH, 1)
  scroll:SetScrollChild(f.list)
end

local function toggleWindow()
  if not window then createWindow() end
  window:SetShown(not window:IsShown())
  ns.changed()
end

---------------------------------------------------------------------------
-- /timesink and /ts
---------------------------------------------------------------------------

local function showLog()
  if #ns.recent == 0 then return ns.say("No casts since you logged in.") end
  for i, key in ipairs(ns.recent) do
    ns.say(string.format("%d. %s [spell %s]: %s", i, castName(key), key:match("^%d+"),
      ns.isQuest(key) and "|cff66ff66counted|r" or "|cff999999not counted|r"))
  end
  ns.say("Fix one with /timesink include <number> or /timesink ignore <number>.")
end

local function setRule(rule, number)
  local key = ns.recent[tonumber(number) or 0]
  if not key then return ns.say("Use a number from /timesink log.") end
  ns.db.rules[key] = rule
  ns.forget()
  ns.say(castName(key) .. (rule == "include" and " is now counted." or " is now ignored."))
  ns.changed()
end

local resetAsked
local function reset()
  if not (resetAsked and GetTime() - resetAsked < 15) then
    resetAsked = GetTime()
    return ns.say("This erases this character's stats. Type /timesink reset again within 15 seconds to confirm.")
  end
  resetAsked = nil
  ns.resetCharacter()
  ns.say("This character's stats were erased.")
end

SLASH_TIMESINK1 = "/timesink"
SLASH_TIMESINK2 = "/ts"
SlashCmdList.TIMESINK = function(input)
  if not ns.char then return end
  local cmd, arg = (input or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
  if cmd == "" then toggleWindow()
  elseif cmd == "log" then showLog()
  elseif cmd == "include" or cmd == "ignore" then setRule(cmd, arg)
  elseif cmd == "reset" then reset()
  else
    ns.say("/timesink or /ts - open or close your stats")
    ns.say("/timesink log - recent casts, and whether each one counts")
    ns.say("/timesink include <number>, /timesink ignore <number> - fix one from the log")
    ns.say("/timesink reset - erase this character's stats")
  end
end
