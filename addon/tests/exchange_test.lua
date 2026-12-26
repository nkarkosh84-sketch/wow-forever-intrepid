-- The exchange engine (IntrepidManager/game/Exchange.lua): the night the loot master imported, the awards the sessions make in the
-- shape of docs/spec/exchange-v0.md, and the awards string of the export window. The night is the synthetic one of
-- docs/spec/fixtures/synthetic/. Invented names only. See AGENTS.md.
local ns = load_core({}, "Crc32", "Json", "Envelope", "Names", "Council", "Ids", "Check", "Night", "Awards", "History")
load_addon_file("IntrepidManager/game/Exchange.lua", ns)
local Awards, Envelope, Night = ns.Awards, ns.Envelope, ns.Night

local DIR = SPEC .. "fixtures/synthetic/"
local NIGHT_TEXT = read_file(DIR .. "night.j.txt")

-- An engine on a fake clock and fake random numbers. Each call makes "another load" when given another `seed`.
local function engine(options)
  options = options or {}
  local clock = { t = options.start or 1796867000 }
  local db = options.db or {}
  local counter = options.seed or 0
  local exchange = ns.Game.Exchange.new({
    db = db, version = "0.0.17", now = function() return clock.t end, dateOf = function() return "2026-12-09" end,
    random = function(n) counter = counter + 7 return (counter % n) + 1 end,
    sessionOpen = function() return options.open end,
    place = options.place,
  })
  return exchange, db, clock
end

local function imported(options)
  local exchange, db, clock = engine(options)
  local result = Night.read(NIGHT_TEXT)
  local answer = exchange.importNight(result)
  return exchange, db, clock, result, answer
end

local function entry(n, itemId, name) return { n = n, item = "item:" .. itemId .. "::::::::70", name = name } end

-- The first priority of the night with at least one character line, and the roster entry of that line.
local function someone(result)
  for _, priority in ipairs(result.priorities) do
    for _, line in ipairs(priority.lines) do
      if line.k and result.byK[line.k] then return priority, result.byK[line.k] end
    end
  end
end

local function fullName(player) return player.name .. " " .. player.surname end

-- (as the export has it: without the fields the addon keeps for itself)
local function valid(record)
  local plain = ns.Game.Exchange.forExport(record)
  local read = Envelope.read(Awards.encode({ schema = 1, id = "a-test", at = 1796868000, by = "Test/1", awards = { plain } }), "awards")
  if not read.ok then return false, read.message end
  local checked = Awards.check(read.model)
  return checked.ok and #checked.rowErrors == 0, checked.rowErrors and table.concat(checked.rowErrors, ",") or checked.message
end

test("the night is kept as it was accepted and told in a sentence, and a new one replaces it", function()
  local exchange, db, _, result, answer = imported()
  eq(answer.ok, true)
  is_true(answer.message:find("Night of 2026-12-09", 1, true) ~= nil)
  eq(db.night.id, result.model.id)
  eq(#db.night.roster, #result.roster)
  eq(#db.night.priorities, #result.priorities)
  eq(db.night.phase, 1)
  eq(db.night.raid.id, "raid-20261209")
  is_true(exchange.nightText():find("copied 13 minutes ago", 1, true) ~= nil)
  is_true(exchange.nightText():find("29 players, 24 priorities", 1, true) ~= nil)
  local other = Night.read(NIGHT_TEXT)
  other.model.id = "n-another"
  eq(exchange.importNight(other).ok, true)
  eq(db.night.id, "n-another")
end)

test("a later copy of the same phase is merged into the night: Import says what it changed, and what it removed is remembered", function()
  local exchange, db = engine()
  eq(exchange.importNight(Night.read(read_file(SPEC .. "fixtures/night-small.j.txt"))).ok, true)
  local answer = exchange.importNight(Night.read(read_file(SPEC .. "fixtures/night-scoped.j.txt")))
  eq(answer.ok, true)
  is_true(answer.message:find("Changes: 1 new (Ring of the Second Copy), 1 changed (Blade of the Fixture), 1 removed", 1, true) ~= nil)
  eq(db.night.id, "n-8hr3le02yz")
  eq(#db.night.priorities, 3)
  eq(db.night.priorities[1].from, 1796866200)
  eq(db.night.removed["pr-cloak"], 1796866200)
  is_true(exchange.nightText():find("7 players, 3 priorities", 1, true) ~= nil)
end)

test("a string that did not read, or an open session, keeps the night the addon has", function()
  local exchange, db, _, result = imported()
  local before = db.night
  eq(exchange.importNight({ ok = false, code = "E_CHECKSUM" }).ok, false)
  eq(exchange.importNight(nil).ok, false)
  eq(db.night, before)
  local busy, busyDb = engine({ open = true })
  local answer = busy.importNight(result)
  eq(answer.ok, false)
  eq(answer.message, "Finish or cancel the open session first.")
  eq(busyDb.night, nil)
  eq(busy.nightText(), nil)
end)

test("an award is a record of the spec: ids from the session, the revision at the server time, the night's phase and raid, the roster id and the priority", function()
  local exchange, db, clock, result = imported()
  local priority, player = someone(result)
  exchange.beginSession("c1")
  clock.t = clock.t + 30
  local record = exchange.awarded("c1", entry(1, priority.itemId, priority.item), fullName(player))
  is_true(record.id:match("^s%-%w+%-%w%w%w%w%-1$") ~= nil)
  eq(record.session, record.id:gsub("%-1$", ""))
  eq(record.rev, clock.t)
  eq(record.at, clock.t)
  eq(record.date, "2026-12-09")
  eq(record.phase, 1)
  eq(record.raid, "raid-20261209")
  eq(record.itemId, priority.itemId)
  eq(record.item, priority.item)
  eq(record.to, fullName(player))
  eq(record.toId, player.id)
  eq(record.decision, "council")
  eq(record.priority, priority.id)
  eq(record.encounter, priority.encounter)
  eq(record.npcId, priority.npcId)
  eq(record.zoneId, priority.zoneId)
  deep_eq(record.delivery, { state = "assigned" })
  eq(record.status, nil)
  local ok, why = valid(record)
  is_true(ok, why)
  eq(db.awards.log[1], record)
end)

test("an award records the decision it is given (the loot master's Decided by setting); anything else is council", function()
  local _, _, _, result = imported()
  local _, player = someone(result)
  local bare = engine()
  local rolled = bare.awarded("c1", entry(1, 900001, "Blade of the Fixture"), fullName(player), nil, nil, "roll")
  eq(rolled.decision, "roll")
  is_true(valid(rolled))
  eq(bare.awarded("c1", entry(2, 900002, "Ring of the Fixture"), fullName(player), nil, nil, "other").decision, "other")
  eq(bare.awarded("c1", entry(3, 900003, "Cloak of the Fixture"), fullName(player), nil, nil, "epgp").decision, "council")
  eq(bare.awarded("c1", entry(4, 900004, "Boots of the Fixture"), fullName(player)).decision, "council")
  -- awarded again: the new award records the decision given now
  eq(bare.awarded("c1", entry(1, 900001, "Blade of the Fixture"), fullName(player), nil, nil, "council").decision, "council")
end)

test("without a night an award still has everything the spec requires: no phase, raid, roster id or priority, and the decision", function()
  local exchange, _, _, result = imported()
  local _, player = someone(result)
  local bare = engine()
  local record = bare.awarded("c1", entry(1, 900001, "Blade of the Fixture"), fullName(player))
  eq(record.phase, nil)
  eq(record.raid, nil)
  eq(record.toId, nil)
  eq(record.priority, nil)
  eq(record.decision, "council")
  local ok, why = valid(record)
  is_true(ok, why)
  eq(exchange.exportModel(false).hasNight, true)
  eq(bare.exportModel(false).hasNight, false)
end)

test("a name is matched to the roster as the spec says: exactly one entry, ASCII case and spaces ignored, never by first name, never without a surname", function()
  local exchange = imported()
  local roster = exchange.night().roster
  local first
  for _, p in ipairs(roster) do
    if p.surname and p.k == 1 then first = p end
  end
  local messy = exchange.awarded("c1", entry(1, 900001, "A"), "  " .. string.upper(first.name) .. "   " .. string.lower(first.surname) .. " ")
  eq(messy.toId, first.id)
  eq(exchange.awarded("c1", entry(2, 900002, "B"), first.name).toId, nil) -- the first name alone
  eq(exchange.awarded("c1", entry(3, 900003, "C"), "Wanderer").toId, nil) -- no surname on the roster
  eq(exchange.awarded("c1", entry(4, 900004, "D"), "Dovan Greywind").toId, nil) -- two entries with that full name
  eq(exchange.awarded("c1", entry(5, 900005, "E"), "Nobody Atall").toId, nil)
  local outside = string.char(90, 111, 195, 171) .. " " .. string.char(195, 134) .. "rinwald" -- Zoe with a diaeresis, AE: exact bytes
  local zoe = exchange.awarded("c1", entry(6, 900006, "F"), outside)
  is_true(zoe.toId ~= nil)
  local shout = exchange.awarded("c1", entry(7, 900007, "G"), "Zo" .. string.char(195, 139) .. " " .. string.char(195, 134) .. "rinwald")
  eq(shout.toId, nil) -- a capital letter outside ASCII is another letter
end)

test("taking an award back removes it with a higher revision, and awarding again makes a new award with the next id", function()
  local exchange, db, clock, result = imported()
  local priority, player = someone(result)
  local item = entry(1, priority.itemId, priority.item)
  local first = exchange.awarded("c1", item, fullName(player))
  local firstRev = first.rev
  clock.t = clock.t + 90
  exchange.unawarded("c1", item)
  eq(first.status, "removed")
  eq(first.rev, clock.t) -- the clock moved on: the server time wins
  is_true(first.rev > firstRev)
  clock.t = clock.t + 5
  local second = exchange.awarded("c1", item, "Tavian Marrow")
  is_true(second.id ~= first.id)
  eq(second.id:match("%-(%d+)$"), "2")
  eq(#db.awards.log, 2)
  -- changing the recipient is a removal of the first award and a new one
  clock.t = clock.t + 5
  local third = exchange.awarded("c1", item, fullName(player))
  eq(second.status, "removed")
  eq(third.id:match("%-(%d+)$"), "3")
  -- a clock that stands still still makes the revision rise
  local record = exchange.awarded("c1", entry(2, 900002, "Thing"), "Somebody Else")
  exchange.given("c1", entry(2, 900002, "Thing"), "trade")
  local given = record.rev
  exchange.unawarded("c1", entry(2, 900002, "Thing"))
  eq(record.rev, given + 1)
end)

test("an item that is on several priorities of the night counts for the one the recipient is on", function()
  local exchange, db = imported()
  local first = db.night.priorities[1]
  local second = {}
  for key, value in pairs(first) do second[key] = value end
  second.id = "pr-second-list"
  second.lines = { { k = db.night.roster[2].k } }
  first.lines = { { k = db.night.roster[1].k } }
  db.night.priorities[#db.night.priorities + 1] = second
  local again = ns.Game.Exchange.new({ db = db, version = "0.0.17", now = function() return 1796867000 end, dateOf = function() return "2026-12-09" end })
  local one, two = db.night.roster[1], db.night.roster[2]
  eq(again.awarded("c1", entry(1, first.itemId, first.item), fullName(one)).priority, first.id)
  eq(again.awarded("c1", entry(2, first.itemId, first.item), fullName(two)).priority, second.id)
  eq(again.awarded("c1", entry(3, first.itemId, first.item), "Nobody Atall").priority, first.id) -- on neither: the first
  eq(exchange.night(), db.night)
end)

test("a take-back is final for the delivery: an item given afterwards changes nothing", function()
  local exchange, _, clock = engine()
  local item = entry(1, 900001, "Blade of the Fixture")
  local record = exchange.awarded("c1", item, "Mirelle Dunmore")
  clock.t = clock.t + 10
  exchange.unawarded("c1", item)
  local rev = record.rev
  clock.t = clock.t + 10
  exchange.given("c1", item, "trade")
  eq(record.rev, rev)
  deep_eq(record.delivery, { state = "assigned" })
end)

test("a trade that went through makes the award received, how and when, with a higher revision", function()
  local exchange, _, clock = engine()
  local record = exchange.awarded("c1", entry(1, 900001, "Blade of the Fixture"), "Mirelle Dunmore")
  local assigned = record.rev
  clock.t = clock.t + 120
  exchange.given("c1", entry(1, 900001, "Blade of the Fixture"), "trade")
  deep_eq(record.delivery, { state = "received", at = clock.t, how = "trade" })
  eq(record.rev, clock.t)
  is_true(record.rev > assigned)
  local ok, why = valid(record)
  is_true(ok, why)
  exchange.given("c1", entry(9, 900009, "Nothing awarded"), "trade") -- an item nobody was awarded: nothing happens
  eq(#exchange.log(), 1)
end)

test("the pseudo recipients are Disenchant and Guild bank: no roster id, the label as the recipient", function()
  local exchange = imported()
  local de = exchange.awarded("c1", entry(1, 900001, "A"), "Disenchant")
  eq(de.pseudo, "disenchant")
  eq(de.to, "Disenchant")
  eq(de.toId, nil)
  local bank = exchange.awarded("c1", entry(2, 900002, "B"), "guild bank")
  eq(bank.pseudo, "guild-bank")
  eq(bank.to, "Guild bank")
  local ok, why = valid(de)
  is_true(ok, why)
  ok, why = valid(bank)
  is_true(ok, why)
  eq(ns.Game.Exchange.pseudoOf("GUILD-BANK"), "guild-bank")
  eq(ns.Game.Exchange.pseudoOf("Mirelle Dunmore"), nil)
end)

test("two loads of the addon never make the same id, even at the same second and with the same award numbers", function()
  local one, _, clockOne = engine({ seed = 1 })
  local two, _, clockTwo = engine({ seed = 2 })
  clockTwo.t = clockOne.t
  local a = one.awarded("c1", entry(1, 900001, "A"), "Somebody Else")
  local b = two.awarded("c1", entry(1, 900001, "A"), "Somebody Else")
  is_true(a.id ~= b.id)
  eq(a.id:match("%-(%d+)$"), b.id:match("%-(%d+)$"))
  -- a session of the same load that starts later has another id too
  clockOne.t = clockOne.t + 600
  one.beginSession("c2")
  is_true(one.awarded("c2", entry(1, 900001, "A"), "Somebody Else").id ~= a.id)
end)

test("the export holds the awards of the night's phase that the night does not know in this revision, and says how many are new or changed", function()
  local exchange, _, clock, result = imported()
  local priority, player = someone(result)
  eq(exchange.exportModel(false).count, 0)
  eq(exchange.exportModel(false).text, nil)
  clock.t = clock.t + 60
  exchange.awarded("c1", entry(1, priority.itemId, priority.item), fullName(player))
  exchange.awarded("c1", entry(2, 900002, "Thing"), "Tavian Marrow")
  local vm = exchange.exportModel(false)
  eq(vm.count, 2)
  eq(vm.new, 2)
  eq(vm.changed, 0)
  eq(vm.hasNight, true)
  eq(vm.everything, false)
  eq(vm.sessionOpen, false)
  local count, rowErrors = exchange.verify(vm.text)
  eq(count, 2)
  eq(#rowErrors, 0)
  local read = Envelope.read(vm.text, "awards")
  is_true(read.ok)
  eq(read.model.by, "IntrepidManager/0.0.17")
  is_true(read.model.id:match("^a%-%w+%-%w%w%w%w$") ~= nil)
  -- the app imported the first of them and copied a new night: it knows that one in the revision it has
  local known = exchange.night().known
  local log = exchange.log()
  known[#known + 1] = { id = log[1].id, rev = log[1].rev }
  vm = exchange.exportModel(false)
  eq(vm.count, 1)
  eq(exchange.verify(vm.text), 1)
  -- the first one changes after that: it is exported again, and counted as changed
  clock.t = clock.t + 600
  exchange.given("c1", entry(1, priority.itemId, priority.item), "trade")
  vm = exchange.exportModel(false)
  eq(vm.count, 2)
  eq(vm.changed, 1)
  eq(vm.new, 1)
  -- everything, not only what is new
  eq(exchange.exportModel(true).count, 2)
  eq(exchange.exportModel(true).everything, true)
end)

test("with no night the export holds the awards of the last 14 days, and a session that is open is told to the window", function()
  local busy, _, clock = engine({ open = true })
  busy.awarded("c1", entry(1, 900001, "A"), "Somebody Else")
  eq(busy.exportModel(false).count, 1)
  eq(busy.exportModel(false).sessionOpen, true)
  clock.t = clock.t + 15 * 86400
  eq(busy.exportModel(false).count, 0)
  eq(busy.exportModel(true).count, 1)
end)

test("the export reads back through the addon's reader and through the reference reader of the tools", function()
  local exchange, _, clock, result = imported()
  local priority, player = someone(result)
  clock.t = clock.t + 60
  exchange.awarded("c1", entry(1, priority.itemId, priority.item), fullName(player))
  exchange.awarded("c1", entry(2, 900002, "Spare Trinket of the Dry Run"), "Disenchant")
  exchange.given("c1", entry(1, priority.itemId, priority.item), "trade")
  exchange.awarded("c1", entry(3, 900003, "Cloak"), "Tavian Marrow")
  exchange.unawarded("c1", entry(3, 900003, "Cloak"))
  local text = exchange.exportModel(true).text
  eq(exchange.verify(text), 3)
  if os.execute("python3 --version >/dev/null 2>&1") == 0 then
    local path = os.tmpname()
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
    local status = os.execute("python3 -B tools/synthetic.py check " .. path .. " --expect awards >/dev/null 2>&1")
    os.remove(path)
    eq(status, 0) -- the reference reader of the tools finds no row error either
  end
end)

test("each award keeps the dungeon or raid it was made in, for the history; the export leaves it out", function()
  local where = { name = "Molten Test Core" }
  local exchange = engine({ place = function() return where.name end })
  local a = exchange.awarded("c1", entry(1, 900001, "Cloak of Fixtures"), "Tavian Marrow")
  eq(a.place, "Molten Test Core")
  where.name = nil
  local b = exchange.awarded("c1", entry(2, 900002, "Helm of Samples"), "Tavian Marrow")
  eq(b.place, nil)
  where.name = string.rep("x", 200)
  eq(#exchange.awarded("c1", entry(3, 900003, "Ring"), "Tavian Marrow").place, 120)
  local vm = exchange.exportModel(true)
  eq(vm.count, 3)
  is_true(string.find(vm.text, "place", 1, true) == nil)
  is_true(string.find(vm.text, "Molten Test Core", 1, true) == nil)
  eq(exchange.verify(vm.text), 3)
  -- the log keeps it
  eq(exchange.log()[1].place, "Molten Test Core")
end)

test("the place comes from the game: a dungeon or raid by its name, nothing outside one or when the call fails", function()
  -- Exchange.lua loaded again with a game of its own, where GetInstanceInfo is what the test says
  local function placeWith(getInstanceInfo)
    local chunk = assert(loadfile("IntrepidManager/game/Exchange.lua"))
    setfenv(chunk, setmetatable({ GetInstanceInfo = getInstanceInfo }, { __index = _G }))
    local own = {}
    chunk("IntrepidManager", own)
    return own.Game.Exchange.currentPlace()
  end
  eq(placeWith(function() return "Molten Test Core", "raid" end), "Molten Test Core")
  eq(placeWith(function() return "Hollow Test Keep", "party" end), "Hollow Test Keep")
  eq(placeWith(function() return "Eastern Test Kingdoms", "none" end), nil)
  eq(placeWith(function() return "", "raid" end), nil)
  eq(placeWith(function() error("no such call") end), nil)
  eq(placeWith(nil), nil)
end)

test("the log keeps the last 10,000 awards: the oldest drop off after that", function()
  eq(ns.Game.Exchange.MAX_LOG, 10000)
  local db = { awards = { schema = 1, log = {} } }
  for n = 1, 10000 do db.awards.log[n] = { id = "s-old-" .. n, rev = 1, at = 1, date = "2026-12-09" } end
  local exchange = engine({ db = db })
  exchange.awarded("c1", entry(1, 900001, "Cloak"), "Tavian Marrow")
  local log = exchange.log()
  eq(#log, 10000)
  eq(log[1].id, "s-old-2")
  eq(log[10000].item, "Cloak")
end)

test("an export of many awards stays within 100,000 characters and says how many wait for the next one", function()
  local exchange, _, clock = engine()
  for n = 1, 600 do
    clock.t = clock.t + 1
    exchange.awarded("c1", entry(n, 900000 + n, "A Fairly Long Test Item Name Number " .. n), "Tavian Marrow")
  end
  local vm = exchange.exportModel(true)
  is_true(#vm.text <= 100000)
  is_true(vm.left > 0)
  eq(vm.count + vm.left, 600)
  eq(vm.new, vm.count)
  eq(exchange.verify(vm.text), vm.count)
  -- the oldest come first
  local read = Envelope.read(vm.text, "awards")
  eq(read.model.awards[1].item, "A Fairly Long Test Item Name Number 1")
  -- a small export says nothing waits
  local small = engine()
  small.awarded("c1", entry(1, 900001, "Cloak"), "Tavian Marrow")
  eq(small.exportModel(false).left, 0)
end)

test("an export of one night or raid of the loot history: those awards only, whatever the night knows, with its name", function()
  local exchange = engine()
  local a = exchange.awarded("c1", entry(1, 900001, "Cloak of Fixtures"), "Tavian Marrow")
  exchange.awarded("c1", entry(2, 900002, "Helm of Samples"), "Tavian Marrow")
  local c = exchange.awarded("c1", entry(3, 900003, "Ring of Stand-ins"), "Tavian Marrow")
  local vm = exchange.exportModel(true, { ids = { [a.id] = true, [c.id] = true }, label = "Molten Test Core - Wed, Dec 9, 2026, 8:05 PM" })
  eq(vm.count, 2)
  eq(vm.everything, false)
  eq(vm.session, "Molten Test Core - Wed, Dec 9, 2026, 8:05 PM")
  eq(exchange.verify(vm.text), 2)
  is_true(string.find(vm.text, "Helm of Samples", 1, true) == nil)
  -- nothing picked: nothing to export
  vm = exchange.exportModel(false, { ids = {}, label = "Gone" })
  eq(vm.count, 0)
  eq(vm.text, nil)
  -- the usual export has no name
  eq(exchange.exportModel(true).session, nil)
end)

-- What a session is filed under (the loot owner's decision 1a of 2026-11-15) ----------------------------------------------------

local Exchange = ns.Game.Exchange
local function line(parts) return Exchange.partsText(parts) end

test("filing: no night asks; a night copied within 18 hours does not; after 18 hours it asks, with the night's raid and phase", function()
  local empty = engine()
  deep_eq(empty.filing(), { loaded = false, ask = true })
  local exchange, db, clock, result = imported()
  deep_eq(exchange.filing(), {
    loaded = true, night = result.model.id, copied = 1796866200, age = 800, phase = 1, old = false, ask = false,
    raid = { id = "raid-20261209", name = "Synthetic Test Night", date = "2026-12-09" },
  })
  clock.t = 1796866200 + 18 * 3600
  eq(exchange.filing().ask, false) -- exactly 18 hours
  clock.t = clock.t + 1
  eq(exchange.filing().ask, true)
  eq(exchange.filing().old, true)
  db.night.raid = nil -- a night copied with no raid
  eq(exchange.filing().raid, nil)
  eq(exchange.filing().phase, 1)
end)

test("the choice of a session: the night loaded (its raid and phase), the date only when chosen, and the date only with no night", function()
  local empty = engine()
  deep_eq(empty.fileUnder("night"), { how = "date", why = "none" })
  deep_eq(empty.fileUnder("date"), { how = "date", why = "none" })
  local exchange, db, _, result = imported()
  deep_eq(exchange.fileUnder("night"), {
    how = "night", night = result.model.id, copied = 1796866200, phase = 1, raid = "raid-20261209", name = "Synthetic Test Night",
    date = "2026-12-09",
  })
  deep_eq(exchange.fileUnder("date"), { how = "date", why = "chosen" })
  db.night.raid = nil
  deep_eq(exchange.fileUnder("night"), { how = "night", night = result.model.id, copied = 1796866200, phase = 1 })
end)

test("the filed line says the raid's name and day and how long ago the night was copied, or why there is no raid", function()
  local exchange, db, clock = imported()
  local filed = exchange.fileUnder("night")
  local parts = exchange.filedParts(filed)
  deep_eq(parts, { before = "Filed under: ", name = "Synthetic Test Night", after = ", Wed, Dec 9 (night copied 13 minutes ago)" })
  clock.t = clock.t + 3 * 3600
  eq(line(exchange.filedParts(filed)), "Filed under: Synthetic Test Night, Wed, Dec 9 (night copied 3 hours ago)")
  clock.t = clock.t + 2 * 86400
  eq(line(exchange.filedParts(filed)), "Filed under: Synthetic Test Night, Wed, Dec 9 (night copied 2 days ago)")
  eq(line(Exchange.filedParts({ how = "night", raid = "raid-1", date = "2026-12-09", copied = 100, phase = 1 }, 100)),
    "Filed under: the raid of Wed, Dec 9 (night copied just now)")
  eq(line(Exchange.filedParts({ how = "night", raid = "raid-1", name = "  ", date = "2026-12-10", copied = 100, phase = 1 }, 7300)),
    "Filed under: the raid of Thu, Dec 10 (night copied 2 hours ago)")
  eq(line(Exchange.filedParts({ how = "night", copied = 100, phase = 2 }, 160)), "Filed under: no raid, phase 2 (night copied 1 minute ago)")
  eq(line(Exchange.filedParts({ how = "date", why = "none" }, 1)), "Filed under: no raid, only the date (no night is loaded)")
  eq(line(Exchange.filedParts({ how = "date", why = "chosen" }, 1)), "Filed under: no raid, only the date (chosen at Start)")
  eq(Exchange.filedParts(nil, 1), nil)
  -- a raid's name is shown as the Raid Desk sent it: a pipe is doubled, so the game shows it and starts no escape code
  db.night.raid.name = "Core|Two"
  eq(line(exchange.filedParts(exchange.fileUnder("night"))), "Filed under: Core||Two, Wed, Dec 9 (night copied 2 days ago)")
  eq(exchange.filedParts(exchange.fileUnder("night")).name, "Core|Two")
end)

test("the question of Start: the night's age or that there is none, then File under (only with a raid), Import a new night and No raid", function()
  local empty = engine()
  deep_eq(empty.filingQuestion(), {
    title = "File this session under", warnings = { "No night is loaded." }, lines = {},
    choices = { { id = "import", label = "Import a new night" }, { id = "date", label = "Custom" } },
  })
  local exchange, db, clock = imported()
  clock.t = clock.t + 3 * 86400
  local question = exchange.filingQuestion()
  deep_eq(question.warnings, { "The night loaded was copied 3 days ago." })
  deep_eq(question.choices, {
    { id = "night", before = "File under ", name = "Synthetic Test Night", after = ", Wed, Dec 9" },
    { id = "import", label = "Import a new night" }, { id = "date", label = "Custom" },
  })
  db.night.raid.name = nil
  deep_eq(exchange.filingQuestion().choices[1], { id = "night", label = "File under the raid of Wed, Dec 9" })
  db.night.raid = nil
  deep_eq(exchange.filingQuestion().choices, { { id = "import", label = "Import a new night" }, { id = "date", label = "Custom" } })
end)

test("every award of a session follows its choice, also one changed after a new night was loaded; the awards string is unchanged", function()
  local exchange, db, _, result = imported()
  local night = exchange.fileUnder("night")
  local dateOnly = exchange.fileUnder("date")
  local priority, player = someone(result)
  local item = entry(1, priority.itemId, priority.item)
  local a = exchange.awarded("k1", item, fullName(player), nil, night)
  eq(a.phase, 1)
  eq(a.raid, "raid-20261209")
  eq(a.priority, priority.id) -- the night's priorities and roster apply either way
  eq(a.toId, player.id)
  local b = exchange.awarded("k2", item, fullName(player), nil, dateOnly)
  eq(b.phase, nil)
  eq(b.raid, nil)
  eq(b.priority, priority.id)
  eq(b.toId, player.id)
  is_true(valid(b))
  -- another night is loaded; the sessions change their awards: each keeps its own choice
  local other = Night.read(NIGHT_TEXT)
  other.model.id = "n-another"
  other.model.phase = 2
  other.raid = { id = "raid-20261216", date = "2026-12-16", name = "Another Night" }
  eq(exchange.importNight(other).ok, true)
  local a2 = exchange.awarded("k1", item, "Disenchant", nil, night)
  eq(a.status, "removed")
  eq(a2.phase, 1)
  eq(a2.raid, "raid-20261209")
  local b2 = exchange.awarded("k2", item, "Guild bank", nil, dateOnly)
  eq(b2.phase, nil)
  eq(b2.raid, nil)
  -- with no choice handed over, the night loaded now, as before
  local c = exchange.awarded("k3", item, "Disenchant")
  eq(c.phase, 2)
  eq(c.raid, "raid-20261216")
  eq(db.night.id, "n-another")
  local vm = exchange.exportModel(true)
  eq(exchange.verify(vm.text), vm.count)
end)

test("a session after a /reload: its id, numbering and current awards come back from what sessionState kept; a bad state changes nothing", function()
  local exchange, db, clock = engine({ seed = 1 })
  exchange.beginSession("k1")
  exchange.awarded("k1", entry(1, 101, "Thing 101"), "Mirelle Dunmore")
  exchange.awarded("k1", entry(2, 102, "Thing 102"), "Bram Tollet")
  exchange.unawarded("k1", entry(2, 102, "Thing 102"))
  local state = exchange.sessionState("k1")
  local id = db.awards.log[1].session
  deep_eq(state, { id = id, next = 3, current = { { n = 1, id = id .. "-1" } } })
  eq(exchange.sessionState("other"), nil)
  -- another load on the same saved variables (the game wrote them at the /reload)
  clock.t = clock.t + 60
  local again = engine({ db = db, seed = 9, start = clock.t })
  eq(again.restoreSession("k1", nil), false)
  for _, bad in ipairs({ "x", { id = "not an id!", next = 1, current = {} }, { id = "a-tpt9k0-8vbn", next = 1, current = {} },
      { id = id, next = 0, current = {} }, { id = id, next = 1.5, current = {} }, { id = id, next = 2 } }) do
    eq(again.restoreSession("k1", bad), false)
  end
  eq(again.sessionState("k1"), nil)
  -- a state whose numbering is behind the log never reuses a number; a current award that is not in the log, or was removed, is left out
  is_true(again.restoreSession("k1", { id = id, next = 2, current = { { n = 1, id = id .. "-1" }, { n = 2, id = id .. "-2" },
    { n = 3, id = id .. "-99" }, "nonsense" } }))
  deep_eq(again.sessionState("k1"), { id = id, next = 3, current = { { n = 1, id = id .. "-1" } } })
  local first = db.awards.log[1]
  local rev = first.rev
  again.awarded("k1", entry(1, 101, "Thing 101"), "Jorren Ashvale")
  eq(first.status, "removed")
  is_true(first.rev > rev)
  eq(db.awards.log[3].id, id .. "-3")
  eq(db.awards.log[3].session, id)
end)

test("every award keeps its loot session's id in the addon and its item number for the addon alone: a session whose saved state is lost finds its awards again, and the export leaves them out", function()
  local exchange, db, clock = engine()
  exchange.beginSession("c1")
  local one = exchange.awarded("c1", entry(1, 900001, "Blade of the Fixture"), "Ann Vale")
  clock.t = clock.t + 5
  local two = exchange.awarded("c1", entry(2, 900002, "Shield of the Fixture"), "Bo Reed")
  exchange.unawarded("c1", entry(2, 900002, "Shield of the Fixture"))
  eq(one.sid, "c1")
  eq(one.n, 1)
  eq(two.n, 2)
  eq(ns.Game.Exchange.forExport(one).sid, nil)
  eq(ns.Game.Exchange.forExport(one).n, nil)
  -- another load of the addon, the saved state lost: the awards made since the session's start are found again
  local again = engine({ db = db, seed = 3, start = clock.t + 60 })
  deep_eq(again.rebuildSession("c1", one.at - 2), { [1] = true })
  local three = again.awarded("c1", entry(1, 900001, "Blade of the Fixture"), "Bo Reed")
  eq(one.status, "removed")
  eq(three.session, one.session)
  eq(three.id, one.session .. "-3")
  eq(#db.awards.log, 3)
  -- awards made before `since`, or of another session, are not found
  local other = engine({ db = db, seed = 5, start = clock.t + 120 })
  deep_eq(other.rebuildSession("c1", three.at + 1), {})
  deep_eq(other.rebuildSession("c2", 0), {})
  -- the export reads back: neither is in it
  local model = again.exportModel(true)
  eq(model.count, 3)
  local count, errors = again.verify(model.text)
  eq(count, 3)
  eq(#errors, 0)
end)

test("an award's texts are cut in characters, as the spec counts them, never inside one", function()
  local exchange = engine()
  exchange.beginSession("c1")
  local item = "x" .. string.rep("\226\130\172", 130) -- 131 characters, 391 bytes
  local record = exchange.awarded("c1", entry(1, 900001, item), "Zo\195\171 " .. string.rep("\195\171", 130))
  eq(record.item, "x" .. string.rep("\226\130\172", 119))
  eq(ns.Check.codePoints(record.to), 121)
  eq(record.to, "Zo\195\171 " .. string.rep("\195\171", 117))
  local ok, why = valid(record)
  is_true(ok, why)
end)

-------------------------------------------------------------------------------------------------------------------------------
-- The practice log and the changes from the loot history (since 0.0.36)
-------------------------------------------------------------------------------------------------------------------------------

local function field(list, name)
  local values = {}
  for i, record in ipairs(list) do values[i] = record[name] == nil and "-" or record[name] end
  return values
end

test("a practice's awards go to the practice log, filed under nothing, with no roster id or priority, and never into an export", function()
  local exchange, db, _, result = imported()
  local priority, player = someone(result)
  exchange.beginSession("p1", true)
  local made = exchange.awarded("p1", entry(1, priority.itemId, "Practice Blade"), fullName(player), nil, nil, "roll")
  exchange.given("p1", entry(1, priority.itemId, "Practice Blade"), "trade")
  exchange.awarded("p1", entry(2, 900002, "Practice Ring"), "disenchant")
  exchange.unawarded("p1", entry(2, 900002, "Practice Ring"))
  eq(#exchange.log(), 0)
  eq(db.practice.schema, 1)
  deep_eq(field(exchange.practiceLog(), "to"), { fullName(player), "Disenchant" })
  deep_eq(field(exchange.practiceLog(), "status"), { "-", "removed" })
  deep_eq({ made.practice, made.raid, made.phase, made.toId, made.priority, made.decision, made.delivery.state },
    { true, nil, nil, nil, nil, "roll", "received" })
  eq(exchange.exportModel(true).count, 0)
  eq(ns.Game.Exchange.forExport(made).practice, nil)
  eq(exchange.find(made.id), made)
  eq(select(2, exchange.find(made.id)), "practice")
end)

test("Log it: a practice's standing awards go to the awards log, filed, with the roster id, the priority and a new revision", function()
  local exchange, db, clock, result = imported()
  local priority, player = someone(result)
  exchange.beginSession("p1", true)
  exchange.awarded("p1", entry(1, priority.itemId, "Practice Blade"), fullName(player))
  exchange.awarded("p1", entry(2, 900002, "Practice Ring"), "Bram Tollet")
  exchange.unawarded("p1", entry(2, 900002, "Practice Ring"))
  local practiceId = exchange.practiceLog()[1].session
  local rev = exchange.practiceLog()[1].rev
  clock.t = clock.t + 600
  exchange.beginSession("p2", true) -- another practice: it stays
  exchange.awarded("p2", entry(1, 900003, "Other Practice Cloak"), "Bram Tollet")
  clock.t = clock.t + 3600
  eq(exchange.logPractice(practiceId, exchange.fileUnder("night")), 1)
  eq(#exchange.log(), 1)
  local logged = exchange.log()[1]
  deep_eq({ logged.practice, logged.raid, logged.phase, logged.toId, logged.priority, logged.item },
    { nil, "raid-20261209", db.night.phase, player.id, priority.id, "Practice Blade" })
  is_true(logged.rev > rev and logged.rev >= clock.t)
  is_true(valid(logged))
  -- the taken-back award was dropped, the other practice stays
  deep_eq(field(exchange.practiceLog(), "item"), { "Other Practice Cloak" })
  -- the practice of this load files its next award in the awards log, and the export holds both
  exchange.awarded("p1", entry(3, 900004, "Late Practice Gloves"), "Bram Tollet", nil, exchange.fileUnder("night"))
  eq(#exchange.log(), 2)
  eq(exchange.log()[2].id, practiceId .. "-3") -- (the number of the award dropped is free: it never reached the awards log)
  eq(exchange.exportModel(true).count, 2)
  -- the date only: no raid or phase
  local other = exchange.practiceLog()[1].session
  eq(exchange.logPractice(other, exchange.fileUnder("date")), 1)
  deep_eq({ exchange.log()[3].raid, exchange.log()[3].phase }, { nil, nil })
  eq(#exchange.practiceLog(), 0)
end)

test("Change winner: the award is taken back and a new one made, the next number of its session, the same time, date and filing", function()
  local exchange, _, clock, result = imported()
  local priority, player = someone(result)
  exchange.beginSession("s1")
  local filed = exchange.fileUnder("night")
  local first = exchange.awarded("s1", entry(1, priority.itemId, "Blade"), "Mirelle Dunmore", nil, filed, "roll")
  exchange.given("s1", entry(1, priority.itemId, "Blade"), "trade")
  clock.t = clock.t + 7200
  local made = exchange.reassign(first.id, fullName(player))
  eq(first.status, "removed")
  is_true(first.rev >= clock.t)
  eq(made.id, first.session .. "-2")
  deep_eq({ made.at, made.date, made.raid, made.phase, made.session, made.item, made.decision, made.sid, made.n },
    { first.at, first.date, first.raid, first.phase, first.session, "Blade", "roll", "s1", 1 })
  deep_eq({ made.to, made.toId, made.status, made.delivery.state, made.delivery.how }, { fullName(player), player.id, nil, "received", "trade" })
  is_true(made.delivery ~= first.delivery)
  is_true(valid(made))
  deep_eq({ exchange.slotOf(made.id) }, { "s1", 1 })
  deep_eq({ exchange.slotOf(first.id) }, {})
  -- the session's next award never takes the number; a change to a pseudo recipient
  local nextOne = exchange.awarded("s1", entry(2, 900002, "Ring"), "Bram Tollet", nil, filed)
  eq(nextOne.id, first.session .. "-3")
  local de = exchange.reassign(nextOne.id, "disenchant")
  deep_eq({ de.id, de.pseudo, de.to, de.toId }, { first.session .. "-4", "disenchant", "Disenchant", nil })
  -- refused: the same winner (any case), an award taken back, one that is not there
  local none, why = exchange.reassign(made.id, string.upper(fullName(player)))
  eq(none, nil)
  eq(why, "it is awarded to " .. fullName(player))
  eq(select(2, exchange.reassign(first.id, "Bram Tollet")), "that award was taken back")
  eq(select(2, exchange.reassign("s-nothing-x1y2-1", "Bram Tollet")), "that award is not in the log")
  -- in the practice log, a change stays there
  exchange.beginSession("p1", true)
  local practice = exchange.awarded("p1", entry(1, 900005, "Practice Helm"), "Bram Tollet")
  local changed = exchange.reassign(practice.id, "Mirelle Dunmore")
  deep_eq({ changed.practice, changed.toId, #exchange.practiceLog(), practice.status }, { true, nil, 2, "removed" })
end)

test("Decided by and Take back from the loot history are new revisions; a taken-back award stays so", function()
  local exchange, _, clock = imported()
  exchange.beginSession("s1")
  local award = exchange.awarded("s1", entry(1, 900001, "Blade"), "Mirelle Dunmore", nil, exchange.fileUnder("night"))
  local rev = award.rev
  clock.t = clock.t + 60
  eq(exchange.decide(award.id, "other"), true)
  deep_eq({ award.decision, award.rev > rev }, { "other", true })
  eq(select(2, exchange.decide(award.id, "votes")), "decided by council, roll or other")
  rev = award.rev
  eq(exchange.decide(award.id, "other"), true) -- no change, no revision
  eq(award.rev, rev)
  eq(exchange.takeBack(award.id), true)
  eq(award.status, "removed")
  deep_eq({ exchange.slotOf(award.id) }, {})
  eq(select(2, exchange.takeBack(award.id)), "that award was taken back")
  eq(select(2, exchange.decide(award.id, "roll")), "that award was taken back")
  is_true(valid(award))
end)

test("a practice award's Delete removes practice awards only: an award of the awards log stays", function()
  local exchange, _, clock = imported()
  exchange.beginSession("s1")
  local logged = exchange.awarded("s1", entry(1, 900001, "Blade"), "Mirelle Dunmore", nil, exchange.fileUnder("night"))
  clock.t = clock.t + 60
  exchange.beginSession("p1", true)
  local one = exchange.awarded("p1", entry(1, 900002, "Ring"), "Bram Tollet")
  exchange.awarded("p1", entry(2, 900003, "Cloak"), "Bram Tollet")
  eq(exchange.deletePractice({ one.id, logged.id }), 1)
  eq(#exchange.log(), 1)
  deep_eq(field(exchange.practiceLog(), "item"), { "Cloak" })
  deep_eq({ exchange.slotOf(one.id) }, {})
  -- the item's next award in the practice is a new one
  exchange.awarded("p1", entry(1, 900002, "Ring"), "Mirelle Dunmore")
  deep_eq(field(exchange.practiceLog(), "status"), { "-", "-" })
end)

test("a practice comes back after a /reload in the practice log: an item awarded again changes its own award", function()
  local exchange, db = imported()
  exchange.beginSession("p1", true)
  exchange.awarded("p1", entry(1, 900002, "Ring"), "Bram Tollet")
  local state = exchange.sessionState("p1")
  eq(state.practice, true)
  local again = engine({ db = db, seed = 3 })
  eq(again.restoreSession("p1", state), true)
  again.awarded("p1", entry(1, 900002, "Ring"), "Mirelle Dunmore")
  deep_eq(field(again.practiceLog(), "status"), { "removed", "-" })
  eq(#again.log(), 0)
  -- found again without the saved state too
  local third = engine({ db = db, seed = 5 })
  deep_eq(third.rebuildSession("p1", 0), { [1] = true })
  third.awarded("p1", entry(1, 900002, "Ring"), "Bram Tollet")
  deep_eq(field(third.practiceLog(), "status"), { "removed", "removed", "-" })
  eq(third.practiceLog()[3].id, state.id .. "-3")
end)

test("what Start asks outside a group and what Log it asks, for each night the addon may have", function()
  local E = ns.Game.Exchange
  local now = 1796867000
  local function asked(question)
    local list = {}
    for i, choice in ipairs(question.choices) do list[i] = choice.label or (choice.before .. choice.name .. choice.after) end
    return list
  end
  local none = { loaded = false, ask = true }
  local fresh = { loaded = true, ask = false, old = false, phase = 2, raid = { id = "r", name = "Molten Test Core", date = "2026-12-09" } }
  local old = { loaded = true, ask = true, old = true, phase = 2, copied = now - 3 * 86400, raid = fresh.raid }
  local noRaid = { loaded = true, ask = false, old = false, phase = 2 }
  deep_eq(E.logQuestion(none, now).warnings, { "No night is loaded." })
  deep_eq(asked(E.logQuestion(none, now)), { "Import a new night", "Custom" })
  deep_eq(asked(E.logQuestion(fresh, now)), { "Log it under Molten Test Core, Wed, Dec 9", "Custom" })
  deep_eq(E.logQuestion(fresh, now).warnings, {})
  deep_eq(E.logQuestion(old, now).warnings, { "The night loaded was copied 3 days ago." })
  deep_eq(asked(E.logQuestion(old, now)),
    { "Log it under Molten Test Core, Wed, Dec 9", "Import a new night", "Custom" })
  deep_eq(asked(E.logQuestion(noRaid, now)), { "Log it under phase 2 (no raid)", "Custom" })
  local solo = E.soloQuestion(old, now)
  eq(solo.title, "You are not in a group")
  eq(E.logQuestion(old, now).title, "Log this practice")
  deep_eq(asked(solo), { "Practice", "Log it under Molten Test Core, Wed, Dec 9", "Import a new night", "Custom" })
  is_true(#solo.choices <= 4)
end)

-------------------------------------------------------------------------------------------------------------------------------
-- Labels and Delete this session (since 0.0.37)
-------------------------------------------------------------------------------------------------------------------------------

test("a label is trimmed, its middle dots made hyphens and cut to 60 characters; a blank one is none", function()
  local E = ns.Game.Exchange
  eq(E.cleanLabel("  Alt run  "), "Alt run")
  eq(E.cleanLabel("Molten Core \194\183 Lucifron"), "Molten Core - Lucifron")
  eq(E.cleanLabel(string.rep("x", 59) .. " yz"), string.rep("x", 59)) -- (the space left at the end of the cut goes too)
  eq(#E.cleanLabel(string.rep("\195\134", 70)), 120) -- 60 characters of two bytes each
  eq(E.cleanLabel("   "), nil)
  eq(E.cleanLabel(nil), nil)
  eq(E.cleanLabel(42), nil)
end)

test("Custom: the session's label goes on each of its awards and into the export; the name starts as the date", function()
  local exchange, _, clock = imported()
  eq(exchange.defaultLabel(), "Wed, Dec 9")
  local filed = exchange.fileUnder("date", " Alt run ")
  deep_eq(filed, { how = "date", why = "chosen", label = "Alt run" })
  deep_eq(exchange.filedParts(filed), { before = "Filed under: ", name = "Alt run", after = " (no raid)" })
  exchange.beginSession("s1")
  local award = exchange.awarded("s1", entry(1, 900001, "Blade"), "Mirelle Dunmore", nil, filed)
  deep_eq({ award.label, award.raid, award.phase }, { "Alt run", nil, nil })
  is_true(valid(award))
  local text = exchange.exportModel(true).text
  is_true(string.find(text, '"zoneId":991,"label":"Alt run","delivery"', 1, true) ~= nil) -- (in the spec's order)
  -- a night's raid with a name too, and none for a session filed without one
  local named = exchange.fileUnder("night", "MC alt run")
  eq(named.label, "MC alt run")
  eq(named.raid, "raid-20261209")
  eq(exchange.fileUnder("night").label, nil)
  clock.t = clock.t + 60
  exchange.beginSession("s2")
  eq(exchange.awarded("s2", entry(1, 900002, "Ring"), "Bram Tollet", nil, exchange.fileUnder("night")).label, nil)
  -- with no night loaded, Custom still names it
  local bare = engine()
  deep_eq(bare.fileUnder("date", "Test night"), { how = "date", why = "none", label = "Test night" })
  -- a practice logged under Custom takes the name
  exchange.beginSession("p1", true)
  local practice = exchange.awarded("p1", entry(1, 900003, "Cloak"), "Bram Tollet")
  eq(practice.label, nil)
  eq(exchange.logPractice(practice.session, exchange.fileUnder("date", "Practice night")), 1)
  eq(practice.label, "Practice night")
end)

test("Rename: the awards' label changes, a new revision in the awards log only; the session's next awards take it, and none takes it away", function()
  local exchange, db, clock = imported()
  exchange.beginSession("s1")
  local filed = exchange.fileUnder("date", "First name")
  local one = exchange.awarded("s1", entry(1, 900001, "Blade"), "Mirelle Dunmore", nil, filed)
  local two = exchange.awarded("s1", entry(2, 900002, "Ring"), "Bram Tollet", nil, filed)
  exchange.unawarded("s1", entry(2, 900002, "Ring"))
  clock.t = clock.t + 60 -- (another session: another start time, another id)
  exchange.beginSession("p1", true)
  local practice = exchange.awarded("p1", entry(1, 900003, "Cloak"), "Bram Tollet")
  local revs = { one.rev, two.rev, practice.rev }
  clock.t = clock.t + 600
  eq(exchange.rename({ one.id, two.id, practice.id, "s-not-there-1", 7 }, "  Alt run "), 3)
  deep_eq(field({ one, two, practice }, "label"), { "Alt run", "Alt run", "Alt run" })
  is_true(one.rev > revs[1] and two.rev > revs[2]) -- (a taken-back award too: it says what it was called)
  eq(practice.rev, revs[3])
  eq(two.status, "removed")
  is_true(valid(one) and valid(two))
  eq(exchange.rename({ one.id }, "Alt run"), 0) -- the same name: nothing changes
  -- the session's next award takes the new name, not the one Custom gave it
  local three = exchange.awarded("s1", entry(3, 900004, "Gloves"), "Bram Tollet", nil, filed)
  eq(three.label, "Alt run")
  eq(exchange.awarded("p1", entry(2, 900005, "Helm"), "Bram Tollet").label, "Alt run")
  -- after a /reload too
  local state = exchange.sessionState("s1")
  eq(state.label, "Alt run")
  local again = engine({ db = db, seed = 3 })
  eq(again.restoreSession("s1", state), true)
  eq(again.awarded("s1", entry(4, 900006, "Boots"), "Bram Tollet", nil, filed).label, "Alt run")
  -- a blank name takes it away: the place shows again, and the next awards have none (not even Custom's)
  eq(again.rename({ one.id }, " "), 1)
  eq(one.label, nil)
  eq(again.sessionState("s1").label, false)
  eq(again.awarded("s1", entry(5, 900007, "Belt"), "Bram Tollet", nil, filed).label, nil)
  local third = engine({ db = db, seed = 5 })
  eq(third.restoreSession("s1", again.sessionState("s1")), true)
  eq(third.awarded("s1", entry(6, 900008, "Bracers"), "Bram Tollet", nil, filed).label, nil)
end)

test("Delete this session: awards of either log go, their items' slots too, and their numbers are never used again", function()
  local exchange, db, clock = imported()
  exchange.beginSession("s1")
  local filed = exchange.fileUnder("night")
  local one = exchange.awarded("s1", entry(1, 900001, "Blade"), "Mirelle Dunmore", nil, filed)
  local two = exchange.awarded("s1", entry(2, 900002, "Ring"), "Bram Tollet", nil, filed)
  local kept = exchange.awarded("s1", entry(3, 900003, "Cloak"), "Bram Tollet", nil, filed)
  clock.t = clock.t + 60
  exchange.beginSession("p1", true)
  local practice = exchange.awarded("p1", entry(1, 900004, "Helm"), "Bram Tollet")
  eq(exchange.deleteAwards({ one.id, two.id, practice.id, "s-not-there-1" }), 3)
  deep_eq(field(exchange.log(), "item"), { "Cloak" })
  eq(#exchange.practiceLog(), 0)
  deep_eq({ exchange.slotOf(one.id) }, {})
  deep_eq({ exchange.slotOf(kept.id) }, { "s1", 3 })
  eq(exchange.find(one.id), nil)
  deep_eq(db.awards.deleted, { [one.session] = 2, [practice.session] = 1 })
  -- the item awarded again is a new award, and Change winner never takes a deleted number
  eq(exchange.awarded("s1", entry(1, 900001, "Blade"), "Bram Tollet", nil, filed).id, one.session .. "-4")
  eq(exchange.reassign(kept.id, "Mirelle Dunmore").id, one.session .. "-5")
  exchange.deleteAwards({ one.session .. "-4", one.session .. "-5", kept.id })
  eq(#exchange.log(), 0)
  eq(db.awards.deleted[one.session], 5)
  -- a session found again after a /reload goes on past them, with every award of it gone
  local again = engine({ db = db, seed = 3 })
  local state = exchange.sessionState("s1")
  state.next = 1
  eq(again.restoreSession("s1", state), true)
  eq(again.awarded("s1", entry(2, 900002, "Ring"), "Bram Tollet", nil, filed).id, one.session .. "-6")
  -- nothing asked, nothing deleted
  eq(exchange.deleteAwards(nil), 0)
  eq(exchange.deleteAwards({}), 0)
end)

-- A copy that came by the priority sync (ADDON-004): the raid sessions are filed under stays the player's -----------------------
local function copyFor(id, at, raid)
  local result = Night.read(NIGHT_TEXT)
  result.model.id, result.model.at, result.raid = id, at, raid
  return result
end
local OTHER = { id = "raid-other", date = "2026-12-10", name = "Other|Team", size = 20 }

test("a synced copy keeps the raid the player pasted, as old as its own copy, and says so; after 18 hours it takes the copy's", function()
  local exchange, db, clock, result = imported()
  local at = result.model.at
  clock.t = at + 3600
  local answer = exchange.importNight(copyFor("n-two", at + 3600, OTHER), true)
  is_true(string.find(answer.message, "Your raid stays Synthetic Test Night.", 1, true) ~= nil)
  eq(db.night.id, "n-two")
  local filing = exchange.filing()
  eq(filing.raid.id, "raid-20261209")
  eq(filing.copied, at)
  eq(filing.ask, false)
  eq(exchange.fileUnder("night").raid, "raid-20261209")
  eq(exchange.fileUnder("night").copied, at)
  -- a copy that names no raid takes none away
  exchange.importNight(copyFor("n-three", at + 7200, nil), true)
  eq(exchange.filing().raid.id, "raid-20261209")
  -- the same raid again: as new as the copy
  exchange.importNight(copyFor("n-four", at + 7300, { id = "raid-20261209", date = "2026-12-09", name = "Renamed", size = 40 }), true)
  eq(exchange.filing().raid.name, "Renamed")
  eq(exchange.filing().copied, at + 7300)
  eq(exchange.filing().synced, nil)
  -- the day after: the player's raid is over
  clock.t = at + 7300 + 18 * 3600 + 1
  answer = exchange.importNight(copyFor("n-five", clock.t, OTHER), true)
  eq(string.find(answer.message, "Your raid stays", 1, true), nil)
  eq(exchange.filing().raid.id, "raid-other")
  eq(exchange.filing().ask, true)
end)

test("a raid that came by the sync is asked about until the player chooses it; then a later copy does not take it", function()
  local exchange, _, clock = engine()
  exchange.importNight(copyFor("n-two", clock.t, OTHER), true)
  local filing = exchange.filing()
  eq(filing.synced, true)
  eq(filing.old, false)
  eq(filing.ask, true)
  local question = exchange.filingQuestion()
  deep_eq(question.warnings, { "This raid came with another officer's copy." })
  deep_eq(question.choices[1], { id = "night", before = "File under ", name = "Other|Team", after = ", Thu, Dec 10" })
  deep_eq(exchange.logQuestion().warnings, { "This raid came with another officer's copy." })
  -- not chosen yet: the next copy's raid takes its place
  exchange.importNight(copyFor("n-three", clock.t + 10, { id = "raid-third", date = "2026-12-10", name = "Third Team", size = 20 }), true)
  eq(exchange.filing().raid.id, "raid-third")
  exchange.chooseRaid()
  eq(exchange.filing().ask, false)
  exchange.importNight(copyFor("n-four", clock.t + 20, OTHER), true)
  eq(exchange.filing().raid.id, "raid-third")
end)

test("a synced copy without a raid is no choice of no raid: the next copy's raid comes in; a pasted one without is a choice", function()
  local exchange, _, clock = engine()
  exchange.importNight(copyFor("n-two", clock.t, nil), true)
  eq(exchange.filing().synced, nil)
  eq(exchange.filing().ask, false) -- (no raid to file under wrongly: the phase alone)
  exchange.importNight(copyFor("n-three", clock.t + 10, OTHER), true)
  eq(exchange.filing().raid.id, "raid-other")
  exchange.importNight(copyFor("n-four", clock.t + 20, nil)) -- (pasted: no raid)
  exchange.importNight(copyFor("n-five", clock.t + 30, OTHER), true)
  eq(exchange.filing().raid, nil)
  eq(exchange.filing().ask, false)
end)

test("a pasted copy dated in the future says so", function()
  local exchange, _, clock = engine()
  local answer = exchange.importNight(copyFor("n-ahead", clock.t + 301, OTHER))
  is_true(string.find(answer.message, "The clock of the computer that made this copy is ahead", 1, true) ~= nil)
  answer = exchange.importNight(copyFor("n-near", clock.t + 300, OTHER))
  eq(string.find(answer.message, "clock", 1, true), nil)
end)
