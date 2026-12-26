-- Intrepid Manager: the exchange with the Raid Desk (docs/spec/exchange-v0.md). It keeps the night the loot master imported and the
-- awards the loot sessions make, in the saved variables, and builds the awards string for the export window.
--
-- The night (section 5): what the Raid Desk's "Copy for addon" made, as ns.Night.read accepted it. A new import of the same phase is
-- merged into it (ns.Night.merge: the copy's priorities replace the night's, and what the copy does not cover stays); one of another
-- phase replaces it.
-- The awards (section 6): one record for each award the loot master makes, in the shape of the spec, written as the session goes:
-- assigned when the item is awarded, received when the trade went through, removed (a new revision) when the award is taken
-- back. An award is never changed in recipient or item: that is a removal and a new award with a new id. The ids are made from the
-- session's start time and four random characters chosen when the addon loads, so a crash never reuses one (section 6.1).
-- Each award also keeps `place`, the dungeon or raid the loot master was in, for the loot history (core/History.lua), `votes`,
-- who on the council voted for whom ({ { to, by = { names } }, ... }, the most votes first) when the session had votes, and `roll`,
-- the winner's roll (1 to 100) when the session rolled (Decided by Roll; the loot owner kept it to the history, 2026-11-17). None is
-- in the spec, so the export leaves them out: who voted for whom stays in the game until the Raid Desk has a place for it. Each also keeps
-- `sid` and `n`, the loot session's id in the addon (game/CouncilSession) and the item's number in it, so a session that comes back
-- after a /reload finds its awards again (rebuildSession); the export leaves them out too. The log keeps the last Exchange.MAX_LOG
-- awards: the history's "everything". Texts are cut in characters (Unicode code points), as the spec counts them.
--
--   local exchange = ns.Game.Exchange.new({ db = IntrepidManagerDB, version = "0.0.17" })
--   exchange.importNight(result)            -- the loot master pressed Import: result is what ns.Night.read made of the string
--   exchange.nightText()                    -- "Night of 2026-12-09, copied 2 hours ago: 24 players, 24 priorities." or nil
--   exchange.filing()                       -- what a session started now would be filed under (below), and whether Start asks
--   exchange.fileUnder(choice, label)       -- the session's choice, kept on the session (session.filed): "night" or "date";
--                                               label: the name Custom gave it (below)
--   exchange.filedParts(filed)              -- the line that says what a session is filed under, for the Loot session tab
--   exchange.filingQuestion()               -- what Start asks when no night is loaded or the one loaded is old (a dialog's model)
--   exchange.beginSession(key, practice)    -- a loot session starts (key tells it from the others of this load); practice: its
--                                               awards go to the practice log, never the awards log (below)
--   exchange.awarded(key, entry, winner, votes, filed, decision, roll) -- item `entry` ({ n, item, name }) goes to `winner` (a full
--                                               name, or "Disenchant" or "Guild bank"); votes is the session's votes on it
--                                               (core/Votes snapshot), or nil; filed is the session's choice (session.filed);
--                                               decision is how it was decided, "council", "roll" or "other" (the loot master's
--                                               "Decided by" setting; anything else is "council", as before 0.0.32); roll the
--                                               winner's roll, or nil
--   exchange.unawarded(key, entry)          -- the award is taken back
--   exchange.given(key, entry, how)         -- the item reached the winner: how is "trade", "master-loot" or "manual"
--   exchange.exportModel(everything)        -- the view-model of ui/ExportWindow
--   exchange.log()                          -- the awards, oldest first (the loot history reads it)
--   exchange.practiceLog()                  -- the practice awards, oldest first (the loot history shows them marked Practice)
--   exchange.find(id)                       -- the award with this id and "awards" or "practice", or nil
--   exchange.slotOf(id)                     -- the session key and item number whose award it is now, or nil
--   exchange.reassign(id, winner, roll)     -- the loot history's Change winner: the award is taken back and a new one made
--   exchange.decide(id, decision)           -- the loot history's Decided by: "council", "roll" or "other"
--   exchange.takeBack(id)                   -- the loot history's Take back
--   exchange.deletePractice(ids)            -- practice awards deleted (ids: a list); returns how many
--   exchange.deleteAwards(ids)              -- the loot history's Delete this session: awards of either log deleted; how many
--   exchange.rename(ids, label)             -- the loot history's Rename: the awards' label (a new revision); how many changed
--   exchange.defaultLabel()                 -- the name Custom starts with: today's date, "Tue, Nov 17"
--   exchange.logPractice(sessionId, filed)  -- the practice's awards logged after all, filed under `filed`; returns how many
--   exchange.logQuestion()                  -- what Log it asks (a dialog's model, like filingQuestion)
--   exchange.sessionState(key)              -- the session's id, numbering and current awards as plain data, for the saved session
--   exchange.restoreSession(key, state)     -- the same again after a /reload (game/CouncilSession keeps it with the session)
--   exchange.rebuildSession(key, since)     -- what restoreSession did not give, from the awards log (the saved state is missing,
--                                               does not read, or lacks an item)
--
-- The names of players are in these records: they are what the Raid Desk needs, and the saved file is not for sharing.
--
-- The practice log (the loot owner's decision of 2026-11-16). A practice (a session started outside a group as a practice) keeps
-- its awards in db.practice = { schema = 1, log = { ... } }, in the same shape with practice = true and no raid, phase, roster id or
-- priority. Nothing reads it but the loot history, so it never reaches an export. Log it (the loot history) moves a practice's
-- standing awards into the awards log, filed as a session would be (its taken-back ones are dropped): their ids were never
-- exported, so they are new to the Raid Desk. Delete removes practice awards.
--
-- Delete this session (the loot owner's decision of 2026-11-17, after typing "delete this session") deletes the awards of a raid or
-- a night of the loot history from either log. The Raid Desk keeps any it imported already. The highest number each session had is
-- kept in db.awards.deleted (session id -> number), so a number is never used twice, not even after a delete.
--
-- A label (the same decision) is the name the loot master gave a session or a raid: Custom at Start (it starts as the date), or
-- Rename in the loot history. Every award keeps it as `label` (spec section 6.1, draft 5: the Raid Desk shows it where the dungeon
-- goes, and the loot history shows it in place of the dungeon or raid). A rename is a new revision of each award.
--
-- Changes from the loot history follow section 6.1: Change winner takes the award back and makes a new award (a new id, the next
-- number of its session) with the same time, date, filing and item, so it stays in its night; Decided by and Take back are new
-- revisions of the award. A taken-back award stays taken back.
--
-- What a session is filed under (the loot owner's decision 1a of 2026-11-15). An award carries the raid and the phase of the night
-- loaded in the loot master's addon, wherever and whenever the loot is handed out (in a city the day after the raid too), so an old
-- night or none files awards wrongly without a word. The Loot session tab now says what a session is filed under, and Start asks
-- first when no night is loaded or the one loaded was copied more than Night.OLD_AFTER ago: file under that night's raid, import a
-- new night, or no raid (the date only). The choice belongs to the session and is a plain table, safe to save:
--   { how = "night", night = <the night's id>, copied = <when the Raid Desk made it>, phase = 1, raid = "raid-1209",
--     name = "Molten Core", date = "2026-12-09" }   the night loaded: its phase, and its raid when it has one (raid, name and date
--                                                   are nil when it has none; name is nil when the raid has none)
--   { how = "date", why = "none" or "chosen" }      neither raid nor phase: no night was loaded, or the loot master chose it at Start
-- Either may have `label`, the name Custom gave the session (Exchange.LABEL_MAX characters at most): each of its awards keeps it.
-- The night's roster and priorities apply either way (toId, priority).

local _, ns = ...

local Exchange = {}
ns.Game = ns.Game or {}
ns.Game.Exchange = Exchange

-- Awards kept. A raid night makes a few dozen, so this is years of raiding; the loot owner chose it on 2026-11-13, to be watched
-- (/im history stats says how many there are and how big they are).
local MAX_LOG = 10000
Exchange.MAX_LOG = MAX_LOG
-- The fields an award keeps for the addon alone: the export leaves them out (the spec has no such field).
local LOCAL_FIELDS = { place = true, votes = true, sid = true, n = true, practice = true, roll = true }
-- How an award was decided (spec section 6.1), picked by the loot master: the "Decided by" setting of the Loot session tab.
Exchange.DECISIONS = { council = true, roll = true, other = true }
Exchange.PSEUDO_LABEL = { disenchant = "Disenchant", ["guild-bank"] = "Guild bank" }

-- "disenchant" or "guild-bank" for the labels of the pseudo recipients (any case, "guild bank" or "guild-bank"), else nil.
function Exchange.pseudoOf(name)
  local key = ns.Names.key(name)
  if key == "disenchant" then return "disenchant" end
  if key == "guild bank" or key == "guild-bank" then return "guild-bank" end
  return nil
end

-- `text` cut to at most `limit` characters (the spec counts code points, not bytes), never inside one.
local function cut(text, limit)
  return ns.Council.cutText(tostring(text or ""), limit)
end

-- The longest label (spec section 6.1).
Exchange.LABEL_MAX = 60

-- A label as typed, made fit to keep (core/Council's cleanLabel, at Exchange.LABEL_MAX characters). Nil when nothing is left.
function Exchange.cleanLabel(text)
  return ns.Council.cleanLabel(text, Exchange.LABEL_MAX)
end

-- The dungeon or raid the player is in, by the game's name, or nil outside one (GetInstanceInfo; any failure is nil).
function Exchange.currentPlace()
  if not GetInstanceInfo then return nil end
  local ok, name, instanceType = pcall(GetInstanceInfo)
  if not ok or type(name) ~= "string" or name == "" then return nil end
  if instanceType == "party" or instanceType == "raid" then return name end
  return nil
end

-- "Wed, Dec 9" for "2026-12-09", or nil.
function Exchange.dayText(day)
  local t = ns.History.parseDate(day)
  return t and ns.History.shortDayText(t) or nil
end

local function pipes(text) return (string.gsub(text, "|", "||")) end

-- The line that says what a session is filed under (`filed` is a session's choice, see above; `now` the server time), in three
-- parts: before .. name .. after, where `name` is the raid's name as the Raid Desk sent it (nil when there is none): a window cuts
-- that part first when the line is too long. Nil when there is nothing to say (a practice has no line: game/CouncilSession).
--   "Filed under: " "Molten Core" ", Wed, Dec 9 (night copied 2 hours ago)"
--   "Filed under: the raid of Wed, Dec 9 (night copied 2 hours ago)"          (the raid has no name)
--   "Filed under: no raid, phase 1 (night copied 2 hours ago)"                 (the night names no raid)
--   "Filed under: no raid, only the date (no night is loaded)"  or  "(chosen at Start)"
--   "Filed under: " "Alt run" " (no raid)"                                    (Custom named it)
function Exchange.filedParts(filed, now)
  if type(filed) ~= "table" then return nil end
  if filed.how == "date" and type(filed.label) == "string" then
    return { before = "Filed under: ", name = filed.label, after = " (no raid)" }
  end
  if filed.how == "date" then
    return { before = "Filed under: no raid, only the date (" .. (filed.why == "chosen" and "chosen at Start" or "no night is loaded") .. ")",
      after = "" }
  end
  local age = ""
  if type(filed.copied) == "number" and type(now) == "number" then
    age = " (night copied " .. ns.Night.ago(math.max(0, now - filed.copied)) .. ")"
  end
  if not filed.raid then return { before = "Filed under: no raid, phase " .. tostring(filed.phase or "?") .. age, after = "" } end
  local day = Exchange.dayText(filed.date) or tostring(filed.date or "?")
  if type(filed.name) == "string" and string.match(filed.name, "[^ ]") then
    return { before = "Filed under: ", name = filed.name, after = ", " .. day .. age }
  end
  return { before = "Filed under: the raid of " .. day .. age, after = "" }
end

-- The parts as one text, ready for the chat or a label (the raid's name with its pipes doubled, so the game shows it as it is).
function Exchange.partsText(parts)
  if not parts then return nil end
  return parts.before .. (parts.name and pipes(parts.name) or "") .. parts.after
end

-- When the copy was made that a session's filing comes from: a raid kept over a copy that came by the priority sync is as old as the
-- copy it came with (core/Night.merge).
function Exchange.raidCopied(night)
  return type(night.raid) == "table" and night.raidAt or night.at
end

-- A raid in words: its name as the game shows it, else its day.
function Exchange.raidText(raid)
  if type(raid.name) == "string" and string.match(raid.name, "[^ ]") then return pipes(raid.name) end
  return "the raid of " .. (Exchange.dayText(raid.date) or tostring(raid.date or "?"))
end

local SYNCED = "This raid came with another officer's copy."

-- What Start asks when no night is loaded, the one loaded is old or its raid came by the priority sync (`filing` is what exchange.filing() said, `now` the server time):
-- the model of the small dialog (ui/Confirm's choice), { title, warnings, lines, choices = { { id, label } or { id, before, name,
-- after }, ... } }. The choices: "night" (file under the night's raid, only when it has one), "import" (open the import window; the
-- session does not start) and "date" (Custom: no raid, under a name that starts as the date). Cancel is the dialog's own.
function Exchange.filingQuestion(filing, now)
  local warning
  if not filing.loaded then
    warning = "No night is loaded."
  elseif filing.synced and not filing.old then
    warning = SYNCED
  else
    warning = "The night loaded was copied " .. ns.Night.ago(math.max(0, (now or 0) - (filing.copied or 0))) .. "."
  end
  local choices = {}
  local raid = filing.raid
  if raid then
    local day = Exchange.dayText(raid.date) or tostring(raid.date or "?")
    if type(raid.name) == "string" and string.match(raid.name, "[^ ]") then
      choices[#choices + 1] = { id = "night", before = "File under ", name = raid.name, after = ", " .. day }
    else
      choices[#choices + 1] = { id = "night", label = "File under the raid of " .. day }
    end
  end
  choices[#choices + 1] = { id = "import", label = "Import a new night" }
  choices[#choices + 1] = { id = "date", label = "Custom" }
  return {
    title = "File this session under", warnings = { warning },
    lines = {}, choices = choices,
  }
end

-- What Log it asks in the loot history (`filing` is what exchange.filing() said, `now` the server time): the model of the small
-- dialog, as filingQuestion's, with the choices "night" (only when a night is loaded that names a raid, or names none and is not
-- old), "import" (when no night is loaded or the one loaded is old) and "date" (Custom).
function Exchange.logQuestion(filing, now)
  local choices, warnings = {}, {}
  if not filing.loaded then
    warnings[1] = "No night is loaded."
  elseif filing.old then
    warnings[1] = "The night loaded was copied " .. ns.Night.ago(math.max(0, (now or 0) - (filing.copied or 0))) .. "."
  elseif filing.synced then
    warnings[1] = SYNCED
  end
  local raid = filing.raid
  if raid then
    local day = Exchange.dayText(raid.date) or tostring(raid.date or "?")
    if type(raid.name) == "string" and string.match(raid.name, "[^ ]") then
      choices[#choices + 1] = { id = "night", before = "Log it under ", name = raid.name, after = ", " .. day }
    else
      choices[#choices + 1] = { id = "night", label = "Log it under the raid of " .. day }
    end
  elseif filing.loaded and not filing.old then
    choices[#choices + 1] = { id = "night", label = "Log it under phase " .. tostring(filing.phase or "?") .. " (no raid)" }
  end
  if filing.ask then choices[#choices + 1] = { id = "import", label = "Import a new night" } end
  choices[#choices + 1] = { id = "date", label = "Custom" }
  return { title = "Log this practice", warnings = warnings, lines = {}, choices = choices }
end

-- What Start asks outside a group (`filing` as above): Practice, or the choices of logQuestion ("night", "import", "date").
function Exchange.soloQuestion(filing, now)
  local question = Exchange.logQuestion(filing, now)
  table.insert(question.choices, 1, { id = "practice", label = "Practice" })
  question.title = "You are not in a group"
  return question
end

-- An award as the spec has it: a copy without the fields the addon keeps for itself.
local function forExport(award)
  local copy = {}
  for key, value in pairs(award) do
    if not LOCAL_FIELDS[key] then copy[key] = value end
  end
  return copy
end
Exchange.forExport = forExport

-- options: db (the saved variables), version (the addon's), now (server time, default GetServerTime), dateOf(at) (the loot master's
-- local date as YYYY-MM-DD), random (math.random), sessionOpen() (a loot session runs), place() (the dungeon or raid the player is
-- in, default Exchange.currentPlace).
function Exchange.new(context)
  local db = context.db
  local Council, Names, Ids, Awards, Night, Envelope = ns.Council, ns.Names, ns.Ids, ns.Awards, ns.Night, ns.Envelope
  local now = context.now or function() return GetServerTime() end
  local dateOf = context.dateOf or function(at) return date("%Y-%m-%d", at) end
  local random = context.random or math.random
  local place = context.place or Exchange.currentPlace
  local self = {}

  local part = Ids.randomPart(random) -- for every session of this load
  local sessions = {} -- key -> { id, next }
  local current = {} -- key .. "/" .. n -> the record of the award the item has now
  local rosterIndex, priorityIndex
  local nextNumber -- (below)

  local function log()
    if not db.awards then db.awards = { schema = 1, log = {} } end
    return db.awards.log
  end

  local function practiceLog()
    if type(db.practice) ~= "table" or type(db.practice.log) ~= "table" then db.practice = { schema = 1, log = {} } end
    return db.practice.log
  end

  ---------------------------------------------------------------------------------------------------------------
  -- The night
  ---------------------------------------------------------------------------------------------------------------

  local function indexNight()
    rosterIndex, priorityIndex = {}, {}
    local night = db.night
    if not night then return end
    for _, player in ipairs(night.roster or {}) do
      if type(player.surname) == "string" and string.match(player.surname, "[^ ]") then
        local key = Names.normalize(player.name .. " " .. player.surname)
        if key then
          rosterIndex[key] = rosterIndex[key] or {}
          table.insert(rosterIndex[key], player)
        end
      end
    end
    for _, priority in ipairs(night.priorities or {}) do
      if priority.itemId then
        priorityIndex[priority.itemId] = priorityIndex[priority.itemId] or {}
        table.insert(priorityIndex[priority.itemId], priority)
      end
    end
  end

  function self.night() return db.night end

  -- Keep the night that ns.Night.read accepted (its roster, priorities and so on, as the rows that passed). A string that did not read
  -- changes nothing. `synced`: it came by the priority sync, not from this player (Night.merge). Returns { ok, message }.
  function self.importNight(result, synced)
    if context.sessionOpen and context.sessionOpen() then
      return { ok = false, message = "Finish or cancel the open session first." }
    end
    if type(result) ~= "table" or not result.ok or type(result.model) ~= "table" then
      return { ok = false, message = "That string does not read as a night." }
    end
    local at = now()
    local held = db.night
    local info = Night.summary(result, at, nil, held)
    db.night = Night.merge(held, result, at, synced)
    indexNight()
    local raid, kept = db.night.raid, ""
    if type(raid) == "table" and (result.raid or {}).id ~= raid.id then
      kept = " Your raid stays " .. (Exchange.raidText(raid)) .. "."
    end
    return { ok = true, message = "Imported. " .. info.text .. kept }
  end

  -- The sentence about the night the addon has now, or nil.
  function self.nightText()
    local night = db.night
    if not night then return nil end
    local stand = { model = { at = night.at }, raid = night.raid, roster = night.roster or {}, priorities = night.priorities or {}, skipped = {}, problems = {} }
    return Night.summary(stand, now(), nil).text
  end

  ---------------------------------------------------------------------------------------------------------------
  -- What a session is filed under (see the top of the file)
  ---------------------------------------------------------------------------------------------------------------

  -- What a session started now would be filed under: { loaded = false, ask = true } with no night, else { loaded = true, night,
  -- copied, age (seconds since), phase, raid = { id, name, date } or nil, old (copied more than Night.OLD_AFTER ago), synced (the
  -- raid came by the priority sync and the player has not chosen it, else nil), ask }. ask (old or synced):
  -- Start asks first.
  function self.filing()
    local night = db.night
    if not night then return { loaded = false, ask = true } end
    local copied = Exchange.raidCopied(night)
    local age = type(copied) == "number" and math.max(0, now() - copied) or nil
    local old = age == nil or age > Night.OLD_AFTER
    local raid = night.raid
    local synced = night.raidSynced and type(raid) == "table" or nil
    return {
      loaded = true, night = night.id, copied = copied, age = age, phase = night.phase, old = old, synced = synced, ask = old or synced or false,
      raid = type(raid) == "table" and { id = raid.id, name = raid.name, date = raid.date } or nil,
    }
  end

  -- The session's choice (see the top of the file): "night" files its awards under the night loaded now (its raid and phase; with
  -- no night loaded that is the date only), "date" under the date only. `label`: the name Custom gave the session, or nil.
  function self.fileUnder(choice, label)
    label = Exchange.cleanLabel(label)
    local night = db.night
    if not night then return { how = "date", why = "none", label = label } end
    if choice == "date" then return { how = "date", why = "chosen", label = label } end
    local raid = type(night.raid) == "table" and night.raid or nil
    return {
      how = "night", night = night.id, copied = Exchange.raidCopied(night), phase = night.phase,
      raid = raid and raid.id or nil, name = raid and raid.name or nil, date = raid and raid.date or nil, label = label,
    }
  end

  -- The name Custom starts with: today's date as the loot history writes it ("Tue, Nov 17").
  function self.defaultLabel()
    local t = ns.History.parseDate(dateOf(now()))
    return t and ns.History.shortDayText(t) or dateOf(now())
  end

  -- The player chose the night's raid at Start or Log it: a raid that came by the priority sync is not asked about again.
  function self.chooseRaid() Night.chooseRaid(db.night) end

  -- The line of the Loot session tab (Exchange.filedParts) for `filed`, a session's choice (before the start: fileUnder("night"),
  -- what a session started now would be filed under unless the loot master chose otherwise).
  function self.filedParts(filed)
    return Exchange.filedParts(filed, now())
  end

  -- The question of Start (Exchange.filingQuestion) for the night loaded now.
  function self.filingQuestion()
    return Exchange.filingQuestion(self.filing(), now())
  end

  -- What Start asks outside a group, and what Log it asks (Exchange.soloQuestion, Exchange.logQuestion), for the night loaded now.
  function self.soloQuestion() return Exchange.soloQuestion(self.filing(), now()) end
  function self.logQuestion() return Exchange.logQuestion(self.filing(), now()) end

  if db.night then indexNight() end

  ---------------------------------------------------------------------------------------------------------------
  -- The awards
  ---------------------------------------------------------------------------------------------------------------

  -- The highest number of each session whose awards were deleted (session id -> number), so it is never used again.
  local function deleted()
    local awards = db.awards
    if type(awards) ~= "table" then
      db.awards = { schema = 1, log = {} }
      awards = db.awards
    end
    if type(awards.deleted) ~= "table" then awards.deleted = {} end
    return awards.deleted
  end

  -- One more than the number of every award of session `sessionId` in either log, or deleted from them (a number is never used
  -- twice).
  local function numberAfter(sessionId)
    local next, prefix = 1, sessionId .. "-"
    local gone = type(db.awards) == "table" and type(db.awards.deleted) == "table" and db.awards.deleted[sessionId]
    if type(gone) == "number" and gone >= next then next = gone + 1 end
    for _, entries in ipairs({ log(), practiceLog() }) do
      for _, record in ipairs(entries) do
        if type(record.id) == "string" and string.sub(record.id, 1, #prefix) == prefix then
          local number = tonumber(string.sub(record.id, #prefix + 1))
          if number and number >= next then next = number + 1 end
        end
      end
    end
    return next
  end

  -- The number of a new award of session `sessionId` made from the loot history: numberAfter, past this load's numbering of it,
  -- which then goes on after it.
  nextNumber = function(sessionId)
    local next = numberAfter(sessionId)
    for _, info in pairs(sessions) do
      if info.id == sessionId and info.next > next then next = info.next end
    end
    for _, info in pairs(sessions) do
      if info.id == sessionId then info.next = next + 1 end
    end
    return next
  end

  local function sessionInfo(key)
    local info = sessions[key]
    if not info then
      info = { id = Ids.sessionId(now(), part), next = 1 }
      sessions[key] = info
    end
    return info
  end

  function self.beginSession(key, practice)
    sessions[key] = { id = Ids.sessionId(now(), part), next = 1, practice = practice == true or nil }
  end

  -- The roster entry a full name belongs to, when exactly one entry of the night has it (spec section 2).
  local function rosterEntry(fullName)
    local key = Names.normalize(fullName)
    local found = key and rosterIndex and rosterIndex[key]
    if found and #found == 1 then return found[1] end
  end

  -- The priority of the night this award counts for: the ones for the item, the one the recipient is on when there are several.
  local function priorityFor(itemId, player)
    local candidates = priorityIndex and priorityIndex[itemId]
    if not candidates then return nil end
    if player then
      for _, priority in ipairs(candidates) do
        for _, line in ipairs(priority.lines or {}) do
          if line.k == player.k then return priority end
        end
      end
    end
    return candidates[1]
  end

  local function newRecord(key, entry, winner, votes, filed, decision, roll)
    local info = sessionInfo(key)
    local number = info.next
    info.next = number + 1
    local at = now()
    local itemId = Council.itemId(entry.item)
    local record = { id = Ids.awardId(info.id, number), rev = Ids.nextRev(nil, at), session = info.id, at = at, date = dateOf(at) }
    -- (the session's label: what a rename in the loot history gave it, false for none, else what Custom gave it at Start)
    local label = info.label
    if label == nil and type(filed) == "table" then label = filed.label end
    if type(label) == "string" then record.label = cut(label, Exchange.LABEL_MAX) end
    if info.practice then
      record.practice = true -- (filed under nothing: Log it files it)
    elseif type(filed) == "table" then
      -- the session's choice, for every award it makes or changes: the raid and phase of its night, or neither
      if filed.how == "night" then
        record.phase = filed.phase
        record.raid = filed.raid
      end
    elseif db.night then
      -- no choice handed over (a session that could not ask the exchange at its start): the night loaded now, as before 0.0.31
      record.phase = db.night.phase
      record.raid = db.night.raid and db.night.raid.id or nil
    end
    record.itemId = itemId
    record.item = cut(entry.name or ("Item " .. tostring(itemId)), 120)
    local player
    local pseudo = Exchange.pseudoOf(winner)
    if pseudo then
      record.pseudo = pseudo
      record.to = Exchange.PSEUDO_LABEL[pseudo]
    else
      record.to = cut(winner, 121)
      player = not info.practice and rosterEntry(winner) or nil
      if player then record.toId = player.id end
    end
    record.decision = Exchange.DECISIONS[decision] and decision or "council"
    local priority = not info.practice and priorityFor(itemId, player) or nil
    if priority then
      record.priority = priority.id
      record.encounter = priority.encounter
      record.npcId = priority.npcId
      record.zoneId = priority.zoneId
    end
    record.delivery = { state = "assigned" }
    if type(key) == "string" then record.sid = key end
    if type(entry.n) == "number" then record.n = entry.n end
    local where = place()
    if type(where) == "string" and where ~= "" then record.place = cut(where, 120) end
    if type(votes) == "table" and #votes > 0 then
      record.votes = {}
      for i, vote in ipairs(votes) do
        local by = {}
        for j, voter in ipairs(vote.by or {}) do by[j] = cut(voter, 121) end
        record.votes[i] = { to = cut(vote.to, 121), by = by }
      end
    end
    if type(roll) == "number" and roll >= 1 and roll <= Council.MAX_ROLL and roll % 1 == 0 then record.roll = roll end
    local entries = info.practice and practiceLog() or log()
    entries[#entries + 1] = record
    while #entries > MAX_LOG do table.remove(entries, 1) end
    current[key .. "/" .. entry.n] = record
    return record
  end

  local function removeRecord(record)
    if record.status == "removed" then return end
    record.status = "removed"
    record.rev = Ids.nextRev(record.rev, now())
  end

  function self.awarded(key, entry, winner, votes, filed, decision, roll)
    local previous = current[key .. "/" .. entry.n]
    if previous then removeRecord(previous) end
    return newRecord(key, entry, winner, votes, filed, decision, roll)
  end

  function self.unawarded(key, entry)
    local previous = current[key .. "/" .. entry.n]
    if previous then removeRecord(previous) end
    current[key .. "/" .. entry.n] = nil
  end

  function self.given(key, entry, how)
    local record = current[key .. "/" .. entry.n]
    if not record then return end
    local at = now()
    record.delivery = { state = "received", at = at, how = how or "manual" }
    record.rev = Ids.nextRev(record.rev, at)
  end

  function self.log() return log() end
  function self.practiceLog() return practiceLog() end

  ---------------------------------------------------------------------------------------------------------------
  -- A session that comes back after a /reload (game/CouncilSession keeps this in the saved variables with its session)
  ---------------------------------------------------------------------------------------------------------------

  -- What the exchange knows of session `key` in memory only, as plain data: { id (the session's id in the awards), next (the number
  -- of its next award), current = { { n, id }, ... } (the award each item has now), practice, label (a rename's name, false when a
  -- rename took it away, nil when none was made) }, or nil when it has none.
  function self.sessionState(key)
    local info = sessions[key]
    if not info then return nil end
    local list = {}
    for n = 1, Council.MAX_ITEMS do
      local record = current[key .. "/" .. n]
      if record then list[#list + 1] = { n = n, id = record.id } end
    end
    return { id = info.id, next = info.next, current = list, practice = info.practice, label = info.label }
  end

  -- Session `key` again after a /reload, from what sessionState gave: its id and numbering, and the award each item has (found in the
  -- log by id; one that is not there or was removed is left out). So an item awarded again changes its own award (removed, a higher
  -- rev) and the numbering goes on, never a second award for one item. Returns true, or false and why (nothing is changed then).
  function self.restoreSession(key, state)
    if type(state) ~= "table" or not Ids.isId(state.id) or string.sub(state.id, 1, 2) ~= "s-" then return false, "no session id" end
    if type(state.next) ~= "number" or state.next < 1 or state.next % 1 ~= 0 or type(state.current) ~= "table" then
      return false, "no numbering"
    end
    local byId, practice = {}, nil
    for _, entries in ipairs({ log(), practiceLog() }) do
      for _, record in ipairs(entries) do
        if record.session == state.id and type(record.id) == "string" then
          byId[record.id] = record
          practice = record.practice == true or nil -- (a practice logged since is in the awards log now)
        end
      end
    end
    if practice == nil and next(byId) == nil then practice = state.practice == true or nil end
    -- (the numbering never goes back below an award the logs have: a number is never used twice)
    local label = state.label
    if label ~= false then label = Exchange.cleanLabel(label) end
    sessions[key] = { id = state.id, next = math.max(state.next, numberAfter(state.id)), practice = practice, label = label }
    for _, pair in ipairs(state.current) do
      local record = type(pair) == "table" and byId[pair.id] or nil
      if record and record.status ~= "removed" and type(pair.n) == "number" and pair.n >= 1 and pair.n <= Council.MAX_ITEMS then
        current[key .. "/" .. pair.n] = record
      end
    end
    return true
  end

  -- Session `key` after a /reload, for what restoreSession did not give (the saved state is missing, does not read, or lacks an
  -- item): found again in the awards log, by the session's id in the addon and the item numbers every award keeps (sid and n), among
  -- the awards made at `since` (server time) or later. An item's latest award is its award now unless it was removed; the session's id
  -- and numbering, when restoreSession did not give them, go on from its awards (with none found, the next award starts an id of its
  -- own). Returns the item numbers whose award now is known (n -> true).
  function self.rebuildSession(key, since)
    local latest, byItem = nil, {}
    -- (a session's awards are in one of the two logs; a practice logged while it was open went to the awards log in order)
    for _, entries in ipairs({ log(), practiceLog() }) do
      for _, record in ipairs(entries) do
        if record.sid == key and type(record.n) == "number" and type(record.at) == "number" and record.at >= since
          and Ids.isId(record.session) and type(record.id) == "string" then
          latest = record
          byItem[record.n] = record
        end
      end
    end
    if latest and not sessions[key] then
      sessions[key] = { id = latest.session, next = numberAfter(latest.session), practice = latest.practice == true or nil }
    end
    local found = {}
    for n = 1, Council.MAX_ITEMS do
      local slot = key .. "/" .. n
      if not current[slot] and byItem[n] and byItem[n].status ~= "removed" then current[slot] = byItem[n] end
      if current[slot] then found[n] = true end
    end
    return found
  end

  ---------------------------------------------------------------------------------------------------------------
  -- Changes from the loot history (see the top of the file)
  ---------------------------------------------------------------------------------------------------------------

  -- The award with this id, and the log it is in ("awards" or "practice"), or nil.
  function self.find(id)
    if type(id) ~= "string" then return nil end
    for _, record in ipairs(log()) do
      if record.id == id then return record, "awards" end
    end
    for _, record in ipairs(practiceLog()) do
      if record.id == id then return record, "practice" end
    end
    return nil
  end

  -- The session key and item number whose award `id` is now (an item of a session of this load, or one restored after a /reload),
  -- or nil.
  function self.slotOf(id)
    for slot, record in pairs(current) do
      if record.id == id then
        local key, n = string.match(slot, "^(.*)/(%d+)$")
        return key, tonumber(n)
      end
    end
    return nil
  end

  -- The item slot that holds `record` now, or nil.
  local function slotHolding(record)
    for slot, held in pairs(current) do
      if held == record then return slot end
    end
  end

  -- A copy of plain data (an award's delivery, its votes).
  local function copy(value)
    if type(value) ~= "table" then return value end
    local made = {}
    for key, inner in pairs(value) do made[key] = copy(inner) end
    return made
  end

  -- Item `id` goes to `winner` instead (a full name, or "Disenchant" or "Guild bank"): the award is taken back and a new one made
  -- with the next number of its session, and the same time, date, filing, item and delivery (the loot history's Change winner fixes
  -- who got it, wherever the item went). Returns the new award, or nil and why.
  function self.reassign(id, winner, roll)
    local record, which = self.find(id)
    if not record then return nil, "that award is not in the log" end
    if record.status == "removed" then return nil, "that award was taken back" end
    if type(winner) ~= "string" or not string.match(winner, "[^ ]") then return nil, "no winner" end
    local pseudo = Exchange.pseudoOf(winner)
    if not pseudo and Names.key(winner) == Names.key(record.to) then return nil, "it is awarded to " .. tostring(record.to) end
    local made = {}
    for key, value in pairs(record) do made[key] = copy(value) end
    made.status, made.to, made.toId, made.pseudo = nil, nil, nil, nil
    -- (the roll was the old winner's: the new one's when the session knows it)
    made.roll = type(roll) == "number" and roll >= 1 and roll <= Council.MAX_ROLL and roll % 1 == 0 and roll or nil
    made.id = Ids.awardId(record.session, nextNumber(record.session))
    made.rev = Ids.nextRev(nil, now())
    if pseudo then
      made.pseudo, made.to = pseudo, Exchange.PSEUDO_LABEL[pseudo]
    else
      made.to = cut(winner, 121)
      local player = which == "awards" and rosterEntry(winner) or nil
      if player then made.toId = player.id end
    end
    removeRecord(record)
    local entries = which == "practice" and practiceLog() or log()
    entries[#entries + 1] = made
    while #entries > MAX_LOG do table.remove(entries, 1) end
    local slot = slotHolding(record)
    if slot then current[slot] = made end
    return made
  end

  -- How award `id` was decided: "council", "roll" or "other" (a new revision). Returns true, or nil and why.
  function self.decide(id, decision)
    local record = self.find(id)
    if not record then return nil, "that award is not in the log" end
    if record.status == "removed" then return nil, "that award was taken back" end
    if not Exchange.DECISIONS[decision] then return nil, "decided by council, roll or other" end
    if record.decision == decision then return true end
    record.decision = decision
    record.rev = Ids.nextRev(record.rev, now())
    return true
  end

  -- Award `id` is taken back (a new revision; it stays taken back). Returns true, or nil and why.
  function self.takeBack(id)
    local record = self.find(id)
    if not record then return nil, "that award is not in the log" end
    if record.status == "removed" then return nil, "that award was taken back" end
    removeRecord(record)
    local slot = slotHolding(record)
    if slot then current[slot] = nil end
    return true
  end

  -- The awards `ids` (a list) deleted from the practice log, and from the awards log too when `both`; the highest number of each
  -- of their sessions is kept (see the top of the file). Returns how many.
  local function deleteFrom(ids, both)
    local wanted = {}
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
      if type(id) == "string" then wanted[id] = true end
    end
    local gone = 0
    local function sweep(entries)
      local kept = {}
      for _, record in ipairs(entries) do
        if wanted[record.id] then
          gone = gone + 1
          local slot = slotHolding(record)
          if slot then current[slot] = nil end
          local session = type(record.session) == "string" and record.session or nil
          local number = session and type(record.id) == "string" and tonumber(string.sub(record.id, #session + 2)) or nil
          if number then
            local marks = deleted()
            if not marks[session] or marks[session] < number then marks[session] = number end
          end
        else
          kept[#kept + 1] = record
        end
      end
      return kept
    end
    local practice = sweep(practiceLog())
    db.practice.log = practice
    if both then
      local awards = sweep(log())
      db.awards.log = awards
    end
    return gone
  end

  -- Practice awards deleted (`ids`, a list; an award of the awards log is not). Returns how many.
  function self.deletePractice(ids)
    return deleteFrom(ids, false)
  end

  -- Awards of either log deleted (`ids`, a list: the loot history's Delete this session). Returns how many.
  function self.deleteAwards(ids)
    return deleteFrom(ids, true)
  end

  -- The awards `ids` (a list) named `label` (nil or blank: no name, the place shows again). Each award of the awards log that
  -- changes is a new revision. Returns how many changed.
  function self.rename(ids, label)
    label = Exchange.cleanLabel(label)
    local wanted = {}
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
      if type(id) == "string" then wanted[id] = true end
    end
    local changed, named = 0, {}
    for _, record in ipairs(log()) do
      if wanted[record.id] then
        named[record.session or ""] = true
        if record.label ~= label then
          record.label = label
          record.rev = Ids.nextRev(record.rev, now())
          changed = changed + 1
        end
      end
    end
    for _, record in ipairs(practiceLog()) do
      if wanted[record.id] then
        named[record.session or ""] = true
        if record.label ~= label then
          record.label = label
          changed = changed + 1
        end
      end
    end
    -- a session of this load that is one of theirs names its next awards so too
    for _, info in pairs(sessions) do
      if named[info.id] then info.label = label or false end
    end
    return changed
  end

  -- The standing awards of practice `sessionId` go to the awards log, filed under `filed` (a session's choice, as fileUnder made
  -- it), with the roster id and the priority of the night loaded now, and a new revision; its taken-back ones are dropped. A session
  -- of this load that is that practice files its next awards in the awards log too. Returns how many were logged.
  function self.logPractice(sessionId, filed)
    if type(sessionId) ~= "string" then return 0 end
    local kept, moved, entries = {}, 0, log()
    for _, record in ipairs(practiceLog()) do
      if record.session ~= sessionId then
        kept[#kept + 1] = record
      elseif record.status ~= "removed" then
        record.practice = nil
        if type(filed) == "table" and filed.how == "night" then
          record.phase, record.raid = filed.phase, filed.raid
        end
        if type(filed) == "table" and type(filed.label) == "string" then record.label = cut(filed.label, Exchange.LABEL_MAX) end
        local player = not record.pseudo and rosterEntry(record.to) or nil
        if player then record.toId = player.id end
        local priority = priorityFor(record.itemId, player)
        if priority then
          record.priority, record.encounter, record.npcId, record.zoneId = priority.id, priority.encounter, priority.npcId, priority.zoneId
        end
        record.rev = Ids.nextRev(record.rev, now())
        entries[#entries + 1] = record
        moved = moved + 1
      end
    end
    db.practice.log = kept
    while #entries > MAX_LOG do table.remove(entries, 1) end
    for _, info in pairs(sessions) do
      if info.id == sessionId then
        info.practice = nil
        -- (Custom's name, when Log it gave one, is the session's from now on, over a rename's)
        if type(filed) == "table" and type(filed.label) == "string" then info.label = filed.label end
      end
    end
    return moved
  end

  ---------------------------------------------------------------------------------------------------------------
  -- The export
  ---------------------------------------------------------------------------------------------------------------

  -- The view-model of the export window (ui/ExportWindow): which awards the string holds is decided by Awards.select (spec 6.1),
  -- and the string never passes Awards.LIMIT: what does not fit waits for the next export (`left`). `only` = { ids = award id ->
  -- true, label = "Molten Core - Wed, Dec 9, 2026, 8:05 PM" }: those awards only, a night or a raid of the loot history.
  function self.exportModel(everything, only)
    local at = now()
    local night = db.night and { model = { phase = db.night.phase }, known = db.night.known or {} } or nil
    everything = everything and not only
    local selected = Awards.select(log(), night, at, everything, only and only.ids)
    local plain = {}
    for index, award in ipairs(selected.awards) do plain[index] = forExport(award) end
    selected.awards = plain
    selected = Awards.fit(selected)
    local vm = {
      count = selected.count, new = selected.new, changed = selected.changed, left = selected.left, hasNight = night ~= nil,
      everything = everything and true or false, sessionOpen = context.sessionOpen and context.sessionOpen() or false,
      session = only and only.label or nil,
    }
    if selected.count > 0 then
      vm.text = Awards.encode({
        schema = 1, id = Ids.exportId(at, random), at = at, by = "IntrepidManager/" .. cut(context.version or "unknown", 40),
        awards = selected.awards,
      })
    end
    return vm
  end

  -- Read what an export holds back through the reader (for the tests and /im export): the count and the row errors.
  function self.verify(text)
    local read = Envelope.read(text, "awards")
    if not read.ok then return nil, read.message or read.code end
    local checked = Awards.check(read.model)
    if not checked.ok then return nil, checked.message end
    return #read.model.awards, checked.rowErrors
  end

  return self
end
