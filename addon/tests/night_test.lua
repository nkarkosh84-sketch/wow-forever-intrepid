-- The night string's content checks (IntrepidManager/core/Night.lua) and the shared content cases in
-- docs/spec/fixtures/content-cases.json. Invented names only. See AGENTS.md.
local ns = load_core({}, "Crc32", "Json", "Envelope", "Ids", "Check", "Night")
local Night, Json = ns.Night, ns.Json

local FIXTURES = SPEC .. "fixtures/"

local function decode(text)
  local ok, value = Json.decode(text)
  if not ok then error("decode failed: " .. tostring(value), 2) end
  return value
end

local function nightModel()
  return decode(read_file(FIXTURES .. "night-small.model.json"))
end

local function sorted(list)
  local copy = {}
  for index, value in ipairs(list) do copy[index] = value end
  table.sort(copy)
  return copy
end

-- The shared content cases ----------------------------------------------------------------------------------------

local entries = decode(read_file(FIXTURES .. "content-cases.json"))
local nightEntries = 0

for _, entry in ipairs(entries) do
  if entry.box == "night" then
    nightEntries = nightEntries + 1
    test("shared content case night/" .. entry.name, function()
      local model = nightModel()
      for _, edit in ipairs(entry.edit) do apply_edit(model, edit) end
      local result = Night.check(model)
      if result.internal then error("a bug, not bad input: " .. result.message) end
      if entry.expect == "E_PAYLOAD" then
        eq(result.ok, false)
        eq(result.code, "E_PAYLOAD")
        is_true(#result.message > 10)
      else
        if not result.ok then error("expected OK, got " .. result.code .. ": " .. result.message) end
        deep_eq(sorted(result.rowErrors), entry.rowErrors or {})
      end
    end)
  end
end

test("there are shared content cases for the night box", function()
  is_true(nightEntries >= 100)
end)

-- A good night ---------------------------------------------------------------------------------------------------------

test("the good night reads with no row errors and its parts sorted out", function()
  local result = Night.check(nightModel())
  is_true(result.ok)
  eq(result.schema, 1)
  deep_eq(result.rowErrors, {})
  deep_eq(result.problems, {})
  eq(#result.roster, 6)
  eq(result.byK[1].name, "Jorren")
  eq(result.byK[4].surname, "\195\134rinwald")
  eq(result.byK[7], nil)
  eq(#result.bosses, 2)
  eq(#result.priorities, 3)
  eq(#result.skipped, 0)
  eq(result.raid.id, "raid-1209")
  eq(#result.known, 2)
  eq(result.known[1].id, "s-tpg4mo-k3p9-1")
end)

test("a night with nothing in it is fine", function()
  local result = Night.check(decode(read_file(FIXTURES .. "night-empty.model.json")))
  is_true(result.ok)
  deep_eq(result.rowErrors, {})
  eq(#result.roster, 0)
  eq(#result.priorities, 0)
  deep_eq(result.known, {})
end)

test("a check does not change the payload", function()
  local model = nightModel()
  model.raid.size = 25 -- a wrong raid is left out of the result, not out of the payload
  table.remove(model.roster, 3)
  model.priorities[3].lines[1] = { k = 99 }
  local before = decode(read_file(FIXTURES .. "night-small.model.json"))
  before.raid.size = 25
  table.remove(before.roster, 3)
  before.priorities[3].lines[1] = { k = 99 }
  local result = Night.check(model)
  is_true(result.ok)
  eq(result.model, model)
  eq(result.raid, nil)
  deep_eq(model, before)
end)

-- Row errors and their reasons -----------------------------------------------------------------------------------

test("a skipped priority says why, with the number of the line", function()
  local model = nightModel()
  model.priorities[2].lines[#model.priorities[2].lines + 1] = { k = 99 }
  local result = Night.check(model)
  deep_eq(result.rowErrors, { "pr-cloak" })
  deep_eq(result.problems, { { name = "pr-cloak", kind = "priority", reason = "line 4: unknown player" } })
  eq(#result.priorities, 2)
  deep_eq(result.skipped, { { name = "pr-cloak", item = "Cloak of Many Commas, Semicolons; and 100% Percent", reason = "line 4: unknown player" } })
end)

test("the reasons name what is wrong", function()
  local function reasonFor(change, kind)
    local model = nightModel()
    change(model)
    local result = Night.check(model)
    for _, problem in ipairs(result.problems) do
      if problem.kind == kind then return problem.reason end
    end
    error("no problem of kind " .. kind)
  end
  eq(reasonFor(function(m) m.roster[3].k = 0 end, "roster"), "k is missing or not a whole number from 1")
  eq(reasonFor(function(m) m.roster[3].k = 2 end, "roster"), "k is used by an earlier entry")
  eq(reasonFor(function(m) m.roster[3].name = "" end, "roster"), "name is missing, blank or too long")
  eq(reasonFor(function(m) m.roster[6].id = m.roster[1].id end, "roster"), "id is used by an earlier entry")
  eq(reasonFor(function(m) m.bosses[2].npcId = m.bosses[1].npcId end, "boss"), "npcId is used by an earlier boss")
  eq(reasonFor(function(m) m.raid.date = "soon" end, "raid"), "the raid is not valid, so the string is read without it")
  eq(reasonFor(function(m) m.priorities[3].item = "" end, "priority"), "item is missing, blank or too long")
  eq(reasonFor(function(m) m.priorities[3].id = "pr-blade" end, "priority"), "id is used by an earlier priority")
  eq(reasonFor(function(m) m.priorities[3].id = "bad id" end, "priority"), "id is missing or not valid")
  eq(reasonFor(function(m) m.priorities[3].lines[1] = { k = 1, name = "x" } end, "priority"), "line 1: needs exactly one of k, name and text")
  eq(reasonFor(function(m) m.priorities[2].lines[2].awarded = true end, "priority"), "line 2: a note cannot be awarded")
  eq(reasonFor(function(m) m.priorities[1].lines[1].done = true end, "priority"), "line 1: only a note can be done")
  eq(reasonFor(function(m) m.priorities[3].lines[1].name = "" end, "priority"), "line 1: the name is blank or too long")
  eq(reasonFor(function(m) m.priorities[3].lines = {} end, "priority"), "lines are missing")
end)

test("a priority with too many lines says so", function()
  local model = nightModel()
  local lines = Json.list()
  for position = 1, 61 do lines[position] = { name = "Garrick Vole" } end
  model.priorities[3].lines = lines
  deep_eq(Night.check(model).problems, { { name = "pr-typed", kind = "priority", reason = "more than 60 lines" } })
end)

test("a priority that is not an object is named by its position and has no item to show", function()
  local model = nightModel()
  model.priorities[2] = 4
  local result = Night.check(model)
  deep_eq(result.rowErrors, { "priority:2" })
  deep_eq(result.skipped, { { name = "priority:2", reason = "id is missing or not valid" } })
end)

test("the first roster entry with a k wins, and a later one with the same id loses", function()
  local model = nightModel()
  model.roster[#model.roster + 1] = { k = 2, id = "AbCdEfGhIjKlMnOpQr09", name = "Second", surname = "Two" }
  model.roster[#model.roster + 1] = { k = 9, id = "AbCdEfGhIjKlMnOpQr01", name = "Same", surname = "Id" }
  local result = Night.check(model)
  deep_eq(sorted(result.rowErrors), { "roster:7", "roster:8" })
  eq(result.byK[2].name, "Mirelle")
  eq(result.byK[9], nil)
end)

-- Zone names (draft 7) ---------------------------------------------------------------------------------------------------

local function withZones(zones)
  local model = nightModel()
  model.zones = zones
  return model
end

test("zone names: the valid entries are kept in the copy's order, and a night without them has none", function()
  local result = Night.check(withZones(Json.list({
    { zoneId = 991, name = "Hollow Test Barrow" }, { zoneId = 992, name = "Sunken Fixture Halls" },
  })))
  is_true(result.ok)
  deep_eq(result.rowErrors, {})
  eq(#result.zones, 2)
  eq(result.zones[1].zoneId, 991)
  eq(result.zones[2].name, "Sunken Fixture Halls")
  deep_eq(Night.check(nightModel()).zones, {})
  deep_eq(Night.check(withZones(Json.list())).zones, {})
end)

test("zone names: a wrong entry is a row error that drops that entry, never the string, and the first of a zoneId wins", function()
  local result = Night.check(withZones(Json.list({
    { zoneId = 991, name = "Hollow Test Barrow" },
    7,
    { name = "No Id Keep" },
    { zoneId = 0, name = "Zero Keep" },
    { zoneId = "992", name = "Text Id Keep" },
    { zoneId = 991, name = "Hollow Test Barrow Again" },
    { zoneId = 993, name = "   " },
    { zoneId = 994 },
    { zoneId = 995, name = 12 },
    { zoneId = 996, name = "Nul\0Keep" },
    { zoneId = 997, name = string.rep("x", 81) },
    { zoneId = 998, name = string.rep("\195\169", 80) },
  })))
  is_true(result.ok)
  deep_eq(sorted(result.rowErrors), {
    "zone:10", "zone:11", "zone:2", "zone:3", "zone:4", "zone:5", "zone:6", "zone:7", "zone:8", "zone:9",
  })
  eq(#result.zones, 2)
  eq(result.zones[1].name, "Hollow Test Barrow")
  eq(result.zones[2].zoneId, 998) -- 80 accented letters are 160 bytes but 80 code points
  eq(#result.priorities, 3)
  eq(#result.roster, 6)
  local reasons = {}
  for _, problem in ipairs(result.problems) do reasons[problem.name] = problem.reason end
  eq(reasons["zone:2"], "not an object")
  eq(reasons["zone:3"], "zoneId is missing or not a valid id")
  eq(reasons["zone:6"], "zoneId is used by an earlier zone")
  eq(reasons["zone:7"], "name is missing, blank or too long")
end)

test("zone names: a later entry of a zoneId counts when the first one was wrong (as with the bosses)", function()
  local result = Night.check(withZones(Json.list({ { zoneId = 991, name = "" }, { zoneId = 991, name = "Hollow Test Barrow" } })))
  deep_eq(result.rowErrors, { "zone:1" })
  eq(#result.zones, 1)
  eq(result.zones[1].name, "Hollow Test Barrow")
end)

test("zone names: a zones field that is not a list is left out with the row error zones, and the string still reads", function()
  for _, odd in ipairs({ { zoneId = 991, name = "Hollow Test Barrow" }, 5, "Hollow Test Barrow", true }) do
    local result = Night.check(withZones(odd))
    is_true(result.ok)
    deep_eq(result.rowErrors, { "zones" })
    deep_eq(result.zones, {})
    eq(#result.priorities, 3)
  end
end)

test("zone names: odd values in any place of an entry never crash the checks", function()
  local junk = { 0, -1, 1.5, 0 / 0, math.huge, "", " ", "x", string.rep("y", 600), true, false, {}, Json.list(), "\0" }
  for _, field in ipairs({ "zoneId", "name" }) do
    for _, value in ipairs(junk) do
      local entry = { zoneId = 991, name = "Hollow Test Barrow" }
      entry[field] = value
      local result = Night.check(withZones(Json.list({ entry })))
      if result.internal then error("a bug at " .. field .. ": " .. result.message) end
      is_true(result.ok)
    end
  end
  for _, value in ipairs(junk) do
    local result = Night.check(withZones(Json.list({ value })))
    if result.internal then error("a bug: " .. result.message) end
    is_true(result.ok)
  end
end)

test("zone names: the summary says which names were ignored", function()
  local AT = 1796862600
  local one = Night.check(withZones(Json.list({ { zoneId = 991, name = "" } })))
  eq(Night.summary(one, AT + 60, nil).text, "Night of 2026-12-09, copied 1 minute ago: 6 players, 3 priorities. Ignored: 1 zone name.")
  local two = Night.check(withZones(Json.list({ 1, 2 })))
  is_true(Night.summary(two, AT + 60, nil).text:find("Ignored: 2 zone names.", 1, true) ~= nil)
  local all = Night.check(withZones({}))
  is_true(Night.summary(all, AT + 60, nil).text:find("Ignored: the zone names.", 1, true) ~= nil)
end)

-- Received dates (draft 8) ---------------------------------------------------------------------------------------------------

-- night-small with each line's awardedAt set: { [priority position] = { [line position] = value } }.
local function withDates(dates)
  local model = nightModel()
  for p, lines in pairs(dates) do
    for n, value in pairs(lines) do model.priorities[p].lines[n].awardedAt = value end
  end
  return model
end

local function lineOf(result, id, n)
  for _, p in ipairs(result.priorities) do
    if p.id == id then return p.lines[n] end
  end
end

test("received dates: Check.isCalendarDate takes a day on the calendar written YYYY-MM-DD, leap days included", function()
  for _, good in ipairs({ "2026-11-28", "2025-01-01", "2026-12-31", "2024-02-29", "2000-02-29", "2026-04-30" }) do
    eq(ns.Check.isCalendarDate(good), true)
  end
  for _, bad in ipairs({ "2026-02-29", "1900-02-29", "2026-04-31", "2026-13-01", "2026-00-10", "2026-11-00", "2026-11-32",
    "26-11-28", "2026-11-28 ", " 2026-11-28", "2026/11/28", "Nov 28", "", 20261128, true, {} }) do
    eq(ns.Check.isCalendarDate(bad), false)
  end
end)

test("received dates: a date on an awarded character or name line is kept, with no row error", function()
  local result = Night.check(withDates({ [1] = { [1] = "2026-11-28" }, [2] = { [1] = "2025-12-03" } }))
  is_true(result.ok)
  deep_eq(result.rowErrors, {})
  eq(lineOf(result, "pr-blade", 1).awardedAt, "2026-11-28")
  eq(lineOf(result, "pr-cloak", 1).awardedAt, "2025-12-03")
  eq(lineOf(result, "pr-blade", 4).awardedAt, nil)
end)

test("received dates: a wrong one is left out of its line with a row error; the line, its mark and the priority stay", function()
  local result = Night.check(withDates({
    [1] = { [1] = "2026-02-30", [2] = "2026-11-28", [3] = "2026-11-28" }, -- impossible day; an open line; an open note
    [2] = { [1] = 20261128, [2] = "2026-11-28" }, -- a number; a finished note
    [3] = { [1] = "2026-11-28" }, -- a name line that is not awarded
  }))
  is_true(result.ok)
  deep_eq(sorted(result.rowErrors), { "pr-blade/line:1", "pr-blade/line:2", "pr-blade/line:3", "pr-cloak/line:1",
    "pr-cloak/line:2", "pr-typed/line:1" })
  eq(#result.priorities, 3)
  eq(#result.skipped, 0)
  for _, p in ipairs(result.priorities) do
    for _, line in ipairs(p.lines) do eq(line.awardedAt, nil) end
  end
  deep_eq(lineOf(result, "pr-blade", 1), { k = 1, awarded = true })
  deep_eq(lineOf(result, "pr-cloak", 1), { name = "Garrick Vole", awarded = true })
  deep_eq(lineOf(result, "pr-cloak", 2), { text = "Paladins after the raid lead decides", done = true })
  local reasons = {}
  for _, problem in ipairs(result.problems) do reasons[problem.name] = problem.kind .. ": " .. problem.reason end
  eq(reasons["pr-blade/line:1"], "date: line 1: the received date is not a day on the calendar")
  eq(reasons["pr-blade/line:2"], "date: line 2: a line not awarded has no received date")
  eq(reasons["pr-blade/line:3"], "date: line 3: a note has no received date")
end)

test("received dates: leaving out a wrong one never changes the payload, and a priority with none is the payload's own", function()
  local model = withDates({ [1] = { [1] = "2026-02-30" }, [2] = { [1] = "2025-12-03" } })
  local result = Night.check(model)
  eq(model.priorities[1].lines[1].awardedAt, "2026-02-30")
  is_true(result.priorities[1] ~= model.priorities[1])
  eq(result.priorities[1].id, "pr-blade")
  eq(#result.priorities[1].lines, 4)
  eq(result.priorities[1].lines[2], model.priorities[1].lines[2])
  eq(result.priorities[2], model.priorities[2])
end)

test("received dates: a priority skipped for a bad line names no date of its own", function()
  local model = withDates({ [1] = { [1] = "bad", [2] = "bad" } })
  model.priorities[1].lines[4] = { k = 99 }
  deep_eq(Night.check(model).rowErrors, { "pr-blade" })
end)

test("received dates: odd values in any line never crash the checks", function()
  local junk = { 0, -1, 1.5, 0 / 0, math.huge, "", " ", "x", string.rep("y", 600), true, false, {}, Json.list(), "\0" }
  for _, value in ipairs(junk) do
    for p = 1, 3 do
      local result = Night.check(withDates({ [p] = { [1] = value } }))
      if result.internal then error("a bug: " .. result.message) end
      is_true(result.ok)
      eq(#result.priorities, 3)
    end
  end
end)

test("received dates: the summary says how many were ignored", function()
  local AT = 1796862600
  local one = Night.check(withDates({ [1] = { [1] = "2026-02-30" } }))
  eq(Night.summary(one, AT + 60, nil).text, "Night of 2026-12-09, copied 1 minute ago: 6 players, 3 priorities. Ignored: 1 received date.")
  local two = Night.check(withDates({ [1] = { [1] = "x", [2] = "2026-11-28" } }))
  is_true(Night.summary(two, AT + 60, nil).text:find("Ignored: 2 received dates.", 1, true) ~= nil)
end)

-- Robustness -----------------------------------------------------------------------------------------------------------

test("something that is not a night is refused, never a crash", function()
  for _, junk in ipairs({ 5, "text", true }) do
    local result = Night.check(junk)
    eq(result.ok, false)
    eq(result.code, "E_PAYLOAD")
    eq(result.internal, nil)
  end
  eq(Night.check(nil).ok, false)
  eq(Night.check(Json.list()).ok, false)
  eq(Night.check({}).ok, false)
  eq(Night.check({ id = "n-1" }).ok, false)
end)

test("a bug inside the checks comes back as an internal E_PAYLOAD, not an error", function()
  local explosive = setmetatable({}, { __index = function() error("boom") end })
  local result = Night.check(explosive)
  eq(result.ok, false)
  eq(result.code, "E_PAYLOAD")
  eq(result.internal, true)
  is_true(result.message:find("internal error", 1, true) ~= nil)
  is_true(result.message:find("|", 1, true) == nil)
end)

-- Every place in a good night, replaced by something odd: the answer may be a refusal or a row error, but never a bug.
test("odd values anywhere never crash the checks", function()
  local junk = { 0, -1, 1.5, 0 / 0, math.huge, "", " ", "x", string.rep("y", 600), true, false, {}, Json.list(), { k = 1 },
    Json.list({ 1 }), "\0", "bad id" }
  local base = nightModel()
  local paths = {}
  local function collect(value, path)
    paths[#paths + 1] = path
    if type(value) == "table" then
      for key, child in pairs(value) do
        local deeper = {}
        for index, step in ipairs(path) do deeper[index] = step end
        deeper[#deeper + 1] = key
        collect(child, deeper)
      end
    end
  end
  collect(base, {})
  is_true(#paths > 100)
  local tried = 0
  for _, path in ipairs(paths) do
    if #path > 0 then
      for _, value in ipairs(junk) do
        local model = nightModel()
        local target = model
        for position = 1, #path - 1 do target = target[path[position]] end
        target[path[#path]] = value
        local result = Night.check(model)
        if result.internal then error("a bug at " .. table.concat(path, "/") .. ": " .. result.message) end
        tried = tried + 1
      end
    end
  end
  is_true(tried > 1500)
end)

-- Reading a string -------------------------------------------------------------------------------------------------

test("Night.read goes from the string to the checked night", function()
  local result = Night.read(read_file(FIXTURES .. "night-small.j.txt"))
  is_true(result.ok)
  eq(#result.roster, 6)
  deep_eq(result.rowErrors, {})
end)

test("Night.read gives the envelope's refusal when the envelope is wrong", function()
  local text = read_file(FIXTURES .. "night-small.j.txt")
  local result = Night.read((text:gsub("Jorren", "Jorrem", 1)))
  eq(result.ok, false)
  eq(result.code, "E_CHECKSUM")
  eq(Night.read(read_file(FIXTURES .. "awards-small.j.txt")).code, "E_KIND")
  eq(Night.read("hello").code, "E_NOT_IM")
end)

test("Night.read gives the content refusal when a header field is wrong", function()
  local result = Night.read(read_file(FIXTURES .. "cases/night-bad-nul-in-by.txt"))
  eq(result.ok, false)
  eq(result.code, "E_PAYLOAD")
  eq(result.internal, nil)
end)

-- The summary ------------------------------------------------------------------------------------------------------

local AT = 1796862600 -- the fixture's "at"

test("the summary of the good night", function()
  local result = Night.check(nightModel())
  local info = Night.summary(result, AT + 7205, "2026-12-09")
  eq(info.text, "Night of 2026-12-09, copied 2 hours ago: 6 players, 3 priorities.")
  eq(info.players, 6)
  eq(info.priorities, 3)
  eq(info.skipped, 0)
  eq(info.age, 7205)
  eq(info.otherDay, false)
  eq(info.old, false)
  deep_eq(info.warnings, {})
end)

test("the summary names what was skipped, with the reason", function()
  local model = nightModel()
  model.priorities[2].lines[#model.priorities[2].lines + 1] = { k = 99 }
  local info = Night.summary(Night.check(model), AT + 7205, "2026-12-09")
  eq(info.text, "Night of 2026-12-09, copied 2 hours ago: 6 players, 2 priorities. "
    .. "1 priority skipped: Cloak of Many Commas, Semicolons; and 10... (line 4: unknown player).")
  eq(info.skipped, 1)
end)

test("the summary shows three skipped priorities and counts the rest", function()
  local model = nightModel()
  for index = 4, 8 do
    model.priorities[index] = { id = "pr-extra-" .. index, item = "Extra " .. index, lines = Json.list({ { k = 99 } }) }
  end
  local info = Night.summary(Night.check(model), AT + 10, "2026-12-09")
  eq(info.skipped, 5)
  eq(info.text, "Night of 2026-12-09, copied just now: 6 players, 3 priorities. 5 priorities skipped: "
    .. "Extra 4 (line 1: unknown player); Extra 5 (line 1: unknown player); Extra 6 (line 1: unknown player) and 2 more.")
end)

test("a skipped priority with no item is shown by its name, and pipes in an item are doubled", function()
  local model = nightModel()
  model.priorities[2].item = "Pipe | Item"
  model.priorities[2].lines[#model.priorities[2].lines + 1] = { k = 99 }
  model.priorities[3] = 4
  local info = Night.summary(Night.check(model), AT, "2026-12-09")
  is_true(info.text:find("Pipe || Item (line 4: unknown player); priority:3 (id is missing or not valid)", 1, true) ~= nil)
  is_true(info.text:find("Pipe | Item", 1, true) == nil)
end)

test("rows that are ignored are counted by kind", function()
  local model = nightModel()
  model.raid.size = 25
  model.roster[3].name = ""
  model.roster[5].name = ""
  model.bosses[2].npcId = 0
  local info = Night.summary(Night.check(model), AT, "2026-12-09")
  is_true(info.text:find("Ignored: the raid, 2 roster entries, 1 boss.", 1, true) ~= nil)
  model.roster[5].name = "Pell"
  is_true(Night.summary(Night.check(model), AT, "2026-12-09").text:find("Ignored: the raid, 1 roster entry, 1 boss.", 1, true) ~= nil)
end)

test("a night without a raid is just a night", function()
  local model = nightModel()
  model.raid = nil
  local info = Night.summary(Night.check(model), AT + 90, "2026-12-09")
  eq(info.text, "Night, copied 1 minute ago: 6 players, 3 priorities.")
  eq(info.otherDay, false)
end)

test("a night for another day only warns", function()
  local info = Night.summary(Night.check(nightModel()), AT + 3600, "2026-12-10")
  eq(info.otherDay, true)
  deep_eq(info.warnings, { "The raid date (2026-12-09) is not today (2026-12-10)." })
  eq(info.text, "Night of 2026-12-09, copied 1 hour ago: 6 players, 3 priorities. The raid date (2026-12-09) is not today (2026-12-10).")
  eq(Night.summary(Night.check(nightModel()), AT + 3600, nil).otherDay, false) -- no date known, no warning
end)

test("a night copied more than 18 hours ago only warns", function()
  local info = Night.summary(Night.check(nightModel()), AT + 18 * 3600 + 1, "2026-12-09")
  eq(info.old, true)
  deep_eq(info.warnings, { "This string was copied more than 18 hours ago." })
  eq(Night.summary(Night.check(nightModel()), AT + 18 * 3600, "2026-12-09").old, false)
  local both = Night.summary(Night.check(nightModel()), AT + 3 * 86400, "2026-12-12")
  eq(#both.warnings, 2)
  is_true(both.text:find("copied 3 days ago", 1, true) ~= nil)
end)

test("the age is told in the largest whole unit", function()
  local result = Night.check(nightModel())
  local function age(seconds) return Night.summary(result, AT + seconds, nil).text:match("copied (.-):") end
  eq(age(-300), "just now") -- a clock that runs a little behind
  eq(age(0), "just now")
  eq(age(59), "just now")
  eq(age(60), "1 minute ago")
  eq(age(119), "1 minute ago")
  eq(age(120), "2 minutes ago")
  eq(age(3599), "59 minutes ago")
  eq(age(3600), "1 hour ago")
  eq(age(7199), "1 hour ago")
  eq(age(86399), "23 hours ago")
  eq(age(86400), "1 day ago")
  eq(age(172800), "2 days ago")
  -- the same words for the line that says what a loot session is filed under
  eq(Night.ago(0), "just now")
  eq(Night.ago(3 * 3600 + 59), "3 hours ago")
  eq(Night.ago(3 * 86400), "3 days ago")
end)
