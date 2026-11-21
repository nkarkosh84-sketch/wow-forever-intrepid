-- Intrepid Manager: the guild's loot priorities as the Priorities tab shows them (ADDON-004 as proposed): the night the addon has
-- (game/Exchange's db.night, merged from the Raid Desk's copies), read only, grouped by encounter. Pure Lua 5.1 with no client calls.
--
-- Who sees what is one setting, PriorityView.AUDIENCE, because the maintainer has not decided it yet (decision 1 of the ADDON-004
-- issue). Change the one line below; PriorityView.access gives the tab and the notes to the window:
--   "everyone"        every guild member with the addon sees the priorities and the council notes, read only (the loot owner's
--                     choice of 2026-11-18, 2a; the same as an approved member sees on the Raid Desk)
--   "notes-officers"  everyone sees the priorities; the council notes only Officer Alt and higher
--   "officers"        only Officer Alt and higher see the tab
--
--   local access = ns.PriorityView.access(isOfficer)          -- { see = true, notes = true }
--   local view = ns.PriorityView.build(night, { notes = access.notes, me = "Jorren Ashvale" })
--   view.groups = { { title = "Grimtooth the Test Boss", items = { item, ... } }, ... }
--     item = { id, item, itemId, note (nil when notes do not show or there is none), mine (the player is on it), awarded,
--              next (the place of the first line not received and no finished note: the Raid Desk's "TOP PICK" or "NEXT UP"),
--              lines = { { n, kind ("player", "name" or "note"), text, class, awarded, done, me }, ... } }
--     Every line has its place, notes too, as the Raid Desk numbers them; `awarded` is the Raid Desk's RECEIVED.
--   view.count (priorities in the night), view.mine (how many have the player on them)
--   ns.PriorityView.headline(night, now)                       -- "Copied 2 hours ago: 87 priorities." or the empty line

local _, ns = ...

local PriorityView = {}
ns.PriorityView = PriorityView

PriorityView.AUDIENCE = "everyone"
PriorityView.AUDIENCES = { everyone = true, ["notes-officers"] = true, officers = true }

PriorityView.EMPTY = "No priorities in the addon yet."
PriorityView.OTHER = "Other"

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

-- The groups in the order of the night's bosses (the Raid Desk's drop tables), then the encounters no boss names, A to Z, and last
-- the priorities with no encounter.
local function groupOrder(night)
  local byNpc, byName = {}, {}
  for index, boss in ipairs(night.bosses or {}) do
    if type(boss) == "table" then
      if boss.npcId ~= nil and byNpc[boss.npcId] == nil then byNpc[boss.npcId] = index end
      if type(boss.name) == "string" and byName[lower(boss.name)] == nil then byName[lower(boss.name)] = index end
    end
  end
  return function(priority)
    local a = priority.npcId ~= nil and byNpc[priority.npcId] or nil
    local b = byName[lower(priority.encounter)]
    if a and b then return math.min(a, b) end
    return a or b
  end
end

function PriorityView.build(night, options)
  options = options or {}
  local view = { groups = {}, count = 0, mine = 0 }
  if type(night) ~= "table" then return view end
  local normalize = ns.Names and ns.Names.normalize or function(name) return name end
  local me = options.me and normalize(options.me) or nil
  local byK = {}
  for _, p in ipairs(night.roster or {}) do
    if type(p) == "table" and p.k ~= nil then byK[p.k] = p end
  end
  local rankOf = groupOrder(night)
  local groups, byTitle = {}, {}
  for _, priority in ipairs(night.priorities or {}) do
    if type(priority) == "table" then
      local item = {
        id = priority.id, item = tostring(priority.item), itemId = priority.itemId, lines = {}, mine = false, awarded = 0,
        note = options.notes and not blank(priority.note) and priority.note or nil,
      }
      for n, line in ipairs(priority.lines or {}) do
        local row = { n = n, awarded = line.awarded == true or nil, done = line.done == true or nil }
        if line.k ~= nil then
          local p = byK[line.k]
          row.kind = "player"
          row.text = p and fullName(p) or "?"
          row.class = p and p.class or nil
        elseif line.name ~= nil then
          row.kind, row.text = "name", tostring(line.name)
        else
          row.kind, row.text = "note", tostring(line.text)
        end
        if row.kind ~= "note" and me and normalize(row.text) == me then
          row.me = true
          if not row.awarded then item.mine = true end
        end
        if row.awarded then item.awarded = item.awarded + 1 end
        if item.next == nil and not row.awarded and not row.done then item.next = n end
        item.lines[#item.lines + 1] = row
      end
      local title = blank(priority.encounter) and PriorityView.OTHER or priority.encounter
      local group = byTitle[title]
      if not group then
        group = { title = title, items = {}, rank = rankOf(priority), none = blank(priority.encounter) }
        byTitle[title] = group
        groups[#groups + 1] = group
      elseif group.rank == nil then
        group.rank = rankOf(priority)
      end
      group.items[#group.items + 1] = item
      view.count = view.count + 1
      if item.mine then view.mine = view.mine + 1 end
    end
  end
  table.sort(groups, function(a, b)
    if a.none ~= b.none then return not a.none end
    if (a.rank ~= nil) ~= (b.rank ~= nil) then return a.rank ~= nil end
    if a.rank and b.rank and a.rank ~= b.rank then return a.rank < b.rank end
    return lower(a.title) < lower(b.title)
  end)
  for _, group in ipairs(groups) do
    table.sort(group.items, function(a, b)
      if lower(a.item) ~= lower(b.item) then return lower(a.item) < lower(b.item) end
      return tostring(a.id) < tostring(b.id)
    end)
    group.rank, group.none = nil, nil
  end
  view.groups = groups
  return view
end

-- The line above the lists: when the newest copy was made and how many priorities the addon has.
function PriorityView.headline(night, now)
  if type(night) ~= "table" or type(night.priorities) ~= "table" or #night.priorities == 0 then return PriorityView.EMPTY end
  local n = #night.priorities
  local count = string.format("%.0f", n) .. (n == 1 and " priority" or " priorities")
  if type(night.at) ~= "number" or not (ns.Night and ns.Night.ago) then return count .. "." end
  return "Copied " .. ns.Night.ago(math.max(0, now - night.at)) .. ": " .. count .. "."
end
