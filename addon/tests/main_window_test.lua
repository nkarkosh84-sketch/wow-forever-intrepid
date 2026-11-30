-- The main window (IntrepidManager/ui/MainWindow.lua) on the strict stand-in widgets, with the loot session panel, the loot history
-- and the version list docked in it as the addon docks them. Invented names only. See AGENTS.md.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")
local Intact = dofile("tests/support/intact.lua")
local Saved = dofile("tests/support/saved_variables.lua")

local FILES = { "core/Names", "core/Council", "core/History", "core/PriorityView", "ui/Kit", "ui/Sample", "ui/SessionPanel",
  "ui/HistoryWindow", "ui/VersionWindow", "ui/MainWindow" }
local NOW = 1796866200

-- A main window with its three docked windows. options: settings (the table the tab is kept in), density, models (replacing the
-- invented ones: desk, council, settings; priorities: a table, or a function of the window's state), answers / voting (what those
-- callbacks answer), failing (a callback name that raises), items (the game's item stand-in: { icons = { [itemId] = texture },
-- unknown = { [itemId] = true } }; default Sample.ITEM_ICONS, every item known), sample (the Priorities tab on ui/Sample's night;
-- a table: Sample.priorities's options).
local function setup(options)
  options = options or {}
  local game = StockTemplates.install(UI.new())
  local scene = { game = game, calls = {}, errors = {}, positions = {}, settings = options.settings or {}, tips = {}, asked = {} }
  -- the game's tooltip and item functions, recorded
  game.env.GameTooltip = {
    SetOwner = function(_, owner, anchor) scene.tips[#scene.tips + 1] = { "owner", owner, anchor } end,
    SetPoint = function(_, point, relativeTo, relativePoint) scene.tips[#scene.tips + 1] = { "point", point, relativeTo, relativePoint } end,
    SetHyperlink = function(_, link) scene.tips[#scene.tips + 1] = { "link", link } end,
    SetText = function(_, words, r, g, b) scene.tips[#scene.tips + 1] = { "title", words, r, g, b } end,
    AddLine = function(_, words) scene.tips[#scene.tips + 1] = { "line", words } end,
    Show = function() scene.tips[#scene.tips + 1] = { "show" } end,
    Hide = function() scene.tips[#scene.tips + 1] = { "hide" } end,
  }
  local ns = {}
  scene.ns = ns
  for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
  local Sample = ns.UI.Sample
  scene.items = options.items or { icons = Sample.ITEM_ICONS, unknown = {} }
  game.env.C_Item = {
    GetItemIconByID = function(id) return scene.items.icons[id] end,
    GetItemInfoInstant = function(id)
      if scene.items.unknown[id] then return nil end
      return id
    end,
    RequestLoadItemDataByID = function(id) scene.asked[#scene.asked + 1] = id end,
  }
  local function record(name, ...) scene.calls[#scene.calls + 1] = { name, ... } end
  scene.kit = ns.UI.Kit.new({ density = options.density, positions = scene.positions,
    onError = function(err) scene.errors[#scene.errors + 1] = tostring(err) end })
  local panelModel, panelRows = Sample.master()
  scene.panelModels = 0
  local log = Sample.historyLog(NOW)
  local models = options.models or {}
  if options.sample then -- (the Priorities tab on ui/Sample's night, through the real core/PriorityView)
    models.priorities = function(state) return Sample.priorities(state, type(options.sample) == "table" and options.sample or nil) end
  end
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
    prioritiesModel = function(state)
      record("prioritiesModel", state)
      if type(models.priorities) == "function" then return models.priorities(state) end
      return models.priorities or Sample.priorities(state, { night = false })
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



-------------------------------------------------------------------------------------------------------------
-- The Priorities tab (ADDON-004 as proposed, the loot owner's decisions of 2026-11-30), on ui/Sample's night through the real
-- core/PriorityView: two zones the copy names, one only its encounter names (Glass Spire), one nothing names (Zone 994) and no zone;
-- the player is Mirelle Dunmore.
-------------------------------------------------------------------------------------------------------------

local QUESTION_MARK = "Interface\\Icons\\INV_Misc_QuestionMark"

-- What the list shows, top to bottom: a heading as its marker and its text ("- GRIMTOOTH THE TEST BOSS  3"), an item as its name.
local function listed(scene)
  local out = {}
  for _, entry in ipairs(scene.parts.priorities.itemRows) do
    if visible(scene, entry.frame) then
      if visible(scene, entry.label) then
        out[#out + 1] = text(scene, entry.label)
      elseif visible(scene, entry.zoneTitle) then
        out[#out + 1] = text(scene, entry.marker) .. " " .. text(scene, entry.zoneTitle)
      else
        out[#out + 1] = text(scene, entry.marker) .. " " .. text(scene, entry.bossTitle)
      end
    end
  end
  return out
end

-- The line of the list that shows `words` (an item's name, or a heading's text after its marker), or nil.
local function rowWith(scene, words)
  for _, entry in ipairs(scene.parts.priorities.itemRows) do
    if visible(scene, entry.frame) then
      for _, label in ipairs({ entry.label, entry.zoneTitle, entry.bossTitle }) do
        if visible(scene, label) and text(scene, label) == words then return entry end
      end
    end
  end
end

local function texts(scene, rows, field)
  local out = {}
  for _, entry in ipairs(rows) do
    if visible(scene, entry.frame) then out[#out + 1] = text(scene, entry[field]) end
  end
  return out
end

local function color(scene, widget) return scene.game.state(widget).textColor end
local function rgb(c) return { c[1], c[2], c[3] } end
local function enabled(scene, widget) return scene.game.state(widget).enabled ~= false end
local function prioritiesOpen(options)
  local scene = setup(options)
  scene.main.open("priorities")
  return scene, scene.parts.priorities
end

local ALL = {
  "- Glass Spire  1",
  "- SHARD LORD  1", "Shard of the Glass Spire",
  "- Hollow Test Barrow  5",
  "- GRIMTOOTH THE TEST BOSS  3", "Blade of the Fixture", "Cloak of the Mock", "Gauntlets of Waiting",
  "- MATRON VEXA'RI  2", "Shawl of Finished Business", "Wand of Nobody Yet",
  "- Sunken Fixture Halls  5",
  "- MORDREK THE LATE  3", "Boots of the Hollow", "Helm of Specimens", "Ring of Placeholders",
  "- WARDEN OF THE OTHER WING  2", "Bracers of Wet Ink", "Girdle of the Other Wing",
  "- Zone 994  1",
  "- KEEPER OF THE VAULT  1", "Idol of the Nameless Vault",
  "- No zone  2",
  "- TRASH  1", "Belt of the Long Corridor",
  "- OTHER  1", "Pattern: Sample Robe",
}

test("Priorities: All zones heads each zone and its bosses with the items shown under them, then the items with their icons", function()
  local scene, parts = prioritiesOpen({ sample = true })
  eq(text(scene, parts.headline), "Copied 2 hours ago: 14 priorities.")
  deep_eq(listed(scene), ALL)
  -- a zone and a boss heading look different: the zone in the title font on the line color, the boss in gold on the track color
  local zone, boss = rowWith(scene, "Hollow Test Barrow  5"), rowWith(scene, "GRIMTOOTH THE TEST BOSS  3")
  eq(scene.game.state(zone.zoneTitle).fontObject, scene.kit.m.title)
  eq(scene.game.state(boss.bossTitle).fontObject, scene.kit.m.gold)
  local line, track = scene.kit.colors.line, scene.kit.colors.track
  deep_eq(scene.game.state(zone.ground).color, { line[1], line[2], line[3], 1 })
  deep_eq(scene.game.state(boss.ground).color, { track[1], track[2], track[3], 1 })
  -- an item: its icon on the left, as tall as its row; the player's item in green; one typed by hand gets the question mark
  local blade, cloak = rowWith(scene, "Blade of the Fixture"), rowWith(scene, "Cloak of the Mock")
  eq(scene.game.state(blade.icon).texture, "Interface\\Icons\\INV_Sword_27")
  eq(scene.game.state(blade.icon).width, scene.game.state(blade.frame).height)
  eq(scene.game.state(blade.icon).points[1].point, "LEFT")
  eq(scene.game.state(rowWith(scene, "Pattern: Sample Robe").icon).texture, QUESTION_MARK)
  deep_eq(rgb(color(scene, blade.label)), rgb(scene.kit.colors.good))
  deep_eq(rgb(color(scene, cloak.label)), rgb(scene.kit.colors.text))
  -- the icon lines up with the name of the boss above it
  eq(scene.game.state(blade.icon).points[1].x, scene.game.state(boss.bossTitle).points[1].x)
  -- the first item on screen is picked: on the right its icon, its name and its lines (Glass Spire's, with no council note)
  local shard = rowWith(scene, "Shard of the Glass Spire")
  is_true(visible(scene, shard.picked))
  eq(text(scene, parts.title), "Shard of the Glass Spire")
  eq(scene.game.state(parts.titleIcon).texture, "Interface\\Icons\\INV_Misc_Gem_01")
  eq(text(scene, parts.note), "")
  deep_eq(texts(scene, parts.lineRows, "name"), { "Marek Oakhart", "Nessa Pennyfold" })
  -- a click on an item shows it on the right: its icon, its name, its council note and its lines
  press(scene, blade.frame)
  is_true(visible(scene, blade.picked))
  eq(visible(scene, shard.picked), false)
  eq(text(scene, parts.title), "Blade of the Fixture")
  eq(scene.game.state(parts.titleIcon).texture, "Interface\\Icons\\INV_Sword_27")
  eq(text(scene, parts.note), "Tanks first; then DPS. Re-check the order after the second kill.")
  deep_eq(texts(scene, parts.lineRows, "name"), { "Jorren Ashvale", "Mirelle Dunmore", "Tobin Ashvale",
    "any warlock who didn't get the cloak", "Jorren Ashvale" })
  deep_eq(texts(scene, parts.lineRows, "tag"), { "RECEIVED Nov 28", "NEXT UP", "", "", "" })
  local gold = scene.kit.colors.gold
  deep_eq(rgb(color(scene, parts.lineRows[2].number)), rgb(gold)) -- (the next one, as its NEXT UP)
  local selected = scene.kit.colors.selected
  deep_eq(scene.game.state(parts.lineRows[2].ground).color, { selected[1], selected[2], selected[3], 1 }) -- (the player's own)
  -- a click on another item shows it on the right; the list stays as it is
  press(scene, cloak.frame)
  eq(text(scene, parts.title), "Cloak of the Mock")
  eq(text(scene, parts.note), "")
  deep_eq(texts(scene, parts.lineRows, "name"), { "Garrick Vole", "Orrin Vale", "Lysa Thorne", "Corin Eastwick" })
  deep_eq(texts(scene, parts.lineRows, "tag"), { "RECEIVED", "NEXT UP", "", "" }) -- (an award the copy gives no date)
  is_true(visible(scene, cloak.picked))
  eq(visible(scene, blade.picked), false)
  deep_eq(listed(scene), ALL)
  deep_eq(scene.errors, {})
end)

-- The line rows on the right, each as "<n> <name> | <tag>", and whether a tag is gold (next) or muted.
local function lineTags(scene, parts)
  local out = {}
  for _, entry in ipairs(parts.lineRows) do
    if visible(scene, entry.frame) then
      out[#out + 1] = text(scene, entry.number) .. " " .. text(scene, entry.name) .. " | " .. text(scene, entry.tag)
    end
  end
  return out
end

test("Priorities: each line's tag at its right end, as the Raid Desk labels it; the next one gold, received and done muted", function()
  local scene, parts = prioritiesOpen({ sample = true })
  local gold, muted = rgb(scene.kit.colors.gold), rgb(scene.kit.colors.muted)
  press(scene, rowWith(scene, "Blade of the Fixture").frame)
  deep_eq(lineTags(scene, parts), { "1 Jorren Ashvale | RECEIVED Nov 28", "2 Mirelle Dunmore | NEXT UP", "3 Tobin Ashvale | ",
    "4 any warlock who didn't get the cloak | ", "5 Jorren Ashvale | " })
  deep_eq(rgb(color(scene, parts.lineRows[1].tag)), muted)
  deep_eq(rgb(color(scene, parts.lineRows[2].tag)), gold)
  eq(visible(scene, parts.lineRows[3].tag), false)
  -- the first line next: TOP PICK, its number gold too
  press(scene, rowWith(scene, "Gauntlets of Waiting").frame)
  eq(lineTags(scene, parts)[1], "1 Garrick Vole | TOP PICK")
  deep_eq(rgb(color(scene, parts.lineRows[1].tag)), gold)
  deep_eq(rgb(color(scene, parts.lineRows[1].number)), gold)
  -- a finished note: DONE, muted; the first line, still open, TOP PICK
  press(scene, rowWith(scene, "Ring of Placeholders").frame)
  deep_eq(lineTags(scene, parts), { "1 Kell Mosswood | TOP PICK", "2 Paladins after the raid lead decides | DONE",
    "3 Liora Northcott | " })
  deep_eq(rgb(color(scene, parts.lineRows[2].tag)), muted)
  -- an open note next, though it is the first line: NEXT UP
  press(scene, rowWith(scene, "Girdle of the Other Wing").frame)
  deep_eq(lineTags(scene, parts), { "1 Open roll | NEXT UP" })
  deep_eq(rgb(color(scene, parts.lineRows[1].tag)), gold)
  -- every line received: dates of this year without it, last year's with it; no tag gold
  press(scene, rowWith(scene, "Shawl of Finished Business").frame)
  local shawl = lineTags(scene, parts)
  eq(shawl[1], "1 Zorn Quillby | RECEIVED Dec 2")
  is_true(string.find(shawl[2], "^2 Aldebrand Featherstonehaugh") ~= nil)
  is_true(string.find(shawl[2], " | RECEIVED Nov 28, 2025$") ~= nil)
  deep_eq(rgb(color(scene, parts.lineRows[2].tag)), muted)
  -- a line row painted again for another item takes its new tag, or none
  press(scene, rowWith(scene, "Bracers of Wet Ink").frame)
  deep_eq(lineTags(scene, parts), { "1 Mirelle Dunmore | TOP PICK" })
  deep_eq(scene.errors, {})
end)

test("Priorities: a received date of another year than this one shows its year", function()
  local scene, parts = prioritiesOpen({ sample = { year = 2027 } })
  press(scene, rowWith(scene, "Blade of the Fixture").frame)
  eq(lineTags(scene, parts)[1], "1 Jorren Ashvale | RECEIVED Nov 28, 2026")
end)

test("Priorities: the zone dropdown lists All zones, the zones A to Z, Zone <id> and No zone with their counts; a pick is saved", function()
  local scene, parts = prioritiesOpen({ sample = true })
  local drop = parts.zone
  eq(text(scene, drop.button), "Zone: All zones")
  press(scene, drop.button)
  is_true(visible(scene, drop.popup))
  deep_eq(texts(scene, drop.lines, "text"), { "All zones", "Glass Spire", "Hollow Test Barrow", "Sunken Fixture Halls", "Zone 994",
    "No zone" })
  deep_eq(texts(scene, drop.lines, "count"), { "14", "1", "5", "5", "1", "2" })
  is_true(visible(scene, drop.lines[1].selected))
  eq(visible(scene, drop.lines[2].selected), false)
  -- a zone named by its encounter: the button says its name, its boss heading the boss alone
  press(scene, drop.lines[2].frame)
  eq(text(scene, drop.button), "Zone: Glass Spire")
  eq(scene.settings.priorities.zone, 993)
  deep_eq(listed(scene), { "- SHARD LORD  1", "Shard of the Glass Spire" })
  press(scene, drop.button)
  -- one zone: its boss headings, then their items; the first of them is picked
  press(scene, drop.lines[4].frame)
  eq(visible(scene, drop.popup), false)
  eq(text(scene, drop.button), "Zone: Sunken Fixture Halls")
  eq(scene.settings.priorities.zone, 992)
  deep_eq(listed(scene), { "- MORDREK THE LATE  3", "Boots of the Hollow", "Helm of Specimens", "Ring of Placeholders",
    "- WARDEN OF THE OTHER WING  2", "Bracers of Wet Ink", "Girdle of the Other Wing" })
  eq(text(scene, parts.title), "Boots of the Hollow")
  -- (a boss heading starts at the left edge with one zone, one step in with All zones)
  eq(scene.game.state(rowWith(scene, "MORDREK THE LATE  3").marker).points[1].x, scene.kit.m.gap)
  press(scene, drop.button)
  is_true(visible(scene, drop.lines[4].selected))
  press(scene, drop.lines[6].frame)
  eq(scene.settings.priorities.zone, "none")
  deep_eq(listed(scene), { "- TRASH  1", "Belt of the Long Corridor", "- OTHER  1", "Pattern: Sample Robe" })
  -- the button again closes the list without a pick
  press(scene, drop.button)
  press(scene, drop.button)
  eq(visible(scene, drop.popup), false)
  eq(scene.settings.priorities.zone, "none")
  press(scene, drop.button)
  press(scene, drop.lines[1].frame)
  eq(scene.settings.priorities.zone, nil)
  deep_eq(listed(scene), ALL)
  -- the window asks the model with its choices
  local last = scene.calls[#scene.calls]
  eq(last[1], "prioritiesModel")
  eq(last[2].zone, nil)
  deep_eq(scene.errors, {})
end)

test("Priorities: a click on a heading closes it and another opens it; the closed headings are kept in settings.priorities", function()
  local scene, parts = prioritiesOpen({ sample = true })
  press(scene, rowWith(scene, "Blade of the Fixture").frame)
  press(scene, rowWith(scene, "GRIMTOOTH THE TEST BOSS  3").frame)
  deep_eq(scene.settings.priorities.collapsed, { "b:991|grimtooth the test boss" })
  local after = listed(scene)
  deep_eq({ after[4], after[5], after[6] }, { "- Hollow Test Barrow  5", "+ GRIMTOOTH THE TEST BOSS  3", "- MATRON VEXA'RI  2" })
  eq(rowWith(scene, "Blade of the Fixture"), nil)
  -- the item picked stays on the right while its boss is closed
  eq(text(scene, parts.title), "Blade of the Fixture")
  -- a closed zone hides its bosses and items, and keeps its count
  press(scene, rowWith(scene, "Sunken Fixture Halls  5").frame)
  deep_eq(scene.settings.priorities.collapsed, { "b:991|grimtooth the test boss", "z:992" })
  eq(rowWith(scene, "MORDREK THE LATE  3"), nil)
  eq(text(scene, rowWith(scene, "Sunken Fixture Halls  5").marker), "+")
  press(scene, rowWith(scene, "GRIMTOOTH THE TEST BOSS  3").frame)
  deep_eq(scene.settings.priorities.collapsed, { "z:992" })
  is_true(rowWith(scene, "Blade of the Fixture") ~= nil)
  -- with one zone, a boss closes the same way
  press(scene, parts.zone.button)
  press(scene, parts.zone.lines[3].frame)
  press(scene, rowWith(scene, "MATRON VEXA'RI  2").frame)
  deep_eq(listed(scene), { "- GRIMTOOTH THE TEST BOSS  3", "Blade of the Fixture", "Cloak of the Mock", "Gauntlets of Waiting",
    "+ MATRON VEXA'RI  2" })
  deep_eq(scene.settings.priorities.collapsed, { "z:992", "b:991|matron vexa'ri" })
  deep_eq(scene.errors, {})
end)

test("Priorities: Collapse all closes every boss shown and Expand all opens every heading; each is dimmed when it has nothing to do", function()
  local scene, parts = prioritiesOpen({ sample = true })
  is_true(enabled(scene, parts.collapse))
  eq(enabled(scene, parts.expand), false)
  press(scene, parts.collapse)
  deep_eq(listed(scene), { "- Glass Spire  1", "+ SHARD LORD  1", "- Hollow Test Barrow  5", "+ GRIMTOOTH THE TEST BOSS  3",
    "+ MATRON VEXA'RI  2", "- Sunken Fixture Halls  5", "+ MORDREK THE LATE  3", "+ WARDEN OF THE OTHER WING  2",
    "- Zone 994  1", "+ KEEPER OF THE VAULT  1", "- No zone  2", "+ TRASH  1", "+ OTHER  1" })
  eq(#scene.settings.priorities.collapsed, 8)
  eq(enabled(scene, parts.collapse), false)
  is_true(enabled(scene, parts.expand))
  -- Expand all opens a closed zone too
  press(scene, rowWith(scene, "Hollow Test Barrow  5").frame)
  press(scene, parts.expand)
  deep_eq(listed(scene), ALL)
  deep_eq(scene.settings.priorities.collapsed, {})
  eq(enabled(scene, parts.expand), false)
  -- with one zone they act on its bosses only
  press(scene, parts.zone.button)
  press(scene, parts.zone.lines[3].frame)
  press(scene, parts.collapse)
  deep_eq(scene.settings.priorities.collapsed, { "b:991|grimtooth the test boss", "b:991|matron vexa'ri" })
  deep_eq(scene.errors, {})
end)

test("Priorities: Only mine opens every heading; what is closed meanwhile lasts until it is turned off; the saved choice comes back", function()
  local scene, parts = prioritiesOpen({ sample = true })
  press(scene, rowWith(scene, "GRIMTOOTH THE TEST BOSS  3").frame)
  parts.mine:SetChecked(true)
  press(scene, parts.mine)
  eq(scene.settings.priorities.mine, true)
  deep_eq(listed(scene), { "- Hollow Test Barrow  1", "- GRIMTOOTH THE TEST BOSS  1", "Blade of the Fixture",
    "- Sunken Fixture Halls  1", "- WARDEN OF THE OTHER WING  1", "Bracers of Wet Ink" })
  local state = scene.calls[#scene.calls][2]
  eq(state.mine, true)
  eq(state.openAll, true)
  -- closed while Only mine is on: not saved
  press(scene, rowWith(scene, "WARDEN OF THE OTHER WING  1").frame)
  eq(rowWith(scene, "Bracers of Wet Ink"), nil)
  deep_eq(scene.settings.priorities.collapsed, { "b:991|grimtooth the test boss" })
  -- turned off: the saved choice is back, and what was closed meanwhile is open
  parts.mine:SetChecked(false)
  press(scene, parts.mine)
  eq(scene.settings.priorities.mine, nil)
  eq(text(scene, rowWith(scene, "GRIMTOOTH THE TEST BOSS  3").marker), "+")
  is_true(rowWith(scene, "Bracers of Wet Ink") ~= nil)
  -- on again: every heading starts open
  parts.mine:SetChecked(true)
  press(scene, parts.mine)
  is_true(rowWith(scene, "Bracers of Wet Ink") ~= nil)
  is_true(rowWith(scene, "Blade of the Fixture") ~= nil)
  -- Collapse all while Only mine is on is not saved either
  press(scene, parts.collapse)
  deep_eq(scene.settings.priorities.collapsed, { "b:991|grimtooth the test boss" })
  -- nothing of the player's: the line says so
  local nobody = prioritiesOpen({ sample = { me = "Nobody Atall" } })
  nobody.parts.priorities.mine:SetChecked(true)
  press(nobody, nobody.parts.priorities.mine)
  deep_eq(listed(nobody), {})
  eq(text(nobody, nobody.parts.priorities.itemsEmpty), "You are on none of these lists.")
  deep_eq(scene.errors, {})
end)

test("Priorities: Hide completed & unassigned hides a list nobody is on and a complete one, keeps an open note; it is saved", function()
  local scene, parts = prioritiesOpen({ sample = true })
  eq(text(scene, parts.hide.label), "Hide completed & unassigned")
  parts.hide:SetChecked(true)
  press(scene, parts.hide)
  eq(scene.settings.priorities.hide, true)
  local shown = listed(scene)
  deep_eq({ shown[4], shown[5], shown[6], shown[7], shown[8], shown[9] }, { "- Hollow Test Barrow  3",
    "- GRIMTOOTH THE TEST BOSS  3", "Blade of the Fixture", "Cloak of the Mock", "Gauntlets of Waiting", "- Sunken Fixture Halls  5" })
  eq(rowWith(scene, "Shawl of Finished Business"), nil) -- every line received
  eq(rowWith(scene, "Wand of Nobody Yet"), nil) -- nobody listed
  eq(rowWith(scene, "MATRON VEXA'RI  2"), nil)
  is_true(rowWith(scene, "Girdle of the Other Wing") ~= nil) -- only an open note: neither
  is_true(rowWith(scene, "Pattern: Sample Robe") ~= nil)
  -- both boxes together
  parts.mine:SetChecked(true)
  press(scene, parts.mine)
  deep_eq(listed(scene), { "- Hollow Test Barrow  1", "- GRIMTOOTH THE TEST BOSS  1", "Blade of the Fixture",
    "- Sunken Fixture Halls  1", "- WARDEN OF THE OTHER WING  1", "Bracers of Wet Ink" })
  -- a zone where every list is complete or unassigned: the line says so
  parts.mine:SetChecked(false)
  press(scene, parts.mine)
  local night = scene.ns.UI.Sample.prioritiesNight()
  night.priorities = { night.priorities[4], night.priorities[5] }
  local done = prioritiesOpen({ sample = { night = night } })
  done.parts.priorities.hide:SetChecked(true)
  press(done, done.parts.priorities.hide)
  deep_eq(listed(done), {})
  eq(text(done, done.parts.priorities.itemsEmpty), "Every item here is completed or unassigned.")
  eq(text(done, done.parts.priorities.title), "")
  deep_eq(scene.errors, {})
end)

test("Priorities: hovering an item shows the game's tooltip beside the list and leaving hides it; without an id or unknown, its name", function()
  local scene, parts = prioritiesOpen({ sample = true })
  local blade = rowWith(scene, "Blade of the Fixture")
  scene.game.fire(blade.frame, "OnEnter")
  deep_eq(scene.tips, { { "owner", blade.frame, "ANCHOR_RIGHT" }, { "link", "item:900101" }, { "show" } })
  scene.game.fire(blade.frame, "OnLeave")
  deep_eq(scene.tips[4], { "hide" })
  -- typed by hand: no item id, so the name alone
  scene.tips = {}
  local pattern = rowWith(scene, "Pattern: Sample Robe")
  scene.game.fire(pattern.frame, "OnEnter")
  local gold = scene.kit.colors.gold
  deep_eq(scene.tips, { { "owner", pattern.frame, "ANCHOR_RIGHT" }, { "title", "Pattern: Sample Robe", gold[1], gold[2], gold[3] },
    { "show" } })
  -- an id the game does not know: the name too
  scene.tips = {}
  scene.items.unknown[900112] = true
  scene.game.fire(rowWith(scene, "Belt of the Long Corridor").frame, "OnEnter")
  eq(scene.tips[2][1], "title")
  eq(scene.tips[2][2], "Belt of the Long Corridor")
  -- a heading has no tooltip
  scene.tips = {}
  scene.game.fire(rowWith(scene, "GRIMTOOTH THE TEST BOSS  3").frame, "OnEnter")
  deep_eq(scene.tips, {})
  -- the item on the right (the first on screen, Glass Spire's): the same tooltip, under its name
  scene.game.fire(parts.titleHit, "OnEnter")
  deep_eq(scene.tips, { { "owner", parts.titleHit, "ANCHOR_NONE" }, { "point", "TOPLEFT", parts.titleHit, "BOTTOMLEFT" },
    { "link", "item:900111" }, { "show" } })
  scene.game.fire(parts.titleHit, "OnLeave")
  deep_eq(scene.tips[#scene.tips], { "hide" })
  press(scene, pattern.frame)
  scene.tips = {}
  scene.game.fire(parts.titleHit, "OnEnter")
  eq(scene.tips[3][2], "Pattern: Sample Robe")
  eq(scene.game.state(parts.titleIcon).texture, QUESTION_MARK)
  -- no tooltip in the game: nothing raises
  scene.game.env.GameTooltip = nil
  scene.game.fire(blade.frame, "OnEnter")
  scene.game.fire(blade.frame, "OnLeave")
  deep_eq(scene.errors, {})
  deep_eq(scene.game.audit(), {})
end)

test("Priorities: a repaint the player did not start keeps the tooltip on what is under the pointer now, and the zone list open", function()
  -- (main.repaint: after a copy came in by the sync, or an award; the pointer has not moved, so no OnEnter or OnLeave comes)
  local sample = {}
  local scene, parts = prioritiesOpen({ sample = sample })
  local Sample = scene.ns.UI.Sample
  local withoutBlade = Sample.prioritiesNight()
  table.remove(withoutBlade.priorities, 1)
  local withoutShard = Sample.prioritiesNight()
  for index, priority in ipairs(withoutShard.priorities) do
    if priority.id == "pr-shard" then table.remove(withoutShard.priorities, index) break end
  end
  -- the pointer on the gauntlets; a copy without the blade puts the Matron's heading on that line: the tooltip goes
  local line = rowWith(scene, "Gauntlets of Waiting")
  scene.game.fire(line.frame, "OnEnter")
  sample.night = withoutBlade
  scene.tips = {}
  scene.main.repaint()
  eq(text(scene, line.bossTitle), "MATRON VEXA'RI  2")
  deep_eq(scene.tips, { { "hide" } })
  scene.game.fire(line.frame, "OnLeave")
  -- the pointer on the cloak; the blade back puts it on that line: its tooltip shows
  line = rowWith(scene, "Cloak of the Mock")
  scene.game.fire(line.frame, "OnEnter")
  sample.night = nil
  scene.tips = {}
  scene.main.repaint()
  eq(text(scene, line.label), "Blade of the Fixture")
  deep_eq(scene.tips, { { "owner", line.frame, "ANCHOR_RIGHT" }, { "link", "item:900101" }, { "show" } })
  -- the same item on the line: nothing changes
  scene.tips = {}
  scene.main.repaint()
  deep_eq(scene.tips, {})
  -- the line gone (nothing in the addon): the tooltip goes
  sample.night = false
  scene.main.repaint()
  deep_eq(scene.tips, { { "hide" } })
  scene.game.fire(line.frame, "OnLeave")
  -- the pointer on the item on the right: the item that comes there shows its tooltip
  sample.night = nil
  scene.main.repaint()
  eq(text(scene, parts.title), "Shard of the Glass Spire")
  scene.game.fire(parts.titleHit, "OnEnter")
  sample.night = withoutShard
  scene.tips = {}
  scene.main.repaint()
  eq(text(scene, parts.title), "Blade of the Fixture")
  deep_eq(scene.tips, { { "owner", parts.titleHit, "ANCHOR_NONE" }, { "point", "TOPLEFT", parts.titleHit, "BOTTOMLEFT" },
    { "link", "item:900101" }, { "show" } })
  sample.night = false
  scene.tips = {}
  scene.main.repaint()
  deep_eq(scene.tips, { { "hide" } })
  scene.game.fire(parts.titleHit, "OnLeave")
  -- another tab picked while the pointer was on a line: back on the tab, no tooltip comes by itself
  sample.night = nil
  scene.main.repaint()
  scene.game.fire(rowWith(scene, "Cloak of the Mock").frame, "OnEnter")
  scene.main.select("history")
  sample.night = withoutBlade
  scene.tips = {}
  scene.main.select("priorities")
  deep_eq(scene.tips, {})
  -- the zone list open: a repaint leaves it open, painted again with the zones of now
  sample.night = withoutBlade
  scene.main.repaint()
  press(scene, parts.zone.button)
  is_true(visible(scene, parts.zone.popup))
  local more = Sample.prioritiesNight()
  more.priorities[#more.priorities + 1] = { id = "pr-orb", item = "Orb of the New Wing", itemId = 900114, zoneId = 995,
    encounter = "Keeper of the New Wing", lines = { { k = 3 } } }
  sample.night = more
  scene.main.repaint()
  is_true(visible(scene, parts.zone.popup))
  deep_eq(texts(scene, parts.zone.lines, "text"), { "All zones", "Glass Spire", "Hollow Test Barrow", "Sunken Fixture Halls", "Zone 994",
    "Zone 995", "No zone" })
  -- a change the player makes closes it
  press(scene, rowWith(scene, "GRIMTOOTH THE TEST BOSS  3").frame)
  eq(visible(scene, parts.zone.popup), false)
  deep_eq(scene.errors, {})
  deep_eq(scene.game.audit(), {})
end)

test("Priorities: an icon the game does not have yet is the question mark until GET_ITEM_INFO_RECEIVED; no C_Item never raises", function()
  local icons = {}
  for id, texture in pairs({ [900101] = "Interface\\Icons\\INV_Sword_27" }) do icons[id] = texture end
  local scene, parts = prioritiesOpen({ sample = true, items = { icons = icons, unknown = {} } })
  local cloak = rowWith(scene, "Cloak of the Mock")
  eq(scene.game.state(cloak.icon).texture, QUESTION_MARK)
  eq(scene.game.state(rowWith(scene, "Blade of the Fixture").icon).texture, "Interface\\Icons\\INV_Sword_27")
  is_true(scene.game.state(parts.events).events.GET_ITEM_INFO_RECEIVED == true)
  local asked = #scene.asked
  eq(asked, 12) -- (every item with an id but the blade, once)
  -- painted again: not asked again
  press(scene, parts.expand)
  scene.main.select("history")
  scene.main.select("priorities")
  eq(#scene.asked, asked)
  -- the cloak's picture comes
  icons[900102] = "Interface\\Icons\\INV_Misc_Cape_18"
  scene.game.send("GET_ITEM_INFO_RECEIVED", 900102, true)
  eq(scene.game.state(cloak.icon).texture, "Interface\\Icons\\INV_Misc_Cape_18")
  is_true(scene.game.state(parts.events).events.GET_ITEM_INFO_RECEIVED == true) -- (eleven more to come)
  for id = 900103, 900113 do
    icons[id] = "Interface\\Icons\\INV_Misc_Gem_01"
    scene.game.send("GET_ITEM_INFO_RECEIVED", id, true)
  end
  eq(scene.game.state(parts.events).events.GET_ITEM_INFO_RECEIVED, nil)
  -- an event for an item nobody waits for does nothing
  scene.game.send("GET_ITEM_INFO_RECEIVED", 123, true)
  -- a client without C_Item: question marks, no question asked, nothing raises
  local bare = setup({ sample = true })
  bare.game.env.C_Item = nil
  bare.main.open("priorities")
  eq(bare.game.state(rowWith(bare, "Blade of the Fixture").icon).texture, QUESTION_MARK)
  eq(bare.game.state(bare.parts.priorities.events).events.GET_ITEM_INFO_RECEIVED, nil)
  bare.game.fire(rowWith(bare, "Blade of the Fixture").frame, "OnEnter")
  eq(bare.tips[2][2], "item:900101") -- (no way to ask whether the game knows it: its link)
  deep_eq(scene.errors, {})
  deep_eq(bare.errors, {})
end)

test("Priorities: a raider's window has the tab with the same lists, read only; a note the model leaves out does not show", function()
  local scene, parts = prioritiesOpen({ sample = { notes = false }, audience = { lootMaster = false, priorities = true } })
  eq(scene.main.current(), "priorities")
  deep_eq(scene.main.shownTabs(), { "history", "priorities", "group", "settings" })
  deep_eq(listed(scene), ALL)
  press(scene, rowWith(scene, "Blade of the Fixture").frame)
  eq(text(scene, parts.title), "Blade of the Fixture")
  eq(text(scene, parts.note), "")
  is_true(visible(scene, parts.zone.button) and visible(scene, parts.collapse) and visible(scene, parts.hide))
  deep_eq(scene.errors, {})
end)

test("Priorities: a /reload brings back the zone, the closed headings and both boxes (settings.priorities in the saved variables)", function()
  local first = prioritiesOpen({ sample = true })
  local parts = first.parts.priorities
  press(first, parts.zone.button)
  press(first, parts.zone.lines[3].frame)
  press(first, rowWith(first, "GRIMTOOTH THE TEST BOSS  3").frame)
  parts.hide:SetChecked(true)
  press(first, parts.hide)
  local saved = Saved.roundTrip({ settings = first.settings }).settings
  deep_eq(saved.priorities, { zone = 991, collapsed = { "b:991|grimtooth the test boss" }, hide = true })
  local again = prioritiesOpen({ sample = true, settings = saved })
  local p = again.parts.priorities
  eq(text(again, p.zone.button), "Zone: Hollow Test Barrow")
  deep_eq(listed(again), { "+ GRIMTOOTH THE TEST BOSS  3" })
  is_true(again.game.state(p.hide).checked)
  eq(again.game.state(p.mine).checked, false)
  -- Only mine is kept too, and opens every heading after the /reload
  p.mine:SetChecked(true)
  press(again, p.mine)
  local third = prioritiesOpen({ sample = true, settings = Saved.roundTrip({ settings = again.settings }).settings })
  is_true(third.game.state(third.parts.priorities.mine).checked)
  deep_eq(listed(third), { "- GRIMTOOTH THE TEST BOSS  1", "Blade of the Fixture" })
  third.parts.priorities.mine:SetChecked(false)
  press(third, third.parts.priorities.mine)
  deep_eq(listed(third), { "+ GRIMTOOTH THE TEST BOSS  3" })
  -- a remembered zone the night no longer has: All zones, and the choice stays for a night that has it
  local gone = prioritiesOpen({ sample = true, settings = { priorities = { zone = 995 } } })
  eq(text(gone, gone.parts.priorities.zone.button), "Zone: All zones")
  deep_eq(listed(gone), ALL)
  eq(gone.settings.priorities.zone, 995)
  deep_eq(first.errors, {})
  deep_eq(again.errors, {})
end)

test("Priorities: with no item picked, the right side shows the first item on screen, never one under a closed heading", function()
  -- after a /reload: one zone, its first boss closed: the first item of the next boss, marked in the list
  local scene, parts = prioritiesOpen({ sample = true, settings = { priorities = { zone = 992, collapsed = { "b:992|mordrek the late" } } } })
  deep_eq(listed(scene), { "+ MORDREK THE LATE  3", "- WARDEN OF THE OTHER WING  2", "Bracers of Wet Ink", "Girdle of the Other Wing" })
  eq(text(scene, parts.title), "Bracers of Wet Ink")
  is_true(visible(scene, rowWith(scene, "Bracers of Wet Ink").picked))
  -- All zones with the first zone closed: the first item of the next zone
  local zone = prioritiesOpen({ sample = true, settings = { priorities = { collapsed = { "z:993" } } } })
  eq(text(zone, zone.parts.priorities.title), "Blade of the Fixture")
  -- a zone picked where the item on the right is not, its first boss closed: the first item on screen there
  local picked = prioritiesOpen({ sample = true, settings = { priorities = { collapsed = { "b:992|mordrek the late" } } } })
  eq(text(picked, picked.parts.priorities.title), "Shard of the Glass Spire")
  press(picked, picked.parts.priorities.zone.button)
  press(picked, picked.parts.priorities.zone.lines[4].frame)
  eq(text(picked, picked.parts.priorities.title), "Bracers of Wet Ink")
  -- every heading shown closed: the first item of the list, as before
  local closed = prioritiesOpen({ sample = true,
    settings = { priorities = { zone = 991, collapsed = { "b:991|grimtooth the test boss", "b:991|matron vexa'ri" } } } })
  deep_eq(listed(closed), { "+ GRIMTOOTH THE TEST BOSS  3", "+ MATRON VEXA'RI  2" })
  eq(text(closed, closed.parts.priorities.title), "Blade of the Fixture")
  -- an item the player clicked stays on the right when its heading closes
  press(scene, rowWith(scene, "Girdle of the Other Wing").frame)
  press(scene, rowWith(scene, "WARDEN OF THE OTHER WING  2").frame)
  eq(text(scene, parts.title), "Girdle of the Other Wing")
  deep_eq(scene.errors, {})
  deep_eq(zone.errors, {})
  deep_eq(picked.errors, {})
  deep_eq(closed.errors, {})
end)

test("Priorities: a \"|\" typed on the Raid Desk shows as typed in a zone, a boss, an item, the dropdown, a line and the tooltip", function()
  local night = {
    at = 1796866200 - 3600, zones = { { zoneId = 991, name = "Barrow |cffff0000Red" } }, roster = {},
    bosses = { { npcId = 990001, name = "Boss |notes|", zoneId = 991 } },
    priorities = {
      { id = "pr-pipe", item = "Blade |Hitem|h", encounter = "Boss |notes|", note = "see |notes|", lines = {
        { text = "see |notes| in Discord" }, { name = "Garrick |cffff0000Vole", awarded = true } } },
    },
  }
  local scene, parts = prioritiesOpen({ sample = { night = night } })
  deep_eq(listed(scene), { "- Barrow ||cffff0000Red  1", "- BOSS ||NOTES||  1", "Blade ||Hitem||h" })
  eq(text(scene, parts.title), "Blade ||Hitem||h")
  eq(text(scene, parts.note), "see ||notes||")
  deep_eq(texts(scene, parts.lineRows, "name"), { "see ||notes|| in Discord", "Garrick ||cffff0000Vole" })
  deep_eq(texts(scene, parts.lineRows, "tag"), { "NEXT UP", "RECEIVED" })
  press(scene, parts.zone.button)
  deep_eq(texts(scene, parts.zone.lines, "text"), { "All zones", "Barrow ||cffff0000Red" })
  press(scene, parts.zone.lines[2].frame)
  eq(text(scene, parts.zone.button), "Zone: Barrow ||cffff0000Red")
  scene.game.fire(rowWith(scene, "Blade ||Hitem||h").frame, "OnEnter")
  eq(scene.tips[2][2], "Blade ||Hitem||h")
  deep_eq(scene.errors, {})
end)

test("Priorities: with nothing in the addon the headline says so, the lists are empty and both buttons are dimmed", function()
  local scene, parts = prioritiesOpen()
  eq(text(scene, parts.headline), "No priorities in the addon yet.")
  deep_eq(listed(scene), {})
  eq(text(scene, parts.title), "")
  eq(visible(scene, parts.titleIcon), false)
  eq(text(scene, parts.zone.button), "Zone: All zones")
  eq(enabled(scene, parts.collapse), false)
  eq(enabled(scene, parts.expand), false)
  parts.mine:SetChecked(true)
  press(scene, parts.mine)
  eq(text(scene, parts.itemsEmpty), "")
  scene.game.fire(parts.titleHit, "OnEnter")
  deep_eq(scene.tips, {})
  deep_eq(scene.errors, {})
end)

test("Priorities: compact and roomy, the top row and the lists hold together in every state (nothing overlaps or is cut)", function()
  for _, density in ipairs({ "compact", "roomy" }) do
    local night
    local scene, parts = prioritiesOpen({ density = density, sample = { night = (function()
      night = setup().ns.UI.Sample.prioritiesNight()
      night.zones[#night.zones + 1] = { zoneId = 995, name = "The Very Long Name of a Zone Somebody Typed Into the Raid Desk" }
      night.priorities[#night.priorities + 1] = { id = "pr-long", item = "A Very Long Item Name That Goes On and On Past the Edge",
        itemId = 900101, zoneId = 995, encounter = "An Encounter With a Very Long Name Indeed, Longer Than the List",
        lines = { { text = "a note that is long enough to be cut at the end of its line in the list on the right side" } } }
      night.priorities[#night.priorities + 1] = { id = "pr-long-name", item = "Cord of the Longest Name", itemId = 900102, zoneId = 995,
        encounter = "Keeper of Names", lines = { { name = "Bartholomew Featherstonehaugh-Quillingsworth of the Northern Marches and the Southern Reaches, Keeper of Long Names",
          awarded = true, awardedAt = "2025-11-28" }, { k = 2 } } }
      return night
    end)() } })
    local function check(what)
      local problems = Intact.problems(scene.game, scene.main.frame)
      if #problems > 0 then error(density .. ", " .. what .. ": " .. table.concat(problems, "; ")) end
    end
    check("All zones")
    press(scene, parts.zone.button)
    check("the dropdown open")
    press(scene, parts.zone.lines[2].frame)
    check("one zone")
    press(scene, parts.collapse)
    check("Collapse all")
    parts.hide:SetChecked(true)
    press(scene, parts.hide)
    parts.mine:SetChecked(true)
    press(scene, parts.mine)
    check("both boxes")
    press(scene, parts.zone.button)
    press(scene, parts.zone.lines[1].frame)
    parts.mine:SetChecked(false)
    press(scene, parts.mine)
    local long
    for _, entry in ipairs(parts.itemRows) do
      if visible(scene, entry.label) and string.find(text(scene, entry.label), "^A Very Long Item Name") then long = entry end
    end
    is_true(string.find(text(scene, long.label), "...", 1, true) ~= nil) -- (cut to fit)
    press(scene, long.frame)
    is_true(string.find(text(scene, parts.title), "^A Very Long Item Name") ~= nil)
    check("a long name picked")
    -- a long name with a tag of last year's date: the name is cut to the room the tag leaves, the tag is whole, nothing overlaps
    -- (the Shawl's name fits beside it; the Cord's is cut)
    parts.hide:SetChecked(false)
    press(scene, parts.hide)
    for _, item in ipairs({ "Shawl of Finished Business", "Cord of the Longest Name" }) do
      press(scene, rowWith(scene, item).frame)
      check(item .. " picked")
      local layout = dofile("tests/support/layout.lua").new(scene.game)
      local dated = item == "Cord of the Longest Name" and parts.lineRows[1] or parts.lineRows[2]
      eq(text(scene, dated.tag), "RECEIVED Nov 28, 2025")
      if item == "Cord of the Longest Name" then is_true(string.find(text(scene, dated.name), "...", 1, true) ~= nil) end
      for _, entry in ipairs(parts.lineRows) do
        if visible(scene, entry.frame) and visible(scene, entry.tag) then
          local name, tag, row = layout.rect(entry.name), layout.rect(entry.tag), layout.rect(entry.frame)
          if name.right > tag.left + 0.5 then error(density .. ": " .. text(scene, entry.name) .. " runs into its tag") end
          if tag.right > row.right + 0.5 or name.left < row.left - 0.5 then error(density .. ": a line runs out of its row") end
          -- the tag's text is as wide as its box at most (Intact checks that too), and the name's
          is_true(layout.text(entry.tag).width <= tag.width + 0.5)
          is_true(layout.text(entry.name).width <= name.width + 0.5)
        end
      end
    end
    deep_eq(scene.errors, {})
  end
end)
