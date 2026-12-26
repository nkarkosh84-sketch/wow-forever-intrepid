-- Intrepid Manager: /im rolltest. The group loot test (ADDON-005; the loot owner's choice of 2026-11-18): before the addon passes
-- or rolls for anyone, a person finds out in the game what an addon may do with Group Loot rolls on this client. Nothing here acts by
-- itself: a roll is answered only from a typed command, or after a typed `arm` for the rolls that start in the next 10 minutes.
--
-- An arm never reaches loot outside the run it was typed for. It is taken only in a group, inside a dungeon or raid, and it keeps
-- the group's leader and members (by GUID, in memory only; never saved). It stops, and the answers it scheduled are not sent, at:
--   /im rolltest off; the end of the 10 minutes; a loading screen; leaving the group; leaving the dungeon or raid without a loading
--   screen (ZONE_CHANGED_NEW_AREA); a new group leader; anyone joining who was not in the group at the arm; a group that can no
--   longer be read. Members leaving do not stop it. The same checks run again right before every armed answer and armed OK.
-- A typed answer (/im rolltest pass, need, ...) is the player's own key press and is never held back by them.
--
-- Every client with the build records what the game does with each roll, from the moment the addon loads: item ids, roll ids, roll
-- types, the flags the game gives a roll, times, event names and the game's error texts. Never a player name. It reaches the disk at
-- the next /reload (IntrepidManagerDB.rolltest). The questions it answers:
--   1. May an addon answer a roll (RollOnLoot) from a typed command, and from a timer or the event itself with no key press?
--   2. Does the game ask before a Need on a bind-on-pickup item (CONFIRM_LOOT_ROLL), and may an addon press OK (ConfirmLootRoll)?
--   3. Does a roll start at the kill or when someone opens the corpse (the roll's time since combat ended and since this client last
--      opened a loot window)?
--   4. What becomes of an item everybody passed on (an item of an ended roll seen again in a loot window; the loot history's
--      allPassed)?
--   5. Can a won item still be traded, and for how long (the bag's trade line, read 2 seconds after LOOT_ITEM_ROLL_WON from every
--      slot that holds the item)?
--   6. What does the game's Pass on Loot (SetOptOutOfLoot) do, and does it last through /reload and a new login?
--
--   local test = ns.Game.RollTest.new({ out = print, db = IntrepidManagerDB })
--   test.listen()                         -- once, at load
--   test.command("need")                  -- answer every open roll now: need (else transmog, else greed); also pass, greed, transmog
--   test.command("arm pass 0.1")          -- answer each roll that starts in the next 10 minutes, 0.1 s after it starts (0: at once);
--                                            refused solo and outside a dungeon or raid
--   test.command("arm need confirm")      -- also press OK on the game's bind-on-pickup question for those rolls
--   test.command("confirm")               -- press OK on the questions waiting now
--   test.command("off")                   -- disarm: answers the arm had scheduled are not sent either. The stops listed above
--                                            disarm the same way.
--   test.command("optout on")             -- the game's Pass on Loot: on, off, or nothing to see it
--   test.command("method group")          -- set the loot method: group or master (the group leader only)
--   test.command("report")                -- what was recorded, in the chat
--   test.command("clear")

local _, ns = ...

local RollTest = {}
ns.Game = ns.Game or {}
ns.Game.RollTest = RollTest

RollTest.MAX_ROWS = 300 -- per list in the saved record
RollTest.ARM_SECONDS = 600
RollTest.DEFAULT_DELAY = 0.1
RollTest.MAX_DELAY = 10
RollTest.WATCH = 3 -- seconds after an action in which the game's error texts are kept with it
RollTest.LOOK_AGAIN = 1 -- seconds after an action until the roll and the stock roll frame are looked at again
RollTest.LOOK_LATE = 6 -- and once more: after a Need, the stock frame plays a 5-second roll animation before it closes
RollTest.QUESTION_WINDOW = 1 -- seconds after this test's roll in which the game's bind-on-pickup question counts as answering it
RollTest.BAG_WAIT = 2 -- seconds after a win until the bags are read
RollTest.CORPSE_WINDOW = 900 -- seconds after a roll ended in which its item seen in a loot window is noted
RollTest.REPORT_ROLLS = 6

-- The game's roll types (RollOnLoot, LOOT_ITEM_ROLL_WON, CONFIRM_LOOT_ROLL). Disenchant is never sent by this test.
RollTest.TYPES = { pass = 0, need = 1, greed = 2, transmog = 4 }
local TYPE_NAMES = { [0] = "pass", [1] = "need", [2] = "greed", [3] = "disenchant", [4] = "transmog" }
RollTest.TYPE_NAMES = TYPE_NAMES

-- What the arm's checks say, by what they found: in the chat and in the record (never a name or a GUID).
local REFUSED = { -- an arm not taken
  solo = "you are not in a group",
  outside = "you are not inside a dungeon or raid",
  unreadable = "the group could not be read",
}
local STOPPED = { -- an arm stopped
  solo = "you left the group",
  outside = "you are not inside a dungeon or raid",
  unreadable = "the group could not be read",
  leader = "the group leader changed",
  joined = "someone joined the group",
}
RollTest.REFUSED, RollTest.STOPPED = REFUSED, STOPPED

-- The loot history's roll states (C_LootHistory, EncounterLootDropRollState in the Forever client's own documentation).
local STATE_NAMES = { [0] = "needMain", [1] = "needOff", [2] = "transmog", [3] = "greed", [4] = "noRoll", [5] = "pass" }

-- The game's lines about rolls in the loot chat, by the name of their global format string. Only which line it was and the item are
-- kept, never who. A name the client lacks is skipped.
RollTest.CHAT_KEYS = {
  "LOOT_ROLL_ALL_PASSED", "LOOT_ROLL_GREED", "LOOT_ROLL_GREED_SELF", "LOOT_ROLL_NEED", "LOOT_ROLL_NEED_SELF", "LOOT_ROLL_PASSED",
  "LOOT_ROLL_PASSED_AUTO", "LOOT_ROLL_PASSED_AUTO_FEMALE", "LOOT_ROLL_PASSED_SELF", "LOOT_ROLL_PASSED_SELF_AUTO",
  "LOOT_ROLL_ROLLED_GREED", "LOOT_ROLL_ROLLED_NEED", "LOOT_ROLL_ROLLED_NEED_ROLE_BONUS", "LOOT_ROLL_ROLLED_TRANSMOG",
  "LOOT_ROLL_TRANSMOG", "LOOT_ROLL_TRANSMOG_SELF", "LOOT_ROLL_WON", "LOOT_ROLL_YOU_WON", "LOOT_ROLL_LOST_ROLL",
  "LOOT_ROLL_WON_NO_SPAM_GREED", "LOOT_ROLL_WON_NO_SPAM_NEED", "LOOT_ROLL_WON_NO_SPAM_TRANSMOG", "LOOT_ROLL_STARTED",
}

local function round(value) return math.floor(value * 100 + 0.5) / 100 end

-- A Lua pattern for a game format string ("%s passed on: %s", "%1$s ... %2$s", "%d", "%%" for a percent sign), anchored at both ends.
function RollTest.patternOf(format)
  local pattern = string.gsub(format, "%%%%", "\1") -- a literal percent sign, kept aside
  pattern = string.gsub(pattern, "([%^%$%(%)%.%[%]%*%+%-%?%%])", "%%%1")
  pattern = string.gsub(pattern, "%%%%%d%%%$s", "(.-)")
  pattern = string.gsub(pattern, "%%%%%d%%%$d", "(%%d+)")
  pattern = string.gsub(pattern, "%%%%s", "(.-)")
  pattern = string.gsub(pattern, "%%%%d", "(%%d+)")
  pattern = string.gsub(pattern, "\1", "%%%%")
  return "^" .. pattern .. "$"
end

-- The roll type to send for `kind` ("pass", "need", "greed" or "transmog") on a roll the game offers as `roll` (canNeed, canGreed,
-- canTransmog), or nil when the game does not offer it. Need falls back to transmog, then greed, as RCLootCouncil's does.
function RollTest.choose(kind, roll)
  roll = roll or {}
  if kind == "pass" then return 0 end
  if kind == "need" then
    if roll.canNeed == true then return 1 end
    if roll.canTransmog == true then return 4 end
    if roll.canGreed == true then return 2 end
    return nil
  end
  if kind == "greed" then return roll.canGreed == true and 2 or nil end
  if kind == "transmog" then return roll.canTransmog == true and 4 or nil end
  return nil
end

local function itemIdOf(link)
  if type(link) ~= "string" then return nil end
  return tonumber(string.match(link, "item:(%d+)"))
end

local function secret(value)
  if issecretvalue == nil then return false end
  local ok, answer = pcall(issecretvalue, value)
  return ok and answer == true
end

-- A value the game gave, fit for the record: numbers and true/false as they are, a short text cut, anything secret or odd as nil.
local function plain(value)
  if secret(value) then return nil end
  local kind = type(value)
  if kind == "number" or kind == "boolean" then return value end
  if kind == "string" then return string.sub(value, 1, 60) end
  return nil
end

-- What the bags said about a won item (a row of the record's `won`): "not found in the bags", "not bound", "bound, no trade line",
-- "a trade line with no time" or "239 min left to trade".
function RollTest.tradeText(row)
  if row.bags == "error" then return "the bags could not be read" end
  if not row.inBags or row.inBags == 0 then return "not found in the bags" end
  if row.minutes then return row.minutes .. " min left to trade" end
  if row.tradeLine then return "a trade line with no time" end
  if row.bound then return "bound, no trade line" end
  return "not bound"
end

function RollTest.new(context)
  local out = context.out or print
  local db = context.db or {}
  local self = {}

  local frame
  local armed -- { kind, delay, confirm, untilAt, generation, leader, members }: leader and members are GUIDs, kept in memory only
  local generation = 0 -- raised by every arm and disarm: an answer an older arm scheduled is not sent
  local inCall -- the roll id while this test's RollOnLoot runs: a question the game asks inside the call is this test's
  local actions = {} -- rollId -> the record of this test's last answer to it, for the game's need roll that follows
  local open = {} -- rollId -> the roll's record, while the game shows the roll
  local links = {} -- rollId -> the item link, for the chat only (the record keeps the item id)
  local acted = {} -- rollId -> { type, t }: the roll type this test sent, and when
  local waiting = {} -- rollId -> { rollType, record }: the game's bind-on-pickup question, not yet answered by this test
  local ended = {} -- { itemId, at }: rolls that ended, for the loot windows that follow
  local lastAction -- the record of the last thing this test did, for the error texts that follow it
  local combatEnded, lastOpened
  local matchers -- the chat line patterns, made when first needed

  local function now() return GetTime() end
  local function after(seconds, callback) C_Timer.After(seconds, callback) end
  local function say(text) out("Roll test: " .. text) end

  local function store()
    if not db.rolltest then
      db.rolltest = {
        schema = 1, rolls = {}, actions = {}, confirms = {}, chat = {}, drops = {}, blocked = {}, uiErrors = {}, optout = {},
        methods = {}, won = {}, corpse = {}, needRolls = {}, completes = {}, logins = {},
      }
    end
    return db.rolltest
  end

  local function add(name, row)
    local saved = store()
    saved[name] = saved[name] or {}
    if #saved[name] >= RollTest.MAX_ROWS then
      saved.dropped = (saved.dropped or 0) + 1
      return row
    end
    saved[name][#saved[name] + 1] = row
    return row
  end

  local function call(fn, ...)
    if type(fn) ~= "function" then return false, "missing" end
    return pcall(fn, ...)
  end

  local function lootMethod()
    local ok, method = call(C_PartyInfo and C_PartyInfo.GetLootMethod)
    if ok then return plain(method) end
  end

  local function optout()
    local ok, value = call(GetOptOutOfLoot)
    if ok then return plain(value) end
    return "missing"
  end

  local function instanceKind()
    local ok, inside, kind = call(IsInInstance)
    if ok and inside then return plain(kind) or "yes" end
    return nil
  end

  -- Inside a dungeon or raid: the only places an arm is taken and kept. Anything unclear counts as outside.
  local function insideRun()
    local ok, inside, kind = call(IsInInstance)
    if not ok or secret(inside) or secret(kind) or not inside then return false end
    return kind == "party" or kind == "raid"
  end

  -- The group as this client sees it now: { leader = GUID, members = { [GUID] = true }, count }, or nil and "solo" or "unreadable".
  -- The GUIDs stay in memory: they are never saved, said or recorded. Anything unclear counts as unreadable, which stops an arm.
  local function readGroup()
    local okGroup, inGroup = call(IsInGroup)
    if not okGroup or secret(inGroup) then return nil, "unreadable" end
    if not inGroup then return nil, "solo" end
    local okRaid, inRaid = call(IsInRaid)
    if not okRaid or secret(inRaid) then return nil, "unreadable" end
    local units = { "player", "party1", "party2", "party3", "party4" }
    if inRaid then
      local okCount, size = call(GetNumGroupMembers)
      if not okCount or type(size) ~= "number" or secret(size) then return nil, "unreadable" end
      units = {}
      for index = 1, math.min(size, 40) do units[#units + 1] = "raid" .. index end
    end
    local group = { members = {}, count = 0 }
    for _, unit in ipairs(units) do
      local okGuid, guid = call(UnitGUID, unit)
      if not okGuid then return nil, "unreadable" end
      if guid ~= nil then
        if secret(guid) or type(guid) ~= "string" or guid == "" then return nil, "unreadable" end
        if not group.members[guid] then
          group.members[guid] = true
          group.count = group.count + 1
        end
        local okLeader, leads = call(UnitIsGroupLeader, unit)
        if okLeader and not secret(leads) and leads then group.leader = guid end
      end
    end
    if group.leader == nil then return nil, "unreadable" end
    return group
  end

  -- Is one of the game's own roll frames showing this roll?
  local function stockFrameShown(rollId)
    for index = 1, 4 do
      local shown = _G["GroupLootFrame" .. index]
      if type(shown) == "table" and shown.rollID == rollId and shown.IsShown and shown:IsShown() then return true end
    end
    return false
  end

  local function linkText(rollId, record)
    return links[rollId] or ("item " .. tostring(record and record.itemId))
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Answering a roll
  ---------------------------------------------------------------------------------------------------------------

  local function armActive() return armed ~= nil and now() <= armed.untilAt end

  -- Why the arm must stop now (a key of STOPPED), or nil while it may go on: still in a group, inside a dungeon or raid, with the
  -- leader of the arm's time and nobody who was not there at the arm. Members who left do not count.
  local function guardProblem()
    if not armed then return nil end
    local group, why = readGroup()
    if not group then return why end
    if not insideRun() then return "outside" end
    if group.leader ~= armed.leader then return "leader" end
    for guid in pairs(group.members) do
      if not armed.members[guid] then return "joined" end
    end
    return nil
  end

  local function lookAgain(row, rollId, field)
    row[field .. "Open"] = open[rollId] ~= nil
    row[field .. "Frame"] = stockFrameShown(rollId)
  end

  -- Answers one open roll with `kind`. how: "typed" (a key press) or "armed" (a timer or the event, no key press).
  local function act(rollId, kind, how, delay)
    local roll = open[rollId]
    if not roll then
      add("actions", { t = round(now()), rollId = rollId, kind = kind, how = how, result = "not open" })
      return
    end
    local rollType = RollTest.choose(kind, roll)
    local row = { t = round(now()), rollId = rollId, itemId = roll.itemId, kind = kind, how = how, delay = delay, sinceStart = round(now() - roll.t) }
    if rollType == nil then
      row.result = "not offered"
      add("actions", row)
      say(linkText(rollId, roll) .. ": the game does not offer " .. kind .. " on it, so nothing was sent.")
      return
    end
    row.type = rollType
    acted[rollId] = { type = rollType, t = now() } -- before the call: the game may ask its bind-on-pickup question while the call runs
    actions[rollId] = row
    inCall = rollId
    local ok, problem = call(RollOnLoot, rollId, rollType)
    inCall = nil
    row.ok = ok
    if not ok then row.error = string.sub(tostring(problem), 1, 120) end
    roll.answered = TYPE_NAMES[rollType]
    roll.answeredHow = how
    lastAction = add("actions", row)
    say(linkText(rollId, roll) .. ": sent " .. TYPE_NAMES[rollType] .. " (" .. how .. ")" .. (ok and "" or (": the game raised an error: " .. row.error)))
    -- stillOpen and frameShown: a second later; lateOpen and lateFrame: after the stock frame's need animation would be over.
    after(RollTest.LOOK_AGAIN, function()
      row.stillOpen = open[rollId] ~= nil
      row.frameShown = stockFrameShown(rollId)
    end)
    after(RollTest.LOOK_LATE, function() lookAgain(row, rollId, "late") end)
  end

  -- Presses OK on the game's question about a roll (ConfirmLootRoll).
  local function confirm(rollId, how)
    local question = waiting[rollId]
    if not question then return false end
    waiting[rollId] = nil
    local row = { t = round(now()), rollId = rollId, type = question.rollType, how = how, sinceQuestion = round(now() - question.t) }
    local ok, problem = call(ConfirmLootRoll, rollId, question.rollType)
    row.ok = ok
    if not ok then row.error = string.sub(tostring(problem), 1, 120) end
    question.record.confirmed = how
    row.kind = "confirm"
    lastAction = add("actions", row)
    say(linkText(rollId, open[rollId]) .. ": pressed OK on the game's question (" .. how .. ")" .. (ok and "" or (": the game raised an error: " .. row.error)))
    after(RollTest.LOOK_AGAIN, function()
      local finder = _G.StaticPopup_FindVisible
      if type(finder) == "function" then
        local okFind, shown = pcall(finder, "CONFIRM_LOOT_ROLL", rollId)
        if okFind then row.questionShown = shown ~= nil end
      end
      row.stillOpen = open[rollId] ~= nil
    end)
    after(RollTest.LOOK_LATE, function() lookAgain(row, rollId, "late") end)
    return true
  end

  ---------------------------------------------------------------------------------------------------------------
  -- What the game does (every client, from load)
  ---------------------------------------------------------------------------------------------------------------

  -- A roll's record: what the game says about it now.
  local function describe(rollId, rollTime, handle)
    local t = now()
    local roll = { t = round(t), at = GetServerTime and GetServerTime() or nil, rollId = rollId, rollTime = plain(rollTime), handle = plain(handle) }
    local okLink, link = call(GetLootRollItemLink, rollId)
    if okLink and type(link) == "string" and not secret(link) then
      links[rollId] = link
      roll.itemId = itemIdOf(link)
    end
    local okInfo, _, name, count, quality, bop, canNeed, canGreed, canDE, reasonNeed, reasonGreed, reasonDE, deSkill, canTransmog =
      call(GetLootRollItemInfo, rollId)
    if okInfo then
      roll.name, roll.count, roll.quality, roll.bop = plain(name), plain(count), plain(quality), plain(bop)
      roll.canNeed, roll.canGreed, roll.canDE, roll.canTransmog = plain(canNeed), plain(canGreed), plain(canDE), plain(canTransmog)
      roll.reasonNeed, roll.reasonGreed, roll.reasonDE, roll.deSkill = plain(reasonNeed), plain(reasonGreed), plain(reasonDE), plain(deSkill)
    else
      roll.infoError = true
    end
    local okDuration, duration = call(C_Loot and C_Loot.GetLootRollDuration, rollId)
    if okDuration then roll.duration = plain(duration) end
    roll.optout = optout()
    roll.method = lootMethod()
    local okThreshold, threshold = call(GetLootThreshold)
    if okThreshold then roll.threshold = plain(threshold) end
    roll.members = GetNumGroupMembers and GetNumGroupMembers() or nil
    roll.instance = instanceKind()
    local okLeader, leader = call(UnitIsGroupLeader, "player")
    if okLeader then roll.leader = plain(leader) end
    roll.sinceCombat = combatEnded and round(t - combatEnded) or nil
    roll.sinceOpened = lastOpened and round(t - lastOpened) or nil
    return roll
  end

  local function expire()
    armed = nil
    generation = generation + 1
    add("actions", { t = round(now()), kind = "expired" })
    say("the arm ran out after " .. math.floor(RollTest.ARM_SECONDS / 60) .. " minutes. Nothing more is answered by itself.")
  end

  local function onStart(rollId, rollTime, handle)
    if type(rollId) ~= "number" then return end
    local roll = describe(rollId, rollTime, handle)
    open[rollId] = roll
    add("rolls", roll)
    if armed and not armActive() then expire() end
    if not armed then return end
    local kind, delay, mine = armed.kind, armed.delay, armed.generation
    -- The arm's checks, before anything is sent or scheduled: a roll of another group or outside the run stops the arm instead.
    local problem = guardProblem()
    if problem then
      add("actions", { t = round(now()), rollId = rollId, kind = kind, how = "armed", delay = delay, result = "not sent: " .. STOPPED[problem] })
      self.disarm(STOPPED[problem])
      return
    end
    roll.armed = kind
    if delay <= 0 then
      act(rollId, kind, "armed", 0)
      return
    end
    after(delay, function()
      -- Only for the arm that scheduled it, while it lasts, when nothing answered the roll meanwhile (a typed command), and while
      -- the arm's checks still hold right now (a change the game sent no event for stops the arm here).
      local why, stop
      if not (armed and armed.generation == mine) then
        why = armed and "armed again" or "disarmed"
      elseif not armActive() then
        why = "ran out"
      elseif acted[rollId] ~= nil then
        why = "answered"
      else
        stop = guardProblem()
        if stop then why = STOPPED[stop] end
      end
      if why then
        add("actions", { t = round(now()), rollId = rollId, kind = kind, how = "armed", delay = delay, result = "not sent: " .. why })
        if stop then self.disarm(STOPPED[stop]) end
        return
      end
      act(rollId, kind, "armed", delay)
    end)
  end

  -- The rolls the game has open, after a /reload or a loading screen: kept as open (not recorded again), so a typed command finds them.
  local function rebuildOpen()
    local ok, ids = call(GetActiveLootRollIDs)
    if not ok or type(ids) ~= "table" then return end
    for _, rollId in ipairs(ids) do
      if type(rollId) == "number" and not open[rollId] then
        local roll = describe(rollId)
        roll.rebuilt = true
        open[rollId] = roll
      end
    end
  end

  local function onCancel(rollId)
    local roll = open[rollId]
    if not roll then
      waiting[rollId] = nil
      return
    end
    open[rollId] = nil
    waiting[rollId] = nil
    roll.ended = round(now() - roll.t)
    if roll.itemId then
      ended[#ended + 1] = { itemId = roll.itemId, at = now() }
      while #ended > 50 do table.remove(ended, 1) end
    end
  end

  local function onQuestion(rollId, rollType, reason)
    local row = { t = round(now()), rollId = rollId, type = plain(rollType), reason = plain(reason) }
    local roll = open[rollId]
    if roll then
      row.sinceStart = round(now() - roll.t)
      row.itemId = roll.itemId
      roll.asked = true
    end
    -- This test's when it came inside this test's RollOnLoot (sync), or within a second of it for the same roll type. A question
    -- that follows the player's own click (after this test's call did nothing) is not, and is never answered by the arm.
    local mine = acted[rollId]
    row.sync = inCall == rollId
    row.ours = row.sync or (mine ~= nil and mine.type == rollType and now() - mine.t <= RollTest.QUESTION_WINDOW)
    add("confirms", row)
    waiting[rollId] = { rollType = rollType, t = now(), record = row }
    if armActive() and armed.confirm and row.ours then
      -- The arm's checks again: an OK pressed by the arm is an answer too. A stopped arm leaves the question to the player.
      local problem = guardProblem()
      if problem then
        self.disarm(STOPPED[problem])
      else
        confirm(rollId, "armed")
      end
    end
  end

  local function onWon(link, quantity, rollType, roll, upgraded)
    local row = add("won", {
      t = round(now()), itemId = itemIdOf(not secret(link) and link or nil), quantity = plain(quantity), type = plain(rollType), roll = plain(roll),
      upgraded = plain(upgraded),
    })
    if not row.itemId then return end
    -- Every slot that holds the item (Bags.find: no quality filter, no row limit); the first is one with a trade line, when any.
    after(RollTest.BAG_WAIT, function()
      local Bags = context.bags or (ns.Game and ns.Game.Bags)
      if not (Bags and Bags.find) then return end
      local ok, found = pcall(Bags.find, row.itemId)
      if not ok or type(found) ~= "table" then
        row.bags = "error"
        return
      end
      row.inBags = #found
      local first = found[1]
      if first then row.minutes, row.tradeLine, row.bound = first.minutes, first.tradeLine, first.bound end
    end)
  end

  local function onDrop(encounterId, key)
    if not (C_LootHistory and C_LootHistory.GetSortedInfoForDrop) then return end
    local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, encounterId, key)
    if not ok or type(info) ~= "table" then return end
    local saved = store()
    local id = tostring(plain(encounterId)) .. ":" .. tostring(plain(key))
    local row = saved.drops[id]
    if not row then
      if #saved.drops >= RollTest.MAX_ROWS then return end
      row = { encounterId = plain(encounterId), key = plain(key), firstAt = round(now()), updates = 0 }
      saved.drops[id] = row
      saved.drops[#saved.drops + 1] = id -- the order they came in
    end
    row.updates = row.updates + 1
    row.lastAt = round(now())
    row.itemId = itemIdOf(not secret(info.itemHyperlink) and info.itemHyperlink or nil)
    row.allPassed, row.isTied = plain(info.allPassed), plain(info.isTied)
    row.hasWinner = info.winner ~= nil
    row.winnerSelf = nil
    if type(info.winner) == "table" then row.winnerSelf = plain(info.winner.isSelf) end
    row.selfState = STATE_NAMES[plain(info.playerRollState)] or plain(info.playerRollState)
    row.duration = plain(info.duration)
    local states = {}
    local players = 0
    for _, entry in ipairs(type(info.rollInfos) == "table" and info.rollInfos or {}) do
      if type(entry) == "table" then
        players = players + 1
        local name = STATE_NAMES[plain(entry.state)] or tostring(plain(entry.state))
        states[name] = (states[name] or 0) + 1
      end
    end
    row.players, row.states = players, states
  end

  local function chatMatchers()
    if matchers then return matchers end
    matchers = {}
    for _, key in ipairs(RollTest.CHAT_KEYS) do
      local format = _G[key]
      if type(format) == "string" and format ~= "" then matchers[#matchers + 1] = { key = key, pattern = RollTest.patternOf(format), length = #format } end
    end
    -- The longest first: "%s passed on: %s" also fits the line of an automatic pass.
    table.sort(matchers, function(a, b)
      if a.length ~= b.length then return a.length > b.length end
      return a.key < b.key
    end)
    return matchers
  end

  -- Which roll line of the game this is, or nil.
  function self.chatKey(text)
    if type(text) ~= "string" or secret(text) then return nil end
    for _, matcher in ipairs(chatMatchers()) do
      if string.find(text, matcher.pattern) then return matcher.key end
    end
    return nil
  end

  local function onChat(text)
    local key = self.chatKey(text)
    if key then add("chat", { t = round(now()), key = key, itemId = itemIdOf(text) }) end
  end

  local function onOpened()
    lastOpened = now()
    local okCount, count = call(GetNumLootItems)
    if not okCount or type(count) ~= "number" then return end
    for slot = 1, count do
      local okLink, link = call(GetLootSlotLink, slot)
      local itemId = okLink and itemIdOf(link) or nil
      if itemId then
        for rollId, roll in pairs(open) do
          if roll.itemId == itemId then add("corpse", { t = round(now()), itemId = itemId, rollOpen = true, rollId = rollId }) end
        end
        for _, done in ipairs(ended) do
          if done.itemId == itemId and now() - done.at <= RollTest.CORPSE_WINDOW then
            add("corpse", { t = round(now()), itemId = itemId, afterEnd = round(now() - done.at) })
          end
        end
      end
    end
  end

  local function onEvent(event, ...)
    if event == "START_LOOT_ROLL" then
      onStart(...)
    elseif event == "CANCEL_LOOT_ROLL" then
      onCancel(...)
    elseif event == "CANCEL_ALL_LOOT_ROLLS" then
      local ids = {}
      for rollId in pairs(open) do ids[#ids + 1] = rollId end
      for _, rollId in ipairs(ids) do onCancel(rollId) end
      waiting = {}
      add("completes", { t = round(now()), all = true })
    elseif event == "CONFIRM_LOOT_ROLL" then
      onQuestion(...)
    elseif event == "LOOT_ROLLS_COMPLETE" then
      local handle = plain((...))
      add("completes", { t = round(now()), handle = handle })
      for _, roll in ipairs(store().rolls) do
        if handle ~= nil and roll.handle == handle and roll.complete == nil then roll.complete = round(now() - roll.t) end
      end
    elseif event == "LOOT_ITEM_ROLL_WON" then
      onWon(...)
    elseif event == "MAIN_SPEC_NEED_ROLL" then
      local rollId, roll, winning = ...
      add("needRolls", { t = round(now()), rollId = plain(rollId), roll = plain(roll), winning = plain(winning) })
      local row = actions[rollId]
      if row then row.needRoll, row.needWinning, row.needAfter = plain(roll), plain(winning), round(now() - row.t) end
    elseif event == "LOOT_HISTORY_UPDATE_DROP" then
      onDrop(...)
    elseif event == "CHAT_MSG_LOOT" then
      onChat(...)
    elseif event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
      local addon, fn = ...
      add("blocked", { t = round(now()), e = event, ours = addon == "IntrepidManager" or nil, fn = plain(fn) })
    elseif event == "UI_ERROR_MESSAGE" then
      if lastAction and now() - lastAction.t <= RollTest.WATCH then
        -- The error's type only: its text could name a player.
        local kind = ...
        add("uiErrors", { t = round(now()), type = plain(kind), after = round(now() - lastAction.t) })
      end
    elseif event == "PLAYER_REGEN_ENABLED" then
      combatEnded = now()
    elseif event == "LOOT_OPENED" then
      onOpened()
    elseif event == "PLAYER_ENTERING_WORLD" then
      local login, reload = ...
      add("logins", { t = round(now()), login = plain(login), reload = plain(reload), optout = optout() })
      if armed then self.disarm("a loading screen") end
      rebuildOpen()
    elseif event == "GROUP_ROSTER_UPDATE" or event == "PARTY_LEADER_CHANGED" or event == "ZONE_CHANGED_NEW_AREA" then
      -- The arm's checks: leaving the group, a new leader, someone new, or a zone outside a dungeon or raid stops it.
      local problem = guardProblem()
      if problem then self.disarm(STOPPED[problem]) end
    end
  end

  function self.listen()
    if frame then return end
    frame = CreateFrame("Frame")
    -- One at a time, so an event this client lacks stops only itself (written out, so tools/api_lint.py checks each name).
    local function try(register)
      if not pcall(register) then
        local saved = store()
        saved.eventsRefused = (saved.eventsRefused or 0) + 1
      end
    end
    try(function() frame:RegisterEvent("START_LOOT_ROLL") end)
    try(function() frame:RegisterEvent("CANCEL_LOOT_ROLL") end)
    try(function() frame:RegisterEvent("CANCEL_ALL_LOOT_ROLLS") end)
    try(function() frame:RegisterEvent("CONFIRM_LOOT_ROLL") end)
    try(function() frame:RegisterEvent("LOOT_ROLLS_COMPLETE") end)
    try(function() frame:RegisterEvent("LOOT_ITEM_ROLL_WON") end)
    try(function() frame:RegisterEvent("MAIN_SPEC_NEED_ROLL") end)
    try(function() frame:RegisterEvent("LOOT_HISTORY_UPDATE_DROP") end)
    try(function() frame:RegisterEvent("CHAT_MSG_LOOT") end)
    try(function() frame:RegisterEvent("ADDON_ACTION_BLOCKED") end)
    try(function() frame:RegisterEvent("ADDON_ACTION_FORBIDDEN") end)
    try(function() frame:RegisterEvent("UI_ERROR_MESSAGE") end)
    try(function() frame:RegisterEvent("PLAYER_REGEN_ENABLED") end)
    try(function() frame:RegisterEvent("LOOT_OPENED") end)
    try(function() frame:RegisterEvent("PLAYER_ENTERING_WORLD") end)
    try(function() frame:RegisterEvent("GROUP_ROSTER_UPDATE") end)
    try(function() frame:RegisterEvent("PARTY_LEADER_CHANGED") end)
    try(function() frame:RegisterEvent("ZONE_CHANGED_NEW_AREA") end)
    frame:SetScript("OnEvent", function(_, event, ...)
      -- Never let an error here reach the player mid-raid: keep it in the record.
      local ok, problem = pcall(onEvent, event, ...)
      if not ok then
        local saved = store()
        saved.errorCount = (saved.errorCount or 0) + 1
        saved.lastError = string.sub(tostring(problem), 1, 120)
      end
    end)
    rebuildOpen()
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Commands
  ---------------------------------------------------------------------------------------------------------------

  local function openIds()
    local ids = {}
    for rollId in pairs(open) do ids[#ids + 1] = rollId end
    table.sort(ids)
    return ids
  end

  function self.answer(kind)
    local ids = openIds()
    if #ids == 0 then
      say("no roll is open. Answer one while the game's roll window shows it.")
      return
    end
    for _, rollId in ipairs(ids) do act(rollId, kind, "typed") end
  end

  function self.confirmAll()
    local any = false
    for rollId in pairs(waiting) do
      if confirm(rollId, "typed") then any = true end
    end
    if not any then say("the game is not asking about any roll now.") end
  end

  function self.arm(kind, delay, withConfirm)
    -- Taken only in a group, inside a dungeon or raid, so that it never answers the rolls of a group joined later or elsewhere.
    local group, problem = readGroup()
    if group and not insideRun() then group, problem = nil, "outside" end
    if not group then
      if armed then self.disarm(STOPPED[problem]) end -- an older arm whose checks no longer hold either
      add("actions", { t = round(now()), kind = "refused", arm = kind, why = REFUSED[problem], instance = instanceKind() })
      say("not armed: " .. REFUSED[problem] .. ". Arm inside the dungeon or raid, in its group.")
      return
    end
    generation = generation + 1
    local mine = generation
    armed = {
      kind = kind, delay = delay, confirm = withConfirm, untilAt = now() + RollTest.ARM_SECONDS, generation = mine,
      leader = group.leader, members = group.members,
    }
    after(RollTest.ARM_SECONDS, function()
      if armed and armed.generation == mine then expire() end
    end)
    add("actions", { t = round(now()), kind = "arm", arm = kind, delay = delay, confirm = withConfirm or nil, members = group.count, instance = instanceKind() })
    say("armed: every roll that starts in the next " .. math.floor(RollTest.ARM_SECONDS / 60) .. " minutes gets " .. kind
      .. (delay > 0 and (" " .. delay .. " s after it starts") or " the moment it starts")
      .. (withConfirm and ", and OK on the game's bind-on-pickup question" or "")
      .. ". Don't click the roll window. It stops if you leave the group or the instance, the leader changes or someone joins;"
      .. " /im rolltest off stops it too.")
  end

  -- why: nil for a typed off, else what disarmed it ("a loading screen", "you left the group").
  function self.disarm(why)
    if not armed then
      if not why then say("nothing is armed.") end
      return
    end
    armed = nil
    generation = generation + 1
    add("actions", { t = round(now()), kind = "off", why = why })
    say("disarmed" .. (why and (": " .. why) or "") .. ". Rolls are yours to click again.")
  end

  function self.optout(word)
    if word == "on" or word == "off" then
      local wanted = word == "on"
      local ok, problem = call(SetOptOutOfLoot, wanted)
      local row = add("optout", { t = round(now()), set = wanted, ok = ok, error = not ok and string.sub(tostring(problem), 1, 120) or nil })
      lastAction = row
      row.after = optout()
      say("Pass on Loot " .. (ok and ("set " .. word) or ("not set: " .. tostring(row.error))) .. "; the game now says " .. tostring(row.after) .. ".")
      return
    end
    local state = optout()
    add("optout", { t = round(now()), read = state })
    say("the game's Pass on Loot is " .. (state == true and "on" or state == false and "off" or tostring(state)) .. ".")
  end

  function self.method(word)
    if word ~= "group" and word ~= "master" then
      say("use /im rolltest method group, or /im rolltest method master (you become the master looter).")
      return
    end
    local lootMethods = Enum and Enum.LootMethod or {}
    local method = word == "group" and (lootMethods.Group or 3) or (lootMethods.Masterlooter or 2)
    local master = word == "master" and UnitName("player") or nil
    local row = { t = round(now()), word = word, before = lootMethod() }
    local ok, result = call(C_PartyInfo and C_PartyInfo.SetLootMethod, method, master)
    row.ok, row.result = ok, ok and plain(result) or nil
    if not ok then row.error = string.sub(tostring(result), 1, 120) end
    lastAction = add("methods", row)
    say("asked the game for " .. word .. " loot" .. (ok and "" or (": it raised an error: " .. row.error)) .. ".")
    after(2, function()
      row.after = lootMethod()
      say("the loot method is now " .. tostring(row.after) .. ".")
    end)
  end

  local function rollLine(roll)
    local parts = { linkText(roll.rollId, roll) }
    if roll.bop then parts[#parts + 1] = "bind on pickup" end
    if roll.answered then parts[#parts + 1] = roll.answered .. " (" .. tostring(roll.answeredHow) .. ")" end
    if roll.asked then parts[#parts + 1] = "the game asked" end
    if roll.ended then parts[#parts + 1] = "ended after " .. roll.ended .. " s" elseif open[roll.rollId] then parts[#parts + 1] = "open" end
    return table.concat(parts, ", ")
  end

  function self.report()
    local saved = store()
    local typed, armedCount, failed = 0, 0, 0
    for _, row in ipairs(saved.actions) do
      -- Only answers that were sent: a row with a roll type and no result (not offered, not open, not sent).
      if row.type ~= nil and row.result == nil and row.kind ~= "confirm" then
        if row.how == "typed" then typed = typed + 1 elseif row.how == "armed" then armedCount = armedCount + 1 end
      end
      if row.ok == false then failed = failed + 1 end
    end
    say(#saved.rolls .. " rolls seen; this client answered " .. typed .. " typed and " .. armedCount .. " armed; " .. failed .. " calls raised an error; "
      .. #saved.blocked .. " blocked by the game; " .. #saved.confirms .. " bind-on-pickup questions; " .. #saved.won .. " won.")
    local first = math.max(1, #saved.rolls - RollTest.REPORT_ROLLS + 1)
    for index = first, #saved.rolls do say(rollLine(saved.rolls[index])) end
    for _, row in ipairs(saved.won) do
      if row.inBags ~= nil then say("won item " .. tostring(row.itemId) .. ": " .. RollTest.tradeText(row) .. ".") end
    end
    local seen = 0
    for _, row in ipairs(saved.corpse) do
      if row.afterEnd then seen = seen + 1 end
    end
    if seen > 0 then say(seen .. " items of ended rolls were seen again in a loot window.") end
    say("Pass on Loot is " .. tostring(optout()) .. (armActive() and ("; armed: " .. armed.kind) or "") .. ". Type /reload to save the record to a file.")
  end

  function self.clear()
    db.rolltest = nil
    store()
    say("records cleared.")
  end

  function self.status()
    local ids = openIds()
    local text = (armActive() and ("armed: " .. armed.kind .. (armed.confirm and " with OK" or "")) or "not armed") .. ", " .. #ids .. (#ids == 1 and " roll open" or " rolls open")
      .. ", " .. #store().rolls .. " recorded"
    say(text .. ". Commands: /im rolltest pass, need, greed or transmog (answer the open rolls now); confirm; arm <pass, need, greed or transmog> [seconds] [confirm]; off; optout [on or off]; method group or master; report; clear.")
    for _, rollId in ipairs(ids) do say("open: " .. linkText(rollId, open[rollId])) end
  end

  -- What follows /im rolltest.
  function self.command(argument)
    local words = {}
    for word in string.gmatch(string.lower(argument or ""), "%S+") do words[#words + 1] = word end
    local word = words[1] or ""
    if RollTest.TYPES[word] then
      self.answer(word)
    elseif word == "confirm" or word == "ok" then
      self.confirmAll()
    elseif word == "arm" then
      local kind = words[2]
      if not RollTest.TYPES[kind or ""] then
        say("use /im rolltest arm <pass, need, greed or transmog> [seconds] [confirm].")
        return
      end
      local delay, withConfirm = RollTest.DEFAULT_DELAY, false
      for index = 3, #words do
        if words[index] == "confirm" then
          withConfirm = true
        elseif tonumber(words[index]) then
          delay = math.max(0, math.min(RollTest.MAX_DELAY, tonumber(words[index])))
        end
      end
      self.arm(kind, delay, withConfirm)
    elseif word == "off" or word == "stop" or word == "disarm" then
      self.disarm()
    elseif word == "optout" then
      self.optout(words[2])
    elseif word == "method" then
      self.method(words[2])
    elseif word == "report" then
      self.report()
    elseif word == "clear" then
      self.clear()
    else
      self.status()
    end
  end

  self.onEvent = onEvent -- for the tests
  self.isArmed = armActive
  return self
end
