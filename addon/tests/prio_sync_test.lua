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

-- A guild on a fake server. scene.add(name) logs a client in; scene.paste(client, text) is a loot master's Import.
-- options: world (the fake server's knobs), audience (core/PriorityView.AUDIENCE in every client).
local function guild(options)
  options = options or {}
  local world = FakeChat.new(options.world)
  local scene = { world = world, clients = {} }
  function scene.add(name)
    local game = UI.new()
    local joined = world.join(game, name)
    joined.inGroup = false
    joined.guild = { name = "Test Guild", rank = OFFICERS[name] and "Officer" or "Member", index = OFFICERS[name] and 1 or 3 }
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    if options.audience then ns.PriorityView.AUDIENCE = options.audience end
    local mine = { name = name, game = game, client = joined, ns = ns, db = {}, said = {}, imports = 0, open = false }
    mine.sync = ns.Net.PrioSync.new({
      random = function() return 0.5 end,
      out = function(text) mine.said[#mine.said + 1] = text end,
      held = function()
        local night = mine.db.night
        if not night then return nil end
        return { id = night.id, at = night.at, text = night.text }
      end,
      officer = function(who) return OFFICERS[who] == true end,
      import = function(text, result)
        if mine.open then return { ok = false, message = "Finish or cancel the open session first." } end
        mine.db.night = ns.Night.merge(mine.db.night, result, 0)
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
    local result = mine.ns.Night.read(text)
    assert(result.ok, "the fixture reads")
    mine.db.night = mine.ns.Night.merge(mine.db.night, result, 0)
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
  scene.world.advance(60) -- it went quiet: given up, a hello, the officer answers, asked again
  eq(holds(mirelle), SMALL_ID)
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
  -- the officer says hello at login and for the copy he pasted, and answers at most once more (four asked at once, three are sent
  -- at a time: the fourth asks again when it goes quiet)
  is_true(sentBy(scene, "Jorren Ashvale", "H") <= 3)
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
