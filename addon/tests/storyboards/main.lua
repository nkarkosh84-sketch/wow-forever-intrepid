-- The main window (/im, /im show, the minimap button, a key): one picture of each of its five tabs, the line a button writes when it
-- has nothing to show, the same window roomy, and the minimap button. The windows are the addon's real code (IntrepidManager/ui/): the
-- loot session panel, the loot history and the version list docked in the main window as the addon docks them; the models are
-- invented (ui/Sample.lua). Invented names only.

local FILES = { "core/Names", "core/Council", "core/History", "core/PriorityView", "ui/Kit", "ui/Sample", "ui/Confirm", "ui/SessionPanel", "ui/HistoryWindow",
  "ui/VersionWindow", "ui/MainWindow", "ui/MinimapButton" }

return function(story)
  story.describe("Main window",
    "One window with a tab for each part of the addon, along the bottom: Loot session, History, Priorities, Raid Desk, Group and Settings. "
    .. "Answer window and Voting window, bottom right on every tab, open those two windows "
    .. "again. The minimap button opens and closes it; it can be dragged around the minimap. Since 0.0.33 Loot session and Raid Desk "
    .. "show only for the guild rank Officer Alt and higher (or a session of one's own): a raider's window has History, Group and "
    .. "Settings, and their History holds the awards announced in the sessions they were in.")

  local NOW = 1796866200 -- 2026-12-10 01:30 UTC

  -- extra (optional): audience (what the window is told of the player), raider (the history as a raider's: the same awards, seen in
  -- Bram Tollet's sessions, and no Export).
  local function open(options, change, extra)
    extra = extra or {}
    local game = story.reset({})
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local Sample = ns.UI.Sample
    local kit = ns.UI.Kit.new(options or {})
    local panelModel, panelRows = Sample.master()
    if change then change(panelModel, Sample, panelRows) end
    local log = Sample.historyLog(NOW)
    if extra.raider then
      for _, award in ipairs(log) do award.seen, award.master, award.delivery, award.decision = true, "Bram Tollet", nil, nil end
    end
    local docked = {}
    local main = ns.UI.MainWindow.new(kit, {
      refresh = {
        session = function() docked.session.update(panelModel) end,
        history = function()
          docked.history.update({
            history = ns.History.build(log, function(at) return os.date("!*t", at) end), year = 2026, limit = 10000,
            today = ns.History.dayNumber(2026, 12, 10), exporter = not extra.raider,
          })
        end,
        group = function() docked.group.update(Sample.versions()) end,
      },
      audience = extra.audience and function() return extra.audience end or nil,
      deskModel = Sample.desk,
      prioritiesModel = Sample.priorities,
      councilModel = function() return Sample.council() end,
      settingsModel = function()
        return { rank = "Officer Alt", minimapShown = true, version = "0.0.29",
          quick = not extra.raider and { on = true, choice = "date", label = "Alt run" } or nil }
      end,
      answers = function() return "Nothing is on offer right now." end,
    }, { settings = {} })
    docked.session = ns.UI.SessionPanel.new(kit, { model = function() return panelModel end, rows = function(n) return panelRows[n] or {} end },
      { dock = main.dock("session") })
    docked.history = ns.UI.HistoryWindow.new(kit, {}, { dock = main.dock("history") })
    docked.group = ns.UI.VersionWindow.new(kit, { model = Sample.versions }, { dock = main.dock("group") })
    main.ready()
    main.open()
    return main, game, ns, kit
  end

  local main, game = open()
  story.snap("Loot session: the loot master's panel in its tab, a session running")

  game.fire(main.parts.tabs[2].button, "OnClick", "LeftButton")
  story.snap("History: the loot master's own awards and the ones they saw, with Export")

  game.fire(main.parts.tabs[3].button, "OnClick", "LeftButton")
  for _, entry in ipairs(main.parts.priorities.itemRows) do -- (the Blade picked: Glass Spire's item is the first on screen)
    if game.visible(entry.label) and game.state(entry.label).text == "Blade of the Fixture" then
      game.fire(entry.frame, "OnClick", "LeftButton")
    end
  end
  story.snap("Priorities: the guild's loot priorities in the addon, read only; the Blade picked, the player's own line on a lighter "
    .. "ground")

  main.parts.priorities.mine:SetChecked(true)
  game.fire(main.parts.priorities.mine, "OnClick", "LeftButton")
  story.snap("Priorities, Only mine: the items the player is on and has not received")
  main.parts.priorities.mine:SetChecked(false)
  game.fire(main.parts.priorities.mine, "OnClick", "LeftButton")

  game.fire(main.parts.tabs[4].button, "OnClick", "LeftButton")
  story.snap("Raid Desk: import a night, export the awards, the drop list")

  game.fire(main.parts.tabs[5].button, "OnClick", "LeftButton")
  story.snap("Group: the addon versions in the group, and who is on the council")

  game.fire(main.parts.tabs[6].button, "OnClick", "LeftButton")
  story.snap("Settings: Quick Session Mode (what it keeps now, and Reset), the minimap button, the key, the version")

  game.fire(main.parts.tabs[1].button, "OnClick", "LeftButton")
  game.fire(main.parts.answer, "OnClick", "LeftButton")
  story.snap("Answer window pressed with nothing on offer: a short line beside the buttons says so")

  -- Nothing queued yet, outside a group: the status line, no filed line, the Decided by boxes, and an empty answers table
  open(nil, function(model, _, rows)
    for n in pairs(rows) do rows[n] = nil end
    model.state, model.items, model.remaining, model.answers, model.expected, model.responders = "none", {}, nil, nil, nil, 0
    model.councilSize, model.filed, model.filedWarn, model.notice, model.pending, model.decision = nil, nil, nil, nil, 0, "council"
  end)
  story.snap("Loot session with nothing queued")

  -- A raider (below Officer Alt): three tabs, and the window opens on History, the awards they saw
  local raiderMain, raiderGame = open(nil, nil, { audience = { lootMaster = false }, raider = true })
  story.snap("A raider's window: History, Priorities, Group and Settings; the awards they saw, no Export")
  raiderGame.fire(raiderMain.parts.tabs[3].button, "OnClick", "LeftButton")
  story.snap("A raider's Priorities tab: the same lists, read only")
  raiderGame.fire(raiderMain.parts.tabs[5].button, "OnClick", "LeftButton")
  story.snap("A raider's Group tab")

  -- Start with a night copied three days ago: the line under the status says what the awards would be filed under, in orange, and
  -- Start asks first in a small dialog above the main window
  local question
  local _, _, choiceNs, choiceKit = open(nil, function(model, Sample, rows)
    for n in pairs(rows) do rows[n] = nil end -- nobody has answered before the start
    local line
    question, line = Sample.filingQuestion()
    model.state, model.remaining, model.answers, model.expected, model.councilSize = "building", nil, nil, nil, nil
    model.filed, model.filedWarn = line, true
    for _, item in ipairs(model.items) do item.counts, item.winner, item.voted, item.asked = { b = 0, u = 0, o = 0, p = 0, total = 0 }, nil, nil, nil end
  end)
  choiceNs.UI.Confirm.newChoice(choiceKit).ask(question, function() end)
  story.snap("Start with a night copied 3 days ago: the line says what the awards would be filed under, and Start asks first; "
    .. "Quick Session Mode keeps the answer for every later Start")

  -- Start outside a group: Practice (not logged) or Log it, in the same small dialog
  _, _, choiceNs, choiceKit = open(nil, function(model, _, rows)
    for n in pairs(rows) do rows[n] = nil end
    model.state, model.remaining, model.answers, model.expected, model.councilSize, model.group = "building", nil, nil, nil, nil, 0
    model.filed, model.filedWarn = nil, false -- (outside a group there is no line before the start: the question decides)
    for _, item in ipairs(model.items) do item.counts, item.winner, item.voted, item.asked = { b = 0, u = 0, o = 0, p = 0, total = 0 }, nil, nil, nil end
  end)
  choiceNs.UI.Confirm.newChoice(choiceKit).ask(choiceNs.UI.Sample.soloQuestion(), function() end)
  story.snap("Start outside a group asks first: Practice, Log it under tonight's raid, or Custom")

  -- Custom: the name, which starts as the date (what IntrepidManager.lua asks)
  _, _, choiceNs, choiceKit = open(nil, function(model, _, rows)
    for n in pairs(rows) do rows[n] = nil end
    model.state, model.remaining, model.answers, model.expected, model.councilSize, model.group = "building", nil, nil, nil, nil, 0
    model.filed, model.filedWarn = nil, false
    for _, item in ipairs(model.items) do item.counts, item.winner, item.voted, item.asked = { b = 0, u = 0, o = 0, p = 0, total = 0 }, nil, nil, nil end
  end)
  choiceNs.UI.Confirm.newText(choiceKit).ask({ title = "Custom", text = "Wed, Dec 9", maxLetters = 60, confirm = "Start" }, function() end)
  story.snap("Custom: the session's name, which starts as the date; it goes on each award, to the Raid Desk too")

  -- Decided by Roll: the session over, every answer but Pass rolled, best answer first and the highest roll first, the top one in green
  open(nil, function(model, Sample, rows)
    local rolledModel, rolledRows = Sample.rolled()
    for key in pairs(model) do model[key] = nil end
    for key, value in pairs(rolledModel) do model[key] = value end
    for n in pairs(rows) do rows[n] = rolledRows[n] end
  end)
  story.snap("Decided by Roll: once the answers close, the addon rolls 1 to 100 for every answer but Pass; the top roll is in green")

  -- A raider's Settings: no Quick Session Mode (a loot master's tool), the minimap box at the top
  local raiderSettings, settingsGame = open(nil, nil, { audience = { lootMaster = false }, raider = true })
  settingsGame.fire(raiderSettings.parts.tabs[5].button, "OnClick", "LeftButton")
  story.snap("A raider's Settings: no Quick Session Mode")

  open({ density = "roomy" })
  story.snap("The same window roomy")

  -- The minimap button on a stand-in minimap (drawn square here; the game's is round), at the angle a drag left it.
  game = story.reset({})
  local ns = {}
  for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
  local minimap = game.env.CreateFrame("Frame", "Minimap", game.env.UIParent)
  minimap:SetSize(140, 140)
  minimap:SetPoint("TOPRIGHT", -40, -40)
  local ground = minimap:CreateTexture(nil, "BACKGROUND")
  ground:SetAllPoints()
  ground:SetColorTexture(0.16, 0.22, 0.14, 1)
  ns.UI.MinimapButton.new({ settings = { minimapAngle = 200 }, toggle = function() end })
  story.snap("The minimap button on the edge of the minimap (left click opens or closes the window, drag moves it)", { padding = 48 })
end
