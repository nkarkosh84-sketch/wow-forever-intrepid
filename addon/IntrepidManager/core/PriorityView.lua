-- Intrepid Manager: the guild's loot priorities as the Priorities tab shows them (ADDON-004 as proposed): the night the addon has
-- (game/Exchange's db.night, merged from the Raid Desk's copies), read only. Pure Lua 5.1 with no client calls.
--
-- Who sees what is one setting, PriorityView.AUDIENCE, because the maintainer has not decided it yet (decision 1 of the ADDON-004
-- issue). Change the one line below; PriorityView.access gives the tab and the notes to the window:
--   "everyone"        every guild member with the addon sees the priorities and the council notes, read only (the loot owner's
--                     choice of 2026-11-18, 2a; the same as an approved member sees on the Raid Desk)
--   "notes-officers"  everyone sees the priorities; the council notes only Officer Alt and higher
--   "officers"        only Officer Alt and higher see the tab
--
--   local access = ns.PriorityView.access(isOfficer)          -- { see = true, notes = true }
--   ns.PriorityView.headline(night, now)                       -- "Copied 2 hours ago: 87 priorities." or the empty line
--
-- The list (the loot owner's decisions of 2026-11-30): a zone dropdown, zone and boss headings that open and close, item rows
-- with the item's icon, and two checkboxes. The window paints what these give it:
--
--   local prefs = ns.PriorityView.prefs(IntrepidManagerDB.settings)  -- the saved choices (settings.priorities), made valid
--   local view = ns.PriorityView.rows(night, { notes = access.notes, me = "Jorren Ashvale", year = 2026 },
--     { zone = prefs.zone, mine = prefs.mine, hide = prefs.hide, collapsed = cs.saved, during = cs.during, openAll = scope ~= "" })
--   view.zones   the dropdown: { { title = "All zones" }, { id = 991, key = "991", title = "Hollow Test Barrow", count }, ...,
--                { id = "none", key = "none", title = "No zone", count } }: All zones first (no id), the zones A to Z by name
--                (the copy's, else the zone part of its encounters, else "Zone 991": see Zones below), No zone last and only when
--                a priority has no zone
--   view.zone    the zone shown: the one asked for, or nil (All zones) when the night has no such zone
--   view.rows    in order: headings { kind = "zone" or "boss", key, title, count (items shown under it), closed, level } and items
--                (the fields of an item below, with kind = "item" and level); a closed heading hides what is under it
--   view.items   every item shown (the checkboxes applied, the headings not), in the same order: for the item picked on the right
--   view.collapseKeys / view.expandKeys / view.allClosed / view.noneClosed   Collapse all and Expand all (as on the Raid Desk:
--                Collapse all closes every boss, so the zones stay open and list their bosses; Expand all opens everything)
--   view.count (priorities in the night), view.mine (how many have the player on them), view.inZone (priorities in the zone
--                shown), view.shown (#view.items), view.empty (nil, or why nothing shows: "mine" or "hide")
--   item = { id, item, itemId, zone (its zone: an id or "none"), boss (the heading it is under), note (nil when notes do not show
--            or there is none), mine (the player is on it and has not received it), awarded, complete, unassigned,
--            next (the place of the first line not received and no finished note: the Raid Desk's "TOP PICK" or "NEXT UP"),
--            lines = { { n, kind ("player", "name" or "note"), text, class, awarded, awardedAt, done, me, tag, tagKind }, ... } }
--     Every line has its place, notes too, as the Raid Desk numbers them; `awarded` is the Raid Desk's RECEIVED, and awardedAt the
--     date the copy gives it (spec draft 8; only a day on the calendar, "2026-11-28"). tag is the line's label as the Raid Desk's
--     PriorityList gives it (PriorityView.tag), with the date added in the addon (the loot owner's decision 1a of 2026-11-30;
--     the Raid Desk's list shows RECEIVED without one): "RECEIVED Nov 28" (the year only when it is not options.year:
--     "RECEIVED Nov 28, 2025"; with no date, "RECEIVED"), "DONE", "TOP PICK" or "NEXT UP", or nil; tagKind "received", "done" or
--     "next". Every text comes from the Raid Desk: the window cuts it and doubles each "|" (kit.fitAround).

local _, ns = ...

local PriorityView = {}
ns.PriorityView = PriorityView

PriorityView.AUDIENCE = "everyone"
PriorityView.AUDIENCES = { everyone = true, ["notes-officers"] = true, officers = true }

PriorityView.EMPTY = "No priorities in the addon yet."
PriorityView.OTHER = "Other"
PriorityView.ALL_ZONES = "All zones"
PriorityView.NO_ZONE = "none" -- the zone of a priority with none (the dropdown's id and the keys)
PriorityView.NO_ZONE_TITLE = "No zone"
PriorityView.COLLAPSED_MAX = 300 -- closed headings kept in the saved variables, the oldest dropped first (as on the Raid Desk)
PriorityView.MINE = "mine" -- the collapse scope while Only mine is on
-- The tags of a line, as the Raid Desk's PriorityList shows them.
PriorityView.RECEIVED, PriorityView.DONE, PriorityView.TOP_PICK, PriorityView.NEXT_UP = "RECEIVED", "DONE", "TOP PICK", "NEXT UP"

local MIDDOT = "\194\183" -- the Raid Desk writes an encounter as "<zone> \194\183 <boss>"
-- The longest key kept, in bytes: "b:", a zoneId, "|" and an encounter of up to 120 characters of up to 4 bytes each (the Raid Desk
-- keeps 400 of its UTF-16 units; Lua counts bytes).
local KEY_MAX = 600

-- What a player sees: the tab (see) and the council notes (notes). officer: their guild rank is Officer Alt or higher.
-- audience: one of PriorityView.AUDIENCES (default PriorityView.AUDIENCE); an unknown one shows the least.
function PriorityView.access(officer, audience)
  audience = audience or PriorityView.AUDIENCE
  officer = officer == true
  if audience == "everyone" then return { see = true, notes = true } end
  if audience == "notes-officers" then return { see = true, notes = officer } end
  return { see = officer, notes = officer }
end

local function blank(text) return type(text) ~= "string" or string.find(text, "^ *$") ~= nil end

local function fullName(p)
  if not blank(p.surname) then return p.name .. " " .. p.surname end
  return p.name
end

local function lower(text) return string.lower(tostring(text or "")) end

local function isGameId(value)
  return type(value) == "number" and value >= 1 and value <= 100000000 and value == math.floor(value)
end

-- A text as it is compared: no spaces around it, runs of spaces as one, ASCII letters in lower case.
local function key(text)
  if type(text) ~= "string" then return "" end
  local trimmed = string.match(text, "^%s*(.-)%s*$")
  return string.lower((string.gsub(trimmed, "%s+", " ")))
end

local function trim(text) return (string.match(text, "^%s*(.-)%s*$")) end

-- An encounter as the Raid Desk writes it, "<zone> \194\183 <boss>", in its two parts; one without the dot is a boss only.
local function splitEncounter(encounter)
  if type(encounter) ~= "string" then return "", "" end
  local at = string.find(encounter, MIDDOT, 1, true)
  if not at then return "", trim(encounter) end
  return trim(string.sub(encounter, 1, at - 1)), trim(string.sub(encounter, at + #MIDDOT))
end

-- What the list needs of the night once: the roster by k, the player's name as it is compared, and the year of today.
local function context(night, options)
  local normalize = ns.Names and ns.Names.normalize or function(name) return name end
  local byK = {}
  for _, p in ipairs(night.roster or {}) do
    if type(p) == "table" and p.k ~= nil then byK[p.k] = p end
  end
  return { byK = byK, normalize = normalize, me = options.me and normalize(options.me) or nil, notes = options.notes,
    year = options.year }
end

-- Received dates (spec draft 8, the loot owner's decisions 1a and 2a of 2026-11-30) --------------------------------------------

local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local DAYS_IN = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

-- The year, month and day of "2026-11-28", or nil when the text is not a day on the calendar (the rule of Check.isCalendarDate:
-- month 01 to 12, day 01 to the month's last, February 29 only in a leap year). Pure Lua on the text: no clock.
local function calendarDay(text)
  if type(text) ~= "string" then return nil end
  local year, month, day = string.match(text, "^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not year then return nil end
  year, month, day = tonumber(year), tonumber(month), tonumber(day)
  if month < 1 or month > 12 or day < 1 then return nil end
  local last = DAYS_IN[month]
  if month == 2 and year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0) then last = 29 end
  if day > last then return nil end
  return year, month, day
end

-- "Nov 28" for "2026-11-28" when `year` (today's) is 2026, "Nov 28, 2025" for "2025-11-28" (the year only when it is not today's,
-- as the Raid Desk's Recently recorded dates an award's night, src/features/loot/RecentAwardsModal.tsx; with no year given, always).
-- nil for a text that is not a day on the calendar.
function PriorityView.receivedDate(text, year)
  local y, m, d = calendarDay(text)
  if not y then return nil end
  local short = MONTHS[m] .. " " .. string.format("%.0f", d)
  if y == year then return short end
  return short .. ", " .. string.format("%.0f", y)
end

-- A line's tag, as the Raid Desk's PriorityList labels it (src/features/loot/PriorityList.tsx): a note finished is DONE and the next
-- open note NEXT UP; a player or name line received is RECEIVED; the next open line is TOP PICK when it is the first line, else
-- NEXT UP. The date after RECEIVED, when the line has one, is the addon's own (the loot owner's decision 1a of 2026-11-30): the
-- Raid Desk's list shows RECEIVED without a date (it shows an award's date in Fix receipt and in the leaders' "Last awarded").
-- row: a line of itemOf; nextAt: the item's next; year: today's. Returns the text and its kind ("received", "done" or "next"), or nil.
function PriorityView.tag(row, nextAt, year)
  if row.kind == "note" then
    if row.done then return PriorityView.DONE, "done" end
    if row.n == nextAt then return PriorityView.NEXT_UP, "next" end
    return nil
  end
  if row.awarded then
    local date = PriorityView.receivedDate(row.awardedAt, year)
    return date and (PriorityView.RECEIVED .. " " .. date) or PriorityView.RECEIVED, "received"
  end
  if row.n == nextAt then return row.n == 1 and PriorityView.TOP_PICK or PriorityView.NEXT_UP, "next" end
  return nil
end

-- One priority as the window shows it (the fields of `item` above, without zone and boss).
local function itemOf(priority, ctx)
  local item = {
    id = priority.id, item = tostring(priority.item), itemId = priority.itemId, lines = {}, mine = false, awarded = 0,
    note = ctx.notes and not blank(priority.note) and priority.note or nil,
  }
  for n, line in ipairs(type(priority.lines) == "table" and priority.lines or {}) do
    local row = { n = n, awarded = line.awarded == true or nil, done = line.done == true or nil }
    if line.k ~= nil then
      local p = ctx.byK[line.k]
      row.kind = "player"
      row.text = p and fullName(p) or "?"
      row.class = p and p.class or nil
    elseif line.name ~= nil then
      row.kind, row.text = "name", tostring(line.name)
    else
      row.kind, row.text = "note", tostring(line.text)
    end
    if row.kind ~= "note" and ctx.me and ctx.normalize(row.text) == ctx.me then
      row.me = true
      if not row.awarded then item.mine = true end
    end
    if row.awarded then
      item.awarded = item.awarded + 1
      if row.kind ~= "note" and calendarDay(line.awardedAt) then row.awardedAt = line.awardedAt end
    end
    if item.next == nil and not row.awarded and not row.done then item.next = n end
    item.lines[#item.lines + 1] = row
  end
  for _, row in ipairs(item.lines) do row.tag, row.tagKind = PriorityView.tag(row, item.next, ctx.year) end
  return item
end

local function byItemName(a, b)
  if lower(a.item) ~= lower(b.item) then return lower(a.item) < lower(b.item) end
  return tostring(a.id) < tostring(b.id)
end

-- The line above the lists: when the newest copy was made and how many priorities the addon has.
function PriorityView.headline(night, now)
  if type(night) ~= "table" or type(night.priorities) ~= "table" or #night.priorities == 0 then return PriorityView.EMPTY end
  local n = #night.priorities
  local count = string.format("%.0f", n) .. (n == 1 and " priority" or " priorities")
  if type(night.at) ~= "number" or not (ns.Night and ns.Night.ago) then return count .. "." end
  return "Copied " .. ns.Night.ago(math.max(0, now - night.at)) .. ": " .. count .. "."
end

-- Zones ----------------------------------------------------------------------------------------------------------------------
--
-- A priority's zone is its zoneId; when it has none, the zoneId of the night's boss with the same npcId; else the zone of the
-- night's bosses named as its encounter (the whole text, or the boss after the Raid Desk's dot), when all of them are in one zone;
-- else no zone (PriorityView.NO_ZONE). A zone's name comes from the copy (the night's `zones`, spec draft 7), which always wins;
-- else from the zone part of its priorities' encounters ("<zone> . <boss>", as the Raid Desk writes them): the one most of the
-- priorities in that zone say (compared as key() compares; on a tie the first A to Z that way), shown as the first of them in
-- the night wrote it. Every priority of the night counts, whatever the checkboxes or the zone picked, so a name never changes
-- with them. Else "Zone <id>". The dropdown and the list take the names from one call with the same resolver.

local function zoneResolver(night)
  local byNpc, byName = {}, {}
  for _, boss in ipairs(type(night.bosses) == "table" and night.bosses or {}) do
    if type(boss) == "table" and isGameId(boss.zoneId) then
      if boss.npcId ~= nil and byNpc[boss.npcId] == nil then byNpc[boss.npcId] = boss.zoneId end
      local name = key(boss.name)
      if name ~= "" then
        if byName[name] == nil then
          byName[name] = boss.zoneId
        elseif byName[name] ~= boss.zoneId then
          byName[name] = false -- two zones have a boss of that name: it says nothing
        end
      end
    end
  end
  return function(priority)
    if isGameId(priority.zoneId) then return priority.zoneId end
    if priority.npcId ~= nil and byNpc[priority.npcId] then return byNpc[priority.npcId] end
    local whole = key(priority.encounter)
    local zone = whole ~= "" and byName[whole] or nil
    if not zone then
      local _, boss = splitEncounter(priority.encounter)
      boss = key(boss)
      if boss ~= "" and boss ~= whole then zone = byName[boss] end
    end
    return zone or PriorityView.NO_ZONE
  end
end

-- The names of the night's zones by zoneId (a zone with none is not in it). zoneOf: zoneResolver(night).
local function zoneNames(night, zoneOf)
  local names = {}
  for _, z in ipairs(type(night.zones) == "table" and night.zones or {}) do
    if type(z) == "table" and isGameId(z.zoneId) and not blank(z.name) and names[z.zoneId] == nil then names[z.zoneId] = z.name end
  end
  -- the zones the copy does not name: what their priorities' encounters say, { [zone] = { [key] = { n, text } } }
  local said = {}
  for _, priority in ipairs(type(night.priorities) == "table" and night.priorities or {}) do
    if type(priority) == "table" then
      local zone = zoneOf(priority)
      local zonePart = splitEncounter(priority.encounter)
      local k = key(zonePart)
      if zone ~= PriorityView.NO_ZONE and names[zone] == nil and k ~= "" then
        local parts = said[zone] or {}
        said[zone] = parts
        parts[k] = parts[k] or { n = 0, text = zonePart }
        parts[k].n = parts[k].n + 1
      end
    end
  end
  for zone, parts in pairs(said) do
    local bestKey, best
    for k, part in pairs(parts) do
      if best == nil or part.n > best.n or (part.n == best.n and k < bestKey) then bestKey, best = k, part end
    end
    names[zone] = best.text
  end
  return names
end

local function zoneTitle(zone, names)
  if zone == PriorityView.NO_ZONE then return PriorityView.NO_ZONE_TITLE end
  return names[zone] or ("Zone " .. string.format("%.0f", zone))
end

-- A to Z by title, then by id; no zone last.
local function zoneBefore(a, b)
  if (a.id == PriorityView.NO_ZONE) ~= (b.id == PriorityView.NO_ZONE) then return b.id == PriorityView.NO_ZONE end
  if lower(a.title) ~= lower(b.title) then return lower(a.title) < lower(b.title) end
  return tostring(a.id) < tostring(b.id)
end

-- The zones of the night, each with how many priorities are in it, in the dropdown's order (without All zones).
local function zoneList(night, zoneOf, names)
  local list, seen = {}, {}
  for _, priority in ipairs(type(night.priorities) == "table" and night.priorities or {}) do
    if type(priority) == "table" then
      local zone = zoneOf(priority)
      if not seen[zone] then
        seen[zone] = { id = zone, key = tostring(zone), title = zoneTitle(zone, names), count = 0 }
        list[#list + 1] = seen[zone]
      end
      seen[zone].count = seen[zone].count + 1
    end
  end
  table.sort(list, zoneBefore)
  return list
end

-- The dropdown: All zones first, then every zone with a priority A to Z by name, then No zone (only when a priority has none).
-- Each entry: { id (nil for All zones, a zoneId, or "none"), key, title, count }.
local function dropdown(night, zoneOf, names)
  local out = { { title = PriorityView.ALL_ZONES, key = "all" } }
  for _, zone in ipairs(zoneList(night, zoneOf, names)) do out[#out + 1] = zone end
  return out
end

function PriorityView.zones(night)
  if type(night) ~= "table" then return dropdown({}, nil, {}) end
  local zoneOf = zoneResolver(night)
  return dropdown(night, zoneOf, zoneNames(night, zoneOf))
end

local function chosen(zones, zone)
  if zone == nil then return nil end
  for _, entry in ipairs(zones) do
    if entry.id ~= nil and entry.id == zone then return zone end
  end
  return nil
end

-- The zone to show for a saved choice: the choice when the night has that zone, else nil (All zones).
function PriorityView.zoneChoice(night, zone) return chosen(PriorityView.zones(night), zone) end

-- The rules of the checkboxes -------------------------------------------------------------------------------------------------
--
-- Hide completed & unassigned (the Raid Desk's Loot priorities toolbar, src/features/loot/filters.ts): an item nobody is listed
-- for (no lines) is unassigned; an item is complete when it has a line and none is open (the Raid Desk's listingProgress
-- complete: every player or name line received, every note finished). On the night's lines: a player or name line is received
-- when it is `awarded`, a note is finished when it is `done`. A list that holds only an open note is neither, so its item stays.
-- Only mine: the items the player is on and has not received.

-- Whether an item (itemOf's answer) has no lines, and whether it is complete.
function PriorityView.progress(item)
  local lines = type(item) == "table" and item.lines or {}
  if #lines == 0 then return { unassigned = true, complete = false } end
  for _, line in ipairs(lines) do
    if line.kind == "note" then
      if not line.done then return { unassigned = false, complete = false } end
    elseif not line.awarded then
      return { unassigned = false, complete = false }
    end
  end
  return { unassigned = false, complete = true }
end

-- Whether an item shows with the checkboxes (state.mine, state.hide) as they are.
function PriorityView.shows(item, state)
  state = state or {}
  if state.mine and not item.mine then return false end
  if state.hide and (item.unassigned or item.complete) then return false end
  return true
end

-- Headings that open and close (collapse keys) --------------------------------------------------------------------------------
--
-- Keys as on the Raid Desk (src/features/loot/collapse.ts): "z:" and the zone for a zone, "b:" with the zone, "|" and the boss as
-- it is compared for a boss under that zone. A heading is open unless its key is in the list. The list in the saved variables is
-- oldest first and keeps the newest PriorityView.COLLAPSED_MAX keys.
--
-- The collapse scope (the Raid Desk's collapseScope): Only mine acts as the Raid Desk's player filter. While it is on, every
-- heading starts open, so every item of the player's shows; what is closed meanwhile lasts until it is turned off, and the saved
-- choice comes back then. The zone dropdown and Hide completed & unassigned are ways of looking at the list, not searches: they
-- keep the saved choice. The state is the Raid Desk's CollapseState: { saved = <the saved list>, scope = "" or "mine",
-- during = <the keys closed while Only mine is on, in memory only> }.

function PriorityView.zoneKey(zone) return "z:" .. tostring(zone) end
function PriorityView.bossKey(zone, boss) return "b:" .. tostring(zone) .. "|" .. key(boss) end

-- The saved list, made valid: keys only (text from "z:" or "b:", at most KEY_MAX bytes), each once (where it first is), the
-- newest COLLAPSED_MAX.
function PriorityView.readCollapsed(value)
  local keys, seen = {}, {}
  if type(value) ~= "table" then return keys end
  for _, k in ipairs(value) do
    if type(k) == "string" and #k <= KEY_MAX and string.find(k, "^[zb]:") and not seen[k] then
      seen[k] = true
      keys[#keys + 1] = k
    end
  end
  while #keys > PriorityView.COLLAPSED_MAX do table.remove(keys, 1) end
  return keys
end

-- The list with `keys` closed (added newest last) or opened (taken out), keeping the newest COLLAPSED_MAX. Never changes `list`.
function PriorityView.withCollapsed(list, keys, closed)
  local changed, out = {}, {}
  for _, k in ipairs(keys or {}) do changed[k] = true end
  for _, k in ipairs(type(list) == "table" and list or {}) do
    if not changed[k] then out[#out + 1] = k end
  end
  if closed then
    local added = {}
    for _, k in ipairs(keys or {}) do
      if not added[k] then
        added[k] = true
        out[#out + 1] = k
      end
    end
  end
  while #out > PriorityView.COLLAPSED_MAX do table.remove(out, 1) end
  return out
end

-- The scope of the list: "mine" while Only mine is on, else "".
function PriorityView.collapseScope(mine) return mine and PriorityView.MINE or "" end

-- The keys closed in the list as it is looked at now (`scope`).
function PriorityView.closedIn(state, scope)
  if scope ~= "" then return state.scope == scope and (state.during or {}) or {} end
  return state.saved or {}
end

-- The state once the list is looked at in `scope`: unchanged when it already is, else with nothing closed for that scope.
function PriorityView.enteringScope(state, scope)
  if state.scope == scope then return state end
  return { saved = state.saved or {}, scope = scope, during = {} }
end

-- The state with `keys` closed (or opened) in `scope`: in the saved list with no scope, only in `during` while Only mine is on.
function PriorityView.closingIn(state, scope, keys, closed)
  if scope == "" then
    return { saved = PriorityView.withCollapsed(state.saved, keys, closed), scope = state.scope or "", during = state.during or {} }
  end
  return { saved = state.saved or {}, scope = scope, during = PriorityView.withCollapsed(PriorityView.closedIn(state, scope), keys, closed) }
end

local function asSet(keys)
  local set = {}
  if type(keys) ~= "table" then return set end
  for name, value in pairs(keys) do
    if type(name) == "number" and type(value) == "string" then set[value] = true end
    if type(name) == "string" and value == true then set[name] = true end
  end
  return set
end

-- The list --------------------------------------------------------------------------------------------------------------------

-- A boss heading's title: the encounter, without the zone's name in front when the Raid Desk wrote "<zone> . <boss>" and that is
-- the name of the zone it is under, from the copy or from the encounters (so the heading does not say the zone twice); the whole
-- encounter under No zone or under a zone of another name; Other when there is no encounter.
local function bossTitle(priority, zoneName)
  if blank(priority.encounter) then return PriorityView.OTHER end
  local zonePart, boss = splitEncounter(priority.encounter)
  if zonePart ~= "" and zoneName ~= nil and key(zonePart) == key(zoneName) then
    return boss ~= "" and boss or PriorityView.OTHER
  end
  return trim(priority.encounter)
end

-- The bosses of the night by npcId and by name, for the order of the boss headings.
local function bossRanks(night)
  local byNpc, byName = {}, {}
  for index, boss in ipairs(type(night.bosses) == "table" and night.bosses or {}) do
    if type(boss) == "table" then
      if boss.npcId ~= nil and byNpc[boss.npcId] == nil then byNpc[boss.npcId] = index end
      local name = key(boss.name)
      if name ~= "" and byName[name] == nil then byName[name] = index end
    end
  end
  return function(priority, title)
    local best
    for _, rank in ipairs({ priority.npcId ~= nil and byNpc[priority.npcId] or false, byName[key(title)] or false,
      byName[key(priority.encounter)] or false }) do
      if rank and (best == nil or rank < best) then best = rank end
    end
    return best
  end
end

-- The bosses in the order of the night's bosses, then the ones no boss names A to Z, then Other.
local function bossBefore(a, b)
  if a.other ~= b.other then return not a.other end
  if (a.rank ~= nil) ~= (b.rank ~= nil) then return a.rank ~= nil end
  if a.rank and b.rank and a.rank ~= b.rank then return a.rank < b.rank end
  if lower(a.title) ~= lower(b.title) then return lower(a.title) < lower(b.title) end
  return a.key < b.key
end

-- The list as the window shows it (see the top of this file). options: { notes (the council notes show), me (the player's full
-- name), year (today's year, for the received dates; nil: every date shows its year) }. state: { zone (an id, "none", or nil for
-- All zones), mine, hide, collapsed (the saved keys: a list or a set), during (the keys closed while Only mine is on), openAll
-- (Only mine is on: then `during` applies instead of `collapsed`) }.
function PriorityView.rows(night, options, state)
  options, state = options or {}, state or {}
  local view = {
    zones = PriorityView.zones(nil), rows = {}, items = {}, collapseKeys = {}, expandKeys = {}, allClosed = false,
    noneClosed = true, count = 0, mine = 0, inZone = 0, shown = 0,
  }
  if type(night) ~= "table" then return view end
  local ctx = context(night, options)
  local zoneOf, rankOf = zoneResolver(night), bossRanks(night)
  local names = zoneNames(night, zoneOf)
  view.zones = dropdown(night, zoneOf, names)
  view.zone = chosen(view.zones, state.zone)
  local closed
  if state.openAll then closed = asSet(state.during) else closed = asSet(state.collapsed) end
  view.allClosed = true

  -- The items of the zone shown that pass the checkboxes, under their zone and boss.
  local zones, zoneById = {}, {}
  for _, priority in ipairs(type(night.priorities) == "table" and night.priorities or {}) do
    if type(priority) == "table" then
      local item = itemOf(priority, ctx)
      local progress = PriorityView.progress(item)
      item.unassigned, item.complete = progress.unassigned, progress.complete
      item.zone = zoneOf(priority)
      view.count = view.count + 1
      if item.mine then view.mine = view.mine + 1 end
      if view.zone == nil or view.zone == item.zone then
        view.inZone = view.inZone + 1
        if PriorityView.shows(item, state) then
          local zone = zoneById[item.zone]
          if not zone then
            zone = { id = item.zone, key = PriorityView.zoneKey(item.zone), title = zoneTitle(item.zone, names), bosses = {}, byKey = {}, count = 0 }
            zoneById[item.zone] = zone
            zones[#zones + 1] = zone
          end
          item.boss = bossTitle(priority, names[item.zone])
          local bossKey = PriorityView.bossKey(item.zone, item.boss)
          local boss = zone.byKey[bossKey]
          if not boss then
            boss = { key = bossKey, title = item.boss, items = {}, other = item.boss == PriorityView.OTHER }
            zone.byKey[bossKey] = boss
            zone.bosses[#zone.bosses + 1] = boss
          end
          local rank = rankOf(priority, item.boss)
          if rank and (boss.rank == nil or rank < boss.rank) then boss.rank = rank end
          boss.items[#boss.items + 1] = item
          zone.count = zone.count + 1
        end
      end
    end
  end
  table.sort(zones, zoneBefore)

  local all = view.zone == nil
  local function heading(kind, entry, level)
    local row = { kind = kind, key = entry.key, title = entry.title, count = entry.count or #entry.items, closed = closed[entry.key] == true,
      level = level }
    view.rows[#view.rows + 1] = row
    view.expandKeys[#view.expandKeys + 1] = entry.key
    if row.closed then view.noneClosed = false end
    if kind == "boss" then
      view.collapseKeys[#view.collapseKeys + 1] = entry.key
      if not row.closed then view.allClosed = false end
    end
    return row
  end
  for _, zone in ipairs(zones) do
    table.sort(zone.bosses, bossBefore)
    local zoneClosed = false
    if all then zoneClosed = heading("zone", zone, 0).closed end
    for _, boss in ipairs(zone.bosses) do
      table.sort(boss.items, byItemName)
      -- (a boss under a closed zone is not on screen, but Collapse all and Expand all still act on it, as on the Raid Desk)
      local bossRow
      if zoneClosed then
        view.expandKeys[#view.expandKeys + 1] = boss.key
        view.collapseKeys[#view.collapseKeys + 1] = boss.key
        if closed[boss.key] then view.noneClosed = false else view.allClosed = false end
      else
        bossRow = heading("boss", boss, all and 1 or 0)
      end
      for _, item in ipairs(boss.items) do
        item.kind, item.level = "item", all and 2 or 1
        view.items[#view.items + 1] = item
        if bossRow and not bossRow.closed then view.rows[#view.rows + 1] = item end
      end
    end
  end
  view.shown = #view.items
  if #view.collapseKeys == 0 then view.allClosed = false end
  if view.shown == 0 and view.inZone > 0 then
    view.empty = state.mine and "mine" or (state.hide and "hide" or nil)
  end
  return view
end

-- Saved choices (IntrepidManagerDB.settings.priorities) ----------------------------------------------------------------------
--
-- { zone = <a zoneId or "none"; nil: All zones>, collapsed = { <closed heading keys, oldest first> }, mine = true or nil,
--   hide = true or nil }. Per account, as the Raid Desk keeps its choices per browser. An install from before 0.0.44 has no such
-- table: it starts with All zones, every heading open and both checkboxes off.

-- The saved choices in `settings` (IntrepidManagerDB.settings), made valid in place and returned: a missing or wrong table becomes
-- the defaults, a wrong zone is All zones, the closed keys are read as readCollapsed reads them, and the checkboxes are true or nil.
function PriorityView.prefs(settings)
  if type(settings) ~= "table" then return { collapsed = {} } end
  local prefs = settings.priorities
  if type(prefs) ~= "table" then
    prefs = {}
    settings.priorities = prefs
  end
  if not (isGameId(prefs.zone) or prefs.zone == PriorityView.NO_ZONE) then prefs.zone = nil end
  prefs.collapsed = PriorityView.readCollapsed(prefs.collapsed)
  prefs.mine = prefs.mine == true or nil
  prefs.hide = prefs.hide == true or nil
  for name in pairs(prefs) do
    if name ~= "zone" and name ~= "collapsed" and name ~= "mine" and name ~= "hide" then prefs[name] = nil end
  end
  return prefs
end
