-- Intrepid Manager: entry point. Everything that does not need the client lives in core/ and is unit tested.

local ADDON, ns = ...

local function out(text) print("|cff66ccffIntrepid Manager:|r " .. tostring(text)) end

local function addonVersion()
  local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
  if get then
    local ok, value = pcall(get, ADDON, "Version")
    if ok and value then return value end
  end
  return "unknown"
end
ns.version = addonVersion

-- /im selftest [label]: runs the exchange code (checksum, JSON, envelope) inside the game and times it. The result is
-- kept in IntrepidManagerDB.selftest and reaches the disk at the next /reload; tools/pull-results.sh then collects it,
-- with the label in the folder name.
local function runSelfTest(argument)
  if InCombatLockdown and InCombatLockdown() then
    out("Not in combat, please. Try again when the fight is over.")
    return
  end
  local label = string.match(argument or "", "^%s*(.-)%s*$")
  label = string.sub(string.gsub(label, "[^%w_-]+", "_"), 1, 24) -- it ends up in a folder name

  local env = { bit = bit, memory = function() return collectgarbage("count") end }
  if debugprofilestop then
    env.now, env.timer = debugprofilestop, "debugprofilestop"
  end
  out("Running the self-test. The game may pause for a second or two.")
  local result = ns.SelfTest.run(env)

  result.version = addonVersion()
  result.label = label ~= "" and label or nil
  result.ranAt = time and time() or nil
  result.serverTime = GetServerTime and GetServerTime() or nil
  if GetBuildInfo then
    local ok, version, build, _, interface = pcall(GetBuildInfo)
    if ok then result.client = { version = version, build = build, interface = interface } end
  end

  IntrepidManagerDB = IntrepidManagerDB or {}
  IntrepidManagerDB.selftest = result
  IntrepidManagerDB.run = label ~= "" and { label = label } or nil
  for _, line in ipairs(ns.SelfTest.summary(result)) do out(line) end
  out("Type /reload to save the results to a file.")
end

-- /im window [session|import|picker|confirm] [roomy] [flat]: the windows on sample data (ui/Demo.lua), to look at in the game
-- before the engine exists. Nothing is given or imported.
local demo
local function getDemo()
  if not demo then
    IntrepidManagerDB = IntrepidManagerDB or {}
    demo = ns.UI.Demo.new({ out = out, db = IntrepidManagerDB })
  end
  return demo
end

-- /im inspect: asks the game to inspect your target and records what came back (ui/Inspect.lua), for the test builds.
local inspect
local function getInspect()
  if not inspect then
    IntrepidManagerDB = IntrepidManagerDB or {}
    inspect = ns.UI.Inspect.new({ out = out, db = IntrepidManagerDB })
  end
  return inspect
end

-- /im loot [give <slot> <who>, sweep <who> [quality], stop]: reads the master loot window and gives items to a player, one at a time
-- (game/LootWindow.lua). A first slice for the test builds; nothing is wired to the session window yet.
local loot
local function getLoot()
  if not loot then
    IntrepidManagerDB = IntrepidManagerDB or {}
    loot = ns.Game.LootWindow.new({ out = out, db = IntrepidManagerDB })
  end
  return loot
end

-- /im rolltest: the group loot test (game/RollTest.lua). Every client records what the game does with Group Loot rolls; a roll is
-- answered only from a typed command or after a typed arm. A test build tool: nothing else uses it.
local rollTest
local function getRollTest()
  if not rollTest then
    IntrepidManagerDB = IntrepidManagerDB or {}
    rollTest = ns.Game.RollTest.new({ out = out, db = IntrepidManagerDB })
  end
  return rollTest
end

-- Random whole numbers from 1 to n for ids. The ids of a load must differ from the ids of the loads before: the clock's milliseconds
-- are mixed into the random numbers.
local function random(n) return (math.floor(math.random() * n + (GetTime() % 1) * 1000) % n) + 1 end

-- The exchange with the Raid Desk (game/Exchange.lua): the night the loot master imported (/im import) and the awards the sessions make,
-- which /im export turns into the awards string to paste into the Raid Desk.
local council
local exchange
local exportEverything = false
local exportPick -- nil: the usual export; else the night or raid picked in the loot history, { kind, key, label }
local function getExchange()
  if not exchange then
    IntrepidManagerDB = IntrepidManagerDB or {}
    exchange = ns.Game.Exchange.new({
      db = IntrepidManagerDB, version = addonVersion(), random = random,
      sessionOpen = function() return council ~= nil and council.sessionOpen() end,
    })
  end
  return exchange
end

-- The view-model of the import window: the night the addon has, and whether a session blocks a new one.
local function importModel()
  return { current = getExchange().nightText(), held = getExchange().night(), sessionOpen = council ~= nil and council.sessionOpen() }
end

-- The awards this client saw in other loot masters' sessions (core/Seen), for the loot history: a raider's history is these.
local seenStore
local function getSeen()
  if not seenStore then
    IntrepidManagerDB = IntrepidManagerDB or {}
    seenStore = ns.Seen.new(IntrepidManagerDB, {
      now = function() return GetServerTime() end, dateOf = function(at) return date("%Y-%m-%d", at) end,
      place = function() return ns.Game.Exchange.currentPlace() end,
    })
  end
  return seenStore
end

-- The files 0.0.41 added (core/PriorityView.lua, net/PrioSync.lua): a /reload after installing over 0.0.40 does not load them (only
-- a restart of the game does), so everything that uses them asks first, and the rest of the addon works without them.
local RESTART = "restart the game to finish installing this build: a /reload does not load its new files (the Priorities tab and the priority sync wait until then)."
local function newFilesLoaded() return ns.PriorityView ~= nil and ns.Net ~= nil and ns.Net.PrioSync ~= nil end

-- Who this player is to the windows (game/CouncilSession's audience): the loot master's tools show for the council's guild rank and
-- higher, or a session of their own. When the session cannot say, everything shows. `priorities`: whether the Priorities tab shows
-- (core/PriorityView.access, by guild rank: who sees the guild's priorities is the maintainer's decision; never without the file).
local function audience()
  local ok, answer = pcall(function() return council and council.audience() end)
  if not (ok and type(answer) == "table") then answer = { lootMaster = true, byRank = true } end
  local View = ns.PriorityView
  answer.priorities = View ~= nil and View.access(answer.byRank == true).see or false
  return answer
end

-- The view-model of the Priorities tab: the night the addon has, as core/PriorityView shows it to this player, for the window's
-- choices (`state`: the zone, the checkboxes and the closed headings, as PriorityView.rows takes them).
local function prioritiesModel(state)
  local View = ns.PriorityView
  if not View then return { headline = "" } end
  local access = View.access(audience().byRank == true)
  if not access.see then return { headline = "", view = View.rows(nil) } end
  local night = getExchange().night()
  -- a night a build before 0.0.44 imported kept no zone names: read them once from the copy's text it keeps
  pcall(ns.Night.zonesFromText, night)
  local okName, me = pcall(GetUnitName, "player", true)
  -- (today's year in local time, as the loot history has it: a received date of another year shows its year)
  local okToday, today = pcall(date, "*t")
  local year = okToday and type(today) == "table" and today.year or nil
  return {
    headline = View.headline(night, GetServerTime()),
    view = View.rows(night, { notes = access.notes, me = okName and me or nil, year = year }, state),
  }
end

-- The view-model of the loot history window (ui/HistoryWindow): every award of the log, every award seen and every practice award,
-- in local time. Export and the awards' menu are the loot master's.
local function historyModel(search)
  local now = date("*t")
  local seenLog = {}
  local ok, list = pcall(function() return getSeen().log() end)
  if ok and type(list) == "table" then seenLog = list end
  return {
    history = ns.History.build(ns.History.merge(getExchange().log(), seenLog, getExchange().practiceLog()),
      function(at) return date("*t", at) end),
    year = now.year, today = ns.History.dayNumber(now.year, now.month, now.day), limit = ns.Game.Exchange.MAX_LOG, search = search,
    exporter = audience().lootMaster,
  }
end

-- The view-model of the export window: the usual export (what is new, or everything), or every award of the night or raid picked
-- in the loot history (found again by its key, so an award made since is in it).
local function exportModel()
  if not exportPick then return getExchange().exportModel(exportEverything) end
  local ids = ns.History.idsOf(historyModel().history, exportPick.kind, exportPick.key)
  return getExchange().exportModel(false, { ids = ids, label = exportPick.label })
end

-- The optional addon DungeonJournal (game/DungeonJournal.lua): read only, and only when the player has it. It tells the loot master's
-- window where an item drops, and /im dj checks what it holds.
local journal
local function getJournal()
  if not journal then journal = ns.Game.DungeonJournal.new() end
  return journal
end
local function journalSource(itemId)
  local source = getJournal().sourceOf(itemId)
  return source and (source.boss .. ", " .. source.dungeon) or nil
end

-- The drop log (core/DropLog.lua, game/DropWatch.lua): inside dungeons and raids it counts which creature or encounter dropped which
-- items, never who looted them, for the Raid Desk's drop lists. It listens from the moment the addon loads (ADDON_LOADED below).
local dropLog, dropWatch
local function getDropLog()
  if not dropLog then
    IntrepidManagerDB = IntrepidManagerDB or {}
    dropLog = ns.DropLog.new(IntrepidManagerDB)
  end
  return dropLog
end
local function getDropWatch()
  if not dropWatch then dropWatch = ns.Game.DropWatch.new({ log = getDropLog() }) end
  return dropWatch
end

-- Where an item drops, for the loot master's window: what this client's own loot windows saw, else DungeonJournal.
local function itemSource(itemId)
  local ok, seen = pcall(function() return getDropLog().sourceOf(itemId) end)
  if ok and seen then return seen end
  return journalSource(itemId)
end

-- /im dj [list]: what DungeonJournal holds. The check is kept in IntrepidManagerDB.dj (counts and true or false only) and reaches the
-- disk at the next /reload; "list" prints its dungeons.
local function runJournal(argument)
  local word = string.lower(string.match(argument or "", "^%s*(.-)%s*$"))
  local dj = getJournal()
  if word == "list" then
    local list = dj.dungeons()
    if #list == 0 then out("DungeonJournal isn't installed or isn't loaded.") return end
    for i, entry in ipairs(list) do
      out(i .. ". " .. entry.name .. ": " .. entry.bosses .. " bosses, " .. entry.items .. " items" .. (entry.partial and " (its list is incomplete)" or ""))
    end
    return
  end
  local result = dj.check(debugprofilestop)
  result.ranAt = time and time() or nil
  result.addonVersion = addonVersion()
  IntrepidManagerDB = IntrepidManagerDB or {}
  IntrepidManagerDB.dj = result
  if not result.present then
    out("DungeonJournal isn't installed or isn't loaded." .. (result.version and (" (version " .. result.version .. " is installed)") or ""))
  else
    out("DungeonJournal " .. (result.version or "?") .. ": " .. result.dungeons .. " dungeons, " .. result.bosses .. " bosses, " .. result.items
      .. " items (" .. result.partial .. " dungeons with an incomplete list). Read in " .. string.format("%.1f", result.ms or 0) .. " ms.")
    out("/im dj list shows them.")
  end
  out("Type /reload to save the check to a file.")
end

-- /im session [add, bags, bag, list, remove, start, results, end, decided], /im respond <item> <bis, up, os or pass> [note], /im offers: the council
-- session (game/CouncilSession.lua). Every client listens for offers from the moment the addon loads (see ADDON_LOADED below).
local getSync -- (below: the priority sync, told of every import)
local councilWindows -- the windows of the loot session and the main window (below)

local function getCouncil()
  if not council then
    IntrepidManagerDB = IntrepidManagerDB or {}
    council = ns.Game.CouncilSession.new({
      out = out, db = IntrepidManagerDB, version = addonVersion(), exchange = getExchange(), sourceOf = itemSource, seen = getSeen(),
    })
  end
  return council
end

-- The priority sync (net/PrioSync.lua, ADDON-004 as proposed): the copy of the night this addon holds goes to the guildmates who hold
-- an older one, and a newer one an officer holds comes in, by addon messages. The copy's text (the night string as it was pasted or
-- came in) is kept with the night, so it can be passed on. /im sync says what it knows. Nil until the game is restarted after
-- installing over 0.0.40 (newFilesLoaded).
local prioSync
local function keepText(text)
  if type(IntrepidManagerDB) == "table" and type(IntrepidManagerDB.night) == "table" then IntrepidManagerDB.night.text = text end
end
function getSync()
  if not newFilesLoaded() then return nil end
  if not prioSync then
    prioSync = ns.Net.PrioSync.new({
      out = out,
      held = function()
        local night = IntrepidManagerDB and IntrepidManagerDB.night
        if type(night) ~= "table" then return nil end
        return { id = night.id, at = night.at, text = night.text, importedAt = night.importedAt }
      end,
      officer = function(name) return getCouncil().atCouncilRank(name) end,
      import = function(text, result)
        local answer = getExchange().importNight(result, true)
        if answer.ok then
          keepText(text)
          if councilWindows then pcall(councilWindows.main.repaint) end
        end
        return answer
      end,
    })
  end
  return prioSync
end

-- The names Change winner offers in the loot history (ui/HistoryWindow): the night's roster (full names only), the group now and
-- every winner of the history, A to Z, then Disenchant and Guild bank.
local function historyNames()
  local list, known = {}, {}
  local function add(name)
    if type(name) ~= "string" or not string.match(name, "[^ ]") then return end
    local key = ns.Names.key(name)
    if not key or known[key] then return end
    known[key], list[#list + 1] = true, name
  end
  local okNight, night = pcall(function() return getExchange().night() end)
  for _, player in ipairs(okNight and type(night) == "table" and night.roster or {}) do
    if type(player.name) == "string" and type(player.surname) == "string" and string.match(player.surname, "[^ ]") then
      add(player.name .. " " .. player.surname)
    end
  end
  local okGroup, group = pcall(function() return getCouncil().groupNames() end)
  for _, name in ipairs(okGroup and type(group) == "table" and group or {}) do add(name) end
  for _, winner in ipairs(ns.History.winners(historyModel().history)) do
    if not ns.Game.Exchange.pseudoOf(winner.name) then add(winner.name) end
  end
  table.sort(list, function(a, b) return string.lower(a) < string.lower(b) end)
  add("Disenchant")
  add("Guild bank")
  return list
end

-- "1 award", "8 awards".
local function awardsText(count)
  return count == 1 and "1 award" or (string.format("%.0f", count) .. " awards")
end

-- Custom's name (ui/Confirm's text question), starting as today's date: then `chosen(name)`. `closed()` when it closes either way.
local function askLabel(windows, title, confirm, chosen, closed)
  local okLabel, label = pcall(function() return getExchange().defaultLabel() end)
  windows.text.ask({ title = title, text = okLabel and label or "", maxLetters = ns.Game.Exchange.LABEL_MAX, confirm = confirm },
    chosen, closed)
end

-- A choice from an award's menu in the loot history (ui/HistoryWindow's edit): Change winner and Decided by at once, Take back and
-- Delete after a yes, Log this practice after asking where (the night loaded, Custom, or a new night first). `done()` when the
-- question closes (the window's mark goes).
local function historyEdit(windows, action, row, value, done)
  local session = getCouncil()
  local what = tostring(row.item) .. " - " .. tostring(row.to)
  if action == "winner" or action == "decision" then
    session.editAward(row.id, action, value)
    if done then done() end
  elseif action == "takeback" then
    windows.choice.ask({ title = "Take back this award?", lines = { what }, choices = { { id = "yes", label = "Take back" } } },
      function() session.editAward(row.id, "takeback") end, done)
  elseif action == "delete" then
    windows.choice.ask({ title = "Delete this practice award?", lines = { what }, choices = { { id = "yes", label = "Delete" } } },
      function() session.editAward(row.id, "delete") end, done)
  elseif action == "deleteAll" then
    local count = 0
    for _, other in ipairs(historyModel().history.rows) do
      if other.practice and other.session == row.session then count = count + 1 end
    end
    local awards = awardsText(count)
    windows.choice.ask({ title = "Delete this practice?", lines = { awards }, choices = { { id = "yes", label = "Delete " .. awards } } },
      function() session.deletePractice(row.session) end, done)
  elseif action == "log" then
    local named = false -- (Custom asks the name next: the mark stays until that closes)
    windows.choice.ask(getExchange().logQuestion(), function(id)
      if id == "import" then
        windows.import.open(importModel())
      elseif id == "date" then
        named = true
        askLabel(windows, "Custom", "Log it", function(name) session.logPractice(row.session, "date", name) end, done)
      else
        session.logPractice(row.session, id)
      end
    end, function()
      if not named and done then done() end
    end)
  elseif done then
    done()
  end
end

-- The words Delete this session asks to have typed.
local DELETE_WORDS = "delete this session"

-- A choice from the menu of a night or a raid in the loot history (ui/HistoryWindow's group): Rename asks the name, Delete this
-- session asks for the words typed. `pick` = { kind, key, name, ids, count }.
local function historyGroup(windows, action, pick, done)
  local session = getCouncil()
  if action == "rename" then
    windows.text.ask({ title = "Rename", lines = { awardsText(pick.count) }, text = pick.name or "",
      maxLetters = ns.Game.Exchange.LABEL_MAX, confirm = "Rename" },
      function(name) session.renameGroup(pick.ids, name) end, done)
  elseif action == "deleteGroup" then
    windows.text.ask({
      title = "Delete this session?", warnings = { tostring(pick.name) .. ": " .. awardsText(pick.count) },
      lines = { "Type " .. DELETE_WORDS }, text = "", maxLetters = 40, match = DELETE_WORDS, confirm = "Delete",
    }, function() session.deleteGroup(pick.ids) end, done)
  elseif done then
    done()
  end
end

-- The windows (ui/MainWindow, ui/SessionPanel, ui/BagPicker, ui/ResponseFrame, ui/VotingWindow and the others) sit on the session above.
-- They are made when first needed: the session tells them through its hooks, an offer from the loot master opens the raider's frame by
-- itself (and the voting window, in a session with a council), and /im (or /im show, the minimap button, the key) opens the main window.
-- The main window has a tab for each part of the addon: the loot master's session panel, the loot history and the version list are
-- docked in its tabs (they open the main window on their tab), while the import, export, drops, answer, voting, bag picker and confirm
-- windows stay windows of their own, and so does the question at the start of a session (what its awards are filed under).
-- (councilWindows is declared above the priority sync, which repaints the main window when a copy comes in)
local dropsChoice, dropsModel, repaintDrops -- the drops window's choice, view-model and repaint (/im drops, below)
local runDrops, deskModel, openExport, setMinimapShown -- (below)
-- The main window is new in 0.0.29 and not seen in the game yet. If the game refuses something in it, it is replaced by this stand-in:
-- the loot session, history and version windows then open as windows of their own, as in 0.0.28, /im opens the loot session window
-- and says why, and the raider's answer and voting windows are made all the same.
local function mainStandIn(windows, session, err)
  local stand = {}
  function stand.dock() return nil end
  function stand.ready() end
  function stand.repaint() end
  function stand.refreshTabs() end
  function stand.open()
    out("the main window could not be made (" .. tostring(err) .. "): /im help lists the typed commands.")
    windows.panel.update(session.masterModel())
    windows.panel.show()
  end
  stand.toggle = stand.open
  return stand
end

local function getCouncilWindows()
  if councilWindows then return councilWindows end
  IntrepidManagerDB = IntrepidManagerDB or {}
  IntrepidManagerDB.positions = IntrepidManagerDB.positions or {}
  IntrepidManagerDB.settings = IntrepidManagerDB.settings or {}
  local settings = IntrepidManagerDB.settings
  local session = getCouncil()
  local kit = ns.UI.Kit.new({
    density = "compact", chrome = "stock", positions = IntrepidManagerDB.positions,
    onError = function(err) out("window error: " .. tostring(err)) end,
  })
  local windows = {}
  local mainMade, main = pcall(ns.UI.MainWindow.new, kit, {
    refresh = {
      session = function() windows.panel.update(session.masterModel()) end,
      history = function() windows.history.update(historyModel()) end,
      group = function() windows.versions.update(session.versionsModel()) end,
    },
    deskModel = function() return deskModel() end,
    prioritiesModel = function(state) return prioritiesModel(state) end,
    importNight = function() windows.import.open(importModel()) end,
    exportAwards = function() openExport() end,
    drops = function() runDrops("") end,
    councilModel = session.councilModel,
    settingsModel = function()
      local quick
      if audience().lootMaster then
        local ok, kept = pcall(session.quickModel)
        quick = { on = ok and kept ~= nil, choice = ok and kept and kept.choice or nil, label = ok and kept and kept.label or nil }
      end
      return { minimapShown = not settings.minimapHidden, version = addonVersion(), quick = quick }
    end,
    minimap = function(shown) setMinimapShown(shown) end,
    quickReset = function() session.resetQuick() end,
    audience = audience,
    -- The two buttons at the bottom right: the answer window and the voting window again, or why there is nothing to show.
    answers = function()
      local model = session.offerModel()
      if #model.rows == 0 then
        return "Nothing is on offer right now."
      end
      windows.offers.update(model)
      windows.offers.show()
    end,
    voting = function()
      local model = session.votingModel()
      if not model.sid then
        return "No vote is open."
      end
      windows.voting.update(model)
      windows.voting.show()
    end,
  }, { settings = settings })
  if mainMade and main then
    windows.main = main
  else
    out("window error: " .. tostring(main))
    windows.main = mainStandIn(windows, session, main)
  end
  windows.picker = ns.UI.BagPicker.new(kit, {
    rows = function(all) return session.scanBags(all) end,
    add = function(rows) session.addRows(rows) end,
  })
  windows.panel = ns.UI.SessionPanel.new(kit, {
    model = session.masterModel, rows = session.rowsModel,
    bags = function() windows.picker.show() end,
    remove = session.removeItem, start = function(seconds) session.start(tostring(seconds)) end,
    finish = session.finish, reset = session.reset, award = session.award, unaward = session.unaward, trade = session.trade,
    decide = session.decide,
    versions = session.versions, vote = function(n, who) session.vote(n, who, nil, true) end,
    importNight = function() windows.import.open(importModel()) end,
    exportAwards = function()
      exportPick = nil
      windows.export.open(exportModel())
    end,
    history = function() windows.history.open(historyModel()) end,
  }, { dock = windows.main.dock("session") })
  windows.versions = ns.UI.VersionWindow.new(kit, { model = session.versionsModel, check = session.checkVersions },
    { dock = windows.main.dock("group") })
  windows.voting = ns.UI.VotingWindow.new(kit, {
    model = session.votingModel, rows = session.votingRows, vote = function(n, who) session.vote(n, who, nil, true) end,
  })
  -- The night from the Raid Desk, and the awards back to it (docs/spec/exchange-v0.md). The import window shows the new night at once.
  windows.import = ns.UI.ImportWindow.new(kit, {
    import = function(text, result)
      local answer = getExchange().importNight(result)
      if answer.ok then
        keepText(text)
        local sync = getSync()
        if sync then pcall(sync.imported) end -- (the guild hears of the new copy)
      end
      windows.import.update(importModel())
      windows.main.repaint() -- the Raid Desk tab, when it is on screen, says which night the addon has now
      return answer
    end,
  })
  windows.export = ns.UI.ExportWindow.new(kit, {
    everything = function(on)
      exportEverything, exportPick = on, nil
      windows.export.update(exportModel())
    end,
    done = function()
      out(InCombatLockdown and InCombatLockdown() and "Type /reload when the fight is over, so the game writes your awards to its file."
        or "Type /reload so the game writes your awards to its file.")
    end,
  })
  windows.history = ns.UI.HistoryWindow.new(kit, {
    export = function(pick)
      exportPick = pick
      windows.export.open(exportModel())
    end,
    names = historyNames,
    edit = function(action, row, value, done) historyEdit(windows, action, row, value, done) end,
    group = function(action, pick, done) historyGroup(windows, action, pick, done) end,
  }, { dock = windows.main.dock("history") })
  -- The drops window's boxes change the choice (kept in memory for the game session) and the string at once.
  windows.drops = ns.UI.DropsWindow.new(kit, {
    journal = function(on)
      dropsChoice.includeJournal = on
      windows.drops.update(dropsModel())
    end,
    logZones = function(on)
      dropsChoice.logZones = on
      windows.drops.update(dropsModel())
    end,
    dungeon = function(name, on)
      if type(name) ~= "string" then return end
      dropsChoice.dungeons[name] = on and true or nil
      if dropsChoice.typed == name then dropsChoice.typed = false end -- the loot master's own tick now: remembered
      windows.drops.update(dropsModel())
    end,
  })
  -- The question at the start of a session with no night loaded or an old one: what its awards are filed under (ui/Confirm's choice).
  windows.choice = ns.UI.Confirm.newChoice(kit)
  -- The question answered in a box: Custom's name, Rename, and the words Delete this session asks for.
  windows.text = ns.UI.Confirm.newText(kit)
  windows.offers = ns.UI.ResponseFrame.new(kit, {
    model = session.offerModel,
    answer = function(sid, n, code) session.answer(n, code, nil, sid) end,
    note = function(sid, n, text) session.setNote(sid, n, text) end,
  })
  -- every docked window is in: the main window takes the size of the largest
  local readied, why = pcall(windows.main.ready)
  if not readied then out("window error: " .. tostring(why)) end
  councilWindows = windows
  return windows
end

-- What the session tells the windows. They are only made when something needs one, and only repainted when they are on screen.
local function wireCouncilWindows()
  local session = getCouncil()
  local function repaintPanel()
    if councilWindows and councilWindows.panel.isShown() then councilWindows.panel.update(session.masterModel()) end
  end
  local function repaintOffers()
    if councilWindows and councilWindows.offers.isShown() then councilWindows.offers.update(session.offerModel()) end
  end
  local hooks = session.hooks
  hooks.onOffer = function()
    local windows = getCouncilWindows()
    windows.offers.update(session.offerModel())
    windows.offers.show()
  end
  hooks.onOfferChanged = repaintOffers
  -- A session with a council: the voting window opens with the answer window, and every answer, vote or award repaints the windows
  -- that show votes.
  hooks.onVotingOpen = function()
    local windows = getCouncilWindows()
    windows.voting.update(session.votingModel())
    windows.voting.show()
  end
  hooks.onVotes = function()
    repaintPanel()
    if councilWindows and councilWindows.voting.isShown() then councilWindows.voting.update(session.votingModel()) end
  end
  -- A session of our own began or went (the loot master's tabs follow it), or the guild told the player's rank. The drops window,
  -- when it is on screen, shows or hides its DungeonJournal picker with them (repaintDrops, below).
  local function refreshTabs()
    if councilWindows then councilWindows.main.refreshTabs() end
    repaintDrops()
  end
  hooks.onQueueChanged = function()
    refreshTabs()
    repaintPanel()
  end
  hooks.onAudience = refreshTabs
  hooks.onQuickChanged = function()
    if councilWindows then councilWindows.main.repaint() end
  end
  hooks.onSessionStarted = repaintPanel
  -- Start with no night loaded or an old one asks first what the session's awards are filed under: its raid, a new night (the import
  -- window opens and nothing starts), or Custom (no raid: a name, which starts as the date). Cancel or Escape starts nothing.
  -- The box Quick Session Mode at its bottom keeps the answer for the Starts that follow (game/CouncilSession).
  hooks.onFilingChoice = function(request)
    local windows = getCouncilWindows()
    windows.choice.ask(request.question, function(id, quick)
      if id == "import" then
        windows.import.open(importModel())
      elseif id == "date" then
        askLabel(windows, "Custom", "Start", function(name) request.choose("date", name, quick) end)
      else
        request.choose(id, nil, quick)
      end
    end)
  end
  hooks.onResponse = repaintPanel
  hooks.onHello = repaintPanel
  -- An award or a delivery changes the awards string: the export window, when it is on screen, shows the new one.
  local function repaintExport()
    if councilWindows and councilWindows.export.isShown() then councilWindows.export.update(exportModel()) end
    if councilWindows and councilWindows.history.isShown() then councilWindows.history.update(historyModel()) end
    if councilWindows then councilWindows.main.repaint() end -- the Raid Desk tab counts the awards to export
  end
  hooks.onAwarded = function()
    repaintPanel()
    repaintExport()
  end
  -- An award heard from another loot master's session went into the loot history.
  hooks.onSeen = function()
    if councilWindows and councilWindows.history.isShown() then councilWindows.history.update(historyModel()) end
  end
  hooks.onGiven = hooks.onAwarded
  hooks.onEnd = function()
    repaintPanel()
    repaintOffers()
  end
  -- Every offer is over (the time ran out or the loot master ended the session): the answer window shows what was answered for a
  -- moment and closes by itself.
  hooks.onOffersClosed = function()
    if not councilWindows then return end
    councilWindows.offers.update(session.offerModel())
    C_Timer.After(2, function()
      if councilWindows and session.openOffers() == 0 then councilWindows.offers.hide() end
    end)
  end
  hooks.onOpen = function()
    local windows = getCouncilWindows()
    windows.panel.update(session.masterModel())
    windows.panel.show()
  end
  -- The versions heard changed (an announce, an answer to the check, the group): repaint the version window when it is on screen.
  hooks.onVersions = function()
    if councilWindows and councilWindows.versions.isShown() then councilWindows.versions.update(session.versionsModel()) end
  end
  hooks.onVersionsOpen = function()
    local windows = getCouncilWindows()
    windows.versions.update(session.versionsModel())
    windows.versions.show()
  end
end

-- /im drops [list, all, <numbers> or dj <dungeon>]: the drops string for the Raid Desk's drop list import (core/Drops.lua), in the drops
-- window. Which of the drop log's zones it holds is remembered until the next /im drops. The window's boxes are remembered for the
-- game session, in memory only (never in the saved variables): whether the drop log's zones are in the string (logZones: ticked again
-- by /im drops, all, <numbers> and Drop list; /im drops dj clears it), "Add DungeonJournal's lists" (includeJournal) and the dungeons
-- ticked in the DungeonJournal picker (dungeons: the journal's name -> true; /im drops dj ticks its dungeon alone). The dungeons ticked
-- go into the string while the picker shows, and without it only after /im drops dj (typed: that dungeon's name): a player who sees no
-- picker gets the window as it was before it. The dungeon /im drops dj ticked is for its window only, as before the picker: the next
-- /im drops, all, <numbers> or Drop list clears it again, unless its line in the picker was clicked since.
local DAY = 86400
local LAST_DAYS = "seen in the last 7 days"
dropsChoice = { days = 7, scope = LAST_DAYS, includeJournal = false, logZones = true, dungeons = {}, typed = false }

-- Whether the drops window shows its DungeonJournal picker: to the loot master's tools (the Raid Desk tab's audience: the council's
-- guild rank, Officer Alt, or higher, or a session of their own), when DungeonJournal is loaded.
local function dropsPicker(dj)
  return dj.available() and audience().lootMaster == true
end

local function journalOptions(dj)
  return { version = dj.version(), zoneFor = function(name)
    local found = dj.find(name)
    return found and dj.zone(found) or nil
  end }
end

-- Whether the drops window was last built with its picker (repaintDrops).
local dropsPickerBuilt = false

-- The drops window's view-model: the drop log's zones (unless left out), the dungeons ticked as zones of their own (A to Z, after
-- them), and the picker's lines when the picker shows.
function dropsModel()
  local dj = getJournal()
  local at = GetServerTime()
  local journalOn = dj.available()
  local picker = dropsPicker(dj)
  dropsPickerBuilt = picker
  local lines = ns.Drops.journalRows(journalOn and dj.dungeons() or {}, dropsChoice.dungeons)
  local extra = {}
  for _, line in ipairs(lines) do
    local zone = (picker or dropsChoice.typed) and line.ticked and dj.zone(line.name)
    if zone then extra[#extra + 1] = zone end
  end
  local keys = dropsChoice.keys
  if not dropsChoice.logZones then keys = {} end
  local options = {
    at = at, id = ns.Ids.dropsId(at, random), version = addonVersion(),
    dateOf = function(t) return date("!%Y-%m-%d", t) end,
    keys = keys, extra = extra,
  }
  if not keys and dropsChoice.days then options.since = at - dropsChoice.days * DAY end
  if journalOn and (dropsChoice.includeJournal or #extra > 0) then
    options.journal = journalOptions(dj)
    if not dropsChoice.includeJournal then options.journal.zoneFor = nil end
  end
  pcall(getDropLog().settle, at) -- the corpses held for their rolls longer than the wait count as creatures now
  local model, counts = ns.Drops.build(getDropLog().store(), options)
  local vm = {
    zones = counts.zones - counts.dungeons, dungeons = counts.dungeons, sources = counts.sources, seen = counts.seen,
    journal = counts.journal, scope = dropsChoice.scope, logZones = dropsChoice.logZones,
    journalAvailable = journalOn, includeJournal = dropsChoice.includeJournal and journalOn,
    picker = picker and lines or nil,
  }
  if counts.zones > 0 then vm.text = ns.Drops.encode(model) end
  return vm
end

-- The player's audience may have changed (a session of their own began or went, or the guild told the rank): the drops window on
-- screen is built again only when its picker shows or goes. Otherwise it keeps its string, so that a queue change does not take the
-- loot master's selection of the string away.
function repaintDrops()
  if councilWindows and councilWindows.drops.isShown() and dropsPicker(getJournal()) ~= dropsPickerBuilt then
    councilWindows.drops.update(dropsModel())
  end
end

local function openDrops()
  local vm = dropsModel()
  getCouncilWindows().drops.open(vm)
  return vm
end

function runDrops(argument)
  local text = string.match(argument or "", "^%s*(.-)%s*$")
  local word, rest = string.match(text, "^(%S*)%s*(.-)$")
  word = string.lower(word or "")
  local zones = getDropLog().zones()
  if word == "list" then
    if #zones == 0 then
      out("The drop log is empty. It records loot windows inside dungeons and raids.")
      return
    end
    for i, zone in ipairs(zones) do
      out(i .. ". " .. zone.name .. " (" .. zone.kind .. (zone.players and (", " .. zone.players .. " players") or "") .. "): "
        .. zone.creatures .. (zone.creatures == 1 and " creature" or " creatures") .. ", " .. zone.bosses .. (zone.bosses == 1 and " boss" or " bosses")
        .. ", " .. zone.items .. (zone.items == 1 and " item" or " items") .. (zone.last and (", last seen " .. date("!%Y-%m-%d", zone.last)) or ""))
    end
    out("/im drops 1 3 exports those zones; /im drops all exports every zone.")
    return
  end
  -- The drop log's zones, ticked again (the dungeons ticked in the picker stay ticked; without the picker they stay out of the
  -- string), and the dungeon /im drops dj ticked cleared again.
  local function logZones(keys, days, scope)
    if dropsChoice.typed then dropsChoice.dungeons[dropsChoice.typed] = nil end
    dropsChoice.keys, dropsChoice.days, dropsChoice.scope, dropsChoice.logZones, dropsChoice.typed = keys, days, scope, true, false
  end
  if word == "" then
    logZones(nil, 7, LAST_DAYS)
  elseif word == "all" then
    logZones(nil, nil, "(all of them)")
  elseif word == "dj" then
    local dj = getJournal()
    if not dj.available() then
      out("DungeonJournal isn't installed or isn't loaded.")
      return
    end
    local found = dj.find(rest)
    local zone = found and dj.zone(found)
    if not zone then
      out("DungeonJournal has no dungeon called '" .. string.sub(string.gsub(rest, "|", ""), 1, 40) .. "'. /im dj list shows them.")
      return
    end
    -- that dungeon alone, as before the picker; ticking the drop log's box adds the zones of the last 7 days
    dropsChoice.keys, dropsChoice.days, dropsChoice.scope, dropsChoice.logZones, dropsChoice.typed = nil, 7, LAST_DAYS, false, found
    dropsChoice.dungeons = { [found] = true }
  elseif string.find(text, "^[%d%s,]+$") then
    local keys = {}
    for n in string.gmatch(text, "%d+") do
      local zone = zones[tonumber(n)]
      if not zone then
        out("There is no zone " .. n .. ". /im drops list shows them.")
        return
      end
      keys[#keys + 1] = zone.key
    end
    logZones(keys, nil, "picked")
  else
    out("/im drops exports the zones seen in the last 7 days; /im drops list numbers the zones; /im drops 1 3 exports those; /im drops all every zone; /im drops dj <dungeon> DungeonJournal's list of one dungeon.")
    return
  end
  local vm = openDrops()
  out(ns.UI.DropsWindow.summary(vm))
end

-- What the Raid Desk tab of the main window shows: the night in the addon, what /im export would hold, and what the drop log holds.
function deskModel()
  local night = importModel()
  local vm = getExchange().exportModel(exportEverything)
  local zones = getDropLog().zones()
  local since, recent = GetServerTime() - 7 * DAY, 0
  for _, zone in ipairs(zones) do
    if (zone.last or 0) >= since then recent = recent + 1 end
  end
  return {
    night = night.current, sessionOpen = night.sessionOpen,
    awards = { count = vm.count, new = vm.new, changed = vm.changed, hasNight = vm.hasNight, everything = vm.everything, left = vm.left },
    drops = { zones = #zones, recent = recent },
  }
end

-- /im export (and Export awards in the Raid Desk tab): the export window with what is new, or everything when its box is ticked.
function openExport()
  exportPick = nil
  local vm = exportModel()
  out(vm.count == 0 and "No awards to export yet." or (vm.count .. (vm.count == 1 and " award" or " awards") .. " to export."))
  getCouncilWindows().export.open(vm)
end

-- /im history [words]: the loot history window, with the words in its search box. /im history stats: how many awards the history
-- holds, how long building and searching it takes, and how much memory the addon uses, also kept in the saved file (historyStats)
-- so that the loot owner can watch whether keeping Exchange.MAX_LOG awards is too much.
local function addonMemory()
  if not (UpdateAddOnMemoryUsage and GetAddOnMemoryUsage) then return nil end
  local ok, kilobytes = pcall(function()
    UpdateAddOnMemoryUsage()
    return GetAddOnMemoryUsage(ADDON)
  end)
  if ok and type(kilobytes) == "number" then return kilobytes end
  return nil
end

local function runHistory(argument)
  local text = string.match(argument or "", "^%s*(.-)%s*$")
  if string.lower(text) == "stats" then
    local started = debugprofilestop()
    local vm = historyModel()
    ns.History.search(vm.history, "a", nil)
    local ms = debugprofilestop() - started
    local rows = vm.history.rows
    local memory = addonMemory()
    IntrepidManagerDB.historyStats = {
      at = GetServerTime(), awards = #rows, raids = #vm.history.raids, ms = math.floor(ms * 10 + 0.5) / 10,
      memoryKB = memory and math.floor(memory + 0.5) or nil, limit = vm.limit, addonVersion = addonVersion(),
    }
    out("History: " .. #rows .. " awards in " .. #vm.history.raids .. " raids" .. (#rows > 0 and (", since " .. rows[#rows].day) or "")
      .. " (the limit is " .. vm.limit .. "). Built and searched in " .. string.format("%.1f", ms) .. " ms."
      .. (memory and (" The addon uses " .. string.format("%.0f", memory) .. " KB of memory.") or ""))
    out("Type /reload to save these numbers to the file.")
    return
  end
  getCouncilWindows().history.open(historyModel(text))
end

-- /im msgtest [run, stop or clear]: measures addon messages between two clients in a group (net/MsgTest.lua). The client that does
-- not run it still listens and answers from the start (see ADDON_LOADED below), so the second client needs no command.
local msgtest
local function getMsgTest()
  if not msgtest then
    IntrepidManagerDB = IntrepidManagerDB or {}
    msgtest = ns.Net.MsgTest.new({ out = function(text) out(text) end, db = IntrepidManagerDB })
  end
  return msgtest
end

-- /im facts [label]: opens the sample windows, measures what the game's own widgets and fonts and those windows really are
-- (ui/Facts.lua) and keeps the result in IntrepidManagerDB.facts. Like the self-test, it reaches the disk at the next /reload.
local function runFacts(argument)
  if InCombatLockdown and InCombatLockdown() then
    out("Not in combat, please. Try again when the fight is over.")
    return
  end
  local label = string.match(argument or "", "^%s*(.-)%s*$")
  label = string.sub(string.gsub(label, "[^%w_-]+", "_"), 1, 24) -- it ends up in a folder name
  local current = getDemo()
  local frames = current.showAll()
  out("Measuring the game's widgets and the sample windows. This takes a couple of seconds.")
  local result = ns.UI.Facts.run({
    windows = frames,
    done = function(finished)
      current.hideAll()
      for _, line in ipairs(ns.UI.Facts.summary(finished)) do out(line) end
      out("Type /reload to save the results to a file.")
    end,
  })
  result.version = addonVersion()
  result.label = label ~= "" and label or nil
  result.ranAt = time and time() or nil
  IntrepidManagerDB.facts = result
  IntrepidManagerDB.run = label ~= "" and { label = label } or nil
end

-- /im help: every typed command. The test tools (selftest, facts, inspect, msgtest, loot, rolltest, window, dj) are typed commands only; the rest
-- is also in the main window. A raider (not the council's guild rank or higher, and no session of their own) is told only the commands
-- a raider uses; the others still work.
local function raiderHelpText()
  return "version " .. addonVersion() .. ". Commands: /im (opens or closes the main window: History, Priorities, Group and Settings), /im show (opens it), /im help (this list), /im version, /im offers (what is on offer), /im respond <item> <bis, up, os or pass> [note], /im votes (the voting window), /im council, /im versions, /im history [words], /im sync (your copy of the priorities)"
end

local function helpText()
  if not audience().lootMaster then return raiderHelpText() end
  return "version " .. addonVersion() .. ". Commands: /im (opens or closes the main window: Loot session, History, Priorities, Raid Desk, Group and Settings), /im show (opens it), /im help (this list), /im version, /im selftest [label], /im window [main, session, import, export, history, voting, icons, picker or confirm] [roomy] [flat], /im facts [label], /im inspect, /im msgtest [run, guild, stop or clear], /im loot [give, sweep or stop], /im rolltest [pass, need, arm, confirm, off, optout, method or report], /im session [add, bags, start, results, end or decided], /im respond, /im offers, /im vote <item> <name>, /im votes, /im council, /im award <item> <name>, /im trade <name>, /im versions, /im import, /im export, /im dj [list], /im drops [list, all, <numbers> or dj <dungeon>], /im history [words or stats], /im sync [send]"
end

-- The key binding (Bindings.xml) and the minimap button: the main window opens on the tab picked last, or closes. The names the game's
-- Key Bindings list shows come from the two BINDING_ globals.
function IntrepidManager_ToggleMain()
  local ok, err = pcall(function() getCouncilWindows().main.toggle() end)
  if not ok then out("error: " .. tostring(err)) end
end
BINDING_HEADER_INTREPIDMANAGER = "Intrepid Manager"
BINDING_NAME_INTREPIDMANAGER_TOGGLE = "Open or close Intrepid Manager"

-- The minimap button (ui/MinimapButton.lua), made at login; IntrepidManagerDB.settings keeps its angle and whether it is hidden (the
-- box in the Settings tab). Without a minimap there is no button, and the window still opens from /im and the key.
local minimapButton
function setMinimapShown(shown)
  IntrepidManagerDB = IntrepidManagerDB or {}
  IntrepidManagerDB.settings = IntrepidManagerDB.settings or {}
  if minimapButton then
    minimapButton.setHidden(not shown)
  else
    IntrepidManagerDB.settings.minimapHidden = (not shown) or nil
  end
end

local function makeMinimapButton()
  if minimapButton then return end
  IntrepidManagerDB = IntrepidManagerDB or {}
  IntrepidManagerDB.settings = IntrepidManagerDB.settings or {}
  local made, button = pcall(ns.UI.MinimapButton.new, {
    settings = IntrepidManagerDB.settings, toggle = IntrepidManager_ToggleMain,
    onError = function(err) out("minimap button: " .. tostring(err)) end,
  })
  if made then
    minimapButton = button
  else
    -- a button the game refused halfway is hidden, not left half made on the minimap
    local half = _G.IntrepidManagerMinimapButton
    if type(half) == "table" and half.Hide then pcall(half.Hide, half) end
    error(button, 0)
  end
end

local function handle(input)
  local command, argument = string.match(input or "", "^%s*(%S*)%s*(.-)%s*$")
  command = string.lower(command or "")
  if command == "" then
    getCouncilWindows().main.toggle() -- the same as the minimap button and the key (the loot owner, 2026-11-15)
  elseif command == "show" then
    getCouncilWindows().main.open()
  elseif command == "help" then
    out(helpText())
  elseif command == "version" then
    out("version " .. addonVersion())
  elseif command == "selftest" then
    runSelfTest(argument)
  elseif command == "window" then
    getDemo().open(argument)
  elseif command == "facts" then
    runFacts(argument)
  elseif command == "inspect" then
    getInspect().run()
  elseif command == "msgtest" then
    getMsgTest().command(argument)
  elseif command == "rolltest" then
    getRollTest().command(argument)
  elseif command == "sync" then
    local sync = getSync()
    if not sync then
      out(RESTART)
    elseif argument == "send" then
      sync.imported()
      out("the guild hears in a few seconds which copy of the priorities you hold.")
    else
      for _, line in ipairs(sync.status(GetServerTime())) do out(line) end
    end
  elseif command == "loot" then
    getLoot().command(argument)
  elseif command == "session" then
    getCouncil().command(argument)
  elseif command == "versions" then
    getCouncil().versions()
  elseif command == "respond" then
    getCouncil().respond(argument)
  elseif command == "vote" then
    getCouncil().voteCommand(argument)
  elseif command == "votes" then
    getCouncil().openVoting()
  elseif command == "council" then
    getCouncil().councilCommand(argument)
  elseif command == "import" then
    getCouncilWindows().import.open(importModel())
  elseif command == "export" then
    openExport()
  elseif command == "award" then
    getCouncil().awardCommand(argument)
  elseif command == "trade" then
    getCouncil().tradeCommand(argument)
  elseif command == "dj" then
    runJournal(argument)
  elseif command == "drops" then
    runDrops(argument)
  elseif command == "history" then
    runHistory(argument)
  elseif command == "offers" then
    getCouncil().offers()
    local windows = getCouncilWindows()
    windows.offers.update(getCouncil().offerModel())
    windows.offers.show()
  else
    out(helpText())
  end
end

SLASH_INTREPIDMANAGER1 = "/im"
SLASH_INTREPIDMANAGER2 = "/intrepidmanager"
SlashCmdList["INTREPIDMANAGER"] = function(input)
  -- Never let an error here reach the player mid-raid.
  local ok, err = pcall(handle, input)
  if not ok then out("error: " .. tostring(err)) end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:SetScript("OnEvent", function(_, event, name, reloading)
  if event == "PLAYER_ENTERING_WORLD" then
    -- (name is isInitialLogin here: a login clears Quick Session Mode, a /reload keeps it)
    local ok, err = pcall(function() getCouncil().entered(name == true, reloading == true) end)
    if not ok then out("the login could not be told to the loot session: " .. tostring(err)) end
  elseif event == "PLAYER_LOGIN" then
    local ok, err = pcall(makeMinimapButton)
    if not ok then out("the minimap button could not be made: " .. tostring(err)) end
    -- A loot session (the loot master's, or a raider's offers) kept across a /reload, a disconnect or a logout comes back
    -- (game/CouncilSession.lua): the main window opens on Loot session, or the answer and voting windows open, by the session's hooks.
    local restored, why = pcall(function() getCouncil().restore() end)
    if not restored then out("the saved loot session could not be brought back: " .. tostring(why)) end
  elseif event == "ADDON_LOADED" and name == ADDON then
    IntrepidManagerDB = IntrepidManagerDB or {}
    IntrepidManagerDB.schema = IntrepidManagerDB.schema or 1
    IntrepidManagerDB.addonVersion = addonVersion() -- so a saved file says which build wrote it
    local ok, err = pcall(function() getMsgTest().listen() end)
    if not ok then out("message test could not start listening: " .. tostring(err)) end
    local lootOk, lootErr = pcall(function() getLoot().listen() end)
    if not lootOk then out("the loot test could not start listening: " .. tostring(lootErr)) end
    local dropsOk, dropsErr = pcall(function() getDropWatch().listen() end)
    if not dropsOk then out("the drop log could not start listening: " .. tostring(dropsErr)) end
    -- (after the drop log: it reads each roll's item before this test may answer the roll)
    local rollOk, rollErr = pcall(function() getRollTest().listen() end)
    if not rollOk then out("the roll test could not start listening: " .. tostring(rollErr)) end
    local councilOk, councilErr = pcall(function()
      getCouncil().listen()
      wireCouncilWindows()
    end)
    if not councilOk then out("the council session could not start listening: " .. tostring(councilErr)) end
    if not newFilesLoaded() then
      out(RESTART)
    else
      local syncOk, syncErr = pcall(function() getSync().listen() end)
      if not syncOk then out("the priority sync could not start listening: " .. tostring(syncErr)) end
    end
  end
end)
