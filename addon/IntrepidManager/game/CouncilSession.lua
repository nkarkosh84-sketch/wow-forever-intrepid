-- Intrepid Manager: /im session. The client side of the council session: the loot master queues items (shift-clicked links, or from
-- the bags), starts a session with a timer, and sees the answers; every raider with the addon is offered the items and answers each
-- before the timer runs out. It works from chat commands, and the windows (ui/SessionPanel, ui/BagPicker, ui/ResponseFrame) sit on
-- the same calls: they read masterModel(), offerModel() and rowsModel(n) and are told of changes through self.hooks.
-- The wire format is net/CouncilWire.lua (a test protocol, version 1), the sending net/Outbox.lua, the rules core/Council.lua.
--
--   Loot master:  /im session add [item] [item]     queue the shift-clicked items
--                 /im session bags                  list the items in your bags that can be traded; /im session bag 1 3 queues them
--                 /im session start [seconds]       offer the queue to the group; the default timer is 60 seconds. Outside a
--                                                   group it is a practice session: only the loot master is asked, nothing is
--                                                   sent, and its awards never reach the awards log or the export. With no
--                                                   night loaded, or one copied more than 18 hours ago, it asks first what the
--                                                   awards are filed under (a dialog, or typed: raid or date after the seconds)
--                 /im session results [item]        who answered what;  /im session end  ends it now
--                 /im session decided [council, roll or other]  how the awards are decided (the "Decided by" boxes of the
--                                                   Loot session tab): every award records it; it stays until changed
--                 /im award <item> <name>           award an item to a raider (or the Award button next to their answer)
--                 /im trade <name>                  trade a raider everything that is awarded to them (or the Trade button)
--   Raider:       /im offers                        what is on offer;   /im respond <item> <bis, up, os or pass> [note]
--   Council:      /im vote <item> <name>            vote for a raider who asked for the item (or the Vote button); /im vote <item>
--                                                   clear takes the vote back;  /im votes opens the voting window
--                 /im council [rank <name>]         who is on the council in this group, and the guild rank it starts at
--
-- Council votes (core/Votes.lua): at the start the loot master sends the council (the guild rank chosen and every higher one, and
-- the loot master always) before the offers. In such a session every answer goes to the group chat, so everyone sees the candidates;
-- council members vote on the group chat too, one vote per item that moves, until the timer runs out or the item is awarded; and
-- the loot master tells the group each award. Every client keeps the tally; the loot master's is the one that counts.
--
-- What a session is filed under (the loot owner's decision 1a of 2026-11-15; game/Exchange has the details): every award of a session
-- carries the raid and phase of the night loaded in the loot master's addon, or neither. Start asks first when no night is loaded or
-- the one loaded is old: hooks.onFilingChoice(request) shows the question (request.question, the dialog's model) and the answer is
-- request.choose("night" or "date"); nothing is sent before it. The choice is kept on the session (session.filed) and handed to the
-- exchange with every award, also one changed after the session ended. masterModel().filed is the line that says it.
--
-- Who sees the loot master's tools (the loot owner's decisions 1b and 2a of 2026-11-16): self.audience() says whether this player has
-- the guild rank the council starts at or a higher one, or a session of their own; the windows hide the loot master's tabs from
-- everyone else. Every client keeps the awards it hears from other loot masters' sessions (context.seen, core/Seen) for its loot
-- history: a raider's history is what they witnessed.
--
-- Quick Session Mode (the loot owner's decision of 2026-11-17): the box at the bottom of Start's question keeps the answer (the
-- night's raid, Custom with its name, or Practice) in IntrepidManagerDB.settings.quickSession, and every later Start that would ask
-- takes it without asking while it fits (Practice only outside a group, the night's raid only when the night loaded has one).
-- A /reload keeps it; the next login (starting the game, a logout to character select, a reconnect) or Reset in Settings
-- (self.resetQuick, /im session quick reset) clears it.
--
-- How the awards are decided (the loot owner's decision of 2026-11-16): the loot master's "Decided by" setting, council, roll or other,
-- kept in IntrepidManagerDB.settings.decision until it is changed (through sessions, /reloads and logins). Each award records the
-- setting of the moment it is made (an award made again records it again); "council" when nothing was ever chosen. The council and its
-- voting windows are the same in every session.
--
-- Rolls (the loot owner's decisions of 2026-11-17): when the answers of a session close (its time ran out, or the loot master ended
-- it) and "Decided by" is Roll, or when it is set to Roll after that, the loot master's addon rolls 1 to 100 for every raider who
-- answered an item with anything but Pass (no two alike on one item: core/Council's roll) and tells the group (D, after the end).
-- Everyone with the addon sees them: the Loot session tab and every voting window list them, best answer first and the highest roll
-- first within it, the top one marked, and each raider is told their own in the chat. Nothing is awarded by itself: the loot master
-- awards as before, the top roll or anyone else, now or later from the loot history. An award keeps its winner's roll in the loot
-- history (game/Exchange's `roll`, core/Seen's for the raiders); the export to the Raid Desk leaves it out.
--
-- A session survives a /reload, a disconnect or a logout (the loot owner's decisions 2a to 5a of 2026-11-15). The game writes
-- IntrepidManagerDB only at /reload, logout or exit, so the session lives in its tables as it changes (a game crash still loses what
-- happened since the last write), and self.restore() (at login) brings it back:
--   - the loot master's session: its items, answers and notes, votes, council, awards and deliveries (the hand-out list), whether it is
--     a practice, what it is filed under, who was asked, and game/Exchange's ids, numbering and current awards, so an item awarded again
--     changes its own award and Trade and take-back work. Offers keep their end in server time (GetServerTime): the countdown goes on
--     across the reload, and offers whose time ran out meanwhile are over with their answers kept. The main window opens on Loot
--     session and the chat says what came back. While offers are open, they go to the group again with the seconds left (once the
--     group is there again).
--   - a raider's open offers, their answers, notes and the voting window's state: the answer and voting windows come back for the
--     time left.
--   - a raider's client that knows an offered item already (the loot master asks again) follows the loot master's seconds left and
--     sends its answer again by itself, and a council member their vote, without a click; the loot master counts nothing twice.
--   - the loot master's addon whispers the council, the open offers and the awards already made (since 0.0.32) to a raider whose addon
--     it hears (a V announce, or a K hello answering its own announce): a raider who joined late, or whose game reloaded or crashed.
--     The offers it sends the group again after its own /reload are followed by the awards made. Once the session is over it whispers
--     its end (X) instead, so a raider who was away when the session ended closes the offers its /reload brought back.
--   - the awards: game/Exchange's part of the saved session ties each item to its award in the awards log. What that part does not give
--     (it is missing, does not read, or lacks an item) is found in the log again by the session's id and the item's number (every award
--     keeps both for the addon alone); an item whose award is still not found keeps its winner, but its award cannot be changed after
--     the /reload, so an item never has two awards in the log.
-- A saved session goes when the loot master is done with it (New session, or a new queue after a session with nothing to hand out; a
-- raider's when the session ends or its offers are over), or when it has not changed for 12 hours (a /reload is no change): then it is
-- dropped at login and the chat says so once. A saved session that does not read is dropped with a line in the chat, never an error.
-- Every text in it is counted in characters, as the night reader counts them (core/Council.isText). The saved layout:
--   db.live = { schema = 1, players = { [the character's key, core/Names without a realm] = { master = ..., raider = ... } } }
--     master = { id, state ("running" or "closed"), timer, startedAt and endsAt (server time), savedAt (server time of the last
--       change), practice, filed (as session.filed), items (core/Council's store: the items with their answers, winner and given),
--       council = { names }, votes = { { n, voter, target } }, roster = { { who, class } } (who was asked), hellos = { [key] = { who,
--       version, class } }, exchange = { id, next, current = { { n, id } } } (game/Exchange's sessionState) }
--     raider = { savedAt, lastSid, sessions = { [sid] = { master, voting, opened, council = { names }, votes = { { n, voter, target } },
--       answers (n -> key -> the answer heard, for the voting window), awards (n -> winner), offers = { { n, count, item, name,
--       quality, timer, endsAt (server time), state, myCode, myNote, draftNote } } } } }   (only sessions with an offer still open)
-- The live session has the players' names (it needs them, like the awards log). The record in IntrepidManagerDB.council has shapes
-- only: item ids, counts and timers, no player names.

local _, ns = ...

local CouncilSession = {}
ns.Game = ns.Game or {}
ns.Game.CouncilSession = CouncilSession

local SELF = "(you)" -- how the loot master's own answer is named in its table
-- Awards to nobody in the group: the item stays with the loot master, who hands it over by hand (the Raid Desk records the label).
local PSEUDO_LABEL = { ["disenchant"] = "Disenchant", ["guild bank"] = "Guild bank", ["guild-bank"] = "Guild bank" }
local VERSION_WAIT = 5 -- seconds after a full version check before a silent member counts as "not installed"
local ANNOUNCE_DELAY = 3 -- seconds after joining a group before the version is announced (the roster settles first)
local ANNOUNCE_GAP = 30 -- seconds between two announces
local ENCOUNTER_RETRY = 15 -- seconds before an announce is tried again after a boss fight held it back
local REPLY_GAP = 60 -- seconds before the same announcer is told our version again
local COUNCIL_BUILD = "0.0.27" -- the first build whose answers reach the council's voting windows (a copy on the group chat)
local RESET_CONFIRM = 10 -- seconds in which a second press of New session drops awards that are not given yet
local VERSION_TRACES = 40 -- lines of the timeline kept for versions heard (the log has room for 400, and the sessions need it)
local MAX_VERSION_WARNINGS = 3 -- chat lines "has a newer version" in one login, whatever the group sends
local MAX_PRINTED_ANSWERS = 30 -- answers printed to the chat while a session runs; /im session results shows all
local LIVE_SCHEMA = 1 -- the layout of IntrepidManagerDB.live (above); another number is dropped at login
local KEEP_LIVE = 12 * 3600 -- seconds a saved session waits without a change before it is dropped at login
local RESEND_GAP = 10 -- seconds in which the same raider is not whispered the open offers again

local function plural(n, one, many) return n == 1 and one or many end

-- options: out (function), db (table), version (the addon version, told in the hello), sid (a session id, for the tests), exchange
-- (game/Exchange: it is told of every award, take-back and delivery, for the awards string), seen (core/Seen: it is told of every award
-- announced in another loot master's session, for the loot history).
function CouncilSession.new(context)
  local out = context.out or print
  local db = context.db or {}
  local version = context.version or "unknown"
  -- Where an item drops ("Boss, Dungeon"), for the loot master's window; nil when nobody knows. Optional (game/DungeonJournal today).
  local sourceOf = context.sourceOf
  local random = context.random or math.random -- the rolls (tests give their own)
  local Council, Wire, Outbox, Bags, Votes = ns.Council, ns.Net.CouncilWire, ns.Net.Outbox, ns.Game.Bags, ns.Votes
  local self = { hooks = {} }

  local session -- the loot master's session (core/Council), or nil
  local offers = Council.newOffers({ now = GetTime })
  local outbox
  local tradeEngine -- game/Trade, made when first needed
  local frame, registered
  local counter = 0
  local seen = {} -- the versions heard in the group: key -> { who, version, class, at } (memory only, no names are saved)
  local warned = {} -- newer versions already warned about
  local warnings = 0 -- how many such lines were printed
  local checkSid, checkAt -- the last full version check: its id and when
  local lastAnnounce -- when we last announced our version
  local announceToken = 0 -- a newer plan to announce cancels the older one
  local inGroup = false -- were we in a group at the last roster event
  local repliedAt = {} -- announcers we answered with our version: key -> when
  local versionTraces = 0
  local resetWarnedAt -- when New session last warned about awards that are not given yet
  local greeted = {} -- sessions that we said hello to
  local acks = {} -- the hellos heard for our own session: key -> { version, class }
  local oldBuildWarned = {} -- raiders of an older build already named, per session: "sid/key" -> true
  local answersPrinted = 0
  local bagRows = {}
  local lastSid -- the session whose offers came last
  local practiceIds = {} -- the practice sessions of this load (their awards go to the practice log, never the awards log): id -> true
  local soloIds = {} -- the sessions of this load started outside a group (a practice, or logged): nothing is sent; id -> true
  local rosters = {} -- who each session asked: id -> { { who, class }, ... } (the group at the start; kept with the saved session)
  -- The votes of each session this client knows: id -> { votes (a core/Votes board), master (who sent the council), voting (true: the
  -- loot master sent a council, so answers and votes go to the group chat), answers (n -> key -> { who, code, label, note, at, key }:
  -- the candidates as this client heard them), awards (n -> winner), ended, opened }. Since 0.0.31 the saved session keeps what a
  -- session needs of its board (see the top of the file); before, they were in memory only.
  local boards = {}
  -- Kept across a /reload (see the top of the file): the saved copy of the loot master's session, the restored session whose offers go
  -- to the group again once it is there, when each raider was last whispered the open offers or the end (key -> GetTime), the last
  -- session of ours that is over (its end goes to a raider who comes back), and the items of a restored session whose award was not
  -- found again in the awards log ("sid/n" -> true: their award cannot be changed).
  local masterLive, resendWanted, resendPlanned, restoredOnce, lastOver
  local sentTo, endSentTo, lockedAwards = {}, {}, {}
  -- (defined below, used before)
  local keepOffers, touched, dropMaster, offerAgainTo, resendSoon, unitFor, rollItems

  local function say(text) out("Session: " .. text) end

  -- A function that a window registered in self.hooks, called without ever letting its error out.
  local function fire(name, ...)
    local hook = self.hooks[name]
    if hook then pcall(hook, ...) end
  end

  local function store()
    if not db.council then db.council = { schema = 1, sessions = {} } end
    db.council.log = db.council.log or {}
    return db.council
  end

  -- One line of the timeline kept in the record (400 at most): when, what, which item, and the answer code or a count. No names. The
  -- two clients' timelines show how long an offer, a hello and an answer really take.
  local MAX_LOG = 400
  local function trace(kind, n, extra)
    local log = store().log
    if #log >= MAX_LOG then return end
    log[#log + 1] = { t = math.floor(GetTime() * 100 + 0.5) / 100, e = kind, n = n, c = extra }
  end

  -- Tell the exchange (the awards for the Raid Desk) of something about session `key`; a failure there never reaches the loot master's
  -- session. A practice session's awards go to the exchange's practice log (beginSession was told), never the awards log or the export.
  local function exchange(method, key, ...)
    if not context.exchange then return end
    local ok, problem = pcall(context.exchange[method], key, ...)
    if not ok then
      local saved = store()
      saved.exchangeErrors = (saved.exchangeErrors or 0) + 1
      saved.lastExchangeError = string.sub(tostring(problem), 1, 120)
    end
  end

  -- The loot master's own full name as the game spells it.
  local function myName()
    local ok, name = pcall(GetUnitName, "player", true)
    if ok and type(name) == "string" and name ~= "" then return name end
    return "Loot master"
  end

  -- Ask the game for a fresh guild roster; it answers a moment later (the next council reads it).
  local function askRoster()
    if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) end
  end

  local function groupChat()
    if IsInRaid() then return "RAID" end
    if IsInGroup() then return "PARTY" end
  end

  -- The link of an item string for the chat when the game can make one, else the name the offer told in brackets, else the string.
  local function itemText(item, name)
    local ok, _, link = pcall(function() return C_Item.GetItemInfo(item) end)
    if ok and type(link) == "string" then return link end
    if type(name) == "string" and name ~= "" then return "[" .. name .. "]" end
    return "[" .. item .. "]"
  end
  self.itemText = itemText

  -- The class token of the player ("WARRIOR"), or nil.
  local function classToken()
    local ok, _, token = pcall(function() return UnitClass("player") end)
    if ok and type(token) == "string" and string.match(token, "^%a+$") then return token end
  end

  -- The picture of an item for a window: the game's icon by item id, or a question mark.
  local function iconOf(item)
    local ok, icon = pcall(function() return C_Item.GetItemIconByID(Council.itemId(item)) end)
    if ok and icon then return icon end
    return "Interface\\Icons\\INV_Misc_QuestionMark"
  end

  -- (never the id of a session this client knows: a session that came back after a /reload keeps its id while the counter starts again)
  local function newId()
    local id
    repeat
      counter = counter + 1
      if context.sid then
        id = context.sid .. counter
      else
        id = string.format("%04x", (math.floor(GetTime() * 1000) + math.random(0, 65535)) % 65536) .. counter
      end
    until not boards[id] and not (session and session.id == id)
    return id
  end

  local function ensureOutbox()
    if outbox then return outbox end
    outbox = Outbox.new({
      send = function(prefix, text, chat, target) return C_ChatInfo.SendAddonMessage(prefix, text, chat, target) end,
      now = GetTime, after = C_Timer.After, prefix = Wire.PREFIX, encounter = IsEncounterInProgress,
      onDrop = function(_, why)
        local saved = store()
        saved.dropped = (saved.dropped or 0) + 1
        saved.lastDrop = string.sub(tostring(why), 1, 60)
        trace("drop", nil, saved.lastDrop)
        say("a message could not be sent (" .. tostring(why) .. ")")
      end,
    })
    return outbox
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Receiving
  ---------------------------------------------------------------------------------------------------------------

  local function ownSession(sid) return session ~= nil and session.id == sid end

  -- The key of a player's name for the version check: the name without a realm, in the matching rule of core/Names (the chat may say
  -- "Jorren Ashvale-Realm" where the roster says "Jorren Ashvale").
  local function playerKey(name)
    if type(name) ~= "string" then return nil end
    return ns.Names.key(string.match(name, "^([^%-]*)"))
  end

  -- Is this name the player's own? (Group chat brings our own messages back.)
  local function isMe(name)
    local ok, mine = pcall(GetUnitName, "player", true)
    local key = playerKey(name)
    return ok and key ~= nil and key ~= "" and playerKey(mine) == key
  end

  -- The board of session `sid` (made when `create` is true), or nil.
  local function boardOf(sid, create)
    if not boards[sid] and create then
      boards[sid] = { votes = Votes.newBoard(), answers = {}, awards = {} }
    end
    return boards[sid]
  end

  -- The real name of a row: the loot master's own answer is named SELF in its table, but votes and the group use the name.
  local function realName(who)
    if who == SELF then return myName() end
    return who
  end

  -- The name a window or the chat shows for a row: the player's own as "Jorren Ashvale (you)" (the loot owner, 2026-11-16), anyone
  -- else's as it is. The row's `who` stays what the session knows it by (SELF for the loot master's own answer).
  local function shownName(who)
    local name = realName(who)
    if who == SELF or isMe(name) then return tostring(name) .. " (you)" end
    return name
  end

  -- The loot master of another loot master's session as this client knows it (its council or its first offer named them), or nil.
  local function masterOf(sid)
    if boards[sid] and boards[sid].master then return boards[sid].master end
    for _, offer in ipairs(offers.list()) do
      if offer.sid == sid and not offer.mine then return offer.master end
    end
    return nil
  end

  -- Does a message about session `sid` come from its loot master? (Anybody, while no loot master is known for it yet.) Offers, the
  -- council, awards and the end are the loot master's alone: a copy from anybody else changes nothing.
  local function fromMaster(sid, sender)
    local master = masterOf(sid)
    return master == nil or playerKey(master) == playerKey(sender)
  end

  -- May votes on item n of session `sid` be taken now? While the answer timer runs (receiving: and its grace, as messages take time)
  -- and until the item is awarded or the session ends.
  local function votingOpen(sid, n, receiving)
    local extra = receiving and Council.GRACE or 0
    if session and session.id == sid then
      if session.state ~= "running" then return false end
      local entry = session.item(n)
      if not entry or entry.winner then return false end
      return GetTime() <= (session.startedAt() or 0) + session.timer + extra
    end
    local board = boards[sid]
    if not board or board.ended or board.awards[n] then return false end
    local offer = offers.get(sid, n)
    if not offer then return false end
    return GetTime() <= offer.deadline + extra
  end

  -- An answer to item n of another loot master's session, as this client heard it on the group chat (the candidates of the voting
  -- window). The last one counts, until the time and its grace are over.
  local function noteAnswer(sid, n, who, code, note)
    local board = boards[sid]
    if not board or not offers.get(sid, n) then return false end
    local offer = offers.get(sid, n)
    if GetTime() > offer.deadline + Council.GRACE then return false end
    local key = playerKey(who)
    if not key or key == "" then return false end
    board.answers[n] = board.answers[n] or {}
    local before = board.answers[n][key]
    board.answers[n][key] = {
      who = who, key = key, code = code, label = Council.label(code), note = note or "", at = GetTime(),
    }
    return true, before
  end

  -- A raider's clients close the offers whose time is up and tell what went unanswered.
  local function closeOffers()
    local closed = offers.expire()
    local unanswered = 0
    for _, offer in ipairs(closed) do
      if not offer.myCode then unanswered = unanswered + 1 end
      fire("onOfferChanged", offer)
    end
    if unanswered > 0 then
      say("time is up: " .. unanswered .. plural(unanswered, " item", " items") .. " had no answer from you.")
    end
    if #closed > 0 and #offers.open() == 0 then fire("onOffersClosed") end
    if #closed > 0 then keepOffers() end
  end

  -- The loot master offers an item again that this client knows: after its /reload (to the whole group), or to this client alone
  -- after its own /reload or a late join. The countdown follows the loot master's seconds left; an answer given before goes again by
  -- itself, with its note, and so does this council member's vote, so the loot master gets back what its /reload lost (it counts
  -- neither twice). Nothing else changes and nothing is said.
  local function offeredAgain(offer, head, sender)
    if offer.mine or offer.state == "closed" then return end
    offer.deadline, offer.timer = GetTime() + head.timer, head.timer
    C_Timer.After(head.timer + 1, closeOffers)
    trace("again", head.n, offer.myCode)
    if offer.myCode then
      ensureOutbox().push(Wire.response(offer.sid, offer.n, offer.myCode, offer.myNote or ""), "WHISPER", sender)
    end
    local board = boards[offer.sid]
    local me = myName()
    local myVote = board and board.voting and board.votes.isCouncil(me) and board.votes.voteOf(offer.n, me) or nil
    if myVote then ensureOutbox().push(Wire.vote(offer.sid, offer.n, myVote), "WHISPER", sender) end
    fire("onOfferChanged", offer)
    keepOffers()
  end

  -- An offer comes on the group chat; since 0.0.31 also by whisper from a member of the group (the loot master sends the open offers to
  -- a raider who joined late or came back after a /reload).
  local function handleOffer(head, sender, whispered)
    if ownSession(head.sid) then return end -- our own offer, already known here
    if not fromMaster(head.sid, sender) then return end
    if whispered and not unitFor(sender) then return end
    local known = offers.get(head.sid, head.n)
    if known then return offeredAgain(known, head, sender) end
    local offer, isNew = offers.receive(head.sid, sender, head.n, head.count, head.timer, head.item, { name = head.name, quality = head.quality })
    if not isNew then return end
    lastSid = head.sid
    trace("offer", head.n, head.count)
    if not greeted[head.sid] then
      greeted[head.sid] = true
      -- A loot master runs one session at a time: the first offer of a new one means its older sessions are over, even when their end
      -- (X) was missed during this client's /reload. Their offers close here, so none of them takes an answer the loot master would refuse.
      local senderKey = playerKey(sender)
      local stale = {}
      for _, other in ipairs(offers.open()) do
        if other.sid ~= head.sid and playerKey(other.master) == senderKey then stale[other.sid] = true end
      end
      for sid in pairs(stale) do
        if boards[sid] then boards[sid].ended = true end
        for _, closed in ipairs(offers.endSession(sid)) do fire("onOfferChanged", closed) end
        trace("ended-by-newer", nil, nil)
      end
      trace("hello-sent", nil, nil)
      ensureOutbox().push(Wire.hello(head.sid, version, classToken()), "WHISPER", sender)
      C_Timer.After(head.timer + 1, closeOffers)
      say(sender .. " offers " .. head.count .. plural(head.count, " item", " items") .. ", " .. head.timer .. " seconds to answer.")
    end
    say("item " .. head.n .. ": " .. itemText(head.item, head.name) .. " - answer with /im respond " .. head.n .. " bis, up, os or pass [note]")
    fire("onOffer", offer)
    -- A session with a council: everyone gets the voting window too, once (the loot master's own window shows the votes).
    local board = boards[head.sid]
    if board and board.voting and not board.opened then
      board.opened = true
      fire("onVotingOpen", head.sid)
    end
    keepOffers()
  end

  local function handleAnswer(head, sender, fromGroup)
    if not (session and ownSession(head.sid)) then
      -- another loot master's session: the copy on the group chat is a candidate for the voting window
      if fromGroup and noteAnswer(head.sid, head.n, sender, head.code, head.note) then
        trace("heard", head.n, head.code)
        fire("onVotes", head.sid, head.n)
      end
      return
    end
    -- Our own session counts the whisper: whispers have no allowance, so it is on time however many items a raider answers at once.
    -- The copy on the group chat is for the voting windows and may come seconds later (our own answer comes back that way too).
    if fromGroup or isMe(sender) then return end
    local ok, replaced, previous = session.respond(head.n, sender, head.code, head.note)
    if not ok then return end
    touched()
    trace("got", head.n, head.code)
    local repeated = previous ~= nil and previous.code == head.code and (previous.note or "") == (head.note or "")
    if answersPrinted < MAX_PRINTED_ANSWERS and not repeated then
      answersPrinted = answersPrinted + 1
      if previous and previous.code == head.code then
        say(sender .. " changed the note on item " .. head.n .. (head.note ~= "" and (": " .. head.note) or " (no note now)"))
      else
        say(sender .. " " .. (replaced and "changed to " or "answered ") .. Council.label(head.code) .. " on item " .. head.n .. (head.note ~= "" and (": " .. head.note) or ""))
      end
    end
    fire("onResponse", head.n, sender, head)
    fire("onVotes", head.sid, head.n)
  end

  -- The loot master's council for a session (in parts when it is long): votes from these names count. By whisper (since 0.0.31) from a
  -- member of the group: it comes before the open offers to a raider who joined late or came back.
  local function handleCouncil(head, sender, whispered)
    if ownSession(head.sid) then return end
    if not fromMaster(head.sid, sender) then return end
    if whispered and not unitFor(sender) then return end
    local board = boardOf(head.sid, true)
    board.master = board.master or sender
    board.voting = true
    board.votes.addCouncil(head.names)
    trace("council", nil, #head.names)
    fire("onVotes", head.sid)
    keepOffers()
  end

  -- A council member's vote. The loot master counts the one whispered to it (on time: whispers have no allowance); everyone else
  -- counts the copy on the group chat. Our own comes back from the group chat: it is in the board already (and a newer one may be too).
  local function handleVote(head, sender, fromGroup)
    if isMe(sender) then return end
    local own = ownSession(head.sid)
    if (own and fromGroup) or (not own and not fromGroup) then return end
    local board = boards[head.sid]
    if not board or not board.votes.isCouncil(sender) then return end
    if not votingOpen(head.sid, head.n, true) then return end
    board.votes.vote(head.n, sender, head.name)
    trace("vote", head.n, nil)
    if own then touched("votes") else keepOffers() end
    fire("onVotes", head.sid, head.n)
  end

  -- An award announced in another loot master's session goes into this client's loot history (core/Seen, context.seen; since 0.0.33),
  -- with the item as its offer named it. A failure there never reaches the session. The awards of our own sessions are in the awards
  -- log already (game/Exchange), and a practice sends none.
  local function noteSeen(sid, n, winner, master)
    if not context.seen then return end
    local offer = offers.get(sid, n)
    local board = boards[sid]
    local rolled = board and board.rolls and board.rolls[n] and board.rolls[n][playerKey(winner) or ""] or nil
    local ok, changed = pcall(context.seen.heard, sid, n, winner,
      { item = offer and offer.item, name = offer and offer.name, master = master, roll = rolled and rolled.roll or nil })
    if not ok then
      local saved = store()
      saved.seenErrors = (saved.seenErrors or 0) + 1
      saved.lastSeenError = string.sub(tostring(changed), 1, 120)
    elseif changed then
      fire("onSeen", sid, n)
    end
  end

  -- The loot master awarded an item (or took the award back): the voting window says so, and voting on it is over. On the group chat;
  -- since 0.0.32 also by whisper, from the session's loot master in the group, after the offers to a raider who joined late or came back.
  -- Since 0.0.33 it also goes into this client's loot history (noteSeen).
  local function handleAwardNews(head, sender, whispered)
    if ownSession(head.sid) then return end
    if whispered and not unitFor(sender) then return end
    local board = boards[head.sid]
    if not board or not board.master or playerKey(board.master) ~= playerKey(sender) then return end
    board.awards[head.n] = head.name
    noteSeen(head.sid, head.n, head.name, board.master)
    keepOffers()
    fire("onVotes", head.sid, head.n)
  end

  -- The loot master's rolls (D, since 0.0.38; see the top of the file), in as many messages as it took: the voting window lists them,
  -- and this client's own are said once in the chat, a moment after the last part.
  local function handleRolls(head, sender, whispered)
    if ownSession(head.sid) then return end
    if whispered and not unitFor(sender) then return end
    local board = boards[head.sid]
    if not board or not board.master or playerKey(board.master) ~= playerKey(sender) then return end
    board.rolls = board.rolls or {}
    local me = playerKey(myName())
    for _, group in ipairs(head.groups) do
      local list = board.rolls[group.n] or {}
      board.rolls[group.n] = list
      for _, row in ipairs(group.rolls) do
        local key = playerKey(row[1])
        if key and key ~= "" and not list[key] then
          list[key] = { who = row[1], key = key, code = row[2], roll = row[3] }
          if key == me then
            board.myRolls = board.myRolls or {}
            board.myRolls[#board.myRolls + 1] = { n = group.n, roll = row[3] }
          end
        end
      end
    end
    trace("rolls", #head.groups, nil)
    fire("onVotes", head.sid)
    if board.myRolls and not board.rollsPlanned then
      board.rollsPlanned = true
      C_Timer.After(1.5, function()
        board.rollsPlanned = nil
        local mine = board.myRolls or {}
        board.myRolls = nil
        if #mine == 0 then return end
        table.sort(mine, function(a, b) return a.n < b.n end)
        local parts = {}
        for _, rolled in ipairs(mine) do
          local offer = offers.get(head.sid, rolled.n)
          parts[#parts + 1] = (offer and itemText(offer.item, offer.name) or ("item " .. rolled.n)) .. " " .. rolled.roll
        end
        say("your " .. plural(#mine, "roll", "rolls") .. ": " .. table.concat(parts, ", ") .. ".")
      end)
    end
  end

  -- The end of a session comes on the group chat; since 0.0.31 also by whisper, from the session's loot master in the group, to a raider
  -- whose addon it heard after the end (one who was away then, and whose /reload brought the offers back).
  local function handleEnd(head, sender, whispered)
    if ownSession(head.sid) then return end
    if whispered and (masterOf(head.sid) == nil or not unitFor(sender)) then return end
    if not fromMaster(head.sid, sender) then return end
    if boards[head.sid] then boards[head.sid].ended = true end
    local closed = offers.endSession(head.sid)
    trace("ended", nil, #closed)
    if #closed > 0 then
      say("the loot master ended the session.")
      for _, offer in ipairs(closed) do fire("onOfferChanged", offer) end
      if #offers.open() == 0 then fire("onOffersClosed") end
    end
    keepOffers() -- (the session's offers are over: its saved copy goes)
    if boards[head.sid] then fire("onVotes", head.sid) end
  end

  -- Somebody's version, from an announce or an answer (viaSession: from the hello of a session, which has its own line in the timeline).
  -- A newer one than ours is told once.
  local function noteVersion(who, theirs, class, viaSession)
    local key = playerKey(who)
    if not key or key == "" then return end
    local before = seen[key]
    seen[key] = { who = who, version = theirs, class = class, at = GetTime() }
    if not viaSession and (not before or before.version ~= theirs) and versionTraces < VERSION_TRACES then
      versionTraces = versionTraces + 1
      trace("version", nil, theirs)
    end
    if ns.Version.relation(version, theirs) == "newer" and not warned[theirs] and warnings < MAX_VERSION_WARNINGS then
      warned[theirs] = true
      warnings = warnings + 1
      say(who .. " has Intrepid Manager " .. theirs .. " and you have " .. version .. ". Please update.")
    end
    fire("onVersions")
  end

  local function handleHello(head, sender)
    if head.sid == "0" or head.sid == checkSid then noteVersion(sender, head.version, head.class) end
    -- an answer to our announce: their addon is there (after our /reload, or they came back): they get the open offers
    if head.sid == "0" then offerAgainTo(sender) end
    if not (session and ownSession(head.sid)) then return end
    local key = ns.Names.key(sender)
    if key and not acks[key] then
      acks[key] = { version = head.version, class = head.class, who = sender }
      touched()
    end
    noteVersion(sender, head.version, head.class, true)
    -- A raider of a build before the council's answers whispers to us alone: the council cannot see the answer or vote for them.
    local board = boards[head.sid]
    local warnKey = head.sid .. "/" .. tostring(key)
    if board and board.voting and not soloIds[head.sid] and not oldBuildWarned[warnKey]
      and ns.Version.relation(COUNCIL_BUILD, head.version) == "older" then
      oldBuildWarned[warnKey] = true
      say(sender .. " has Intrepid Manager " .. tostring(head.version) .. ": their answers reach only you, so the council cannot see them or vote for them. Please ask them to update.")
    end
    trace("hello", nil, head.class)
    fire("onHello", sender, head.version)
  end

  -- Somebody announced their version on the group chat: note it, and tell them ours when it differs (a group of equals stays quiet). An
  -- announce comes when a raider's addon joins the group or loads again (a /reload): it gets the open offers of our session.
  local function handleAnnounce(head, sender)
    if isMe(sender) then return end
    noteVersion(sender, head.version, head.class)
    offerAgainTo(sender)
    local key = playerKey(sender)
    if ns.Version.relation(version, head.version) == "same" or not key or key == "" then return end
    local now = GetTime()
    if repliedAt[key] and now - repliedAt[key] < REPLY_GAP then return end
    repliedAt[key] = now
    ensureOutbox().push(Wire.hello("0", version, classToken()), "WHISPER", sender)
  end

  -- A full version check: everybody answers.
  local function handleCheckRequest(head, sender)
    if isMe(sender) then return end
    ensureOutbox().push(Wire.hello(head.sid, version, classToken()), "WHISPER", sender)
  end

  local function onMessage(prefix, text, chat, sender)
    if prefix ~= Wire.PREFIX or type(text) ~= "string" then return end
    local head = Wire.decode(text)
    if not head then return end
    -- A hello comes by whisper, an answer or a vote by either (the whisper to the loot master, the group chat's copy for the voting
    -- windows), an offer, the council, the end or an award by either (the group chat; a whisper to a raider who joined late or came
    -- back, since 0.0.31, and for an award since 0.0.32): anything else is not from our code.
    local fromGroup = chat == "PARTY" or chat == "RAID" or chat == "INSTANCE_CHAT"
    local whispered = chat == "WHISPER"
    if head.kind == "I" and (fromGroup or whispered) then
      handleOffer(head, sender, whispered)
    elseif head.kind == "X" and (fromGroup or whispered) then
      handleEnd(head, sender, whispered)
    elseif head.kind == "R" and (chat == "WHISPER" or fromGroup) then
      handleAnswer(head, sender, fromGroup)
    elseif head.kind == "C" and (fromGroup or whispered) then
      handleCouncil(head, sender, whispered)
    elseif head.kind == "W" and (chat == "WHISPER" or fromGroup) then
      handleVote(head, sender, fromGroup)
    elseif head.kind == "A" and (fromGroup or whispered) then
      handleAwardNews(head, sender, whispered)
    elseif head.kind == "K" and chat == "WHISPER" then
      handleHello(head, sender)
    elseif head.kind == "V" and fromGroup then
      handleAnnounce(head, sender)
    elseif head.kind == "Q" and fromGroup then
      handleCheckRequest(head, sender)
    elseif head.kind == "D" and (fromGroup or whispered) then
      handleRolls(head, sender, whispered)
    end
  end

  local function trading()
    if not tradeEngine then tradeEngine = ns.Game.Trade.new({ out = out, db = db }) end
    return tradeEngine
  end

  function self.listen()
    if frame then return end
    trading().listen()
    local ok, code = pcall(C_ChatInfo.RegisterAddonMessagePrefix, Wire.PREFIX)
    registered = ok and (code == 0 or code == 1)
    store().prefixResult = ok and tostring(code) or ("error: " .. tostring(code))
    askRoster() -- the guild's ranks, for the council of the next session
    frame = CreateFrame("Frame")
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:RegisterEvent("GROUP_ROSTER_UPDATE")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:RegisterEvent("PLAYER_GUILD_UPDATE")
    frame:RegisterEvent("GUILD_ROSTER_UPDATE")
    frame:SetScript("OnEvent", function(_, event, ...)
      -- Never let an error here reach the player mid-raid: count it and keep the last text.
      local good, problem
      if event == "CHAT_MSG_ADDON" then
        good, problem = pcall(onMessage, ...)
      elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
        good, problem = pcall(self.rosterChanged)
      elseif event == "PLAYER_GUILD_UPDATE" or event == "GUILD_ROSTER_UPDATE" then
        good, problem = pcall(self.checkAudience)
      else
        return
      end
      if not good then
        local saved = store()
        saved.errorCount = (saved.errorCount or 0) + 1
        saved.lastError = string.sub(tostring(problem), 1, 120)
      end
    end)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Versions: who has the addon, and which version
  ---------------------------------------------------------------------------------------------------------------

  -- Tell the group which version we run. A client with another version answers with its own (a group of equals stays quiet); the
  -- window's full check makes everybody answer. At most once in ANNOUNCE_GAP seconds. Returns true when it was sent.
  function self.announce()
    local chat = groupChat()
    if not chat or not registered then return false end
    local now = GetTime()
    if lastAnnounce and now - lastAnnounce < ANNOUNCE_GAP then return false end
    lastAnnounce = now
    ensureOutbox().push(Wire.announce(version, classToken()), chat)
    trace("announce", nil, chat)
    return true
  end

  -- Announce after a moment (the roster settles first); during a boss fight the game blocks addon messages, so try again later. A newer
  -- plan replaces an older one.
  local function planAnnounce(delay)
    announceToken = announceToken + 1
    local token = announceToken
    C_Timer.After(delay, function()
      if token ~= announceToken then return end
      if IsEncounterInProgress() then return planAnnounce(ENCOUNTER_RETRY) end
      self.announce()
    end)
  end

  -- The group changed (or a loading screen ended): joining a group announces the version; leaving it forgets the versions heard.
  function self.rosterChanged()
    local now = IsInGroup() and true or false
    if now and resendWanted then resendSoon() end -- (a session that came back: its open offers go to the group first)
    if now and not inGroup then planAnnounce(ANNOUNCE_DELAY) end
    if inGroup and not now then
      seen, checkSid, checkAt = {}, nil, nil
      announceToken = announceToken + 1
    end
    inGroup = now
    fire("onVersions")
  end

  -- A full version check: everybody in the group with the addon answers by whisper. What was heard before is forgotten, so that a row
  -- that stays silent shows as "not installed". Returns true when the question was sent.
  function self.checkVersions()
    local chat = groupChat()
    if not chat then
      say("join a group first. The version check goes to the group chat.")
      return false
    end
    if IsEncounterInProgress() then
      say("a boss fight is on: the game blocks addon messages until it ends.")
      return false
    end
    if not frame then self.listen() end
    if not registered then
      say("the game would not register the message prefix, so nothing can be sent.")
      return false
    end
    checkSid, checkAt = newId(), GetTime()
    seen = {}
    ensureOutbox().push(Wire.versionRequest(checkSid), chat)
    trace("check", nil, nil)
    fire("onVersions")
    return true
  end

  -- The members of the group as { name, class (a token or nil), connected, me, unit }, in roster order.
  local function groupMembers()
    local units = { "player" }
    if IsInRaid() then
      units = {}
      for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    elseif IsInGroup() then
      for i = 1, 4 do units[#units + 1] = "party" .. i end
    end
    local members = {}
    for _, unit in ipairs(units) do
      if UnitExists(unit) then
        local ok, name = pcall(GetUnitName, unit, true)
        if ok and type(name) == "string" and name ~= "" then
          local _, _, token = pcall(function() return UnitClass(unit) end)
          if type(token) ~= "string" or not string.match(token, "^%a+$") then token = nil end
          local connectedOk, connected = pcall(UnitIsConnected, unit)
          members[#members + 1] = { name = name, class = token, connected = not connectedOk or connected ~= false, me = isMe(name), unit = unit }
        end
      end
    end
    return members
  end

  -- The full names of the group now (the player too): Change winner in the loot history offers them.
  function self.groupNames()
    local names = {}
    for _, member in ipairs(groupMembers()) do names[#names + 1] = member.name end
    return names
  end

  ---------------------------------------------------------------------------------------------------------------
  -- The council: the guild rank chosen and every rank above it, among the group
  ---------------------------------------------------------------------------------------------------------------

  -- The guild rank the council starts at: fixed in the addon (the loot owner, 2026-11-15), never a setting, so nobody can widen the
  -- council of their own sessions by typing a lower rank. A rank saved by builds 0.0.26 to 0.0.29 is ignored and cleared at load.
  local function councilRank()
    return Votes.DEFAULT_RANK
  end
  if type(db.settings) == "table" then db.settings.councilRank = nil end

  -- How the awards are decided: the setting, or "council" when none (or one this build does not know) was chosen.
  local DECISION_LABEL = { council = "Council", roll = "Roll", other = "Other" }
  local function decision()
    local chosen = type(db.settings) == "table" and db.settings.decision or nil
    return DECISION_LABEL[chosen] and chosen or "council"
  end

  -- Quick Session Mode (see the top of the file): the answer kept, { choice = "night", "date" or "practice", label (Custom's name) },
  -- or nil when it is off (or what was saved is not one this build knows).
  local QUICK_CHOICES = { night = true, date = true, practice = true }
  local function quickSession()
    local saved = type(db.settings) == "table" and db.settings.quickSession or nil
    if type(saved) ~= "table" or not QUICK_CHOICES[saved.choice] then return nil end
    local label = saved.choice == "date" and Council.cleanLabel(saved.label, 60) or nil
    return { choice = saved.choice, label = label }
  end
  local function keepQuick(choice, label)
    if type(db.settings) ~= "table" then db.settings = {} end
    db.settings.quickSession = { choice = choice, label = choice == "date" and Council.cleanLabel(label, 60) or nil }
  end
  -- The answer kept, when it fits what Start would ask now (`filing` as filingNow says it, `solo` outside a group), or nil.
  local function quickFor(filing, solo)
    local quick = quickSession()
    if not quick then return nil end
    if quick.choice == "practice" and not solo then return nil end
    if quick.choice == "night" and filing.synced then return nil end -- (kept for the raids this player pastes)
    if quick.choice == "night" and not (filing.raid or (solo and filing.loaded and not filing.ask)) then return nil end
    return quick
  end

  -- What the game tells of our guild: its name, the ranks known (as { name, index }: the guild's own list of rank names, then the
  -- ranks of the roster and of the group) and the rank index of each name known (key -> index). Nil when the player is not in a guild.
  -- The list of rank names finds a rank that nobody online has (an officer's alt is often offline while the officer raids).
  local function guildRanks(members)
    local okGuild, guild = pcall(GetGuildInfo, "player")
    if not okGuild or type(guild) ~= "string" or guild == "" then return nil end
    local ranks, byKey = {}, {}
    if GuildControlGetNumRanks and GuildControlGetRankName then
      local okCount, count = pcall(GuildControlGetNumRanks)
      for i = 1, (okCount and type(count) == "number") and math.min(count, 20) or 0 do
        local ok, rankName = pcall(GuildControlGetRankName, i)
        if ok and type(rankName) == "string" then ranks[#ranks + 1] = { name = rankName, index = i - 1 } end
      end
    end
    for i = 1, 1000 do
      local ok, name, rankName, rankIndex = pcall(GetGuildRosterInfo, i)
      if not ok or type(name) ~= "string" then break end
      if type(rankIndex) == "number" then
        ranks[#ranks + 1] = { name = rankName, index = rankIndex }
        local key = playerKey(name)
        if key and key ~= "" then byKey[key] = rankIndex end
      end
    end
    for _, member in ipairs(members) do
      local ok, theirs, rankName, rankIndex = pcall(GetGuildInfo, member.unit)
      if ok and theirs == guild and type(rankIndex) == "number" then
        ranks[#ranks + 1] = { name = rankName, index = rankIndex }
        byKey[playerKey(member.name)] = rankIndex
      end
    end
    return guild, ranks, byKey
  end

  -- The council in the group now: the names (the loot master's first when in the group order), the rank it starts at, and why only
  -- the loot master is on it (not in a guild, no rank of that name), or nil. With `rankedOnly` this player is on it only by their rank,
  -- not as the loot master: what the Group tab shows everyone, loot master or not.
  local function guildCouncil(rankedOnly)
    local rank = councilRank()
    local members = groupMembers()
    local guild, ranks, byKey = guildRanks(members)
    local threshold = guild and Votes.threshold(ranks, rank) or nil
    local list = {}
    for _, member in ipairs(members) do
      list[#list + 1] = { name = member.me and myName() or member.name, rankIndex = byKey and byKey[playerKey(member.name)],
        me = member.me and not rankedOnly }
    end
    if #list == 0 then list[1] = { name = myName(), rankIndex = byKey and byKey[playerKey(myName())], me = not rankedOnly } end
    local why
    if not guild then
      why = "you are not in a guild"
    elseif not threshold then
      why = "no guild rank is called " .. rank
    end
    return Votes.councilOf(list, threshold), rank, why
  end

  -- "Council (Officer Alt and higher): 3 in the group - Jorren Ashvale, Bram Tollet, Ness Coyle." and, when only the loot master is on
  -- it, why.
  local function councilLine(names, rank, why)
    if why then
      return "only you vote: " .. why .. ". The council is the guild rank " .. rank .. " and every rank above it, fixed in the addon."
    end
    return "council (" .. rank .. " and higher): " .. #names .. " in the group - " .. table.concat(names, ", ") .. "."
  end

  -- /im council: who is on the council in this group. "/im council rank ..." only says that the rank is fixed.
  function self.councilCommand(argument)
    local text = string.match(argument or "", "^%s*(.-)%s*$")
    local word = string.match(text, "^(%S*)")
    if string.lower(word or "") == "rank" then
      say("the council is the guild rank " .. councilRank() .. " and every rank above it, plus the loot master. It is fixed in the addon.")
    end
    askRoster()
    say(councilLine(guildCouncil()))
  end

  -- What the main window's Group tab shows of the council (read only): the rank it starts at, who in the group has that rank or a
  -- higher one (this player too only by rank: the loot master always votes, whoever it is), and why only the loot master votes, or nil.
  -- `line` is what /im council says, which counts this player as the loot master.
  --   { rank = "Officer Alt", names = { "Jorren Ashvale", ... }, why = "you are not in a guild" or nil, line = what /im council says }
  function self.councilModel()
    askRoster()
    local names, rank, why = guildCouncil(true)
    return { rank = rank, names = names, why = why, line = councilLine(guildCouncil()) }
  end

  -- The guild rank the council starts at now (the Settings tab shows it).
  function self.councilRank() return councilRank() end

  -- Who this player is to the windows (the loot owner's decisions 1b and 2a of 2026-11-16): the loot master's tools (the Loot session
  -- and Raid Desk tabs, Export in the loot history, their commands in /im help) are for the guild rank the council starts at and every
  -- rank above it; everyone else sees what a raider uses (the History, Group and Settings tabs, the answer and voting windows). A
  -- session of our own (queued, running or over) keeps them whatever the rank, so it never disappears from under its loot master.
  -- Hiding is not a lock: the typed commands work for anyone.
  --   { lootMaster = true or false, byRank = true or false, session = true or false, rank = "Officer Alt" }
  -- byRank is false outside a guild, while the game has not told the player's rank yet, and when the guild has no rank of that name.
  function self.audience()
    local rank = councilRank()
    local byRank = false
    local ok, guild, _, mine = pcall(GetGuildInfo, "player")
    if ok and type(guild) == "string" and guild ~= "" and type(mine) == "number" then
      local _, ranks = guildRanks({})
      local threshold = Votes.threshold(ranks, rank)
      byRank = threshold ~= nil and mine <= threshold
    end
    local own = session ~= nil
    return { lootMaster = byRank or own, byRank = byRank, session = own, rank = rank }
  end

  -- Whether the guild member `name` (a full name, as the game gives a message's sender) has the council's guild rank or higher
  -- (Officer Alt and up): true or false, or nil when the game cannot say (not in a guild, the rank's name unknown, the name not on
  -- the guild roster). The priority sync (net/PrioSync) takes copies only from them.
  function self.atCouncilRank(name)
    local guild, ranks, byKey = guildRanks({})
    if not guild then return nil end
    local threshold = Votes.threshold(ranks, councilRank())
    local index = byKey[playerKey(name)]
    if threshold == nil or index == nil then return nil end
    return index <= threshold
  end

  -- The guild told something (the player's rank, the roster): hooks.onAudience(audience) when what the windows show changes.
  local lastLootMaster
  function self.checkAudience()
    local audience = self.audience()
    if audience.lootMaster ~= lastLootMaster then
      lastLootMaster = audience.lootMaster
      fire("onAudience", audience)
    end
  end

  -- What the version window shows (read only): the group, each member with what is known of their version.
  --   { mine = "0.0.15", checked = true, waiting = false, summary = { same = 5, older = 1, newer = 0, other = 0, waiting = 0,
  --     missing = 2, offline = 0, unchecked = 0 }, rows = { { who, class, me, status, version, kind }, ... } }
  -- status: "ok" (the version is known), "waiting" (asked a moment ago), "missing" (asked, no answer: the addon is not installed),
  -- "offline", "unchecked" (not asked yet). kind: for "ok" how theirs stands to ours ("same", "older", "newer" or "other" when one
  -- of the two is not a version), else the status.
  function self.versionsModel()
    local waiting = checkAt ~= nil and GetTime() - checkAt <= VERSION_WAIT
    local model = {
      mine = version, checked = checkAt ~= nil, waiting = waiting, rows = {},
      summary = { same = 0, older = 0, newer = 0, other = 0, waiting = 0, missing = 0, offline = 0, unchecked = 0 },
    }
    for _, member in ipairs(groupMembers()) do
      local row = { who = member.name, class = member.class, me = member.me }
      local entry = (not member.me) and seen[playerKey(member.name)] or nil
      if member.me then
        row.status, row.version, row.kind = "ok", version, "same"
      elseif entry then
        row.status, row.version = "ok", entry.version
        local relation = ns.Version.relation(version, entry.version)
        row.kind = relation == "unknown" and "other" or relation
        row.class = row.class or entry.class
      elseif not member.connected then
        row.status = "offline"
      elseif checkAt ~= nil then
        row.status = waiting and "waiting" or "missing"
      else
        row.status = "unchecked"
      end
      row.kind = row.kind or row.status
      model.summary[row.kind] = model.summary[row.kind] + 1
      model.rows[#model.rows + 1] = row
    end
    table.sort(model.rows, function(a, b)
      if a.me ~= b.me then return a.me end
      return (playerKey(a.who) or "") < (playerKey(b.who) or "")
    end)
    return model
  end

  -- The answers to the check as lines in the chat (for a client without the window).
  function self.printVersions()
    local model = self.versionsModel()
    if #model.rows == 0 then return say("you are not in a group.") end
    local words = { missing = "not installed", waiting = "no answer yet", offline = "offline", unchecked = "not asked yet" }
    for _, row in ipairs(model.rows) do
      local text = row.status == "ok" and (row.version .. (row.kind == "same" and "" or (", " .. row.kind))) or words[row.status]
      say(row.who .. ": " .. text .. (row.me and " (you)" or ""))
    end
  end

  -- /im versions: ask the group, and show the answers (the window when there is one, else a minute's wait and the chat).
  function self.versions()
    self.checkVersions()
    if self.hooks.onVersionsOpen then
      fire("onVersionsOpen")
    else
      C_Timer.After(VERSION_WAIT + 0.5, self.printVersions)
    end
  end

  ---------------------------------------------------------------------------------------------------------------
  -- The saved session: kept in IntrepidManagerDB.live as it changes (the layout is at the top of the file)
  ---------------------------------------------------------------------------------------------------------------

  -- The key of this character's saved sessions: the session is this character's, not the account's (an alt logged in later gets none).
  local function ownerKey() return playerKey(myName()) end

  -- This character's part of db.live ({ master, raider }), made when `create` is true; nil when there is none.
  local function liveOf(create)
    local live = db.live
    if type(live) ~= "table" or live.schema ~= LIVE_SCHEMA or type(live.players) ~= "table" then
      if not create then return nil end
      live = { schema = LIVE_SCHEMA, players = {} }
      db.live = live
    end
    local key = ownerKey()
    local mine = live.players[key]
    if type(mine) ~= "table" then
      if not create then return nil end
      mine = {}
      live.players[key] = mine
    end
    return mine
  end

  -- Nothing empty stays in the file.
  local function tidy()
    local live = db.live
    if type(live) ~= "table" or type(live.players) ~= "table" then return end
    for key, entry in pairs(live.players) do
      if type(entry) ~= "table" or (entry.master == nil and entry.raider == nil) then live.players[key] = nil end
    end
    if next(live.players) == nil then db.live = nil end
  end

  -- game/Exchange's ids, numbering and current awards of session `key` (plain data), or nil.
  local function exchangeState(key)
    if not context.exchange or not context.exchange.sessionState then return nil end
    local ok, state = pcall(context.exchange.sessionState, key)
    if ok and type(state) == "table" then return state end
  end

  -- The loot master's session goes into the saved variables at its start. Its items (with the answers, winners and deliveries), who was
  -- asked and the hellos are the session's own tables, so they are in the file as they change; touched() keeps the rest.
  local function keepMaster(current)
    local board = boards[current.id]
    local now = GetServerTime()
    local left = current.remaining() or 0
    local saved = {
      id = current.id, state = current.state, timer = current.timer, startedAt = now - (current.timer - left), endsAt = now + left,
      savedAt = now, practice = practiceIds[current.id] or nil, solo = soloIds[current.id] or nil, filed = current.filed,
      items = current.store(),
      council = board and board.votes.council() or {}, votes = board and board.votes.list() or {}, roster = rosters[current.id] or {},
      hellos = acks, exchange = exchangeState(current.id),
    }
    liveOf(true).master = saved
    masterLive = saved
  end

  -- Something changed in the loot master's session: when (the 12 hours count from the last change; `at`, server time, when the change
  -- belongs to an earlier moment than now), its state, and "votes" or "exchange" when those changed.
  touched = function(what, at)
    local saved = masterLive
    if not (saved and session and saved.id == session.id) then return end
    local now = GetServerTime()
    saved.savedAt = at and math.max(saved.savedAt or 0, math.min(at, now)) or now
    saved.state = session.state
    if what == "votes" then
      local board = boards[session.id]
      saved.votes = board and board.votes.list() or {}
    elseif what == "exchange" then
      saved.exchange = exchangeState(session.id)
    end
  end

  -- The loot master is done with the session (New session, or a new queue): its saved copy goes, and is never restored.
  dropMaster = function()
    masterLive, resendWanted = nil, nil
    local mine = liveOf(false)
    if mine then mine.master = nil end
    tidy()
  end

  -- A raider's offers of other loot masters' sessions, with what the voting window needs, written again after a change (the answers
  -- heard are the board's own table, so they need no writing). A session whose offers are over, or that its loot master ended, goes.
  keepOffers = function()
    local now = GetServerTime()
    local list, open = offers.list(), {}
    for _, offer in ipairs(list) do
      local board = boards[offer.sid]
      if not offer.mine and offer.state ~= "closed" and offers.remaining(offer) > 0 and not (board and board.ended) then
        open[offer.sid] = true
      end
    end
    local sessions, any = {}, false
    for _, offer in ipairs(list) do
      if open[offer.sid] then
        local data = sessions[offer.sid]
        if not data then
          data = { master = offer.master, offers = {} }
          local board = boards[offer.sid]
          if board then
            data.voting, data.opened = board.voting or nil, board.opened or nil
            data.council, data.votes, data.answers, data.awards = board.votes.council(), board.votes.list(), board.answers, board.awards
          end
          sessions[offer.sid] = data
          any = true
        end
        local left = offers.remaining(offer)
        data.offers[#data.offers + 1] = {
          n = offer.n, count = offer.count, item = offer.item, name = offer.name, quality = offer.quality, timer = offer.timer,
          endsAt = now + left, state = offer.state, myCode = offer.myCode, myNote = offer.myNote, draftNote = offer.draftNote,
        }
      end
    end
    local mine = liveOf(any)
    if not mine then return end
    mine.raider = any and { savedAt = now, lastSid = lastSid, sessions = sessions } or nil
    tidy()
  end

  ---------------------------------------------------------------------------------------------------------------
  -- The loot master: queue, start, results, end
  ---------------------------------------------------------------------------------------------------------------

  -- The session that takes new items: the one being built, or a new one when there is none or the last one is over.
  local function building()
    if session and session.state == "building" then return session end
    if session and session.state == "running" then return nil, "a session is running. Type /im session end first." end
    if session and session.state == "closed" and session.pending() > 0 then
      local pending = session.pending()
      return nil, pending .. plural(pending, " awarded item is", " awarded items are") .. " not given yet. Trade "
        .. plural(pending, "it", "them") .. " first, or type /im session new twice to drop " .. plural(pending, "it", "them") .. "."
    end
    if session then dropMaster() end -- (a session over, with nothing to hand out: the new queue replaces it, and its saved copy goes)
    session = Council.newSession({ now = GetTime, id = newId() })
    answersPrinted = 0
    acks = {}
    return session
  end

  local function queueLine(entry)
    return entry.n .. ". " .. itemText(entry.item, entry.name)
  end

  -- The quality of an item when the link did not tell: from the game by item id.
  local function qualityOf(item)
    local ok, quality = pcall(function() return C_Item.GetItemQualityByID(Council.itemId(item)) end)
    if ok and type(quality) == "number" then return quality end
  end

  -- infos: { { item, name, quality }, ... }
  local function addItems(infos)
    local current, why = building()
    if not current then return say(why) end
    for _, info in ipairs(infos) do
      local n, problem = current.add(info.item, { name = info.name, quality = info.quality or qualityOf(info.item) })
      if n then
        say("queued " .. queueLine({ n = n, item = info.item, name = info.name }))
      else
        say(problem)
        break
      end
    end
    fire("onQueueChanged")
  end

  function self.add(text)
    local infos = Wire.itemInfos(text)
    if #infos == 0 then
      -- (a link the color of which could not be read still has its item string)
      for _, item in ipairs(Wire.itemStrings(text)) do infos[#infos + 1] = { item = item } end
    end
    if #infos == 0 then
      say("shift-click the items into the command: /im session add [item] [item]. Or list the bags with /im session bags.")
      return
    end
    addItems(infos)
  end

  -- Queue rows of the bag list (the picker's and the command's way in).
  function self.addRows(rows)
    local infos = {}
    for _, row in ipairs(rows) do infos[#infos + 1] = { item = row.item, name = row.name, quality = row.quality } end
    if #infos > 0 then addItems(infos) end
  end

  -- The items of the bags that can be offered; `all` also takes grays and whites. Keeps the list for /im session bag.
  function self.scanBags(all)
    local rows, errors = Bags.scan(all and { minQuality = 0 } or nil)
    bagRows = rows
    return rows, errors
  end

  function self.bags(argument)
    local all = string.lower(argument or "") == "all"
    local rows, errors = self.scanBags(all)
    if #rows == 0 then
      say("no items in your bags can be offered (bound items with a trade time, or unbound ones of Uncommon quality or better). /im session bags all lists grays and whites too.")
      return
    end
    for i, row in ipairs(rows) do say(i .. ". " .. Bags.describe(row)) end
    if errors > 0 then say(errors .. " bag slots could not be read.") end
    say("queue them with /im session bag <numbers>, for example /im session bag 1 3; /im session bag all queues the ones with a trade time.")
  end

  function self.bag(argument)
    if #bagRows == 0 then
      say("list the bags first: /im session bags")
      return
    end
    local chosen = {}
    if string.lower(argument or "") == "all" then
      for _, row in ipairs(bagRows) do
        if row.tradeLine then chosen[#chosen + 1] = row end
      end
    else
      for number in string.gmatch(argument or "", "%d+") do
        local row = bagRows[tonumber(number)]
        if row then
          chosen[#chosen + 1] = row
        else
          say("there is no item " .. number .. " in the list.")
        end
      end
    end
    if #chosen == 0 then
      say("no item chosen: /im session bag <numbers>.")
      return
    end
    self.addRows(chosen)
  end

  function self.removeItem(n)
    if not session then return say("the queue is empty.") end
    local ok, why = session.remove(n)
    if not ok then return say(why) end
    say("removed item " .. n .. ".")
    fire("onQueueChanged")
  end

  function self.remove(argument)
    local n = tonumber(string.match(argument or "", "%d+"))
    if not n then return say("use /im session remove <item number>") end
    self.removeItem(n)
  end

  function self.list()
    if not session or session.count() == 0 then
      say("the queue is empty. Add items with /im session add [item] or /im session bags.")
      return
    end
    local state = session.state
    if state == "running" then
      say("running: " .. session.count() .. plural(session.count(), " item", " items") .. ", " .. math.floor(session.remaining() or 0) .. " seconds left, "
        .. session.responders() .. plural(session.responders(), " raider has", " raiders have") .. " answered.")
    else
      say(state == "building" and "queued:" or "over:")
    end
    for _, entry in ipairs(session.items()) do say(queueLine(entry)) end
  end

  local function summaryLine(n)
    local counts = session.counts(n)
    return "item " .. n .. ": " .. itemText(session.item(n).item) .. " - " .. counts.total .. plural(counts.total, " answer", " answers")
      .. " (BiS " .. counts.b .. ", Upgrade " .. counts.u .. ", Off-spec " .. counts.o .. ", Pass " .. counts.p .. ")"
  end

  function self.results(argument)
    if not session or session.count() == 0 then return say("no session yet.") end
    local only = tonumber(string.match(argument or "", "%d+"))
    for _, entry in ipairs(session.items()) do
      if not only or only == entry.n then
        say(summaryLine(entry.n))
        for _, row in ipairs(session.rows(entry.n)) do
          say("  " .. row.label .. ": " .. shownName(row.who) .. (row.note ~= "" and (" - " .. row.note) or ""))
        end
      end
    end
    if practiceIds[session.id] then return say("a practice: only you were asked, and its awards are not logged.") end
    if soloIds[session.id] then return say("outside a group: only you were asked.") end
    local acksCount = 0
    for _ in pairs(acks) do acksCount = acksCount + 1 end
    say(acksCount .. plural(acksCount, " raider", " raiders") .. " said hello" .. (GetNumGroupMembers and (" of " .. GetNumGroupMembers() .. " in the group") or "") .. ".")
  end

  local function recordSession(how)
    local ids = {}
    for _, entry in ipairs(session.items()) do ids[#ids + 1] = Council.itemId(entry.item) end
    local acksCount = 0
    for _ in pairs(acks) do acksCount = acksCount + 1 end
    local saved = store()
    saved.sessions[#saved.sessions + 1] = {
      id = session.id, items = ids, timer = session.timer, raiders = session.responders(), hellos = acksCount, how = how,
      practice = practiceIds[session.id],
    }
  end

  -- Decided by Roll (see the top of the file): the rolls of session `current` once its answers are closed, for every item not rolled
  -- yet, told to the group after the end. Returns how many items were rolled now.
  rollItems = function(current)
    if not current or current.state ~= "closed" or decision() ~= "roll" then return 0 end
    local groups = {}
    for _, entry in ipairs(current.items()) do
      if current.roll(entry.n, random) then
        local list = {}
        for _, row in ipairs(current.rows(entry.n)) do
          if row.roll then list[#list + 1] = { realName(row.who), row.code, row.roll } end
        end
        groups[#groups + 1] = { n = entry.n, rolls = list }
      end
    end
    if #groups == 0 then return 0 end
    trace("rolled", #groups, nil)
    local chat = groupChat()
    if chat and not soloIds[current.id] then
      for _, text in ipairs(Wire.rolls(current.id, groups)) do ensureOutbox().push(text, chat) end
    end
    if session == current then touched() end
    say("rolled for " .. #groups .. plural(#groups, " item.", " items."))
    fire("onVotes", current.id)
    return #groups
  end

  local function finishSession(how)
    if not session or session.state ~= "running" then return false end
    session.close()
    if not soloIds[session.id] then lastOver = session.id end
    -- (a session whose time ran out while the loot master was away changed then, not when it came back)
    local endsAt = how == "time is up" and masterLive and masterLive.id == session.id and masterLive.endsAt or nil
    touched(nil, type(endsAt) == "number" and endsAt + Council.GRACE + 1 or nil)
    offers.endSession(session.id)
    if #offers.open() == 0 then fire("onOffersClosed") end
    local chat = groupChat()
    if chat and not soloIds[session.id] then ensureOutbox().push(Wire.finish(session.id), chat) end
    rollItems(session)
    recordSession(how)
    trace("end", nil, session.responders())
    say("over (" .. how .. "): " .. session.responders() .. plural(session.responders(), " raider", " raiders") .. " answered.")
    self.results()
    fire("onEnd")
    return true
  end

  function self.finish()
    if not finishSession("you ended it") then say("no session is running.") end
  end

  -- The warning that New session shows while a second press would drop awards that are not given yet, or nil.
  local function resetNotice()
    if not (session and resetWarnedAt and GetTime() - resetWarnedAt < RESET_CONFIRM) then return nil end
    local pending = session.pending()
    if pending == 0 then return nil end
    return pending .. plural(pending, " awarded item is", " awarded items are") .. " not given yet. Press New session again to drop "
      .. plural(pending, "it", "them") .. "."
  end

  -- Forget a session that is over (the window's New session), so that the next items start a new queue. Awards that are not given yet
  -- are lost with it: the first press says so, and a second one within a few seconds drops them.
  function self.reset()
    if not (session and session.state == "closed") then return end
    local pending = session.pending()
    if pending > 0 and not (resetWarnedAt and GetTime() - resetWarnedAt < RESET_CONFIRM) then
      resetWarnedAt = GetTime()
      say(resetNotice() .. " Or give " .. plural(pending, "it", "them") .. " first with the Trade button.")
      fire("onQueueChanged")
      C_Timer.After(RESET_CONFIRM + 0.5, function() fire("onQueueChanged") end)
      return
    end
    resetWarnedAt = nil
    session = nil
    dropMaster()
    acks = {}
    answersPrinted = 0
    fire("onQueueChanged")
  end

  -- The council and the offers of session `current` (running), to the group chat or by whisper to `target`. Each offer carries the
  -- seconds left when it goes out, not the whole timer: the group chat lets 10 messages go at once and then 1 a second, so with many
  -- items the last offers leave seconds late, and every raider's countdown must still end with ours.
  local function pushOffers(current, chat, target)
    local board = boards[current.id]
    for _, text in ipairs(Wire.council(current.id, board and board.votes.council() or {})) do ensureOutbox().push(text, chat, target) end
    for _, entry in ipairs(current.items()) do
      ensureOutbox().push(function()
        local left = session == current and current.remaining() or nil
        if not left or left < 1 then
          return nil, "item " .. entry.n .. " was not offered: the answer time was over before the offer could go out"
        end
        return Wire.item(current.id, entry.n, current.count(), math.floor(left), entry.item, entry.quality, entry.name)
      end, chat, target)
    end
  end

  -- The awards already made in session `current` (running, with a council, not a practice), after its offers (the loot owner's decision
  -- 4a of 2026-11-15): a voting window that opens late or comes back shows the winners, and voting on those items is over. To the group
  -- chat (`target` nil) only the items awarded, since the members who stayed heard the rest; by whisper to `target` every item, an
  -- award or none (none takes back an award their /reload brought back that was taken back while they were away).
  local function pushAwards(current, chat, target)
    local board = boards[current.id]
    if not board or not board.voting or soloIds[current.id] then return end
    for _, entry in ipairs(current.items()) do
      if entry.winner or target then ensureOutbox().push(Wire.award(current.id, entry.n, realName(entry.winner)), chat, target) end
    end
  end

  -- The words of /im session start that answer the question of what the awards are filed under: "raid" (the night loaded) or "date"
  -- (or "custom": Custom, its name the words after it, else the date), and outside a group "practice" (not logged).
  local CHOICE_WORDS = { raid = "night", night = "night", date = "date", custom = "date", practice = "practice" }
  local function choiceOf(argument)
    for word in string.gmatch(string.lower(argument or ""), "%a+") do
      if CHOICE_WORDS[word] then return CHOICE_WORDS[word] end
    end
  end
  -- /im session start's words before a name ("custom" or "date" and what follows): the seconds are read there, never in a name
  -- ("custom AQ20 alts" keeps the timer).
  local function beforeLabel(argument)
    local text = " " .. (argument or "")
    local at = string.find(text, "[%s][Cc][Uu][Ss][Tt][Oo][Mm]%f[%A]") or string.find(text, "[%s][Dd][Aa][Tt][Ee]%f[%A]")
    return at and string.sub(text, 1, at) or text
  end
  -- The name typed after "date" or "custom" in /im session start, or nil.
  local function labelOf(argument)
    local rest = string.match(" " .. (argument or ""), "[%s][Cc][Uu][Ss][Tt][Oo][Mm]%s+(.-)%s*$")
      or string.match(" " .. (argument or ""), "[%s][Dd][Aa][Tt][Ee]%s+(.-)%s*$")
    if rest and rest ~= "" then return rest end
  end

  -- What the exchange says a session started now would be filed under (Exchange's filing()), or nil when it cannot say: then the
  -- session starts as before, without asking.
  local function filingNow()
    if not context.exchange or not context.exchange.filing then return nil end
    local ok, filing = pcall(context.exchange.filing)
    if ok and type(filing) == "table" then return filing end
    local saved = store()
    saved.exchangeErrors = (saved.exchangeErrors or 0) + 1
    saved.lastExchangeError = string.sub(tostring(filing), 1, 120)
  end

  -- Ask what the session's awards are filed under: the dialog (hooks.onFilingChoice), or the chat when no window can ask. Nothing
  -- starts and nothing is sent until the answer, which starts the session again from the top (the queue, the group or the night may
  -- have changed meanwhile: a night other than the one asked about is asked about again).
  -- Outside a group (`solo`) it asks first whether the session is a practice or is logged (and where).
  local function askFiling(argument, filing, solo)
    local okQuestion, question = pcall(solo and context.exchange.soloQuestion or context.exchange.filingQuestion)
    if okQuestion and type(question) == "table" then
      question.check = { label = "Quick Session Mode", checked = quickSession() ~= nil }
    end
    local request = {
      filing = filing, question = okQuestion and question or nil,
      -- (label: the name Custom gave the session, for "date"; quick: the state of the box Quick Session Mode, nil without one)
      choose = function(choice, label, quick) self.start(argument, choice, filing.night or false, label, quick) end,
    }
    trace("ask", nil, solo and "solo" or (not filing.loaded and "none" or filing.old and "old" or "synced"))
    if request.question and self.hooks.onFilingChoice and pcall(self.hooks.onFilingChoice, request) then return end
    local seconds = string.match(beforeLabel(argument), "%d+")
    local typed = "/im session start" .. (seconds and (" " .. seconds) or "")
    if solo then
      return say("you are not in a group, so nothing has started. Type " .. typed .. " practice for a practice that is not logged, "
        .. ((filing.raid or (filing.loaded and not filing.ask)) and (typed .. " raid to log the awards under the night loaded, ") or "")
        .. typed .. " custom <name> to log them under a name (no raid).")
    end
    local why = not filing.loaded and "no night is loaded"
      or filing.synced and not filing.old and "the raid loaded came with another officer's copy"
      or "the night loaded was copied from the Raid Desk " .. ns.Night.ago(filing.age or 0)
    say(why .. ", so nothing has started. Type " .. (filing.raid and (typed .. " raid to file the awards under its raid, ") or "")
      .. typed .. " custom <name> to file them under a name (no raid), or import a new night first (/im import).")
  end

  -- Start the session (the Start button and /im session start [seconds] [raid, custom <name> or practice]). `choice` answers what its
  -- awards are filed under ("night": the night loaded, "date": Custom, under `label` or the date); `asked` is the night the question
  -- was about (false: none); `quick` the box Quick Session Mode of the question (true: keep this answer, false: keep none, nil: no box).
  function self.start(argument, choice, asked, label, quick)
    if session and session.state == "running" then return say("a session is running already. Type /im session end to end it.") end
    if not session or session.count() == 0 or session.state ~= "building" then
      return say("queue items first: /im session add [item] or /im session bags.")
    end
    -- Outside a group nobody else could be asked: the session is the loot master's alone (the windows, the answers, the awards and the
    -- countdown) and nothing is sent. It is a practice (its awards are not logged) or logged, as the loot master chose (the loot owner's
    -- decision of 2026-11-16); without an exchange there is nothing to log it in, so it is a practice.
    local chat = groupChat()
    local solo = chat == nil
    if not solo then
      -- Ordinary combat is no obstacle (messages go out in it, and the windows are not secure frames); during a boss fight the game
      -- blocks addon messages, so nobody would get the offer while the timer ran.
      if IsEncounterInProgress() then
        return say("a boss fight is on: the game blocks addon messages until it ends, so nobody would get the offer. Start the session after the fight.")
      end
      if not frame then self.listen() end
      if not registered then return say("the game would not register the message prefix, so nothing can be sent.") end
    end
    local seconds = tonumber(string.match(beforeLabel(argument), "%d+"))
    if seconds and (seconds < Council.MIN_TIMER or seconds > Council.MAX_TIMER) then
      return say("The timer is " .. Council.MIN_TIMER .. " to " .. Council.MAX_TIMER .. " seconds.")
    end
    -- What the awards are filed under: asked first in a session in a group with no night loaded or an old one, and in every session
    -- outside a group (practice, or logged and where). A practice's awards are not filed at all.
    choice = choice or choiceOf(argument)
    if choice == "practice" and not solo then choice = nil end
    local filing = filingNow()
    -- Quick Session Mode answers the question that would be asked, while its answer fits
    local quickUsed
    if not choice and filing and (filing.ask or solo) then
      local kept = quickFor(filing, solo)
      if kept then
        choice, quickUsed = kept.choice, true
        if kept.choice == "date" then label = kept.label end
      end
    end
    local practice = solo and (choice == "practice" or not filing)
    local filed
    if filing and not practice then
      -- "night" answered a question about another night than the one loaded now (a new one was imported meanwhile): ask again
      if choice == "night" and asked ~= nil and asked ~= (filing.night or false) then choice = nil end
      if choice == "night" and filing.ask and not filing.raid then
        say(filing.loaded and "the night loaded names no raid." or "no night is loaded.")
        choice = nil
      end
      if (filing.ask or solo) and not choice then return askFiling(argument, filing, solo) end
      -- Custom's name: the dialog's, else the one typed, else the date
      if choice == "date" then
        label = label or labelOf(argument)
        if not label and context.exchange.defaultLabel then
          local okLabel, made = pcall(context.exchange.defaultLabel)
          if okLabel then label = made end
        end
      end
      local okFiled, made = pcall(context.exchange.fileUnder, choice or "night", choice == "date" and label or nil)
      if okFiled and type(made) == "table" then filed = made end
      if choice == "night" and context.exchange.chooseRaid then pcall(context.exchange.chooseRaid) end
    end
    local started, why = session.start(seconds)
    if not started then return say(why) end
    if quick == true and QUICK_CHOICES[choice] then
      keepQuick(choice, filed and filed.label or label)
    elseif quick == false then
      if type(db.settings) == "table" then db.settings.quickSession = nil end
    end
    local current = session
    current.filed = filed
    if practice then practiceIds[current.id] = true end
    if solo then soloIds[current.id] = true end
    -- who is asked: the group as it is now (the loot master as SELF), or the loot master alone outside a group
    local roster = {}
    if solo then
      roster[1] = { who = SELF, class = classToken() }
    else
      for _, member in ipairs(groupMembers()) do roster[#roster + 1] = { who = member.me and SELF or member.name, class = member.class } end
      if #roster == 0 then roster[1] = { who = SELF, class = classToken() } end
    end
    rosters[current.id] = roster
    -- The council: who may vote on this session's items (the loot master always). It goes out before the offers, so the raiders'
    -- clients know to copy their answers to the group chat, where everyone sees the candidates.
    local board = boardOf(current.id, true)
    board.voting, board.master, board.opened = true, myName(), true
    if solo then
      board.votes.setCouncil({ myName() })
    else
      local names, rank, alone = guildCouncil()
      board.votes.setCouncil(names)
      say(councilLine(names, rank, alone))
    end
    exchange("beginSession", current.id, practice)
    -- the chat keeps what the session is filed under
    if filed and ns.Game.Exchange then
      local okParts, parts = pcall(context.exchange.filedParts, filed)
      if okParts and parts then say(ns.Game.Exchange.partsText(parts) .. (quickUsed and " (Quick Session Mode)." or ".")) end
    end
    answersPrinted = 0
    -- Our own offers are known here at once; the group's copy of them is ignored when it comes back.
    for _, entry in ipairs(current.items()) do
      local offer = offers.receive(current.id, SELF, entry.n, current.count(), current.timer, entry.item, { name = entry.name, quality = entry.quality })
      offer.mine = true
      lastSid = current.id
    end
    trace(practice and "practice" or (solo and "solo" or "start"), current.count(), current.timer)
    if practice then
      say("practice (you are not in a group" .. (quickUsed and ", Quick Session Mode" or "") .. "): " .. current.count() .. plural(current.count(), " item", " items") .. ", " .. current.timer
        .. " seconds. Only you are asked and nothing is sent; its awards are not logged. Answer in the window or with /im respond.")
    elseif solo then
      say("started (you are not in a group): " .. current.count() .. plural(current.count(), " item", " items") .. ", " .. current.timer
        .. " seconds. Only you are asked and nothing is sent; its awards are logged. Answer in the window or with /im respond.")
    else
      pushOffers(current, chat)
      say("started: " .. current.count() .. plural(current.count(), " item", " items") .. ", " .. current.timer .. " seconds. Raiders with the addon are asked; answer yourself with /im respond.")
    end
    for _, offer in ipairs(offers.list()) do
      if offer.sid == current.id then fire("onOffer", offer) end
    end
    sentTo, endSentTo, lastOver = {}, {}, nil
    keepMaster(current) -- from now on the session is in the saved variables as it changes
    fire("onSessionStarted", current)
    C_Timer.After(current.timer + Council.GRACE + 0.5, function()
      if session == current then finishSession("time is up") end
    end)
    C_Timer.After(5, function()
      if session ~= current or solo then return end
      local count = 0
      for _ in pairs(acks) do count = count + 1 end
      say(count .. plural(count, " raider", " raiders") .. " answered the hello" .. (GetNumGroupMembers and (" of " .. GetNumGroupMembers() .. " in the group") or "") .. ".")
    end)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- The loot master awards items and gives them by trade
  ---------------------------------------------------------------------------------------------------------------

  -- The unit of the group whose full name is this one ("party2", "raid7"), or nil. A realm after the name does not matter.
  unitFor = function(name)
    local wanted = playerKey(name)
    if not wanted or wanted == "" then return nil end
    local units = {}
    if IsInRaid() then
      for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    else
      for i = 1, 4 do units[#units + 1] = "party" .. i end
    end
    for _, unit in ipairs(units) do
      if UnitExists(unit) then
        local ok, full = pcall(GetUnitName, unit, true)
        if ok and type(full) == "string" and playerKey(full) == wanted then return unit end
      end
    end
  end

  -- The name an item is awarded under: the spelling of an answer to the item, else the game's spelling of a member of the group, and
  -- SELF for the loot master. Nil when the name is nobody's.
  local function winnerName(n, typed)
    local key = playerKey(typed)
    if not key or key == "" then return nil end
    if PSEUDO_LABEL[ns.Names.key(typed)] then return PSEUDO_LABEL[ns.Names.key(typed)] end
    if typed == SELF or isMe(typed) then return SELF end
    for _, row in ipairs(session.rows(n)) do
      if playerKey(row.who) == key then return row.who end
    end
    local unit = unitFor(typed)
    if unit then
      local ok, name = pcall(GetUnitName, unit, true)
      if ok and type(name) == "string" and name ~= "" then return name end
    end
  end

  local eligibleOf -- the raiders whose votes count on an item (defined with the votes below)

  -- Tell the group that item n of our session is awarded to `winner` (nil: the award is taken back), in a session with a council and
  -- not a practice: the voting windows show it, and voting on the item is over.
  local function tellAward(n, winner)
    local board = session and boards[session.id]
    local chat = groupChat()
    if not board or not board.voting or soloIds[session.id] or not chat then return end
    ensureOutbox().push(Wire.award(session.id, n, winner), chat)
  end

  -- An item of a restored session whose award was not found again in the awards log (see the top of the file): its award stays as it
  -- is, so the log never has two awards for it. Returns the line that says so, or nil.
  local function lockedLine(entry)
    if not (entry.winner and lockedAwards[session.id .. "/" .. entry.n]) then return nil end
    return "item " .. entry.n .. " was awarded to " .. entry.winner .. " before the /reload, and that award could not be found again in"
      .. " the awards log, so it cannot be changed here (one item never gets two awards). Trade it to " .. entry.winner
      .. ", or have the award corrected in the Raid Desk."
  end

  -- Award item n to `who`: the window's Award button passes the name of an answer, the chat command a typed name. Only what is awarded
  -- to a player is ever put into a trade with them.
  -- The roll `name` got on item n of the session (Decided by Roll), or nil.
  local function rollOf(n, name)
    local key = playerKey(realName(name))
    for _, row in ipairs(session.rows(n)) do
      if row.roll and playerKey(realName(row.who)) == key then return row.roll end
    end
    return nil
  end

  local function awardTo(n, entry, name)
    if entry.winner and tradeEngine and tradeEngine.holds(entry.item) then
      return say("item " .. n .. " is in the trade with " .. entry.winner .. ": finish or close the trade before changing who gets it.")
    end
    local ok, why = session.award(n, name)
    if not ok then return say(why) end
    trace("award", n, nil)
    local board = boards[session.id]
    exchange("awarded", session.id, entry, realName(name), board and board.votes.snapshot(n, eligibleOf(session.id, n)) or nil,
      session.filed, decision(), rollOf(n, name))
    touched("exchange")
    tellAward(n, realName(name))
    local pseudo = name == PSEUDO_LABEL["disenchant"] or name == PSEUDO_LABEL["guild bank"]
    say("item " .. n .. " (" .. itemText(entry.item, entry.name) .. ") is awarded to " .. name
      .. (name == SELF and ". Press Trade next to your name when you have it."
        or (pseudo and ". Press Trade next to it once you have handed the item over."
          or (". Press Trade next to their name, or type /im trade " .. name .. "."))))
    fire("onAwarded", n, name)
  end

  function self.award(n, who)
    if not session then return say("there is no session to award from.") end
    local entry = session.item(n)
    if not entry then return say("there is no item " .. tostring(n) .. ".") end
    if lockedLine(entry) then return say(lockedLine(entry)) end
    local name = winnerName(n, who)
    if not name then
      return say(tostring(who) .. " is not in your group and has not answered: there is nobody to award item " .. n .. " to.")
    end
    return awardTo(n, entry, name)
  end

  -- Take the award of item n back (until it is given).
  function self.unaward(n)
    if not session then return say("there is no session.") end
    local entry = session.item(n)
    if not entry then return say("there is no item " .. tostring(n) .. ".") end
    local was = entry.winner
    if not was then return say("item " .. n .. " is not awarded to anybody.") end
    if lockedLine(entry) then return say(lockedLine(entry)) end
    if tradeEngine and tradeEngine.holds(entry.item) then
      return say("item " .. n .. " is in the trade with " .. was .. ": finish or close the trade before taking the award back.")
    end
    local ok, why = session.award(n, nil)
    if not ok then return say(why) end
    trace("unaward", n, nil)
    exchange("unawarded", session.id, entry)
    touched("exchange")
    tellAward(n, nil)
    say("item " .. n .. " is not awarded to " .. was .. " any more.")
    fire("onAwarded", n, nil)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Changes from the loot history (the loot owner's decision of 2026-11-16; game/Exchange says what each one writes)
  ---------------------------------------------------------------------------------------------------------------

  -- The name an award goes to when the loot history picked it (anyone, not only the group): "Disenchant", "Guild bank", SELF for
  -- the loot master, else the name as picked.
  local function pickedName(typed)
    if type(typed) ~= "string" or not string.match(typed, "[^ ]") then return nil end
    if PSEUDO_LABEL[ns.Names.key(typed)] then return PSEUDO_LABEL[ns.Names.key(typed)] end
    if isMe(typed) then return SELF end
    return typed
  end

  local function exchangeFailed(problem)
    local saved = store()
    saved.exchangeErrors = (saved.exchangeErrors or 0) + 1
    saved.lastExchangeError = string.sub(tostring(problem), 1, 120)
  end

  -- The item of the session in the Loot session tab whose award `id` is now, and its number, or nil.
  local function liveItem(id)
    local okSlot, key, n = pcall(context.exchange.slotOf, id)
    if okSlot and session and key == session.id and n then return session.item(n), n end
  end

  -- Item n of the session in the Loot session tab follows a change the loot history made in the log: its award is now `name` (as
  -- picked: SELF, a full name, "Disenchant" or "Guild bank"), or nil when it was taken back or deleted. It may have been given
  -- already (the session itself never takes a given item back: core/Council's correct). The group hears it, as an award.
  local function corrected(n, name)
    local ok = session.correct(n, name)
    if not ok then return end
    trace(name and "correct" or "uncorrect", n, nil)
    tellAward(n, name and realName(name) or nil)
  end

  -- A change to one of the loot master's awards from the loot history: action "winner" (value: the new winner's full name, or
  -- "Disenchant" or "Guild bank"), "decision" (value: "council", "roll" or "other"), "takeback", or "delete" (a practice award). The
  -- award an item of the session in the Loot session tab has now changes through that session, as its Award button would (the
  -- window, the group and the raiders' histories follow); once the item was given, the log changes as for any other award and the
  -- session's item follows it (corrected). Any other award changes in the exchange alone. Returns true when something changed.
  function self.editAward(id, action, value)
    local ex = context.exchange
    if not ex then return false end
    local okFind, record, which = pcall(ex.find, id)
    if not okFind or not record then
      say("that award is not in the log any more.")
      return false
    end
    if action ~= "delete" and record.status == "removed" then
      say("that award was taken back.")
      return false
    end
    local entry, n = liveItem(id)
    local follow -- (after the change: what the session's given item follows, or false for taken back)
    local ok, done, why
    if action == "winner" then
      local name = pickedName(value)
      if not name then return false end
      if entry and not entry.given then
        if lockedLine(entry) then
          say(lockedLine(entry))
          return false
        end
        awardTo(n, entry, name)
        return entry.winner == name
      end
      if entry then follow = name end
      ok, done, why = pcall(ex.reassign, id, realName(name), entry and rollOf(n, name) or nil)
    elseif action == "decision" then
      ok, done, why = pcall(ex.decide, id, value)
    elseif action == "takeback" then
      if entry and not entry.given then
        self.unaward(n)
        return entry.winner == nil
      end
      if entry then follow = false end
      ok, done, why = pcall(ex.takeBack, id)
    elseif action == "delete" then
      if which ~= "practice" then
        say("only a practice award can be deleted.")
        return false
      end
      if entry and entry.winner and not entry.given then
        self.unaward(n)
        if entry.winner then return false end
      elseif entry and entry.winner then
        follow = false
      end
      ok, done = pcall(ex.deletePractice, { id })
      done = ok and done == 1
    else
      return false
    end
    if not ok then
      exchangeFailed(done)
      return false
    end
    if not done then
      if why then say(why .. ".") end
      return false
    end
    if follow ~= nil then corrected(n, follow or nil) end
    touched("exchange")
    fire("onAwarded")
    return true
  end

  -- Every award of practice `sessionId` deleted (the loot history's Delete practice). Its items in the Loot session tab, when it is
  -- the session there, are taken back first. Returns how many were deleted.
  function self.deletePractice(sessionId)
    local ex = context.exchange
    if not ex then return 0 end
    local okLog, entries = pcall(ex.practiceLog)
    if not okLog or type(entries) ~= "table" then return 0 end
    local ids = {}
    for _, record in ipairs(entries) do
      if record.session == sessionId then
        local entry, n = liveItem(record.id)
        if entry and entry.winner then
          if entry.given then corrected(n, nil) else self.unaward(n) end
        end
        if not (entry and entry.winner) then ids[#ids + 1] = record.id end
      end
    end
    local ok, count = pcall(ex.deletePractice, ids)
    if not ok then
      exchangeFailed(count)
      return 0
    end
    touched("exchange")
    say(count .. plural(count, " practice award", " practice awards") .. " deleted.")
    fire("onAwarded")
    return count
  end

  -- The standing awards of practice `sessionId` logged after all (the loot history's Log it), filed under `choice` ("night": the
  -- night loaded now, "date": Custom, with `label` its name). When it is the session in the Loot session tab, its next awards are
  -- logged too. Returns how many were logged.
  function self.logPractice(sessionId, choice, label)
    local ex = context.exchange
    if not ex or (choice ~= "night" and choice ~= "date") then return 0 end
    local okFiled, filed = pcall(ex.fileUnder, choice, label)
    if not okFiled or type(filed) ~= "table" then return 0 end
    if choice == "night" and ex.chooseRaid then pcall(ex.chooseRaid) end
    local ok, count = pcall(ex.logPractice, sessionId, filed)
    if not ok then
      exchangeFailed(count)
      return 0
    end
    if session and practiceIds[session.id] then
      local state = exchangeState(session.id)
      if state and state.id == sessionId then
        practiceIds[session.id] = nil
        session.filed = filed
        if masterLive and masterLive.id == session.id then masterLive.practice, masterLive.filed = nil, filed end
      end
    end
    touched("exchange")
    local okParts, parts = pcall(ex.filedParts, filed)
    local line = okParts and parts and ns.Game.Exchange and (" " .. ns.Game.Exchange.partsText(parts) .. ".") or "."
    say(count .. plural(count, " practice award", " practice awards") .. " logged." .. (line ~= "." and line or ""))
    fire("onAwarded")
    return count
  end

  -- The awards `ids` (a list: a raid or a night of the loot history, after the loot master typed "delete this session") deleted
  -- from this client: the loot master's own from game/Exchange's logs, the ones seen in other sessions from core/Seen's. An item of
  -- the session in the Loot session tab whose award goes is taken back on it first (the group hears it); nothing is deleted while
  -- one of them is in a trade. Returns how many were deleted.
  function self.deleteGroup(ids)
    if type(ids) ~= "table" then return 0 end
    local ex = context.exchange
    local live = {}
    if ex then
      for _, id in ipairs(ids) do
        local entry, n = liveItem(id)
        if entry and entry.winner then
          if tradeEngine and tradeEngine.holds(entry.item) then
            say("item " .. n .. " is in the trade with " .. entry.winner .. ": finish or close the trade first.")
            return 0
          end
          live[#live + 1] = n
        end
      end
    end
    for _, n in ipairs(live) do corrected(n, nil) end
    local count = 0
    if ex then
      local ok, gone = pcall(ex.deleteAwards, ids)
      if ok then count = count + gone else exchangeFailed(gone) end
    end
    if context.seen and context.seen.delete then
      local ok, gone = pcall(context.seen.delete, ids)
      if ok and type(gone) == "number" then count = count + gone end
    end
    touched("exchange")
    say(count .. plural(count, " award", " awards") .. " deleted.")
    fire("onAwarded")
    return count
  end

  -- The awards `ids` (a list: a raid of the loot history) named `label` (blank: no name), the loot master's own and the ones seen.
  -- The session in the Loot session tab, when its awards are among them, names its next awards so too. Returns how many changed.
  function self.renameGroup(ids, label)
    if type(ids) ~= "table" then return 0 end
    local ex = context.exchange
    local count = 0
    if ex then
      local ok, changed = pcall(ex.rename, ids, label)
      if ok then count = count + changed else exchangeFailed(changed) end
    end
    if context.seen and context.seen.rename then
      local ok, changed = pcall(context.seen.rename, ids, label)
      if ok and type(changed) == "number" then count = count + changed end
    end
    -- (the Loot session tab's line says the new name)
    local state = session and type(session.filed) == "table" and exchangeState(session.id)
    if state and state.label ~= nil then
      local filed = {}
      for key, value in pairs(session.filed) do filed[key] = value end
      filed.label = state.label or nil
      session.filed = filed
      if masterLive and masterLive.id == session.id then masterLive.filed = filed end
    end
    touched("exchange")
    fire("onAwarded")
    return count
  end

  -- Say who has won what.
  function self.owed()
    if not session then return say("there is no session.") end
    local lines = 0
    for _, entry in ipairs(session.items()) do
      if entry.winner then
        lines = lines + 1
        say(entry.n .. ". " .. itemText(entry.item, entry.name) .. " - " .. (entry.given and "given to " or "awarded to ") .. entry.winner)
      end
    end
    if lines == 0 then say("nothing is awarded yet. Award with /im award <item number> <name>, or the Award button next to an answer.") end
  end

  -- Give the raider `who` everything that is awarded to them and not given yet: the window is opened with them and the items are put in
  -- by game/Trade (six at most); the loot master and the raider press Trade. When "Trade complete." comes those items show as given.
  function self.trade(who)
    local current = session
    if not current then return say("there is no session to give items from.") end
    if type(who) == "string" and isMe(who) then who = SELF end -- (/im trade with one's own name: the items awarded to (you))
    local key = playerKey(who)
    local name
    for _, entry in ipairs(current.items()) do
      if entry.winner and not entry.given and playerKey(entry.winner) == key then
        name = entry.winner
        break
      end
    end
    if not name then
      return say(tostring(who) .. " has no awarded items waiting. Award an item first: /im award <item number> <name>.")
    end
    local won = current.wonBy(name)
    local items = {}
    for _, w in ipairs(won) do items[#items + 1] = w.item end
    local function given(w, how)
      current.give(w.n)
      trace("given", w.n, nil)
      exchange("given", current.id, w, how)
      touched("exchange")
      fire("onGiven", w.n, name)
    end
    if name == SELF then -- the loot master keeps it: nothing to trade
      for _, w in ipairs(won) do given(w, "manual") end
      return say(#won .. plural(#won, " item stays", " items stay") .. " with you: marked as given.")
    end
    if name == PSEUDO_LABEL["disenchant"] or name == PSEUDO_LABEL["guild bank"] then -- handed over by hand
      for _, w in ipairs(won) do given(w, "manual") end
      return say(#won .. plural(#won, " item is", " items are") .. " marked as given to " .. name .. ": you hand " .. plural(#won, "it", "them") .. " over yourself.")
    end
    local unit = unitFor(name)
    if not unit then return say(name .. " is not in your group: there is nobody to trade with.") end
    trading().give(items, {
      unit = unit, label = name,
      onCompleted = function(left)
        local waiting = {}
        for _, w in ipairs(won) do waiting[#waiting + 1] = w end
        for _, item in ipairs(left) do
          for i, w in ipairs(waiting) do
            if w.item == item then
              table.remove(waiting, i)
              -- only while the item is still theirs: an award changed during the trade is left for the loot master to put right
              local now = current.item(w.n)
              if now and now.given then
                trace("given-already", w.n, nil) -- an earlier press for this player followed the same trade
              elseif now and now.winner and playerKey(now.winner) == playerKey(name) then
                given(w, "trade")
              else
                say("item " .. w.n .. " left in the trade with " .. name .. ", but it is not awarded to them any more: the awards log was not changed. Award it to " .. name .. " again if they keep it.")
              end
              break
            end
          end
        end
      end,
    })
  end

  -- What follows /im trade: the name of a player who won something; or stop; nothing lists who has won what.
  function self.tradeCommand(argument)
    argument = string.gsub(argument or "", "^%s+", "")
    argument = string.gsub(argument, "%s+$", "")
    if argument == "" then return self.owed() end
    local word = string.lower(string.match(argument, "^%S+"))
    if word == "stop" then return trading().stop() end
    if tonumber(word) then
      return say("items are traded to the player who won them. Award the item first: /im award " .. word .. " <name>, then /im trade <name>.")
    end
    self.trade(argument)
  end

  -- What follows /im award: an item number and a name; "clear" and an item number takes an award back; nothing lists the awards.
  function self.awardCommand(argument)
    argument = string.gsub(argument or "", "^%s+", "")
    argument = string.gsub(argument, "%s+$", "")
    if argument == "" then return self.owed() end
    local word, rest = string.match(argument, "^(%S*)%s*(.-)%s*$")
    if string.lower(word) == "clear" then
      local n = tonumber(string.match(rest, "%d+"))
      if not n then return say("use /im award clear <item number>") end
      return self.unaward(n)
    end
    local n = tonumber(word)
    if not n or rest == "" then
      return say("use /im award <item number> <name> (or disenchant, or guild bank), or /im award clear <item number>. /im award alone lists who has won what.")
    end
    self.award(n, rest)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- A raider: what is on offer, and the answer
  ---------------------------------------------------------------------------------------------------------------

  function self.offers()
    local open = offers.open()
    if #open == 0 then return say("nothing is on offer.") end
    for _, offer in ipairs(open) do
      say("item " .. offer.n .. " of " .. offer.count .. ": " .. itemText(offer.item) .. " - " .. math.floor(offers.remaining(offer)) .. " seconds left"
        .. (offer.myCode and (", you answered " .. Council.label(offer.myCode)) or ", no answer yet"))
    end
  end

  -- Answer item n of the latest offer (or of the session `sid`, which a window knows). note is cleaned by the wire code; a nil note
  -- keeps the item's note (the one written before the answer, or the one sent with the last answer). gear is for later (the items
  -- worn in the slot).
  function self.answer(n, code, note, sid)
    local target
    for _, offer in ipairs(offers.open()) do
      if offer.n == n and ((sid and offer.sid == sid) or (not sid and (not target or offer.sid == lastSid))) then target = offer end
    end
    if not target then
      say("item " .. tostring(n) .. " is not on offer (any more).")
      return false
    end
    if note == nil then note = target.draftNote or target.myNote or "" end
    local cleaned = Wire.cleanNote(note)
    local noteOnly = target.myCode == code and (target.myNote or "") ~= cleaned
    local offer, why = offers.answer(target.sid, n, code, cleaned)
    if not offer then
      say(why)
      return false
    end
    local board = boards[offer.sid]
    local chat = groupChat()
    if offer.mine then
      local ok, problem = false, "the session is over."
      if session then ok, problem = session.respond(n, SELF, code, cleaned) end
      if not ok then
        say(problem)
        return false
      end
      touched()
      -- the raiders' voting windows list the loot master's own answer too
      if board and board.voting and chat and not soloIds[offer.sid] then
        ensureOutbox().push(Wire.response(offer.sid, n, code, cleaned), chat)
      end
      fire("onVotes", offer.sid, n)
    elseif board and board.voting and chat then
      -- a session with a council: the answer goes to the loot master by whisper (whispers have no allowance, so it is on time however
      -- many items are answered at once), and a copy to the group chat for the voting windows
      ensureOutbox().push(Wire.response(offer.sid, n, code, cleaned), "WHISPER", offer.master)
      ensureOutbox().push(Wire.response(offer.sid, n, code, cleaned), chat)
      noteAnswer(offer.sid, n, myName(), code, cleaned)
      fire("onVotes", offer.sid, n)
    else
      ensureOutbox().push(Wire.response(offer.sid, n, code, cleaned), "WHISPER", offer.master)
    end
    offer.draftNote = nil
    if not offer.mine then keepOffers() end
    trace(noteOnly and "note" or "answer", n, code)
    if noteOnly then
      say("item " .. n .. ": note " .. (cleaned ~= "" and ("changed - " .. cleaned) or "taken out") .. (offer.mine and "" or " (sent)"))
    else
      say("item " .. n .. ": " .. Council.label(code) .. (cleaned ~= "" and (" - " .. cleaned) or "") .. (offer.mine and "" or " (sent)"))
    end
    fire("onOfferChanged", offer)
    return true
  end

  -- Write or change the note of item n of the session `sid` (the answer window's Note button). Once the item is answered, the answer
  -- goes again with the new note; before, the note waits for the answer. Returns true, or false when the item is not on offer.
  function self.setNote(sid, n, text)
    local offer = offers.get(sid, n)
    if not offer or offer.state == "closed" or offers.remaining(offer) <= 0 then
      say("item " .. tostring(n) .. " is not on offer (any more): the note was not changed.")
      return false
    end
    local cleaned = Wire.cleanNote(text)
    if offer.myCode then
      if cleaned == (offer.myNote or "") then return true end -- saved as it was: nothing to send
      return self.answer(n, offer.myCode, cleaned, sid)
    end
    offer.draftNote = cleaned ~= "" and cleaned or nil
    if not offer.mine then keepOffers() end
    fire("onOfferChanged", offer)
    return true
  end

  -- /im respond <n> <answer> [note]: without a note, the item's note stays as it is.
  function self.respond(argument)
    local n, word, note = string.match(argument or "", "^(%d+)%s+(%S+)%s*(.-)%s*$")
    if not n then return say("use /im respond <item number> <bis, up, os or pass> [note]") end
    local code = Council.codeOf(word)
    if not code then return say("answer with bis, up, os or pass.") end
    self.answer(tonumber(n), code, note ~= "" and note or nil)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- The council: votes
  ---------------------------------------------------------------------------------------------------------------

  -- The session the voting window and /im vote are about: ours while it runs, else the one offered last (ours, after it is over,
  -- unless another loot master has offered items since).
  local function votingSid()
    if session and session.state == "running" and boards[session.id] then return session.id end
    return lastSid
  end

  local function byClaim(a, b)
    local ra, rb = Council.response(a.code).rank, Council.response(b.code).rank
    if ra ~= rb then return ra < rb end
    if (a.roll or 0) ~= (b.roll or 0) then return (a.roll or 0) > (b.roll or 0) end
    if a.at ~= b.at then return a.at < b.at end
    return a.key < b.key
  end

  -- The candidates of item n of session `sid`, best claim first and earlier first: { { who, code, label, note, key }, ... }. Our own
  -- session's are its answers (the loot master's own named SELF); another's are the answers heard on the group chat.
  -- Since 0.0.38 each has its roll (roll) once the item is rolled; a raider the loot master rolled for whose answer this client never
  -- heard is a candidate too, with the answer the rolls told.
  local function candidatesOf(sid, n)
    local rows = {}
    if session and session.id == sid then
      for _, row in ipairs(session.rows(n)) do
        rows[#rows + 1] = { who = row.who, code = row.code, label = row.label, note = row.note, key = playerKey(realName(row.who)),
          roll = row.roll }
      end
      return rows
    end
    local board = boards[sid]
    local rolls = board and board.rolls and board.rolls[n] or {}
    local known = {}
    for key, answer in pairs(board and board.answers[n] or {}) do
      answer.roll = rolls[key] and rolls[key].roll or nil
      known[key] = true
      rows[#rows + 1] = answer
    end
    for key, rolled in pairs(rolls) do
      if not known[key] then
        rows[#rows + 1] = { who = rolled.who, key = key, code = rolled.code, label = Council.label(rolled.code), note = "", at = math.huge,
          roll = rolled.roll }
      end
    end
    table.sort(rows, byClaim)
    return rows
  end

  -- The row of the top roll among `rows` (in the order they show: best answer first, then the highest roll) gets topRoll = true.
  local function markTopRoll(rows)
    for _, row in ipairs(rows) do
      if row.roll then
        row.topRoll = true
        return rows
      end
    end
    return rows
  end

  -- The keys of the raiders who asked for item n of session `sid` with anything but Pass: the only ones whose votes count.
  eligibleOf = function(sid, n)
    local keys = {}
    for _, row in ipairs(candidatesOf(sid, n)) do
      if row.code ~= "p" and row.key then keys[row.key] = true end
    end
    return keys
  end

  -- The council members in the group now and online (outside a group, the loot master): the M of "N out of M have voted".
  local function councilPresent(sid)
    local board = boards[sid]
    if not board then return {} end
    if soloIds[sid] then return board.votes.council() end
    local present = {}
    for _, member in ipairs(groupMembers()) do
      local name = member.me and myName() or member.name
      if member.connected and board.votes.isCouncil(name) then present[#present + 1] = name end
    end
    return present
  end

  -- The winner of item n of session `sid` as far as this client knows, or nil.
  local function winnerOf(sid, n)
    if session and session.id == sid then
      local entry = session.item(n)
      return entry and entry.winner and realName(entry.winner) or nil
    end
    local board = boards[sid]
    return board and board.awards[n] or nil
  end

  -- Add the votes to rows of item n (rows with who and code; a row without a code is a raider who has not answered): votes (how
  -- many), voters (who, A to Z), mine (this player's vote is for them), leader (the most votes among those who did not pass; several
  -- on a tie) and canVote (this player may vote for them now).
  local function withVotes(sid, n, rows)
    local board = boards[sid]
    if not board then return rows end
    local tally = board.votes.tally(n)
    local eligible = {}
    for _, row in ipairs(rows) do
      if row.code and row.code ~= "p" then eligible[playerKey(realName(row.who))] = true end
    end
    local leaders = {}
    for _, key in ipairs((board.votes.leaders(n, eligible))) do leaders[key] = true end
    local me = myName()
    local myKey = playerKey(board.votes.voteOf(n, me))
    local open = board.voting and votingOpen(sid, n) and board.votes.isCouncil(me)
    for _, row in ipairs(rows) do
      local key = playerKey(realName(row.who))
      local slot = eligible[key] and tally[key] or nil -- a vote for a raider who passed stays on the board but does not count
      row.votes = slot and slot.count or 0
      row.voters = slot and slot.voters or {}
      row.mine = (eligible[key] and myKey ~= nil and myKey == key) or nil
      row.leader = leaders[key]
      row.canVote = (open and eligible[key]) or nil
    end
    return rows
  end

  -- Vote on item n (of session `sid`, or the one the voting window shows) for `target`, a raider who answered it with anything but
  -- Pass; a nil target takes the vote back, and so does `toggle` (the window's button) when the vote is for `target` already. One
  -- vote per item: a vote for somebody else moves it. Returns true, or false after saying why.
  function self.vote(n, target, sid, toggle)
    sid = sid or votingSid()
    local board = sid and boards[sid]
    if not board or not board.voting then
      say("there is no session with a council to vote in.")
      return false
    end
    local me = myName()
    if not board.votes.isCouncil(me) then
      say("only the council votes (" .. councilRank() .. " and higher, and the loot master).")
      return false
    end
    if not votingOpen(sid, n) then
      say("voting on item " .. tostring(n) .. " is over (the answer time ran out, or the item was awarded).")
      return false
    end
    local chosen
    if target ~= nil then
      local key = playerKey(realName(target))
      for _, row in ipairs(candidatesOf(sid, n)) do
        if row.key == key and row.code ~= "p" then chosen = realName(row.who) end
      end
      if not chosen then
        say(tostring(target) .. " has not asked for item " .. tostring(n) .. ": votes are for the raiders who answered it with anything but Pass.")
        return false
      end
      if toggle and playerKey(board.votes.voteOf(n, me)) == key then chosen = nil end
    end
    board.votes.vote(n, me, chosen)
    local chat = groupChat()
    if chat and not soloIds[sid] then
      -- the loot master counts the whisper (on time: whispers have no allowance); the copy on the group chat is for the voting windows
      local own = session ~= nil and session.id == sid
      if not own and board.master then ensureOutbox().push(Wire.vote(sid, n, chosen), "WHISPER", board.master) end
      ensureOutbox().push(Wire.vote(sid, n, chosen), chat)
    end
    if session ~= nil and session.id == sid then touched("votes") else keepOffers() end
    trace(chosen and "voted" or "unvoted", n, nil)
    say("item " .. n .. ": " .. (chosen and ("your vote is for " .. chosen .. ".") or "your vote is taken back."))
    fire("onVotes", sid, n)
    return true
  end

  -- /im vote <item> <name> or /im vote <item> clear.
  function self.voteCommand(argument)
    local n, rest = string.match(argument or "", "^%s*(%d+)%s*(.-)%s*$")
    if not n or rest == "" then
      return say("use /im vote <item number> <name>, or /im vote <item number> clear. /im votes opens the voting window.")
    end
    if string.lower(rest) == "clear" then return self.vote(tonumber(n), nil) end
    self.vote(tonumber(n), rest)
  end

  -- /im votes: the voting window, or a line when there is no session with a council.
  function self.openVoting()
    local sid = votingSid()
    if not (sid and boards[sid] and boards[sid].voting) then return say("there is no session with a council yet.") end
    fire("onVotingOpen", sid)
    if not self.hooks.onVotingOpen then
      for _, item in ipairs(self.votingModel().items) do
        say("item " .. item.n .. ": " .. item.voted .. " voted" .. (item.myVote and (", your vote is for " .. item.myVote) or "")
          .. (item.winner and (", awarded to " .. item.winner) or ""))
      end
    end
  end

  -- What the voting window shows (read only), for the session with a council that ours is or that was offered last:
  --   { sid, master ("you" for our own), practice, council (true: this player may vote), rank, councilSize (the council members in
  --     the group), state ("running" while the answer timer runs, "over", "none"), remaining (seconds, while it runs), items = { { n,
  --     item, name, quality, icon, winner, voted (council members in the group who voted), candidates (answers other than Pass),
  --     open (votes are taken), myVote } } }
  function self.votingModel()
    local sid = votingSid()
    local board = sid and boards[sid]
    local model = { items = {}, state = "none", rank = councilRank() }
    if not board or not board.voting then return model end
    local own = session ~= nil and session.id == sid
    model.sid, model.master, model.practice = sid, own and "you" or board.master, practiceIds[sid]
    model.council = board.votes.isCouncil(myName())
    local present = councilPresent(sid)
    model.councilSize = #present
    local list = {}
    if own then
      for _, entry in ipairs(session.items()) do list[#list + 1] = entry end
      if session.state == "running" then model.remaining = session.remaining() end
    else
      for _, offer in ipairs(offers.list()) do
        if offer.sid == sid then
          list[#list + 1] = offer
          if not board.ended then model.remaining = math.max(model.remaining or 0, offers.remaining(offer)) end
        end
      end
    end
    model.state = (model.remaining or 0) > 0 and "running" or "over"
    if model.state == "over" then model.remaining = nil end
    for _, entry in ipairs(list) do
      local eligible, candidates = eligibleOf(sid, entry.n), 0
      for _ in pairs(eligible) do candidates = candidates + 1 end
      local myVote = board.votes.voteOf(entry.n, myName())
      if myVote and not eligible[playerKey(myVote)] then myVote = nil end -- a vote for a raider who passed does not count
      model.items[#model.items + 1] = {
        n = entry.n, item = entry.item, name = entry.name or ("item " .. tostring(Council.itemId(entry.item))), quality = entry.quality or 1,
        icon = iconOf(entry.item), winner = winnerOf(sid, entry.n), voted = board.votes.voted(entry.n, present, eligible), candidates = candidates,
        open = votingOpen(sid, entry.n), myVote = myVote,
      }
    end
    return model
  end

  -- The rows of item n in the voting window: every candidate, best claim first (Pass last), with the class the group tells, the
  -- votes (withVotes above) and winner = true for the one it was awarded to.
  function self.votingRows(n)
    local sid = votingSid()
    if not (sid and boards[sid]) then return {} end
    local classes = {}
    for _, member in ipairs(groupMembers()) do
      local key = playerKey(member.me and myName() or member.name)
      if key then classes[key] = member.class end
    end
    local winnerKey = playerKey(winnerOf(sid, n))
    local rows = {}
    for _, row in ipairs(candidatesOf(sid, n)) do
      local who = realName(row.who)
      local key = playerKey(who)
      rows[#rows + 1] = {
        who = who, display = shownName(who), code = row.code, label = row.label, note = row.note, class = classes[key],
        winner = (winnerKey ~= nil and winnerKey == key) or nil, roll = row.roll,
      }
    end
    return markTopRoll(withVotes(sid, n, rows))
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Offers again: to the group after the loot master's /reload, to one raider whose addon came (back)
  ---------------------------------------------------------------------------------------------------------------

  -- The open offers of a session that came back go to the group again, once we are in it (a moment after a loading screen, so the
  -- roster settles first; after a boss fight, which blocks addon messages). Raiders' clients that answered before answer again.
  resendSoon = function(delay)
    if resendPlanned then return end
    resendPlanned = true
    C_Timer.After(delay or ANNOUNCE_DELAY, function()
      resendPlanned = false
      if not resendWanted then return end
      if not (session and session.id == resendWanted and session.state == "running") then
        resendWanted = nil
        return
      end
      if IsEncounterInProgress() then return resendSoon(ENCOUNTER_RETRY) end
      local chat = groupChat()
      if not chat or not registered then return end -- (the next roster event tries again)
      resendWanted = nil
      local left = session.remaining() or 0
      if left < 1 then return end
      -- (a raider whose addon was away meanwhile, a /reload of their own, did not get them: their announce still brings the whisper)
      pushOffers(session, chat)
      pushAwards(session, chat)
      trace("resend", session.count(), math.floor(left))
      say("the open offers went to the group again (" .. math.floor(left) .. " seconds left): raiders who answered before answer again by themselves.")
    end)
  end

  -- Our latest session when its offers are over (it ended, or its time ran out): the one whose end a raider who comes back is told.
  -- Nil while its offers are open, for a session started outside a group, and once a new session started.
  local function overSid()
    if session and session.state == "running" then
      if soloIds[session.id] or (session.remaining() or 0) >= 1 then return nil end
      return session.id
    end
    return lastOver
  end

  -- A raider's addon is here (an announce, or a hello that answers ours): a raider who joined the group late, or whose game reloaded or
  -- crashed. While our session runs, they get its council and its open offers by whisper, with the seconds left (at most once in
  -- RESEND_GAP seconds). Their client takes them as offers from the loot master and, if it answered before, sends that answer again.
  -- Once the session is over they get its end by whisper instead (as often): a client whose /reload brought back offers of the session
  -- after it ended, while it was away, closes them; any other client has none of its offers and changes nothing.
  offerAgainTo = function(sender)
    if not registered or isMe(sender) then return end
    local key = playerKey(sender)
    if not key or key == "" then return end
    local now = GetTime()
    local over = overSid()
    if over then
      if (endSentTo[key] and now - endSentTo[key] < RESEND_GAP) or not unitFor(sender) then return end
      endSentTo[key] = now
      ensureOutbox().push(Wire.finish(over), "WHISPER", sender)
      trace("late-end", nil, nil)
      return
    end
    if not (session and session.state == "running") or soloIds[session.id] or resendWanted then return end
    local left = session.remaining()
    if not left or left < 1 or not unitFor(sender) then return end
    if sentTo[key] and now - sentTo[key] < RESEND_GAP then return end
    sentTo[key] = now
    pushOffers(session, "WHISPER", sender)
    pushAwards(session, "WHISPER", sender)
    trace("late", session.count(), math.floor(left))
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Back after a /reload, a disconnect or a logout (self.restore, at login)
  ---------------------------------------------------------------------------------------------------------------

  local function isNumber(value)
    return type(value) == "number" and value == value and value > -math.huge and value < math.huge
  end

  -- Every text of the saved session is counted in characters, as the night reader counts them (core/Council.isText): a name, a note
  -- or a raid's name the addon took is never too long for its own file.
  local isText = Council.isText

  local function isName(value)
    return isText(value, 121) and (playerKey(value) or "") ~= ""
  end

  local function isSid(value)
    return type(value) == "string" and #value <= 12 and string.match(value, "^%w+$") ~= nil
  end

  -- A list of names checked and copied, or nil.
  local function cleanNames(list)
    if type(list) ~= "table" then return nil end
    local names = {}
    for i, name in ipairs(list) do
      if not isName(name) then return nil end
      names[i] = name
    end
    return names
  end

  -- Votes ({ { n, voter, target } }) checked and copied, or nil.
  local function cleanVotes(list, count)
    if type(list) ~= "table" then return nil end
    local votes = {}
    for i, vote in ipairs(list) do
      if type(vote) ~= "table" or not isNumber(vote.n) or vote.n < 1 or vote.n > count or vote.n % 1 ~= 0 or not isName(vote.voter)
        or not isName(vote.target) then
        return nil
      end
      votes[i] = { n = vote.n, voter = vote.voter, target = vote.target }
    end
    return votes
  end

  -- What a session is filed under (session.filed) checked and copied: { value } (value nil: none), or nil when it does not read.
  local function cleanFiled(filed)
    if filed == nil then return {} end
    if type(filed) ~= "table" then return nil end
    -- (the name Custom or a rename gave the session: up to 60 characters, as game/Exchange cuts it)
    if filed.label ~= nil and not isText(filed.label, 60) then return nil end
    if filed.how == "date" then
      if filed.why ~= "none" and filed.why ~= "chosen" then return nil end
      return { value = { how = "date", why = filed.why, label = filed.label } }
    end
    if filed.how ~= "night" then return nil end
    local copy = { how = "night" }
    for _, field in ipairs({ "night", "raid", "name", "date", "label" }) do
      -- (the night's and the raid's ids, the raid's name, up to 120 characters as the night reader takes it, and its date)
      if filed[field] ~= nil and not isText(filed[field], 200) then return nil end
      copy[field] = filed[field]
    end
    for _, field in ipairs({ "copied", "phase" }) do
      if filed[field] ~= nil and not isNumber(filed[field]) then return nil end
      copy[field] = filed[field]
    end
    return { value = copy }
  end

  -- "9:42 PM" for a server time, in the player's local time.
  local function clockText(at)
    local ok, t = pcall(date, "*t", math.floor(at))
    if ok and type(t) == "table" and ns.History and ns.History.timeText then return ns.History.timeText(t) end
    local okText, text = pcall(date, "%H:%M", math.floor(at))
    return okText and tostring(text) or "?"
  end

  -- The loot master's saved session, checked into fresh tables (nothing of the file is used before every field has been checked).
  -- Returns the parts, or nil and "old" (12 hours without a change) or "unreadable".
  local function readMaster(saved, now)
    if type(saved) ~= "table" then return nil, "unreadable" end
    if not isNumber(saved.savedAt) then return nil, "unreadable" end
    if now - saved.savedAt > KEEP_LIVE then return nil, "old" end
    if not isSid(saved.id) or (saved.state ~= "running" and saved.state ~= "closed") then return nil, "unreadable" end
    local timer = saved.timer
    if not (isNumber(timer) and timer >= Council.MIN_TIMER and timer <= Council.MAX_TIMER) then return nil, "unreadable" end
    if not isNumber(saved.startedAt) or not isNumber(saved.endsAt) then return nil, "unreadable" end
    if saved.practice ~= nil and saved.practice ~= true then return nil, "unreadable" end
    if saved.solo ~= nil and saved.solo ~= true then return nil, "unreadable" end
    local filed = cleanFiled(saved.filed)
    local items = Council.cleanItems(saved.items)
    local council = cleanNames(saved.council)
    local votes = items and cleanVotes(saved.votes, #items)
    if not (filed and items and council and votes) then return nil, "unreadable" end
    local roster = {}
    if type(saved.roster) ~= "table" then return nil, "unreadable" end
    for i, member in ipairs(saved.roster) do
      if type(member) ~= "table" or not isName(member.who) or (member.class ~= nil and type(member.class) ~= "string") then
        return nil, "unreadable"
      end
      roster[i] = { who = member.who, class = member.class }
    end
    local hellos = {}
    if type(saved.hellos) ~= "table" then return nil, "unreadable" end
    for key, hello in pairs(saved.hellos) do
      if type(key) ~= "string" or type(hello) ~= "table" or not isText(hello.version, 20)
        or (hello.class ~= nil and type(hello.class) ~= "string") or not isName(hello.who) then
        return nil, "unreadable"
      end
      hellos[key] = { who = hello.who, version = hello.version, class = hello.class }
    end
    if saved.exchange ~= nil and type(saved.exchange) ~= "table" then return nil, "unreadable" end
    return {
      id = saved.id, state = saved.state, timer = timer, startedAt = saved.startedAt, endsAt = saved.endsAt,
      practice = saved.practice, solo = saved.solo or saved.practice, filed = filed.value, items = items, council = council, votes = votes,
      roster = roster, hellos = hellos,
      exchange = saved.exchange, savedAt = saved.savedAt,
    }
  end

  -- The loot master's session back from `parts` (readMaster): the session, its board, who was asked, the hellos, the exchange's
  -- session and, while it runs, the loot master's own offers; its saved copy is the clean one from now on.
  local function bringBackMaster(parts, now)
    local localNow = GetTime()
    local deadline = localNow + (parts.endsAt - now)
    local current = Council.newSession({
      now = GetTime, id = parts.id, timer = parts.timer, items = parts.items,
      resume = { state = parts.state, startedAt = deadline - parts.timer },
    })
    current.filed = parts.filed
    session = current
    answersPrinted, resetWarnedAt = 0, nil
    practiceIds[current.id] = parts.practice
    soloIds[current.id] = parts.solo
    rosters[current.id] = parts.roster
    acks = parts.hellos
    local board = boardOf(current.id, true)
    board.voting, board.master, board.opened = true, myName(), true
    board.votes.setCouncil(parts.council)
    for _, vote in ipairs(parts.votes) do board.votes.vote(vote.n, vote.voter, vote.target) end
    lockedAwards = {}
    if context.exchange then
      if parts.exchange and context.exchange.restoreSession then
        local ok, done, why = pcall(context.exchange.restoreSession, current.id, parts.exchange)
        if not (ok and done) then
          local saved = store()
          saved.exchangeErrors = (saved.exchangeErrors or 0) + 1
          saved.lastExchangeError = string.sub(tostring(ok and why or done), 1, 120)
        end
      end
      -- What the exchange's part did not give (it is missing, does not read, or lacks an item) is found again in the awards log, by the
      -- session's id and the item numbers (among the awards made since its start). An awarded item whose award is still not known
      -- keeps it as it is: Award and take-back refuse it with a line, so it never gets a second award (see the top of the file).
      local found
      if context.exchange.rebuildSession then
        local ok, result = pcall(context.exchange.rebuildSession, current.id, parts.startedAt - 2)
        if ok and type(result) == "table" then found = result end
      end
      -- (a practice's awards are not for the Raid Desk, and one saved before 0.0.36 has none in the practice log: never locked)
      for _, entry in ipairs(current.items()) do
        if entry.winner and not parts.practice and not (found and found[entry.n]) then lockedAwards[current.id .. "/" .. entry.n] = true end
      end
      -- A practice the exchange knows nothing of (saved before 0.0.36): its next awards go to the practice log, never the awards log.
      if parts.practice then
        local okState, state = pcall(context.exchange.sessionState, current.id)
        if not (okState and state) then exchange("beginSession", current.id, true) end
      end
    end
    local left = current.remaining()
    if current.state == "running" then
      -- our own offers, as at the start: the loot master answers in the same answer window
      local myKey = ns.Names.key(SELF)
      for _, entry in ipairs(current.items()) do
        local offer = offers.receive(current.id, SELF, entry.n, current.count(), math.max(0, left), entry.item,
          { name = entry.name, quality = entry.quality })
        offer.mine = true
        local mine = current.item(entry.n).responses[myKey]
        if mine then offer.myCode, offer.myNote, offer.state = mine.code, mine.note, "answered" end
        if left <= 0 then offer.state = "closed" end
      end
      lastSid = current.id
      C_Timer.After(math.max(0, left) + Council.GRACE + 0.5, function()
        if session == current then finishSession("time is up") end
      end)
      if not parts.solo and left >= 1 then
        resendWanted = current.id
        if IsInGroup() then resendSoon() end
      end
    end
    if current.state == "closed" and not parts.solo then lastOver = current.id end
    keepMaster(current)
    -- (a restore is no change: the start, the end and the time of the last change stay the session's own, so the 12 hours go on)
    masterLive.startedAt, masterLive.endsAt = parts.startedAt, parts.endsAt
    masterLive.savedAt = math.min(parts.savedAt, now)
    return current
  end

  -- What the chat says when the loot master's session is back.
  local function backLine(current, startedAt, practice)
    local awarded = 0
    for _, entry in ipairs(current.items()) do
      if entry.winner then awarded = awarded + 1 end
    end
    local text = (practice and "your practice session of " or "your loot session of ") .. clockText(startedAt) .. " is back: "
      .. current.count() .. plural(current.count(), " item, ", " items, ") .. awarded .. " awarded, " .. current.pending() .. " to hand out"
    if current.state == "running" then
      text = text .. ", " .. math.floor(math.max(0, current.remaining() or 0)) .. " seconds left to answer"
    end
    return text .. "."
  end

  -- A raider's saved offers back: every session whose offers are not over, with its answers and notes and the voting window's state.
  -- Returns how many items are open and the loot master of the last one, or nil when nothing came back.
  local function bringBackOffers(saved, now)
    if type(saved) ~= "table" or type(saved.sessions) ~= "table" then return nil end
    local back, latest, longest, master = {}, nil, 0, nil
    for sid, data in pairs(saved.sessions) do
      local good = isSid(sid) and not ownSession(sid) and type(data) == "table" and isName(data.master) and type(data.offers) == "table"
      local list, open = {}, 0
      for _, o in ipairs(good and data.offers or {}) do
        if type(o) ~= "table" or not isNumber(o.n) or o.n < 1 or o.n > Council.MAX_ITEMS or o.n % 1 ~= 0 or not isNumber(o.count)
          or o.count < o.n or o.count > Council.MAX_ITEMS or not Council.isItem(o.item) or not isNumber(o.endsAt)
          or (o.name ~= nil and not isText(o.name, 255))
          or (o.quality ~= nil and not (isNumber(o.quality) and o.quality >= 0 and o.quality <= 5))
          or (o.myCode ~= nil and not Council.response(o.myCode))
          or (o.myNote ~= nil and not isText(o.myNote, 255))
          or (o.draftNote ~= nil and not isText(o.draftNote, 255)) then
          good = false
          break
        end
        local left = o.endsAt - now
        if o.state ~= "closed" and left > 0 then open = open + 1 end
        list[#list + 1] = { o = o, left = left }
      end
      local council, votes = {}, {}
      if good and data.council ~= nil then council = cleanNames(data.council) end
      if good and data.votes ~= nil then votes = cleanVotes(data.votes, Council.MAX_ITEMS) end
      if good and open > 0 and council and votes and not data.ended and offers.get(sid, list[1].o.n) == nil then
        for _, entry in ipairs(list) do
          local o, left = entry.o, entry.left
          local offer = offers.receive(sid, data.master, o.n, o.count, math.max(0, left), o.item, { name = o.name, quality = o.quality })
          offer.myCode, offer.myNote, offer.draftNote = o.myCode, o.myCode and (o.myNote or "") or nil, o.draftNote
          offer.state = (o.state == "closed" or left <= 0) and "closed" or (o.myCode and "answered" or "open")
          if offer.state ~= "closed" then longest = math.max(longest, left) end
        end
        greeted[sid] = true -- (the loot master has our hello already)
        if data.voting == true then
          local board = boardOf(sid, true)
          board.master, board.voting, board.opened = data.master, true, true
          board.votes.setCouncil(council)
          for _, vote in ipairs(votes) do board.votes.vote(vote.n, vote.voter, vote.target) end
          -- the answers heard (the voting window's candidates) and the awards
          for n, rows in pairs(type(data.answers) == "table" and data.answers or {}) do
            if isNumber(n) and n >= 1 and n <= Council.MAX_ITEMS and type(rows) == "table" then
              for key, row in pairs(rows) do
                if type(key) == "string" and type(row) == "table" and isName(row.who) and playerKey(row.who) == key
                  and Council.response(row.code) and isText(row.note, 255) and isNumber(row.at) then
                  board.answers[n] = board.answers[n] or {}
                  board.answers[n][key] = { who = row.who, key = key, code = row.code, label = Council.label(row.code), note = row.note, at = row.at }
                end
              end
            end
          end
          for n, winner in pairs(type(data.awards) == "table" and data.awards or {}) do
            if isNumber(n) and n >= 1 and n <= Council.MAX_ITEMS and isName(winner) then board.awards[n] = winner end
          end
        end
        back[sid] = open
        latest, master = sid, data.master
      end
    end
    if not latest then return nil end
    lastSid = back[saved.lastSid] and saved.lastSid or latest
    if lastSid ~= latest then master = masterOf(lastSid) end
    C_Timer.After(longest + 1, closeOffers)
    local count = 0
    for _, open in pairs(back) do count = count + open end
    return count, master, longest
  end

  -- This character's saved parts, taken out of db.live (they go back in as they are restored): the loot master's and the raider's, and
  -- the server time. Another layout is dropped with a line; other characters' parts wait for them, but not longer than 12 hours.
  local function takeSaved()
    local live = db.live
    if live == nil then return nil end
    local now = GetServerTime()
    if type(live) ~= "table" or live.schema ~= LIVE_SCHEMA or type(live.players) ~= "table" then
      db.live = nil
      say("a loot session saved by another build of the addon was dropped (its awards stay in the History).")
      return nil
    end
    local me = ownerKey()
    for key, entry in pairs(live.players) do
      if key ~= me then
        local last = 0
        for _, part in pairs(type(entry) == "table" and entry or {}) do
          if type(part) == "table" and isNumber(part.savedAt) then last = math.max(last, part.savedAt) end
        end
        if now - last > KEEP_LIVE then live.players[key] = nil end
      end
    end
    local mine = live.players[me]
    local savedMaster, savedRaider
    if type(mine) == "table" then savedMaster, savedRaider = mine.master, mine.raider end
    live.players[me] = nil
    tidy()
    return savedMaster, savedRaider, now
  end

  local function restoreFailed(problem)
    local saved = store()
    saved.errorCount = (saved.errorCount or 0) + 1
    saved.lastError = string.sub(tostring(problem), 1, 120)
  end

  -- The loot master's part: the session back (or the line that says why not).
  local function restoreMaster(saved, now)
    if session then return end -- (never over a session of this load)
    local parts, why = readMaster(saved, now)
    if not parts then
      if why == "old" then
        say("a loot session older than 12 hours was dropped (its awards stay in the History).")
      else
        say("your saved loot session could not be read and was dropped (its awards stay in the History).")
      end
      return
    end
    local current = bringBackMaster(parts, now)
    trace("restored", current.count(), current.state == "running" and math.floor(current.remaining() or 0) or nil)
    say(backLine(current, parts.startedAt, parts.practice))
    for _, offer in ipairs(offers.list()) do
      if offer.sid == current.id and offer.state ~= "closed" then fire("onOffer", offer) end
    end
    -- the main window on Loot session, when there is something to do there
    if current.state == "running" or current.pending() > 0 then fire("onOpen") else fire("onQueueChanged") end
  end

  -- The raider's part: the open offers back, with the answer window and the voting window.
  local function restoreOffers(saved, now)
    local count, master, longest = bringBackOffers(saved, now)
    if not count then return end
    keepOffers()
    trace("restored-offers", count, math.floor(longest))
    say("the items " .. tostring(master) .. " offers are back: " .. count .. plural(count, " item", " items") .. " open, "
      .. math.floor(longest) .. " seconds left to answer.")
    for _, offer in ipairs(offers.list()) do
      if offer.sid == lastSid and offer.state ~= "closed" then
        fire("onOffer", offer)
        break
      end
    end
    local board = boards[lastSid]
    if board and board.voting then fire("onVotingOpen", lastSid) end
  end

  -- Bring back what this character's saved sessions hold (at login, once). A saved session that does not read, is older than 12 hours
  -- or comes from another layout is dropped with a line in the chat, never an error: nothing here may reach the player mid-raid.
  function self.restore()
    if restoredOnce then return end
    restoredOnce = true
    local ok, savedMaster, savedRaider, now = pcall(takeSaved)
    if not ok then
      db.live = nil
      restoreFailed(savedMaster)
      return say("your saved loot session could not be read and was dropped (its awards stay in the History).")
    end
    if savedMaster ~= nil then
      local before = session
      local okMaster, problem = pcall(restoreMaster, savedMaster, now)
      if not okMaster then
        -- never half kept: the session goes, and so do its offers
        if session and session ~= before then offers.endSession(session.id) end
        session, resendWanted = before, nil
        dropMaster()
        restoreFailed(problem)
        say("your saved loot session could not be read and was dropped (its awards stay in the History).")
      end
    end
    if savedRaider ~= nil then
      local okRaider, problem = pcall(restoreOffers, savedRaider, now)
      if not okRaider then
        local mine = liveOf(false)
        if mine then mine.raider = nil end
        tidy()
        restoreFailed(problem)
        say("your saved offers could not be read and were dropped.")
      end
    end
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Commands
  ---------------------------------------------------------------------------------------------------------------

  -- The "Decided by" setting (the boxes of the Loot session tab, or typed): "council", "roll" or "other" (any case). Nothing says
  -- what it is now. A new value is kept for every award from now on, until it is changed.
  function self.decide(text)
    local word = string.lower(string.match(text or "", "^%s*(%a*)") or "")
    if word == "" then
      return say("awards are recorded as decided by " .. DECISION_LABEL[decision()] .. ". /im session decided council, roll or other"
        .. " changes it.")
    end
    if not DECISION_LABEL[word] then return say("decided takes council, roll or other.") end
    if type(db.settings) ~= "table" then db.settings = {} end
    db.settings.decision = word
    say("awards from now on are recorded as decided by " .. DECISION_LABEL[word] .. ". It stays until you change it.")
    if word == "roll" and session and session.state == "closed" then rollItems(session) end
    fire("onQueueChanged")
  end

  -- Quick Session Mode, for Settings: { choice, label } or nil when it is off.
  function self.quickModel() return quickSession() end

  -- Reset in Settings (or /im session quick reset): the next Start that asks shows its question again.
  function self.resetQuick()
    local was = quickSession()
    if type(db.settings) == "table" then db.settings.quickSession = nil end
    say(was and "Quick Session Mode is reset." or "Quick Session Mode is off.")
    fire("onQuickChanged")
  end

  -- The game logged the player in (PLAYER_ENTERING_WORLD): a login clears Quick Session Mode, a /reload keeps it. The kind is kept in
  -- the timeline, so a result file shows the game told it.
  function self.entered(initialLogin, reloading)
    trace("entered", nil, initialLogin and "login" or (reloading and "reload" or "other"))
    if initialLogin and type(db.settings) == "table" and db.settings.quickSession ~= nil then
      db.settings.quickSession = nil
      fire("onQuickChanged")
    end
  end

  local QUICK_TEXT = { night = "the night's raid", practice = "Practice" }
  function self.quickCommand(text)
    local word = string.lower(string.match(text or "", "^%s*(%a*)") or "")
    if word == "reset" or word == "off" then return self.resetQuick() end
    local quick = quickSession()
    if not quick then return say("Quick Session Mode is off.") end
    say("Quick Session Mode files every session under " .. (quick.choice == "date" and ("Custom, " .. (quick.label or "the date"))
      or QUICK_TEXT[quick.choice]) .. ". /im session quick reset clears it.")
  end

  function self.status()
    local text
    if session and session.state == "running" then
      text = "running, " .. math.floor(session.remaining() or 0) .. " seconds left"
    elseif session and session.state == "building" then
      text = session.count() .. plural(session.count(), " item", " items") .. " queued"
    else
      text = "no session"
    end
    say(text .. ". Commands: add [item], bags, bag <numbers>, list, remove <n>, start [seconds] [raid, custom <name> or practice], results [n], end, new, decided [council, roll or other], quick [reset]. Then /im award <n> <name> and /im trade <name>. Raiders: /im offers, /im respond <n> <bis, up, os or pass> [note].")
  end

  -- What follows /im session.
  function self.command(argument)
    argument = string.gsub(argument or "", "^%s+", "")
    local word, rest = string.match(argument, "^(%S*)%s*(.-)%s*$")
    word = string.lower(word or "")
    if word == "add" then
      self.add(rest)
    elseif word == "bags" then
      self.bags(rest)
    elseif word == "bag" then
      self.bag(rest)
    elseif word == "list" then
      self.list()
    elseif word == "remove" then
      self.remove(rest)
    elseif word == "start" then
      self.start(rest)
    elseif word == "results" then
      self.results(rest)
    elseif word == "end" or word == "stop" then
      self.finish()
    elseif word == "new" then
      self.reset()
    elseif word == "status" then
      self.status()
    elseif word == "decided" or word == "decide" then
      self.decide(rest)
    elseif word == "quick" then
      self.quickCommand(rest)
    elseif word == "" or word == "window" or word == "open" then
      fire("onOpen") -- the window of the loot master (the main file opens it)
      if not self.hooks.onOpen then self.status() end
    else
      self.status()
    end
  end

  ---------------------------------------------------------------------------------------------------------------
  -- What the windows show (read only; the windows keep no state of their own about the session)
  ---------------------------------------------------------------------------------------------------------------

  local function countOf(map)
    local total = 0
    for _ in pairs(map) do total = total + 1 end
    return total
  end

  -- The loot master's window: the queue or the running session. state is "none", "building", "running" or "closed".
  -- The source text of an item, or nil. A failing lookup never reaches the window.
  local function sourceText(item)
    if not sourceOf then return nil end
    local ok, text = pcall(sourceOf, Council.itemId(item))
    if ok and type(text) == "string" and text ~= "" then return text end
    return nil
  end

  -- Who the session asked, and everybody who answered although they were not asked (a name the roster spelled differently): the
  -- number the windows count responses against.
  local function askedCount()
    local keys, total = {}, 0
    for _, member in ipairs(rosters[session.id] or {}) do
      local key = playerKey(member.who)
      if key and not keys[key] then
        keys[key] = true
        total = total + 1
      end
    end
    for _, entry in ipairs(session.items()) do
      for _, row in ipairs(session.rows(entry.n)) do
        local key = playerKey(row.who)
        if key and not keys[key] then
          keys[key] = true
          total = total + 1
        end
      end
    end
    return total
  end

  -- The line that says what the session's awards are filed under (Exchange.filedParts: { before, name, after }), and whether it is a
  -- warning (before the start: Start will ask). Before the start, what a session started now would be filed under; after it, the
  -- session's own choice. Nil for a practice, without an exchange, or for a session that could not ask it.
  local function filedLine()
    local practice
    if session and session.state ~= "building" then
      practice = practiceIds[session.id]
      if not practice and not session.filed then return nil end
    else
      practice = groupChat() == nil
    end
    if practice then return nil, false end -- (a practice files nothing, and says nothing about it)
    if not ns.Game.Exchange or not context.exchange then return nil end
    local ok, parts, warn = pcall(function()
      if session and session.state ~= "building" then return context.exchange.filedParts(session.filed) end
      local filing = context.exchange.filing()
      return context.exchange.filedParts(context.exchange.fileUnder("night")), filing.ask
    end)
    if ok and parts then return parts, warn or false end
  end

  function self.masterModel()
    local model = {
      state = session and session.state or "none", timer = session and session.timer or Council.DEFAULT_TIMER, items = {},
      hellos = countOf(acks), group = GetNumGroupMembers(),
    }
    model.filed, model.filedWarn = filedLine()
    model.decision = decision()
    if session then
      for _, entry in ipairs(session.items()) do
        model.items[#model.items + 1] = {
          n = entry.n, item = entry.item, name = entry.name or ("item " .. tostring(Council.itemId(entry.item))), quality = entry.quality or 1,
          icon = iconOf(entry.item), counts = session.counts(entry.n), winner = entry.winner, given = entry.given,
          source = sourceText(entry.item),
        }
      end
      model.remaining = session.remaining()
      model.responders = session.responders()
      model.pending = session.pending()
      model.notice = resetNotice()
      model.practice = practiceIds[session.id]
      if session.state ~= "building" then
        local asked = askedCount()
        model.answers = session.answers()
        model.expected = asked * session.count()
        for _, item in ipairs(model.items) do item.asked = asked end
        -- the votes: how many of the council in the group voted on each item, and whether votes are still taken
        local board = boards[session.id]
        if board then
          local present = councilPresent(session.id)
          model.councilSize = #present
          for _, item in ipairs(model.items) do
            item.voted = board.votes.voted(item.n, present, eligibleOf(session.id, item.n))
            item.votingOpen = votingOpen(session.id, item.n)
          end
        end
      end
    end
    return model
  end

  -- The answers to one item, best claim first: { { who, code, label, note, class, winner, given, missing }, ... }. After them, every
  -- raider the session asked who has not answered it: label "Waiting" while it runs, "No response" after, missing = true. The
  -- winner of the item has winner = true (and given = true once the trade went through); a winner who was not asked and did not
  -- answer gets a row of their own.
  function self.rowsModel(n)
    local rows = {}
    if session then
      local entry = session.item(n)
      local winnerKey = entry and entry.winner and playerKey(entry.winner) or nil
      local found = false
      local roster = rosters[session.id] or {}
      local classes, done = {}, {}
      for _, member in ipairs(roster) do
        local key = playerKey(member.who)
        if key then classes[key] = member.class end
      end
      for _, row in ipairs(session.rows(n)) do
        local ack = acks[row.key]
        local key = playerKey(row.who)
        local isWinner = winnerKey ~= nil and key == winnerKey
        found = found or isWinner
        if key then done[key] = true end
        rows[#rows + 1] = {
          who = row.who, code = row.code, label = row.label, note = row.note, class = (ack and ack.class) or (key and classes[key]),
          winner = isWinner or nil, given = (isWinner and entry.given) or nil, roll = row.roll,
        }
      end
      local label = session.state == "running" and "Waiting" or "No response"
      for _, member in ipairs(roster) do
        local key = playerKey(member.who)
        if key and not done[key] then
          done[key] = true
          local isWinner = winnerKey ~= nil and key == winnerKey
          found = found or isWinner
          local ack = acks[ns.Names.key(member.who)]
          rows[#rows + 1] = {
            who = member.who, label = label, note = "", class = member.class or (ack and ack.class), missing = true,
            winner = isWinner or nil, given = (isWinner and entry.given) or nil,
          }
        end
      end
      if winnerKey and not found then
        if PSEUDO_LABEL[ns.Names.key(entry.winner) or ""] then
          -- Disenchant or Guild bank: nobody was asked, so it is no missing answer
          rows[#rows + 1] = { who = entry.winner, label = "Awarded", note = "", winner = true, given = entry.given }
        else
          local ack = acks[ns.Names.key(entry.winner)]
          rows[#rows + 1] = { who = entry.winner, label = label, note = "", class = ack and ack.class, winner = true, given = entry.given, missing = true }
        end
      end
      markTopRoll(withVotes(session.id, n, rows))
      for _, row in ipairs(rows) do row.display = shownName(row.who) end
    end
    return rows
  end

  -- The raider's frame: the items of the latest session on offer, each with its time left and the answer given.
  function self.offerModel()
    local model = { rows = {} }
    for _, offer in ipairs(offers.list()) do
      if offer.sid == lastSid then
        model.master = offer.mine and "you" or offer.master
        model.rows[#model.rows + 1] = {
          sid = offer.sid, n = offer.n, count = offer.count, item = offer.item,
          name = offer.name or ("item " .. tostring(Council.itemId(offer.item))), quality = offer.quality or 1, icon = iconOf(offer.item),
          remaining = math.floor(offers.remaining(offer)), state = offer.state, myCode = offer.myCode, myNote = offer.myNote,
          myLabel = offer.myCode and Council.label(offer.myCode) or nil,
          note = offer.draftNote or (offer.myNote ~= "" and offer.myNote) or nil, -- what the Note button edits
        }
      end
    end
    return model
  end

  -- Is a loot session running? (The import window refuses a new night then.)
  function self.sessionOpen() return session ~= nil and session.state == "running" end

  function self.openOffers() return #offers.open() end
  function self.trader() return trading() end
  function self.session() return session end
  function self.offerList() return offers end
  function self.outbox() return outbox end
  function self.frame() return frame end
  return self
end
