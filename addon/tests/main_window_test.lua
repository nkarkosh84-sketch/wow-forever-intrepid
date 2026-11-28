-- The main window (IntrepidManager/ui/MainWindow.lua) on the strict stand-in widgets, with the loot session panel, the loot history
-- and the version list docked in it as the addon docks them. Invented names only. See AGENTS.md.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")
local Intact = dofile("tests/support/intact.lua")

local FILES = { "core/Names", "core/Council", "core/History", "ui/Kit", "ui/Sample", "ui/SessionPanel", "ui/HistoryWindow",
  "ui/VersionWindow", "ui/MainWindow" }
local NOW = 1796866200

-- A main window with its three docked windows. options: settings (the table the tab is kept in), density, models (replacing the
-- invented ones: desk, council, settings), answers / voting (what those callbacks answer), failing (a callback name that raises).
local function setup(options)
  options = options or {}
  local game = StockTemplates.install(UI.new())
  local ns = {}
  for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
  local Sample = ns.UI.Sample
  local scene = { game = game, ns = ns, calls = {}, errors = {}, positions = {}, settings = options.settings or {} }
  local function record(name, ...) scene.calls[#scene.calls + 1] = { name, ... } end
  scene.kit = ns.UI.Kit.new({ density = options.density, positions = scene.positions,
    onError = function(err) scene.errors[#scene.errors + 1] = tostring(err) end })
  local panelModel, panelRows = Sample.master()
  scene.panelModels = 0
  local log = Sample.historyLog(NOW)
  local models = options.models or {}
  local docked = {}
  local callbacks = {
    refresh = {
      session = function() record("refresh session") docked.session.update(panelModel) end,
      history = function()
        record("refresh history")
        docked.history.update({ history = ns.History.build(log, function(at) return os.date("!*t", at) end), year = 2026, limit = 10000,
          today = ns.History.dayNumber(2026, 12, 10) })
      end,
      group = function() record("refresh group") docked.group.update(Sample.versions()) end,
    },
    deskModel = function() record("deskModel") return models.desk or Sample.desk() end,
    prioritiesModel = function()
      record("prioritiesModel")
      return models.priorities or { headline = "No priorities in the addon yet.", view = { groups = {}, count = 0, mine = 0 } }
    end,
    importNight = function() record("importNight") end,
    exportAwards = function() record("exportAwards") end,
    drops = function() record("drops") end,
    councilModel = function() record("councilModel") return models.council or Sample.council() end,
    settingsModel = function()
      record("settingsModel")
      return models.settings or { rank = scene.rank or "Officer Alt", minimapShown = not scene.minimapHidden, version = "0.0.29",
        quick = { on = true, choice = "date", label = "Alt run" } }
    end,
    saveRank = function(name) -- (no longer called: the rank is fixed in the addon)
      record("saveRank", name)
      scene.rank = name
    end,
    minimap = function(shown)
      record("minimap", shown)
      scene.minimapHidden = not shown
    end,
    quickReset = function() record("quickReset") end,
    answers = function() record("answers") return options.answers end,
    voting = function() record("voting") return options.voting end,
  }
  if options.audience ~= nil then
    scene.audience = options.audience
    callbacks.audience = function()
      record("audience")
      return scene.audience
    end
  end
  if options.failing then callbacks[options.failing] = function() error("boom") end end
  scene.main = ns.UI.MainWindow.new(scene.kit, callbacks, { settings = scene.settings })
  docked.session = ns.UI.SessionPanel.new(scene.kit, {
    model = function()
      scene.panelModels = scene.panelModels + 1
      return panelModel
    end,
    rows = function(n) return panelRows[n] or {} end,
  }, { dock = scene.main.dock("session") })
  docked.history = ns.UI.HistoryWindow.new(scene.kit, {}, { dock = scene.main.dock("history") })
  docked.group = ns.UI.VersionWindow.new(scene.kit, { model = Sample.versions }, { dock = scene.main.dock("group") })
  scene.main.ready()
  scene.docked, scene.parts = docked, scene.main.parts
  return scene
end

local function text(scene, widget) return scene.game.state(widget).text end
local function visible(scene, widget) return scene.game.visible(widget) end
local function press(scene, widget) scene.game.fire(widget, "OnClick", "LeftButton") end
local function tab(scene, n) return scene.parts.tabs[n] end
local function called(scene, name)
  local n = 0
  for _, call in ipairs(scene.calls) do
    if call[1] == name then n = n + 1 end
  end
  return n
end

test("the tabs and their sentences: six tabs in order, no line explaining any of them, and the Raid Desk's and the council's lines", function()
  local W = setup().ns.UI.MainWindow
  local titles, ids = {}, {}
  for i, spec in ipairs(W.TABS) do titles[i], ids[i] = spec.title, spec.id end
  deep_eq(titles, { "Loot session", "History", "Priorities", "Raid Desk", "Group", "Settings" })
  deep_eq(ids, { "session", "history", "priorities", "desk", "group", "settings" })
  for _, spec in ipairs(W.TABS) do eq(spec.note, nil) end -- (the loot owner, 2026-11-16: no text that only explains)
  eq(W.nightLine({}), "No night has been imported yet.")
  eq(W.nightLine({ night = "Night of 2026-12-09, copied 2 hours ago: 58 players, 87 priorities." }),
    "In the addon now: Night of 2026-12-09, copied 2 hours ago: 58 players, 87 priorities.")
  eq(W.awardsLine(nil), "No awards to export yet.")
  eq(W.awardsLine({ count = 0, hasNight = true }), "No awards to export yet.")
  eq(W.awardsLine({ count = 5, new = 3, changed = 2, hasNight = true }), "5 awards to export: 3 new, 2 changed since the night was copied.")
  eq(W.awardsLine({ count = 1, new = 1, changed = 0, hasNight = true }), "1 award to export: 1 new.")
  eq(W.awardsLine({ count = 4, hasNight = false }), "4 awards to export from the last 14 days (no night is loaded).")
  eq(W.awardsLine({ count = 7, everything = true, hasNight = true }), "7 awards to export (everything, not only what is new).")
  eq(W.dropsLine({ zones = 0 }), "The drop log is empty: it counts the loot windows inside dungeons and raids.")
  eq(W.dropsLine({ zones = 1, recent = 1 }), "The drop log holds 1 zone, 1 of it seen in the last 7 days.")
  eq(W.dropsLine({ zones = 3, recent = 0 }), "The drop log holds 3 zones, 0 of them seen in the last 7 days.")
  local heading, rank, why = W.councilLines({ rank = "Officer Alt", names = { "Jorren Ashvale", "Mirelle Dunmore" } })
  eq(heading, "AT THAT RANK IN YOUR GROUP (2)")
  eq(rank, "The guild rank Officer Alt and every rank above it.")
  eq(why, nil)
  heading, rank, why = W.councilLines({ rank = "Officer", names = { "Jorren Ashvale" }, why = "you are not in a guild" })
  eq(heading, "AT THAT RANK IN YOUR GROUP (1)")
  eq(rank, "The guild rank Officer and every rank above it.")
  eq(why, "Only the loot master votes: you are not in a guild.")
end)

test("built: one stock window called Intrepid Manager, closed, Escape closes it, six tabs along the bottom in order", function()
  local scene = setup()
  local frame = scene.main.frame
  eq(scene.game.env.IntrepidManagerMain, frame)
  eq(scene.game.state(scene.main.window.title).text, "Intrepid Manager")
  eq(scene.main.isShown(), false)
  local listed = false
  for _, name in ipairs(scene.game.env.UISpecialFrames) do listed = listed or name == "IntrepidManagerMain" end
  is_true(listed)
  local labels, lefts = {}, {}
  for i, entry in ipairs(scene.parts.tabs) do
    labels[i] = text(scene, entry.label)
    lefts[i] = entry.button:GetLeft()
    eq(scene.game.state(entry.button).points[1].point, "BOTTOMLEFT")
  end
  deep_eq(labels, { "Loot session", "History", "Priorities", "Raid Desk", "Group", "Settings" })
  for i = 2, #lefts do is_true(lefts[i] > lefts[i - 1]) end
  -- (the tabs are made of kit parts: plain buttons, not the stock tab templates)
  eq(#scene.game.state(scene.parts.tabs[1].button).templates, 0)
  deep_eq(scene.errors, {})
end)

test("the window is as big as the largest page plus the tab bar, and wide enough for the bar; smaller pages sit top left", function()
  local scene = setup()
  local metrics = scene.main.metrics
  local historyBody = scene.game.state(scene.docked.history.window.frame)
  local panelBody = scene.game.state(scene.docked.session.frame)
  -- the loot history is the tallest page; since the sixth tab (Priorities) the bar is wider than it: six tabs, the two buttons and
  -- room for the line a button writes
  is_true(metrics.pageWidth >= historyBody.width)
  is_true(scene.game.state(scene.parts.message).width >= 200)
  eq(metrics.pageHeight, historyBody.height)
  is_true(panelBody.width < metrics.pageWidth)
  deep_eq({ scene.main.frame:GetSize() }, { metrics.width, metrics.height })
  eq(metrics.width, metrics.pageWidth + 10)
  eq(metrics.height, metrics.top + historyBody.height + metrics.bar + 28)
  for _, entry in ipairs({ scene.docked.session.frame, scene.docked.history.window.frame, scene.docked.group.frame }) do
    local point = scene.game.state(entry).points[1]
    deep_eq({ point.point, point.x, point.y }, { "TOPLEFT", 0, 0 })
  end
end)

test("the first open is on Loot session: its page and panel show, its tab is gold, and no line explains it", function()
  local scene = setup()
  scene.main.open()
  is_true(scene.main.isShown())
  eq(scene.main.current(), "session")
  eq(scene.settings.mainTab, "session")
  is_true(visible(scene, scene.docked.session.frame))
  eq(visible(scene, scene.docked.history.window.frame), false)
  eq(visible(scene, scene.docked.group.frame), false)
  is_true(scene.docked.session.isShown())
  eq(scene.docked.history.isShown(), false)
  eq(scene.docked.group.isShown(), false)
  local gold = scene.kit.colors.gold
  deep_eq(scene.game.state(tab(scene, 1).label).textColor, { gold[1], gold[2], gold[3] })
  is_true(visible(scene, tab(scene, 1).edge))
  for i = 2, 5 do
    eq(visible(scene, tab(scene, i).edge), false)
    local plain = scene.kit.colors.text
    deep_eq(scene.game.state(tab(scene, i).label).textColor, { plain[1], plain[2], plain[3] })
  end
  eq(text(scene, scene.parts.message), "")
  eq(called(scene, "refresh session"), 1)
  deep_eq(scene.errors, {})
end)

test("a click on a tab shows its page, refreshes it with the data of now, marks it in gold and remembers it", function()
  local scene = setup()
  scene.main.open()
  press(scene, tab(scene, 2).button)
  eq(scene.main.current(), "history")
  eq(scene.settings.mainTab, "history")
  eq(called(scene, "refresh history"), 1)
  is_true(visible(scene, scene.docked.history.window.frame))
  eq(visible(scene, scene.docked.session.frame), false)
  is_true(scene.docked.history.isShown())
  eq(scene.docked.session.isShown(), false)
  is_true(visible(scene, tab(scene, 2).edge))
  eq(visible(scene, tab(scene, 1).edge), false)
  press(scene, tab(scene, 3).button)
  eq(scene.settings.mainTab, "priorities")
  is_true(visible(scene, scene.parts.pages.priorities))
  press(scene, tab(scene, 4).button)
  eq(scene.settings.mainTab, "desk")
  is_true(visible(scene, scene.parts.pages.desk))
  eq(called(scene, "deskModel"), 1)
  press(scene, tab(scene, 5).button)
  eq(scene.settings.mainTab, "group")
  eq(called(scene, "refresh group"), 1)
  eq(called(scene, "councilModel"), 1)
  is_true(visible(scene, scene.docked.group.frame))
  press(scene, tab(scene, 6).button)
  eq(scene.settings.mainTab, "settings")
  eq(called(scene, "settingsModel"), 1)
  press(scene, tab(scene, 1).button)
  eq(scene.settings.mainTab, "session")
  eq(called(scene, "refresh session"), 2)
  -- one page at a time
  local shown = 0
  for _, page in pairs(scene.parts.pages) do
    if visible(scene, page) then shown = shown + 1 end
  end
  eq(shown, 1)
  deep_eq(scene.errors, {})
end)

test("it opens on the tab picked last; opening it again brings it to the front and never closes it; toggle closes it", function()
  local settings = { mainTab = "group" }
  local scene = setup({ settings = settings })
  scene.main.open()
  eq(scene.main.current(), "group")
  is_true(visible(scene, scene.docked.group.frame))
  scene.main.open()
  is_true(scene.main.isShown())
  eq(scene.main.current(), "group")
  is_true((scene.game.counts.Raise or 0) >= 2)
  scene.main.toggle()
  eq(scene.main.isShown(), false)
  eq(visible(scene, scene.docked.group.frame), false)
  scene.main.toggle()
  is_true(scene.main.isShown())
  eq(scene.main.current(), "group")
  -- a tab that is not one of the five is forgotten: Loot session
  local other = setup({ settings = { mainTab = "nonsense" } })
  other.main.open()
  eq(other.main.current(), "session")
end)

test("Escape's list has it, and the place it was dragged to is kept like other windows'", function()
  local scene = setup()
  scene.main.open()
  local frame = scene.main.frame
  scene.game.fire(frame, "OnDragStart", "LeftButton")
  scene.game.fire(frame, "OnDragStop")
  is_true(scene.positions.IntrepidManagerMain ~= nil)
  eq(type(scene.positions.IntrepidManagerMain.left), "number")
  -- Escape hides the frame (the game hides the frames of UISpecialFrames): the docked windows go with it
  frame:Hide()
  eq(scene.main.isShown(), false)
  eq(scene.docked.session.isShown(), false)
end)

test("a docked window that opens itself opens the main window on its tab, without asking for a refresh", function()
  local scene = setup()
  scene.docked.history.open({ history = scene.ns.History.build({}, os.date), year = 2026, limit = 10000, search = "dec 9" })
  is_true(scene.main.isShown())
  eq(scene.main.current(), "history")
  eq(called(scene, "refresh history"), 0)
  eq(scene.game.state(scene.docked.history.parts.searchBox).text, "dec 9")
  scene.docked.group.show()
  eq(scene.main.current(), "group")
  eq(called(scene, "refresh group"), 0)
  eq(called(scene, "councilModel"), 1) -- (the page built here is painted all the same)
  -- hide() of a docked window closes the main window only while its tab is the one showing
  scene.docked.session.hide()
  is_true(scene.main.isShown())
  scene.docked.group.hide()
  eq(scene.main.isShown(), false)
  scene.docked.session.show()
  is_true(scene.main.isShown())
  eq(scene.main.current(), "session")
end)

test("the loot session panel repaints itself every second only while its tab is on screen", function()
  local scene = setup()
  scene.main.open()
  local before = scene.panelModels
  scene.game.advance(3)
  is_true(scene.panelModels >= before + 3)
  press(scene, tab(scene, 2).button)
  local onHistory = scene.panelModels
  scene.game.advance(3)
  eq(scene.panelModels, onHistory)
  press(scene, tab(scene, 1).button)
  scene.game.advance(2)
  is_true(scene.panelModels > onHistory)
  scene.main.hide()
  local closed = scene.panelModels
  scene.game.advance(3)
  eq(scene.panelModels, closed)
end)

test("Answer window and Voting window are at the bottom right on every tab; with nothing to show a short line beside them says so", function()
  local scene = setup({ answers = "Nothing is on offer right now.", voting = "No vote is open." })
  scene.main.open()
  for i = 1, 5 do
    press(scene, tab(scene, i).button)
    is_true(visible(scene, scene.parts.answer))
    is_true(visible(scene, scene.parts.voting))
    eq(scene.game.state(scene.parts.answer).enabled ~= false, true)
    eq(scene.game.state(scene.parts.voting).enabled ~= false, true)
  end
  eq(text(scene, scene.parts.answer), "Answer window")
  eq(text(scene, scene.parts.voting), "Voting window")
  is_true(scene.parts.answer:GetLeft() < scene.parts.voting:GetLeft())
  is_true(scene.parts.voting:GetLeft() > scene.parts.tabs[5].button:GetLeft())
  press(scene, scene.parts.answer)
  eq(called(scene, "answers"), 1)
  eq(text(scene, scene.parts.message), "Nothing is on offer right now.")
  local warn = scene.kit.colors.warn
  deep_eq(scene.game.state(scene.parts.message).textColor, { warn[1], warn[2], warn[3] })
  -- the message sits in the bar, left of the two buttons (the window's layout check finds no overlap: "every tab holds together")
  local point = scene.game.state(scene.parts.message).points[1]
  deep_eq({ point.point, point.relativeTo, point.relativePoint }, { "RIGHT", scene.parts.answer, "LEFT" })
  is_true(scene.game.state(scene.parts.message).width > 150)
  press(scene, scene.parts.voting)
  eq(called(scene, "voting"), 1)
  eq(text(scene, scene.parts.message), "No vote is open.")
  -- another tab: the message goes
  press(scene, tab(scene, 1).button)
  eq(text(scene, scene.parts.message), "")
  -- when a window opened, the line stays as it is
  local opened = setup()
  opened.main.open()
  press(opened, opened.parts.answer)
  press(opened, opened.parts.voting)
  eq(called(opened, "answers"), 1)
  eq(called(opened, "voting"), 1)
  eq(text(opened, opened.parts.message), "")
end)

test("Raid Desk: the night in the addon, the awards to export and the drop log, each with the button that opens its window", function()
  local scene = setup()
  scene.main.open("desk")
  local desk = scene.parts.desk
  eq(text(scene, desk.night.head), "IMPORT A NIGHT")
  eq(text(scene, desk.night.status), "In the addon now: Night of 2026-12-09, copied 2 hours ago: 58 players, 87 priorities.")
  eq(text(scene, desk.awards.status), "5 awards to export: 3 new, 2 changed since the night was copied.")
  eq(text(scene, desk.drops.status), "The drop log holds 3 zones, 1 of them seen in the last 7 days.")
  eq(text(scene, desk.night.button), "Import a night")
  eq(text(scene, desk.awards.button), "Export awards")
  eq(text(scene, desk.drops.button), "Drop list")
  press(scene, desk.night.button)
  press(scene, desk.awards.button)
  press(scene, desk.drops.button)
  eq(called(scene, "importNight"), 1)
  eq(called(scene, "exportAwards"), 1)
  eq(called(scene, "drops"), 1)
  -- nothing in the addon yet, and a session open
  local empty = setup({ models = { desk = { sessionOpen = true, awards = { count = 0 }, drops = { zones = 0 } } } })
  empty.main.open("desk")
  eq(text(empty, empty.parts.desk.night.status), "No night has been imported yet.")
  eq(text(empty, empty.parts.desk.night.help), "End the loot session before importing a night.")
  eq(text(scene, desk.night.help), "") -- (no session open: no line)
  eq(text(empty, empty.parts.desk.awards.status), "No awards to export yet.")
  eq(text(empty, empty.parts.desk.drops.status), "The drop log is empty: it counts the loot windows inside dungeons and raids.")
  -- repaint paints it again while it is on screen
  scene.main.repaint()
  eq(called(scene, "deskModel"), 2)
  press(scene, tab(scene, 1).button)
  scene.main.repaint()
  eq(called(scene, "deskModel"), 2)
end)

test("Group: the version list docked on the left, the council beside it (the rank, who is on it, why only the loot master votes)", function()
  local scene = setup()
  scene.main.open("group")
  local council = scene.parts.council
  eq(text(scene, council.head), "COUNCIL")
  eq(text(scene, council.rank), "The guild rank Officer Alt and every rank above it.")
  eq(text(scene, council.namesHead), "AT THAT RANK IN YOUR GROUP (3)")
  local names = {}
  for i, row in ipairs(council.rows) do
    if visible(scene, row.frame) then names[i] = text(scene, row.name) end
  end
  deep_eq(names, { "Jorren Ashvale", "Mirelle Dunmore", "Garrick Vole" })
  eq(text(scene, council.why), "")
  is_true(council.list.frame:GetLeft() >= scene.docked.group.frame:GetLeft() + scene.game.state(scene.docked.group.frame).width)
  -- Check again of the docked version list still works
  local check
  for _, frame in ipairs(scene.game.frames) do
    if scene.game.state(frame).text == "Check again" and visible(scene, frame) then check = frame end
  end
  is_true(check ~= nil)
  local alone = setup({ models = { council = { rank = "Officer Alt", names = { "Jorren Ashvale" }, why = "you are not in a guild" } } })
  alone.main.open("group")
  eq(text(alone, alone.parts.council.why), "Only the loot master votes: you are not in a guild.")
  eq(text(alone, alone.parts.council.namesHead), "AT THAT RANK IN YOUR GROUP (1)")
end)

test("Settings: the minimap box, the key, the version and the typed commands; the council rank is no setting", function()
  local scene = setup()
  scene.main.open("settings")
  local settings = scene.parts.settings
  eq(settings.rankBox, nil) -- the rank is fixed in the addon (the loot owner, 2026-11-15): no box, no Save
  eq(settings.save, nil)
  for _, frame in ipairs(scene.game.frames) do
    if visible(scene, frame) then is_true(scene.game.state(frame).kind ~= "EditBox") end
  end
  eq(scene.game.state(settings.minimap).checked, true)
  eq(text(scene, settings.minimap.label), "Show the minimap button")
  eq(text(scene, settings.key), "Game Menu, Key Bindings, AddOns, Intrepid Manager.")
  eq(text(scene, settings.version), "Intrepid Manager 0.0.29.")
  eq(text(scene, settings.help), "/im help lists the typed commands.") -- whole, not cut
  -- the minimap box
  settings.minimap:SetChecked(false)
  press(scene, settings.minimap)
  deep_eq(scene.calls[#scene.calls], { "minimap", false })
  settings.minimap:SetChecked(true)
  press(scene, settings.minimap)
  deep_eq(scene.calls[#scene.calls], { "minimap", true })
  -- picked again, the page shows what is saved now
  scene.minimapHidden = true
  press(scene, tab(scene, 1).button)
  press(scene, tab(scene, 6).button)
  eq(scene.game.state(settings.minimap).checked, false)
  deep_eq(scene.errors, {})
end)
test("Settings: Quick Session Mode for the loot master, what it keeps and Reset; raiders do not see it, and the rest moves up", function()
  local quick = { on = true, choice = "date", label = "Alt run" }
  local scene = setup({ models = { settings = { minimapShown = true, version = "0.0.38", quick = quick } } })
  scene.main.open("settings")
  local settings = scene.parts.settings
  eq(text(scene, settings.quickHead), "QUICK SESSION MODE")
  eq(text(scene, settings.quickState), "On: Custom, Alt run")
  eq(text(scene, settings.quickText), scene.ns.UI.MainWindow.QUICK_TEXT)
  is_true(string.find(text(scene, settings.quickText), "Persists through /reload.", 1, true) ~= nil)
  is_true(visible(scene, settings.quickReset))
  eq(scene.game.state(settings.quickReset).enabled, true)
  local Layout = dofile("tests/support/layout.lua")
  local layout = Layout.new(scene.game)
  is_true(layout.rect(settings.quickText).bottom > layout.rect(settings.minimap).top) -- above the minimap box
  is_true(#layout.text(settings.quickText).lines > 1) -- wrapped, whole
  local minimapTop = layout.rect(settings.minimap).top
  -- Reset: the callback, and the page painted again
  scene.calls = {}
  local W = scene.ns.UI.MainWindow
  quick.on, quick.choice, quick.label = false, nil, nil
  press(scene, settings.quickReset)
  eq(called(scene, "quickReset"), 1)
  eq(text(scene, settings.quickState), "Off")
  eq(scene.game.state(settings.quickReset).enabled, false)
  deep_eq({ W.quickLine({ on = true, choice = "night" }), W.quickLine({ on = true, choice = "practice" }), W.quickLine(nil),
    W.quickLine({ on = true, choice = "date", label = "A|B" }) }, { "On: the night's raid", "On: Practice", "Off", "On: Custom, A||B" })
  -- a raider: no Quick Session Mode, and the minimap box at the top
  local raider = setup({ models = { settings = { minimapShown = true, version = "0.0.38" } } })
  raider.main.open("settings")
  local theirs = raider.parts.settings
  eq(visible(raider, theirs.quickHead), false)
  eq(visible(raider, theirs.quickReset), false)
  eq(visible(raider, theirs.quickText), false)
  is_true(Layout.new(raider.game).rect(theirs.minimap).top > minimapTop)
  deep_eq(scene.errors, {})
  deep_eq(raider.errors, {})
end)

test("every tab holds together, compact and roomy: inside the window, no control over another, every text fits its box", function()
  for _, density in ipairs({ "compact", "roomy" }) do
    local scene = setup({ density = density, answers = "Nothing is on offer right now." })
    scene.main.open()
    for i = 1, 5 do
      press(scene, tab(scene, i).button)
      local problems = Intact.problems(scene.game, scene.main.frame)
      if #problems > 0 then error(density .. ", tab " .. i .. ": " .. table.concat(problems, "; ")) end
    end
    press(scene, scene.parts.answer)
    deep_eq(Intact.problems(scene.game, scene.main.frame), {})
  end
end)

test("a callback that fails is reported and the window goes on", function()
  local scene = setup({ failing = "deskModel" })
  scene.main.open("desk")
  eq(#scene.errors, 1)
  is_true(string.find(scene.errors[1], "boom", 1, true) ~= nil)
  eq(text(scene, scene.parts.desk.night.status), "No night has been imported yet.")
  press(scene, tab(scene, 1).button)
  eq(scene.main.current(), "session")
end)

-- The x offset of a tab's button from the window's left (its BOTTOMLEFT anchor).
local function tabX(scene, n) return scene.game.state(tab(scene, n).button).points[1].x end

test("a raider sees History, Priorities, Group and Settings side by side from the left; the window opens on History and keeps the tab picked", function()
  local scene = setup({ audience = { lootMaster = false }, settings = { mainTab = "session" } })
  scene.main.open()
  deep_eq(scene.main.shownTabs(), { "history", "priorities", "group", "settings" })
  eq(scene.main.current(), "history")
  eq(scene.settings.mainTab, "session") -- (a stand-in: the tab picked stays for when the loot master's tabs come back)
  for _, n in ipairs({ 1, 4 }) do eq(visible(scene, tab(scene, n).button), false) end
  local pad = scene.kit.m.pad
  eq(tabX(scene, 2), pad)
  is_true(tabX(scene, 3) > tabX(scene, 2))
  is_true(tabX(scene, 5) > tabX(scene, 3))
  is_true(tabX(scene, 6) > tabX(scene, 5))
  is_true(visible(scene, scene.docked.history.window.frame))
  eq(visible(scene, scene.docked.session.frame), false)
  -- a tab of the loot master's that something asks for (a docked window opening itself) stays hidden: the window stays on History
  scene.main.open("desk")
  eq(scene.main.current(), "history")
  eq(scene.settings.mainTab, "session")
  -- a raider's own pick is kept
  press(scene, tab(scene, 5).button)
  eq(scene.main.current(), "group")
  eq(scene.settings.mainTab, "group")
  is_true(visible(scene, scene.parts.answer))
  is_true(visible(scene, scene.parts.voting))
  deep_eq(scene.errors, {})
end)

test("a loot master sees all six tabs; when the audience changes, the tabs follow and the tab picked comes back", function()
  local scene = setup({ audience = { lootMaster = true } })
  scene.main.open()
  deep_eq(scene.main.shownTabs(), { "session", "history", "priorities", "desk", "group", "settings" })
  eq(scene.main.current(), "session")
  press(scene, tab(scene, 2).button)
  press(scene, tab(scene, 4).button) -- Raid Desk
  eq(scene.settings.mainTab, "desk")
  -- the rank is no longer there (another character, a demotion): the window moves to History, and Raid Desk is kept
  scene.audience = { lootMaster = false }
  scene.main.refreshTabs()
  deep_eq(scene.main.shownTabs(), { "history", "priorities", "group", "settings" })
  eq(scene.main.current(), "history")
  is_true(visible(scene, scene.docked.history.window.frame))
  eq(scene.settings.mainTab, "desk")
  -- and back: Raid Desk again
  scene.audience = { lootMaster = true }
  scene.main.refreshTabs()
  deep_eq(scene.main.shownTabs(), { "session", "history", "priorities", "desk", "group", "settings" })
  eq(scene.main.current(), "desk")
  eq(tabX(scene, 1), scene.kit.m.pad)
  deep_eq(scene.errors, {})
end)

test("without the audience callback every tab shows (the sample windows); the tab lists in words", function()
  local scene = setup()
  scene.main.open()
  deep_eq(scene.main.shownTabs(), { "session", "history", "priorities", "desk", "group", "settings" })
  eq(called(scene, "audience"), 0)
  local W = scene.ns.UI.MainWindow
  eq(#W.visibleTabs({ lootMaster = false }), 4)
  eq(#W.visibleTabs(nil), 6)
  deep_eq({ W.visibleTabs({ lootMaster = false })[1].id, W.visibleTabs({ lootMaster = false })[4].id }, { "history", "settings" })
  -- who sees the guild's priorities (core/PriorityView.access): priorities = false hides the tab
  local ids = {}
  for i, spec in ipairs(W.visibleTabs({ lootMaster = false, priorities = false })) do ids[i] = spec.id end
  deep_eq(ids, { "history", "group", "settings" })
end)

test("a raider's window holds together, compact and roomy", function()
  for _, density in ipairs({ "compact", "roomy" }) do
    local scene = setup({ density = density, audience = { lootMaster = false } })
    scene.main.open()
    for _, n in ipairs({ 2, 4, 5 }) do
      press(scene, tab(scene, n).button)
      local problems = Intact.problems(scene.game, scene.main.frame)
      if #problems > 0 then error(density .. ", tab " .. n .. ": " .. table.concat(problems, "; ")) end
    end
  end
end)


-- The Priorities tab's model as core/PriorityView builds it: two encounters, three items, the player (Mirelle Dunmore) on one.
local PRIORITIES = {
  headline = "Copied 2 hours ago: 3 priorities.",
  view = {
    count = 3, mine = 1,
    groups = {
      { title = "Grimtooth the Test Boss", items = {
        { id = "pr-blade", item = "Blade of the Fixture", note = "Tanks first; then DPS, see |notes| in Discord", mine = true, awarded = 1, next = 2, lines = {
          { n = 1, kind = "player", text = "Jorren Ashvale", class = "Warrior", awarded = true },
          { n = 2, kind = "player", text = "Mirelle Dunmore", class = "Priest", me = true },
          { n = 3, kind = "note", text = "any warlock who didn't get the cloak" },
        } },
        { id = "pr-ring", item = "Ring of the Second Copy", mine = false, awarded = 0, lines = {
          { n = 1, kind = "name", text = "Garrick Vole" },
        } },
      } },
      { title = "Trash", items = {
        { id = "pr-typed", item = "Item Typed by Hand", mine = false, awarded = 0, lines = {} },
      } },
    },
  },
}

local function shownTexts(scene, rows, field)
  local out = {}
  for _, entry in ipairs(rows) do
    if visible(scene, entry.frame) then
      local label = entry[field]
      if field == "label" and entry.heading and visible(scene, entry.heading) then label = entry.heading end
      out[#out + 1] = text(scene, label)
    end
  end
  return out
end

test("Priorities: the items under their encounter, the first picked, its council note and its lines in order", function()
  local scene = setup({ models = { priorities = PRIORITIES } })
  scene.main.open("priorities")
  local parts = scene.parts.priorities
  eq(text(scene, parts.headline), "Copied 2 hours ago: 3 priorities.")
  deep_eq(shownTexts(scene, parts.itemRows, "label"),
    { "GRIMTOOTH THE TEST BOSS", "Blade of the Fixture", "Ring of the Second Copy", "TRASH", "Item Typed by Hand" })
  eq(text(scene, parts.title), "Blade of the Fixture")
  eq(text(scene, parts.note), "Tanks first; then DPS, see ||notes|| in Discord")
  deep_eq(shownTexts(scene, parts.lineRows, "name"),
    { "Jorren Ashvale (received)", "Mirelle Dunmore", "any warlock who didn't get the cloak" })
  deep_eq(shownTexts(scene, parts.lineRows, "number"), { "1", "2", "3" })
  -- the next line's place in gold (the Raid Desk's NEXT UP), the others muted
  local gold, dim = scene.kit.colors.gold, scene.kit.colors.muted
  deep_eq(scene.game.state(parts.lineRows[2].number).textColor, { gold[1], gold[2], gold[3] })
  deep_eq(scene.game.state(parts.lineRows[3].number).textColor, { dim[1], dim[2], dim[3] })
  -- the player's own line on the selected ground; an awarded line and a note in the muted color
  local selected, muted = scene.kit.colors.selected, scene.kit.colors.muted
  deep_eq(scene.game.state(parts.lineRows[2].ground).color, { selected[1], selected[2], selected[3], 1 })
  deep_eq(scene.game.state(parts.lineRows[1].name).textColor, { muted[1], muted[2], muted[3] })
  -- a click on another item shows its lines; a heading is no button
  press(scene, parts.itemRows[3].frame)
  eq(text(scene, parts.title), "Ring of the Second Copy")
  eq(text(scene, parts.note), "")
  deep_eq(shownTexts(scene, parts.lineRows, "name"), { "Garrick Vole" })
  eq(scene.game.state(parts.itemRows[1].frame).mouse, false)
  deep_eq(scene.errors, {})
end)

test("Priorities: a \"|\" typed on the Raid Desk shows as typed in an encounter, an item and a line, never as a game code", function()
  local scene = setup({ models = { priorities = { headline = "Copied 2 hours ago: 1 priority.", view = { count = 1, mine = 0, groups = {
    { title = "Boss |notes|", items = {
      { id = "pr-pipe", item = "Blade |Hitem|h", mine = false, awarded = 1, lines = {
        { n = 1, kind = "note", text = "see |notes| in Discord" },
        { n = 2, kind = "name", text = "Garrick |cffff0000Vole", awarded = true },
      } },
    } },
  } } } } })
  scene.main.open("priorities")
  local parts = scene.parts.priorities
  deep_eq(shownTexts(scene, parts.itemRows, "label"), { "BOSS ||NOTES||", "Blade ||Hitem||h" })
  eq(text(scene, parts.title), "Blade ||Hitem||h")
  deep_eq(shownTexts(scene, parts.lineRows, "name"), { "see ||notes|| in Discord", "Garrick ||cffff0000Vole (received)" })
  deep_eq(scene.errors, {})
end)

test("Priorities: Only mine keeps the items the player is on and has not received; the picked one follows", function()
  local scene = setup({ models = { priorities = PRIORITIES } })
  scene.main.open("priorities")
  local parts = scene.parts.priorities
  press(scene, parts.itemRows[3].frame)
  parts.mine:SetChecked(true)
  press(scene, parts.mine)
  deep_eq(shownTexts(scene, parts.itemRows, "label"), { "GRIMTOOTH THE TEST BOSS", "Blade of the Fixture" })
  eq(text(scene, parts.title), "Blade of the Fixture")
  parts.mine:SetChecked(false)
  press(scene, parts.mine)
  eq(#shownTexts(scene, parts.itemRows, "label"), 5)
  deep_eq(scene.errors, {})
end)

test("Priorities: with nothing in the addon the headline says so and the lists are empty", function()
  local scene = setup()
  scene.main.open("priorities")
  local parts = scene.parts.priorities
  eq(text(scene, parts.headline), "No priorities in the addon yet.")
  deep_eq(shownTexts(scene, parts.itemRows, "label"), {})
  eq(text(scene, parts.title), "")
  parts.mine:SetChecked(true)
  press(scene, parts.mine)
  eq(text(scene, parts.itemsEmpty), "")
  local mineOnly = setup({ models = { priorities = { headline = "x", view = { count = 1, mine = 0, groups = { { title = "T", items = {
    { id = "p", item = "Other's", mine = false, lines = {} } } } } } } } })
  mineOnly.main.open("priorities")
  mineOnly.parts.priorities.mine:SetChecked(true)
  press(mineOnly, mineOnly.parts.priorities.mine)
  eq(text(mineOnly, mineOnly.parts.priorities.itemsEmpty), "You are on none of these lists.")
  deep_eq(scene.errors, {})
end)
