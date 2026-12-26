-- The priority sync (IntrepidManager/net/PrioSync.lua, ADDON-004 as proposed): stand-in games in one guild pass the copy of the night
-- an officer pasted, through a fake server (tests/support/fake_chat.lua). The copies are the shared fixtures night-small and
-- night-scoped (a later copy of the same night). Invented names only. See AGENTS.md.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")

local FILES = { "core/Crc32", "core/Json", "core/Envelope", "core/Names", "core/Ids", "core/Check", "core/Night", "core/PriorityView", "net/PrioSync" }
local SMALL = read_file(SPEC .. "fixtures/night-small.j.txt")
local SCOPED = read_file(SPEC .. "fixtures/night-scoped.j.txt")
local SMALL_ID, SCOPED_ID = "n-7fq2kd91xw", "n-8hr3le02yz"
-- Officer Alt and higher in this guild: the officer() callback the addon gets from the council session (its rank check is tested there)
local OFFICERS = { ["Jorren Ashvale"] = true, ["Bram Tollet"] = true }

-- A guild on a fake server. scene.add(name, how) logs a client in; scene.paste(client, text) is a loot master's Import.
-- options: world (the fake server's knobs), audience (core/PriorityView.AUDIENCE in every client), big (a long copy's text: it reads
-- as night-small, so a paste of night-small can be passed on as a copy of that length), unknown (names an officer's roster does not
-- have: officer() says nil for them, as for anyone outside the guild).
-- how: random (the client's random numbers, default 0.5: a login hello after 40 s, an answer after 5 s), db (saved variables).
local function guild(options)
  options = options or {}
  local world = FakeChat.new(options.world)
  local scene = { world = world, clients = {} }
  function scene.add(name, how)
    how = how or {}
    local game = UI.new()
    local joined = world.join(game, name)
    joined.inGroup = false
    joined.guild = { name = "Test Guild", rank = OFFICERS[name] and "Officer" or "Member", index = OFFICERS[name] and 1 or 3 }
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    if options.audience then ns.PriorityView.AUDIENCE = options.audience end
    local mine = { name = name, game = game, client = joined, ns = ns, db = how.db or {}, said = {}, imports = 0, open = false }
    local small = options.big and ns.Night.read(SMALL)
    mine.sync = ns.Net.PrioSync.new({
      random = how.random or function() return 0.5 end,
      out = function(text) mine.said[#mine.said + 1] = text end,
      read = options.big and function(text)
        if text == options.big then return small end
        return ns.Night.read(text)
      end or nil,
      held = function()
        local night = mine.db.night
        if not night then return nil end
        return { id = night.id, at = night.at, text = night.text, importedAt = night.importedAt }
      end,
      officer = function(who)
        if OFFICERS[who] then return true end
        if scene.clients[who] and not (options.unknown and options.unknown[who]) then return false end
        return nil -- (not on the guild roster)
      end,
      import = function(text, result)
        if mine.open then return { ok = false, message = "Finish or cancel the open session first." } end
        mine.db.night = ns.Night.merge(mine.db.night, result, game.clock, true)
        mine.db.night.text = text
        mine.imports = mine.imports + 1
        return { ok = true, message = "Imported." }
      end,
    })
    mine.sync.listen()
    scene.clients[name] = mine
    return mine
  end
  function scene.paste(mine, text)
    local result = mine.ns.Night.read(text == options.big and SMALL or text)
    assert(result.ok, "the fixture reads")
    mine.db.night = mine.ns.Night.merge(mine.db.night, result, mine.game.clock)
    mine.db.night.text = text
    mine.sync.imported()
  end
  return scene
end

local function holds(mine) return mine.db.night and mine.db.night.id or nil end

local function said(mine, text)
  for _, line in ipairs(mine.said) do
    if string.find(line, text, 1, true) then return true end
  end
  return false
end

-- Messages of a kind ("H", "W" or "D") that `name` sent: each counted once, however many guildmates it reached.
local function sentBy(scene, name, kind)
  local n, seen = 0, {}
  for _, delivery in ipairs(scene.world.delivered) do
    if delivery.from == name and string.sub(delivery.text, 1, 2) == kind .. "~" and not seen[delivery.number] then
      seen[delivery.number] = true
      n = n + 1
    end
  end
  return n
end

test("an officer's pasted copy reaches a guildmate online within seconds, and one who logs in later at login", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70) -- the logins' hellos: nobody holds a copy
  eq(holds(mirelle), nil)
  scene.paste(jorren, SMALL)
  scene.world.advance(10)
  eq(holds(mirelle), SMALL_ID)
  eq(mirelle.db.night.text, SMALL)
  eq(#mirelle.db.night.priorities, 3)
  is_true(said(mirelle, "Priorities updated from Jorren Ashvale's addon."))
  -- Tobin logs in an hour later: his hello holds nothing, the officer answers, he asks, the copy comes
  scene.world.advance(3600)
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(60)
  eq(holds(tobin), SMALL_ID)
  -- the raider who has the copy never answered for the officer, and never sent it
  eq(sentBy(scene, "Mirelle Dunmore", "D"), 0)
end)

test("a newer copy replaces an older one by the night's merge; an older one going round changes nothing", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(10)
  eq(holds(mirelle), SMALL_ID)
  scene.world.advance(40) -- (an hello at most every 30 seconds)
  scene.paste(jorren, SCOPED)
  scene.world.advance(10)
  eq(holds(mirelle), SCOPED_ID)
  eq(mirelle.db.night.removed["pr-cloak"], 1796866200)
  -- an officer who only has the older copy logs in: he gets the newer one, and nobody takes his older one
  local bram = scene.add("Bram Tollet")
  scene.paste(bram, SMALL)
  scene.world.advance(60)
  eq(holds(bram), SCOPED_ID)
  eq(holds(jorren), SCOPED_ID)
  eq(holds(mirelle), SCOPED_ID)
  eq(mirelle.imports, 2)
end)

test("a copy held by someone below Officer Alt is never asked for, and they never send one", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  scene.paste(mirelle, SCOPED) -- a raider pasted a copy (or made one up)
  scene.world.advance(30)
  eq(holds(jorren), nil)
  eq(sentBy(scene, "Jorren Ashvale", "W"), 0)
  -- asked directly, the raider's addon sends nothing
  scene.world.send = nil
  mirelle.sync.onMessage("IMPrio1", "W~1~" .. SCOPED_ID, "WHISPER", "Jorren Ashvale")
  scene.world.advance(10)
  eq(sentBy(scene, "Mirelle Dunmore", "D"), 0)
end)

test("a boss fight pauses a copy on its way, and it goes on afterwards", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(3.5) -- the hello went out, the ask came, the first parts are out
  jorren.client.encounter = true
  local before = sentBy(scene, "Jorren Ashvale", "D")
  scene.world.advance(60)
  eq(sentBy(scene, "Jorren Ashvale", "D"), before)
  eq(holds(mirelle), nil)
  jorren.client.encounter = false
  scene.world.advance(40)
  eq(holds(mirelle), SMALL_ID)
end)

test("an open loot session makes the import wait; it goes in once the session ends", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  mirelle.open = true
  scene.paste(jorren, SMALL)
  scene.world.advance(10)
  eq(holds(mirelle), nil)
  is_true(table.concat(mirelle.sync.status(1796862600), " "):find("A newer copy waits for the loot session to end.", 1, true) ~= nil)
  mirelle.open = false
  scene.world.advance(31)
  eq(holds(mirelle), SMALL_ID)
end)

test("a copy that lost a part on the way is asked for again; one that does not read is refused", function()
  local lost = false
  local scene = guild({ world = { drop = function(delivery)
    if not lost and string.find(delivery.text, "^D~1~[^~]*~3~") then
      lost = true
      return true
    end
    return false
  end } })
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(20)
  eq(holds(mirelle), nil)
  -- it went quiet: given up; the officer sends the same copy whole to the same guildmate again only 120 s after the last part, so it
  -- is asked for again then (a hello, the officer answers, asked again)
  scene.world.advance(100)
  eq(holds(mirelle), nil)
  scene.world.advance(30)
  eq(holds(mirelle), SMALL_ID)
  eq(sentBy(scene, "Mirelle Dunmore", "W"), 2)
  -- a copy changed after it was copied (the checksum no longer fits) is refused
  local bad = guild()
  local officer = bad.add("Jorren Ashvale")
  local raider = bad.add("Mirelle Dunmore")
  bad.world.advance(70)
  bad.paste(officer, SMALL)
  officer.db.night.text = string.gsub(SMALL, "Blade of the Fixture", "Blade of the Fixturf")
  bad.world.advance(20)
  eq(holds(raider), nil)
  eq(raider.sync.stats().refused, 1)
end)

test("with the audience set to officers, an officer's addon sends copies to officers only", function()
  local scene = guild({ audience = "officers" })
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  local bram = scene.add("Bram Tollet")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(20)
  eq(holds(bram), SMALL_ID)
  eq(holds(mirelle), nil)
end)

test("no message is longer than the game takes, and the hellos stay few", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  for _, name in ipairs({ "Mirelle Dunmore", "Tobin Ashvale", "Garrick Vole", "Orrin Vale" }) do scene.add(name) end
  scene.world.advance(70)
  scene.paste(jorren, SCOPED)
  scene.world.advance(120)
  for _, delivery in ipairs(scene.world.delivered) do is_true(#delivery.text <= 255) end
  for name in pairs(scene.clients) do
    if name ~= "Jorren Ashvale" then eq(holds(scene.clients[name]), SCOPED_ID) end
  end
  -- the officer says hello at login and for the copy he pasted, and answers at most once more (four asked at once and are sent the
  -- copy one after the other; the last ones gave up waiting meanwhile and said hello once)
  is_true(sentBy(scene, "Jorren Ashvale", "H") <= 3)
  eq(sentBy(scene, "Jorren Ashvale", "D"), 4 * math.ceil(#SCOPED / 200)) -- (each was sent the copy once)
  -- a guildmate: at login, after its import, and once more if its copy went quiet on the way
  for name in pairs(scene.clients) do
    if name ~= "Jorren Ashvale" then is_true(sentBy(scene, name, "H") <= 3) end
  end
end)

test("/im sync says which copy you hold and what the guildmates said", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  local lines = mirelle.sync.status(1796862600)
  eq(lines[1], "You have no copy of the priorities yet.")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(10)
  lines = jorren.sync.status(1796862600 + 7200)
  eq(lines[1], "Your copy of the priorities: " .. SMALL_ID .. ", copied 2 hours ago.")
  eq(lines[2], "Heard from 1 guildmates since login: 1 have yours, 0 an older copy, 0 a newer one, 0 none.")
end)

test("odd messages are ignored, never an error: another version, a broken part, a sender with no name", function()
  local scene = guild()
  local mirelle = scene.add("Mirelle Dunmore")
  local sync = mirelle.sync
  sync.onMessage("IMPrio1", "H~2~x~1", "GUILD", "Jorren Ashvale")
  sync.onMessage("IMPrio1", "H~1~x~1", "GUILD", "")
  sync.onMessage("IMPrio1", "D~1~x~1~1~abc", "WHISPER", "Jorren Ashvale")
  sync.onMessage("IMPrio1", "W~1~", "WHISPER", "Jorren Ashvale")
  sync.onMessage("OtherPrefix", "H~1~x~1", "GUILD", "Jorren Ashvale")
  sync.onMessage("IMPrio1", nil, "GUILD", "Jorren Ashvale")
  eq(holds(mirelle), nil)
  eq(#mirelle.sync.status(0), 2)
end)

test("with the audience set to notes for officers, a raider's copy comes without the council notes, an officer's with them", function()
  local scene = guild({ audience = "notes-officers" })
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  local bram = scene.add("Bram Tollet")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(20)
  eq(holds(mirelle), SMALL_ID)
  eq(holds(bram), SMALL_ID)
  local function blade(mine)
    for _, priority in ipairs(mine.db.night.priorities) do
      if priority.id == "pr-blade" then return priority end
    end
  end
  eq(blade(mirelle).note, nil)
  eq(blade(bram).note, "Tanks first; then DPS, see |notes| in Discord")
  is_true(string.find(mirelle.db.night.text, "Tanks first", 1, true) == nil)
  -- no delivery to the raider carried a note
  for _, delivery in ipairs(scene.world.delivered) do
    if delivery.to == "Mirelle Dunmore" then is_true(string.find(delivery.text, "Tanks first", 1, true) == nil) end
  end
end)

test("a part from someone not asked, or of another copy, changes nothing on the copy coming in", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(3.5) -- the hello came, Mirelle asked, no part yet
  mirelle.sync.onMessage("IMPrio1", "D~1~" .. SMALL_ID .. "~1~999~garbage", "WHISPER", "Tobin Ashvale")
  mirelle.sync.onMessage("IMPrio1", "D~1~n-other~1~999~garbage", "WHISPER", "Jorren Ashvale")
  scene.world.advance(10)
  eq(holds(mirelle), SMALL_ID)
end)

-- A night with no text to pass on, as an addon before 0.0.41 kept it: the merged night of night-small, without `text`.
local function oldNight(ns) return { night = ns.Night.merge(nil, ns.Night.read(SMALL), 1796866200) } end

-- A long copy (a night of about 100 items is 31 KB, docs/spec/exchange-v0.md): it reads as night-small. 156 parts.
local BIG = SMALL .. string.rep("z", 31200 - #SMALL)
local BIG_PARTS = math.ceil(#BIG / 200)

local TEN = { "Mirelle Dunmore", "Tobin Ashvale", "Garrick Vole", "Orrin Vale", "Selka Brindle", "Hadric Fenn", "Ysolde Marrow",
  "Corvin Hale", "Brisa Thornwood", "Dovan Crell" }

test("a raider's hello with the same copy does not cancel the officer's answer to a guildmate who holds none", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(200)
  local tobin = scene.add("Tobin Ashvale") -- his login hello reaches Jorren 40 s later; Jorren answers 5 s after it
  scene.world.advance(3)
  -- Mirelle logs in with the same copy in her saved variables: her login hello falls inside Jorren's 5 s
  local saved = oldNight(jorren.ns)
  saved.night.text = SMALL
  scene.add("Mirelle Dunmore", { db = saved })
  scene.world.advance(60)
  eq(holds(tobin), SMALL_ID)
  eq(sentBy(scene, "Tobin Ashvale", "W"), 1)
end)

test("a made-up hello from a raider (no copy and a far time, or a copy of their own) cancels no officer's answer", function()
  for _, made in ipairs({ "H~1~~99999999999", "H~1~n-zzzzzzzzzz~99999999999" }) do
    local scene = guild()
    local jorren = scene.add("Jorren Ashvale")
    scene.world.advance(70)
    scene.paste(jorren, SMALL)
    scene.world.advance(200)
    local tobin = scene.add("Tobin Ashvale")
    scene.world.advance(41) -- Tobin's hello came; Jorren answers in 5 s
    jorren.sync.onMessage("IMPrio1", made, "GUILD", "Mirelle Dunmore")
    scene.world.advance(20)
    eq(holds(tobin), SMALL_ID)
  end
end)

test("an officer's answer that falls inside his own hello gap is said at the gap's end, not lost", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  scene.world.advance(70)
  scene.paste(jorren, SMALL) -- his hello 3 s later: the next one may follow 30 s after it
  scene.world.advance(4)
  local tobin = scene.add("Tobin Ashvale", { random = function() return 0 end }) -- his login hello 20 s later
  scene.world.advance(27) -- Jorren's answer was due about 29 s after the paste, inside his gap
  eq(sentBy(scene, "Jorren Ashvale", "H"), 2)
  eq(holds(tobin), nil)
  scene.world.advance(10)
  eq(sentBy(scene, "Jorren Ashvale", "H"), 3)
  eq(holds(tobin), SMALL_ID)
end)

test("a long copy pasted with ten guildmates online reaches every one of them, each sent it once", function()
  local scene = guild({ big = BIG })
  local jorren = scene.add("Jorren Ashvale")
  for _, name in ipairs(TEN) do scene.add(name) end
  scene.world.advance(70)
  scene.paste(jorren, BIG)
  -- one after the other, 5 parts a second: 10 x 156 parts take 312 s; the ones still waiting take theirs when their turn comes
  scene.world.advance(360)
  for _, name in ipairs(TEN) do eq(holds(scene.clients[name]), SMALL_ID) end
  eq(sentBy(scene, "Jorren Ashvale", "D"), #TEN * BIG_PARTS)
  -- the ones who waited said hello a few times, each wait longer than the one before
  for _, name in ipairs(TEN) do is_true(sentBy(scene, name, "H") <= 5) end
  is_true(sentBy(scene, "Jorren Ashvale", "H") <= 5)
end)

test("an officer's copy with no text (imported before 0.0.41) is never advertised, so nobody asks for it all hour", function()
  local scene = guild()
  local first = scene.add("Mirelle Dunmore")
  local jorren = scene.add("Jorren Ashvale", { db = oldNight(first.ns) })
  scene.world.advance(3600)
  eq(holds(first), nil)
  eq(sentBy(scene, "Mirelle Dunmore", "W"), 0)
  eq(sentBy(scene, "Mirelle Dunmore", "H"), 1)
  eq(sentBy(scene, "Jorren Ashvale", "H"), 1)
  -- /im sync tells the officer why
  local lines = jorren.sync.status(1796862600)
  eq(lines[2], "It was imported with a build before 0.0.41, so it cannot be passed on: import it again.")
end)

test("an officer whose copy has no text takes the same copy from an officer who can pass it on, and passes it on then", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local bram = scene.add("Bram Tollet", { db = oldNight(jorren.ns) })
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(10)
  eq(bram.imports, 1)
  eq(bram.db.night.text, SMALL)
  -- Jorren logs out; Tobin logs in and gets the copy from Bram
  scene.world.clients[1].guild = nil
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(60)
  eq(holds(tobin), SMALL_ID)
  is_true(said(tobin, "Priorities updated from Bram Tollet's addon."))
end)

test("with the audience set to officers, a raider's addon neither asks nor is answered, all hour long", function()
  local scene = guild({ audience = "officers" })
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(3600)
  eq(holds(mirelle), nil)
  eq(sentBy(scene, "Mirelle Dunmore", "W"), 0)
  eq(sentBy(scene, "Mirelle Dunmore", "H"), 1)
  eq(sentBy(scene, "Jorren Ashvale", "H"), 2)
end)

test("an ask that never brings anything is made again less and less often", function()
  -- the officer's guild roster does not know Tobin yet, so his addon refuses him without a word
  local scene = guild({ unknown = { ["Tobin Ashvale"] = true } })
  local jorren = scene.add("Jorren Ashvale")
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(10)
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(3600)
  eq(holds(tobin), nil)
  eq(sentBy(scene, "Jorren Ashvale", "D"), 0)
  -- before, it was a hello and an ask about every 40 s: 90 of each in an hour
  local asks = sentBy(scene, "Tobin Ashvale", "W")
  is_true(asks >= 3 and asks <= 8)
  is_true(sentBy(scene, "Tobin Ashvale", "H") <= asks + 1)
  is_true(sentBy(scene, "Jorren Ashvale", "H") <= asks + 2)
end)

test("an officer's addon sends nothing to a name off the guild roster, and the same copy to a guildmate at most once in 120 s", function()
  local scene = guild()
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  scene.world.join(UI.new(), "Stranger Outside").inGroup = false -- (online, in no guild)
  scene.world.advance(70)
  scene.paste(jorren, SMALL)
  scene.world.advance(10)
  eq(holds(mirelle), SMALL_ID)
  local parts = math.ceil(#SMALL / 200)
  eq(sentBy(scene, "Jorren Ashvale", "D"), parts)
  -- someone outside the guild who learned the copy's id asks for it
  jorren.sync.onMessage("IMPrio1", "W~1~" .. SMALL_ID, "WHISPER", "Stranger Outside")
  scene.world.advance(5)
  eq(sentBy(scene, "Jorren Ashvale", "D"), parts)
  -- a guildmate asks again and again (a macro): nothing more until 120 s after the copy went to her
  for _ = 1, 20 do
    jorren.sync.onMessage("IMPrio1", "W~1~" .. SMALL_ID, "WHISPER", "Mirelle Dunmore")
    scene.world.advance(5)
  end
  eq(sentBy(scene, "Jorren Ashvale", "D"), parts)
  scene.world.advance(15) -- (120 s since her copy went out)
  jorren.sync.onMessage("IMPrio1", "W~1~" .. SMALL_ID, "WHISPER", "Mirelle Dunmore")
  scene.world.advance(5)
  eq(sentBy(scene, "Jorren Ashvale", "D"), 2 * parts)
end)

test("asking again while the copy goes out does not start it over, so the guildmates queued behind still get theirs", function()
  local scene = guild({ big = BIG })
  local jorren = scene.add("Jorren Ashvale")
  local mirelle = scene.add("Mirelle Dunmore")
  local tobin = scene.add("Tobin Ashvale")
  scene.world.advance(70)
  scene.paste(jorren, BIG)
  scene.world.advance(4) -- both asked: Mirelle's copy goes out, Tobin waits his turn
  for _ = 1, 60 do
    jorren.sync.onMessage("IMPrio1", "W~1~" .. SMALL_ID, "WHISPER", "Mirelle Dunmore")
    scene.world.advance(1)
  end
  scene.world.advance(10)
  eq(holds(mirelle), SMALL_ID)
  eq(holds(tobin), SMALL_ID)
  eq(sentBy(scene, "Jorren Ashvale", "D"), 2 * BIG_PARTS)
end)

test("a guildmate who says they hold the copy now leaves the officer's queue", function()
  local scene = guild({ big = BIG })
  local jorren = scene.add("Jorren Ashvale")
  scene.add("Mirelle Dunmore")
  scene.add("Tobin Ashvale")
  scene.world.advance(70)
  scene.paste(jorren, BIG)
  scene.world.advance(4)
  eq(jorren.sync.status(0)[3], "Sending your copy to 2 guildmates.")
  -- Tobin got the copy from another officer meanwhile, and says so
  jorren.sync.onMessage("IMPrio1", "H~1~" .. SMALL_ID .. "~" .. string.format("%.0f", jorren.db.night.at), "GUILD", "Tobin Ashvale")
  eq(jorren.sync.status(0)[3], "Sending your copy to 1 guildmate.")
end)

-- Copies made at a time and for a raid of the test's choice, from the fixture night-small --------------------------------------
local function copyOf(mine, id, at, raid)
  local Night = mine.ns.Night
  local result = Night.read(SMALL)
  result.model.id, result.model.at, result.raid = id, math.floor(at), raid
  return Night.write(result)
end
local TEAM_ONE = { id = "raid-one", date = "2026-12-09", name = "Team One Test", size = 20 }
local TEAM_TWO = { id = "raid-two", date = "2026-12-10", name = "Team Two Test", size = 20 }

test("a copy that waited for the loot session is dropped when the player pasted a newer one meanwhile", function()
  local scene = guild()
  local jorren, bram = scene.add("Jorren Ashvale"), scene.add("Bram Tollet")
  scene.world.advance(70)
  local start = jorren.game.clock
  jorren.open = true
  scene.paste(bram, copyOf(bram, "n-bram", start, TEAM_TWO))
  scene.world.advance(10)
  eq(holds(jorren), nil) -- (it waits)
  bram.client.guild, bram.client.ignore = nil, function() return true end -- (he logs off)
  jorren.open = false
  scene.paste(jorren, copyOf(jorren, "n-fresh", start + 5, TEAM_ONE))
  scene.world.advance(600)
  eq(holds(jorren), "n-fresh")
  eq(jorren.imports, 0)
end)

test("a copy from a computer whose clock is ahead is not passed on, and loses to a correct one made after it", function()
  local scene = guild()
  local jorren, bram, mirelle = scene.add("Jorren Ashvale"), scene.add("Bram Tollet"), scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  scene.paste(bram, copyOf(bram, "n-ahead", bram.game.clock + 5 * 3600, TEAM_TWO))
  scene.world.advance(120)
  eq(holds(mirelle), nil)
  eq(holds(jorren), nil)
  is_true(string.find(table.concat(bram.sync.status(bram.game.clock), " "), "clock is ahead", 1, true) ~= nil)
  scene.paste(jorren, copyOf(jorren, "n-fresh", jorren.game.clock, TEAM_ONE))
  scene.world.advance(120)
  eq(holds(jorren), "n-fresh")
  eq(holds(mirelle), "n-fresh")
  eq(holds(bram), "n-fresh")
  scene.world.advance(6 * 3600) -- (the time of the copy from the future has come)
  eq(holds(jorren), "n-fresh")
  eq(holds(mirelle), "n-fresh")
end)

test("an addon that still passes on a copy dated in the future (an older build) is not asked for it", function()
  local scene = guild()
  local jorren, bram = scene.add("Jorren Ashvale"), scene.add("Bram Tollet")
  scene.paste(bram, copyOf(bram, "n-ahead", bram.game.clock + 5 * 3600, nil))
  bram.db.night.importedAt = nil -- (an older build does not look at it)
  scene.world.advance(300)
  is_true(sentBy(scene, "Bram Tollet", "H") > 0)
  eq(sentBy(scene, "Jorren Ashvale", "W"), 0)
  eq(holds(jorren), nil)
end)

test("two officers, two raids: a copy that comes in never takes the raid a loot master pasted", function()
  local scene = guild()
  local jorren, bram, mirelle = scene.add("Jorren Ashvale"), scene.add("Bram Tollet"), scene.add("Mirelle Dunmore")
  scene.world.advance(70)
  local start = jorren.game.clock
  scene.paste(jorren, copyOf(jorren, "n-one", start, TEAM_ONE))
  scene.world.advance(300)
  scene.paste(bram, copyOf(bram, "n-two", start + 300, TEAM_TWO))
  scene.world.advance(60)
  eq(holds(jorren), "n-two") -- (the priorities are Bram's newer ones)
  eq(jorren.db.night.raid.id, "raid-one")
  eq(jorren.db.night.raidSynced, nil)
  eq(mirelle.db.night.raid.id, "raid-two") -- (she pasted nothing: the newest copy's, to be asked about)
  eq(mirelle.db.night.raidSynced, true)
end)
