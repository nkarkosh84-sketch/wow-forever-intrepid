-- Merging copies of the night (IntrepidManager/core/Night.lua, spec draft 6, ADDON-004): what a copy changes in the night the
-- addon has, and what is kept. The two copies are the shared fixtures night-small (the first copy) and night-scoped (a later
-- copy of zone 991 only, with a new player who renumbers the roster). Invented names only. See AGENTS.md.
local ns = load_core({}, "Crc32", "Json", "Envelope", "Ids", "Check", "Night")
local Night, Json = ns.Night, ns.Json

local FIXTURES = SPEC .. "fixtures/"
local SMALL_AT, SCOPED_AT = 1796862600, 1796866200

local function readFixture(name)
  local result = Night.read(read_file(FIXTURES .. name .. ".j.txt"))
  if not result.ok then error(name .. " does not read: " .. tostring(result.message), 2) end
  return result
end

-- night-small with `change` applied to its model first, read as the addon reads a string.
local function smallWith(change)
  local ok, model = Json.decode(read_file(FIXTURES .. "night-small.model.json"))
  if not ok then error(model) end
  change(model)
  local result = Night.check(model)
  if not result.ok then error(result.message, 2) end
  return result
end

local function held(result) return (Night.merge(nil, result, SMALL_AT + 60)) end

local function ids(rows)
  local out = {}
  for index, row in ipairs(rows) do out[index] = row.id end
  return out
end

local function byId(night, id)
  for _, p in ipairs(night.priorities) do
    if p.id == id then return p end
  end
  return nil
end

-- A priority of zone 992, which night-scoped does not cover, naming Zoe (k 4 in night-small, k 5 in night-scoped) and a
-- player who is in night-small only; and a boss of that zone.
local function withZone992(model)
  model.roster[#model.roster + 1] = { k = 7, id = "AbCdEfGhIjKlMnOpQr09", name = "Ves", surname = "Tallow" }
  model.priorities[#model.priorities + 1] = {
    id = "pr-belt", item = "Belt of the Other Wing", itemId = 900004, zoneId = 992,
    lines = Json.list({ { k = 4 }, { k = 7, awarded = true }, { text = "then anyone" } }),
  }
  model.bosses[#model.bosses + 1] = { npcId = 990005, name = "Warden of the Other Wing", zoneId = 992 }
end

test("the scoped copy reads with its scope and each priority's revision", function()
  local result = readFixture("night-scoped")
  eq(#result.rowErrors, 0)
  deep_eq(result.model.scope.zones, { 991 })
  eq(result.priorities[1].rev, 3)
  eq(result.priorities[2].rev, 1)
end)

test("Night.covers: no scope or no zones is the whole phase; with zones, those zones and every priority with no zone", function()
  is_true(Night.covers(nil, { zoneId = 992 }))
  is_true(Night.covers({}, { zoneId = 992 }))
  is_true(Night.covers({ zones = { 991 } }, { zoneId = 991 }))
  is_true(Night.covers({ zones = { 991 } }, {}))
  eq(Night.covers({ zones = { 991 } }, { zoneId = 992 }), false)
  eq(Night.covers({ zones = {} }, { zoneId = 991 }), false)
end)

test("the same priority in two copies with differently numbered rosters has the same signature", function()
  local small, scoped = readFixture("night-small"), readFixture("night-scoped")
  local typedSmall, typedScoped = small.priorities[3], scoped.priorities[3]
  eq(typedSmall.id, "pr-typed")
  eq(Night.signature(typedSmall, small.byK), Night.signature(typedScoped, scoped.byK))
  -- the blade's lines changed order: Mirelle before Jorren
  local bladeSmall, bladeScoped = small.priorities[1], scoped.priorities[1]
  is_true(Night.signature(bladeSmall, small.byK) ~= Night.signature(bladeScoped, scoped.byK))
end)

test("the diff of a later copy: one new, one changed, one removed inside its zone, the rest unchanged", function()
  local d = Night.diff(held(readFixture("night-small")), readFixture("night-scoped"))
  deep_eq(ids(d.added), { "pr-ring" })
  deep_eq(ids(d.changed), { "pr-blade" })
  deep_eq(ids(d.removed), { "pr-cloak" })
  deep_eq(ids(d.kept), {})
  eq(d.unchanged, 1)
  eq(d.skipped, 0)
  eq(d.older, false)
end)

test("a merge keeps the copy's rows, takes the roster, raid and known from it, and remembers what was removed", function()
  local night, d = Night.merge(held(readFixture("night-small")), readFixture("night-scoped"), SCOPED_AT + 60)
  is_true(d ~= nil)
  eq(night.id, "n-8hr3le02yz")
  eq(night.at, SCOPED_AT)
  eq(night.phase, 1)
  deep_eq(night.scope.zones, { 991 })
  eq(#night.roster, 7)
  eq(#night.known, 3)
  eq(night.raid.id, "raid-1209")
  deep_eq(ids(night.priorities), { "pr-blade", "pr-ring", "pr-typed" })
  for _, p in ipairs(night.priorities) do eq(p.from, SCOPED_AT) end
  deep_eq(night.removed, { ["pr-cloak"] = SCOPED_AT })
  eq(night.importedAt, SCOPED_AT + 60)
end)

test("priorities outside the copy's zones stay, their lines renumbered, and a player who left becomes a name", function()
  local before = held(smallWith(withZone992))
  local night, d = Night.merge(before, readFixture("night-scoped"), SCOPED_AT)
  deep_eq(ids(d.kept), { "pr-belt" })
  deep_eq(ids(night.priorities), { "pr-blade", "pr-ring", "pr-typed", "pr-belt" })
  local belt = byId(night, "pr-belt")
  eq(belt.from, SMALL_AT)
  deep_eq(belt.lines[1], { k = 5 })
  deep_eq(belt.lines[2], { name = "Ves Tallow", awarded = true })
  deep_eq(belt.lines[3], { text = "then anyone" })
  -- the held night is not changed
  deep_eq(byId(before, "pr-belt").lines[1], { k = 4 })
  -- the boss of the kept zone stays; the copy's bosses come first
  local npcs = {}
  for index, b in ipairs(night.bosses) do npcs[index] = b.npcId end
  deep_eq(npcs, { 990001, 990002, 990005 })
end)

test("the kept priority's renumbered lines check as the copy's roster says", function()
  local night = Night.merge(held(smallWith(withZone992)), readFixture("night-scoped"), SCOPED_AT)
  local byK = {}
  for _, p in ipairs(night.roster) do byK[p.k] = p end
  local belt = byId(night, "pr-belt")
  eq(byK[belt.lines[1].k].name, "Zo\195\171")
end)

test("a copy with no scope (a Raid Desk before draft 6) covers the whole phase: nothing else is kept", function()
  local copy = readFixture("night-scoped")
  copy.model.scope = nil
  local night, d = Night.merge(held(smallWith(withZone992)), copy, SCOPED_AT)
  deep_eq(ids(d.removed), { "pr-cloak", "pr-belt" })
  deep_eq(ids(night.priorities), { "pr-blade", "pr-ring", "pr-typed" })
  local npcs = {}
  for index, b in ipairs(night.bosses) do npcs[index] = b.npcId end
  deep_eq(npcs, { 990001, 990002 })
end)

test("a copy of another phase replaces the night, with no diff and no removed list", function()
  local copy = readFixture("night-scoped")
  copy.model.phase = 2
  local night, d = Night.merge(held(smallWith(withZone992)), copy, SCOPED_AT)
  eq(d, nil)
  eq(night.phase, 2)
  deep_eq(ids(night.priorities), { "pr-blade", "pr-ring", "pr-typed" })
  deep_eq(night.removed, {})
end)

test("a priority that comes back is no longer counted as removed", function()
  local first = Night.merge(held(readFixture("night-small")), readFixture("night-scoped"), SCOPED_AT)
  eq(first.removed["pr-cloak"], SCOPED_AT)
  local again = readFixture("night-small")
  again.model.at = SCOPED_AT + 600
  local night = Night.merge(first, again, SCOPED_AT + 700)
  eq(night.removed["pr-cloak"], nil)
  eq(night.removed["pr-ring"], SCOPED_AT + 600)
end)

test("a priority the copy holds but could not read is skipped, neither removed nor kept", function()
  local cloak = smallWith(function(model) model.priorities[2].lines[3] = { k = 99 } end)
  eq(cloak.skipped[1].name, "pr-cloak")
  local d = Night.diff(held(readFixture("night-small")), cloak)
  deep_eq(ids(d.removed), {})
  eq(d.skipped, 1)
end)

test("the summary says what changed and what is kept", function()
  local text = Night.summary(readFixture("night-scoped"), SCOPED_AT + 600, nil, held(smallWith(withZone992))).text
  eq(text, "Night of 2026-12-09, copied 10 minutes ago: 7 players, 3 priorities. Changes: 1 new (Ring of the Second Copy), "
    .. "1 changed (Blade of the Fixture), 1 removed (Cloak of Many Commas, Semicolons; and 10...). Kept: 1 priority of zones this "
    .. "copy does not cover.")
end)

test("the summary of the same copy again says there are no changes", function()
  local scoped = readFixture("night-scoped")
  local before = Night.merge(nil, readFixture("night-scoped"), SCOPED_AT)
  local info = Night.summary(scoped, SCOPED_AT + 60, nil, before)
  is_true(info.text:find("No changes.", 1, true) ~= nil)
  eq(info.older, false)
end)

test("the summary warns about a copy older than the night the addon has, and says when another phase replaces it", function()
  local newer = Night.merge(nil, readFixture("night-scoped"), SCOPED_AT)
  local info = Night.summary(readFixture("night-small"), SCOPED_AT + 60, nil, newer)
  eq(info.older, true)
  is_true(info.text:find("This copy is older than the night you have (copied 1 minute ago).", 1, true) ~= nil)
  local other = readFixture("night-small")
  other.model.phase = 2
  local replaced = Night.summary(other, SCOPED_AT + 60, nil, newer)
  is_true(replaced.text:find("It replaces the night you have, which is for another phase.", 1, true) ~= nil)
  eq(replaced.changes, nil)
end)

test("without a held night the summary is what it was before draft 6", function()
  local result = readFixture("night-small")
  eq(Night.summary(result, SMALL_AT + 7200, nil, nil).text, Night.summary(result, SMALL_AT + 7200, nil).text)
  is_true(Night.summary(result, SMALL_AT + 7200, nil).text:find("Changes", 1, true) == nil)
end)

-- Zone names (draft 7) -----------------------------------------------------------------------------------------------------

local function names(night)
  local out = {}
  for index, z in ipairs(night.zones) do out[index] = z.zoneId .. "=" .. z.name end
  return out
end

local BARROW, HALLS = { zoneId = 991, name = "Hollow Test Barrow" }, { zoneId = 992, name = "Sunken Fixture Halls" }

test("the first copy's zone names are kept on the night, A to Z by name; a copy without them keeps none", function()
  local night = held(smallWith(function(model)
    withZone992(model)
    model.zones = Json.list({ HALLS, { zoneId = 991, name = "an Earlier Name" } })
  end))
  deep_eq(names(night), { "991=an Earlier Name", "992=Sunken Fixture Halls" })
  deep_eq(held(readFixture("night-small")).zones, {})
end)

test("a merge: the copy's names win, and a held name stays for a zone the copy does not name while a kept row is in it", function()
  local before = held(smallWith(function(model)
    withZone992(model)
    model.zones = Json.list({ { zoneId = 991, name = "Old Barrow Name" }, HALLS })
  end))
  -- night-scoped covers zone 991 only: the belt of zone 992 is kept, and so is its zone's name
  local copy = readFixture("night-scoped")
  copy.zones = { { zoneId = 991, name = "Hollow Test Barrow" } }
  local night = Night.merge(before, copy, SCOPED_AT)
  deep_eq(names(night), { "991=Hollow Test Barrow", "992=Sunken Fixture Halls" })
  -- a copy that names no zone keeps the held names of zones still in use
  local bare = readFixture("night-scoped")
  bare.zones = {}
  deep_eq(names(Night.merge(before, bare, SCOPED_AT)), { "991=Old Barrow Name", "992=Sunken Fixture Halls" })
end)

test("a merge drops a held name no priority or boss is in any more, and a copy of another phase keeps only its own names", function()
  local before = held(smallWith(function(model)
    withZone992(model)
    model.zones = Json.list({ BARROW, HALLS })
  end))
  -- a copy of the whole phase (no scope) removes the belt and the boss of zone 992 with it
  local whole = readFixture("night-scoped")
  whole.model.scope = nil
  whole.zones = {}
  deep_eq(names(Night.merge(before, whole, SCOPED_AT)), { "991=Hollow Test Barrow" })
  local other = readFixture("night-scoped")
  other.model.phase = 2
  other.zones = { { zoneId = 993, name = "Glass Test Spire" } }
  deep_eq(names(Night.merge(before, other, SCOPED_AT)), { "993=Glass Test Spire" })
end)

test("a held night from a build before 0.0.44 (no zones) or with odd entries merges without a crash", function()
  local before = held(smallWith(withZone992))
  before.zones = nil
  local copy = readFixture("night-scoped")
  copy.zones = { BARROW }
  deep_eq(names(Night.merge(before, copy, SCOPED_AT)), { "991=Hollow Test Barrow" })
  before.zones = { "x", { zoneId = 992 }, { zoneId = "992", name = "Text" }, { zoneId = 992, name = "Sunken Fixture Halls" } }
  deep_eq(names(Night.merge(before, copy, SCOPED_AT)), { "991=Hollow Test Barrow", "992=Sunken Fixture Halls" })
end)

-- A night as a build before 0.0.44 kept it: its merge had no `zones`, and the entry point kept the copy's text with it.
local function keptBy043(text)
  local night = Night.merge(nil, Night.read(text), SCOPED_AT + 60)
  night.zones, night.text = nil, text
  return night
end

test("Night.zonesFromText: a night kept by a build before 0.0.44 gets the zone names of the copy's text it keeps, once", function()
  local text = read_file(FIXTURES .. "night-scoped.j.txt")
  local night = keptBy043(text)
  is_true(Night.zonesFromText(night))
  deep_eq(names(night), { "991=Hollow Test Barrow" })
  -- read once: the night has its names now, and a later call changes nothing
  night.zones[1].name = "Renamed Since"
  eq(Night.zonesFromText(night), false)
  eq(night.zones[1].name, "Renamed Since")
  -- only the zones a priority or boss of the night is in (the copy may name others), A to Z
  local result = smallWith(function(model)
    withZone992(model)
    model.zones = Json.list({ HALLS, { zoneId = 993, name = "Glass Test Spire" }, BARROW })
  end)
  local wider = keptBy043(Night.write(result))
  is_true(Night.zonesFromText(wider))
  deep_eq(names(wider), { "991=Hollow Test Barrow", "992=Sunken Fixture Halls" })
end)

test("Night.zonesFromText: a text with no names or one that does not read leaves the night with none, read once; a night of 0.0.44 or with no text is left as it is", function()
  local plain = keptBy043(read_file(FIXTURES .. "night-small.j.txt"))
  is_true(Night.zonesFromText(plain))
  deep_eq(plain.zones, {})
  eq(Night.zonesFromText(plain), false)
  local broken = keptBy043(read_file(FIXTURES .. "night-scoped.j.txt"))
  broken.text = "IM1:night:j:3:{}:00000000"
  is_true(Night.zonesFromText(broken))
  deep_eq(broken.zones, {})
  -- 0.0.44 keeps `zones` (empty or not) with every import: never read again
  local current = held(readFixture("night-scoped"))
  current.text = read_file(FIXTURES .. "night-scoped.j.txt")
  current.zones = {}
  eq(Night.zonesFromText(current), false)
  deep_eq(current.zones, {})
  -- no text (a copy imported with 0.0.40 or earlier), no night, a text that is not text
  local bare = keptBy043(read_file(FIXTURES .. "night-scoped.j.txt"))
  bare.text = nil
  eq(Night.zonesFromText(bare), false)
  eq(bare.zones, nil)
  eq(Night.zonesFromText(nil), false)
  eq(Night.zonesFromText({ text = 7 }), false)
end)

test("Night.write carries the zone names, without the wrong entries, with and without the council notes", function()
  local result = smallWith(function(model)
    model.zones = Json.list({ BARROW, { zoneId = 0, name = "Bad" }, HALLS })
  end)
  deep_eq(result.rowErrors, { "zone:2" })
  for _, options in ipairs({ {}, { notes = false } }) do
    local again = Night.read(Night.write(result, options))
    eq(again.ok, true)
    deep_eq(again.rowErrors, {})
    eq(#again.zones, 2)
    eq(again.zones[1].name, "Hollow Test Barrow")
    eq(again.zones[2].zoneId, 992)
  end
  -- no names: no field
  is_true(Night.write(readFixture("night-small")):find('"zones":[', 1, true) == nil)
end)

-- Received dates (draft 8) ---------------------------------------------------------------------------------------------------

test("a merge keeps each line's received date: the copy's own, and a kept priority's through its renumbered lines", function()
  local before = held(smallWith(function(model)
    withZone992(model)
    model.priorities[4].lines[2].awardedAt = "2025-12-03" -- Ves Tallow, who is not in night-scoped's roster
    model.priorities[4].lines[1] = { k = 4, awarded = true, awardedAt = "2026-11-28" } -- Zoe, who is k 5 there
  end))
  local copy = readFixture("night-scoped")
  local night = Night.merge(before, copy, SCOPED_AT)
  local belt = byId(night, "pr-belt")
  deep_eq(belt.lines[1], { k = 5, awarded = true, awardedAt = "2026-11-28" })
  deep_eq(belt.lines[2], { name = "Ves Tallow", awarded = true, awardedAt = "2025-12-03" })
  -- the copy's own lines keep theirs, as they came
  for position, line in ipairs(byId(night, "pr-blade").lines) do
    eq(line.awardedAt, copy.priorities[1].lines[position].awardedAt)
  end
end)

test("a copy that changes only a received date changes the priority (its receipt moved); the same date again does not", function()
  local function dated(date)
    return smallWith(function(model) model.priorities[1].lines[1].awardedAt = date end)
  end
  local before = held(dated("2026-11-28"))
  local d = Night.diff(before, dated("2026-12-02"))
  deep_eq(ids(d.changed), { "pr-blade" })
  eq(#Night.diff(before, dated("2026-11-28")).changed, 0)
  -- (the signature tells a date from none)
  is_true(Night.signature(dated("2026-11-28").priorities[1], {}) ~= Night.signature(dated(nil).priorities[1], {}))
end)

test("a date only added or only dropped is no change: the first dated copy over a night held from before draft 8, and back", function()
  local function dated(date, at)
    return smallWith(function(model)
      model.at = at or model.at
      for _, p in ipairs(model.priorities) do
        for _, line in ipairs(p.lines) do
          if line.awarded then line.awardedAt = date end
        end
      end
    end)
  end
  -- night-small before draft 8 (no dates), then the same night from a Raid Desk with draft 8
  local copy = dated("2026-11-28", SCOPED_AT)
  local d = Night.diff(held(dated(nil)), copy)
  deep_eq(ids(d.changed), {})
  eq(d.unchanged, 3)
  local info = Night.summary(copy, SCOPED_AT + 60, nil, held(dated(nil)))
  is_true(info.text:find("No changes.", 1, true) ~= nil)
  is_true(info.text:find("changed", 1, true) == nil)
  -- and a copy without dates over a night that has them (a build before 0.0.46 wrote it again)
  deep_eq(ids(Night.diff(held(dated("2026-11-28")), dated(nil, SCOPED_AT)).changed), {})
  -- a mark still counts: a new receipt with its date over a night with none is a change
  local awarded = smallWith(function(model)
    model.priorities[1].lines[2] = { k = 2, awarded = true, awardedAt = "2026-12-02" }
  end)
  deep_eq(ids(Night.diff(held(dated(nil)), awarded).changed), { "pr-blade" })
end)

test("Night.write carries each received date, with and without the council notes, and leaves out a wrong one", function()
  local result = smallWith(function(model)
    model.priorities[1].lines[1].awardedAt = "2026-11-28"
    model.priorities[2].lines[1].awardedAt = "2026-02-30" -- (left out with the row error pr-cloak/line:1)
  end)
  deep_eq(result.rowErrors, { "pr-cloak/line:1" })
  for _, options in ipairs({ {}, { notes = false } }) do
    local text = Night.write(result, options)
    is_true(text:find('{"k":1,"awarded":true,"awardedAt":"2026-11-28"}', 1, true) ~= nil)
    local again = Night.read(text)
    eq(again.ok, true)
    deep_eq(again.rowErrors, {})
    eq(again.priorities[1].lines[1].awardedAt, "2026-11-28")
    deep_eq(again.priorities[2].lines[1], { name = "Garrick Vole", awarded = true })
  end
end)

-- Writing a night (Night.encode, Night.write) ------------------------------------------------------------------------------

test("Night.encode writes each good night fixture byte for byte from its model", function()
  for _, name in ipairs({ "night-small", "night-empty", "night-scoped" }) do
    local ok, model = Json.decode(read_file(FIXTURES .. name .. ".model.json"))
    if not ok then error(model) end
    eq(Night.encode(model), read_file(FIXTURES .. name .. ".j.txt"))
  end
end)

test("Night.write gives the copy back as it was pasted, and without the council notes when asked", function()
  for _, name in ipairs({ "night-small", "night-scoped" }) do
    local text = read_file(FIXTURES .. name .. ".j.txt")
    eq(Night.write(Night.read(text)), text)
  end
  local stripped = Night.read(Night.write(readFixture("night-small"), { notes = false }))
  eq(stripped.ok, true)
  eq(#stripped.rowErrors, 0)
  eq(stripped.model.id, "n-7fq2kd91xw")
  for _, priority in ipairs(stripped.priorities) do eq(priority.note, nil) end
  -- the note lines are part of the order and stay
  eq(stripped.priorities[1].lines[3].text, "any warlock who didn't get the cloak")
  eq(#stripped.roster, 6)
end)

test("Night.write leaves out the rows that did not pass and fields this build does not know", function()
  local result = smallWith(function(model)
    model.priorities[2].lines[3] = { k = 99 } -- (the cloak is skipped)
    model.priorities[1].future = "a newer Raid Desk's field"
    model.extra = 5
  end)
  local again = Night.read(Night.write(result))
  eq(again.ok, true)
  eq(#again.priorities, 2)
  eq(again.priorities[1].future, nil)
  eq(again.model.extra, nil)
end)
