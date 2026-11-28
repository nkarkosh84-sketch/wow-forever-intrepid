-- /im rolltest (IntrepidManager/game/RollTest.lua) on a stand-in game that plays Group Loot rolls the way the Forever client's own
-- interface code describes them (Blizzard's GroupLootFrame and its API documentation, 1.60.1): START_LOOT_ROLL with the roll id and
-- time, GetLootRollItemInfo's thirteen answers, RollOnLoot, the bind-on-pickup question (CONFIRM_LOOT_ROLL, ConfirmLootRoll) and
-- CANCEL_LOOT_ROLL when the roll leaves the screen. How the real game answers is what the test build is for. Invented names only.

local UI = dofile("tests/support/strict_ui.lua")

local NAMES = { "Jorren Ashvale", "Mirelle Dunmore", "Bram Tollet" }

local function link(id, name) return "|cff1eff00|Hitem:" .. id .. "::::::::70:::::|h[" .. name .. "]|h|r" end

-- options: bop (the items bind on pickup), canNeed, canGreed, canTransmog (default true, true, false), raises (RollOnLoot raises it),
-- leader (the player leads the group; default true, else the second member does), raid (a raid group: raid1.. units instead of
-- player and party1..; inside a raid instance), bags (5 bags of slots, each a C_Container item info table or nil, read by the real
-- Bags.find; a slot's `lines` are its tooltip lines), optout (the game's Pass on Loot at the start), active (the roll ids
-- GetActiveLootRollIDs gives at load: rolls open before a /reload)
--
-- The group: scene.members in roster order (the player first), each { guid, leader }, with invented GUIDs; scene.inGroup;
-- scene.instance (what IsInInstance answers). Change them to change the group; scene.join, scene.leave and scene.lead also send
-- GROUP_ROSTER_UPDATE, as the game does (scene.join(guid, true) does not: a change the game did not announce).
local function setup(options)
  options = options or {}
  local game = UI.new()
  local env = game.env
  local scene = { game = game, said = {}, db = {}, sent = {}, confirmed = {}, rolls = {}, optout = options.optout or false, methods = {} }
  local canNeed = options.canNeed ~= false
  local canGreed = options.canGreed ~= false
  local canTransmog = options.canTransmog == true
  env.GetLootRollItemLink = function(rollId) return scene.rolls[rollId] and scene.rolls[rollId].link end
  env.GetLootRollItemInfo = function(rollId)
    local roll = scene.rolls[rollId]
    if not roll then return nil end
    return 132000, roll.name, 1, 2, options.bop == true, canNeed, canGreed, false, nil, nil, nil, 0, canTransmog
  end
  env.RollOnLoot = function(rollId, rollType)
    if options.raises then error(options.raises) end
    scene.sent[#scene.sent + 1] = { rollId = rollId, type = rollType, at = game.clock }
    if options.bop and (rollType == 1 or rollType == 2) then
      game.send("CONFIRM_LOOT_ROLL", rollId, rollType, "LOOT_NO_DROP")
    else
      game.send("CANCEL_LOOT_ROLL", rollId)
    end
  end
  env.ConfirmLootRoll = function(rollId, rollType)
    scene.confirmed[#scene.confirmed + 1] = { rollId = rollId, type = rollType }
    game.send("CANCEL_LOOT_ROLL", rollId)
  end
  env.C_Loot = { GetLootRollDuration = function() return 60000 end }
  env.GetOptOutOfLoot = function() return scene.optout end
  env.SetOptOutOfLoot = function(value) scene.optout = value end
  env.GetLootThreshold = function() return 2 end
  scene.inGroup = true
  scene.raid = options.raid == true
  scene.instance = { true, scene.raid and "raid" or "party" }
  scene.members = {
    { guid = "Player-0001-0000A001", leader = options.leader ~= false },
    { guid = "Player-0001-0000A002", leader = options.leader == false },
    { guid = "Player-0001-0000A003", leader = false },
  }
  -- The member a unit id stands for: player is the first; party1.. the others; in a raid, raid1.. all of them (the player too).
  local function memberOf(unit)
    if unit == "player" then return scene.members[1] end
    if not scene.inGroup then return nil end
    local index
    if scene.raid then
      index = tonumber(string.match(unit, "^raid(%d+)$"))
    else
      index = tonumber(string.match(unit, "^party(%d+)$"))
      index = index and index + 1
    end
    return index and scene.members[index] or nil
  end
  env.GetNumGroupMembers = function() return scene.inGroup and #scene.members or 0 end
  env.IsInInstance = function() return scene.instance[1], scene.instance[2] end
  env.UnitGUID = function(unit)
    local member = memberOf(unit)
    return member and member.guid
  end
  env.UnitIsGroupLeader = function(unit)
    local member = memberOf(unit)
    return scene.inGroup and member ~= nil and member.leader == true
  end
  env.UnitName = function(unit) if unit == "player" then return "Jorren" end end
  env.IsInGroup = function() return scene.inGroup end
  env.IsInRaid = function() return scene.inGroup and scene.raid end
  env.GetActiveLootRollIDs = function() return options.active or {} end
  local bags = options.bags or {}
  env.C_Container = {
    GetContainerNumSlots = function(bag) return bags[bag + 1] and #bags[bag + 1] or 0 end,
    GetContainerItemInfo = function(bag, slot) return bags[bag + 1] and bags[bag + 1][slot] or nil end,
  }
  env.C_TooltipInfo = {
    GetBagItem = function(bag, slot)
      local info = bags[bag + 1] and bags[bag + 1][slot]
      local lines = {}
      for _, text in ipairs(info and info.lines or {}) do lines[#lines + 1] = { leftText = text } end
      return { lines = lines }
    end,
  }
  env.Enum = { LootMethod = { Freeforall = 0, Roundrobin = 1, Masterlooter = 2, Group = 3, Needbeforegreed = 4, Personal = 5 } }
  scene.method = 3
  env.C_PartyInfo = {
    GetLootMethod = function() return scene.method end,
    SetLootMethod = function(method, master)
      scene.methods[#scene.methods + 1] = { method = method, master = master }
      scene.method = method
      return true
    end,
  }
  -- the game's own format strings for the roll lines of the loot chat
  env.LOOT_ROLL_PASSED = "%s passed on: %s"
  env.LOOT_ROLL_PASSED_AUTO = "%s automatically passed on: %s because he cannot loot that item."
  env.LOOT_ROLL_NEED = "%s has selected Need for: %s"
  env.LOOT_ROLL_WON = "%s won: %s"
  env.LOOT_ROLL_YOU_WON = "You won: %s"
  env.LOOT_ROLL_ROLLED_NEED = "Need Roll - %d for %s by %s"
  env.LOOT_ROLL_ALL_PASSED = "Everyone passed on: %s"
  local ns = {}
  game.load("IntrepidManager/game/Bags.lua", ns)
  game.load("IntrepidManager/game/RollTest.lua", ns)
  scene.ns = ns
  scene.test = ns.Game.RollTest.new({ out = function(text) scene.said[#scene.said + 1] = text end, db = scene.db })
  scene.test.listen()
  -- A roll starts for every client of the group: the game gives its id and time (60 seconds, in milliseconds).
  function scene.start(rollId, id, name)
    scene.rolls[rollId] = { link = link(id, name), name = name }
    game.send("START_LOOT_ROLL", rollId, 60000, 7001)
  end
  -- Group changes, each followed by the game's GROUP_ROSTER_UPDATE (quiet = true: no event, the change the game did not announce).
  function scene.join(guid, quiet)
    scene.members[#scene.members + 1] = { guid = guid, leader = false }
    if not quiet then game.send("GROUP_ROSTER_UPDATE") end
  end
  function scene.leave(guid)
    for index, member in ipairs(scene.members) do
      if member.guid == guid then
        table.remove(scene.members, index)
        break
      end
    end
    game.send("GROUP_ROSTER_UPDATE")
  end
  function scene.lead(guid)
    for _, member in ipairs(scene.members) do member.leader = member.guid == guid end
    game.send("GROUP_ROSTER_UPDATE")
  end
  return scene
end

local function said(scene, text)
  for _, line in ipairs(scene.said) do
    if string.find(line, text, 1, true) then return true end
  end
  return false
end

local function contains(value, text)
  if type(value) == "string" then return string.find(value, text, 1, true) ~= nil end
  if type(value) == "table" then
    for k, v in pairs(value) do
      if contains(k, text) or contains(v, text) then return true end
    end
  end
  return false
end

test("every roll is recorded with what the game offers, and nothing is answered without a command", function()
  local scene = setup()
  scene.game.send("PLAYER_REGEN_ENABLED")
  scene.game.advance(4)
  scene.start(11, 101, "Thing 101")
  scene.game.advance(70)
  eq(#scene.sent, 0)
  local roll = scene.db.rolltest.rolls[1]
  deep_eq({ roll.rollId, roll.itemId, roll.name, roll.quality, roll.bop, roll.canNeed, roll.canGreed, roll.canTransmog },
    { 11, 101, "Thing 101", 2, false, true, true, false })
  deep_eq({ roll.rollTime, roll.duration, roll.handle, roll.optout, roll.method, roll.threshold, roll.members, roll.instance, roll.leader },
    { 60000, 60000, 7001, false, 3, 2, 3, "party", true })
  eq(roll.sinceCombat, 4)
  eq(roll.sinceOpened, nil)
end)

test("typed: need sends Need where the game offers it, else transmog, else greed; pass sends Pass; what is not offered is not sent", function()
  local scene = setup()
  scene.start(11, 101, "Thing 101")
  scene.test.command("need")
  deep_eq(scene.sent, { { rollId = 11, type = 1, at = scene.game.clock } })
  local greedOnly = setup({ canNeed = false })
  greedOnly.start(12, 102, "Thing 102")
  greedOnly.test.command("need")
  eq(greedOnly.sent[1].type, 2)
  local transmog = setup({ canNeed = false, canTransmog = true })
  transmog.start(13, 103, "Thing 103")
  transmog.test.command("need")
  eq(transmog.sent[1].type, 4)
  local nothing = setup({ canNeed = false, canGreed = false })
  nothing.start(14, 104, "Thing 104")
  nothing.test.command("greed")
  eq(#nothing.sent, 0)
  is_true(said(nothing, "the game does not offer greed on it, so nothing was sent."))
  eq(nothing.db.rolltest.actions[1].result, "not offered")
  nothing.test.command("pass")
  eq(nothing.sent[1].type, 0)
  local action = nothing.db.rolltest.actions[2]
  deep_eq({ action.how, action.type, action.ok, action.kind }, { "typed", 0, true, "pass" })
end)

test("typed with no open roll says so; a roll answered and ended is open no more", function()
  local scene = setup()
  scene.test.command("pass")
  is_true(said(scene, "no roll is open."))
  scene.start(11, 101, "Thing 101")
  scene.test.command("pass")
  scene.test.command("pass")
  eq(#scene.sent, 1)
  eq(scene.db.rolltest.rolls[1].ended, 0)
  eq(scene.db.rolltest.rolls[1].answered, "pass")
end)

test("armed: the rolls that start get the answer after the delay (or at once with 0), for ten minutes, then the arm runs out", function()
  local scene = setup()
  scene.test.command("arm pass 0.5")
  is_true(scene.test.isArmed())
  scene.start(11, 101, "Thing 101")
  eq(#scene.sent, 0)
  scene.game.advance(0.4)
  eq(#scene.sent, 0)
  scene.game.advance(0.2)
  eq(#scene.sent, 1)
  deep_eq({ scene.db.rolltest.actions[2].how, scene.db.rolltest.actions[2].delay }, { "armed", 0.5 })
  local now = setup()
  now.test.command("arm pass 0")
  now.start(21, 101, "Thing 101")
  eq(#now.sent, 1)
  eq(now.db.rolltest.actions[2].delay, 0)
  scene.game.advance(601)
  scene.start(12, 102, "Thing 102")
  scene.game.advance(5)
  eq(#scene.sent, 1)
  is_true(said(scene, "the arm ran out"))
  eq(scene.test.isArmed(), false)
end)

test("armed: off after a roll started stops the answer the arm had scheduled for it", function()
  local scene = setup()
  scene.test.command("arm pass 5")
  scene.start(11, 101, "Thing 101")
  scene.game.advance(1)
  scene.test.command("off")
  scene.game.advance(10)
  eq(#scene.sent, 0)
  eq(scene.db.rolltest.actions[3].result, "not sent: disarmed")
  -- a new arm does not send what an older one scheduled either: the new one is for the rolls that start after it
  scene.test.command("arm pass 5")
  scene.start(12, 102, "Thing 102")
  scene.test.command("arm need 5")
  scene.game.advance(6)
  eq(#scene.sent, 0)
  eq(scene.db.rolltest.actions[#scene.db.rolltest.actions].result, "not sent: armed again")
end)

test("armed: a roll answered by a typed command meanwhile is not answered again by the arm", function()
  local scene = setup({ bop = true }) -- the game asks first, so the roll stays open
  scene.test.command("arm pass 5")
  scene.start(11, 101, "Thing 101")
  scene.game.advance(1)
  scene.test.command("need")
  scene.game.advance(10)
  eq(#scene.sent, 1)
  eq(scene.sent[1].type, 1)
  local last = scene.db.rolltest.actions[#scene.db.rolltest.actions]
  eq(last.result, "not sent: answered")
end)

test("armed: the arm runs out after ten minutes with no roll, and a loading screen or leaving the group disarms it", function()
  local scene = setup()
  scene.test.command("arm pass")
  scene.game.advance(599)
  is_true(scene.test.isArmed())
  scene.game.advance(2)
  eq(scene.test.isArmed(), false)
  is_true(said(scene, "the arm ran out"))
  scene.test.command("arm pass")
  scene.game.send("PLAYER_ENTERING_WORLD", false, false)
  eq(scene.test.isArmed(), false)
  is_true(said(scene, "disarmed: a loading screen."))
  scene.test.command("arm pass")
  scene.game.send("GROUP_ROSTER_UPDATE")
  is_true(scene.test.isArmed())
  scene.inGroup = false
  scene.game.send("GROUP_ROSTER_UPDATE")
  eq(scene.test.isArmed(), false)
  is_true(said(scene, "disarmed: you left the group."))
  scene.start(11, 101, "Thing 101")
  scene.game.advance(5)
  eq(#scene.sent, 0)
end)

test("armed: off stops it; a delay is kept between 0 and 10 seconds; an arm needs a roll type", function()
  local scene = setup()
  scene.test.command("arm need 99")
  eq(scene.db.rolltest.actions[1].delay, 10)
  scene.test.command("off")
  scene.start(11, 101, "Thing 101")
  scene.game.advance(20)
  eq(#scene.sent, 0)
  scene.test.command("off")
  is_true(said(scene, "nothing is armed."))
  scene.test.command("arm disenchant")
  is_true(said(scene, "use /im rolltest arm <pass, need, greed or transmog>"))
  eq(scene.test.isArmed(), false)
end)

test("arm: refused solo, and grouped in the open world or a battleground; taken in a dungeon or raid group; no names or GUIDs kept", function()
  local scene = setup()
  scene.inGroup = false
  scene.instance = { false, "none" }
  scene.test.command("arm pass 0")
  eq(scene.test.isArmed(), false)
  is_true(said(scene, "Roll test: not armed: you are not in a group. Arm inside the dungeon or raid, in its group."))
  local refused = scene.db.rolltest.actions[1]
  deep_eq({ refused.kind, refused.arm, refused.why, refused.instance }, { "refused", "pass", "you are not in a group", nil })
  -- (a): an arm typed solo does not wake up in a group joined later without a loading screen
  scene.inGroup = true
  scene.game.send("GROUP_ROSTER_UPDATE")
  scene.start(11, 101, "Thing 101")
  scene.game.advance(5)
  eq(#scene.sent, 0)
  -- in the group, in the open world
  scene.test.command("arm pass 0")
  eq(scene.test.isArmed(), false)
  is_true(said(scene, "not armed: you are not inside a dungeon or raid."))
  eq(scene.db.rolltest.actions[2].why, "you are not inside a dungeon or raid")
  -- a battleground is an instance, but not a dungeon or raid
  scene.instance = { true, "pvp" }
  scene.test.command("arm pass 0")
  eq(scene.test.isArmed(), false)
  deep_eq({ scene.db.rolltest.actions[3].kind, scene.db.rolltest.actions[3].instance }, { "refused", "pvp" })
  -- inside a dungeon, in its group: taken, and the next roll is answered
  scene.instance = { true, "party" }
  scene.test.command("arm pass 0")
  is_true(scene.test.isArmed())
  local arm = scene.db.rolltest.actions[4]
  deep_eq({ arm.kind, arm.arm, arm.members, arm.instance }, { "arm", "pass", 3, "party" })
  scene.start(12, 102, "Thing 102")
  deep_eq(scene.sent, { { rollId = 12, type = 0, at = scene.game.clock } })
  -- a raid group inside a raid: taken too
  local raid = setup({ raid = true })
  raid.test.command("arm need 0")
  is_true(raid.test.isArmed())
  raid.start(21, 101, "Thing 101")
  eq(#raid.sent, 1)
  -- a group that cannot be read (a GUID the game keeps secret, or no answer): refused
  local unread = setup()
  unread.game.env.issecretvalue = function(value) return value == "Player-0001-0000A002" end
  unread.test.command("arm pass 0")
  eq(unread.test.isArmed(), false)
  is_true(said(unread, "not armed: the group could not be read."))
  local mute = setup()
  mute.game.env.UnitGUID = nil
  mute.test.command("arm pass 0")
  eq(mute.test.isArmed(), false)
  for _, each in ipairs({ scene, raid, unread, mute }) do eq(contains(each.db.rolltest, "Player-"), false) end
end)

test("armed: a new group leader or anyone new in the group disarms it; members leaving, and coming back, do not", function()
  local scene = setup()
  scene.test.command("arm pass 0")
  scene.leave("Player-0001-0000A003")
  is_true(scene.test.isArmed())
  scene.join("Player-0001-0000A003") -- back: was in the group at the arm
  is_true(scene.test.isArmed())
  scene.lead("Player-0001-0000A002")
  eq(scene.test.isArmed(), false)
  is_true(said(scene, "Roll test: disarmed: the group leader changed. Rolls are yours to click again."))
  local last = scene.db.rolltest.actions[#scene.db.rolltest.actions]
  deep_eq({ last.kind, last.why }, { "off", "the group leader changed" })
  scene.start(11, 101, "Thing 101")
  scene.game.advance(5)
  eq(#scene.sent, 0)
  -- (b): the leader leaves and the lead passes on
  local left = setup({ leader = false })
  left.test.command("arm pass 0")
  left.members[1].leader = true
  left.leave("Player-0001-0000A002")
  eq(left.test.isArmed(), false)
  is_true(said(left, "disarmed: the group leader changed."))
  -- (b): someone new joins
  local joined = setup()
  joined.test.command("arm pass 0")
  joined.join("Player-0001-0000A009")
  eq(joined.test.isArmed(), false)
  is_true(said(joined, "disarmed: someone joined the group."))
  joined.start(11, 101, "Thing 101")
  eq(#joined.sent, 0)
  -- the game's PARTY_LEADER_CHANGED stops it as well
  local promoted = setup()
  promoted.test.command("arm pass 0")
  for _, member in ipairs(promoted.members) do member.leader = member.guid == "Player-0001-0000A003" end
  promoted.game.send("PARTY_LEADER_CHANGED")
  eq(promoted.test.isArmed(), false)
  -- in a raid the same
  local raid = setup({ raid = true })
  raid.test.command("arm pass 0")
  raid.leave("Player-0001-0000A002")
  is_true(raid.test.isArmed())
  raid.join("Player-0001-0000A00A")
  eq(raid.test.isArmed(), false)
  for _, each in ipairs({ scene, left, joined, promoted, raid }) do eq(contains(each.db.rolltest, "Player-"), false) end
end)

test("armed: a new zone inside the dungeon keeps it; out of the dungeon or raid without a loading screen, or an unreadable group, stops it", function()
  local scene = setup()
  scene.test.command("arm pass 0")
  scene.game.send("ZONE_CHANGED_NEW_AREA")
  is_true(scene.test.isArmed())
  scene.instance = { false, "none" }
  scene.game.send("ZONE_CHANGED_NEW_AREA")
  eq(scene.test.isArmed(), false)
  is_true(said(scene, "disarmed: you are not inside a dungeon or raid."))
  local unread = setup()
  unread.test.command("arm pass 0")
  unread.game.env.UnitGUID = function() error("not now") end
  unread.game.send("GROUP_ROSTER_UPDATE")
  eq(unread.test.isArmed(), false)
  is_true(said(unread, "disarmed: the group could not be read."))
  -- a new arm refused also ends an older one the game sent no event about
  local again = setup()
  again.test.command("arm pass 5")
  again.instance = { false, "none" }
  again.test.command("arm need 5")
  eq(again.test.isArmed(), false)
  is_true(said(again, "disarmed: you are not inside a dungeon or raid."))
  is_true(said(again, "not armed: you are not inside a dungeon or raid."))
end)

test("armed: an answer the arm scheduled is not sent after a group change, and the checks run again right before it goes out", function()
  local scene = setup()
  scene.test.command("arm pass 5")
  scene.start(11, 101, "Thing 101")
  scene.game.advance(1)
  scene.join("Player-0001-0000A009")
  eq(scene.test.isArmed(), false)
  scene.game.advance(10)
  eq(#scene.sent, 0)
  eq(scene.db.rolltest.actions[#scene.db.rolltest.actions].result, "not sent: disarmed")
  -- a change the game sent no event for is found right before the answer: not sent, and the arm stops
  local quiet = setup()
  quiet.test.command("arm pass 5")
  quiet.start(11, 101, "Thing 101")
  quiet.game.advance(1)
  quiet.join("Player-0001-0000A009", true)
  is_true(quiet.test.isArmed())
  quiet.game.advance(10)
  eq(#quiet.sent, 0)
  eq(quiet.test.isArmed(), false)
  is_true(said(quiet, "disarmed: someone joined the group."))
  local rows = quiet.db.rolltest.actions
  deep_eq({ rows[#rows - 1].result, rows[#rows].kind, rows[#rows].why }, { "not sent: someone joined the group", "off", "someone joined the group" })
  -- out of the dungeon with no event: the same
  local outside = setup()
  outside.test.command("arm pass 5")
  outside.start(11, 101, "Thing 101")
  outside.instance = { false, "none" }
  outside.game.advance(6)
  eq(#outside.sent, 0)
  eq(outside.test.isArmed(), false)
  is_true(said(outside, "disarmed: you are not inside a dungeon or raid."))
  -- at once (0 s): a roll that starts after a change with no event is not answered
  local atOnce = setup()
  atOnce.test.command("arm pass 0")
  atOnce.join("Player-0001-0000A009", true)
  atOnce.start(11, 101, "Thing 101")
  eq(#atOnce.sent, 0)
  eq(atOnce.test.isArmed(), false)
  eq(atOnce.db.rolltest.actions[2].result, "not sent: someone joined the group")
  eq(atOnce.db.rolltest.rolls[1].armed, nil)
  -- the arm's OK on the bind-on-pickup question is checked the same way
  local bop = setup({ bop = true })
  bop.game.env.RollOnLoot = function(rollId, rollType) bop.sent[#bop.sent + 1] = { rollId = rollId, type = rollType } end -- the question comes later
  bop.test.command("arm need 0 confirm")
  bop.start(11, 101, "Thing 101")
  eq(#bop.sent, 1)
  bop.join("Player-0001-0000A009", true)
  bop.game.advance(0.5)
  bop.game.send("CONFIRM_LOOT_ROLL", 11, 1, "LOOT_NO_DROP")
  eq(bop.db.rolltest.confirms[1].ours, true)
  eq(#bop.confirmed, 0)
  eq(bop.test.isArmed(), false)
  for _, each in ipairs({ scene, quiet, outside, atOnce, bop }) do eq(contains(each.db.rolltest, "Player-"), false) end
end)

test("typed answers are the player's own key press: they go out solo, outside an instance and after a group change", function()
  local scene = setup()
  scene.inGroup = false
  scene.instance = { false, "none" }
  scene.start(11, 101, "Thing 101")
  scene.test.command("pass")
  deep_eq(scene.sent, { { rollId = 11, type = 0, at = scene.game.clock } })
  eq(scene.db.rolltest.actions[1].how, "typed")
  local changed = setup({ bop = true })
  changed.test.command("arm pass 5")
  changed.start(11, 101, "Thing 101")
  changed.join("Player-0001-0000A009")
  eq(changed.test.isArmed(), false)
  changed.test.command("need")
  changed.test.command("confirm")
  deep_eq({ #changed.sent, changed.sent[1].type, #changed.confirmed }, { 1, 1, 1 })
  changed.game.advance(10)
  eq(#changed.sent, 1)
end)

test("bind on pickup: armed with confirm presses OK on the game's question; without it the question waits for a typed confirm", function()
  local scene = setup({ bop = true })
  scene.test.command("arm need 0 confirm")
  scene.start(11, 101, "Thing 101")
  deep_eq(scene.confirmed, { { rollId = 11, type = 1 } })
  local question = scene.db.rolltest.confirms[1]
  deep_eq({ question.rollId, question.type, question.reason, question.ours }, { 11, 1, "LOOT_NO_DROP", true })
  eq(question.confirmed, "armed")
  eq(scene.db.rolltest.rolls[1].asked, true)
  local waiting = setup({ bop = true })
  waiting.test.command("arm need 0")
  waiting.start(12, 102, "Thing 102")
  eq(#waiting.confirmed, 0)
  waiting.test.command("confirm")
  deep_eq(waiting.confirmed, { { rollId = 12, type = 1 } })
  eq(waiting.db.rolltest.confirms[1].confirmed, "typed")
  waiting.test.command("confirm")
  is_true(said(waiting, "the game is not asking about any roll now."))
end)

test("bind on pickup: a question that follows the player's own click is not this test's, and the arm never answers it", function()
  local scene = setup({ bop = true })
  scene.game.env.RollOnLoot = function(rollId, rollType) scene.sent[#scene.sent + 1] = { rollId = rollId, type = rollType } end -- did nothing
  scene.test.command("arm need 0 confirm")
  scene.start(11, 101, "Thing 101")
  scene.game.advance(3)
  scene.game.send("CONFIRM_LOOT_ROLL", 11, 1, "LOOT_NO_DROP") -- the player clicked Need
  local question = scene.db.rolltest.confirms[1]
  deep_eq({ question.ours, question.sync, question.confirmed }, { false, false, nil })
  eq(#scene.confirmed, 0)
  -- the test's own call, answered by the game inside the call, is
  local own = setup({ bop = true })
  own.test.command("arm need 0 confirm")
  own.start(12, 102, "Thing 102")
  deep_eq({ own.db.rolltest.confirms[1].ours, own.db.rolltest.confirms[1].sync }, { true, true })
end)

test("all rolls cancelled at once: none is open any more, and a typed answer or confirm finds nothing", function()
  local scene = setup({ bop = true })
  scene.start(11, 101, "Thing 101")
  scene.test.command("need")
  scene.game.send("CANCEL_ALL_LOOT_ROLLS")
  scene.test.command("")
  is_true(said(scene, "not armed, 0 rolls open"))
  scene.test.command("confirm")
  is_true(said(scene, "the game is not asking about any roll now."))
  scene.test.command("pass")
  is_true(said(scene, "no roll is open."))
  eq(#scene.sent, 1)
  eq(scene.db.rolltest.rolls[1].ended, 0)
end)

test("after a /reload the rolls the game still has open are found again, without being recorded twice", function()
  local scene = setup({ active = { 11 } })
  scene.rolls[11] = { link = link(101, "Thing 101"), name = "Thing 101" }
  scene.game.send("PLAYER_ENTERING_WORLD", false, true) -- the stand-in's rolls are known only now; the load found none yet
  scene.test.command("pass")
  deep_eq(scene.sent, { { rollId = 11, type = 0, at = scene.game.clock } })
  eq(#scene.db.rolltest.rolls, 0)
end)

test("a call the game refuses is recorded with its error, and so are the game's blocked-action events and error texts", function()
  local scene = setup({ raises = "blocked: RollOnLoot is protected" })
  scene.start(11, 101, "Thing 101")
  scene.test.command("pass")
  local action = scene.db.rolltest.actions[1]
  eq(action.ok, false)
  is_true(string.find(action.error, "RollOnLoot is protected", 1, true) ~= nil)
  is_true(said(scene, "the game raised an error"))
  scene.game.send("ADDON_ACTION_BLOCKED", "IntrepidManager", "RollOnLoot()")
  scene.game.send("ADDON_ACTION_FORBIDDEN", "SomeOtherAddon", "Thing()")
  deep_eq(scene.db.rolltest.blocked[1], { t = scene.db.rolltest.blocked[1].t, e = "ADDON_ACTION_BLOCKED", ours = true, fn = "RollOnLoot()" })
  eq(scene.db.rolltest.blocked[2].ours, nil)
  scene.game.advance(1)
  scene.game.send("UI_ERROR_MESSAGE", 51, "You can't do that right now.")
  scene.game.advance(5)
  scene.game.send("UI_ERROR_MESSAGE", 52, "Later text")
  eq(#scene.db.rolltest.uiErrors, 1)
  -- the type only: an error's text could name a player
  deep_eq(scene.db.rolltest.uiErrors[1], { t = scene.db.rolltest.uiErrors[1].t, type = 51, after = 1 })
end)

test("a second later the record says whether the roll is still open and whether the game's own roll frame still shows it", function()
  local scene = setup()
  scene.game.env.RollOnLoot = function(rollId, rollType) scene.sent[#scene.sent + 1] = { rollId = rollId, type = rollType } end -- the game says nothing
  scene.game.env.GroupLootFrame1 = { rollID = 11, IsShown = function() return true end }
  scene.start(11, 101, "Thing 101")
  scene.test.command("pass")
  scene.game.advance(1.1)
  local action = scene.db.rolltest.actions[1]
  eq(action.stillOpen, true)
  eq(action.frameShown, true)
end)

test("after a Need the game plays its roll for 5 seconds before the frame closes: the late look sees it closed, with the need roll", function()
  local scene = setup()
  local shown = true
  scene.game.env.GroupLootFrame1 = { rollID = 11, IsShown = function() return shown end }
  -- as the Forever client does it: the need roll at once, the frame removed when its 5-second animation is over
  scene.game.env.RollOnLoot = function(rollId, rollType)
    scene.sent[#scene.sent + 1] = { rollId = rollId, type = rollType }
    scene.game.send("MAIN_SPEC_NEED_ROLL", rollId, 87, true)
    scene.game.env.C_Timer.After(5, function()
      shown = false
      scene.game.send("CANCEL_LOOT_ROLL", rollId)
    end)
  end
  scene.start(11, 101, "Thing 101")
  scene.test.command("need")
  scene.game.advance(6.1)
  local action = scene.db.rolltest.actions[1]
  deep_eq({ action.stillOpen, action.frameShown, action.lateOpen, action.lateFrame }, { true, true, false, false })
  deep_eq({ action.needRoll, action.needWinning, action.needAfter }, { 87, true, 0 })
end)

-- Five full bags of 16 unbound common items each (itemId 5), with `last` in the last slot of the last bag.
local function fullBags(last)
  local bags = {}
  for bag = 1, 5 do
    bags[bag] = {}
    for slot = 1, 16 do bags[bag][slot] = { itemID = 5, hyperlink = link(5, "Water"), quality = 1, isBound = false } end
  end
  bags[5][16] = last
  return bags
end

local TRADE_LINE = "You may trade this item with players that were also eligible to loot this item for the next 3 hrs 59 min."

test("a win: two seconds later every bag slot is read for the item's trade time, behind a full bag of other things too", function()
  local scene = setup({ bags = fullBags({ itemID = 101, hyperlink = link(101, "Thing 101"), quality = 3, isBound = true, lines = { "Thing 101", "Binds when picked up", TRADE_LINE } }) })
  scene.game.send("LOOT_ITEM_ROLL_WON", link(101, "Thing 101"), 1, 1, 87, false)
  local won = scene.db.rolltest.won[1]
  deep_eq({ won.itemId, won.quantity, won.type, won.roll, won.upgraded, won.inBags }, { 101, 1, 1, 87, false, nil })
  scene.game.advance(2.1)
  deep_eq({ won.inBags, won.minutes, won.tradeLine, won.bound }, { 1, 239, true, true })
  scene.test.command("report")
  is_true(said(scene, "won item 101: 239 min left to trade."))
end)

test("a win the bags cannot show is told apart: not found, bound with no trade line, not bound", function()
  local cases = {
    { slot = nil, text = "not found in the bags" },
    { slot = { itemID = 101, hyperlink = link(101, "Thing 101"), quality = 3, isBound = true, lines = { "Thing 101", "Soulbound" } }, text = "bound, no trade line" },
    { slot = { itemID = 101, hyperlink = link(101, "Thing 101"), quality = 3, isBound = false, lines = { "Thing 101" } }, text = "not bound" },
  }
  for _, case in ipairs(cases) do
    local scene = setup({ bags = fullBags(case.slot) })
    scene.game.send("LOOT_ITEM_ROLL_WON", link(101, "Thing 101"), 1, 1, 87, false)
    scene.game.advance(2.1)
    scene.test.command("report")
    is_true(said(scene, "won item 101: " .. case.text .. "."))
  end
end)

test("the loot chat: which roll line it was and the item, never who; the longest format wins over a shorter one it contains", function()
  local scene = setup()
  local item = link(101, "Thing 101")
  scene.game.send("CHAT_MSG_LOOT", "Mirelle Dunmore passed on: " .. item)
  scene.game.send("CHAT_MSG_LOOT", "Mirelle Dunmore automatically passed on: " .. item .. " because he cannot loot that item.")
  scene.game.send("CHAT_MSG_LOOT", "Need Roll - 87 for " .. item .. " by Bram Tollet")
  scene.game.send("CHAT_MSG_LOOT", "You won: " .. item)
  scene.game.send("CHAT_MSG_LOOT", "Bram Tollet receives loot: " .. item)
  local keys = {}
  for _, row in ipairs(scene.db.rolltest.chat) do keys[#keys + 1] = row.key .. " " .. tostring(row.itemId) end
  deep_eq(keys, { "LOOT_ROLL_PASSED 101", "LOOT_ROLL_PASSED_AUTO 101", "LOOT_ROLL_ROLLED_NEED 101", "LOOT_ROLL_YOU_WON 101" })
  for _, name in ipairs(NAMES) do eq(contains(scene.db.rolltest, name), false) end
end)

test("patternOf turns the game's format strings into anchored patterns, positional ones too", function()
  local RollTest = setup().ns.Game.RollTest
  eq(RollTest.patternOf("%s passed on: %s"), "^(.-) passed on: (.-)$")
  is_true(string.find("A B passed on: [x]", RollTest.patternOf("%s passed on: %s")) ~= nil)
  is_true(string.find("Need Roll - 87 for [x] by A", RollTest.patternOf("Need Roll - %d for %s by %s")) ~= nil)
  eq(string.find("Need Roll - xx for [x] by A", RollTest.patternOf("Need Roll - %d for %s by %s")), nil)
  is_true(string.find("[x] went to A (100%)", RollTest.patternOf("%2$s went to %1$s (100%%)")) ~= nil)
end)

test("the loot history: per drop the states counted, the player's own state and whether the player won, never a name", function()
  local scene = setup()
  scene.game.env.C_LootHistory = {
    GetSortedInfoForDrop = function()
      return {
        lootListKey = 3, itemHyperlink = link(101, "Thing 101"), playerRollState = 4, allPassed = false, isTied = false, duration = 60,
        winner = { playerName = NAMES[2], isSelf = false, state = 0 },
        rollInfos = {
          { playerName = NAMES[1], isSelf = true, state = 4 },
          { playerName = NAMES[2], isSelf = false, state = 0, roll = 87 },
          { playerName = NAMES[3], isSelf = false, state = 5 },
        },
      }
    end,
  }
  scene.game.send("LOOT_HISTORY_UPDATE_DROP", 2001, 3)
  scene.game.send("LOOT_HISTORY_UPDATE_DROP", 2001, 3)
  local drop = scene.db.rolltest.drops["2001:3"]
  deep_eq({ drop.itemId, drop.allPassed, drop.hasWinner, drop.winnerSelf, drop.selfState, drop.players, drop.updates },
    { 101, false, true, false, "noRoll", 3, 2 })
  deep_eq(drop.states, { noRoll = 1, needMain = 1, pass = 1 })
  eq(scene.db.rolltest.drops[1], "2001:3")
  for _, name in ipairs(NAMES) do eq(contains(scene.db.rolltest, name), false) end
end)

test("an item of an ended roll seen again in a loot window is noted, with how long after the roll ended; opening sets sinceOpened", function()
  local scene = setup()
  scene.start(11, 101, "Thing 101")
  scene.test.command("pass")
  scene.game.advance(30)
  scene.game.env.GetNumLootItems = function() return 2 end
  scene.game.env.GetLootSlotLink = function(slot) return slot == 1 and link(101, "Thing 101") or link(999, "Other") end
  scene.game.send("LOOT_OPENED", false, false)
  deep_eq({ scene.db.rolltest.corpse[1].itemId, scene.db.rolltest.corpse[1].afterEnd }, { 101, 30 })
  scene.game.advance(5)
  scene.start(12, 102, "Thing 102")
  eq(scene.db.rolltest.rolls[2].sinceOpened, 5)
  scene.test.command("report")
  is_true(said(scene, "1 items of ended rolls were seen again in a loot window."))
end)

test("Pass on Loot: on, off and read, each recorded with what the game says afterwards; logins record it too", function()
  local scene = setup()
  scene.test.command("optout on")
  eq(scene.optout, true)
  deep_eq({ scene.db.rolltest.optout[1].set, scene.db.rolltest.optout[1].ok, scene.db.rolltest.optout[1].after }, { true, true, true })
  scene.test.command("optout")
  is_true(said(scene, "the game's Pass on Loot is on."))
  scene.test.command("optout off")
  eq(scene.optout, false)
  scene.game.send("PLAYER_ENTERING_WORLD", false, true)
  deep_eq({ scene.db.rolltest.logins[1].login, scene.db.rolltest.logins[1].reload, scene.db.rolltest.logins[1].optout }, { false, true, false })
end)

test("method: the leader may ask for group or master loot; the record keeps the method before and after, never the name", function()
  local scene = setup()
  scene.method = 2
  scene.test.command("method group")
  deep_eq(scene.methods, { { method = 3 } })
  scene.game.advance(2.1)
  deep_eq({ scene.db.rolltest.methods[1].before, scene.db.rolltest.methods[1].after, scene.db.rolltest.methods[1].ok }, { 2, 3, true })
  scene.test.command("method master")
  deep_eq(scene.methods[2], { method = 2, master = "Jorren" })
  eq(contains(scene.db.rolltest, "Jorren"), false)
  scene.test.command("method")
  is_true(said(scene, "use /im rolltest method group"))
  local notLeader = setup({ leader = false })
  notLeader.test.command("method group")
  -- (the game decides: the test asks anyway and records the answer)
  eq(#notLeader.methods, 1)
end)

test("status lists the open rolls and the commands; report sums up; clear empties the record", function()
  local scene = setup()
  scene.start(11, 101, "Thing 101")
  scene.test.command("")
  is_true(said(scene, "not armed, 1 roll open, 1 recorded. Commands: /im rolltest pass"))
  is_true(said(scene, "open: " .. link(101, "Thing 101")))
  scene.test.command("arm pass 0")
  scene.start(12, 102, "Thing 102")
  scene.test.command("arm transmog 0") -- not offered: nothing is sent, and the report does not count it
  scene.start(13, 103, "Thing 103")
  scene.test.command("report")
  is_true(said(scene, "3 rolls seen; this client answered 0 typed and 1 armed; 0 calls raised an error; 0 blocked by the game"))
  is_true(said(scene, link(102, "Thing 102") .. ", pass (armed), ended after 0 s"))
  is_true(said(scene, "Type /reload to save the record to a file."))
  scene.test.command("clear")
  eq(#scene.db.rolltest.rolls, 0)
end)

test("an error inside the recording is kept in the record and never reaches the player", function()
  local scene = setup()
  scene.game.env.GetLootRollItemLink = function() error("boom") end
  scene.game.env.GetLootRollItemInfo = function() error("boom") end
  scene.game.send("START_LOOT_ROLL", 11, 60000)
  eq(scene.db.rolltest.rolls[1].infoError, true)
  scene.game.env.GetServerTime = function() error("worse") end
  scene.game.send("START_LOOT_ROLL", 12, 60000)
  eq(scene.db.rolltest.errorCount, 1)
  is_true(string.find(scene.db.rolltest.lastError, "worse", 1, true) ~= nil)
  eq(#scene.said, 0)
end)
