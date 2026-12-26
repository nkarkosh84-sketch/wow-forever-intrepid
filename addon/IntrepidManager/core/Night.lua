-- The content of a night string (docs/spec/exchange-v0.md, sections 2, 4 and 5): what the addon checks after the
-- envelope has been read, and what it tells the loot master before Import. Pure Lua 5.1 with no client calls.
--
-- Night.read(text)                   Envelope.read plus Night.check: "read the string, check the rows" in one call
-- Night.check(model)                 the content checks on a decoded payload (Envelope.read's `model`)
-- Night.summary(result, now, today)  the facts and the line shown before Import (spec 5.3, step 3)
-- Night.ago(seconds)                 "just now", "35 minutes ago", "2 hours ago", "3 days ago"
-- Night.diff(held, result)           what a copy changes in the night the addon has (draft 6, ADDON-004), or nil
-- Night.merge(held, result, at)      the night to keep after Import: the copy, plus what the addon had outside its scope
-- Night.zonesFromText(night)         the zone names of a night a build before 0.0.44 imported, read once from the copy's text
-- Night.covers(scope, row)           whether a priority or a boss is inside what a copy covers
-- Night.signature(priority, byK, undated)  a priority's content as one string, its lines by roster id (undated: no received dates)
-- Night.write(result, options)       the night string again, from the rows that passed the checks (options.notes = false: without the
--                                    council notes), for the priority sync to pass a copy on
--
-- A check never raises for bad input and never changes the payload. It returns
--   { ok = false, code = "E_PAYLOAD", message = "..." }   a top-level field is wrong: keep the current night
--   { ok = true, model = <the payload>, schema = n,
--     rowErrors = { "raid", "roster:3", "pr-cloak", "pr-blade/line:1", ... },   the names of the spec (section 2), in the order found
--                                                            ("pr-blade/line:1": a wrong received date, left out of that line only)
--     problems = { { name = "pr-cloak", kind = "priority", reason = "line 3: unknown player" }, ... },
--     raid = <the raid, or nil when there is none or it is wrong>,
--     known = { { id = ..., rev = ... }, ... },
--     roster = { <the valid entries, in order> }, byK = { [k] = <valid entry> },
--     bosses = { <the valid bosses> }, zones = { <the valid zone names (draft 7): { zoneId, name }, in the copy's order> },
--     priorities = { <the priorities that are shown: the payload's own, or a copy without a wrong received date> },
--     skipped = { { name = ..., item = ..., reason = ... }, ... } }
-- A bug in this code does not raise either: it comes back as E_PAYLOAD with `internal = true`.

local _, ns = ...

local Night = {}
ns.Night = Night

local Json, Ids, Check, Envelope = ns.Json, ns.Ids, ns.Check, ns.Envelope
local isText, isGameId, isTrue, isObject, isInteger = Check.isText, Check.isGameId, Check.isTrue, Check.isObject, Json.isInteger

local MAX_LINES = 60
local ZONE_NAME = 80 -- code points of a zone's name (draft 7: the Raid Desk keeps at most 80)
local OLD_AFTER = 18 * 3600 -- seconds (spec section 4)
Night.OLD_AFTER = OLD_AFTER
local AHEAD = 5 * 60 -- seconds a copy's time may be ahead of the server's

-- Top-level fields: a wrong one means nothing in the string can be trusted. Returns what is wrong, or nil.
local function headerProblem(m)
  if not isObject(m) then return "the payload is not an object" end
  if not (Ids.isId(m.id) and isInteger(m.at) and isText(m.by, 60, true)) then return "header" end
  if not (isInteger(m.phase) and m.phase >= 0) then return "phase" end
  if not (Json.isList(m.roster) and Json.isList(m.priorities)) then return "roster or priorities" end
  if m.known ~= nil then
    if not Json.isList(m.known) then return "known" end
    for _, entry in ipairs(m.known) do
      if not (isObject(entry) and Ids.isId(entry.id) and isInteger(entry.rev) and entry.rev >= 1) then return "known" end
    end
  end
  if m.bosses ~= nil and not Json.isList(m.bosses) then return "bosses" end
  if m.scope ~= nil then
    if not isObject(m.scope) then return "scope" end
    local zones = m.scope.zones
    if zones ~= nil then
      if not Json.isList(zones) then return "scope" end
      for _, zone in ipairs(zones) do
        if not isGameId(zone) then return "scope" end
      end
    end
  end
  return nil
end

local function raidOk(raid)
  return isObject(raid) and Ids.isId(raid.id) and Check.isDate(raid.date) and isText(raid.name, 120, false)
    and (raid.size == nil or raid.size == 10 or raid.size == 20 or raid.size == 40)
end

-- Why a roster entry is wrong (its k is checked apart), or nil.
local function playerProblem(p)
  if not Ids.isId(p.id) then return "id is missing or not valid" end
  if not isText(p.name, 60, true) then return "name is missing, blank or too long" end
  if not isText(p.surname, 60, false) then return "surname is too long" end
  if not isText(p.class, 40, false) then return "class is too long" end
  if not isText(p.role, 40, false) then return "role is too long" end
  if p.main ~= nil and not isInteger(p.main) then return "main is not a whole number" end
  if not isTrue(p.locked) then return "locked is not true" end
  return nil
end

-- Why a line is wrong, or nil. A line is exactly one of: a roster character (k), a name only (name), a note (text).
local function lineProblem(line, validKs)
  if not isObject(line) then return "not an object" end
  local present = (line.k ~= nil and 1 or 0) + (line.name ~= nil and 1 or 0) + (line.text ~= nil and 1 or 0)
  if present ~= 1 then return "needs exactly one of k, name and text" end
  if line.text ~= nil then
    if not isText(line.text, 500, true) then return "the note is blank or too long" end
    if line.awarded ~= nil then return "a note cannot be awarded" end
    if not isTrue(line.done) then return "done is not true" end
    return nil
  end
  if line.k ~= nil then
    if not validKs[line.k] then return "unknown player" end
  elseif not isText(line.name, 121, true) then
    return "the name is blank or too long"
  end
  if line.done ~= nil then return "only a note can be done" end
  if not isTrue(line.awarded) then return "awarded is not true" end
  return nil
end

-- Why a line's received date (draft 8: `awardedAt`, the date of the award that satisfied the line) is wrong, or nil when it is fine
-- or absent. It only dates the line, so a wrong one is left out with a row error and the line and its priority stay.
local function dateProblem(line)
  if line.awardedAt == nil then return nil end
  if line.text ~= nil then return "a note has no received date" end
  if line.awarded ~= true then return "a line not awarded has no received date" end
  if not Check.isCalendarDate(line.awardedAt) then return "the received date is not a day on the calendar" end
  return nil
end

-- A priority with the received dates of these lines (position -> true) left out: a copy, so the payload is not changed.
local function withoutDates(p, positions)
  local copy, lines = {}, Json.list()
  for key, value in pairs(p) do copy[key] = value end
  for position, line in ipairs(p.lines) do
    if positions[position] then
      local kept = {}
      for key, value in pairs(line) do
        if key ~= "awardedAt" then kept[key] = value end
      end
      lines[position] = kept
    else
      lines[position] = line
    end
  end
  copy.lines = lines
  return copy
end

-- Why a priority is wrong (its id is checked apart), or nil. One bad line skips the whole priority: showing it
-- without that line would tell the council a wrong order.
local function priorityProblem(p, validKs)
  if p.rev ~= nil and not (isInteger(p.rev) and p.rev >= 1) then return "rev is not a whole number from 1" end
  if not isText(p.item, 120, true) then return "item is missing, blank or too long" end
  if p.itemId ~= nil and not isGameId(p.itemId) then return "itemId is not a valid id" end
  if not isText(p.encounter, 120, false) then return "encounter is too long" end
  if p.npcId ~= nil and not isGameId(p.npcId) then return "npcId is not a valid id" end
  if p.zoneId ~= nil and not isGameId(p.zoneId) then return "zoneId is not a valid id" end
  if not isText(p.note, 500, false) then return "note is too long" end
  if not Json.isList(p.lines) then return "lines are missing" end
  if #p.lines > MAX_LINES then return "more than " .. MAX_LINES .. " lines" end
  for position, line in ipairs(p.lines) do
    local why = lineProblem(line, validKs)
    if why then return "line " .. position .. ": " .. why end
  end
  return nil
end

local function checkContent(m)
  local why = headerProblem(m)
  if why then return Check.payloadError(why) end

  local errors, problems = {}, {}
  local function bad(name, kind, reason)
    errors[#errors + 1] = name
    problems[#problems + 1] = { name = name, kind = kind, reason = reason }
  end

  local raid
  if m.raid ~= nil then
    if raidOk(m.raid) then raid = m.raid else bad("raid", "raid", "the raid is not valid, so the string is read without it") end
  end

  -- The roster. The first entry with a k or an id wins; a k whose first entry is broken makes its lines invalid.
  local roster, byK, kSeen, ids = {}, {}, {}, {}
  for index, p in ipairs(m.roster) do
    local name = "roster:" .. index
    local k = isObject(p) and p.k or nil
    if not (isInteger(k) and k >= 1) then
      bad(name, "roster", "k is missing or not a whole number from 1")
    elseif kSeen[k] then
      bad(name, "roster", "k is used by an earlier entry")
    else
      kSeen[k] = true
      local reason = playerProblem(p)
      if not reason and ids[p.id] then reason = "id is used by an earlier entry" end
      if reason then
        bad(name, "roster", reason)
      else
        ids[p.id] = true
        byK[k] = p
        roster[#roster + 1] = p
      end
    end
  end

  local bosses, npcs = {}, {}
  for index, b in ipairs(m.bosses or {}) do
    local reason
    if not isObject(b) then
      reason = "not an object"
    elseif not isGameId(b.npcId) then
      reason = "npcId is missing or not a valid id"
    elseif npcs[b.npcId] then
      reason = "npcId is used by an earlier boss"
    elseif not isText(b.name, 120, true) then
      reason = "name is missing, blank or too long"
    elseif b.zoneId ~= nil and not isGameId(b.zoneId) then
      reason = "zoneId is not a valid id"
    end
    if reason then
      bad("boss:" .. index, "boss", reason)
    else
      npcs[b.npcId] = true
      bosses[#bosses + 1] = b
    end
  end

  -- The zone names (draft 7). They only name headings, so nothing about them refuses the string: a `zones` that is not a list is
  -- left out, and so is a wrong entry. The first valid entry of a zoneId wins, as with the bosses.
  local zones, zoneSeen = {}, {}
  if m.zones ~= nil and not Json.isList(m.zones) then
    bad("zones", "zones", "zones is not a list, so the string is read without zone names")
  else
    for index, z in ipairs(m.zones or {}) do
      local reason
      if not isObject(z) then
        reason = "not an object"
      elseif not isGameId(z.zoneId) then
        reason = "zoneId is missing or not a valid id"
      elseif zoneSeen[z.zoneId] then
        reason = "zoneId is used by an earlier zone"
      elseif not isText(z.name, ZONE_NAME, true) then
        reason = "name is missing, blank or too long"
      end
      if reason then
        bad("zone:" .. index, "zone", reason)
      else
        zoneSeen[z.zoneId] = true
        zones[#zones + 1] = z
      end
    end
  end

  -- The priorities. One is named by its id when that is valid and its first use, else by its position.
  local priorities, skipped, seen = {}, {}, {}
  for index, p in ipairs(m.priorities) do
    local id = isObject(p) and p.id or nil
    local idOk = Ids.isId(id)
    local first = idOk and not seen[id]
    local reason
    if not first then
      reason = idOk and "id is used by an earlier priority" or "id is missing or not valid"
    else
      reason = priorityProblem(p, byK)
    end
    if idOk then seen[id] = true end
    if reason then
      local name = first and id or ("priority:" .. index)
      bad(name, "priority", reason)
      skipped[#skipped + 1] = { name = name, item = (isObject(p) and type(p.item) == "string") and p.item or nil, reason = reason }
    else
      -- (a wrong received date: the row error "<id>/line:<n>", and the priority without that date)
      local dropped
      for position, line in ipairs(p.lines) do
        local dateWhy = dateProblem(line)
        if dateWhy then
          bad(id .. "/line:" .. position, "date", "line " .. position .. ": " .. dateWhy)
          dropped = dropped or {}
          dropped[position] = true
        end
      end
      priorities[#priorities + 1] = dropped and withoutDates(p, dropped) or p
    end
  end

  return {
    ok = true, model = m, schema = m.schema, rowErrors = errors, problems = problems, raid = raid, known = m.known or {},
    roster = roster, byK = byK, bosses = bosses, zones = zones, priorities = priorities, skipped = skipped,
  }
end

function Night.check(model)
  local ok, result = pcall(checkContent, model)
  if ok then return result end
  local failure = Check.payloadError("internal error: " .. Check.safe(result, 160))
  failure.internal = true
  return failure
end

function Night.read(text)
  local read = Envelope.read(text, "night")
  if not read.ok then return read end
  return Night.check(read.model)
end

-- Merging copies (spec draft 6, ADDON-004) ------------------------------------------------------------------------------
--
-- A copy says what it covers (`scope`): the whole phase, or only some zones (and every priority with no zone). A copy of the
-- same phase as the night the addon has is merged into it: the copy's priorities replace the addon's, a priority the copy
-- covers but does not hold was removed (hidden or deleted on the Raid Desk), and the addon's priorities outside what the
-- copy covers stay, their lines renumbered to the copy's roster. A copy of another phase replaces the night. A copy from a
-- Raid Desk before draft 6 has no scope and covers the whole phase, which is what it held. The roster, the raid, `known` and
-- the header always come from the copy. The zone names (draft 7) are the copy's, plus the names the addon had for zones the copy
-- does not name that a priority or boss of the merged night is still in. Each priority keeps `from`, the time of the copy that brought it, and the night
-- keeps `removed` (id -> the time of the copy that removed it), for a later sync that compares rows. The sync of ADDON-004
-- step B (net/PrioSync) does not read them: it passes on the newest copy whole, which is right only while every copy covers
-- the whole phase, as Copy for addon makes them today (docs/spec/exchange-v0.md, section 5.3).

-- Whether a priority or a boss (anything with an optional zoneId) is inside what a copy covers.
function Night.covers(scope, row)
  if type(scope) ~= "table" or type(scope.zones) ~= "table" then return true end
  if row.zoneId == nil then return true end
  for _, zone in ipairs(scope.zones) do
    if zone == row.zoneId then return true end
  end
  return false
end

local function rosterByK(roster)
  local byK = {}
  for _, p in ipairs(roster or {}) do
    if type(p) == "table" and p.k ~= nil then byK[p.k] = p end
  end
  return byK
end

local function fullName(p)
  if type(p.surname) == "string" and string.find(p.surname, "[^ ]") then return p.name .. " " .. p.surname end
  return p.name
end

-- A priority's content as one string, with its character lines by roster id, so the same priority in two copies whose
-- rosters are numbered differently compares equal. `rev` is left out: an award changes the marks and not the revision. A line's
-- received date (draft 8) counts as its mark does (a receipt moved to another night's award changes the priority), unless
-- `undated` is true: then the dates are left out (Night.diff, for a priority one side dates no line of).
function Night.signature(priority, byK, undated)
  local parts = {
    tostring(priority.item), tostring(priority.itemId), tostring(priority.encounter), tostring(priority.npcId),
    tostring(priority.zoneId), tostring(priority.note),
  }
  for _, line in ipairs(priority.lines or {}) do
    local who
    if line.k ~= nil then
      local p = byK[line.k]
      who = "k" .. (p and tostring(p.id) or "?")
    elseif line.name ~= nil then
      who = "n" .. tostring(line.name)
    else
      who = "t" .. tostring(line.text)
    end
    local date = not undated and line.awardedAt ~= nil and ("@" .. tostring(line.awardedAt)) or ""
    parts[#parts + 1] = who .. (line.awarded and "+a" or "") .. date .. (line.done and "+d" or "")
  end
  return table.concat(parts, "\31")
end

-- Whether a priority dates any of its lines (draft 8). A copy from a Raid Desk before draft 8 dates none, and so does a night
-- held from one.
local function dated(priority)
  for _, line in ipairs(priority.lines or {}) do
    if type(line) == "table" and line.awardedAt ~= nil then return true end
  end
  return false
end

-- What a copy (result: Night.check's answer) changes in the night the addon has (held: the stored night). nil when there
-- is nothing to compare with (no night) or the copy is of another phase: then it replaces the night. Else
--   { added, changed, removed, kept = { priority, ... }, skipped = n, unchanged = n, older = true or false }
-- added and changed are the copy's rows; removed and kept the held ones (kept: outside what the copy covers). skipped: held
-- priorities the copy holds but could not read (they are in result.skipped already, and are not kept). older: the copy was
-- made before the night the addon has. The received dates (draft 8) are compared only when both the held priority and the
-- copy's date a line: a date only added (the first dated copy over a night held from before draft 8) or only dropped (a copy a
-- build before 0.0.46 wrote again) is not a change.
function Night.diff(held, result)
  if type(held) ~= "table" or held.phase ~= result.model.phase then return nil end
  local scope = result.model.scope
  local heldByK = rosterByK(held.roster)
  local heldById, inCopy, unread = {}, {}, {}
  for _, p in ipairs(held.priorities or {}) do heldById[p.id] = p end
  for _, row in ipairs(result.skipped) do unread[row.name] = true end
  local d = {
    added = {}, changed = {}, removed = {}, kept = {}, skipped = 0, unchanged = 0,
    older = type(held.at) == "number" and result.model.at < held.at,
  }
  for _, p in ipairs(result.priorities) do
    inCopy[p.id] = true
    local before = heldById[p.id]
    local undated = before and not (dated(before) and dated(p))
    if not before then
      d.added[#d.added + 1] = p
    elseif Night.signature(before, heldByK, undated) ~= Night.signature(p, result.byK, undated) then
      d.changed[#d.changed + 1] = p
    else
      d.unchanged = d.unchanged + 1
    end
  end
  for _, p in ipairs(held.priorities or {}) do
    if not inCopy[p.id] then
      if unread[p.id] then
        d.skipped = d.skipped + 1
      elseif Night.covers(scope, p) then
        d.removed[#d.removed + 1] = p
      else
        d.kept[#d.kept + 1] = p
      end
    end
  end
  return d
end

-- A held priority with its character lines renumbered to the copy's roster (kOfId: roster id -> k), each keeping its mark and its
-- received date. A character who left the roster becomes a name-only line with their full name, as the Raid Desk writes one. nil when a line names a k the
-- held roster does not have (the night was changed by hand): the priority is not kept rather than shown with a wrong line.
local function renumber(p, heldByK, kOfId)
  local copy = {}
  for key, value in pairs(p) do copy[key] = value end
  local lines = Json.list()
  for _, line in ipairs(p.lines or {}) do
    if line.k ~= nil then
      local who = heldByK[line.k]
      if not who then return nil end
      local k = kOfId[who.id]
      if k then
        lines[#lines + 1] = { k = k, awarded = line.awarded, awardedAt = line.awardedAt }
      else
        lines[#lines + 1] = { name = fullName(who), awarded = line.awarded, awardedAt = line.awardedAt }
      end
    else
      lines[#lines + 1] = line
    end
  end
  copy.lines = lines
  return copy
end

-- The zone names to keep (draft 7): the copy's, and those of the held night for zones the copy does not name, when a priority or
-- a boss of the merged night is in that zone (else the name could never show). A to Z by name, then by zoneId.
local function mergeZones(held, result, priorities, bosses)
  local zones, named, used = Json.list(), {}, {}
  for _, z in ipairs(result.zones or {}) do
    named[z.zoneId] = true
    zones[#zones + 1] = z
  end
  for _, rows in ipairs({ priorities, bosses }) do
    for _, row in ipairs(rows) do
      if type(row) == "table" and row.zoneId ~= nil then used[row.zoneId] = true end
    end
  end
  for _, z in ipairs(type(held) == "table" and type(held.zones) == "table" and held.zones or {}) do
    if type(z) == "table" and isGameId(z.zoneId) and type(z.name) == "string" and not named[z.zoneId] and used[z.zoneId] then
      named[z.zoneId] = true
      zones[#zones + 1] = z
    end
  end
  table.sort(zones, function(a, b)
    local x, y = string.lower(a.name), string.lower(b.name)
    if x ~= y then return x < y end
    return a.zoneId < b.zoneId
  end)
  return zones
end

-- The night to keep after Import (the shape of db.night), and Night.diff's answer (nil when the copy replaced the night).
--
-- The raid is the one sessions are filed under (game/Exchange), so a copy that came by the priority sync (`synced`) does not take it
-- from the player: a raid of the same phase the player pasted, or chose at Start, stays while its copy is at most Night.OLD_AFTER
-- old (`raidAt`, when that copy was made), and so does the paste's choice of no raid, and any raid when the copy names none. What
-- does come in this way is marked `raidSynced`: Start asks before it files under such a raid (Night.chooseRaid clears the mark).
function Night.merge(held, result, importedAt, synced)
  local m = result.model
  local d = Night.diff(held, result)
  local raid, raidAt, raidSynced = result.raid, nil, nil
  if synced then
    local mine = d and type(held.raid) == "table" and held.raid or nil
    local since = d and (held.raidAt or held.at) or nil
    local fresh = type(since) == "number" and importedAt - since <= OLD_AFTER
    if mine and raid and mine.id == raid.id then
      raidSynced = held.raidSynced
    elseif d and fresh and (raid == nil or not held.raidSynced) then
      raid, raidAt, raidSynced = mine, since, held.raidSynced
    else
      raidSynced = true
    end
  end
  local priorities, bosses, npcs, removed = Json.list(), Json.list(), {}, {}
  for _, p in ipairs(result.priorities) do
    p.from = m.at
    priorities[#priorities + 1] = p
  end
  for _, b in ipairs(result.bosses) do
    npcs[b.npcId] = true
    bosses[#bosses + 1] = b
  end
  if d then
    local heldByK, kOfId = rosterByK(held.roster), {}
    for _, p in ipairs(result.roster) do kOfId[p.id] = p.k end
    for _, p in ipairs(d.kept) do
      local kept = renumber(p, heldByK, kOfId)
      if kept then priorities[#priorities + 1] = kept end
    end
    for _, b in ipairs(held.bosses or {}) do
      if type(b) == "table" and b.npcId ~= nil and not npcs[b.npcId] and not Night.covers(m.scope, b) then
        npcs[b.npcId] = true
        bosses[#bosses + 1] = b
      end
    end
    for id, at in pairs(type(held.removed) == "table" and held.removed or {}) do removed[id] = at end
    for _, p in ipairs(d.removed) do removed[p.id] = m.at end
  end
  for _, p in ipairs(priorities) do removed[p.id] = nil end
  return {
    id = m.id, at = m.at, by = m.by, phase = m.phase, scope = m.scope, raid = raid, raidAt = raidAt, raidSynced = raidSynced,
    known = result.known, roster = result.roster, bosses = bosses, zones = mergeZones(d and held or nil, result, priorities, bosses),
    priorities = priorities, removed = removed, skipped = #result.skipped, importedAt = importedAt,
  }, d
end

-- The player chose to file under the night's raid (at Start or Log it): a raid that came by the sync is theirs from now on.
function Night.chooseRaid(night)
  if type(night) == "table" then night.raidSynced = nil end
end

-- Whether a copy made at `at` (the clock of the computer that made it) is dated in the future at server time `now`. A few minutes are
-- let pass. Such a copy would count as newer than every copy made until then, so the priority sync does not pass it on or take it.
function Night.ahead(at, now)
  return type(at) == "number" and type(now) == "number" and at > now + AHEAD
end

-- The zone names (draft 7) of a night a build before 0.0.44 imported: its merge kept no `zones`, but the copy's text the night keeps
-- (`text`: as it was pasted or came by the priority sync) may name them. Read once from that text: the names of the zones a priority
-- or boss of the night is in, A to Z. The night is changed in place and has `zones` afterwards (empty when the text names none or does
-- not read), so the text is read only once. Returns whether it read the text: false for a night that has `zones` (imported by 0.0.44
-- or later) or no text (imported with 0.0.40 or earlier).
function Night.zonesFromText(night)
  if type(night) ~= "table" or night.zones ~= nil or type(night.text) ~= "string" then return false end
  local ok, result = pcall(Night.read, night.text)
  local named = ok and type(result) == "table" and result.ok and result.zones or {}
  -- (as names the addon had: kept only for a zone a priority or boss of the night is in)
  night.zones = mergeZones({ zones = named }, { zones = {} }, type(night.priorities) == "table" and night.priorities or {},
    type(night.bosses) == "table" and night.bosses or {})
  return true
end

-- Writing a night (spec draft 6, ADDON-004) ---------------------------------------------------------------------------------
--
-- The priority sync passes on the copy as it was pasted. When a guildmate may not see the council notes (core/PriorityView.AUDIENCE
-- "notes-officers"), it passes a copy written again without them: from the rows that passed the checks, in the canonical order
-- of the spec, so it reads exactly as the Raid Desk's would. Fields this build does not know are not written.

local LINE_SHAPE = Json.object({ "k", "name", "text", "awarded", "awardedAt", "done" })
local PRIORITY_SHAPE = Json.object({ "id", "rev", "item", "itemId", "encounter", "npcId", "zoneId", "note", "lines" },
  { lines = Json.listOf(LINE_SHAPE) })
Night.SHAPE = Json.object({ "schema", "id", "at", "by", "phase", "scope", "raid", "known", "roster", "bosses", "zones", "priorities" }, {
  scope = Json.object({ "zones" }, { zones = Json.listOf(nil) }),
  raid = Json.object({ "id", "date", "name", "size" }),
  known = Json.listOf(Json.object({ "id", "rev" })),
  roster = Json.listOf(Json.object({ "k", "id", "name", "surname", "class", "role", "main", "locked" })),
  bosses = Json.listOf(Json.object({ "npcId", "name", "zoneId" })),
  zones = Json.listOf(Json.object({ "zoneId", "name" })),
  priorities = Json.listOf(PRIORITY_SHAPE),
})

-- A copy of `value` with only the fields `shape` has, all the way down (a list's items by the list's item shape).
local function only(value, shape)
  if type(value) ~= "table" or shape == nil then return value end
  local out = {}
  if shape.kind == "list" then
    for i = 1, #value do out[i] = only(value[i], shape.items) end
    return out
  end
  for _, name in ipairs(shape.fields) do
    if value[name] ~= nil then out[name] = only(value[name], shape.children[name]) end
  end
  return out
end

-- The night string for a model (a table with the fields of section 5.1), in canonical order.
function Night.encode(model)
  return Envelope.write("night", Json.encode(only(model, Night.SHAPE), Night.SHAPE))
end

-- The night string again from Night.check's answer: the header, and only the rows that passed (the raid only when it did).
-- options.notes = false leaves out every priority's council note (its note lines stay: they are part of the order).
function Night.write(result, options)
  options = options or {}
  local m = result.model
  local model = {
    schema = m.schema, id = m.id, at = m.at, by = m.by, phase = m.phase, scope = m.scope, raid = result.raid,
    known = #result.known > 0 and result.known or nil, roster = result.roster,
    bosses = #result.bosses > 0 and result.bosses or nil,
    zones = type(result.zones) == "table" and #result.zones > 0 and result.zones or nil, priorities = result.priorities,
  }
  local copy = only(model, Night.SHAPE)
  if options.notes == false then
    for _, priority in ipairs(copy.priorities) do priority.note = nil end
  end
  return Envelope.write("night", Json.encode(copy, Night.SHAPE))
end

-- The summary --------------------------------------------------------------------------------------------------------

local function count(n, one, many)
  return string.format("%.0f", n) .. " " .. (n == 1 and one or many)
end

-- "just now", "35 minutes ago", "2 hours ago", "3 days ago" (Night.ago: the line of the loot session that says what its awards are
-- filed under tells the night's age the same way)
local function ago(seconds)
  if seconds < 60 then return "just now" end
  if seconds < 3600 then
    local n = math.floor(seconds / 60)
    return count(n, "minute", "minutes") .. " ago"
  end
  if seconds < 86400 then
    local n = math.floor(seconds / 3600)
    return count(n, "hour", "hours") .. " ago"
  end
  local n = math.floor(seconds / 86400)
  return count(n, "day", "days") .. " ago"
end

Night.ago = ago

local MAX_SKIPPED_SHOWN = 3

-- What the loot master sees before pressing Import (spec 5.3, step 3, and the warnings of section 4):
--   "Night of 2026-12-09, copied 2 hours ago: 58 players, 87 priorities. 1 priority skipped: Cloak of Many Commas
--    (line 4: unknown player)."
-- `now` is the server time in seconds; `today` is the loot master's local date as YYYY-MM-DD (nil: no date warning).
-- `held`: the night the addon has (db.night), or nil; with one, the summary also says what the copy changes in it
-- (Night.diff): "Changes: 1 new (Ring of the Second Copy), 1 changed (Blade of the Fixture), 1 removed (Cloak of Many
-- Commas...)." and "Kept: 4 priorities of zones this copy does not cover.", or "No changes." When the copy is of another
-- phase it says so, and when it was made before the night the addon has, it warns.
-- Returns { players, priorities, skipped, age, otherDay, old, older, changes (Night.diff's answer or nil), warnings =
-- { text, ... }, text }. The text is ready for the game: names from the string are cut short and their pipes doubled.
function Night.summary(result, now, today, held)
  local m = result.model
  local age = now - m.at
  local info = {
    players = #result.roster, priorities = #result.priorities, skipped = #result.skipped, age = age,
    otherDay = false, old = false, older = false, warnings = {},
  }

  local sentences = {}
  local head = result.raid and ("Night of " .. result.raid.date) or "Night"
  sentences[#sentences + 1] = head .. ", copied " .. ago(age) .. ": " .. count(info.players, "player", "players") .. ", "
    .. count(info.priorities, "priority", "priorities") .. "."

  if info.skipped > 0 then
    local shown = {}
    for position = 1, math.min(info.skipped, MAX_SKIPPED_SHOWN) do
      local row = result.skipped[position]
      shown[#shown + 1] = Check.display(row.item or row.name, 40) .. " (" .. row.reason .. ")"
    end
    local more = info.skipped > MAX_SKIPPED_SHOWN and (" and " .. (info.skipped - MAX_SKIPPED_SHOWN) .. " more") or ""
    sentences[#sentences + 1] = count(info.skipped, "priority", "priorities") .. " skipped: " .. table.concat(shown, "; ") .. more .. "."
  end

  if type(held) == "table" then
    local d = Night.diff(held, result)
    info.changes = d
    if not d then
      sentences[#sentences + 1] = "It replaces the night you have, which is for another phase."
    else
      local parts = {}
      local function list(rows, word)
        if #rows == 0 then return end
        local shown = {}
        for position = 1, math.min(#rows, MAX_SKIPPED_SHOWN) do shown[#shown + 1] = Check.display(rows[position].item, 40) end
        local more = #rows > MAX_SKIPPED_SHOWN and (" and " .. (#rows - MAX_SKIPPED_SHOWN) .. " more") or ""
        parts[#parts + 1] = string.format("%.0f", #rows) .. " " .. word .. " (" .. table.concat(shown, "; ") .. more .. ")"
      end
      list(d.added, "new")
      list(d.changed, "changed")
      list(d.removed, "removed")
      sentences[#sentences + 1] = #parts > 0 and ("Changes: " .. table.concat(parts, ", ") .. ".") or "No changes."
      if #d.kept > 0 then
        sentences[#sentences + 1] = "Kept: " .. count(#d.kept, "priority", "priorities") .. " of zones this copy does not cover."
      end
      if d.older then
        info.older = true
        info.warnings[#info.warnings + 1] = "This copy is older than the night you have (copied " .. ago(math.max(0, now - held.at)) .. ")."
      end
    end
  end

  local ignored = {}
  local byKind = { raid = 0, roster = 0, boss = 0, zones = 0, zone = 0, date = 0 }
  for _, problem in ipairs(result.problems) do
    if byKind[problem.kind] then byKind[problem.kind] = byKind[problem.kind] + 1 end
  end
  if byKind.raid > 0 then ignored[#ignored + 1] = "the raid" end
  if byKind.roster > 0 then ignored[#ignored + 1] = count(byKind.roster, "roster entry", "roster entries") end
  if byKind.boss > 0 then ignored[#ignored + 1] = count(byKind.boss, "boss", "bosses") end
  if byKind.zones > 0 then ignored[#ignored + 1] = "the zone names" end
  if byKind.zone > 0 then ignored[#ignored + 1] = count(byKind.zone, "zone name", "zone names") end
  if byKind.date > 0 then ignored[#ignored + 1] = count(byKind.date, "received date", "received dates") end
  if #ignored > 0 then sentences[#sentences + 1] = "Ignored: " .. table.concat(ignored, ", ") .. "." end

  if today and result.raid and result.raid.date ~= today then
    info.otherDay = true
    info.warnings[#info.warnings + 1] = "The raid date (" .. result.raid.date .. ") is not today (" .. today .. ")."
  end
  if age > OLD_AFTER then
    info.old = true
    info.warnings[#info.warnings + 1] = "This string was copied more than 18 hours ago."
  end
  if Night.ahead(m.at, now) then
    info.ahead = true
    info.warnings[#info.warnings + 1] = "The clock of the computer that made this copy is ahead, so the addon does not pass it on. Set the clock and copy again."
  end
  for _, warning in ipairs(info.warnings) do sentences[#sentences + 1] = warning end

  info.text = table.concat(sentences, " ")
  return info
end
