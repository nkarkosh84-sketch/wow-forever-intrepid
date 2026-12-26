-- The drops window (IntrepidManager/ui/DropsWindow.lua) on the strict stand-in widgets. Invented names only.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")
local Intact = dofile("tests/support/intact.lua")
local Layout = dofile("tests/support/layout.lua")

local FILES = { "ui/Kit", "ui/DropsWindow" }
local DROPS = "IM1:drops:j:52:{\"schema\":1,\"id\":\"d-tpt9k0-8vbn\",\"at\":1,\"by\":\"x\",\"zones\":[]}:00000000"

local function setup(options)
  options = options or {}
  local game = StockTemplates.install(UI.new({ setTextFires = options.setTextFires }))
  local ns = {}
  for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
  local scene = { game = game, ns = ns, calls = {}, errors = {} }
  scene.kit = ns.UI.Kit.new({
    density = options.density, chrome = options.chrome, onError = function(err) scene.errors[#scene.errors + 1] = tostring(err) end,
  })
  scene.window = ns.UI.DropsWindow.new(scene.kit, {
    journal = function(on) scene.calls[#scene.calls + 1] = { "journal", on } end,
    logZones = function(on) scene.calls[#scene.calls + 1] = { "logZones", on } end,
    dungeon = function(name, on) scene.calls[#scene.calls + 1] = { "dungeon", name, on } end,
    done = function() scene.calls[#scene.calls + 1] = { "done" } end,
  })
  scene.parts = scene.window.parts
  return scene
end

local function text(scene, widget) return scene.game.state(widget).text end
local function enabled(scene, widget) return scene.game.state(widget).enabled ~= false end
local function checked(scene, widget) return scene.game.state(widget).checked == true end
local function press(scene, widget) scene.game.fire(widget, "OnClick", "LeftButton") end
local function shown(scene, widget) return scene.game.visible(widget) end

local function vm(change)
  local model = {
    text = DROPS, zones = 2, sources = 9, seen = 21, journal = 0, scope = "seen in the last 7 days", journalAvailable = true,
    includeJournal = false, logZones = true,
  }
  for key, value in pairs(change or {}) do model[key] = value end
  return model
end

-- Invented dungeons, A to Z as the engine gives them; Hollow Spire's list is incomplete.
local function picker(ticked, count)
  local names = { "Ashen Gate", "Ember Vault", "Hollow Spire", "Lorem Barrow", "Quiet Crypt" }
  local lines = {}
  for i = 1, count or #names do
    local name = names[i] or string.format("Test Hall %02d", i)
    lines[i] = { name = name, bosses = i, items = i * 7, partial = name == "Hollow Spire" or nil, ticked = ticked and ticked[name] or nil }
  end
  return lines
end

-- The picker line that shows `name`.
local function rowOf(scene, name)
  for _, row in ipairs(scene.parts.rows) do
    if row.data and row.data.name == name then return row end
  end
end

test("the sentence about the string: zones, dungeons from DungeonJournal, creatures, items seen, and DungeonJournal's ids", function()
  local summary = setup().ns.UI.DropsWindow.summary
  eq((summary(vm())), "2 zones seen in the last 7 days: 9 creatures, 21 items seen in the game.")
  eq((summary(vm({ journal = 40, includeJournal = true }))), "2 zones seen in the last 7 days: 9 creatures, 21 items seen in the game, plus 40 from DungeonJournal.")
  eq((summary(vm({ zones = 1, sources = 1, seen = 1, scope = "picked" }))), "1 zone picked: 1 creature, 1 item seen in the game.")
  eq((summary(vm({ zones = 0, dungeons = 1, sources = 4, seen = 0, journal = 30 }))), "1 dungeon from DungeonJournal: 4 creatures, plus 30 from DungeonJournal.")
  eq((summary(vm({ zones = 2, dungeons = 3, sources = 20, journal = 70 }))),
    "2 zones seen in the last 7 days and 3 dungeons from DungeonJournal: 20 creatures, 21 items seen in the game, plus 70 from DungeonJournal.")
  local words, any = summary(vm({ text = nil, zones = 0 }))
  eq(any, false)
  eq(words, "Nothing to export yet.")
  eq((select(2, summary(vm({ zones = 0, dungeons = 0 })))), false)
  eq((select(2, summary({}))), false)
end)

test("a picker line's counts and the drop log's box say what they hold, one and many", function()
  local DropsWindow = setup().ns.UI.DropsWindow
  eq(DropsWindow.counts({ bosses = 4, items = 31 }), "4 bosses, 31 items")
  eq(DropsWindow.counts({ bosses = 1, items = 1 }), "1 boss, 1 item")
  eq(DropsWindow.counts({}), "0 bosses, 0 items")
  eq(DropsWindow.logLabel(vm()), "The drop log's zones seen in the last 7 days")
  eq(DropsWindow.logLabel(vm({ scope = "(all of them)" })), "The drop log's zones (all of them)")
end)

test("opened with a string: the sentence, the string ready to copy, its length, Select all on; no notice line any more", function()
  local scene = setup()
  scene.window.open(vm())
  eq(scene.window.isShown(), true)
  eq(text(scene, scene.parts.edit), DROPS)
  eq(text(scene, scene.parts.count), #DROPS .. " characters")
  eq(text(scene, scene.parts.summary), "2 zones seen in the last 7 days: 9 creatures, 21 items seen in the game.")
  eq(enabled(scene, scene.parts.selectButton), true)
  eq(enabled(scene, scene.parts.journal), true)
  eq(scene.parts.warning, nil)
  for _, frame in ipairs(scene.game.frames) do
    local state = scene.game.state(frame)
    for _, region in ipairs(state.regions) do
      local words = scene.game.state(region).text
      is_true(not (type(words) == "string" and string.find(words, "can't import", 1, true)))
    end
  end
end)

test("nothing to export: an empty box, Select all off; without DungeonJournal its box is off", function()
  local scene = setup()
  scene.window.open(vm({ text = nil, zones = 0, journalAvailable = false }))
  eq(text(scene, scene.parts.edit), "")
  eq(text(scene, scene.parts.count), "")
  eq(enabled(scene, scene.parts.selectButton), false)
  eq(enabled(scene, scene.parts.journal), false)
end)

test("without a picker the section is not there and the window is as short as before; with one it shows and the window grows", function()
  local scene = setup()
  scene.window.open(vm())
  eq(shown(scene, scene.parts.section), false)
  eq(shown(scene, scene.parts.logBox), false)
  local heightFor = scene.window.metrics.heightFor
  eq(scene.game.state(scene.window.window.frame).height, heightFor(false))
  local short = Layout.new(scene.game).rect(scene.parts.region).top
  scene.window.update(vm({ picker = picker() }))
  eq(shown(scene, scene.parts.section), true)
  eq(shown(scene, scene.parts.logBox), true)
  eq(text(scene, scene.parts.listHead), "DUNGEONJOURNAL")
  eq(scene.game.state(scene.window.window.frame).height, heightFor(true))
  is_true(heightFor(true) > heightFor(false))
  local tall = Layout.new(scene.game).rect(scene.parts.region).top
  is_true(tall < short) -- (the string's box moved down under the picker)
  scene.window.update(vm())
  eq(shown(scene, scene.parts.section), false)
  eq(scene.game.state(scene.window.window.frame).height, heightFor(false))
  eq(Layout.new(scene.game).rect(scene.parts.region).top, short)
end)

test("the picker: one line per dungeon in the order given, its name, bosses and items, incomplete only where the journal says so", function()
  local scene = setup()
  scene.window.open(vm({ picker = picker({ ["Ember Vault"] = true }) }))
  local names = {}
  for _, row in ipairs(scene.parts.rows) do
    if shown(scene, row.frame) then names[#names + 1] = text(scene, row.name) end
  end
  deep_eq(names, { "Ashen Gate", "Ember Vault", "Hollow Spire", "Lorem Barrow", "Quiet Crypt" })
  local spire, ember = rowOf(scene, "Hollow Spire"), rowOf(scene, "Ember Vault")
  eq(text(scene, spire.counts), "3 bosses, 21 items")
  eq(text(scene, spire.mark), "incomplete")
  eq(text(scene, ember.mark), "")
  eq(text(scene, rowOf(scene, "Ashen Gate").counts), "1 boss, 7 items")
  eq(checked(scene, ember.box), true)
  eq(checked(scene, spire.box), false)
  eq(checked(scene, scene.parts.logBox), true)
  eq(text(scene, scene.parts.logBox.label), "The drop log's zones seen in the last 7 days")
  -- fewer dungeons later: the lines left over are hidden
  scene.window.update(vm({ picker = picker(nil, 2) }))
  eq(shown(scene, scene.parts.rows[3].frame), false)
  eq(scene.parts.rows[3].data, nil)
end)

test("ticking: a dungeon's box or a click on its line calls back with the dungeon and its state; the drop log's box too", function()
  local scene = setup()
  scene.window.open(vm({ picker = picker() }))
  local ember = rowOf(scene, "Ember Vault")
  scene.game.state(ember.box).checked = true -- (the game ticks the box before OnClick)
  press(scene, ember.box)
  deep_eq(scene.calls[1], { "dungeon", "Ember Vault", true })
  local spire = rowOf(scene, "Hollow Spire")
  press(scene, spire.frame)
  eq(checked(scene, spire.box), true)
  deep_eq(scene.calls[2], { "dungeon", "Hollow Spire", true })
  press(scene, spire.frame)
  eq(checked(scene, spire.box), false)
  deep_eq(scene.calls[3], { "dungeon", "Hollow Spire", false })
  scene.game.state(scene.parts.logBox).checked = false
  press(scene, scene.parts.logBox)
  deep_eq(scene.calls[4], { "logZones", false })
  -- a line with no dungeon on it (left over from a longer list) does nothing
  scene.window.update(vm({ picker = picker(nil, 1) }))
  press(scene, scene.parts.rows[2].frame)
  eq(#scene.calls, 4)
end)

test("the drop log's zones left out: its box is cleared, Add DungeonJournal's lists is off, the sentence counts the dungeons", function()
  local scene = setup()
  scene.window.open(vm({ zones = 0, dungeons = 1, seen = 0, journal = 12, logZones = false, picker = picker({ ["Ember Vault"] = true }) }))
  eq(checked(scene, scene.parts.logBox), false)
  eq(enabled(scene, scene.parts.journal), false)
  eq(text(scene, scene.parts.summary), "1 dungeon from DungeonJournal: 9 creatures, plus 12 from DungeonJournal.")
  scene.window.update(vm({ picker = picker() }))
  eq(checked(scene, scene.parts.logBox), true)
  eq(enabled(scene, scene.parts.journal), true)
end)

test("a long list scrolls; a tick keeps the place; opening shows the first dungeon ticked", function()
  local scene = setup()
  local visible = scene.window.metrics.visible
  local rowHeight = scene.window.metrics.rowHeight
  scene.window.open(vm({ picker = picker(nil, 30) }))
  local list = scene.parts.list
  eq(list.height, 30 * rowHeight)
  eq(list.view, visible * rowHeight)
  eq(scene.game.state(list.frame).scroll or 0, 0)
  scene.game.fire(list.frame, "OnMouseWheel", -1)
  local after = list.frame:GetVerticalScroll()
  is_true(after > 0)
  scene.window.update(vm({ picker = picker({ ["Test Hall 07"] = true }, 30) }))
  eq(list.frame:GetVerticalScroll(), after)
  scene.window.hide()
  scene.window.open(vm({ picker = picker({ ["Test Hall 25"] = true, ["Test Hall 28"] = true }, 30) }))
  local top = list.frame:GetVerticalScroll()
  is_true(top <= 24 * rowHeight and top + visible * rowHeight >= 25 * rowHeight) -- (line 25 in view)
  scene.window.open(vm({ picker = picker(nil, 30) }))
  eq(list.frame:GetVerticalScroll(), 0)
end)

test("a dungeon's name with a pipe in it draws as written, and a long one is cut to its column", function()
  local scene = setup()
  scene.window.open(vm({ picker = { { name = "Vault|cffff0000 Red", bosses = 1, items = 2 }, { name = string.rep("Very Long Hall ", 12), bosses = 2, items = 3 } } }))
  eq(text(scene, scene.parts.rows[1].name), "Vault||cffff0000 Red")
  is_true(#text(scene, scene.parts.rows[2].name) < 12 * 15)
  eq(string.sub(text(scene, scene.parts.rows[2].name), -3), "...")
end)

test("the journal box calls back with its state; Done closes the window and calls back", function()
  local scene = setup()
  scene.window.open(vm())
  scene.game.state(scene.parts.journal).checked = true
  press(scene, scene.parts.journal)
  deep_eq(scene.calls[1], { "journal", true })
  press(scene, scene.parts.doneButton)
  eq(scene.window.isShown(), false)
  deep_eq(scene.calls[2], { "done" })
end)

test("the box cannot be edited: typing puts the string back", function()
  for _, setTextFires in ipairs({ false, true }) do
    local scene = setup({ setTextFires = setTextFires })
    scene.window.open(vm())
    scene.game.state(scene.parts.edit).text = "typed over"
    scene.game.fire(scene.parts.edit, "OnTextChanged", true)
    eq(text(scene, scene.parts.edit), DROPS)
  end
end)

test("a callback that raises does not harm the window", function()
  local scene = setup()
  local bare = scene.ns.UI.DropsWindow.new(scene.kit, {
    journal = function() error("boom") end, logZones = function() error("boom") end, dungeon = function() error("boom") end,
  })
  bare.open(vm({ picker = picker() }))
  press(scene, bare.parts.journal)
  press(scene, bare.parts.logBox)
  press(scene, bare.parts.rows[1].box)
  press(scene, bare.parts.rows[2].frame)
  eq(#scene.errors, 4)
  press(scene, bare.parts.doneButton)
  eq(bare.isShown(), false)
end)

test("nothing sticks out and no two controls overlap: compact, roomy, flat, in every state the window has", function()
  for _, options in ipairs({ {}, { density = "roomy" }, { chrome = "flat" }, { density = "roomy", chrome = "flat" } }) do
    local scene = setup(options)
    local function check(label)
      local problems = Intact.problems(scene.game, scene.window.window.frame)
      if #problems > 0 then
        error((options.density or "compact") .. " " .. (options.chrome or "stock") .. " " .. label .. ": " .. table.concat(problems, "; "))
      end
    end
    scene.window.open({})
    check("empty")
    scene.window.update(vm())
    check("a string")
    scene.window.update(vm({ journal = 1234, includeJournal = true, zones = 12, dungeons = 34, sources = 345, seen = 6789 }))
    check("big numbers")
    scene.window.update(vm({ text = string.rep("x", 60000) }))
    check("a very long string")
    scene.window.update(vm({ picker = picker({ ["Ember Vault"] = true }) }))
    check("the picker")
    local big = picker(nil, 40)
    big[3].partial, big[3].bosses, big[3].items = true, 88, 888
    big[4].name = string.rep("Very Long Hall ", 12)
    scene.window.update(vm({ picker = big, scope = "(all of them)", zones = 0, dungeons = 40, logZones = false, journal = 9999 }))
    check("a long picker")
    scene.window.update(vm({ picker = {} }))
    check("an empty picker")
    scene.window.update(vm())
    check("the picker gone again")
  end
end)
