-- Intrepid Manager: the priority sync (ADDON-004 as proposed, step B). The guild's loot priorities reach every addon in the guild from
-- the copy one loot master pasted: each addon says on the guild channel which copy of the night it holds; one that holds an older
-- copy, or none, asks a holder whose guild rank is Officer Alt or higher for theirs by whisper, and imports it as a paste would be
-- (ns.Night.read, then the night's merge, core/Night.lua). Nobody types anything. Members who were offline catch up at their next
-- login from any officer online.
--
-- Messages (prefix PrioSync.PREFIX, fields joined by "~"; an older build has not registered the prefix and never sees them):
--   H~1~<id>~<at>                    on GUILD: "I hold copy <id>, made by the Raid Desk at <at>" ("H~1~~" holds none, or only a copy
--                                    with no text to pass on: one imported by a build before 0.0.41). Sent 20 to 60 s after login,
--                                    3 s after every import, by an officer in answer to a hello with an older copy or none (2 to 8 s
--                                    later, unless another officer said the same copy or a newer one meanwhile), and by an addon
--                                    that heard an officer hold a newer copy but did not get it (see watch below); at most once every
--                                    PrioSync.HELLO_GAP seconds (an officer's answer that falls inside the gap waits for its end).
--   W~1~<id>                         by whisper to an officer who said they hold a newer copy: "send me copy <id>".
--   D~1~<id>~<seq>~<total>~<part>    by whisper: part <seq> of <total> of the copy's text (the night string as it was pasted),
--                                    PrioSync.PART characters each, PrioSync.RATE a second. A boss fight pauses it.
-- The copy passed on is the newest one pasted, whole, not the merged night: right only while every copy covers the whole phase, as
-- Copy for addon makes them today (docs/spec/exchange-v0.md, section 5.3).
-- A copy is newer when its `at` is later. It is fetched only from a sender the game says is of Officer Alt or higher (the sender's
-- name comes from the server: nobody can send as someone else, but the copy has no signature); a copy is checked whole (checksum and
-- content, as a paste) before it is imported. While a loot session is open the import waits, and is tried again every
-- PrioSync.RETRY seconds, unless the player pasted a newer copy meanwhile. A copy dated in the future (made on a computer whose clock
-- is ahead) is neither passed on nor taken (Night.ahead): it would beat every copy made until then. Who may receive a copy follows core/PriorityView.AUDIENCE: with "officers" an officer's addon sends
-- copies to officers only (and a lower rank's addon neither asks nor is answered); with "notes-officers" a guildmate below Officer
-- Alt gets the copy written again without the council notes (ns.Night.write), so they never reach that addon. An officer's addon
-- sends only to names on the guild roster, sends one guildmate the same copy whole at most once every PrioSync.ASK_AGAIN seconds,
-- and queues at most PrioSync.MAX_SENDS guildmates, sending to one after the other (one who says meanwhile that they hold the copy
-- leaves the queue). An addon that asked and waits its turn takes the copy when it comes, even after it gave up waiting. An ask that
-- brought nothing is made again at once the first time, then after a wait that doubles from PrioSync.ASK_AGAIN up to
-- PrioSync.MAX_WAIT.
--
--   local sync = ns.Net.PrioSync.new({
--     held = function() return { id, at, text, importedAt } or nil end, -- the copy the addon holds now (db.night)
--     import = function(text, result) return { ok, message } end, -- what Import does with a copy that read (result: Night.read's)
--     officer = function(name) return true, false or nil end,    -- the sender's guild rank is Officer Alt or higher (nil: unknown,
--                                                                 -- or not on the guild roster)
--     out = print,                                                -- one line in the chat when a copy came in
--   })
--   sync.listen()                -- once, at load
--   sync.imported()              -- the loot master imported a copy: tell the guild
--   sync.status()                -- lines for /im sync

local _, ns = ...

local PrioSync = {}
ns.Net = ns.Net or {}
ns.Net.PrioSync = PrioSync

PrioSync.PREFIX = "IMPrio1"
PrioSync.VERSION = "1"
PrioSync.PART = 200 -- characters of the copy in one message (the header takes up to about 90 of the 255)
PrioSync.RATE = 5 -- messages a second while sending a copy
PrioSync.HELLO_GAP = 30 -- seconds between two hellos of this client
PrioSync.LOGIN_DELAY = { 20, 60 } -- seconds after login before the first hello
PrioSync.ANSWER_DELAY = { 2, 8 } -- seconds before an officer answers a hello with an older copy
PrioSync.STALL = 30 -- seconds without a part before a copy coming in is given up
PrioSync.ASK_AGAIN = 120 -- seconds before the same copy is asked for again, or sent whole again to the same guildmate
PrioSync.MAX_WAIT = 960 -- the longest wait before a copy that never came is asked for again
PrioSync.RETRY = 30 -- seconds between tries of an import that waits for the loot session to end
PrioSync.MAX_SENDS = 40 -- guildmates queued to be sent a copy at one time (a raid), each in turn
PrioSync.MAX_TEXT = 120000 -- the longest copy taken in (the Raid Desk makes at most 100,000 characters)
PrioSync.RANK_CACHE = 30 -- seconds this client's own guild rank is kept before the roster is read again

local SUCCESS = 0

local function split(text)
  local fields = {}
  for field in string.gmatch(text .. "~", "([^~]*)~") do fields[#fields + 1] = field end
  return fields
end

local function keyOf(name)
  if type(name) ~= "string" then return nil end
  local base = string.match(name, "^([^%-]*)") or name
  if ns.Names and ns.Names.key then return ns.Names.key(base) end
  return string.lower(base)
end

-- Whether the copy held was dated in the future when it was pasted: the clock of the computer that made it was ahead (Night.ahead).
local function misdated(copy) return ns.Night.ahead(copy.at, copy.importedAt) end

-- Whether a copy can be passed on: one imported by a build before 0.0.41 has no text, and a misdated one would count as newer than
-- every copy made until its time comes.
local function sendable(copy)
  return copy ~= nil and type(copy.text) == "string" and copy.text ~= "" and not misdated(copy)
end

-- Whether a copy made at `at` is worth fetching at server time `today` for an addon that holds `mine`: newer (a misdated one of ours
-- counts from when it was pasted), or the same one when ours has no text. Never one dated in the future.
local function wanted(at, mine, today)
  if type(at) ~= "number" or ns.Night.ahead(at, today) then return false end
  if not mine then return true end
  if misdated(mine) then return at > mine.importedAt end
  return at > mine.at or (at == mine.at and not sendable(mine))
end

-- The wait before the n-th try again: PrioSync.ASK_AGAIN, doubling each time, at most PrioSync.MAX_WAIT.
local function backoff(n) return math.min(PrioSync.ASK_AGAIN * 2 ^ (n - 1), PrioSync.MAX_WAIT) end

function PrioSync.new(context)
  local now = context.now or GetTime
  local serverTime = context.serverTime or function() return GetServerTime() end
  local after = context.after or function(seconds, fn) C_Timer.After(seconds, fn) end
  local random = context.random or math.random
  local out = context.out or print
  local read = context.read or function(text) return ns.Night.read(text) end
  local self = {}

  local frame
  local registered = false
  local lastHello -- when this client last said hello
  local answerGeneration = 0 -- raised when a planned answer is no longer needed
  local outgoing = {} -- { { to, id, text, total, seq, last } }: copies being sent, the first one now (last: when a part went out)
  local sending = false
  local served = {} -- key -> { id, at }: the copy last sent whole to each guildmate, and when
  local plain -- { id, source, text }: the copy held, written again without its council notes (once per copy)
  local incoming -- { id, at, from, total, parts, got, last }: the copy coming in (one at a time)
  local asked = {} -- id -> { from, at, next, misses }: who was last asked for it, when it may be asked for again, asks that got nothing
  local nudge = { next = nil, count = 0 } -- the hellos said because an officer holds a copy that never came (see watch)
  local waiting -- { text, result, from }: a copy that read and waits for the loot session to end
  local heard = {} -- key -> { name, id, at, t, officer }: what each guildmate said they hold, and whether they are an officer
  local stats = { hellos = 0, asks = 0, served = 0, received = 0, refused = 0, sendErrors = 0 }

  local function me()
    if context.me then return context.me() end
    local ok, name = pcall(GetUnitName, "player", true)
    return ok and name or nil
  end

  local function isMe(name) return keyOf(name) ~= nil and keyOf(name) == keyOf(me()) end

  -- The copy this addon holds (its text may be missing: see sendable).
  local function held()
    local copy = context.held and context.held() or nil
    if type(copy) ~= "table" or type(copy.id) ~= "string" or type(copy.at) ~= "number" then return nil end
    return copy
  end

  local function send(text, chat, target)
    if not registered then return false end
    local sender = context.send or function(...) return C_ChatInfo.SendAddonMessage(...) end
    local ok, result = pcall(sender, PrioSync.PREFIX, text, chat, target)
    if ok and (result == nil or result == true or result == SUCCESS) then return true end
    stats.sendErrors = stats.sendErrors + 1
    return false, ok and result or "error"
  end

  local function encounter()
    if context.encounter then return context.encounter() end
    return IsEncounterInProgress ~= nil and IsEncounterInProgress() == true
  end

  local function inGuild()
    if context.inGuild then return context.inGuild() end
    return IsInGuild ~= nil and IsInGuild() == true
  end

  local function officer(name)
    if context.officer then return context.officer(name) end
    return nil
  end

  -- Whether this player is of Officer Alt or higher, kept PrioSync.RANK_CACHE seconds (each look reads the whole guild roster).
  local myRank, myRankAt
  local function amOfficer()
    if myRankAt == nil or now() - myRankAt >= PrioSync.RANK_CACHE then
      myRank, myRankAt = officer(me()) == true, now()
    end
    return myRank
  end

  -- What a guildmate of this rank (officer(name)'s answer) may be sent (core/PriorityView.AUDIENCE): { see, notes }.
  local function access(rank)
    local View = ns.PriorityView
    if not View then return { see = true, notes = true } end
    return View.access(rank == true)
  end

  -- Whether `name` may be sent the copy at all; the guild roster is read only when the audience depends on the rank.
  local function maySee(name)
    if access(false).see then return true end
    return access(officer(name)).see
  end

  -- Whether this addon may have the priorities: with the audience "officers", a lower rank neither asks nor nudges.
  local function canSee() return access(amOfficer()).see end

  -- The copy's text without its council notes, or nil when it does not read or cannot be written again.
  local function withoutNotes(copy)
    if plain and plain.id == copy.id and plain.source == copy.text then return plain.text end
    local result = read(copy.text)
    if type(result) ~= "table" or not result.ok then return nil end
    local ok, written = pcall(ns.Night.write, result, { notes = false })
    if not ok or type(written) ~= "string" then return nil end
    plain = { id = copy.id, source = copy.text, text = written }
    return written
  end

  local function between(range) return range[1] + (range[2] - range[1]) * random() end

  ---------------------------------------------------------------------------------------------------------------
  -- Hello
  ---------------------------------------------------------------------------------------------------------------

  local helloLater = false -- a hello waits for a boss fight to end
  function self.hello()
    if not inGuild() then return false end
    if lastHello and now() - lastHello < PrioSync.HELLO_GAP then return false end
    if encounter() then
      -- (the game refuses every send during a boss fight: say it afterwards)
      if not helloLater then
        helloLater = true
        after(5, function()
          helloLater = false
          self.hello()
        end)
      end
      return false
    end
    -- (a copy with no text is never advertised: nobody could be sent it)
    local copy = held()
    if not sendable(copy) then copy = nil end
    local text = "H~" .. PrioSync.VERSION .. "~" .. (copy and copy.id or "") .. "~" .. (copy and string.format("%.0f", copy.at) or "")
    if send(text, "GUILD") then
      lastHello = now()
      stats.hellos = stats.hellos + 1
      answerGeneration = answerGeneration + 1 -- (said it: a planned answer is not needed)
      return true
    end
    return false
  end

  -- The loot master imported a copy (or one came in): tell the guild a moment later.
  function self.imported()
    lastHello = nil
    nudge.count, nudge.next = 0, nil
    after(3, function() self.hello() end)
  end

  -- An officer's planned answer: said when no other officer said the copy meanwhile; inside this client's hello gap it waits for
  -- the gap's end rather than being lost.
  local function answer(planned)
    if answerGeneration ~= planned then return end
    local wait = lastHello and PrioSync.HELLO_GAP - (now() - lastHello) or 0
    if wait > 0 then
      after(wait + 0.1, function() answer(planned) end)
      return
    end
    self.hello()
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Receiving a copy
  ---------------------------------------------------------------------------------------------------------------

  local retrying = false -- one retry at a time, whatever came in meanwhile
  local function tryImport()
    if not waiting then return end
    if not wanted(waiting.result.model.at, held(), serverTime()) then
      waiting = nil -- (the player pasted a newer one meanwhile)
      return
    end
    local result = context.import and context.import(waiting.text, waiting.result) or { ok = false }
    if result and result.ok then
      local from = waiting.from
      waiting = nil
      stats.received = stats.received + 1
      out("Priorities updated from " .. tostring(from) .. "'s addon. " .. tostring(result.message or ""))
      self.imported()
    elseif not retrying then
      retrying = true
      after(PrioSync.RETRY, function()
        retrying = false
        tryImport()
      end)
    end
  end

  local function complete(copy)
    incoming = nil
    local text = table.concat(copy.parts)
    local result = read(text)
    if type(result) ~= "table" or not result.ok or type(result.model) ~= "table" or result.model.id ~= copy.id
      or result.model.at ~= copy.at then
      stats.refused = stats.refused + 1
      return
    end
    if not wanted(result.model.at, held(), serverTime()) then return end -- (another came in first)
    waiting = { text = text, result = result, from = copy.from }
    tryImport()
  end

  local function onPart(fields, sender)
    local id, seq, total, part = fields[3], tonumber(fields[4]), tonumber(fields[5]), fields[6]
    if not (incoming and incoming.id == id and keyOf(incoming.from) == keyOf(sender)) then return end
    if not (seq and total and part) or total ~= incoming.total or seq < 1 or seq > total then return end
    if incoming.parts[seq] == nil then
      incoming.parts[seq] = part
      incoming.got = incoming.got + 1
    end
    incoming.last = now()
    nudge.count, nudge.next = 0, nil -- (the officer sends: the sync works)
    if incoming.got == incoming.total then complete(incoming) end
  end

  -- Ask `name` for copy `id` (made at `at`), unless a copy is already coming in or that copy may not be asked for yet.
  local function ask(name, id, at)
    if incoming and now() - incoming.last < PrioSync.STALL then return end
    local before = asked[id]
    if before and before.next and now() < before.next then return end
    if send("W~" .. PrioSync.VERSION .. "~" .. id, "WHISPER", name) then
      asked[id] = { from = name, at = at, next = now() + PrioSync.ASK_AGAIN, misses = before and before.misses or 0 }
      stats.asks = stats.asks + 1
      incoming = { id = id, at = at, from = name, parts = {}, got = 0, last = now() }
    end
  end

  -- The first part of a copy asked for earlier, from the one asked, while nothing is coming in: the officer had others to send first
  -- (this addon gave up waiting), so it is taken after all.
  local function resume(id, seq, sender)
    if incoming or seq ~= 1 then return end
    local before = asked[id]
    if not (before and keyOf(before.from) == keyOf(sender) and wanted(before.at, held(), serverTime())) then return end
    if waiting and waiting.result.model.at >= before.at then return end
    incoming = { id = id, at = before.at, from = sender, parts = {}, got = 0, last = now() }
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Sending a copy
  ---------------------------------------------------------------------------------------------------------------

  local function pump()
    local current = outgoing[1]
    if not current then
      sending = false
      return
    end
    if encounter() then
      after(3, pump)
      return
    end
    local first = (current.seq - 1) * current.size + 1
    local part = string.sub(current.text, first, first + current.size - 1)
    local text = "D~" .. PrioSync.VERSION .. "~" .. current.id .. "~" .. current.seq .. "~" .. current.total .. "~" .. part
    if send(text, "WHISPER", current.to) then
      current.seq = current.seq + 1
      current.tries = 0
      current.last = now()
      if current.seq > current.total then
        table.remove(outgoing, 1)
        stats.served = stats.served + 1
        served[keyOf(current.to)] = { id = current.id, at = now() }
      end
    else
      current.tries = (current.tries or 0) + 1
      if current.tries > 20 then table.remove(outgoing, 1) end -- (offline, or the game will not take it)
    end
    after(1 / PrioSync.RATE, pump)
  end

  local function serve(name, id)
    -- (the cheap checks first: the rank looks read the whole guild roster)
    local copy = held()
    if not (sendable(copy) and copy.id == id) then return end
    local key = keyOf(name)
    if not key or key == "" then return end
    for _, entry in ipairs(outgoing) do
      if keyOf(entry.to) == key then
        -- asked again: it starts over only when nothing went to them for a while (they gave up on it); while parts flow, or
        -- while it waits its turn, the ask changes nothing
        if entry.id == id and entry.last and now() - entry.last >= PrioSync.STALL then entry.seq = 1 end
        return
      end
    end
    local done = served[key]
    if done and done.id == id and now() - done.at < PrioSync.ASK_AGAIN then return end -- (sent whole a moment ago)
    if #outgoing >= PrioSync.MAX_SENDS then return end
    if not amOfficer() then return end -- (only an officer's copy is taken: nobody else sends)
    local rank = officer(name)
    if rank == nil then return end -- (not on the guild roster: nobody outside the guild is sent the copy)
    local allowed = access(rank)
    if not allowed.see then return end
    local text = copy.text
    if not allowed.notes then
      text = withoutNotes(copy)
      if not text then return end
    end
    -- (255 characters a message: the header has the id and two numbers of at most 4 digits)
    local size = math.min(PrioSync.PART, 255 - 16 - #id)
    outgoing[#outgoing + 1] = { to = name, id = id, text = text, size = size, total = math.ceil(#text / size), seq = 1 }
    if not sending then
      sending = true
      pump()
    end
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Messages
  ---------------------------------------------------------------------------------------------------------------

  local function onHello(fields, sender)
    local id, at = fields[3], tonumber(fields[4])
    if id == "" or at == nil then id, at = nil, nil end -- (a copy without both counts as none)
    local key = keyOf(sender)
    if not key or key == "" then return end
    local entry = { name = sender, id = id, at = at, t = now() }
    if id then entry.officer = officer(sender) == true end
    heard[key] = entry
    local mine = held()
    if mine and at and at >= mine.at then
      -- (they hold our copy or a newer one now, from someone else: whatever was still to go to them is not sent)
      for i = #outgoing, 1, -1 do
        if keyOf(outgoing[i].to) == key then table.remove(outgoing, i) end
      end
    end
    if waiting and at and waiting.result.model.at >= at then return end -- (it is here already, waiting for the session to end)
    if id and wanted(at, mine, serverTime()) then
      -- newer than ours: ask for it, from an officer only, and only when this addon may have it
      if entry.officer and canSee() then ask(sender, id, at) end
      return
    end
    if sendable(mine) and (not at or at < mine.at) and amOfficer() and maySee(sender) then
      -- older than ours, or none: an officer answers with a hello, unless another officer says ours or newer first
      local planned = answerGeneration + 1
      answerGeneration = planned
      after(between(PrioSync.ANSWER_DELAY), function() answer(planned) end)
    elseif mine and id and at >= mine.at and entry.officer then
      -- (an officer said ours or newer: the one who asked hears it and asks them, so no answer is needed. A lower rank saying the
      -- same changes nothing: nobody takes a copy from them)
      answerGeneration = answerGeneration + 1
    end
  end

  function self.onMessage(prefix, text, chat, sender)
    if prefix ~= PrioSync.PREFIX or type(text) ~= "string" or type(sender) ~= "string" then return end
    if issecretvalue and issecretvalue(text) then return end
    if isMe(sender) then return end
    local fields = split(text)
    if fields[2] ~= PrioSync.VERSION then return end
    local kind = fields[1]
    if kind == "H" and chat == "GUILD" then
      onHello(fields, sender)
    elseif kind == "W" and chat == "WHISPER" then
      serve(sender, fields[3])
    elseif kind == "D" and chat == "WHISPER" then
      -- the part is the rest of the message: "~" may be in it
      local rest = string.match(text, "^D~[^~]*~[^~]*~[^~]*~[^~]*~(.*)$")
      fields[6] = rest
      resume(fields[3], tonumber(fields[4]), sender)
      -- (only the copy asked for, from the one asked: the first part says how many parts there are)
      if not (incoming and incoming.id == fields[3] and keyOf(incoming.from) == keyOf(sender)) then return end
      if incoming.total == nil then
        local total = tonumber(fields[5])
        if not total or total < 1 or total * 100 > PrioSync.MAX_TEXT then
          incoming = nil
          return
        end
        incoming.total = total
      end
      onPart(fields, sender)
    end
  end

  -- An officer said they hold a copy this addon wants, and nothing is coming in: once that copy may be asked for again, say hello
  -- (the officers online answer, and it is asked for). Each such hello waits longer than the one before, until a part comes.
  local function nudgeIfStuck()
    if incoming or waiting or not canSee() then return end
    local mine = held()
    local want
    for _, entry in pairs(heard) do
      if entry.officer and entry.id and wanted(entry.at, mine, serverTime()) and (not want or entry.at > want.at) then want = entry end
    end
    if not want then return end
    local before = asked[want.id]
    if before and before.next and now() < before.next then return end
    if nudge.next and now() < nudge.next then return end
    if self.hello() then
      nudge.count = nudge.count + 1
      nudge.next = now() + backoff(nudge.count)
    end
  end

  -- A copy coming in that went quiet is given up; it is asked for again (nudgeIfStuck) when the wait for it is over.
  local function watch()
    if incoming and encounter() then incoming.last = now() end -- (a boss fight here holds the sender's parts too)
    if incoming and now() - incoming.last >= PrioSync.STALL then
      local before = asked[incoming.id]
      if before then
        if incoming.got > 0 then
          -- parts came, then one was lost: the officer sends the same copy whole again only PrioSync.ASK_AGAIN after the last
          before.misses = 0
          before.next = incoming.last + PrioSync.ASK_AGAIN
        else
          -- nothing came: at once the first time (the officer was sending to others), then a wait that doubles
          before.misses = before.misses + 1
          before.next = before.misses == 1 and now() or now() + backoff(before.misses - 1)
        end
      end
      incoming = nil
    end
    nudgeIfStuck()
    after(10, watch)
  end

  function self.listen()
    if frame then return end
    local ok, code = pcall(C_ChatInfo.RegisterAddonMessagePrefix, PrioSync.PREFIX)
    registered = ok and (code == 0 or code == 1 or code == true or code == nil)
    if C_GuildInfo and C_GuildInfo.GuildRoster then pcall(C_GuildInfo.GuildRoster) end -- (the ranks, to know the officers)
    frame = CreateFrame("Frame")
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:SetScript("OnEvent", function(_, event, ...)
      if event ~= "CHAT_MSG_ADDON" then return end
      local good = pcall(self.onMessage, ...)
      if not good then stats.errors = (stats.errors or 0) + 1 end
    end)
    after(between(PrioSync.LOGIN_DELAY), function() self.hello() end)
    after(10, watch)
  end

  -- /im sync: what this addon holds and what the guildmates it heard from hold.
  function self.status(nowServer)
    local lines = {}
    local copy = held()
    if copy then
      local age = nowServer and ns.Night and ns.Night.ago(math.max(0, nowServer - copy.at)) or nil
      lines[#lines + 1] = "Your copy of the priorities: " .. copy.id .. (age and (", copied " .. age) or "") .. "."
      if misdated(copy) then
        lines[#lines + 1] = "It was made on a computer whose clock is ahead, so it is not passed on: set the clock and copy again."
      elseif not sendable(copy) and amOfficer() then
        lines[#lines + 1] = "It was imported with a build before 0.0.41, so it cannot be passed on: import it again."
      end
    else
      lines[#lines + 1] = "You have no copy of the priorities yet."
    end
    local same, older, newer, none = 0, 0, 0, 0
    for _, entry in pairs(heard) do
      if not entry.id then
        none = none + 1
      elseif copy and entry.id == copy.id then
        same = same + 1
      elseif copy and entry.at and entry.at < copy.at then
        older = older + 1
      else
        newer = newer + 1
      end
    end
    lines[#lines + 1] = "Heard from " .. (same + older + newer + none) .. " guildmates since login: " .. same .. " have yours, "
      .. older .. " an older copy, " .. newer .. " a newer one, " .. none .. " none."
    if incoming then lines[#lines + 1] = "A copy is coming in: " .. incoming.got .. " of " .. tostring(incoming.total or "?") .. " parts." end
    if waiting then lines[#lines + 1] = "A newer copy waits for the loot session to end." end
    if #outgoing > 0 then lines[#lines + 1] = "Sending your copy to " .. #outgoing .. (#outgoing == 1 and " guildmate." or " guildmates.") end
    return lines
  end

  function self.stats() return stats end
  function self.isRegistered() return registered end
  return self
end
