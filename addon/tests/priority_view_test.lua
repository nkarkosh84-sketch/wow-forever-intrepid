-- The Priorities tab's model (IntrepidManager/core/PriorityView.lua): the night the addon has, grouped by encounter, with the
-- council notes for whoever may see them, and who sees the tab. The night is the shared fixture night-small. Invented names only.
local ns = load_core({}, "Crc32", "Json", "Envelope", "Names", "Ids", "Check", "Night", "PriorityView")
local Night, PriorityView = ns.Night, ns.PriorityView

local AT = 1796862600

local function night()
  local result = Night.read(read_file(SPEC .. "fixtures/night-small.j.txt"))
  return (Night.merge(nil, result, AT))
end

local function titles(view)
  local out = {}
  for index, group in ipairs(view.groups) do out[index] = group.title end
  return out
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

test("the items are grouped by encounter, in the order of the night's bosses, with no encounter last", function()
  local view = PriorityView.build(night(), { notes = true })
  deep_eq(titles(view), { "Grimtooth the Test Boss", "Matron Vexa'ri", "Trash" })
  eq(view.count, 3)
  eq(view.groups[1].items[1].item, "Blade of the Fixture")
end)

test("each line: its place, the full name and class of a roster character, a name only, a note; awarded and done marks", function()
  local view = PriorityView.build(night(), { notes = true })
  local blade = view.groups[1].items[1]
  eq(blade.note, "Tanks first; then DPS, see |notes| in Discord")
  deep_eq(blade.lines[1], { n = 1, kind = "player", text = "Jorren Ashvale", class = "Warrior", awarded = true })
  deep_eq(blade.lines[2], { n = 2, kind = "player", text = "Mirelle Dunmore", class = "Priest" })
  deep_eq(blade.lines[3], { n = 3, kind = "note", text = "any warlock who didn't get the cloak" })
  eq(blade.awarded, 1)
  eq(blade.next, 2) -- Jorren received; Mirelle is next
  local cloak = view.groups[2].items[1]
  deep_eq(cloak.lines[1], { n = 1, kind = "name", text = "Garrick Vole", awarded = true })
  deep_eq(cloak.lines[2], { n = 2, kind = "note", text = "Paladins after the raid lead decides", done = true })
  deep_eq(cloak.lines[3], { n = 3, kind = "player", text = "Zo\195\171 \195\134rinwald", class = "Mage" })
  eq(cloak.next, 3) -- Garrick received, the note is done
end)

test("without notes, no item carries its council note", function()
  local view = PriorityView.build(night(), { notes = false })
  for _, group in ipairs(view.groups) do
    for _, item in ipairs(group.items) do eq(item.note, nil) end
  end
end)

test("the player's own lines are marked, and an item counts as theirs only while a line of theirs is not awarded", function()
  local view = PriorityView.build(night(), { notes = true, me = "mirelle  DUNMORE" })
  local blade = view.groups[1].items[1]
  eq(blade.lines[2].me, true)
  eq(blade.mine, true)
  eq(view.mine, 1)
  -- Jorren's first line is awarded, the second is not: the blade is still his
  local jorren = PriorityView.build(night(), { me = "Jorren Ashvale" })
  eq(jorren.groups[1].items[1].mine, true)
  -- Garrick Vole's line on the cloak is awarded; on the item typed by hand it is not
  local garrick = PriorityView.build(night(), { me = "Garrick Vole" })
  eq(garrick.groups[2].items[1].mine, false)
  eq(garrick.groups[3].items[1].mine, true)
  eq(garrick.mine, 1)
end)

test("items are A to Z within an encounter; encounters no boss names come after the bosses, A to Z", function()
  local n = night()
  n.priorities[#n.priorities + 1] = { id = "pr-a", item = "Amulet", encounter = "Grimtooth the Test Boss", lines = {} }
  n.priorities[#n.priorities + 1] = { id = "pr-z", item = "Zweihander", encounter = "Zealot Room", lines = {} }
  n.priorities[#n.priorities + 1] = { id = "pr-b", item = "Bracers", encounter = "Armory", lines = {} }
  n.priorities[#n.priorities + 1] = { id = "pr-e", item = "Earring", encounter = "", lines = {} }
  local view = PriorityView.build(n, {})
  deep_eq(titles(view), { "Grimtooth the Test Boss", "Matron Vexa'ri", "Armory", "Trash", "Zealot Room", "Other" })
  eq(view.groups[1].items[1].item, "Amulet")
  eq(view.groups[1].items[2].item, "Blade of the Fixture")
end)

test("no night, or an odd one, gives no groups and never raises", function()
  deep_eq(PriorityView.build(nil, {}).groups, {})
  deep_eq(PriorityView.build({ priorities = { "x", { id = "p", item = "Odd", lines = { { k = 99 } } } } }, {}).groups[1].items[1].lines[1].text, "?")
end)

test("the headline: when the newest copy was made and how many priorities, or that there are none", function()
  eq(PriorityView.headline(night(), AT + 7200), "Copied 2 hours ago: 3 priorities.")
  eq(PriorityView.headline(nil, AT), "No priorities in the addon yet.")
  eq(PriorityView.headline({ priorities = {} }, AT), "No priorities in the addon yet.")
end)
