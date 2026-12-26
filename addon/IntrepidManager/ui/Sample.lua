-- Intrepid Manager: sample view-models for the windows, with invented names. The in-game test mode shows these when
-- there is no session, and the storyboards and tests draw them. Nothing here comes from a real raid.

local _, ns = ...

local Sample = {}
ns.UI = ns.UI or {}
ns.UI.Sample = Sample

local FIRST = {
  "Jorren", "Mirelle", "Tobin", "Garrick", "Orrin", "Zorn", "Lysa", "Bram", "Corin", "Dessa", "Edrik", "Fenna", "Galen",
  "Hild", "Ivor", "Jessa", "Kell", "Liora", "Marek", "Nessa", "Osric", "Perrin", "Quilla", "Rudo", "Sable", "Teris",
  "Ulric", "Vessa", "Wend", "Xanthe", "Yorrin", "Zelda", "Alder", "Brisa", "Caspian", "Delia", "Emmet", "Fiora", "Gwyn", "Hale",
}
local LAST = {
  "Ashvale", "Dunmore", "Ashvale", "Vole", "Vale", "Quillby", "Thorne", "Marrow", "Eastwick", "Fenwick", "Greywater",
  "Holloway", "Ironside", "Jessop", "Kettle", "Larkin", "Mosswood", "Northcott", "Oakhart", "Pennyfold", "Quinlan",
}
local CLASSES = {
  { "Warrior", "Tank" }, { "Priest", "Healer" }, { "Warrior", "Melee" }, { "Rogue", "Melee" }, { "Mage", "Ranged" },
  { "Mage", "Ranged" }, { "Warlock", "Ranged" }, { "Paladin", "Healer" }, { "Hunter", "Ranged" }, { "Druid", "Healer" },
  { "Shaman", "Melee" },
}

-- The first `count` players of an invented raid (at most 40): { name = "First Surname", class, role }.
function Sample.roster(count)
  local roster = {}
  for i = 1, math.min(count or 40, #FIRST) do
    local class = CLASSES[(i * 5) % #CLASSES + 1]
    roster[i] = { name = FIRST[i] .. " " .. LAST[(i - 1) % #LAST + 1], class = class[1], role = class[2] }
  end
  return roster
end

local ITEMS = {
  { name = "Blade of the Fixture", quality = 4, ilvl = 70, source = "Grimtooth", icon = "Interface\\Icons\\INV_Sword_27" },
  { name = "Cloak of the Mock", quality = 3, ilvl = 66, source = "Grimtooth", icon = "Interface\\Icons\\INV_Misc_Cape_18" },
  { name = "Ring of Placeholders", quality = 3, ilvl = 66, source = "Mordrek the Late", icon = "Interface\\Icons\\INV_Jewelry_Ring_14",
    state = "awarded", to = "Tobin Ashvale" },
  { name = "Boots of the Hollow", quality = 2, ilvl = 60, source = "Mordrek the Late", icon = "Interface\\Icons\\INV_Boots_Plate_05",
    state = "awarded", to = "Orrin Vale" },
  { name = "Helm of Specimens", quality = 4, ilvl = 70, source = "Mordrek the Late", icon = "Interface\\Icons\\INV_Helmet_08" },
}

-- A session as the window reads it. options: lines (how many priority lines the selected item has, default 12),
-- selected (item index, default 1), roster (default 40), attempt, observed, busy, warnings.
function Sample.session(options)
  options = options or {}
  local roster = Sample.roster(options.roster or 40)
  local items, awarded = {}, 0
  for i, item in ipairs(ITEMS) do
    items[i] = { index = i, name = item.name, quality = item.quality, icon = item.icon, state = item.state or "open", to = item.to }
    if item.state == "awarded" then awarded = awarded + 1 end
  end
  local selected = options.selected or 1
  local item = ITEMS[selected]
  local lines = {}
  local here = { "here", "here", "away", "here", "offline", "here", "here", "away" }
  for i = 1, options.lines or 12 do
    local player = roster[(i * 3) % #roster + 1]
    lines[#lines + 1] = {
      kind = "char", pos = i, name = player.name, class = player.class, role = player.role, here = here[(i - 1) % #here + 1],
      awarded = (item.state == "awarded" and i == 1) or i == 4 and selected == 1, eligible = i ~= 5, candidate = player.name,
    }
    if i == 6 then lines[#lines + 1] = { kind = "note", text = "any warlock who didn't get the cloak" } end
  end
  local candidates = {}
  for i, player in ipairs(roster) do
    if i ~= 7 and i ~= 23 then candidates[#candidates + 1] = player end
  end
  return {
    summary = awarded .. " of " .. #ITEMS .. " awarded",
    items = items,
    selected = selected,
    item = {
      index = selected, name = item.name, quality = item.quality, ilvl = item.ilvl, icon = item.icon, source = item.source,
      state = item.state or "open", to = item.to, nextInLine = lines[1] and lines[1].name,
      blocks = { { note = selected == 1 and "Tanks first, then melee DPS" or "", lines = lines } },
      candidates = candidates, warnings = options.warnings, attempt = options.attempt,
    },
    observed = options.observed,
    status = "Last: Boots of the Hollow -> Orrin Vale: received (master loot)",
    busy = options.busy == true,
  }
end

-- An invented awards log for the loot history window (/im window history): four weekly raids before `now` (server time) in an
-- invented raid, a short second raid after each, and a dungeon run between, in the shape game/Exchange.lua writes. Some awards
-- were given, some taken back, one each night went to Disenchant.
local HISTORY_ITEMS = {
  "Blade of the Fixture", "Cloak of the Mock", "Ring of Placeholders", "Boots of the Hollow", "Helm of Samples", "Mantle of Mock Data",
  "Leggings of the Placeholder", "Belt of Invented Names", "Gauntlets of the Dry Run",
}

local HISTORY_BOSSES = { "Lord Fixture", "The Mock Hound", "Baron Placeholder" }

function Sample.historyLog(now)
  local roster = Sample.roster(12)
  local log, n = {}, 0
  local function add(at, place, to, pseudo)
    n = n + 1
    local given = n % 4 ~= 0
    log[#log + 1] = {
      id = "s-demo00-hist-" .. n, rev = 1, session = "s-demo00", at = at, date = date("%Y-%m-%d", at), itemId = 900000 + n,
      item = HISTORY_ITEMS[(n % #HISTORY_ITEMS) + 1], to = to or roster[(n % #roster) + 1].name, pseudo = pseudo,
      decision = not pseudo and "council" or nil,
      encounter = place == "Molten Test Core" and HISTORY_BOSSES[(n % #HISTORY_BOSSES) + 1] or nil,
      delivery = given and { state = "received", at = at + 300, how = "trade" } or { state = "assigned" },
      status = (n % 11 == 0) and "removed" or nil, place = place,
    }
    -- the second raid of the night is rolled (Decided by Roll): its winners keep their rolls
    if not pseudo and place == "Onyx Test Lair" then
      log[#log].decision = "roll"
      log[#log].roll = 40 + (n * 37) % 60
    end
    -- the council's votes on every other award of the raid (who voted for the winner, and one vote for somebody else)
    if not pseudo and place == "Molten Test Core" and n % 2 == 0 then
      local record = log[#log]
      record.votes = {
        { to = record.to, by = { roster[((n + 3) % #roster) + 1].name, roster[((n + 5) % #roster) + 1].name } },
        { to = roster[((n + 1) % #roster) + 1].name, by = { roster[((n + 7) % #roster) + 1].name } },
      }
    end
  end
  local day, hour = 86400, 3600
  for week = 3, 0, -1 do
    local start = now - week * 7 * day - 4 * hour
    for k = 0, 7 do add(start + k * 15 * 60, "Molten Test Core") end
    add(start + 2 * hour + 30 * 60, "Molten Test Core", "Disenchant", "disenchant")
    for k = 0, 2 do add(start + 3 * hour + k * 10 * 60, "Onyx Test Lair") end
    if week > 0 then add(start + 3 * day, "Hollow Test Keep") end
  end
  return log
end

-- An invented loot session with a council for the voting window (/im window voting): three items, the player on the council of
-- four. Item 1 has candidates and votes, item 2 was awarded, nobody has asked for item 3 yet. `mine` (n -> name) is the demo
-- player's pretend votes, added to the counts. Returns the model and the rows of each item.
function Sample.voting(mine)
  mine = mine or {}
  local model = {
    state = "running", remaining = 38, master = "Jorren Ashvale", council = true, rank = "Officer Alt", councilSize = 4, items = {
      { n = 1, item = "item:900101", name = "Blade of the Fixture", quality = 4, icon = "Interface\\Icons\\INV_Sword_27", voted = 3, candidates = 3, open = true },
      { n = 2, item = "item:900102", name = "Cloak of the Mock", quality = 4, icon = "Interface\\Icons\\INV_Misc_Cape_02", voted = 2, candidates = 2,
        winner = "Selwyn Crake" },
      { n = 3, item = "item:900103", name = "Ring of Placeholders", quality = 3, icon = "Interface\\Icons\\INV_Jewelry_Ring_03", voted = 0, candidates = 0, open = true },
    },
  }
  local rows = {
    [1] = {
      { who = "Bram Tollet", class = "WARRIOR", code = "b", label = "Best in slot", note = "", voters = { "Ness Coyle", "Orrin Vale" } },
      { who = "Mirelle Dunmore", class = "PRIEST", code = "u", label = "Upgrade", note = "my first ring", voters = { "Dell Harrow" } },
      { who = "Tamsin Rook", class = "MAGE", code = "o", label = "Off-spec", note = "", voters = {} },
      { who = "Cass Wren", class = "ROGUE", code = "p", label = "Pass", note = "", voters = {} },
    },
    [2] = {
      { who = "Selwyn Crake", class = "DRUID", code = "b", label = "Best in slot", note = "", voters = { "Ness Coyle", "Orrin Vale" }, winner = true },
      { who = "Garrick Vole", class = "DRUID", code = "u", label = "Upgrade", note = "", voters = {} },
    },
    [3] = {},
  }
  for n, list in pairs(rows) do
    local item = model.items[n]
    local best = 0
    for _, row in ipairs(list) do
      if mine[n] == row.who then
        local voters = { "You" }
        for _, voter in ipairs(row.voters) do voters[#voters + 1] = voter end
        row.voters, row.mine = voters, true
      end
      row.votes = #row.voters
      row.canVote = item.open and row.code ~= "p" or nil
      if row.code ~= "p" and row.votes > best then best = row.votes end
    end
    for _, row in ipairs(list) do row.leader = (best > 0 and row.code ~= "p" and row.votes == best) or nil end
    item.myVote = mine[n]
    if mine[n] then item.voted = item.voted + 1 end
  end
  return model, rows
end

-- The same sessions once rolled (Decided by Roll): the loot master's over, its answers rolled, and the voting window's. Each list is
-- best answer first, then the highest roll; the top roll is marked. Returns the loot master's model and rows, then the voting window's.
function Sample.rolled()
  local model, rows = Sample.master()
  model.state, model.remaining, model.decision = "closed", nil, "roll"
  local rolls = { ["Garrick Vole"] = 31, ["Lysa Thorne"] = 88, ["Orrin Vale"] = 64, ["Zorn Quillby"] = 97 }
  for _, row in ipairs(rows[1]) do
    row.roll, row.canVote = rolls[row.who], nil
  end
  table.sort(rows[1], function(a, b)
    local order = { b = 1, u = 2, o = 3, p = 4 }
    local ra, rb = order[a.code or "p"] or 5, order[b.code or "p"] or 5
    if ra ~= rb then return ra < rb end
    return (a.roll or 0) > (b.roll or 0)
  end)
  rows[1][1].topRoll = true
  rows[2][1].roll, rows[2][2].roll, rows[2][2].topRoll = 12, 75, true
  rows[2][1], rows[2][2] = rows[2][2], rows[2][1]
  for _, item in ipairs(model.items) do item.votingOpen = nil end
  local voting, votingRows = Sample.voting()
  voting.state, voting.remaining = "over", nil
  for _, item in ipairs(voting.items) do item.open = nil end
  local votingRolls = { ["Bram Tollet"] = 22, ["Mirelle Dunmore"] = 91, ["Tamsin Rook"] = 58, ["Selwyn Crake"] = 70, ["Garrick Vole"] = 44 }
  for _, list in pairs(votingRows) do
    for _, row in ipairs(list) do
      row.roll, row.canVote = votingRolls[row.who], nil
    end
    if list[1] then list[1].topRoll = true end
  end
  return model, rows, voting, votingRows
end

-- An invented loot session for the loot master's window (ui/SessionPanel) in the main window (/im window main): running, three items,
-- the first one answered by five raiders of the group, filed under the night's raid. Returns the model and the answers of each item, as
-- the session gives them.
function Sample.master()
  local function item(n, name, quality, icon, counts, change)
    local data = { n = n, item = "item:" .. (900200 + n), name = name, quality = quality, icon = icon, counts = counts, asked = 6, voted = 0 }
    for key, value in pairs(change or {}) do data[key] = value end
    return data
  end
  local model = {
    state = "running", timer = 60, remaining = 42, responders = 5, hellos = 5, group = 6, answers = 9, expected = 18, councilSize = 3,
    filed = { before = "Filed under: ", name = "Molten Test Core", after = ", Wed, Dec 9 (night copied 2 hours ago)" },
    items = {
      item(1, "Blade of the Fixture", 4, "Interface\\Icons\\INV_Sword_27", { b = 2, u = 1, o = 1, p = 1, total = 5 },
        { voted = 2, votingOpen = true, source = "Lord Fixture, Molten Test Core" }),
      item(2, "Cloak of the Mock", 3, "Interface\\Icons\\INV_Misc_Cape_18", { b = 0, u = 2, o = 0, p = 1, total = 3 }, { votingOpen = true }),
      item(3, "Ring of Placeholders", 3, "Interface\\Icons\\INV_Jewelry_Ring_14", { b = 0, u = 1, o = 0, p = 0, total = 1 },
        { winner = "Tobin Ashvale" }),
    },
  }
  local rows = {
    [1] = {
      { who = "Garrick Vole", class = "WARRIOR", code = "b", label = "Best in slot", note = "last piece for my set", votes = 2,
        voters = { "Jorren Ashvale", "Mirelle Dunmore" }, leader = true, canVote = true },
      { who = "Lysa Thorne", class = "ROGUE", code = "b", label = "Best in slot", note = "", votes = 0, voters = {}, canVote = true },
      { who = "Orrin Vale", class = "PALADIN", code = "u", label = "Upgrade", note = "", votes = 0, voters = {}, canVote = true },
      { who = "Zorn Quillby", class = "HUNTER", code = "o", label = "Off-spec", note = "for my tank set", votes = 0, voters = {}, canVote = true },
      { who = "Bram Marrow", class = "MAGE", code = "p", label = "Pass", note = "", votes = 0, voters = {} },
      { who = "(you)", display = "Jorren Ashvale (you)", class = "PRIEST", label = "Waiting", note = "", missing = true },
    },
    [2] = {
      { who = "Lysa Thorne", class = "ROGUE", code = "u", label = "Upgrade", note = "", votes = 0, voters = {}, canVote = true },
      { who = "Orrin Vale", class = "PALADIN", code = "u", label = "Upgrade", note = "", votes = 0, voters = {}, canVote = true },
      { who = "Bram Marrow", class = "MAGE", code = "p", label = "Pass", note = "", votes = 0, voters = {} },
    },
    [3] = {
      { who = "Tobin Ashvale", class = "WARRIOR", code = "u", label = "Upgrade", note = "", votes = 0, voters = {}, winner = true },
    },
  }
  return model, rows
end

-- The question of Start when the night loaded is old (ui/Confirm's choice), as game/Exchange asks it, and the session's line before the
-- start (in the warning color: Start asks first).
function Sample.filingQuestion()
  return {
    title = "File this session under", warnings = { "The night loaded was copied 3 days ago." },
    lines = {},
    choices = {
      { id = "night", before = "File under ", name = "Molten Test Core", after = ", Sun, Dec 6" },
      { id = "import", label = "Import a new night" }, { id = "date", label = "Custom" },
    },
    check = { label = "Quick Session Mode", checked = false },
  }, { before = "Filed under: ", name = "Molten Test Core", after = ", Sun, Dec 6 (night copied 3 days ago)" }
end

-- What Start asks outside a group (game/Exchange's soloQuestion), with tonight's night loaded.
function Sample.soloQuestion()
  return {
    title = "You are not in a group", warnings = {}, lines = {},
    choices = {
      { id = "practice", label = "Practice" },
      { id = "night", before = "Log it under ", name = "Molten Test Core", after = ", Wed, Dec 9" },
      { id = "date", label = "Custom" },
    },
    check = { label = "Quick Session Mode", checked = false },
  }
end

-- An invented group for the version list (ui/VersionWindow) in the main window: the player, four of the same build, one older, one
-- without the addon.
function Sample.versions(mine)
  mine = mine or "0.0.29"
  local rows = {
    { who = "Jorren Ashvale", class = "PRIEST", me = true, status = "ok", version = mine, kind = "same" },
    { who = "Bram Marrow", class = "MAGE", status = "ok", version = mine, kind = "same" },
    { who = "Garrick Vole", class = "WARRIOR", status = "ok", version = mine, kind = "same" },
    { who = "Lysa Thorne", class = "ROGUE", status = "ok", version = mine, kind = "same" },
    { who = "Mirelle Dunmore", class = "DRUID", status = "ok", version = mine, kind = "same" },
    { who = "Orrin Vale", class = "PALADIN", status = "ok", version = "0.0.27", kind = "older" },
    { who = "Zorn Quillby", class = "HUNTER", status = "missing", kind = "missing" },
  }
  return {
    mine = mine, checked = true, waiting = false, rows = rows,
    summary = { same = 5, older = 1, newer = 0, other = 0, waiting = 0, missing = 1, offline = 0, unchecked = 0 },
  }
end

-- The rest of the main window on invented data: the Raid Desk tab, the council beside the version list, the Settings tab.
function Sample.desk()
  return {
    night = "Night of 2026-12-09, copied 2 hours ago: 58 players, 87 priorities.", sessionOpen = false,
    awards = { count = 5, new = 3, changed = 2, hasNight = true }, drops = { zones = 3, recent = 1 },
  }
end

function Sample.council(rank)
  return { rank = rank or "Officer Alt", names = { "Jorren Ashvale", "Mirelle Dunmore", "Garrick Vole" } }
end

-- The Priorities tab on invented data: a night as the addon keeps it (game/Exchange's db.night), in two zones the copy names, one
-- it does not name but its encounter does ("Glass Spire . Shard Lord": the zone Glass Spire, the boss Shard Lord), one nothing
-- names ("Zone 994": its encounter is the boss alone) and no zone; every kind of list (received, finished notes, an open note only,
-- nobody listed, everyone received, typed by hand without an item id). Received lines carry the date the copy gives them (spec
-- draft 8), this year's and last year's, except Garrick Vole's on the Cloak (an award without one): seen in Sample.YEAR, 2026.
-- Sample.ITEM_ICONS are pictures for its invented item ids (a stand-in C_Item.GetItemIconByID gives them in the storyboards).
local DOT = " \194\183 " -- the Raid Desk writes an encounter as "<zone> . <boss>"
Sample.YEAR = 2026 -- the year the sample is seen in (the storyboards' clock)
Sample.ITEM_ICONS = {
  [900101] = "Interface\\Icons\\INV_Sword_27", [900102] = "Interface\\Icons\\INV_Misc_Cape_18",
  [900103] = "Interface\\Icons\\INV_Gauntlets_04", [900104] = "Interface\\Icons\\INV_Misc_Cape_02",
  [900105] = "Interface\\Icons\\INV_Wand_07", [900106] = "Interface\\Icons\\INV_Boots_Plate_05",
  [900107] = "Interface\\Icons\\INV_Helmet_08", [900108] = "Interface\\Icons\\INV_Jewelry_Ring_14",
  [900109] = "Interface\\Icons\\INV_Belt_13", [900110] = "Interface\\Icons\\INV_Bracer_07",
  [900111] = "Interface\\Icons\\INV_Misc_Gem_01", [900112] = "Interface\\Icons\\INV_Belt_03",
  [900113] = "Interface\\Icons\\INV_Misc_Idol_02",
}

function Sample.prioritiesNight()
  local roster = {}
  for k, player in ipairs(Sample.roster(20)) do
    local name, surname = string.match(player.name, "^(%S+) (.+)$")
    roster[k] = { k = k, id = "p" .. k, name = name, surname = surname, class = player.class }
  end
  local function at(zone, boss) return zone .. DOT .. boss end
  local function priority(id, item, itemId, zoneId, encounter, lines, note)
    return { id = id, item = item, itemId = itemId, zoneId = zoneId, encounter = encounter, lines = lines, note = note }
  end
  local barrow, halls = "Hollow Test Barrow", "Sunken Fixture Halls"
  return {
    at = 1796866200 - 7200, phase = 1,
    zones = { { zoneId = 991, name = barrow }, { zoneId = 992, name = halls } },
    roster = roster,
    bosses = {
      { npcId = 990001, name = "Grimtooth the Test Boss", zoneId = 991 }, { npcId = 990002, name = "Matron Vexa'ri", zoneId = 991 },
      { npcId = 990003, name = "Mordrek the Late", zoneId = 992 }, { npcId = 990004, name = "Warden of the Other Wing", zoneId = 992 },
      { npcId = 990005, name = "Shard Lord", zoneId = 993 },
    },
    priorities = {
      priority("pr-blade", "Blade of the Fixture", 900101, 991, at(barrow, "Grimtooth the Test Boss"),
        { { k = 1, awarded = true, awardedAt = "2026-11-28" }, { k = 2 }, { k = 3 }, { text = "any warlock who didn't get the cloak" },
          { k = 1 } },
        "Tanks first; then DPS. Re-check the order after the second kill."),
      priority("pr-cloak", "Cloak of the Mock", 900102, 991, at(barrow, "Grimtooth the Test Boss"),
        { { name = "Garrick Vole", awarded = true }, { k = 5 }, { k = 7 }, { k = 9 } }),
      priority("pr-gauntlets", "Gauntlets of Waiting", 900103, 991, at(barrow, "Grimtooth the Test Boss"),
        { { k = 4 }, { k = 6 }, { k = 8 }, { k = 10 }, { k = 12 }, { k = 14 } }),
      priority("pr-shawl", "Shawl of Finished Business", 900104, 991, at(barrow, "Matron Vexa'ri"),
        { { k = 6, awarded = true, awardedAt = "2026-12-02" },
          { name = "Aldebrand Featherstonehaugh-Quillingsworth", awarded = true, awardedAt = "2025-11-28" } }),
      priority("pr-wand", "Wand of Nobody Yet", 900105, 991, at(barrow, "Matron Vexa'ri"), {}),
      priority("pr-boots", "Boots of the Hollow", 900106, 992, at(halls, "Mordrek the Late"), { { k = 11 }, { k = 13 } }),
      priority("pr-helm", "Helm of Specimens", 900107, 992, at(halls, "Mordrek the Late"),
        { { k = 2, awarded = true, awardedAt = "2026-12-09" }, { k = 15 }, { k = 16 } }, "Healers' tier piece; then by attendance."),
      priority("pr-ring", "Ring of Placeholders", 900108, 992, at(halls, "Mordrek the Late"),
        { { k = 17 }, { text = "Paladins after the raid lead decides", done = true }, { k = 18 } }),
      priority("pr-girdle", "Girdle of the Other Wing", 900109, 992, at(halls, "Warden of the Other Wing"), { { text = "Open roll" } }),
      priority("pr-bracers", "Bracers of Wet Ink", 900110, 992, at(halls, "Warden of the Other Wing"), { { name = "Mirelle Dunmore" } }),
      priority("pr-shard", "Shard of the Glass Spire", 900111, 993, at("Glass Spire", "Shard Lord"), { { k = 19 }, { k = 20 } }),
      priority("pr-idol", "Idol of the Nameless Vault", 900113, 994, "Keeper of the Vault", { { k = 13 }, { k = 15 } }),
      priority("pr-belt", "Belt of the Long Corridor", 900112, nil, "Trash", { { k = 19 }, { k = 20 } }),
      priority("pr-pattern", "Pattern: Sample Robe", nil, nil, "", { { text = "the guild's tailor" } }),
    },
  }
end

-- The Priorities tab's model for the window's choices (`state`, as core/PriorityView.rows takes them), as the addon gives it to
-- Mirelle Dunmore. options: night (another night; false for none), me, notes (default true), year (today's; default Sample.YEAR).
function Sample.priorities(state, options)
  options = options or {}
  local night = options.night
  if night == nil then night = Sample.prioritiesNight() end
  local View = ns.PriorityView
  local count = night and #night.priorities or 0
  return {
    headline = count > 0 and ("Copied 2 hours ago: " .. count .. (count == 1 and " priority." or " priorities.")) or View.EMPTY,
    view = View.rows(night or nil, { notes = options.notes ~= false, me = options.me or "Mirelle Dunmore",
      year = options.year or Sample.YEAR }, state),
  }
end
