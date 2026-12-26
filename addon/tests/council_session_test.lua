-- /im session, /im respond, /im offers (IntrepidManager/game/CouncilSession.lua): two stand-in games exchange the messages through the
-- fake server (tests/support/fake_chat.lua). Invented names and items only.

local UI = dofile("tests/support/strict_ui.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")
local FakeTrade = dofile("tests/support/fake_trade.lua")

local function link(id, name) return "|cffa335ee|Hitem:" .. id .. "::::::::70:::::|h[" .. name .. "]|h|r" end

-- One client: a stand-in game joined to the world, with the session code loaded. extra(env) may add game functions.
local function client(world, name, extra)
  local game = UI.new()
  local joined = world.join(game, name)
  local env = game.env
  env.C_Item = {
    GetItemInfo = function(item)
      local id = tonumber(string.match(item, "item:(%d+)"))
      return "Thing " .. id, link(id, "Thing " .. id)
    end,
  }
  if extra then extra(env, game) end
  local ns = {}
  load_core(ns, "Names", "Council", "Votes", "Version")
  if world.exchange then load_core(ns, "Crc32", "Json", "Envelope", "Ids", "Check", "Night", "Awards", "History") end
  game.load("IntrepidManager/net/CouncilWire.lua", ns)
  game.load("IntrepidManager/net/Outbox.lua", ns)
  game.load("IntrepidManager/game/Bags.lua", ns)
  game.load("IntrepidManager/game/Trade.lua", ns)
  if world.exchange then game.load("IntrepidManager/game/Exchange.lua", ns) end
  game.load("IntrepidManager/game/CouncilSession.lua", ns)
  local mine = { game = game, joined = joined, db = {}, said = {}, events = {} }
  if world.exchange == true then
    mine.exchange = ns.Game.Exchange.new({
      db = mine.db, version = "0.0.10", now = function() return 1796867000 + math.floor(game.clock) end,
      dateOf = function() return "2026-12-09" end, sessionOpen = function() return mine.council.sessionOpen() end,
    })
  elseif type(world.exchange) == "table" then
    mine.exchange = world.exchange
  end
  mine.ns = ns
  mine.council = ns.Game.CouncilSession.new({
    out = function(text) mine.said[#mine.said + 1] = text end, db = mine.db, version = "0.0.10", sid = name == "Jorren Ashvale" and "ml" or "rd",
    exchange = name == "Jorren Ashvale" and mine.exchange or nil, sourceOf = name == "Jorren Ashvale" and world.sourceOf or nil,
  })
  for _, hook in ipairs({ "onOffer", "onOfferChanged", "onResponse", "onEnd", "onSessionStarted", "onHello", "onQueueChanged", "onOffersClosed", "onAwarded", "onGiven" }) do
    mine.council.hooks[hook] = function(...) mine.events[#mine.events + 1] = { hook, ... } end
  end
  mine.council.listen()
  return mine
end

-- A loot master and a raider in one group.
local function pair(options)
  options = options or {}
  local world = FakeChat.new(options.world)
  world.exchange = options.exchange
  world.sourceOf = options.sourceOf
  local scene = { world = world }
  scene.master = client(world, "Jorren Ashvale", options.masterEnv)
  scene.raider = client(world, "Mirelle Dunmore")
  return scene
end

local function said(mine, text)
  for _, line in ipairs(mine.said) do
    if string.find(line, text, 1, true) then return true end
  end
  return false
end

local function count(mine, text)
  local n = 0
  for _, line in ipairs(mine.said) do
    if string.find(line, text, 1, true) then n = n + 1 end
  end
  return n
end

local function dump(value)
  if type(value) ~= "table" then return tostring(value) end
  local parts = {}
  for k, v in pairs(value) do parts[#parts + 1] = tostring(k) .. "=" .. dump(v) end
  return "{" .. table.concat(parts, ",") .. "}"
end

-- The saved variables without the live session (db.live), which keeps the players' names while the session lasts, by design (it comes
-- back after a /reload): everything else the session writes has no names.
local function withoutLive(db)
  local copy = {}
  for key, value in pairs(db) do
    if key ~= "live" then copy[key] = value end
  end
  return copy
end

local function queue(scene, ...)
  local text = ""
  for _, id in ipairs({ ... }) do text = text .. link(id, "Thing " .. id) .. " " end
  scene.master.council.command("add " .. text)
end

test("shift-clicked links are queued in order with numbers, a bad line says what to do, and removing renumbers", function()
  local scene = pair()
  local master = scene.master
  master.council.command("add nothing here")
  is_true(said(master, "shift-click the items into the command"))
  queue(scene, 101, 102, 103)
  is_true(said(master, "queued 1. " .. link(101, "Thing 101")))
  is_true(said(master, "queued 3. " .. link(103, "Thing 103")))
  master.council.command("remove 2")
  master.council.command("list")
  is_true(said(master, "queued:"))
  is_true(said(master, "2. " .. link(103, "Thing 103")))
  master.council.command("remove 9")
  is_true(said(master, "There is no item 9."))
  master.council.command("remove")
  is_true(said(master, "use /im session remove <item number>"))
  eq(master.events[1][1], "onQueueChanged")
end)

test("starting needs items, no boss fight, and an unused queue", function()
  local scene = pair()
  local master = scene.master
  master.council.command("start")
  is_true(said(master, "queue items first"))
  queue(scene, 101)
  master.joined.encounter = true
  master.council.command("start")
  is_true(said(master, "a boss fight is on: the game blocks addon messages until it ends"))
  eq(master.council.session().state, "building")
  master.joined.encounter = false
  master.council.command("start 3")
  is_true(said(master, "The timer is 5 to 600 seconds."))
  eq(master.council.session().state, "building")
  master.council.command("start")
  eq(master.council.session().state, "running")
  master.council.command("start")
  is_true(said(master, "a session is running already"))
  master.council.command("add " .. link(555, "Thing 555"))
  is_true(said(master, "a session is running. Type /im session end first."))
end)

-- A loot master alone: nobody is in a group (the raider's client exists, but is not in the loot master's group).
local function alone(options)
  local scene = pair(options)
  scene.master.joined.inGroup = false
  scene.raider.joined.inGroup = false
  return scene
end

test("a practice outside a group: only the loot master is asked, nothing is sent, and its awards go to the practice log, never the awards log", function()
  local scene = alone({ exchange = true })
  local master, raider = scene.master, scene.raider
  queue(scene, 101, 102, 103)
  local sends = scene.world.sends
  master.council.command("start 30 practice")
  is_true(said(master, "practice (you are not in a group): 3 items, 30 seconds. Only you are asked and nothing is sent; its awards are not logged."))
  eq(said(master, "started:"), false)
  eq(master.council.session().state, "running")
  eq(master.council.masterModel().practice, true)
  -- the loot master's own answer frame has the items; nobody else was offered anything
  eq(#master.council.offerModel().rows, 3)
  eq(master.council.offerModel().master, "you")
  scene.world.advance(6)
  eq(said(raider, "offers 3 items"), false)
  eq(said(master, "answered the hello"), false)
  -- the loot master answers, changes an answer, and sees it as the rows of the item
  master.council.respond("1 up first try")
  master.council.respond("1 bis changed my mind")
  is_true(said(master, "item 1: Best in slot - changed my mind"))
  master.council.respond("2 pass")
  eq(master.council.session().responders(), 1)
  eq(master.council.session().counts(1).b, 1)
  eq(master.council.rowsModel(1)[1].who, "(you)")
  -- awards: to themself and to the guild bank; a player who is not there cannot win anything
  master.council.award(1, "Jorren Ashvale")
  master.council.award(2, "guild bank")
  master.council.award(3, "Mirelle Dunmore")
  is_true(said(master, "Mirelle Dunmore is not in your group and has not answered: there is nobody to award item 3 to."))
  eq(master.council.session().items()[1].winner, "(you)")
  eq(master.council.session().items()[2].winner, "Guild bank")
  eq(master.council.masterModel().pending, 2)
  master.council.trade("(you)")
  master.council.trade("guild bank")
  is_true(said(master, "1 item stays with you: marked as given."))
  is_true(said(master, "1 item is marked as given to Guild bank: you hand it over yourself."))
  eq(master.council.masterModel().pending, 0)
  -- a take-back and a new award change nothing in the awards log either: they are in the practice log, with no raid or phase
  master.council.award(3, "disenchant")
  master.council.unaward(3)
  eq(#master.exchange.log(), 0)
  eq(master.exchange.exportModel(true).count, 0)
  eq(master.exchange.exportModel(true).text, nil)
  local practice = {}
  for _, record in ipairs(master.exchange.practiceLog()) do
    practice[#practice + 1] = { record.item, record.to, record.status or "", record.practice, record.raid, record.phase, record.delivery.state }
  end
  deep_eq(practice, {
    { "Thing 101", "Jorren Ashvale", "", true, nil, nil, "received" },
    { "Thing 102", "Guild bank", "", true, nil, nil, "received" },
    { "Thing 103", "Disenchant", "removed", true, nil, nil, "assigned" },
  })
  -- the end: the results say it was a practice, and the record marks it
  master.council.command("end")
  is_true(said(master, "over (you ended it): 1 raider answered."))
  is_true(said(master, "a practice: only you were asked, and its awards are not logged."))
  eq(said(master, "said hello"), false)
  eq(master.db.council.sessions[1].practice, true)
  eq(master.db.council.exchangeErrors, nil)
  scene.world.advance(5)
  eq(scene.world.sends, sends)
  eq(#raider.said, 0)
end)

test("a practice ends by its timer, and the next session in a group is a real one that is sent and logged", function()
  local scene = alone({ exchange = true })
  local master, raider = scene.master, scene.raider
  queue(scene, 101)
  master.council.command("start 10 practice")
  master.council.award(1, "Jorren Ashvale")
  scene.world.advance(20)
  is_true(said(master, "over (time is up): 0 raiders answered."))
  eq(master.council.masterModel().practice, true)
  eq(#master.exchange.log(), 0)
  -- the group forms: New session, a new queue, and this one is offered to the raider and recorded
  master.council.command("new") -- the practice's award was not given: the first press warns
  master.council.command("new")
  eq(master.council.session(), nil)
  master.joined.inGroup = true
  raider.joined.inGroup = true
  queue(scene, 102)
  master.council.command("start 30") -- no night is loaded: it asks first what the awards are filed under
  eq(said(master, "started:"), false)
  master.council.command("start 30 date")
  is_true(said(master, "started: 1 item, 30 seconds."))
  eq(master.council.masterModel().practice, nil)
  scene.world.advance(1)
  is_true(said(raider, "Jorren Ashvale offers 1 item, 30 seconds to answer."))
  master.council.award(1, "Mirelle Dunmore")
  eq(#master.exchange.log(), 1)
  eq(master.exchange.log()[1].to, "Mirelle Dunmore")
  eq(master.db.council.sessions[1].practice, true)
end)

test("a session reaches the raider, who answers, and the loot master sees it, then the time runs out and both sides close", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101, 102, 103)
  master.council.command("start 30")
  is_true(said(master, "started: 3 items, 30 seconds."))
  scene.world.advance(1)
  -- the raider was offered the items and said hello
  is_true(said(raider, "Jorren Ashvale offers 3 items, 30 seconds to answer."))
  is_true(said(raider, "item 1: " .. link(101, "Thing 101") .. " - answer with /im respond 1 bis, up, os or pass [note]"))
  is_true(said(raider, "item 3: " .. link(103, "Thing 103")))
  is_true(master.council.session().responders() == 0)
  raider.council.offers()
  is_true(said(raider, "item 2 of 3: " .. link(102, "Thing 102") .. " - 29 seconds left, no answer yet"))
  raider.council.respond("2 up my first one")
  is_true(said(raider, "item 2: Upgrade - my first one (sent)"))
  scene.world.advance(1)
  is_true(said(master, "Mirelle Dunmore answered Upgrade on item 2: my first one"))
  eq(master.council.session().responders(), 1)
  master.council.command("results 2")
  is_true(said(master, "item 2: " .. link(102, "Thing 102") .. " - 1 answer (BiS 0, Upgrade 1, Off-spec 0, Pass 0)"))
  is_true(said(master, "  Upgrade: Mirelle Dunmore - my first one"))
  is_true(said(master, "1 raider said hello of 2 in the group."))
  -- a changed mind counts, once
  raider.council.respond("2 bis now I want it")
  scene.world.advance(1)
  is_true(said(master, "Mirelle Dunmore changed to Best in slot on item 2: now I want it"))
  eq(master.council.session().counts(2).total, 1)
  eq(master.council.session().counts(2).b, 1)
  -- the time runs out: the loot master's session ends, the raider's offers close
  scene.world.advance(40)
  is_true(said(master, "over (time is up): 1 raider answered."))
  eq(master.council.session().state, "closed")
  is_true(said(raider, "time is up: 2 items had no answer from you.")) -- their own clock closed the offers before the loot master's end arrived
  eq(count(raider, "the loot master ended the session."), 0)
  raider.council.offers()
  is_true(said(raider, "nothing is on offer."))
  raider.council.respond("2 up")
  is_true(said(raider, "item 2 is not on offer (any more)."))
  -- the record is shapes only
  local saved = master.db.council.sessions[1]
  eq(saved.items[1], 101)
  eq(saved.items[3], 103)
  eq(saved.timer, 30)
  eq(saved.raiders, 1)
  eq(saved.hellos, 1)
  eq(saved.how, "time is up")
  for _, mine in ipairs({ master, raider }) do
    local text = dump(withoutLive(mine.db))
    for _, name in ipairs({ "Jorren", "Ashvale", "Mirelle", "Dunmore" }) do eq(string.find(text, name, 1, true), nil) end
  end
end)

test("the loot master ends a session early, and a raider whose time ran out is told what went unanswered", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101, 102)
  master.council.command("start 20")
  scene.world.advance(1)
  raider.council.respond("1 pass")
  scene.world.advance(1)
  master.council.command("end")
  scene.world.advance(1)
  is_true(said(master, "over (you ended it): 1 raider answered."))
  is_true(said(raider, "the loot master ended the session."))
  master.council.command("end")
  is_true(said(master, "no session is running."))
  -- another session where the raider never answers one item
  queue(scene, 201, 202)
  master.council.command("start 10")
  scene.world.advance(1)
  raider.council.respond("1 os")
  scene.world.advance(15)
  is_true(said(raider, "time is up: 1 item had no answer from you."))
end)

test("the loot master answers for themselves in the same table, without sending anything", function()
  local scene = pair()
  local master = scene.master
  queue(scene, 101)
  master.council.command("start 20")
  is_true(said(master, "answer yourself with /im respond"))
  master.council.respond("1 bis")
  is_true(said(master, "item 1: Best in slot"))
  eq(master.council.session().counts(1).b, 1)
  master.council.command("results")
  is_true(said(master, "  Best in slot: Jorren Ashvale (you)")) -- the name, and that it is this player (the loot owner, 2026-11-16)
  master.council.respond("1 up")
  eq(master.council.session().counts(1).u, 1)
  eq(master.council.session().counts(1).total, 1)
  scene.world.advance(25)
  is_true(said(master, "over (time is up): 1 raider answered."))
  master.council.respond("1 pass")
  is_true(said(master, "item 1 is not on offer (any more)."))
end)

test("more than ten items go out within the game's allowance and all arrive in order", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  for i = 1, 14 do queue(scene, 300 + i) end
  master.council.command("start 120")
  scene.world.advance(1)
  eq(count(raider, "answer with /im respond"), 9) -- the burst of ten: the council, then nine offers
  scene.world.advance(6)
  eq(count(raider, "answer with /im respond"), 14)
  local order = {}
  for _, line in ipairs(raider.said) do
    local n = string.match(line, "^Session: item (%d+): ")
    if n then order[#order + 1] = tonumber(n) end
  end
  deep_eq(order, { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14 })
  eq(master.council.outbox().stats().throttled, 0) -- the game was never asked for too much
end)

test("messages that do not come the way our code sends them are ignored", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101)
  master.council.command("start 60")
  scene.world.advance(1)
  local Wire = {}
  local function send(game, text, chat, from)
    game.send("CHAT_MSG_ADDON", "IMC1", text, chat, from)
  end
  -- an answer to another session (by whisper or the group chat), an answer after a bad code: nothing counts
  send(master.game, "R~1~zzzz~1~u~~~other session", "RAID", "Mirelle Dunmore")
  send(master.game, "R~1~zzzz~1~u~~~other session", "WHISPER", "Mirelle Dunmore")
  send(master.game, "R~1~ml1~1~q~~~bad code", "WHISPER", "Mirelle Dunmore")
  send(master.game, "R~1~ml1~9~u~~~no such item", "WHISPER", "Mirelle Dunmore")
  send(master.game, "R~2~ml1~1~u~~~other version", "WHISPER", "Mirelle Dunmore")
  eq(master.council.session().responders(), 0)
  -- an offer by whisper is not an offer; a hello by group chat is not a hello
  send(raider.game, "I~1~evil1~1~1~60~1~item:999~x", "WHISPER", "Tavian Holt")
  eq(#raider.council.offerList().list(), 1) -- only the real one
  send(master.game, "K~1~ml1~9.9.9", "PARTY", "Tavian Holt")
  master.council.command("results")
  is_true(said(master, "0 raiders said hello of 2 in the group.") or said(master, "1 raider said hello of 2 in the group."))
  eq(Wire.x, nil)
  -- nothing broke, and a proper answer still counts
  raider.council.respond("1 up")
  scene.world.advance(1)
  eq(master.council.session().responders(), 1)
  eq(master.db.council.errorCount, nil)
end)

test("a hostile or broken message in the handler is counted and never shown", function()
  local scene = pair()
  local master = scene.master
  master.game.env.GetTime = function() error("clock trouble") end
  master.game.send("CHAT_MSG_ADDON", "IMC1", "I~1~evil1~1~1~60~1~item:999~x", "PARTY", "Tavian Holt")
  eq(master.db.council.errorCount, 1)
  is_true(string.find(master.db.council.lastError, "clock trouble", 1, true) ~= nil)
  eq(#master.said, 0)
  master.game.send("CHAT_MSG_ADDON", "Other", "anything", "PARTY", "Tavian Holt")
  master.game.send("CHAT_MSG_ADDON", "IMC1", 42, "PARTY", "Tavian Holt")
  eq(master.db.council.errorCount, 1)
end)

test("the bags can be listed and queued by number, and 'all' takes the items with a trade time", function()
  local bags = { [0] = {
    [1] = { id = 401, name = "Crown of the Fallen", quality = 4, bound = true, trade = "3 |4hour:hrs; 59 min" },
    [2] = { id = 402, name = "Sturdy Boots", quality = 3, bound = false },
    [3] = { id = 403, name = "Ring of Ash", quality = 4, bound = true, trade = "20 min" },
  } }
  local scene = pair({ masterEnv = function(env)
    env.C_Container = {
      GetContainerNumSlots = function(bag) return bags[bag] and 4 or 0 end,
      GetContainerItemInfo = function(bag, slot)
        local entry = bags[bag] and bags[bag][slot]
        if not entry then return nil end
        return { hyperlink = link(entry.id, entry.name), itemID = entry.id, quality = entry.quality, isBound = entry.bound }
      end,
    }
    env.C_TooltipInfo = { GetBagItem = function(bag, slot)
      local entry = bags[bag] and bags[bag][slot]
      if not entry then return nil end
      local lines = {}
      if entry.trade then lines[1] = { leftText = "You may trade this item with players that were also eligible to loot this item for the next " .. entry.trade .. " (including time offline)." } end
      return { lines = lines }
    end }
  end })
  local master = scene.master
  master.council.command("bag 1")
  is_true(said(master, "list the bags first"))
  master.council.command("bags")
  is_true(said(master, "1. bag 0 slot 3: " .. link(403, "Thing 403") ~= nil and "1. bag 0 slot 3: " .. link(403, "Ring of Ash") .. " (Epic), 20 min left to trade"))
  is_true(said(master, "2. bag 0 slot 1: " .. link(401, "Crown of the Fallen") .. " (Epic), 3 h 59 min left to trade"))
  is_true(said(master, "3. bag 0 slot 2: " .. link(402, "Sturdy Boots") .. " (Rare), not bound"))
  master.council.command("bag 3 9")
  is_true(said(master, "there is no item 9 in the list."))
  is_true(said(master, "queued 1. "))
  master.council.command("bag all")
  eq(master.council.session().count(), 3) -- the boots, then the two with a trade time
  master.council.command("bag")
  is_true(said(master, "no item chosen"))
  eq(master.council.session().items()[1].item, "item:402::::::::70")
end)

test("a bag list with nothing to offer says so", function()
  local scene = pair({ masterEnv = function(env)
    env.C_Container = { GetContainerNumSlots = function() return 0 end, GetContainerItemInfo = function() return nil end }
    env.C_TooltipInfo = { GetBagItem = function() return nil end }
  end })
  scene.master.council.command("bags")
  is_true(said(scene.master, "no items in your bags can be offered"))
end)

test("respond and offers say what to do when the words are wrong or nothing is on offer", function()
  local scene = pair()
  local raider = scene.raider
  raider.council.respond("")
  is_true(said(raider, "use /im respond <item number> <bis, up, os or pass> [note]"))
  raider.council.respond("1 greed")
  is_true(said(raider, "answer with bis, up, os or pass."))
  raider.council.respond("1 up")
  is_true(said(raider, "item 1 is not on offer (any more)."))
  raider.council.offers()
  is_true(said(raider, "nothing is on offer."))
  raider.council.command("whatever")
  is_true(said(raider, "no session. Commands: add [item], bags, bag <numbers>, list, remove <n>, start [seconds] [raid, custom <name> or practice], results [n], end, new, decided [council, roll or other], quick [reset]. Then /im award <n> <name> and /im trade <name>."))
end)

test("the windows hear about the queue, the offers, the answers and the end through their hooks", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101)
  master.council.command("start 20")
  scene.world.advance(1)
  raider.council.respond("1 up")
  scene.world.advance(1)
  master.council.command("end")
  scene.world.advance(1)
  local names = {}
  for _, event in ipairs(master.events) do names[#names + 1] = event[1] end
  is_true(dump(names):find("onSessionStarted", 1, true) ~= nil)
  is_true(dump(names):find("onResponse", 1, true) ~= nil)
  is_true(dump(names):find("onHello", 1, true) ~= nil)
  is_true(dump(names):find("onEnd", 1, true) ~= nil)
  local offered = {}
  for _, event in ipairs(raider.events) do offered[#offered + 1] = event[1] end
  is_true(dump(offered):find("onOffer", 1, true) ~= nil)
  is_true(dump(offered):find("onOfferChanged", 1, true) ~= nil)
  -- a hook that raises does not stop anything
  master.council.hooks.onQueueChanged = function() error("window trouble") end
  queue(scene, 105)
  is_true(said(master, "queued 1. " .. link(105, "Thing 105")))
end)

test("the game refusing the prefix stops a session before it starts, and a refused message is told and counted", function()
  local scene = pair()
  local master = scene.master
  queue(scene, 101)
  master.joined.encounter = false
  master.game.env.C_ChatInfo.SendAddonMessage = function() return 5 end -- NotInGroup
  master.council.command("start")
  is_true(said(master, "a message could not be sent (NotInGroup)"))
  eq(master.db.council.dropped, 2) -- the council and the offer
  eq(master.db.council.lastDrop, "NotInGroup")
end)

test("the record keeps a timeline of the session on each side: when, what, which item, the answer or a count, and no names", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101, 102)
  master.council.command("start 30")
  scene.world.advance(1)
  raider.council.respond("2 up")
  scene.world.advance(1)
  master.council.command("end")
  scene.world.advance(1)
  local function kinds(mine)
    local list = {}
    for _, row in ipairs(mine.db.council.log) do list[#list + 1] = row.e end
    return table.concat(list, " ")
  end
  eq(kinds(master), "start hello got end") -- (its own end coming back is not logged)
  -- (the hello goes out with the first offer; the raider's own answer comes back from the group chat as one heard)
  eq(kinds(raider), "council offer hello-sent offer answer heard ended")
  local log = master.db.council.log
  eq(log[1].n, 2) -- the start: two items
  eq(log[1].c, 30) -- and the timer
  eq(log[2].c, nil) -- the hello of a client that told no class
  eq(log[3].n, 2)
  eq(log[3].c, "u")
  is_true(log[3].t > log[1].t)
  local text = dump(withoutLive(master.db)) .. dump(withoutLive(raider.db))
  for _, name in ipairs({ "Jorren", "Ashvale", "Mirelle", "Dunmore" }) do eq(string.find(text, name, 1, true), nil) end
  -- limited, like the rest
  for _ = 1, 450 do master.game.send("CHAT_MSG_ADDON", "IMC1", "K~1~ml1~0.0.12~MAGE", "WHISPER", "Someone Else") end
  eq(#master.db.council.log, 400)
end)

local function count_events(mine, name)
  local n = 0
  for _, event in ipairs(mine.events) do
    if event[1] == name then n = n + 1 end
  end
  return n
end

test("when every offer is over the windows are told once: the loot master ending it, the end arriving, or the time running out", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101, 102)
  master.council.command("start 20")
  scene.world.advance(1)
  eq(count_events(raider, "onOffersClosed"), 0)
  eq(count_events(master, "onOffersClosed"), 0)
  master.council.command("end")
  eq(count_events(master, "onOffersClosed"), 1) -- the loot master's own offers
  scene.world.advance(1)
  eq(count_events(raider, "onOffersClosed"), 1) -- the end came by the group chat
  eq(master.council.openOffers(), 0)
  eq(raider.council.openOffers(), 0)
  -- the time running out on the raider's own clock, before any end arrives
  local second = pair()
  queue(second, 201)
  second.master.council.command("start 10")
  second.world.advance(1)
  eq(second.raider.council.openOffers(), 1)
  second.world.advance(11)
  eq(count_events(second.raider, "onOffersClosed"), 1)
  second.world.advance(10) -- the loot master's end arrives later: nothing more is told
  eq(count_events(second.raider, "onOffersClosed"), 1)
end)

test("an offer of another session still open keeps the windows open", function()
  local scene = pair()
  local raider = scene.raider
  raider.game.send("CHAT_MSG_ADDON", "IMC1", "I~1~aaa1~1~1~600~4~item:5~First", "PARTY", "Tavian Holt")
  raider.game.send("CHAT_MSG_ADDON", "IMC1", "I~1~bbb1~1~1~10~4~item:6~Second", "PARTY", "Orla Finch")
  eq(raider.council.openOffers(), 2)
  raider.game.send("CHAT_MSG_ADDON", "IMC1", "X~1~bbb1", "PARTY", "Orla Finch")
  eq(raider.council.openOffers(), 1)
  eq(count_events(raider, "onOffersClosed"), 0)
  raider.game.send("CHAT_MSG_ADDON", "IMC1", "X~1~aaa1", "PARTY", "Tavian Holt")
  eq(count_events(raider, "onOffersClosed"), 1)
end)

test("a session can be started in ordinary combat: the messages go out and the raider is offered the items", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101, 102)
  master.joined.combat = true
  raider.joined.combat = true
  master.council.command("start 30")
  eq(master.council.session().state, "running")
  scene.world.advance(1)
  is_true(said(raider, "Jorren Ashvale offers 2 items, 30 seconds to answer."))
  raider.council.respond("1 up")
  scene.world.advance(1)
  eq(master.council.session().responders(), 1)
  master.council.command("end")
  is_true(said(master, "over (you ended it): 1 raider answered."))
end)

-- A loot master who has the epics of the given item ids (default 101) in the bag, a fake trade window, and a raider in the group
-- (the unit party1, or raid2 in a raid), with a running session of those items.
local function tradingPair(options)
  options = options or {}
  local ids = options.ids or { 101 }
  local bags = { [0] = {} }
  for i, id in ipairs(ids) do bags[0][i + 1] = { id = id, name = "Thing " .. id } end
  local trade = {}
  local scene = pair({ exchange = options.exchange, masterEnv = function(env, game)
    trade.world = FakeTrade.install(game, { bags = bags, opens = options.opens })
    env.UnitExists = function(unit) return unit == "party1" or unit == "raid2" or unit == "target" end
    env.GetUnitName = function(unit)
      if unit == "party1" or unit == "raid2" or unit == "target" then return "Mirelle Dunmore" end
    end
  end })
  scene.trade = trade.world
  queue(scene, unpack(ids))
  scene.master.council.command(options.exchange and "start 60 date" or "start 60") -- (no night is loaded: the date only)
  return scene
end

local function pickups(scene)
  local list = {}
  for _, call in ipairs(scene.trade.calls) do
    if call[1] == "pickup" then list[#list + 1] = call[3] end
  end
  return list
end

test("the loot master awards an item, then trades with the winner: the window opens, the item goes in, and once the trade is complete the item is given", function()
  local scene = tradingPair()
  local master = scene.master
  master.council.award(1, "Mirelle Dunmore")
  is_true(said(master, "item 1 (" .. link(101, "Thing 101") .. ") is awarded to Mirelle Dunmore. Press Trade next to their name, or type /im trade Mirelle Dunmore."))
  eq(master.council.session().items()[1].winner, "Mirelle Dunmore")
  eq(master.council.session().items()[1].given, nil)
  eq(count_events(master, "onAwarded"), 1)
  eq(#scene.trade.calls, 0) -- awarding trades nothing
  master.council.trade("Mirelle Dunmore")
  deep_eq(scene.trade.calls[1], { "initiate", "party1" })
  scene.world.advance(2)
  is_true(scene.trade.slots[1] ~= nil)
  is_true(said(master, "Mirelle Dunmore can have the item: it is in the trade window."))
  eq(master.council.session().items()[1].given, nil)
  scene.trade.accept()
  scene.world.advance(2)
  eq(master.council.session().items()[1].given, true)
  eq(master.council.masterModel().items[1].given, true)
  eq(master.council.masterModel().items[1].winner, "Mirelle Dunmore")
  eq(master.council.masterModel().pending, 0)
  eq(count_events(master, "onGiven"), 1)
  local kinds = {}
  for _, row in ipairs(master.db.council.log) do kinds[#kinds + 1] = row.e .. (row.n and (":" .. row.n) or "") end
  is_true(table.concat(kinds, " "):find("award:1", 1, true) ~= nil)
  is_true(table.concat(kinds, " "):find("given:1", 1, true) ~= nil)
  eq(master.db.tradetest.runs[1].result, "completed")
  local text = dump(withoutLive(master.db))
  for _, name in ipairs({ "Mirelle", "Dunmore" }) do eq(string.find(text, name, 1, true), nil) end
end)

test("only what a raider won is put into the trade with them; an item nobody won is never touched, and a raider who won nothing gets no trade", function()
  local scene = tradingPair({ ids = { 101, 102, 103 } })
  local master = scene.master
  master.council.trade("Mirelle Dunmore")
  is_true(said(master, "Mirelle Dunmore has no awarded items waiting. Award an item first: /im award <item number> <name>."))
  eq(#scene.trade.calls, 0)
  master.council.award(2, "Mirelle Dunmore")
  master.council.trade("Mirelle Dunmore")
  scene.world.advance(3)
  deep_eq(pickups(scene), { 3 }) -- the bag slot of item 102, and no other
  is_true(string.find(scene.trade.slots[1], "Hitem:102:", 1, true) ~= nil)
  eq(scene.trade.slots[2], nil)
  scene.trade.accept()
  scene.world.advance(2)
  deep_eq({ master.council.session().items()[1].given, master.council.session().items()[2].given, master.council.session().items()[3].given }, { nil, true, nil })
  master.council.trade("Mirelle Dunmore") -- nothing is left to give
  is_true(count(master, "has no awarded items waiting") == 2)
end)

test("everything awarded to a raider goes into one trade, in the order of the items, and only those that went through are given", function()
  local scene = tradingPair({ ids = { 101, 102, 103 } })
  local master = scene.master
  master.council.award(3, "Mirelle Dunmore")
  master.council.award(1, "Mirelle Dunmore")
  master.council.trade("Mirelle Dunmore")
  scene.world.advance(6)
  deep_eq(pickups(scene), { 2, 4 }) -- items 101 and 103
  is_true(said(master, "Mirelle Dunmore can have 2 items: they are in the trade window."))
  scene.trade.slots[2], scene.trade.slotFrom[2] = nil, nil -- the loot master takes the second one out by hand
  master.game.send("TRADE_PLAYER_ITEM_CHANGED", 2)
  scene.trade.accept()
  scene.world.advance(2)
  local items = master.council.session().items()
  deep_eq({ items[1].given, items[2].given, items[3].given }, { true, nil, nil })
  eq(items[3].winner, "Mirelle Dunmore") -- still awarded: the next trade carries it
  eq(master.council.masterModel().pending, 1)
  -- and when it is the first one that comes out, the second is the one that is given
  local other = tradingPair({ ids = { 101, 102, 103 } })
  other.master.council.award(1, "Mirelle Dunmore")
  other.master.council.award(3, "Mirelle Dunmore")
  other.master.council.trade("Mirelle Dunmore")
  other.world.advance(6)
  other.trade.slots[1], other.trade.slotFrom[1] = nil, nil
  other.master.game.send("TRADE_PLAYER_ITEM_CHANGED", 1)
  other.trade.accept()
  other.world.advance(2)
  local later = other.master.council.session().items()
  deep_eq({ later[1].given, later[2].given, later[3].given }, { nil, nil, true })
end)

test("a name is matched without regard to case and spaces, in a raid too; a name that is not in the group, or no name, awards nothing", function()
  local scene = tradingPair()
  local master = scene.master
  master.council.award(1, "  mirelle   DUNMORE ")
  eq(master.council.session().items()[1].winner, "Mirelle Dunmore") -- the game's spelling
  master.council.trade("MIRELLE dunmore")
  deep_eq(scene.trade.calls[1], { "initiate", "party1" })
  scene.world.advance(5)
  scene.trade.cancel()
  scene.world.advance(2)
  master.council.award(1, "Nobody Here")
  is_true(said(master, "Nobody Here is not in your group and has not answered: there is nobody to award item 1 to."))
  eq(master.council.session().items()[1].winner, "Mirelle Dunmore") -- unchanged
  master.council.award(1, "")
  is_true(said(master, " is not in your group and has not answered: there is nobody to award item 1 to."))
  local raid = tradingPair()
  raid.master.joined.raid = true
  raid.master.council.award(1, "Mirelle Dunmore")
  raid.master.council.trade("Mirelle Dunmore")
  deep_eq(raid.trade.calls[1], { "initiate", "raid2" })
end)

test("an award can be changed or taken back until the item is given; a given item is final", function()
  local scene = tradingPair()
  local master = scene.master
  master.council.award(1, "Mirelle Dunmore")
  master.council.unaward(1)
  is_true(said(master, "item 1 is not awarded to Mirelle Dunmore any more."))
  eq(master.council.session().items()[1].winner, nil)
  eq(count_events(master, "onAwarded"), 2)
  master.council.trade("Mirelle Dunmore")
  is_true(said(master, "has no awarded items waiting"))
  master.council.unaward(1)
  is_true(said(master, "item 1 is not awarded to anybody."))
  master.council.award(1, "(you)") -- the loot master keeps it ...
  master.council.award(1, "Mirelle Dunmore") -- ... no, the raider gets it
  eq(master.council.session().items()[1].winner, "Mirelle Dunmore")
  master.council.trade("Mirelle Dunmore")
  scene.world.advance(2)
  scene.trade.accept()
  scene.world.advance(2)
  master.council.award(1, "(you)")
  is_true(said(master, "Item 1 was given already."))
  master.council.unaward(1)
  is_true(said(master, "Item 1 was given already."))
  eq(master.council.session().items()[1].winner, "Mirelle Dunmore")
end)

test("the answer of a raider sets the spelling of the winner; a winner who did not answer is marked on their waiting row", function()
  local scene = tradingPair({ ids = { 101, 102 } })
  local master, raider = scene.master, scene.raider
  scene.world.advance(1) -- the offer arrives
  raider.council.respond("1 up")
  scene.world.advance(1) -- and the answer
  master.council.award(1, "mirelle dunmore")
  local rows = master.council.rowsModel(1)
  eq(#rows, 1)
  deep_eq({ rows[1].who, rows[1].winner, rows[1].given, rows[1].label }, { "Mirelle Dunmore", true, nil, "Upgrade" })
  master.council.award(2, "Mirelle Dunmore") -- she did not answer item 2
  rows = master.council.rowsModel(2)
  eq(#rows, 1)
  deep_eq({ rows[1].who, rows[1].winner, rows[1].label, rows[1].code, rows[1].missing }, { "Mirelle Dunmore", true, "Waiting", nil, true })
  master.council.unaward(2)
  rows = master.council.rowsModel(2)
  deep_eq({ #rows, rows[1].who, rows[1].winner, rows[1].missing }, { 1, "Mirelle Dunmore", nil, true })
end)

test("the loot master can keep an item: it is awarded under their own name and marked as given without a trade", function()
  local scene = pair()
  local master = scene.master
  queue(scene, 101)
  master.council.command("start 60")
  master.council.award(1, "Jorren Ashvale") -- their own name, as the game spells it
  eq(master.council.session().items()[1].winner, "(you)")
  is_true(said(master, "item 1 (" .. link(101, "Thing 101") .. ") is awarded to (you). Press Trade next to your name when you have it."))
  master.council.trade("(you)")
  is_true(said(master, "1 item stays with you: marked as given."))
  eq(master.council.session().items()[1].given, true)
  eq(count_events(master, "onGiven"), 1)
end)

test("nothing is awarded before the session starts, and there is nothing to award or trade without a session or with an item that is not there", function()
  local scene = pair()
  scene.master.council.award(1, "Mirelle Dunmore")
  is_true(said(scene.master, "there is no session to award from."))
  scene.master.council.trade("Mirelle Dunmore")
  is_true(said(scene.master, "there is no session to give items from."))
  queue(scene, 101)
  scene.master.council.award(1, "Mirelle Dunmore")
  is_true(said(scene.master, "Start the session first."))
  scene.master.council.command("start 60")
  scene.master.council.award(5, "Mirelle Dunmore")
  is_true(said(scene.master, "there is no item 5."))
  scene.master.council.unaward(5)
  is_true(said(scene.master, "there is no item 5."))
end)

test("the chat commands: /im award with a number and a name, clear, and the list; /im trade with a name, stop, and the list", function()
  local scene = tradingPair({ ids = { 101, 102 } })
  local master = scene.master
  master.council.awardCommand("")
  is_true(said(master, "nothing is awarded yet."))
  master.council.awardCommand("1")
  is_true(said(master, "use /im award <item number> <name>"))
  master.council.awardCommand("banana split")
  is_true(said(master, "use /im award <item number> <name>"))
  master.council.awardCommand("clear")
  is_true(said(master, "use /im award clear <item number>"))
  master.council.awardCommand("1 Mirelle Dunmore")
  eq(master.council.session().items()[1].winner, "Mirelle Dunmore")
  master.council.awardCommand("")
  is_true(said(master, "1. " .. link(101, "Thing 101") .. " - awarded to Mirelle Dunmore"))
  master.council.awardCommand("clear 1")
  eq(master.council.session().items()[1].winner, nil)
  master.council.awardCommand("2 Mirelle Dunmore")
  master.council.tradeCommand("")
  is_true(said(master, "2. " .. link(102, "Thing 102") .. " - awarded to Mirelle Dunmore"))
  master.council.tradeCommand("1 Mirelle Dunmore")
  is_true(said(master, "items are traded to the player who won them. Award the item first: /im award 1 <name>, then /im trade <name>."))
  eq(#scene.trade.calls, 0)
  master.council.tradeCommand("Mirelle Dunmore")
  deep_eq(scene.trade.calls[1], { "initiate", "party1" })
  master.council.tradeCommand("stop")
  is_true(said(master, "Trade: stopped."))
end)

test("New session warns before it drops awards that are not given yet, and the items cannot be queued over them", function()
  local scene = tradingPair({ ids = { 101, 102 } })
  local master = scene.master
  master.council.award(1, "Mirelle Dunmore")
  master.council.award(2, "Mirelle Dunmore")
  master.council.command("end")
  eq(master.council.masterModel().state, "closed")
  eq(master.council.masterModel().pending, 2)
  master.council.add(link(555, "Thing 555"))
  is_true(said(master, "2 awarded items are not given yet. Trade them first, or type /im session new twice to drop them."))
  master.council.reset()
  is_true(said(master, "2 awarded items are not given yet. Press New session again to drop them."))
  eq(master.council.session().state, "closed") -- still there
  is_true(master.council.masterModel().notice ~= nil)
  scene.world.advance(11) -- the warning has run out
  eq(master.council.masterModel().notice, nil)
  master.council.reset()
  eq(master.council.session().state, "closed")
  master.council.reset() -- a second press in time
  eq(master.council.session(), nil)
  eq(master.council.masterModel().state, "none")
end)

test("New session drops a session with nothing waiting at once", function()
  local scene = tradingPair()
  local master = scene.master
  master.council.command("end")
  master.council.reset()
  eq(master.council.session(), nil)
  local other = tradingPair()
  other.master.council.award(1, "Mirelle Dunmore")
  other.master.council.command("end")
  other.master.council.trade("Mirelle Dunmore")
  other.world.advance(2)
  other.trade.accept()
  other.world.advance(2)
  other.master.council.reset() -- given: nothing to lose
  eq(other.master.council.session(), nil)
end)

test("the Decided by setting: every award records the one in force, it stays until changed, and the chat says what it is", function()
  local scene = tradingPair({ exchange = true, ids = { 101, 102, 103 } })
  local master = scene.master
  master.council.command("decided")
  is_true(said(master, "awards are recorded as decided by Council. /im session decided council, roll or other changes it."))
  eq(master.council.masterModel().decision, "council")
  master.council.award(1, "Mirelle Dunmore")
  master.council.command("decided Roll")
  is_true(said(master, "awards from now on are recorded as decided by Roll. It stays until you change it."))
  eq(master.db.settings.decision, "roll")
  eq(master.council.masterModel().decision, "roll")
  master.council.award(2, "Mirelle Dunmore")
  local log = master.exchange.log()
  eq(log[1].decision, "council")
  eq(log[2].decision, "roll")
  -- a word it does not know changes nothing
  master.council.decide("greed")
  is_true(said(master, "decided takes council, roll or other."))
  eq(master.db.settings.decision, "roll")
  -- an item awarded again records the setting of that moment
  master.council.decide("other")
  master.council.award(1, "Mirelle Dunmore")
  eq(log[1].status, "removed")
  eq(log[#log].decision, "other")
  -- a saved value this build does not know reads as council
  master.db.settings.decision = "epgp"
  eq(master.council.masterModel().decision, "council")
end)

test("every award, take-back and delivery of a session is recorded for the Raid Desk, with ids from the session", function()
  local scene = tradingPair({ exchange = true, ids = { 101, 102, 103 } })
  local master = scene.master
  master.council.award(1, "Mirelle Dunmore")
  master.council.award(2, "Mirelle Dunmore")
  local log = master.exchange.log()
  eq(#log, 2)
  eq(log[1].to, "Mirelle Dunmore")
  eq(log[1].itemId, 101)
  eq(log[1].item, "Thing 101")
  deep_eq(log[1].delivery, { state = "assigned" })
  eq(log[1].decision, "council")
  is_true(log[1].id:match("^s%-%w+%-%w%w%w%w%-1$") ~= nil)
  eq(log[2].session, log[1].session)
  -- taking one back removes it, awarding it to somebody else makes a new award
  master.council.unaward(2)
  eq(log[2].status, "removed")
  master.council.award(3, "Mirelle Dunmore")
  eq(#master.exchange.log(), 3)
  -- the trade
  master.council.trade("Mirelle Dunmore")
  scene.world.advance(6)
  scene.trade.accept()
  scene.world.advance(2)
  eq(log[1].delivery.state, "received")
  eq(log[1].delivery.how, "trade")
  eq(log[3].delivery.state, "received")
  eq(log[2].status, "removed")
  eq(log[2].delivery.state, "assigned") -- a removed award is not delivered
  local vm = master.exchange.exportModel(true)
  eq(vm.count, 3)
  eq(master.exchange.verify(vm.text), 3)
end)

test("the loot master's own items and the pseudo recipients are recorded under their labels and marked given by hand", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  queue(scene, 101, 102)
  master.council.command("start 60 date")
  master.council.award(1, "Jorren Ashvale")
  master.council.award(2, "Guild Bank")
  local log = master.exchange.log()
  eq(log[1].to, "Jorren Ashvale")
  eq(log[2].pseudo, "guild-bank")
  eq(log[2].to, "Guild bank")
  eq(master.council.session().items()[2].winner, "Guild bank")
  master.council.trade("(you)")
  master.council.trade("guild bank")
  is_true(said(master, "1 item stays with you: marked as given."))
  is_true(said(master, "1 item is marked as given to Guild bank: you hand it over yourself."))
  eq(log[1].delivery.how, "manual")
  eq(log[2].delivery.how, "manual")
  eq(master.council.masterModel().pending, 0)
  eq(master.council.session().items()[2].given, true)
end)

test("a session that cannot reach the exchange goes on, and says nothing to the raiders", function()
  local broken = setmetatable({}, { __index = function() return function() error("boom") end end })
  local scene = pair({ exchange = broken })
  local master = scene.master
  queue(scene, 101)
  master.council.command("start 60")
  master.council.award(1, "Mirelle Dunmore")
  eq(master.council.session().items()[1].winner, "Mirelle Dunmore")
  is_true(master.db.council.exchangeErrors >= 2) -- beginSession and awarded
  is_true(string.find(master.db.council.lastExchangeError, "boom", 1, true) ~= nil)
  eq(master.db.council.errorCount, nil)
end)

test("a session knows whether it is running, for the import window", function()
  local scene = pair()
  eq(scene.master.council.sessionOpen(), false)
  queue(scene, 101)
  eq(scene.master.council.sessionOpen(), false)
  scene.master.council.command("start 60")
  eq(scene.master.council.sessionOpen(), true)
  scene.master.council.command("end")
  eq(scene.master.council.sessionOpen(), false)
end)

test("the loot master's window says where each item drops when that is known, and a failing lookup says nothing", function()
  local asked = {}
  local scene = pair({ sourceOf = function(id)
    asked[#asked + 1] = id
    if id == 101 then return "Warden of Fixtures, Hollow Test Keep" end
    if id == 102 then error("journal trouble") end
    if id == 103 then return "" end
    return nil
  end })
  queue(scene, 101, 102, 103, 104)
  local items = scene.master.council.masterModel().items
  eq(items[1].source, "Warden of Fixtures, Hollow Test Keep")
  eq(items[2].source, nil)
  eq(items[3].source, nil)
  eq(items[4].source, nil)
  deep_eq(asked, { 101, 102, 103, 104 })
end)

test("without a source lookup the window's items have no source", function()
  local scene = pair()
  queue(scene, 101)
  eq(scene.master.council.masterModel().items[1].source, nil)
end)

test("the raiders asked: the group at the start; who has not answered an item is Waiting, then No response; the counter counts answers", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101, 102)
  master.council.command("start 30")
  scene.world.advance(1)
  raider.council.respond("1 up")
  scene.world.advance(1)
  local model = master.council.masterModel()
  eq(model.answers, 1)
  eq(model.expected, 4) -- two raiders asked (the loot master and the raider), two items
  eq(model.items[1].asked, 2)
  local rows = master.council.rowsModel(1)
  deep_eq({ #rows, rows[1].who, rows[1].label, rows[2].who, rows[2].label, rows[2].missing }, { 2, "Mirelle Dunmore", "Upgrade", "(you)", "Waiting", true })
  rows = master.council.rowsModel(2)
  deep_eq({ #rows, rows[1].label, rows[2].label }, { 2, "Waiting", "Waiting" })
  master.council.respond("2 pass")
  eq(master.council.masterModel().answers, 2)
  master.council.command("end")
  rows = master.council.rowsModel(1)
  deep_eq({ rows[2].who, rows[2].label }, { "(you)", "No response" })
  rows = master.council.rowsModel(2)
  deep_eq({ rows[1].who, rows[1].label, rows[2].who, rows[2].label }, { "(you)", "Pass", "Mirelle Dunmore", "No response" })
  -- a raider who joins after the start was not asked
  eq(master.council.masterModel().expected, 4)
end)

test("a practice asks the loot master alone: an item they did not answer says No response after the end", function()
  local scene = alone()
  local master = scene.master
  queue(scene, 101, 102, 103)
  master.council.command("start 30")
  master.council.respond("1 bis lol")
  eq(master.council.masterModel().answers, 1)
  eq(master.council.masterModel().expected, 3)
  deep_eq({ master.council.rowsModel(2)[1].who, master.council.rowsModel(2)[1].label }, { "(you)", "Waiting" })
  scene.world.advance(40)
  deep_eq({ #master.council.rowsModel(2), master.council.rowsModel(2)[1].label }, { 1, "No response" })
  eq(#master.council.rowsModel(1), 1) -- the answered item has only the answer
  eq(master.council.rowsModel(1)[1].label, "Best in slot")
end)

test("a note: written before the answer it goes with it; changed after, the answer goes again and the loot master sees the new note", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101, 102)
  master.council.command("start 60")
  scene.world.advance(1)
  local sid = raider.council.offerList().list()[1].sid
  -- before the answer: kept, nothing sent
  local sends = scene.world.sends
  is_true(raider.council.setNote(sid, 1, "for my off-spec"))
  eq(scene.world.sends, sends)
  eq(raider.council.offerModel().rows[1].note, "for my off-spec")
  -- the answer (from the window: no note given) carries it
  raider.council.answer(1, "o", nil, sid)
  scene.world.advance(1)
  is_true(said(master, "Mirelle Dunmore answered Off-spec on item 1: for my off-spec"))
  eq(master.council.session().rows(1)[1].note, "for my off-spec")
  -- changed after the answer: sent again with the same answer
  is_true(raider.council.setNote(sid, 1, "actually main spec"))
  is_true(said(raider, "item 1: note changed - actually main spec (sent)"))
  scene.world.advance(1)
  is_true(said(master, "Mirelle Dunmore changed the note on item 1: actually main spec"))
  eq(master.council.session().rows(1)[1].note, "actually main spec")
  eq(master.council.session().rows(1)[1].code, "o")
  eq(master.council.session().counts(1).total, 1)
  -- a new answer keeps the note; /im respond without a note keeps it too
  raider.council.answer(1, "u", nil, sid)
  scene.world.advance(1)
  is_true(said(master, "Mirelle Dunmore changed to Upgrade on item 1: actually main spec"))
  raider.council.respond("1 bis")
  scene.world.advance(1)
  eq(master.council.session().rows(1)[1].note, "actually main spec")
  -- an empty note takes it out
  raider.council.setNote(sid, 1, "")
  scene.world.advance(1)
  is_true(said(master, "Mirelle Dunmore changed the note on item 1 (no note now)"))
  eq(master.council.session().rows(1)[1].note, "")
  eq(raider.council.offerModel().rows[1].note, nil)
  -- after the time, a note cannot be changed
  scene.world.advance(70)
  eq(raider.council.setNote(sid, 1, "too late"), false)
  is_true(said(raider, "item 1 is not on offer (any more): the note was not changed."))
end)

test("the loot master's own note in a practice: written, answered, changed", function()
  local scene = alone()
  local master = scene.master
  queue(scene, 101)
  master.council.command("start 60")
  local sid = master.council.session().id
  master.council.setNote(sid, 1, "lol")
  master.council.answer(1, "b", nil, sid)
  eq(master.council.session().rows(1)[1].note, "lol")
  master.council.setNote(sid, 1, "not lol")
  is_true(said(master, "item 1: note changed - not lol"))
  eq(master.council.session().rows(1)[1].note, "not lol")
  eq(master.council.session().rows(1)[1].code, "b")
end)

test("a note saved as it was sends nothing, and a repeated answer is not told as a changed note", function()
  local scene = pair()
  local master, raider = scene.master, scene.raider
  queue(scene, 101)
  master.council.command("start 60")
  scene.world.advance(1)
  local sid = raider.council.offerList().list()[1].sid
  raider.council.setNote(sid, 1, "for my off-spec")
  raider.council.answer(1, "o", nil, sid)
  scene.world.advance(1)
  local sends = scene.world.sends
  is_true(raider.council.setNote(sid, 1, "for my off-spec"))
  is_true(raider.council.setNote(sid, 1, "  for my off-spec  ")) -- the same once cleaned
  eq(scene.world.sends, sends)
  -- the same answer arriving twice (a resend) is not a change
  raider.council.respond("1 os for my off-spec")
  scene.world.advance(1)
  eq(count(master, "changed the note"), 0)
  eq(count(master, "changed to"), 0)
end)

test("an item awarded to Disenchant or the guild bank shows Awarded, never a missing answer", function()
  local scene = alone()
  local master = scene.master
  queue(scene, 101, 102)
  master.council.command("start 30")
  master.council.award(1, "disenchant")
  master.council.award(2, "guild bank")
  for n, label in ipairs({ "Disenchant", "Guild bank" }) do
    local rows = master.council.rowsModel(n)
    local last = rows[#rows]
    deep_eq({ last.who, last.label, last.winner, last.missing }, { label, "Awarded", true, nil })
  end
  scene.world.advance(40)
  eq(master.council.rowsModel(1)[#master.council.rowsModel(1)].label, "Awarded")
end)

test("Trade pressed again while the item is in the window: the trade there still counts, for one item or for two", function()
  local scene = tradingPair({ exchange = true })
  local master = scene.master
  master.council.award(1, "Mirelle Dunmore")
  master.council.trade("Mirelle Dunmore")
  scene.world.advance(2)
  is_true(scene.trade.slots[1] ~= nil)
  scene.trade.bags[0][2].locked = true -- the game locks a bag slot while its item is in the trade window
  master.council.trade("Mirelle Dunmore") -- a double click, or the raider is slow to accept
  is_true(said(master, "the items are in the trade window with Mirelle Dunmore already: both of you press Trade there."))
  scene.world.advance(2)
  scene.trade.bags[0][2].locked = nil
  scene.trade.accept()
  scene.world.advance(2)
  eq(master.council.session().items()[1].given, true)
  local two = tradingPair({ exchange = true, ids = { 101, 102 } })
  two.master.council.award(1, "Mirelle Dunmore")
  two.master.council.award(2, "Mirelle Dunmore")
  two.master.council.trade("Mirelle Dunmore") -- both go in
  two.world.advance(3)
  is_true(two.trade.slots[1] ~= nil and two.trade.slots[2] ~= nil)
  two.trade.bags[0][2].locked, two.trade.bags[0][3].locked = true, true
  two.master.council.trade("Mirelle Dunmore") -- item 2's row still shows Trade
  two.world.advance(3)
  two.trade.bags[0][2].locked, two.trade.bags[0][3].locked = nil, nil
  two.trade.accept()
  two.world.advance(2)
  local items = two.master.council.session().items()
  deep_eq({ items[1].given, items[2].given }, { true, true })
end)

test("while an item is in the trade window its award cannot be changed or taken back; the trade then marks the right winner", function()
  local scene = tradingPair({ exchange = true })
  local master = scene.master
  master.council.award(1, "Mirelle Dunmore")
  master.council.trade("Mirelle Dunmore")
  scene.world.advance(2)
  is_true(scene.trade.slots[1] ~= nil)
  master.council.award(1, "disenchant")
  is_true(said(master, "item 1 is in the trade with Mirelle Dunmore: finish or close the trade before changing who gets it."))
  master.council.unaward(1)
  is_true(said(master, "item 1 is in the trade with Mirelle Dunmore: finish or close the trade before taking the award back."))
  eq(master.council.session().items()[1].winner, "Mirelle Dunmore")
  scene.trade.accept()
  scene.world.advance(2)
  local log = master.db.awards.log
  eq(log[#log].to, "Mirelle Dunmore")
  eq(log[#log].delivery.state, "received")
end)

-- What a session's awards are filed under (the loot owner's decision 1a of 2026-11-15) ----------------------------------------------

-- The loot master's server time (the exchange's clock in these tests), and a night copied `hours` ago with this raid (nil: none).
local function serverNow(mine) return 1796867000 + math.floor(mine.game.clock) end
local function loadNight(mine, hours, raid, id)
  mine.db.night = { id = id or "n-test", at = serverNow(mine) - hours * 3600, phase = 2, raid = raid, roster = {}, priorities = {} }
end
local RAID = { id = "raid-20261209", date = "2026-12-09", name = "Molten Core" }

-- Start asks through this hook, as the window does; the requests are kept to be answered.
local function asking(mine)
  local requests = {}
  mine.council.hooks.onFilingChoice = function(request) requests[#requests + 1] = request end
  return requests
end

local function filedLine(mine)
  local model = mine.council.masterModel()
  if not model.filed then return nil, model.filedWarn end
  return model.filed.before .. (model.filed.name or "") .. model.filed.after, model.filedWarn
end

local function ids(choices)
  local list = {}
  for i, choice in ipairs(choices) do list[i] = choice.id end
  return list
end

test("Start with no night loaded asks first and offers nothing; Custom starts it under the date's name, with no raid or phase", function()
  local scene = pair({ exchange = true })
  local master, raider = scene.master, scene.raider
  local requests = asking(master)
  queue(scene, 101, 102)
  deep_eq({ filedLine(master) }, { "Filed under: no raid, only the date (no night is loaded)", true })
  local sends = scene.world.sends
  master.council.start("45")
  eq(#requests, 1)
  deep_eq(requests[1].question.warnings, { "No night is loaded." })
  deep_eq(ids(requests[1].question.choices), { "import", "date" })
  eq(master.council.session().state, "building")
  eq(said(master, "started:"), false)
  scene.world.advance(3)
  eq(scene.world.sends, sends) -- nothing is offered before a choice
  eq(said(raider, "offers"), false)
  requests[1].choose("date")
  local day = master.exchange.defaultLabel()
  is_true(said(master, "started: 2 items, 45 seconds."))
  is_true(said(master, "Filed under: " .. day .. " (no raid)."))
  deep_eq({ filedLine(master) }, { "Filed under: " .. day .. " (no raid)", false })
  scene.world.advance(1)
  is_true(said(raider, "Jorren Ashvale offers 2 items, 45 seconds to answer."))
  master.council.award(1, "Mirelle Dunmore")
  local record = master.exchange.log()[1]
  eq(record.raid, nil)
  eq(record.phase, nil)
  eq(record.label, day)
  eq(#requests, 1)
end)

test("an unanswered question (Cancel or Escape) starts nothing, and the next Start asks again", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 3 * 24, RAID)
  local requests = asking(master)
  queue(scene, 101)
  local sends = scene.world.sends
  master.council.start("60")
  scene.world.advance(30)
  eq(master.council.session().state, "building")
  eq(scene.world.sends, sends)
  eq(#master.exchange.log(), 0)
  master.council.start("60")
  eq(#requests, 2)
  requests[2].choose("night")
  eq(master.council.session().state, "running")
end)

test("an old night: File under starts it under that raid, the chat says so instead of asking for tonight's night, and every award follows", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 3 * 24, RAID)
  local requests = asking(master)
  queue(scene, 101, 102)
  deep_eq({ filedLine(master) }, { "Filed under: Molten Core, Wed, Dec 9 (night copied 3 days ago)", true })
  master.council.start("60")
  deep_eq(requests[1].question.warnings, { "The night loaded was copied 3 days ago." })
  deep_eq(requests[1].question.choices[1], { id = "night", before = "File under ", name = "Molten Core", after = ", Wed, Dec 9" })
  deep_eq(ids(requests[1].question.choices), { "night", "import", "date" })
  requests[1].choose("night")
  is_true(said(master, "started: 2 items, 60 seconds."))
  is_true(said(master, "Filed under: Molten Core, Wed, Dec 9 (night copied 3 days ago)."))
  eq(said(master, "import tonight's night"), false)
  deep_eq(master.council.session().filed, { how = "night", night = "n-test", copied = master.db.night.at, phase = 2, raid = "raid-20261209",
    name = "Molten Core", date = "2026-12-09" })
  deep_eq({ filedLine(master) }, { "Filed under: Molten Core, Wed, Dec 9 (night copied 3 days ago)", false })
  master.council.award(1, "Mirelle Dunmore")
  master.council.command("end")
  -- a new night is loaded after the session; an award changed now still follows the session's choice
  loadNight(master, 1, { id = "raid-20261216", date = "2026-12-16", name = "Onyxia's Lair" }, "n-next")
  master.db.night.phase = 3
  deep_eq({ filedLine(master) }, { "Filed under: Molten Core, Wed, Dec 9 (night copied 3 days ago)", false })
  master.council.award(1, "Jorren Ashvale")
  master.council.award(2, "Guild bank")
  local log = master.exchange.log()
  eq(#log, 3)
  for _, record in ipairs(log) do
    eq(record.raid, "raid-20261209")
    eq(record.phase, 2)
  end
  eq(log[1].status, "removed")
end)

test("an old night: Custom with a name starts it under that name and no raid, for every award of the session", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 20, RAID)
  local requests = asking(master)
  queue(scene, 101)
  master.council.start("60")
  eq(#requests, 1)
  requests[1].choose("date", "  Alt run  ")
  is_true(said(master, "Filed under: Alt run (no raid)."))
  deep_eq({ filedLine(master) }, { "Filed under: Alt run (no raid)", false })
  master.council.award(1, "Mirelle Dunmore")
  master.council.award(1, "Disenchant")
  master.council.command("end")
  master.council.award(1, "Jorren Ashvale")
  local log = master.exchange.log()
  eq(#log, 3)
  for _, record in ipairs(log) do
    eq(record.raid, nil)
    eq(record.phase, nil)
    eq(record.label, "Alt run")
  end
end)

test("a night copied within 18 hours starts without asking, and the chat and the line say what it is filed under", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 2, RAID)
  local requests = asking(master)
  queue(scene, 101)
  deep_eq({ filedLine(master) }, { "Filed under: Molten Core, Wed, Dec 9 (night copied 2 hours ago)", false })
  master.council.command("start 60")
  eq(#requests, 0)
  is_true(said(master, "started: 1 item, 60 seconds."))
  is_true(said(master, "Filed under: Molten Core, Wed, Dec 9 (night copied 2 hours ago)."))
  master.council.award(1, "Mirelle Dunmore")
  eq(master.exchange.log()[1].raid, "raid-20261209")
  eq(master.exchange.log()[1].phase, 2)
  -- the same night with no raid: the phase only
  master.council.command("end")
  master.council.command("new")
  master.council.command("new")
  loadNight(master, 2, nil)
  queue(scene, 102)
  eq(filedLine(master), "Filed under: no raid, phase 2 (night copied 2 hours ago)")
  master.council.command("start 60")
  eq(#requests, 0)
  master.council.award(1, "Mirelle Dunmore")
  eq(master.exchange.log()[2].raid, nil)
  eq(master.exchange.log()[2].phase, 2)
end)

test("outside a group Start asks Practice or Log it first; a practice is filed under nothing and has no filed line", function()
  local scene = alone({ exchange = true })
  local master = scene.master
  local requests = asking(master)
  queue(scene, 101)
  deep_eq({ filedLine(master) }, { nil, false })
  master.council.command("start 30")
  eq(#requests, 1)
  eq(master.council.session().state, "building") -- nothing started
  eq(requests[1].question.title, "You are not in a group")
  deep_eq(requests[1].question.warnings, { "No night is loaded." })
  deep_eq(ids(requests[1].question.choices), { "practice", "import", "date" })
  requests[1].choose("practice")
  is_true(said(master, "practice (you are not in a group)"))
  deep_eq({ filedLine(master) }, { nil, false })
  eq(said(master, "Filed under"), false)
  loadNight(master, 3 * 24, RAID)
  scene.world.advance(40)
  master.council.command("new")
  queue(scene, 102)
  master.council.command("start 30")
  eq(#requests, 2)
  deep_eq(ids(requests[2].question.choices), { "practice", "night", "import", "date" })
  eq(requests[2].question.choices[2].before .. requests[2].question.choices[2].name .. requests[2].question.choices[2].after,
    "Log it under Molten Core, Wed, Dec 9")
  requests[2].choose("practice")
  eq(master.council.session().filed, nil)
  eq(master.council.masterModel().practice, true)
end)

test("Log it outside a group: nothing is sent, only the loot master is asked, and its awards are logged and filed like a group's", function()
  local scene = alone({ exchange = true })
  local master, raider = scene.master, scene.raider
  local requests = asking(master)
  loadNight(master, 2, RAID)
  queue(scene, 101, 102)
  local sends = scene.world.sends
  master.council.command("start 30")
  eq(#requests, 1)
  -- a night loaded and new: no warning, and no new night to import
  deep_eq(requests[1].question.warnings, {})
  deep_eq(ids(requests[1].question.choices), { "practice", "night", "date" })
  requests[1].choose("night")
  is_true(said(master, "started (you are not in a group): 2 items, 30 seconds. Only you are asked and nothing is sent; its awards are logged."))
  is_true(said(master, "Filed under: Molten Core, Wed, Dec 9"))
  eq(master.council.masterModel().practice, nil)
  eq(filedLine(master), "Filed under: Molten Core, Wed, Dec 9 (night copied 2 hours ago)")
  master.council.respond("1 bis")
  master.council.award(1, "Jorren Ashvale")
  master.council.award(2, "disenchant")
  eq(#master.exchange.practiceLog(), 0)
  eq(#master.exchange.log(), 2)
  eq(master.exchange.log()[1].raid, "raid-20261209")
  eq(master.exchange.log()[1].phase, 2)
  eq(master.exchange.log()[2].pseudo, "disenchant")
  master.council.command("end")
  is_true(said(master, "outside a group: only you were asked."))
  scene.world.advance(10)
  eq(scene.world.sends, sends)
  eq(#raider.said, 0)
  -- typed: the date only, with no question
  master.council.command("new")
  master.council.command("new")
  queue(scene, 103)
  master.council.command("start 30 date")
  eq(#requests, 1)
  master.council.award(1, "Jorren Ashvale")
  eq(#master.exchange.log(), 3)
  eq(master.exchange.log()[3].raid, nil)
end)

test("typed outside a group with no window: the chat says how to choose, and nothing starts", function()
  local scene = alone({ exchange = true })
  local master = scene.master
  loadNight(master, 2, RAID)
  queue(scene, 101)
  master.council.command("start 45")
  eq(master.council.session().state, "building")
  is_true(said(master, "you are not in a group, so nothing has started. Type /im session start 45 practice for a practice that is not logged, /im session start 45 raid to log the awards under the night loaded, /im session start 45 custom <name> to log them under a name (no raid)."))
  master.council.command("start 45 practice")
  eq(master.council.masterModel().practice, true)
end)

test("typed, without a window: the chat says how to choose, and raid or date after the timer answers", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 3 * 24, RAID)
  queue(scene, 101)
  master.council.command("start 90")
  is_true(said(master, "the night loaded was copied from the Raid Desk 3 days ago, so nothing has started. Type /im session start 90 raid to file the awards under its raid, /im session start 90 custom <name> to file them under a name (no raid), or import a new night first (/im import)."))
  eq(master.council.session().state, "building")
  master.council.command("start 90 raid")
  is_true(said(master, "started: 1 item, 90 seconds."))
  deep_eq({ filedLine(master) }, { "Filed under: Molten Core, Wed, Dec 9 (night copied 3 days ago)", false })
  -- an old night with no raid, or none: only the date (raid is not offered, and typed it asks again)
  local other = pair({ exchange = true })
  loadNight(other.master, 30, nil)
  queue(other, 101)
  other.master.council.command("start raid")
  is_true(said(other.master, "the night loaded names no raid."))
  is_true(said(other.master, "the night loaded was copied from the Raid Desk 1 day ago, so nothing has started. Type /im session start custom <name> to file them under a name (no raid), or import a new night first (/im import)."))
  other.master.council.command("start custom Onyxia pug")
  is_true(said(other.master, "Filed under: Onyxia pug (no raid)."))
  local none = pair({ exchange = true })
  queue(none, 101)
  none.master.council.command("start")
  is_true(said(none.master, "no night is loaded, so nothing has started. Type /im session start custom <name>"))
end)

test("a window that cannot ask leaves the question to the chat", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  master.council.hooks.onFilingChoice = function() error("no dialog") end
  queue(scene, 101)
  master.council.command("start")
  is_true(said(master, "no night is loaded, so nothing has started."))
  eq(master.council.session().state, "building")
end)

test("an answer to a question about another night: File under asks again about the night loaded now; No raid still starts", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 3 * 24, RAID, "n-first")
  local requests = asking(master)
  queue(scene, 101)
  master.council.start("60")
  loadNight(master, 2 * 24, { id = "raid-20261210", date = "2026-12-10", name = "Onyxia's Lair" }, "n-second")
  requests[1].choose("night")
  eq(#requests, 2)
  eq(master.council.session().state, "building")
  deep_eq(requests[2].question.choices[1], { id = "night", before = "File under ", name = "Onyxia's Lair", after = ", Thu, Dec 10" })
  loadNight(master, 1, RAID, "n-third") -- a fresh night now: the old answer starts it under that one, with nothing to ask
  requests[2].choose("night")
  eq(#requests, 2)
  eq(master.council.session().filed.night, "n-third")
  local again = pair({ exchange = true })
  loadNight(again.master, 3 * 24, RAID, "n-first")
  local asked = asking(again.master)
  queue(again, 101)
  again.master.council.start("60")
  loadNight(again.master, 3 * 24, RAID, "n-other")
  asked[1].choose("date")
  eq(again.master.council.session().state, "running")
  deep_eq(again.master.council.session().filed, { how = "date", why = "chosen", label = again.master.exchange.defaultLabel() })
end)

-------------------------------------------------------------------------------------------------------------------------------
-- Changes from the loot history (since 0.0.36)
-------------------------------------------------------------------------------------------------------------------------------

local function tos(mine)
  local list = {}
  for _, record in ipairs(mine.exchange.log()) do list[#list + 1] = record.to .. (record.status == "removed" and " (removed)" or "") end
  return list
end

test("Change winner and Take back on an item of the session in the Loot session tab go through the session, as its Award button", function()
  local scene = pair({ exchange = true })
  local master, raider = scene.master, scene.raider
  loadNight(master, 2, RAID)
  queue(scene, 101, 102)
  master.council.command("start 30")
  scene.world.advance(1)
  raider.council.respond("1 bis")
  scene.world.advance(1)
  master.council.award(1, "Mirelle Dunmore")
  local id = master.exchange.log()[1].id
  -- to the loot master: the window shows it as the loot master's own row, and the group is told
  eq(master.council.editAward(id, "winner", "Jorren Ashvale"), true)
  eq(master.council.session().items()[1].winner, "(you)")
  deep_eq(tos(master), { "Mirelle Dunmore (removed)", "Jorren Ashvale" })
  is_true(said(master, "item 1 (" .. link(101, "Thing 101") .. ") is awarded to (you)."))
  scene.world.advance(1)
  eq(raider.council.votingModel().items[1].winner, "Jorren Ashvale")
  -- Decided by changes the award alone
  local now = master.exchange.log()[2].id
  eq(master.council.editAward(now, "decision", "roll"), true)
  eq(master.exchange.log()[2].decision, "roll")
  -- Take back: the item is not awarded any more
  eq(master.council.editAward(now, "takeback"), true)
  eq(master.council.session().items()[1].winner, nil)
  deep_eq(tos(master), { "Mirelle Dunmore (removed)", "Jorren Ashvale (removed)" })
  -- a taken-back award changes no more; nor does one that is not there
  eq(master.council.editAward(now, "decision", "other"), false)
  is_true(said(master, "that award was taken back."))
  eq(master.council.editAward("s-nothing-x1y2-1", "takeback"), false)
  is_true(said(master, "that award is not in the log any more."))
  -- only a practice award can be deleted
  master.council.award(2, "Mirelle Dunmore")
  eq(master.council.editAward(master.exchange.log()[3].id, "delete"), false)
  is_true(said(master, "only a practice award can be deleted."))
  eq(#master.exchange.log(), 3)
end)

test("an award of a session no longer in the Loot session tab changes in the awards log alone", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 2, RAID)
  queue(scene, 101)
  master.council.command("start 10")
  master.council.award(1, "Mirelle Dunmore")
  scene.world.advance(20)
  master.council.command("new")
  master.council.command("new")
  eq(master.council.session(), nil)
  local id = master.exchange.log()[1].id
  local sends = scene.world.sends
  eq(master.council.editAward(id, "winner", "Bram Tollet"), true)
  deep_eq(tos(master), { "Mirelle Dunmore (removed)", "Bram Tollet" })
  eq(master.exchange.log()[2].raid, "raid-20261209")
  eq(master.council.editAward(master.exchange.log()[2].id, "winner", "guild bank"), true)
  eq(master.exchange.log()[3].pseudo, "guild-bank")
  eq(master.council.editAward(master.exchange.log()[3].id, "takeback"), true)
  deep_eq(tos(master), { "Mirelle Dunmore (removed)", "Bram Tollet (removed)", "Guild bank (removed)" })
  eq(scene.world.sends, sends) -- (nothing goes to the group)
  eq(master.db.council.exchangeErrors, nil)
end)

test("Log this practice: the practice in the Loot session tab is logged from then on, filed where the loot master chose", function()
  local scene = alone({ exchange = true })
  local master = scene.master
  loadNight(master, 2, RAID)
  queue(scene, 101, 102)
  master.council.command("start 30 practice")
  master.council.award(1, "Jorren Ashvale")
  local practiceId = master.exchange.practiceLog()[1].session
  eq(master.council.logPractice(practiceId, "night"), 1)
  is_true(said(master, "1 practice award logged. Filed under: Molten Core, Wed, Dec 9 (night copied 2 hours ago)."))
  eq(master.council.masterModel().practice, nil)
  eq(filedLine(master), "Filed under: Molten Core, Wed, Dec 9 (night copied 2 hours ago)")
  local saved = master.db.live.players["jorren ashvale"].master
  deep_eq({ saved.practice, saved.solo, saved.filed.raid }, { nil, true, "raid-20261209" })
  master.council.award(2, "guild bank")
  deep_eq(tos(master), { "Jorren Ashvale", "Guild bank" })
  eq(master.exchange.log()[2].raid, "raid-20261209")
  eq(#master.exchange.practiceLog(), 0)
  -- a choice that is neither: nothing
  eq(master.council.logPractice(practiceId, "practice"), 0)
end)

test("Delete from the loot history: one practice award, then a whole practice; its items in the Loot session tab are taken back first", function()
  local scene = alone({ exchange = true })
  local master = scene.master
  queue(scene, 101, 102, 103)
  master.council.command("start 30 practice")
  master.council.award(1, "Jorren Ashvale")
  master.council.award(2, "guild bank")
  master.council.award(3, "disenchant")
  local log = master.exchange.practiceLog()
  local practiceId, first = log[1].session, log[1].id
  eq(master.council.editAward(first, "delete"), true)
  eq(master.council.session().items()[1].winner, nil)
  eq(#master.exchange.practiceLog(), 2)
  eq(master.council.deletePractice(practiceId), 2)
  is_true(said(master, "2 practice awards deleted."))
  eq(master.council.session().items()[2].winner, nil)
  eq(master.council.session().items()[3].winner, nil)
  eq(#master.exchange.practiceLog(), 0)
  eq(#master.exchange.log(), 0)
end)

-------------------------------------------------------------------------------------------------------------------------------
-- Given items, names and Delete this session (since 0.0.37)
-------------------------------------------------------------------------------------------------------------------------------

test("Take back and Change winner in the loot history work on an item the session gave already: the log changes and the item follows", function()
  -- (0.0.36 sent them through the session, which never takes a given item back: nothing changed, and only the chat said why)
  local scene = tradingPair({ exchange = true, ids = { 101, 102 } })
  local master, raider = scene.master, scene.raider
  master.council.award(1, "Mirelle Dunmore")
  master.council.trade("Mirelle Dunmore")
  scene.world.advance(2)
  scene.trade.accept()
  scene.world.advance(2)
  master.council.award(2, "disenchant")
  master.council.trade("disenchant")
  local items = master.council.session().items
  deep_eq({ items()[1].given, items()[2].given }, { true, true })
  local first, second = master.exchange.log()[1], master.exchange.log()[2]
  -- Change winner: the award moves (given, as it was), the item says so, and the group hears it
  eq(master.council.editAward(first.id, "winner", "Bram Tollet"), true)
  deep_eq({ items()[1].winner, items()[1].given }, { "Bram Tollet", true })
  deep_eq(tos(master), { "Mirelle Dunmore (removed)", "Disenchant", "Bram Tollet" })
  eq(master.exchange.log()[3].delivery.state, "received")
  scene.world.advance(1)
  eq(raider.council.votingModel().items[1].winner, "Bram Tollet")
  -- Take back: the award is taken back and the item is neither awarded nor given
  eq(master.council.editAward(second.id, "takeback"), true)
  deep_eq({ items()[2].winner, items()[2].given }, { nil, nil })
  eq(second.status, "removed")
  scene.world.advance(1)
  eq(raider.council.votingModel().items[2].winner, nil)
  eq(said(master, "was given already"), false)
  -- the item can be awarded again, as one never given
  master.council.award(2, "Mirelle Dunmore")
  eq(items()[2].winner, "Mirelle Dunmore")
  deep_eq(tos(master), { "Mirelle Dunmore (removed)", "Disenchant (removed)", "Bram Tollet", "Mirelle Dunmore" })
  -- and the corrected award changes again from the history as any other
  eq(master.council.editAward(master.exchange.log()[3].id, "takeback"), true)
  deep_eq({ items()[1].winner, items()[1].given }, { nil, nil })
  eq(master.db.council.exchangeErrors, nil)
end)

test("Delete in the loot history works on a practice item the session gave already, one award or the whole practice", function()
  local scene = alone({ exchange = true })
  local master = scene.master
  queue(scene, 101, 102, 103)
  master.council.command("start 30 practice")
  master.council.award(1, "Jorren Ashvale")
  master.council.award(2, "Jorren Ashvale")
  master.council.award(3, "guild bank")
  master.council.trade("(you)")
  master.council.trade("guild bank")
  local items = master.council.session().items
  deep_eq({ items()[1].given, items()[2].given, items()[3].given }, { true, true, true })
  local log = master.exchange.practiceLog()
  eq(master.council.editAward(log[1].id, "delete"), true)
  deep_eq({ items()[1].winner, items()[1].given }, { nil, nil })
  eq(master.council.deletePractice(log[1].session), 2)
  deep_eq({ items()[2].winner, items()[3].winner, items()[3].given }, { nil, nil, nil })
  eq(#master.exchange.practiceLog(), 0)
end)

test("Custom typed with a name, and the name the Start question's dialog gives", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  queue(scene, 101)
  master.council.command("start 30 custom   Onyxia pug run ")
  eq(master.council.session().filed.label, "Onyxia pug run")
  master.council.award(1, "Mirelle Dunmore")
  eq(master.exchange.log()[1].label, "Onyxia pug run")
  -- "date" is Custom too, under the date unless a name follows
  local other = pair({ exchange = true })
  queue(other, 101)
  other.master.council.command("start 30 date")
  eq(other.master.council.session().filed.label, other.master.exchange.defaultLabel())
  local third = pair({ exchange = true })
  queue(third, 101)
  third.master.council.command("start 30 date Alt night")
  eq(third.master.council.session().filed.label, "Alt night")
  -- the name survives a /reload with the session
  local saved = third.master.db.live.players["jorren ashvale"].master
  eq(saved.filed.label, "Alt night")
end)

test("Rename from the loot history: the awards take the name, and the session in the Loot session tab names its next awards so", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  queue(scene, 101, 102)
  master.council.command("start 30 custom First name")
  master.council.award(1, "Mirelle Dunmore")
  local id = master.exchange.log()[1].id
  eq(master.council.renameGroup({ id }, "Better name"), 1)
  eq(master.exchange.log()[1].label, "Better name")
  eq(filedLine(master), "Filed under: Better name (no raid)")
  eq(master.db.live.players["jorren ashvale"].master.filed.label, "Better name")
  master.council.award(2, "Mirelle Dunmore")
  eq(master.exchange.log()[2].label, "Better name")
  eq(count_events(master, "onAwarded") >= 3, true)
  eq(master.council.renameGroup(nil, "x"), 0)
end)

test("Delete this session: the awards go from the logs, the session's items are taken back first and the group hears it; never mid-trade", function()
  local scene = tradingPair({ exchange = true, ids = { 101, 102, 103 } })
  local master, raider = scene.master, scene.raider
  master.council.award(1, "disenchant")
  master.council.trade("disenchant")
  master.council.award(2, "guild bank")
  master.council.award(3, "Mirelle Dunmore")
  master.council.trade("Mirelle Dunmore")
  scene.world.advance(2)
  local listed = {}
  for i, record in ipairs(master.exchange.log()) do listed[i] = record.id end
  -- item 3 is in the trade window: nothing is deleted
  eq(master.council.deleteGroup(listed), 0)
  is_true(said(master, "item 3 is in the trade with Mirelle Dunmore: finish or close the trade first."))
  eq(#master.exchange.log(), 3)
  scene.trade.accept()
  scene.world.advance(2)
  eq(master.council.deleteGroup(listed), 3)
  is_true(said(master, "3 awards deleted."))
  eq(#master.exchange.log(), 0)
  local items = master.council.session().items
  deep_eq({ items()[1].winner, items()[2].winner, items()[3].winner, items()[3].given }, { nil, nil, nil, nil })
  scene.world.advance(1)
  eq(raider.council.votingModel().items[3].winner, nil)
  -- the items can be awarded again; their numbers are new
  master.council.award(1, "Mirelle Dunmore")
  eq(master.exchange.log()[1].id, string.match(listed[1], "^(.*)-%d+$") .. "-4")
  eq(master.council.deleteGroup(nil), 0)
end)

test("review fixes: a name typed with digits never sets the timer; Log it under Custom after a Rename names the next awards too", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  queue(scene, 101)
  master.council.command("start custom AQ20 alts")
  deep_eq({ master.council.session().state, master.council.session().timer, master.council.session().filed.label },
    { "running", 60, "AQ20 alts" })
  local other = pair({ exchange = true })
  queue(other, 101)
  other.master.council.command("start 45 custom Run 2")
  deep_eq({ other.master.council.session().timer, other.master.council.session().filed.label }, { 45, "Run 2" })
  local third = pair({ exchange = true })
  queue(third, 101)
  third.master.council.command("start date Dec 9 2026")
  deep_eq({ third.master.council.session().timer, third.master.council.session().filed.label }, { 60, "Dec 9 2026" })
  -- a practice renamed, then logged under Custom: one name for all of it
  local alone_ = alone({ exchange = true })
  local m = alone_.master
  queue(alone_, 101, 102)
  m.council.command("start 30 practice")
  m.council.award(1, "Jorren Ashvale")
  local first = m.exchange.practiceLog()[1]
  m.council.renameGroup({ first.id }, "Practice A")
  eq(m.council.logPractice(first.session, "date", "Alt run"), 1)
  m.council.award(2, "guild bank")
  local labels = {}
  for i, record in ipairs(m.exchange.log()) do labels[i] = record.label end
  deep_eq(labels, { "Alt run", "Alt run" })
end)

-- Quick Session Mode (the loot owner's decision of 2026-11-17) --------------------------------------------------------------------

-- The session over and a new one queued, ready for Start (New twice: an award not given yet is dropped).
local function nextSession(scene, id)
  scene.master.council.command("end")
  scene.master.council.command("new")
  scene.master.council.command("new")
  queue(scene, id)
end

test("Quick Session Mode: Start's question has its box; ticked on Custom, every later Start files under that name without asking", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 3 * 24, RAID)
  local requests = asking(master)
  queue(scene, 101)
  master.council.start("60")
  deep_eq(requests[1].question.check, { label = "Quick Session Mode", checked = false })
  requests[1].choose("date", "Alt run", true)
  is_true(said(master, "Filed under: Alt run (no raid)."))
  deep_eq(master.db.settings.quickSession, { choice = "date", label = "Alt run" })
  deep_eq(master.council.quickModel(), { choice = "date", label = "Alt run" })
  master.council.award(1, "Mirelle Dunmore")
  for id = 102, 103 do
    nextSession(scene, id)
    master.council.start("60")
    eq(#requests, 1) -- not asked again
    eq(master.council.session().state, "running")
    eq(master.council.session().filed.label, "Alt run")
    master.council.award(1, "Mirelle Dunmore")
  end
  eq(count(master, "Filed under: Alt run (no raid) (Quick Session Mode)."), 2)
  local labels = {}
  for i, record in ipairs(master.exchange.log()) do labels[i] = record.label end
  deep_eq(labels, { "Alt run", "Alt run", "Alt run" })
  master.council.command("quick")
  is_true(said(master, "Quick Session Mode files every session under Custom, Alt run. /im session quick reset clears it."))
end)

test("Quick Session Mode on the night's raid; a box left clear keeps nothing, and clearing it turns the mode off", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 3 * 24, RAID)
  local requests = asking(master)
  queue(scene, 101)
  master.council.start("60")
  requests[1].choose("night", nil, false)
  eq(master.db.settings, nil)
  nextSession(scene, 102)
  master.council.start("60")
  eq(#requests, 2)
  requests[2].choose("night", nil, true)
  deep_eq(master.db.settings.quickSession, { choice = "night" })
  nextSession(scene, 103)
  master.council.start("60")
  eq(#requests, 2)
  eq(master.council.session().filed.raid, "raid-20261209")
  is_true(said(master, "Filed under: Molten Core, Wed, Dec 9 (night copied 3 days ago) (Quick Session Mode)."))
  -- a night that names no raid: the night's raid does not fit, so Start asks, with the box ticked
  nextSession(scene, 104)
  loadNight(master, 3 * 24, nil, "n-noraid")
  master.council.start("60")
  eq(#requests, 3)
  eq(requests[3].question.check.checked, true)
  requests[3].choose("date", "Late pugs", false)
  eq(master.db.settings.quickSession, nil)
  is_true(said(master, "Filed under: Late pugs (no raid)."))
end)

test("a raid that came by the priority sync: Start asks, Quick Session Mode does not answer for it, and once chosen it asks no more", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  loadNight(master, 1, RAID)
  master.db.night.raidSynced = true
  master.db.settings = { quickSession = { choice = "night" } }
  local requests = asking(master)
  queue(scene, 101)
  master.council.start("60")
  eq(#requests, 1)
  eq(master.council.session().state, "building")
  deep_eq(requests[1].question.warnings, { "This raid came with another officer's copy." })
  requests[1].choose("night", nil, true)
  eq(master.council.session().filed.raid, "raid-20261209")
  eq(master.db.night.raidSynced, nil)
  nextSession(scene, 102)
  master.council.start("60")
  eq(#requests, 1)
  eq(master.council.session().state, "running")
end)

test("Quick Session Mode on Practice fits outside a group only; in a group Start asks again", function()
  local scene = alone({ exchange = true })
  local master = scene.master
  local requests = asking(master)
  queue(scene, 101)
  master.council.command("start 30")
  requests[1].choose("practice", nil, true)
  deep_eq(master.db.settings.quickSession, { choice = "practice" })
  scene.world.advance(40)
  master.council.command("new")
  queue(scene, 102)
  master.council.command("start 30")
  eq(#requests, 1)
  is_true(said(master, "practice (you are not in a group, Quick Session Mode)"))
  eq(master.council.masterModel().practice, true)
  scene.world.advance(40)
  master.council.command("new")
  master.joined.inGroup = true
  scene.raider.joined.inGroup = true
  queue(scene, 103)
  master.council.command("start 30")
  eq(#requests, 2)
  eq(requests[2].question.check.checked, true)
end)

test("Quick Session Mode: a login clears it, a /reload keeps it, and Reset clears it", function()
  local scene = pair({ exchange = true })
  local master = scene.master
  master.db.settings = { quickSession = { choice = "date", label = "Alt run" } }
  local changed = 0
  master.council.hooks.onQuickChanged = function() changed = changed + 1 end
  master.council.entered(false, true)
  deep_eq(master.council.quickModel(), { choice = "date", label = "Alt run" })
  eq(changed, 0)
  master.council.entered(true, false)
  eq(master.council.quickModel(), nil)
  eq(changed, 1)
  master.db.settings.quickSession = { choice = "night" }
  master.council.resetQuick()
  eq(master.db.settings.quickSession, nil)
  is_true(said(master, "Quick Session Mode is reset."))
  master.council.command("quick reset")
  is_true(said(master, "Quick Session Mode is off."))
  eq(changed, 3)
  -- what a later build might save is not taken
  master.db.settings.quickSession = { choice = "raid" }
  eq(master.council.quickModel(), nil)
end)
