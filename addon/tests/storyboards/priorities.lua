-- The Priorities tab of the main window (ADDON-004 as proposed, the loot owner's decisions of 2026-11-30): the zone dropdown, the
-- zone and boss headings that close, the item rows with their icons, Hide completed & unassigned and Only mine. The window is the
-- addon's real code (ui/MainWindow.lua, with the loot session panel, the loot history and the version list docked as the addon docks
-- them) on the real core/PriorityView; the night is invented (ui/Sample.lua's prioritiesNight), seen by Mirelle Dunmore. The game's
-- item icons are placeholders here (one color per picture file; the question mark has its own). Invented names only.

local FILES = { "core/Names", "core/Council", "core/History", "core/PriorityView", "ui/Kit", "ui/Sample", "ui/SessionPanel",
  "ui/HistoryWindow", "ui/VersionWindow", "ui/MainWindow" }

return function(story)
  story.describe("Priorities tab",
    "The guild's loot priorities the addon has, read only, for everyone with the addon. Top: the zone dropdown (All zones, every "
    .. "zone with a priority A to Z, No zone last), Collapse all and Expand all, Hide completed & unassigned, Only mine, and when "
    .. "the copy was made. Left: a heading for each zone and boss with the count of items shown, a click closes or opens it (+ is "
    .. "closed); each item with its icon, the player's own in green; hovering an item shows the game's tooltip of it. Right: the "
    .. "item picked, its council note and its lines, each with its tag as the Raid Desk labels it: RECEIVED, DONE, and in gold "
    .. "TOP PICK or NEXT UP. The addon adds the date the copy gives after RECEIVED (the year only when it is not this one); the "
    .. "Raid Desk's list shows RECEIVED without a date. The zone, the closed headings and both boxes are kept in the saved "
    .. "variables.")

  local NOW = 1796866200 -- 2026-12-10 01:30 UTC

  -- The main window on the Priorities tab. options: density, settings (settings.priorities: the saved choices), night (false: none),
  -- me (the player; default Mirelle Dunmore).
  local function open(options)
    options = options or {}
    local game = story.reset({})
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local Sample = ns.UI.Sample
    game.env.C_Item = {
      GetItemIconByID = function(id) return Sample.ITEM_ICONS[id] end,
      GetItemInfoInstant = function(id) return Sample.ITEM_ICONS[id] and id or nil end,
    }
    local kit = ns.UI.Kit.new({ density = options.density })
    local panelModel, panelRows = Sample.master()
    local log = Sample.historyLog(NOW)
    local docked = {}
    local main = ns.UI.MainWindow.new(kit, {
      refresh = {
        session = function() docked.session.update(panelModel) end,
        history = function()
          docked.history.update({ history = ns.History.build(log, function(at) return os.date("!*t", at) end), year = 2026,
            limit = 10000, today = ns.History.dayNumber(2026, 12, 10) })
        end,
        group = function() docked.group.update(Sample.versions()) end,
      },
      prioritiesModel = function(state) return Sample.priorities(state, { night = options.night, me = options.me }) end,
      deskModel = Sample.desk,
      councilModel = function() return Sample.council() end,
      settingsModel = function() return { minimapShown = true, version = "0.0.44" } end,
    }, { settings = options.settings or {} })
    docked.session = ns.UI.SessionPanel.new(kit, { model = function() return panelModel end, rows = function(n) return panelRows[n] or {} end },
      { dock = main.dock("session") })
    docked.history = ns.UI.HistoryWindow.new(kit, {}, { dock = main.dock("history") })
    docked.group = ns.UI.VersionWindow.new(kit, { model = Sample.versions }, { dock = main.dock("group") })
    main.ready()
    main.open("priorities")
    return main, game, main.parts.priorities
  end

  local function press(game, widget) game.fire(widget, "OnClick", "LeftButton") end
  -- The line of the list whose heading or item says `words`.
  local function row(game, parts, words)
    for _, entry in ipairs(parts.itemRows) do
      for _, label in ipairs({ entry.label, entry.zoneTitle, entry.bossTitle }) do
        if game.visible(label) and game.state(label).text == words then return entry end
      end
    end
    error("no line says " .. words)
  end
  local function pickZone(game, parts, n)
    press(game, parts.zone.button)
    press(game, parts.zone.lines[n].frame)
  end

  local _, game, parts = open()
  press(game, row(game, parts, "Blade of the Fixture").frame)
  story.snap("All zones: a heading for each zone and its bosses, with the count of items shown (Glass Spire, which the copy does "
    .. "not name, named by its boss's title, and its boss without the zone again); each item with its icon, the player's own in "
    .. "green; the Blade picked, its note and its lines on the right: Jorren RECEIVED Nov 28, Mirelle (the player) NEXT UP in gold")

  press(game, row(game, parts, "Shawl of Finished Business").frame)
  story.snap("The Shawl picked: every line received, each RECEIVED with its date, this year's without the year and last year's "
    .. "with it, beside a long name")
  press(game, row(game, parts, "Ring of Placeholders").frame)
  story.snap("The Ring picked: its first line, still open, is TOP PICK in gold; the finished note is DONE")
  press(game, row(game, parts, "Girdle of the Other Wing").frame)
  story.snap("The Girdle picked: an open note next is NEXT UP, even as the first line (as on the Raid Desk)")
  press(game, row(game, parts, "Blade of the Fixture").frame)

  press(game, parts.zone.button)
  story.snap("The zone dropdown: All zones, the zones A to Z with their counts (Glass Spire named by its boss's title, Zone 994 by "
    .. "nothing), No zone last")
  press(game, parts.zone.lines[3].frame)
  press(game, row(game, parts, "GRIMTOOTH THE TEST BOSS  3").frame)
  story.snap("One zone, Hollow Test Barrow, with Grimtooth closed (+): its items are hidden, its count stays; the item picked "
    .. "stays on the right")

  press(game, row(game, parts, "GRIMTOOTH THE TEST BOSS  3").frame)
  pickZone(game, parts, 1)
  press(game, parts.collapse)
  story.snap("Collapse all: every boss closed, the zones open and listing their bosses; Collapse all is off until one opens")
  press(game, parts.expand)

  parts.hide:SetChecked(true)
  press(game, parts.hide)
  story.snap("Hide completed & unassigned: the Shawl (every line received) and the Wand (nobody listed) are gone; the Girdle, "
    .. "with only an open note, stays")
  parts.hide:SetChecked(false)
  press(game, parts.hide)

  press(game, row(game, parts, "GRIMTOOTH THE TEST BOSS  3").frame)
  parts.mine:SetChecked(true)
  press(game, parts.mine)
  story.snap("Only mine: the items Mirelle Dunmore is on and has not received; every heading starts open (Grimtooth was closed), "
    .. "and the saved choice comes back when it is cleared")
  parts.mine:SetChecked(false)
  press(game, parts.mine)
  press(game, row(game, parts, "GRIMTOOTH THE TEST BOSS  3").frame)

  parts.items.scrollTo(10000)
  press(game, row(game, parts, "Pattern: Sample Robe").frame)
  story.snap("The bottom of All zones: Zone 994 (a zone neither the copy nor its boss's title names) and No zone; Pattern: Sample "
    .. "Robe, typed by hand without an item id, has the question mark and a tooltip with its name only")

  -- the same night, roomy
  local _, roomyGame, roomyParts = open({ density = "roomy" })
  press(roomyGame, row(roomyGame, roomyParts, "Cloak of the Mock").frame)
  story.snap("The same tab roomy, the Cloak picked: Garrick Vole RECEIVED without a date (the copy gives his award none), "
    .. "Orrin Vale NEXT UP")
  press(roomyGame, row(roomyGame, roomyParts, "Shawl of Finished Business").frame)
  story.snap("Roomy, the Shawl picked: RECEIVED Dec 2 and RECEIVED Nov 28, 2025 beside a long name")
  pickZone(roomyGame, roomyParts, 4)
  press(roomyGame, row(roomyGame, roomyParts, "MORDREK THE LATE  3").frame)
  story.snap("Roomy, one zone (Sunken Fixture Halls) with Mordrek the Late closed")

  -- a /reload: the choices come back from the saved variables
  open({ settings = { priorities = { zone = 992, collapsed = { "b:992|mordrek the late" }, hide = true } } })
  story.snap("After a /reload: the zone (Sunken Fixture Halls), the closed boss (Mordrek the Late) and Hide completed & "
    .. "unassigned as they were left")

  -- nobody's lists: the empty states
  open({ night = false })
  story.snap("Nothing in the addon yet: the headline says so, the lists are empty, Collapse all and Expand all are off")
  local _, mineGame, mineParts = open({ me = "Nobody Atall" })
  mineParts.mine:SetChecked(true)
  press(mineGame, mineParts.mine)
  story.snap("Only mine for a player on none of the lists: the line says so")
end
