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
  local view = PriorityView.rows(night(), { notes = true })
  deep_eq(headings(view), { "zone:Zone 991", "boss:Grimtooth the Test Boss", "boss:Matron Vexa'ri", "zone:No zone", "boss:Trash" })
  eq(view.count, 3)
  eq(view.items[1].item, "Blade of the Fixture")
end)

test("each line: its place, the full name and class of a roster character, a name only, a note; awarded and done marks", function()
  local view = PriorityView.rows(night(), { notes = true })
  local blade = itemOf(view, "pr-blade")
  eq(blade.note, "Tanks first; then DPS, see |notes| in Discord")
  deep_eq(blade.lines[1], { n = 1, kind = "player", text = "Jorren Ashvale", class = "Warrior", awarded = true })
  deep_eq(blade.lines[2], { n = 2, kind = "player", text = "Mirelle Dunmore", class = "Priest" })
  deep_eq(blade.lines[3], { n = 3, kind = "note", text = "any warlock who didn't get the cloak" })
  eq(blade.awarded, 1)
  eq(blade.next, 2) -- Jorren received; Mirelle is next
  local cloak = itemOf(view, "pr-cloak")
  deep_eq(cloak.lines[1], { n = 1, kind = "name", text = "Garrick Vole", awarded = true })
  deep_eq(cloak.lines[2], { n = 2, kind = "note", text = "Paladins after the raid lead decides", done = true })
  deep_eq(cloak.lines[3], { n = 3, kind = "player", text = "Zo\195\171 \195\134rinwald", class = "Mage" })
  eq(cloak.next, 3) -- Garrick received, the note is done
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
      -- a zone the copy does not name; Mirelle not received, a finished note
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

test("the dropdown: All zones, then the zones A to Z by name (Zone <id> when the copy names none), then No zone", function()
  local zones = PriorityView.zones(browserNight())
  local shown, ids, counts = {}, {}, {}
  for index, zone in ipairs(zones) do
    shown[index], ids[index], counts[index] = zone.title, zone.id == nil and "all" or zone.id, zone.count
  end
  deep_eq(shown, { "All zones", "Hollow Test Barrow", "Sunken Fixture Halls", "Zone 993", "No zone" })
  deep_eq(ids, { "all", 991, 992, 993, "none" })
  eq(counts[2], 4)
  eq(counts[5], 2)
  -- a name earlier in the alphabet than the fallback sorts by the name
  local n = browserNight()
  n.zones[#n.zones + 1] = { zoneId = 993, name = "Amber Test Vault" }
  eq(PriorityView.zones(n)[2].title, "Amber Test Vault")
  -- No zone only when a priority has none
  local zoned = browserNight()
  zoned.priorities = { zoned.priorities[1], zoned.priorities[6] }
  deep_eq({ PriorityView.zones(zoned)[2].title, PriorityView.zones(zoned)[3].title, PriorityView.zones(zoned)[4] },
    { "Hollow Test Barrow", "Zone 993", nil })
  -- no night: only All zones
  eq(#PriorityView.zones(nil), 1)
end)

test("a zone with a blank or missing name in the copy falls back to Zone <id>; the first name of a zone wins", function()
  local n = browserNight()
  n.zones = { { zoneId = 991, name = "  " }, { zoneId = 992, name = "Sunken Fixture Halls" }, { zoneId = 992, name = "Later" }, "odd" }
  local shown = {}
  for index, zone in ipairs(PriorityView.zones(n)) do shown[index] = zone.title end
  deep_eq(shown, { "All zones", "Sunken Fixture Halls", "Zone 991", "Zone 993", "No zone" })
  n.zones = nil -- a night stored by a build before 0.0.44
  eq(PriorityView.zones(n)[2].title, "Zone 991")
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
    "zone:Zone 993 1",
    "  boss:Glass Spire" .. DOT .. "Shard Lord 1",
    "    pr-boots",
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
  deep_eq(itemIds(view), { "pr-amulet", "pr-blade", "pr-cloak", "pr-helm", "pr-bracers", "pr-girdle", "pr-boots", "pr-ring", "pr-trinket" })
end)

test("a boss heading drops the zone's name in front only when it is the zone it is under", function()
  local view = PriorityView.rows(browserNight(), {}, {})
  local bosses = {}
  for _, row in ipairs(view.rows) do if row.kind == "boss" then bosses[#bosses + 1] = row.title end end
  -- the blade's "Hollow Test Barrow . Grimtooth the Test Boss" joins the amulet's "Grimtooth the Test Boss"; the boots keep their text
  -- because the copy does not name zone 993
  deep_eq(bosses, { "Grimtooth the Test Boss", "Matron Vexa'ri", "Warden of the Other Wing", "Glass Spire" .. DOT .. "Shard Lord",
    "Twin Echo", "Other" })
  eq(view.items[2].boss, "Grimtooth the Test Boss")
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
  local blade, trinket = view.items[2], view.items[9]
  eq(blade.kind, "item")
  eq(blade.level, 2)
  eq(blade.item, "Blade of the Fixture")
  eq(blade.itemId, 900001)
  eq(blade.zone, 991)
  eq(blade.note, "Tanks first")
  eq(blade.mine, true)
  eq(blade.next, 2)
  deep_eq(blade.lines[1], { n = 1, kind = "player", text = "Jorren Ashvale", class = "Warrior", awarded = true })
  deep_eq(blade.lines[2], { n = 2, kind = "player", text = "Mirelle Dunmore", class = "Priest", me = true })
  eq(trinket.itemId, nil)
  eq(trinket.zone, "none")
  eq(PriorityView.rows(browserNight(), { notes = false }, {}).items[2].note, nil)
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
  deep_eq(itemIds(view), { "pr-blade", "pr-helm", "pr-bracers", "pr-girdle", "pr-boots" })
  deep_eq(rowsOf(view), {
    "zone:Hollow Test Barrow 2",
    "  boss:Grimtooth the Test Boss 1",
    "    pr-blade",
    "  boss:Matron Vexa'ri 1",
    "    pr-helm",
    "zone:Sunken Fixture Halls 2",
    "  boss:Warden of the Other Wing 2",
    "    pr-bracers",
    "    pr-girdle",
    "zone:Zone 993 1",
    "  boss:Glass Spire" .. DOT .. "Shard Lord 1",
    "    pr-boots",
  })
  eq(view.count, 9)
  eq(view.shown, 5)
end)

test("Only mine: the items the player is on and has not received, under their headings", function()
  local view = PriorityView.rows(browserNight(), { me = "mirelle  DUNMORE" }, { mine = true })
  -- the blade and the boots (a roster line), the bracers (a name-only line); not the helm, which she received
  deep_eq(itemIds(view), { "pr-blade", "pr-bracers", "pr-boots" })
  deep_eq(rowsOf(view), {
    "zone:Hollow Test Barrow 1", "  boss:Grimtooth the Test Boss 1", "    pr-blade",
    "zone:Sunken Fixture Halls 1", "  boss:Warden of the Other Wing 1", "    pr-bracers",
    "zone:Zone 993 1", "  boss:Glass Spire" .. DOT .. "Shard Lord 1", "    pr-boots",
  })
  eq(view.mine, 3)
end)

test("both checkboxes together, and in one zone", function()
  local n = browserNight()
  n.priorities[#n.priorities + 1] = { id = "pr-done", item = "Done Gauntlets", zoneId = 991, encounter = "Matron Vexa'ri",
    lines = { { k = 2, awarded = true } } }
  local view = PriorityView.rows(n, { me = "Mirelle Dunmore" }, { mine = true, hide = true })
  deep_eq(itemIds(view), { "pr-blade", "pr-bracers", "pr-boots" })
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
    "zone:Hollow Test Barrow 4 closed",
    "zone:Sunken Fixture Halls 2",
    "  boss:Warden of the Other Wing 2 closed",
    "zone:Zone 993 1",
    "  boss:Glass Spire" .. DOT .. "Shard Lord 1",
    "    pr-boots",
    "zone:No zone 2",
    "  boss:Twin Echo 1",
    "    pr-ring",
    "  boss:Other 1",
    "    pr-trinket",
  })
  eq(view.rows[1].key, "z:991")
  eq(view.rows[3].key, "b:992|warden of the other wing")
  -- the items under closed headings are still the list's (the item picked on the right stays)
  eq(view.shown, 9)
  -- a set works as well as a list; the same keys close the boss with one zone shown
  local one = PriorityView.rows(browserNight(), {}, { zone = 991, collapsed = { [grim] = true } })
  deep_eq(rowsOf(one), { "boss:Grimtooth the Test Boss 2 closed", "boss:Matron Vexa'ri 2", "  pr-cloak", "  pr-helm" })
end)

test("Collapse all closes every boss shown and Expand all opens every heading shown, as on the Raid Desk", function()
  local view = PriorityView.rows(browserNight(), {}, { hide = true })
  deep_eq(view.collapseKeys, { "b:991|grimtooth the test boss", "b:991|matron vexa'ri", "b:992|warden of the other wing",
    "b:993|glass spire \194\183 shard lord" })
  deep_eq(view.expandKeys, { "z:991", "b:991|grimtooth the test boss", "b:991|matron vexa'ri", "z:992", "b:992|warden of the other wing",
    "z:993", "b:993|glass spire \194\183 shard lord" })
  eq(view.allClosed, false)
  eq(view.noneClosed, true)
  -- after Collapse all: the zones stay open and list their bosses
  local collapsed = PriorityView.withCollapsed({}, view.collapseKeys, true)
  local after = PriorityView.rows(browserNight(), {}, { hide = true, collapsed = collapsed })
  deep_eq(rowsOf(after), {
    "zone:Hollow Test Barrow 2", "  boss:Grimtooth the Test Boss 1 closed", "  boss:Matron Vexa'ri 1 closed",
    "zone:Sunken Fixture Halls 2", "  boss:Warden of the Other Wing 2 closed",
    "zone:Zone 993 1", "  boss:Glass Spire" .. DOT .. "Shard Lord 1 closed",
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
    "zone:Hollow Test Barrow 1", "  boss:Grimtooth the Test Boss 1", "    pr-blade",
    "zone:Sunken Fixture Halls 1 closed",
    "zone:Zone 993 1", "  boss:Glass Spire" .. DOT .. "Shard Lord 1", "    pr-boots",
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
  eq(hide.rows[4].title, "Matron Vexa'ri")
  eq(hide.rows[4].closed, true)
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
