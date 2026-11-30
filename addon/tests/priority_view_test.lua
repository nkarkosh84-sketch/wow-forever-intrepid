-- The Priorities tab's model (IntrepidManager/core/PriorityView.lua): the night the addon has, under its zones and encounters, with
-- the council notes for whoever may see them, and who sees the tab. The nights are the shared fixture night-small and invented
-- ones. Invented names only.
local ns = load_core({}, "Crc32", "Json", "Envelope", "Names", "Ids", "Check", "Night", "PriorityView")
local Night, PriorityView = ns.Night, ns.PriorityView

local AT = 1796862600

local function night()
  local result = Night.read(read_file(SPEC .. "fixtures/night-small.j.txt"))
  return (Night.merge(nil, result, AT))
end

-- The headings of the list, in order ("zone:Zone 991", "boss:Matron Vexa'ri"), and an item of the list by its id.
local function headings(view)
  local out = {}
  for _, row in ipairs(view.rows) do
    if row.kind ~= "item" then out[#out + 1] = row.kind .. ":" .. row.title end
  end
  return out
end

local function itemOf(view, id)
  for _, item in ipairs(view.items) do
    if item.id == id then return item end
  end
end

test("access: everyone sees the priorities and notes by default; the two other settings narrow it by guild rank", function()
  eq(PriorityView.AUDIENCE, "everyone")
  deep_eq(PriorityView.access(false), { see = true, notes = true })
  deep_eq(PriorityView.access(false, "notes-officers"), { see = true, notes = false })
  deep_eq(PriorityView.access(true, "notes-officers"), { see = true, notes = true })
  deep_eq(PriorityView.access(false, "officers"), { see = false, notes = false })
  deep_eq(PriorityView.access(true, "officers"), { see = true, notes = true })
  -- an unknown setting shows the least
  deep_eq(PriorityView.access(false, "typo"), { see = false, notes = false })
end)

test("the items are under their encounter, in the order of the night's bosses, with no encounter last", function()
  -- (the fixture's copy names no zone and its encounters have no zone part: Zone <id>)
  local view = PriorityView.rows(night(), { notes = true })
  deep_eq(headings(view), { "zone:Zone 991", "boss:Grimtooth the Test Boss", "boss:Matron Vexa'ri", "zone:No zone", "boss:Trash" })
  eq(view.count, 3)
  eq(view.items[1].item, "Blade of the Fixture")
end)

test("each line: its place, the full name and class of a roster character, a name only, a note; marks, dates and tags", function()
  local view = PriorityView.rows(night(), { notes = true, year = 2026 })
  local blade = itemOf(view, "pr-blade")
  eq(blade.note, "Tanks first; then DPS, see |notes| in Discord")
  deep_eq(blade.lines[1], { n = 1, kind = "player", text = "Jorren Ashvale", class = "Warrior", awarded = true,
    awardedAt = "2026-12-02", tag = "RECEIVED Dec 2", tagKind = "received" })
  deep_eq(blade.lines[2], { n = 2, kind = "player", text = "Mirelle Dunmore", class = "Priest", tag = "NEXT UP", tagKind = "next" })
  deep_eq(blade.lines[3], { n = 3, kind = "note", text = "any warlock who didn't get the cloak" })
  eq(blade.awarded, 1)
  eq(blade.next, 2) -- Jorren received; Mirelle is next
  local cloak = itemOf(view, "pr-cloak")
  -- (the fixture's copy gives Garrick's receipt no date)
  deep_eq(cloak.lines[1], { n = 1, kind = "name", text = "Garrick Vole", awarded = true, tag = "RECEIVED", tagKind = "received" })
  deep_eq(cloak.lines[2], { n = 2, kind = "note", text = "Paladins after the raid lead decides", done = true, tag = "DONE",
    tagKind = "done" })
  deep_eq(cloak.lines[3], { n = 3, kind = "player", text = "Zo\195\171 \195\134rinwald", class = "Mage", tag = "NEXT UP",
    tagKind = "next" })
  eq(cloak.next, 3) -- Garrick received, the note is done
  deep_eq(itemOf(view, "pr-typed").lines[1], { n = 1, kind = "name", text = "Garrick Vole", tag = "TOP PICK", tagKind = "next" })
end)

-- Received dates and tags (the loot owner's decisions 1a and 2a of 2026-11-30) ----------------------------------------------------

-- The lines of one priority as PriorityView shows them: { tag or "-", ... }.
local function tags(lines, year)
  local view = PriorityView.rows({ roster = { { k = 1, id = "p1", name = "Jorren", surname = "Ashvale" },
    { k = 2, id = "p2", name = "Mirelle", surname = "Dunmore" } }, priorities = { { id = "pr-x", item = "Test Item", lines = lines } } },
    { year = year or 2026 })
  local out = {}
  for _, row in ipairs(view.items[1].lines) do out[#out + 1] = row.tag or "-" end
  return out, view.items[1]
end

test("tags: the next open line is TOP PICK when it is the first line, NEXT UP after a received one, as on the Raid Desk", function()
  deep_eq(tags({ { k = 1 }, { k = 2 } }), { "TOP PICK", "-" })
  deep_eq(tags({ { k = 1, awarded = true, awardedAt = "2026-11-28" }, { k = 2 }, { k = 1 } }), { "RECEIVED Nov 28", "NEXT UP", "-" })
  deep_eq(tags({ { name = "Garrick Vole", awarded = true }, { name = "Orrin Vale", awarded = true }, { k = 2 } }),
    { "RECEIVED", "RECEIVED", "NEXT UP" })
  -- the next line's tag is gold in the window: its kind says so
  local _, item = tags({ { k = 1 }, { k = 2 } })
  eq(item.lines[1].tagKind, "next")
  eq(item.lines[2].tagKind, nil)
end)

test("tags: a note next is always NEXT UP, even first; a finished note is DONE; a note never shows RECEIVED", function()
  deep_eq(tags({ { text = "Open roll" } }), { "NEXT UP" })
  deep_eq(tags({ { text = "any warlock" }, { k = 1 } }), { "NEXT UP", "-" })
  deep_eq(tags({ { text = "Paladins first", done = true }, { k = 1 } }), { "DONE", "NEXT UP" })
  deep_eq(tags({ { k = 1, awarded = true }, { text = "then anyone" }, { k = 2 } }), { "RECEIVED", "NEXT UP", "-" })
  -- (a note the night says is awarded, which no reader lets through, still shows no receipt)
  is_true(string.find(tags({ { text = "odd", awarded = true, awardedAt = "2026-11-28" }, { k = 2 } })[1], "RECEIVED", 1, true) == nil)
  -- every line received or finished: nothing is next
  deep_eq(tags({ { k = 1, awarded = true }, { text = "done note", done = true } }), { "RECEIVED", "DONE" })
end)

test("tags: a received date shows its year only when it is not this year; without a year known, always", function()
  deep_eq(tags({ { k = 1, awarded = true, awardedAt = "2025-11-28" } }, 2026), { "RECEIVED Nov 28, 2025" })
  deep_eq(tags({ { k = 1, awarded = true, awardedAt = "2026-01-05" } }, 2026), { "RECEIVED Jan 5" })
  deep_eq(tags({ { k = 1, awarded = true, awardedAt = "2026-01-05" } }, 2027), { "RECEIVED Jan 5, 2026" })
  eq(PriorityView.receivedDate("2026-12-09", 2026), "Dec 9")
  eq(PriorityView.receivedDate("2026-12-09", nil), "Dec 9, 2026")
  eq(PriorityView.receivedDate("2024-02-29", 2024), "Feb 29")
end)

test("tags: a received line without a date, or with one that is not a day on the calendar, is RECEIVED with none", function()
  for _, odd in ipairs({ "2026-02-30", "2026-13-01", "2026-11-31", "Nov 28", "2026-11-28 ", "", 20261128, true, {} }) do
    local shown, item = tags({ { k = 1, awarded = true, awardedAt = odd } })
    deep_eq(shown, { "RECEIVED" })
    eq(item.lines[1].awardedAt, nil)
  end
  -- a date on a line that is not received never shows
  local shown, item = tags({ { k = 1, awardedAt = "2026-11-28" } })
  deep_eq(shown, { "TOP PICK" })
  eq(item.lines[1].awardedAt, nil)
end)

test("tags: the date is the line's own: a player listed twice and received once has it on the first listing only", function()
  local shown, item = tags({ { k = 1, awarded = true, awardedAt = "2026-11-21" }, { k = 2, awarded = true, awardedAt = "2026-12-02" },
    { k = 1 } })
  deep_eq(shown, { "RECEIVED Nov 21", "RECEIVED Dec 2", "NEXT UP" })
  eq(item.lines[1].awardedAt, "2026-11-21")
  eq(item.lines[3].awardedAt, nil)
end)

test("received dates: the calendar rule is Check.isCalendarDate's", function()
  local checks = load_core({}, "Json", "Envelope", "Check").Check
  for _, text in ipairs({ "2026-11-28", "2024-02-29", "2000-02-29", "1900-02-29", "2026-02-29", "2026-04-31", "2026-12-31",
    "2026-00-01", "2026-01-00", "2026-1-01", "0000-02-29", "9999-12-31", "x", "" }) do
    eq(PriorityView.receivedDate(text, 2026) ~= nil, checks.isCalendarDate(text))
  end
end)

test("without notes, no item carries its council note", function()
  local view = PriorityView.rows(night(), { notes = false })
  eq(#view.items, 3)
  for _, item in ipairs(view.items) do eq(item.note, nil) end
end)

test("the player's own lines are marked, and an item counts as theirs only while a line of theirs is not awarded", function()
  local view = PriorityView.rows(night(), { notes = true, me = "mirelle  DUNMORE" })
  local blade = itemOf(view, "pr-blade")
  eq(blade.lines[2].me, true)
  eq(blade.mine, true)
  eq(view.mine, 1)
  -- Jorren's first line is awarded, the second is not: the blade is still his
  local jorren = PriorityView.rows(night(), { me = "Jorren Ashvale" })
  eq(itemOf(jorren, "pr-blade").mine, true)
  -- Garrick Vole's line on the cloak is awarded; on the item typed by hand it is not
  local garrick = PriorityView.rows(night(), { me = "Garrick Vole" })
  eq(itemOf(garrick, "pr-cloak").mine, false)
  eq(itemOf(garrick, "pr-typed").mine, true)
  eq(garrick.mine, 1)
end)

test("items are A to Z within an encounter; encounters no boss names come after the bosses, A to Z, and Other last", function()
  local n = night()
  n.priorities[#n.priorities + 1] = { id = "pr-a", item = "Amulet", encounter = "Grimtooth the Test Boss", lines = {} }
  n.priorities[#n.priorities + 1] = { id = "pr-z", item = "Zweihander", encounter = "Zealot Room", lines = {} }
  n.priorities[#n.priorities + 1] = { id = "pr-b", item = "Bracers", encounter = "Armory", lines = {} }
  n.priorities[#n.priorities + 1] = { id = "pr-e", item = "Earring", encounter = "", lines = {} }
  local view = PriorityView.rows(n, {})
  deep_eq(headings(view), { "zone:Zone 991", "boss:Grimtooth the Test Boss", "boss:Matron Vexa'ri", "zone:No zone", "boss:Armory",
    "boss:Trash", "boss:Zealot Room", "boss:Other" })
  eq(view.items[1].item, "Amulet")
  eq(view.items[2].item, "Blade of the Fixture")
end)

test("no night, or an odd one, gives no rows and never raises", function()
  deep_eq(PriorityView.rows(nil, {}).rows, {})
  eq(PriorityView.rows({ priorities = { "x", { id = "p", item = "Odd", lines = { { k = 99 } } } } }, {}).items[1].lines[1].text, "?")
end)

test("the headline: when the newest copy was made and how many priorities, or that there are none", function()
  eq(PriorityView.headline(night(), AT + 7200), "Copied 2 hours ago: 3 priorities.")
  eq(PriorityView.headline(nil, AT), "No priorities in the addon yet.")
  eq(PriorityView.headline({ priorities = {} }, AT), "No priorities in the addon yet.")
end)

-- The zone dropdown, the headings, the checkboxes and the saved choices (the loot owner's decisions of 2026-11-30) ------------

local DOT = " \194\183 " -- the Raid Desk's "<zone> . <boss>"

-- A night with zones resolved every way, and every kind of list. Invented names only.
local function browserNight()
  return {
    at = AT, phase = 1,
    zones = { { zoneId = 991, name = "Hollow Test Barrow" }, { zoneId = 992, name = "Sunken Fixture Halls" } },
    roster = {
      { k = 1, id = "p1", name = "Jorren", surname = "Ashvale", class = "Warrior" },
      { k = 2, id = "p2", name = "Mirelle", surname = "Dunmore", class = "Priest" },
    },
    bosses = {
      { npcId = 990001, name = "Grimtooth the Test Boss", zoneId = 991 },
      { npcId = 990002, name = "Matron Vexa'ri", zoneId = 991 },
      { npcId = 990005, name = "Warden of the Other Wing", zoneId = 992 },
      { npcId = 990006, name = "Twin Echo", zoneId = 992 },
      { npcId = 990007, name = "Twin Echo", zoneId = 993 },
    },
    priorities = {
      -- its own zoneId; Jorren received, Mirelle is next
      { id = "pr-blade", item = "Blade of the Fixture", itemId = 900001, zoneId = 991, npcId = 990001,
        encounter = "Hollow Test Barrow" .. DOT .. "Grimtooth the Test Boss", note = "Tanks first",
        lines = { { k = 1, awarded = true }, { k = 2 } } },
      -- no zoneId: the boss with its npcId; nobody listed
      { id = "pr-amulet", item = "Amulet of Spare Parts", itemId = 900002, npcId = 990001, encounter = "Grimtooth the Test Boss",
        lines = {} },
      -- no zoneId or npcId: the boss named as its encounter; everyone received
      { id = "pr-cloak", item = "Cloak of Many Commas", itemId = 900003, encounter = "Matron Vexa'ri",
        lines = { { k = 1, awarded = true }, { name = "Garrick Vole", awarded = true } } },
      -- the boss after the Raid Desk's dot; only an open note
      { id = "pr-girdle", item = "Girdle of the Other Wing", itemId = 900004,
        encounter = "Sunken Fixture Halls" .. DOT .. "Warden of the Other Wing", lines = { { text = "Open roll" } } },
      -- a boss name two zones have: no zone; only a finished note
      { id = "pr-ring", item = "Ring of Echoes", itemId = 900005, encounter = "Twin Echo", lines = { { text = "Open roll", done = true } } },
      -- a zone the copy does not name, named by its encounter's zone part; Mirelle not received, a finished note
      { id = "pr-boots", item = "Boots of the Glass Spire", itemId = 900006, zoneId = 993, encounter = "Glass Spire" .. DOT .. "Shard Lord",
        lines = { { k = 2 }, { text = "then healers", done = true } } },
      -- no encounter and no zone, typed by hand (no itemId); a finished note and a received player
      { id = "pr-trinket", item = "Trinket Typed by Hand", encounter = "", lines = { { text = "Raid lead", done = true }, { k = 1, awarded = true } } },
      -- Mirelle received; an open note after her
      { id = "pr-helm", item = "Helm of Second Thoughts", itemId = 900008, zoneId = 991, encounter = "Hollow Test Barrow" .. DOT .. "Matron Vexa'ri",
        lines = { { k = 2, awarded = true }, { text = "any priest" } } },
      -- Mirelle on a name-only line
      { id = "pr-bracers", item = "Bracers of Wet Ink", itemId = 900009, zoneId = 992,
        encounter = "Sunken Fixture Halls" .. DOT .. "Warden of the Other Wing", lines = { { name = "Mirelle Dunmore" } } },
    },
  }
end

local function rowsOf(view)
  local out = {}
  for index, row in ipairs(view.rows) do
    if row.kind == "item" then
      out[index] = string.rep("  ", row.level) .. row.id
    else
      out[index] = string.rep("  ", row.level) .. row.kind .. ":" .. row.title .. " " .. row.count .. (row.closed and " closed" or "")
    end
  end
  return out
end

local function zoneOfItems(view)
  local out = {}
  for _, item in ipairs(view.items) do out[item.id] = item.zone end
  return out
end

local function itemIds(view)
  local out = {}
  for index, item in ipairs(view.items) do out[index] = item.id end
  return out
end

test("a priority's zone: its zoneId, else the boss with its npcId, else the boss named as its encounter, else no zone", function()
  local zones = zoneOfItems(PriorityView.rows(browserNight(), {}, {}))
  eq(zones["pr-blade"], 991)    -- its own zoneId
  eq(zones["pr-amulet"], 991)   -- the boss with the same npcId
  eq(zones["pr-cloak"], 991)    -- the boss named as its encounter
  eq(zones["pr-girdle"], 992)   -- the boss named after the Raid Desk's dot
  eq(zones["pr-ring"], "none")  -- two zones have a boss of that name
  eq(zones["pr-boots"], 993)    -- a zone the copy does not name
  eq(zones["pr-trinket"], "none")
  eq(zones["pr-bracers"], 992)
end)

test("the zone resolution: its own zoneId wins over its boss, and a boss without a zone says nothing", function()
  local n = browserNight()
  n.priorities = { { id = "pr-x", item = "X", zoneId = 992, npcId = 990001, encounter = "Grimtooth the Test Boss", lines = {} },
    { id = "pr-y", item = "Y", npcId = 990009, encounter = "Unzoned Boss", lines = {} } }
  n.bosses[#n.bosses + 1] = { npcId = 990009, name = "Unzoned Boss" }
  local zones = zoneOfItems(PriorityView.rows(n, {}, {}))
  eq(zones["pr-x"], 992)
  eq(zones["pr-y"], "none")
end)

test("the dropdown: All zones, then the zones A to Z by name (the copy's, else their encounters'), then No zone", function()
  local zones = PriorityView.zones(browserNight())
  local shown, ids, counts = {}, {}, {}
  for index, zone in ipairs(zones) do
    shown[index], ids[index], counts[index] = zone.title, zone.id == nil and "all" or zone.id, zone.count
  end
  deep_eq(shown, { "All zones", "Glass Spire", "Hollow Test Barrow", "Sunken Fixture Halls", "No zone" })
  deep_eq(ids, { "all", 993, 991, 992, "none" })
  eq(counts[3], 4)
  eq(counts[5], 2)
  -- the copy's name sorts by the name too
  local n = browserNight()
  n.zones[#n.zones + 1] = { zoneId = 993, name = "Amber Test Vault" }
  eq(PriorityView.zones(n)[2].title, "Amber Test Vault")
  -- No zone only when a priority has none
  local zoned = browserNight()
  zoned.priorities = { zoned.priorities[1], zoned.priorities[6] }
  deep_eq({ PriorityView.zones(zoned)[2].title, PriorityView.zones(zoned)[3].title, PriorityView.zones(zoned)[4] },
    { "Glass Spire", "Hollow Test Barrow", nil })
  -- no night: only All zones
  eq(#PriorityView.zones(nil), 1)
end)

test("a zone with a blank or missing name in the copy falls back to its encounters, then Zone <id>; the copy's first name wins", function()
  local n = browserNight()
  n.zones = { { zoneId = 991, name = "  " }, { zoneId = 992, name = "Sunken Fixture Halls" }, { zoneId = 992, name = "Later" }, "odd" }
  local shown = {}
  for index, zone in ipairs(PriorityView.zones(n)) do shown[index] = zone.title end
  deep_eq(shown, { "All zones", "Glass Spire", "Hollow Test Barrow", "Sunken Fixture Halls", "No zone" })
  -- zone 991's encounters without their zone part: nothing names it
  n.priorities[1].encounter, n.priorities[8].encounter = "Grimtooth the Test Boss", "Matron Vexa'ri"
  shown = {}
  for index, zone in ipairs(PriorityView.zones(n)) do shown[index] = zone.title end
  deep_eq(shown, { "All zones", "Glass Spire", "Sunken Fixture Halls", "Zone 991", "No zone" })
  n.zones = nil -- a night stored by a build before 0.0.44
  eq(PriorityView.zones(n)[4].title, "Zone 991")
end)

test("a remembered zone the night does not have falls back to All zones", function()
  local n = browserNight()
  eq(PriorityView.zoneChoice(n, 992), 992)
  eq(PriorityView.zoneChoice(n, "none"), "none")
  eq(PriorityView.zoneChoice(n, 995), nil)
  eq(PriorityView.zoneChoice(n, nil), nil)
  eq(PriorityView.rows(n, {}, { zone = 995 }).zone, nil)
  n.priorities = { n.priorities[1] }
  eq(PriorityView.zoneChoice(n, "none"), nil)
end)

test("All zones: a heading for each zone, its bosses under it in the night's boss order, then the items A to Z", function()
  local view = PriorityView.rows(browserNight(), {}, {})
  deep_eq(rowsOf(view), {
    "zone:Glass Spire 1",
    "  boss:Shard Lord 1",
    "    pr-boots",
    "zone:Hollow Test Barrow 4",
    "  boss:Grimtooth the Test Boss 2",
    "    pr-amulet",
    "    pr-blade",
    "  boss:Matron Vexa'ri 2",
    "    pr-cloak",
    "    pr-helm",
    "zone:Sunken Fixture Halls 2",
    "  boss:Warden of the Other Wing 2",
    "    pr-bracers",
    "    pr-girdle",
    "zone:No zone 2",
    "  boss:Twin Echo 1",
    "    pr-ring",
    "  boss:Other 1",
    "    pr-trinket",
  })
  eq(view.zone, nil)
  eq(view.count, 9)
  eq(view.inZone, 9)
  eq(view.shown, 9)
  deep_eq(itemIds(view), { "pr-boots", "pr-amulet", "pr-blade", "pr-cloak", "pr-helm", "pr-bracers", "pr-girdle", "pr-ring", "pr-trinket" })
end)

test("a boss heading drops the zone's name in front only when it is the zone it is under", function()
  local view = PriorityView.rows(browserNight(), {}, {})
  local bosses = {}
  for _, row in ipairs(view.rows) do if row.kind == "boss" then bosses[#bosses + 1] = row.title end end
  -- the blade's "Hollow Test Barrow . Grimtooth the Test Boss" joins the amulet's "Grimtooth the Test Boss"; the boots' zone 993 is
  -- named by their own zone part, so they show the boss alone
  deep_eq(bosses, { "Shard Lord", "Grimtooth the Test Boss", "Matron Vexa'ri", "Warden of the Other Wing", "Twin Echo", "Other" })
  eq(itemOf(view, "pr-blade").boss, "Grimtooth the Test Boss")
  eq(itemOf(view, "pr-boots").boss, "Shard Lord")
end)

-- Zone names from the encounters (the loot owner's game check of 0.0.44: a copy from the Raid Desk before spec draft 7 names no
-- zone, and the headings said "Zone <id>" with "<zone> . <boss>" under it) -------------------------------------------------------

local function titlesOf(zones)
  local out = {}
  for index, zone in ipairs(zones) do out[index] = zone.title end
  return out
end

-- A night of one zone (995) the copy does not name, a priority for each encounter given, nobody listed. Invented names only.
local function vaultNight(encounters)
  local priorities = {}
  for index, encounter in ipairs(encounters) do
    priorities[index] = { id = "pr-" .. index, item = "Item " .. index, zoneId = 995, encounter = encounter, lines = {} }
  end
  return { at = AT, priorities = priorities }
end

test("a zone the copy does not name is named by its encounters' zone part: its heading, its dropdown entry, bosses without it", function()
  local n = browserNight()
  n.zones = nil -- (a copy made by a Raid Desk before spec draft 7)
  local view = PriorityView.rows(n, {}, {})
  deep_eq(rowsOf(view), {
    "zone:Glass Spire 1",
    "  boss:Shard Lord 1",
    "    pr-boots",
    "zone:Hollow Test Barrow 4",
    "  boss:Grimtooth the Test Boss 2",
    "    pr-amulet",
    "    pr-blade",
    "  boss:Matron Vexa'ri 2",
    "    pr-cloak",
    "    pr-helm",
    "zone:Sunken Fixture Halls 2",
    "  boss:Warden of the Other Wing 2",
    "    pr-bracers",
    "    pr-girdle",
    "zone:No zone 2",
    "  boss:Twin Echo 1",
    "    pr-ring",
    "  boss:Other 1",
    "    pr-trinket",
  })
  -- the dropdown says the same names, A to Z
  deep_eq(titlesOf(view.zones), { "All zones", "Glass Spire", "Hollow Test Barrow", "Sunken Fixture Halls", "No zone" })
  deep_eq(titlesOf(PriorityView.zones(n)), titlesOf(view.zones))
  -- one zone: its bosses without the zone part, keyed by the boss alone
  local one = PriorityView.rows(n, {}, { zone = 993 })
  deep_eq(rowsOf(one), { "boss:Shard Lord 1", "  pr-boots" })
  eq(one.rows[1].key, "b:993|shard lord")
  eq(itemOf(one, "pr-boots").boss, "Shard Lord")
  eq(PriorityView.zoneChoice(n, 993), 993)
end)

test("a zone's name from its encounters: the zone part most of its priorities say, shown as the first of them wrote it, trimmed", function()
  -- two say the upper vault (in two spellings), one the lower (first in the night, and first A to Z); the boss of the one that says
  -- another zone keeps its whole text
  local view = PriorityView.rows(vaultNight({ "Lower Test Vault" .. DOT .. "Keeper", "  Upper Test Vault " .. DOT .. "Warden",
    "upper  TEST vault" .. DOT .. "Keeper" }), {}, {})
  deep_eq(rowsOf(view), {
    "zone:Upper Test Vault 3",
    "  boss:Keeper 1", "    pr-3",
    "  boss:Lower Test Vault" .. DOT .. "Keeper 1", "    pr-1",
    "  boss:Warden 1", "    pr-2",
  })
  eq(view.zones[2].title, "Upper Test Vault")
  -- the majority wins wherever it is in the night
  local later = PriorityView.rows(vaultNight({ "Lower Test Vault" .. DOT .. "Keeper", "Lower Test Vault" .. DOT .. "Warden",
    "Upper Test Vault" .. DOT .. "Keeper", "Upper Test Vault" .. DOT .. "Warden", "Upper Test Vault" .. DOT .. "Gate" }), {}, {})
  eq(later.rows[1].title, "Upper Test Vault")
  eq(later.zones[2].title, "Upper Test Vault")
  -- a priority with no zone part names nothing, and does not count against the one that does
  local bossOnly = PriorityView.rows(vaultNight({ "Keeper", "Warden", "Upper Test Vault" .. DOT .. "Gate" }), {}, {})
  eq(bossOnly.rows[1].title, "Upper Test Vault")
  deep_eq(rowsOf(bossOnly), { "zone:Upper Test Vault 3", "  boss:Gate 1", "    pr-3", "  boss:Keeper 1", "    pr-1",
    "  boss:Warden 1", "    pr-2" })
end)

test("a zone's name from its encounters: on a tie, the first A to Z as the text is compared, in any order of the night", function()
  for _, encounters in ipairs({
    { "Upper Test Vault" .. DOT .. "Keeper", "Lower Test Vault" .. DOT .. "Warden" },
    { "Lower Test Vault" .. DOT .. "Warden", "Upper Test Vault" .. DOT .. "Keeper" },
    { "Upper Test Vault" .. DOT .. "Keeper", "Upper Test Vault" .. DOT .. "Gate", "Lower Test Vault" .. DOT .. "Warden",
      "Lower Test Vault" .. DOT .. "Gate" },
  }) do
    local view = PriorityView.rows(vaultNight(encounters), {}, {})
    eq(view.rows[1].title, "Lower Test Vault")
    eq(view.zones[2].title, "Lower Test Vault")
  end
  -- compared without case: "lower" comes before "Upper" (byte by byte, "U" would come first)
  eq(PriorityView.zones(vaultNight({ "Upper Test Vault" .. DOT .. "Keeper", "lower test vault" .. DOT .. "Warden" }))[2].title,
    "lower test vault")
end)

test("the copy's name wins over the encounters'; a boss whose zone part is not the zone's name keeps its whole encounter", function()
  local n = browserNight()
  -- the copy names zone 993 otherwise than the boots' encounter does, and names neither 991 nor 992
  n.zones = { { zoneId = 993, name = "Amber Test Vault" } }
  local view = PriorityView.rows(n, {}, {})
  deep_eq(titlesOf(view.zones), { "All zones", "Amber Test Vault", "Hollow Test Barrow", "Sunken Fixture Halls", "No zone" })
  eq(view.rows[1].title, "Amber Test Vault")
  eq(view.rows[2].title, "Glass Spire" .. DOT .. "Shard Lord")
  eq(view.rows[2].key, "b:993|glass spire \194\183 shard lord")
  -- the encounters name 991 and 992, so their bosses drop the zone part
  eq(itemOf(view, "pr-blade").boss, "Grimtooth the Test Boss")
  eq(itemOf(view, "pr-bracers").boss, "Warden of the Other Wing")
  -- in a zone named by its encounters, the one that says another zone keeps its whole text
  n.priorities[#n.priorities + 1] = { id = "pr-stray", item = "Stray Locket", zoneId = 991,
    encounter = "Glass Spire" .. DOT .. "Grimtooth the Test Boss", lines = {} }
  local stray = PriorityView.rows(n, {}, { zone = 991 })
  eq(stray.zones[3].title, "Hollow Test Barrow")
  eq(itemOf(stray, "pr-stray").boss, "Glass Spire" .. DOT .. "Grimtooth the Test Boss")
  eq(itemOf(stray, "pr-blade").boss, "Grimtooth the Test Boss")
end)

test("a zone whose encounters have no zone part (or an empty one) stays Zone <id>, beside a zone its encounters name", function()
  local n = browserNight()
  n.zones = nil
  n.priorities[1].encounter = "Grimtooth the Test Boss"          -- the blade, zone 991
  n.priorities[8].encounter = DOT .. "Matron Vexa'ri"            -- the helm, zone 991: a dot with nothing before it
  n.priorities[#n.priorities + 1] = { id = "pr-blank", item = "Blank Charm", zoneId = 991, encounter = "   ", lines = {} }
  n.priorities[#n.priorities + 1] = { id = "pr-odd", item = "Odd Charm", zoneId = 991, encounter = 7, lines = {} }
  local view = PriorityView.rows(n, {}, {})
  deep_eq(titlesOf(view.zones), { "All zones", "Glass Spire", "Sunken Fixture Halls", "Zone 991", "No zone" })
  local zoneHeadings = {}
  for _, row in ipairs(view.rows) do if row.kind == "zone" then zoneHeadings[#zoneHeadings + 1] = row.title end end
  deep_eq(zoneHeadings, { "Glass Spire", "Sunken Fixture Halls", "Zone 991", "No zone" })
  -- with no name to drop, the helm's text stays as the Raid Desk wrote it (trimmed)
  eq(itemOf(view, "pr-helm").boss, "\194\183 Matron Vexa'ri")
  -- the fixture night: no zone part anywhere
  eq(PriorityView.zones(night())[2].title, "Zone 991")
end)

test("a zone's name never changes with Hide completed & unassigned, Only mine or the zone picked: every priority counts", function()
  -- two received (complete) priorities say the lower vault; the one Mirelle is open on says the upper one
  local n = vaultNight({ "Lower Test Vault" .. DOT .. "Keeper", "Lower Test Vault" .. DOT .. "Warden", "Upper Test Vault" .. DOT .. "Gate" })
  n.roster = { { k = 2, id = "p2", name = "Mirelle", surname = "Dunmore", class = "Priest" } }
  n.priorities[1].lines = { { name = "Garrick Vole", awarded = true } }
  n.priorities[2].lines = { { name = "Garrick Vole", awarded = true } }
  n.priorities[3].lines = { { k = 2 } }
  n.priorities[4] = { id = "pr-other", item = "Elsewhere Ring", zoneId = 996, encounter = "Zenith Test Keep" .. DOT .. "Gatekeeper",
    lines = { { name = "Garrick Vole" } } }
  local me = { me = "Mirelle Dunmore" }
  local expected = { "zone:Lower Test Vault 1", "  boss:Upper Test Vault" .. DOT .. "Gate 1", "    pr-3" }
  for _, state in ipairs({ { hide = true }, { mine = true } }) do
    local view = PriorityView.rows(n, me, state)
    local shown = rowsOf(view)
    deep_eq({ shown[1], shown[2], shown[3] }, expected)
    deep_eq(titlesOf(view.zones), { "All zones", "Lower Test Vault", "Zenith Test Keep" })
  end
  -- another zone picked: the dropdown still names this one the same way
  local other = PriorityView.rows(n, me, { zone = 996, hide = true, mine = false })
  deep_eq(titlesOf(other.zones), { "All zones", "Lower Test Vault", "Zenith Test Keep" })
  deep_eq(rowsOf(other), { "boss:Gatekeeper 1", "  pr-other" })
  -- and with this zone picked and both boxes on
  local both = PriorityView.rows(n, me, { zone = 995, hide = true, mine = true })
  deep_eq(rowsOf(both), { "boss:Upper Test Vault" .. DOT .. "Gate 1", "  pr-3" })
  eq(both.zones[2].title, "Lower Test Vault")
end)

test("No zone keeps every encounter whole, even one whose zone part names a zone of the night", function()
  local n = browserNight()
  n.zones = nil
  -- no zoneId, and no boss of the night is named Shard Lord: no zone
  n.priorities[#n.priorities + 1] = { id = "pr-lost", item = "Lost Shard", encounter = "Glass Spire" .. DOT .. "Shard Lord", lines = {} }
  n.priorities[#n.priorities + 1] = { id = "pr-lost2", item = "Lost Buckle", encounter = "Hollow Test Barrow" .. DOT .. "Nobody Here",
    lines = {} }
  local view = PriorityView.rows(n, {}, {})
  eq(itemOf(view, "pr-lost").zone, "none")
  eq(itemOf(view, "pr-lost").boss, "Glass Spire" .. DOT .. "Shard Lord")
  eq(itemOf(view, "pr-lost2").boss, "Hollow Test Barrow" .. DOT .. "Nobody Here")
  -- while under the zone its own encounter names, the boots show the boss alone
  eq(itemOf(view, "pr-boots").boss, "Shard Lord")
  deep_eq(rowsOf(PriorityView.rows(n, {}, { zone = "none" })), {
    "boss:Twin Echo 1", "  pr-ring",
    "boss:Glass Spire" .. DOT .. "Shard Lord 1", "  pr-lost",
    "boss:Hollow Test Barrow" .. DOT .. "Nobody Here 1", "  pr-lost2",
    "boss:Other 1", "  pr-trinket",
  })
  -- and the lost ones do not name a zone or change one's name
  deep_eq(titlesOf(view.zones), { "All zones", "Glass Spire", "Hollow Test Barrow", "Sunken Fixture Halls", "No zone" })
end)

test("one zone: its boss headings, then its items; No zone shows the priorities with none", function()
  deep_eq(rowsOf(PriorityView.rows(browserNight(), {}, { zone = 992 })), {
    "boss:Warden of the Other Wing 2",
    "  pr-bracers",
    "  pr-girdle",
  })
  local none = PriorityView.rows(browserNight(), {}, { zone = "none" })
  deep_eq(rowsOf(none), { "boss:Twin Echo 1", "  pr-ring", "boss:Other 1", "  pr-trinket" })
  eq(none.zone, "none")
  eq(none.inZone, 2)
  eq(none.count, 9)
end)

test("item rows carry the item's fields, its itemId (none when typed by hand) and its zone", function()
  local view = PriorityView.rows(browserNight(), { notes = true, me = "Mirelle Dunmore" }, {})
  local blade, trinket = itemOf(view, "pr-blade"), itemOf(view, "pr-trinket")
  eq(blade.kind, "item")
  eq(blade.level, 2)
  eq(blade.item, "Blade of the Fixture")
  eq(blade.itemId, 900001)
  eq(blade.zone, 991)
  eq(blade.note, "Tanks first")
  eq(blade.mine, true)
  eq(blade.next, 2)
  deep_eq(blade.lines[1], { n = 1, kind = "player", text = "Jorren Ashvale", class = "Warrior", awarded = true, tag = "RECEIVED",
    tagKind = "received" })
  deep_eq(blade.lines[2], { n = 2, kind = "player", text = "Mirelle Dunmore", class = "Priest", me = true, tag = "NEXT UP",
    tagKind = "next" })
  eq(trinket.itemId, nil)
  eq(trinket.zone, "none")
  eq(itemOf(PriorityView.rows(browserNight(), { notes = false }, {}), "pr-blade").note, nil)
end)

test("Hide completed & unassigned against every kind of list", function()
  local function progress(lines)
    local item = { lines = {} }
    for n, line in ipairs(lines) do
      item.lines[n] = { kind = line.text and "note" or (line.name and "name" or "player"), awarded = line.awarded, done = line.done }
    end
    return PriorityView.progress(item)
  end
  deep_eq(progress({}), { unassigned = true, complete = false })                                          -- nobody listed
  deep_eq(progress({ { k = 1, awarded = true }, { name = "Garrick Vole", awarded = true } }), { unassigned = false, complete = true })
  deep_eq(progress({ { k = 1, awarded = true }, { k = 2 } }), { unassigned = false, complete = false })     -- one not received
  deep_eq(progress({ { name = "Garrick Vole" } }), { unassigned = false, complete = false })
  deep_eq(progress({ { text = "Open roll" } }), { unassigned = false, complete = false })                  -- an open note only
  deep_eq(progress({ { text = "Open roll", done = true } }), { unassigned = false, complete = true })      -- a finished note only
  deep_eq(progress({ { text = "Raid lead", done = true }, { k = 1, awarded = true } }), { unassigned = false, complete = true })
  deep_eq(progress({ { k = 2 }, { text = "then healers", done = true } }), { unassigned = false, complete = false })
  deep_eq(progress({ { k = 2, awarded = true }, { text = "any priest" } }), { unassigned = false, complete = false })
  -- in the list: the amulet (nobody), the cloak (all received), the ring (a finished note) and the trinket go; the girdle (an
  -- open note only), the helm (an open note after a received player) and the boots stay
  local view = PriorityView.rows(browserNight(), {}, { hide = true })
  deep_eq(itemIds(view), { "pr-boots", "pr-blade", "pr-helm", "pr-bracers", "pr-girdle" })
  deep_eq(rowsOf(view), {
    "zone:Glass Spire 1",
    "  boss:Shard Lord 1",
    "    pr-boots",
    "zone:Hollow Test Barrow 2",
    "  boss:Grimtooth the Test Boss 1",
    "    pr-blade",
    "  boss:Matron Vexa'ri 1",
    "    pr-helm",
    "zone:Sunken Fixture Halls 2",
    "  boss:Warden of the Other Wing 2",
    "    pr-bracers",
    "    pr-girdle",
  })
  eq(view.count, 9)
  eq(view.shown, 5)
end)

test("Only mine: the items the player is on and has not received, under their headings", function()
  local view = PriorityView.rows(browserNight(), { me = "mirelle  DUNMORE" }, { mine = true })
  -- the blade and the boots (a roster line), the bracers (a name-only line); not the helm, which she received
  deep_eq(itemIds(view), { "pr-boots", "pr-blade", "pr-bracers" })
  deep_eq(rowsOf(view), {
    "zone:Glass Spire 1", "  boss:Shard Lord 1", "    pr-boots",
    "zone:Hollow Test Barrow 1", "  boss:Grimtooth the Test Boss 1", "    pr-blade",
    "zone:Sunken Fixture Halls 1", "  boss:Warden of the Other Wing 1", "    pr-bracers",
  })
  eq(view.mine, 3)
end)

test("both checkboxes together, and in one zone", function()
  local n = browserNight()
  n.priorities[#n.priorities + 1] = { id = "pr-done", item = "Done Gauntlets", zoneId = 991, encounter = "Matron Vexa'ri",
    lines = { { k = 2, awarded = true } } }
  local view = PriorityView.rows(n, { me = "Mirelle Dunmore" }, { mine = true, hide = true })
  deep_eq(itemIds(view), { "pr-boots", "pr-blade", "pr-bracers" })
  local one = PriorityView.rows(n, { me = "Mirelle Dunmore" }, { mine = true, hide = true, zone = 991 })
  deep_eq(rowsOf(one), { "boss:Grimtooth the Test Boss 1", "  pr-blade" })
  eq(one.inZone, 5)
  eq(one.shown, 1)
end)

test("why nothing shows: Only mine, or Hide completed & unassigned; nothing when the zone has no priorities", function()
  local n = browserNight()
  eq(PriorityView.rows(n, { me = "Nobody Atall" }, { mine = true }).empty, "mine")
  eq(PriorityView.rows(n, { me = "Nobody Atall" }, { mine = true, hide = true }).empty, "mine")
  eq(PriorityView.rows(n, {}, { hide = true, zone = "none" }).empty, "hide")
  eq(PriorityView.rows(n, {}, {}).empty, nil)
  eq(PriorityView.rows({ priorities = {} }, {}, { mine = true }).empty, nil)
end)

test("collapse: a closed zone hides its bosses and items, a closed boss its items, and the counts stay", function()
  local barrow, grim = PriorityView.zoneKey(991), PriorityView.bossKey(991, "Grimtooth the Test Boss")
  eq(barrow, "z:991")
  eq(grim, "b:991|grimtooth the test boss")
  eq(PriorityView.bossKey("none", "Other"), "b:none|other")
  local view = PriorityView.rows(browserNight(), {}, { collapsed = { barrow, PriorityView.bossKey(992, "Warden of the Other Wing") } })
  deep_eq(rowsOf(view), {
    "zone:Glass Spire 1",
    "  boss:Shard Lord 1",
    "    pr-boots",
    "zone:Hollow Test Barrow 4 closed",
    "zone:Sunken Fixture Halls 2",
    "  boss:Warden of the Other Wing 2 closed",
    "zone:No zone 2",
    "  boss:Twin Echo 1",
    "    pr-ring",
    "  boss:Other 1",
    "    pr-trinket",
  })
  eq(view.rows[4].key, "z:991")
  eq(view.rows[6].key, "b:992|warden of the other wing")
  -- the items under closed headings are still the list's (the item picked on the right stays)
  eq(view.shown, 9)
  -- a set works as well as a list; the same keys close the boss with one zone shown
  local one = PriorityView.rows(browserNight(), {}, { zone = 991, collapsed = { [grim] = true } })
  deep_eq(rowsOf(one), { "boss:Grimtooth the Test Boss 2 closed", "boss:Matron Vexa'ri 2", "  pr-cloak", "  pr-helm" })
end)

test("Collapse all closes every boss shown and Expand all opens every heading shown, as on the Raid Desk", function()
  local view = PriorityView.rows(browserNight(), {}, { hide = true })
  deep_eq(view.collapseKeys, { "b:993|shard lord", "b:991|grimtooth the test boss", "b:991|matron vexa'ri",
    "b:992|warden of the other wing" })
  deep_eq(view.expandKeys, { "z:993", "b:993|shard lord", "z:991", "b:991|grimtooth the test boss", "b:991|matron vexa'ri", "z:992",
    "b:992|warden of the other wing" })
  eq(view.allClosed, false)
  eq(view.noneClosed, true)
  -- after Collapse all: the zones stay open and list their bosses
  local collapsed = PriorityView.withCollapsed({}, view.collapseKeys, true)
  local after = PriorityView.rows(browserNight(), {}, { hide = true, collapsed = collapsed })
  deep_eq(rowsOf(after), {
    "zone:Glass Spire 1", "  boss:Shard Lord 1 closed",
    "zone:Hollow Test Barrow 2", "  boss:Grimtooth the Test Boss 1 closed", "  boss:Matron Vexa'ri 1 closed",
    "zone:Sunken Fixture Halls 2", "  boss:Warden of the Other Wing 2 closed",
  })
  eq(after.allClosed, true)
  eq(after.noneClosed, false)
  -- a boss under a closed zone is not on screen, and the two buttons still count it
  local zoneShut = PriorityView.rows(browserNight(), {}, { hide = true, collapsed = { "z:991" } })
  eq(#zoneShut.collapseKeys, 4)
  eq(zoneShut.allClosed, false)
  eq(zoneShut.noneClosed, false)
  -- Expand all opens everything
  local opened = PriorityView.withCollapsed(PriorityView.withCollapsed(collapsed, { "z:991" }, true), after.expandKeys, false)
  deep_eq(opened, {})
  -- one zone: Collapse all closes its bosses
  deep_eq(PriorityView.rows(browserNight(), {}, { zone = 992 }).collapseKeys, { "b:992|warden of the other wing" })
  -- nothing listed: nothing to collapse
  local nothing = PriorityView.rows({ priorities = {} }, {}, {})
  eq(nothing.allClosed, false)
  eq(nothing.noneClosed, true)
end)

test("Only mine opens every heading; what is closed meanwhile lasts until it is turned off, and the saved choice comes back", function()
  local me = { me = "Mirelle Dunmore" }
  local cs = { saved = { "z:991", "z:993" }, scope = "", during = {} }
  -- off: the saved choice applies
  local off = PriorityView.collapseScope(false)
  eq(off, "")
  deep_eq(PriorityView.closedIn(cs, off), { "z:991", "z:993" })
  -- on: everything starts open
  local on = PriorityView.collapseScope(true)
  eq(on, "mine")
  cs = PriorityView.enteringScope(cs, on)
  deep_eq(PriorityView.closedIn(cs, on), {})
  local view = PriorityView.rows(browserNight(), me, { mine = true, collapsed = cs.saved, during = cs.during, openAll = true })
  for _, row in ipairs(view.rows) do eq(row.closed or false, false) end
  -- what is closed while it is on changes only `during`
  cs = PriorityView.closingIn(cs, on, { "z:992" }, true)
  deep_eq(cs.saved, { "z:991", "z:993" })
  deep_eq(cs.during, { "z:992" })
  view = PriorityView.rows(browserNight(), me, { mine = true, collapsed = cs.saved, during = cs.during, openAll = true })
  deep_eq(rowsOf(view), {
    "zone:Glass Spire 1", "  boss:Shard Lord 1", "    pr-boots",
    "zone:Hollow Test Barrow 1", "  boss:Grimtooth the Test Boss 1", "    pr-blade",
    "zone:Sunken Fixture Halls 1 closed",
  })
  -- openAll with no `during` closes nothing, whatever is saved
  for _, row in ipairs(PriorityView.rows(browserNight(), me, { collapsed = cs.saved, openAll = true }).rows) do eq(row.closed or false, false) end
  -- off again: the saved choice is back, and turning it on again starts open again
  cs = PriorityView.enteringScope(cs, off)
  deep_eq(PriorityView.closedIn(cs, off), { "z:991", "z:993" })
  cs = PriorityView.enteringScope(cs, on)
  deep_eq(PriorityView.closedIn(cs, on), {})
  -- a change with no scope goes to the saved list
  cs = PriorityView.closingIn(PriorityView.enteringScope(cs, off), off, { "z:991" }, false)
  deep_eq(cs.saved, { "z:993" })
end)

test("the zone dropdown and Hide completed & unassigned keep the saved choice (they are not searches)", function()
  local saved = { PriorityView.bossKey(991, "Matron Vexa'ri") }
  local hide = PriorityView.rows(browserNight(), {}, { hide = true, collapsed = saved, openAll = false })
  eq(hide.rows[7].title, "Matron Vexa'ri")
  eq(hide.rows[7].closed, true)
  local one = PriorityView.rows(browserNight(), {}, { zone = 991, collapsed = saved })
  eq(one.rows[4].title, "Matron Vexa'ri")
  eq(one.rows[4].closed, true)
end)

test("the saved list of closed headings: newest last, opened ones taken out, at most 300 with the oldest dropped", function()
  local list = { "z:991", "b:991|grimtooth the test boss" }
  local closedMore = PriorityView.withCollapsed(list, { "z:992", "z:991" }, true)
  deep_eq(closedMore, { "b:991|grimtooth the test boss", "z:992", "z:991" })
  deep_eq(list, { "z:991", "b:991|grimtooth the test boss" }) -- the list given is not changed
  deep_eq(PriorityView.withCollapsed(closedMore, { "z:992" }, false), { "b:991|grimtooth the test boss", "z:991" })
  deep_eq(PriorityView.withCollapsed(nil, { "z:1", "z:1" }, true), { "z:1" })
  local many = {}
  for n = 1, 300 do many[n] = "z:" .. n end
  local next = PriorityView.withCollapsed(many, { "z:301" }, true)
  eq(#next, 300)
  eq(next[1], "z:2")
  eq(next[300], "z:301")
  -- reading a saved list: only keys, each once where it first is, the newest 300
  local saved = { "z:991", 5, "x:991", "z:991", "b:992|warden", "z:" .. string.rep("z", 599), true }
  deep_eq(PriorityView.readCollapsed(saved), { "z:991", "b:992|warden" })
  -- the key of the longest encounter the spec allows (120 characters of 4 bytes) is kept
  local longest = PriorityView.bossKey(99999999, string.rep("\240\159\144\137", 120))
  is_true(#longest > 480)
  deep_eq(PriorityView.readCollapsed({ longest }), { longest })
  deep_eq(PriorityView.readCollapsed("z:991"), {})
  deep_eq(PriorityView.readCollapsed(nil), {})
  local long = {}
  for n = 1, 305 do long[n] = "b:991|" .. n end
  local read = PriorityView.readCollapsed(long)
  eq(#read, 300)
  eq(read[1], "b:991|6")
end)

test("the saved choices: an install from before 0.0.44 gets the defaults; odd values are made valid in place", function()
  local settings = { mainTab = "priorities", minimapHidden = true }
  local prefs = PriorityView.prefs(settings)
  eq(settings.priorities, prefs)
  deep_eq(prefs, { collapsed = {} })
  eq(settings.mainTab, "priorities")
  eq(settings.minimapHidden, true)
  -- valid values stay, and the same table comes back
  settings.priorities = { zone = 991, collapsed = { "z:991" }, mine = true, hide = true }
  deep_eq(PriorityView.prefs(settings), { zone = 991, collapsed = { "z:991" }, mine = true, hide = true })
  settings.priorities.zone = "none"
  eq(PriorityView.prefs(settings).zone, "none")
  -- odd ones are fixed
  settings.priorities = { zone = "991", collapsed = "z:991", mine = "yes", hide = 1, extra = 5 }
  deep_eq(PriorityView.prefs(settings), { collapsed = {} })
  for _, odd in ipairs({ 0, 1.5, -3, 100000001, true, {} }) do
    settings.priorities = { zone = odd }
    eq(PriorityView.prefs(settings).zone, nil)
  end
  settings.priorities = 7
  deep_eq(PriorityView.prefs(settings), { collapsed = {} })
  -- no settings table: defaults, nothing kept
  deep_eq(PriorityView.prefs(nil), { collapsed = {} })
end)

test("the list never raises on no night or an odd one", function()
  local empty = PriorityView.rows(nil, {}, {})
  deep_eq(empty.rows, {})
  eq(empty.zones[1].title, "All zones")
  local odd = PriorityView.rows({ zones = "x", bosses = { 5, { npcId = 1, name = 7, zoneId = "z" } },
    priorities = { "x", { id = "p", item = "Odd", zoneId = 0, encounter = 5, lines = { { k = 99 } } }, { id = "q", item = "Q" } } }, {}, { collapsed = 5 })
  eq(#odd.items, 2)
  eq(odd.items[1].zone, "none")
  eq(odd.items[1].lines[1].text, "?")
  eq(odd.items[2].unassigned, true)
end)

test("a merged night carries the copy's zone names to the headings", function()
  local result = Night.read(read_file(SPEC .. "fixtures/night-scoped.j.txt"))
  local merged = Night.merge(night(), result, AT + 3600)
  local view = PriorityView.rows(merged, {}, {})
  eq(view.zones[2].title, "Hollow Test Barrow")
  eq(view.rows[1].title, "Hollow Test Barrow")
  eq(view.rows[2].title, "Grimtooth the Test Boss")
end)

test("the saved choices and a night with zone names survive the saved-variables file (a /reload)", function()
  local Saved = dofile("tests/support/saved_variables.lua")
  local settings = { mainTab = "priorities" }
  local prefs = PriorityView.prefs(settings)
  prefs.zone, prefs.mine, prefs.hide = 992, true, true
  prefs.collapsed = PriorityView.withCollapsed(prefs.collapsed, { "z:991", PriorityView.bossKey(992, "Warden of the Other Wing") }, true)
  local merged = Night.merge(night(), Night.read(read_file(SPEC .. "fixtures/night-scoped.j.txt")), AT + 3600)
  local db = Saved.roundTrip({ settings = settings, night = merged })
  deep_eq(PriorityView.prefs(db.settings), { zone = 992, mine = true, hide = true, collapsed = { "z:991", "b:992|warden of the other wing" } })
  deep_eq(db.night.zones, { { zoneId = 991, name = "Hollow Test Barrow" } })
  -- the reloaded night (its lists are plain tables now) still gives the headings, and merges again
  eq(PriorityView.rows(db.night, {}, {}).rows[1].title, "Hollow Test Barrow")
  local again = Night.merge(db.night, Night.read(read_file(SPEC .. "fixtures/night-scoped.j.txt")), AT + 7200)
  eq(again.zones[1].name, "Hollow Test Barrow")
end)
