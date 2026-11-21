-- Intrepid Manager: the priority sync (ADDON-004 as proposed, step B). The guild's loot priorities reach every addon in the guild from
-- the copy one loot master pasted: each addon says on the guild channel which copy of the night it holds; one that holds an older
-- copy, or none, asks a holder whose guild rank is Officer Alt or higher for theirs by whisper, and imports it as a paste would be
-- (ns.Night.read, then the night's merge, core/Night.lua). Nobody types anything. Members who were offline catch up at their next
-- login from any officer online.
--
-- Messages (prefix PrioSync.PREFIX, fields joined by "~"; an older build has not registered the prefix and never sees them):
--   H~1~<id>~<at>                    on GUILD: "I hold copy <id>, made by the Raid Desk at <at>" ("H~1~~" holds none). Sent 20 to 60 s
--                                    after login, 3 s after every import, and by an officer in answer to a hello with an older copy
--                                    or none (2 to 8 s later, unless someone said the same copy or a newer one meanwhile); at most
--                                    once every PrioSync.HELLO_GAP seconds.
--   W~1~<id>                         by whisper to an officer who said they hold a newer copy: "send me copy <id>".
--   D~1~<id>~<seq>~<total>~<part>    by whisper: part <seq> of <total> of the copy's text (the night string as it was pasted),
--                                    PrioSync.PART characters each, PrioSync.RATE a second. A boss fight pauses it.
-- A copy is newer when its `at` is later. It is fetched only from a sender the game says is of Officer Alt or higher (the sender's
-- name comes from the server: nobody can send as someone else, but the copy has no signature); a copy is checked whole (checksum and
-- content, as a paste) before it is imported. While a loot session is open the import waits, and is tried again every
-- PrioSync.RETRY seconds. Who may receive a copy follows core/PriorityView.AUDIENCE: with "officers" an officer's addon sends
-- copies to officers only; with "notes-officers" a guildmate below Officer Alt gets the copy written again without the council
-- notes (ns.Night.write), so they never reach that addon.
--
--   local sync = ns.Net.PrioSync.new({
--     held = function() return { id, at, text } or nil end,     -- the copy the addon holds now (db.night)
--     import = function(text, result) return { ok, message } end, -- what Import does with a copy that read (result: Night.read's)
--     officer = function(name) return true, false or nil end,    -- the sender's guild rank is Officer Alt or higher (nil: unknown)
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
PrioSync.ASK_AGAIN = 120 -- seconds before the same copy is asked for again
PrioSync.RETRY = 30 -- seconds between tries of an import that waits for the loot session to end
PrioSync.MAX_SENDS = 3 -- copies queued to send at one time
PrioSync.MAX_TEXT = 120000 -- the longest copy taken in (the Raid Desk makes at most 100,000 characters)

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

function PrioSync.new(context)
  local now = context.now or GetTime
  local after = context.after or function(seconds, fn) C_Timer.After(seconds, fn) end
  local random = context.random or math.random
  local out = context.out or print
  local read = context.read or function(text) return ns.Night.read(text) end
  local self = {}

  local frame
  local registered = false
  local lastHello -- when this client last said hello
  local answerGeneration = 0 -- raised when a planned answer is no longer needed
  local outgoing = {} -- { { to, id, text, total, seq } }: copies being sent, the first one now
  local sending = false
  local incoming -- { id, at, from, total, parts, got, last }: the copy coming in (one at a time)
  local asked = {} -- id -> when it was asked for
  local waiting -- { text, result, from }: a copy that read and waits for the loot session to end
  local heard = {} -- key -> { name, id, at, t }: what each guildmate said they hold
  local stats = { hellos = 0, asks = 0, served = 0, received = 0, refused = 0, sendErrors = 0 }

  local function me()
    if context.me then return context.me() end
    local ok, name = pcall(GetUnitName, "player", true)
    return ok and name or nil
  end

  local function isMe(name) return keyOf(name) ~= nil and keyOf(name) == keyOf(me()) end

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

  -- What `name` may be sent (core/PriorityView.AUDIENCE): { see, notes }.
  local function access(name)
    local View = ns.PriorityView
    if not View then return { see = true, notes = true } end
    return View.access(officer(name) == true)
  end

  -- The copy's text without its council notes, or nil when it does not read or cannot be written again.
  local function withoutNotes(text)
    local result = read(text)
    if type(result) ~= "table" or not result.ok then return nil end
    local ok, written = pcall(ns.Night.write, result, { notes = false })
    return ok and written or nil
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
    local copy = held()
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
    after(3, function() self.hello() end)
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Receiving a copy
  ---------------------------------------------------------------------------------------------------------------

  local retrying = false -- one retry at a time, whatever came in meanwhile
  local function tryImport()
    if not waiting then return end
    local answer = context.import and context.import(waiting.text, waiting.result) or { ok = false }
    if answer and answer.ok then
      local from = waiting.from
      waiting = nil
      stats.received = stats.received + 1
      out("Priorities updated from " .. tostring(from) .. "'s addon. " .. tostring(answer.message or ""))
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
    local mine = held()
    if mine and result.model.at <= mine.at then return end -- (another came in first)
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
    if incoming.got == incoming.total then complete(incoming) end
  end

  -- Ask `name` for copy `id` (made at `at`), unless a copy is already coming in or that copy was asked for a moment ago.
  local function ask(name, id, at)
    if incoming and now() - incoming.last < PrioSync.STALL then return end
    if asked[id] and now() - asked[id] < PrioSync.ASK_AGAIN then return end
    if send("W~" .. PrioSync.VERSION .. "~" .. id, "WHISPER", name) then
      asked[id] = now()
      stats.asks = stats.asks + 1
      incoming = { id = id, at = at, from = name, parts = {}, got = 0, last = now() }
    end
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
      if current.seq > current.total then
        table.remove(outgoing, 1)
        stats.served = stats.served + 1
      end
    else
      current.tries = (current.tries or 0) + 1
      if current.tries > 20 then table.remove(outgoing, 1) end -- (offline, or the game will not take it)
    end
    after(1 / PrioSync.RATE, pump)
  end

  local function serve(name, id)
    local copy = held()
    if not (copy and copy.id == id and type(copy.text) == "string" and copy.text ~= "") then return end
    if officer(me()) ~= true then return end -- (only an officer's copy is taken: nobody else sends)
    local allowed = access(name)
    if not allowed.see then return end
    local text = copy.text
    if not allowed.notes then
      text = withoutNotes(text)
      if not text then return end
    end
    for _, entry in ipairs(outgoing) do
      if keyOf(entry.to) == keyOf(name) then
        -- asked again: what came before was lost on their side (it went quiet there), so it starts over
        if entry.id == id then entry.seq = 1 end
        return
      end
    end
    if #outgoing >= PrioSync.MAX_SENDS then return end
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
    if id == "" then id = nil end
    local key = keyOf(sender)
    if not key or key == "" then return end
    heard[key] = { name = sender, id = id, at = at, t = now() }
    local mine = held()
    if waiting and at and waiting.result.model.at >= at then return end -- (it is here already, waiting for the session to end)
    if id and at and (not mine or at > mine.at) then
      -- newer than ours: ask for it, from an officer only
      if officer(sender) == true then ask(sender, id, at) end
      return
    end
    if mine and (not at or at < mine.at) and officer(me()) == true then
      -- older than ours, or none: an officer answers with a hello, unless someone says ours or newer first
      local planned = answerGeneration + 1
      answerGeneration = planned
      after(between(PrioSync.ANSWER_DELAY), function()
        if answerGeneration == planned then self.hello() end
      end)
    elseif mine and at and at >= mine.at then
      answerGeneration = answerGeneration + 1 -- (someone said ours or newer: no answer needed)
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

  -- A copy coming in that went quiet is given up, and a hello asks the officers online again.
  local function watch()
    if incoming and encounter() then incoming.last = now() end -- (a boss fight here holds the sender's parts too)
    if incoming and now() - incoming.last >= PrioSync.STALL then
      asked[incoming.id] = nil -- (it went quiet: the same copy may be asked for again)
      incoming = nil
      self.hello()
    end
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
