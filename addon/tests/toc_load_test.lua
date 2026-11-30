-- The whole addon, loaded the way the game loads it: every file of the TOC in its order, against the strict stand-in widgets,
-- then the slash commands from the first line to the last. A file that fails to load, a name used before it is made, or a
-- command that cannot get through its first run shows here and not in the game. Invented names only.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")
local FakeChat = dofile("tests/support/fake_chat.lua")
local FakeLoot = dofile("tests/support/fake_loot.lua")
local FakeTrade = dofile("tests/support/fake_trade.lua")
local Saved = dofile("tests/support/saved_variables.lua")

local function tocFiles()
  local files = {}
  for line in string.gmatch(read_file("IntrepidManager/IntrepidManager.toc"), "[^\r\n]+") do
    if not string.find(line, "^#") and string.find(line, "%.lua$") then files[#files + 1] = (string.gsub(line, "\\", "/")) end
  end
  return files
end

-- A field of the TOC ("Version"), as the game's C_AddOns.GetAddOnMetadata gives it.
local function tocField(field)
  return string.match(read_file("IntrepidManager/IntrepidManager.toc"), "## " .. field .. ": *([^\r\n]*)")
end

-- The stand-in guild's ranks, highest first. The player is an Officer (the loot master's tools show for Officer Alt and higher)
-- unless options.raider: then a Member, who sees only what a raider uses.
local RANK_NAMES = { "Guild Master", "Officer", "Officer Alt", "Member", "Initiate" }

-- The addon loaded, ADDON_LOADED sent; game.say("window") types /im window. options.rejoin: the player of an earlier load (its
-- game.client) in a new game, a /reload; options.clock: the new game's clock; options.raider: the player is a Member; options.name:
-- the player's name in options.chat (default Jorren Ashvale); options.skip: TOC files left out ({ ["net/PrioSync.lua"] = true }), as a
-- /reload after installing a build that added them leaves them.
local function load(options)
  options = options or {}
  -- (the facts run asks the game for many things on purpose that no window calls, so the list is the full one here)
  local game = StockTemplates.install(UI.new({ known = UI.full_known(), clock = options.clock }))
  if options.rejoin then
    game.client = options.chat.rejoin(options.rejoin, game)
  elseif options.chat then
    game.client = options.chat.join(game, options.name or "Jorren Ashvale")
  end
  local rankIndex = options.raider and 3 or 1
  if game.client then
    game.client.guild = game.client.guild or { name = "Test Guild", rank = RANK_NAMES[rankIndex + 1], index = rankIndex }
  else
    game.env.GetGuildInfo = function(unit)
      if unit == "player" then return "Test Guild", RANK_NAMES[rankIndex + 1], rankIndex end
    end
  end
  game.env.GuildControlGetNumRanks = function() return #RANK_NAMES end
  game.env.GuildControlGetRankName = function(index) return RANK_NAMES[index] end
  if options.loot then options.loot(game) end
  if options.prepare then options.prepare(game) end
  local ns = {}
  game.env.GetBuildInfo = function() return "1.60.1", "70425", "Oct 15 2026", 16001 end
  game.env.InCombatLockdown = function() return false end
  game.env.C_AddOns = { GetAddOnMetadata = function(_, field) return tocField(field) end }
  for _, file in ipairs(tocFiles()) do
    if not (options.skip and options.skip[file]) then game.load("IntrepidManager/" .. file, ns) end
  end
  game.send("ADDON_LOADED", "IntrepidManager")
  function game.say(input) game.env.SlashCmdList.INTREPIDMANAGER(input) end
  function game.output() return table.concat(game.printed, "\n") end
  game.ns = ns
  return game
end

test("every file of the TOC exists, and the TOC lists the files of the folders", function()
  local listed = {}
  for _, file in ipairs(tocFiles()) do
    listed[file] = true
    is_true(io.open("IntrepidManager/" .. file, "rb") ~= nil)
  end
  local handle = io.popen("cd IntrepidManager && ls core/*.lua game/*.lua net/*.lua ui/*.lua IntrepidManager.lua")
  for file in handle:lines() do
    if not listed[file] then error(file .. " is not in the TOC") end
  end
  handle:close()
end)

test("the addon loads in the order of the TOC and sets up its saved variables", function()
  local game = load()
  is_true(game.env.SlashCmdList.INTREPIDMANAGER ~= nil)
  eq(game.env.IntrepidManagerDB.schema, 1)
  for _, name in ipairs({ "Kit", "Sample", "Confirm", "Picker", "SessionWindow", "ImportWindow", "ExportWindow", "IconWindow", "Inspect", "Demo", "Facts" }) do
    is_true(game.ns.UI[name] ~= nil)
  end
  game.say("help")
  is_true(string.find(game.output(), "/im window", 1, true) ~= nil)
  is_true(string.find(game.output(), "/im facts", 1, true) ~= nil)
end)

test("/im window opens each window from the slash command on strict widgets, and nothing raises", function()
  local game = load()
  for _, words in ipairs({ "", "40", "unconfirmed", "failed", "observed", "warning", "roomy", "roomy flat", "import", "import sample",
      "import busy sample", "export", "export busy roomy", "icons", "roomy icons flat", "picker", "confirm", "flat", "compact" }) do
    game.say("window " .. words)
  end
  game.say("window sideways")
  eq(string.find(game.output(), "error: ", 1, true), nil)
  is_true(string.find(game.output(), "I do not know 'sideways'", 1, true) ~= nil)
  deep_eq(game.audit(), {})
end)

test("/im facts runs the whole measuring on strict widgets through the slash command and keeps the result", function()
  local game = load()
  game.say("facts first run")
  is_true(string.find(game.output(), "Measuring the game's widgets", 1, true) ~= nil)
  local facts = game.env.IntrepidManagerDB.facts
  eq(facts.done, nil)
  game.advance(3)
  eq(facts.done, true)
  eq(facts.label, "first_run")
  eq(facts.version, tocField("Version"))
  is_true(facts.version ~= "unknown")
  eq(game.env.IntrepidManagerDB.run.label, "first_run")
  eq(#facts.notes, 0)
  eq(#facts.edit.steps, 5)
  is_true(#facts.windows.session.labels > 20)
  is_true(#facts.windows.import.labels >= 4)
  is_true(#facts.windows.export.labels >= 4)
  eq(string.find(game.output(), "error: ", 1, true), nil)
  is_true(string.find(game.output(), "Type /reload to save the results to a file.", 1, true) ~= nil)
  -- the sample windows are closed again afterwards
  for _, frame in pairs(game.ns.UI.Demo and { game.named.IntrepidManagerSession, game.named.IntrepidManagerImport, game.named.IntrepidManagerPicker, game.named.IntrepidManagerConfirm, game.named.IntrepidManagerExport }) do
    eq(game.visible(frame), false)
  end
end)

test("/im inspect tells what to do without a target, and does not raise", function()
  local game = load()
  game.env.UnitExists = function() return false end
  game.say("inspect")
  is_true(string.find(game.output(), "Target a player first, then type /im inspect.", 1, true) ~= nil)
  eq(string.find(game.output(), "error: ", 1, true), nil)
end)

test("the chat lines of the commands have no pipe characters except the color codes in front", function()
  local game = load()
  game.say("")
  game.say("help")
  game.say("window")
  game.say("window import sample")
  game.say("window sideways")
  game.say("facts")
  game.advance(3)
  for _, line in ipairs(game.printed) do eq((string.gsub(line, "^|cff66ccffIntrepid Manager:|r ", "")):find("|", 1, true), nil) end
end)

test("the whole addon listens for the message test from the first moment, and /im msgtest answers and runs", function()
  local world = FakeChat.new()
  local game = load({ chat = world })
  eq(game.env.IntrepidManagerDB.msgtest.prefixResult, "Success")
  eq(game.env.IntrepidManagerDB.msgtest.prefixResult2, "Success")
  eq(string.find(game.output(), "could not start listening", 1, true), nil)
  game.say("msgtest")
  is_true(string.find(game.output(), "prefix registered, idle", 1, true) ~= nil)
  game.say("msgtest run") -- nobody else is in the group: the first ping stays unanswered
  game.advance(5)
  is_true(string.find(game.output(), "nobody answered", 1, true) ~= nil)
  is_true(string.find(game.output(), "/im msgtest [run, guild, stop or clear]", 1, true) == nil) -- (that is the help line, not this output)
  game.say("help")
  is_true(string.find(game.output(), "/im msgtest [run, guild, stop or clear]", 1, true) ~= nil)
  eq(string.find(game.output(), "error: ", 1, true), nil)
end)

test("a client without the message API still loads and says why the message test cannot listen", function()
  local game = load()
  is_true(string.find(game.output(), "message test could not start listening", 1, true) ~= nil)
  eq(game.env.IntrepidManagerDB.schema, 1)
  game.say("msgtest run")
  game.say("msgtest") -- the slash command keeps answering after a failure: errors become a chat line
  is_true(string.find(game.output(), "error: ", 1, true) ~= nil)
end)

test("/im rolltest records rolls from the first moment and answers one only when typed, on the whole addon", function()
  local sent = {}
  local game = load({ prepare = function(g)
    g.env.GetLootRollItemLink = function() return "|cff1eff00|Hitem:101::::::::70:::::|h[Odd Ring]|h|r" end
    g.env.GetLootRollItemInfo = function() return 1, "Odd Ring", 1, 2, false, true, true, false, nil, nil, nil, 0, false end
    g.env.RollOnLoot = function(rollId, rollType) sent[#sent + 1] = { rollId, rollType } end
  end })
  game.send("START_LOOT_ROLL", 31, 60000)
  game.advance(5)
  eq(#sent, 0)
  eq(game.env.IntrepidManagerDB.rolltest.rolls[1].itemId, 101)
  game.say("rolltest pass")
  deep_eq(sent, { { 31, 0 } })
  game.say("rolltest")
  is_true(string.find(game.output(), "Roll test: not armed, 1 roll open, 1 recorded.", 1, true) ~= nil)
  game.say("help")
  is_true(string.find(game.output(), "/im rolltest [pass, need, arm, confirm, off, optout, method or report]", 1, true) ~= nil)
  eq(string.find(game.output(), "error: ", 1, true), nil)
  eq(string.find(game.output(), "the roll test could not start listening", 1, true), nil)
end)

test("/im loot lists the loot window and sweeps it from the slash command, on the whole addon", function()
  local loot
  local game = load({ loot = function(g) loot = FakeLoot.install(g, { items = { { id = 41, name = "Ruined Pelt", quality = 0 }, { id = 42, name = "Odd Ring", quality = 2 } } }) end })
  game.say("loot")
  is_true(string.find(game.output(), "slot 1: ", 1, true) ~= nil)
  is_true(string.find(game.output(), "(Poor)", 1, true) ~= nil)
  game.say("loot sweep other")
  game.advance(2)
  is_true(string.find(game.output(), "done: 1 of 1 given", 1, true) ~= nil)
  eq(#loot.gives, 1)
  eq(loot.gives[1].slot, 1)
  eq(game.env.IntrepidManagerDB.loottest.sweeps[1].given, 1)
  game.say("loot dance")
  is_true(string.find(game.output(), "commands: /im loot (the slots)", 1, true) ~= nil)
  game.say("help")
  is_true(string.find(game.output(), "/im loot [give, sweep or stop]", 1, true) ~= nil)
  eq(string.find(game.output(), "error: ", 1, true), nil)
end)

-- A visible button of the game with this text.
local function buttonWith(game, label)
  for _, widget in ipairs(game.frames) do
    local mine = game.state(widget)
    if mine.kind == "Button" and mine.text == label and game.visible(widget) then return widget end
  end
end

test("the council windows work through the slash commands on the whole addon: pick from the bags, start, answer in the frame, end", function()
  local world = FakeChat.new()
  local bags = { [0] = {
    [1] = { id = 401, name = "Crown of the Fallen", quality = 4, bound = true, trade = "3 |4hour:hrs; 59 min" },
    [2] = { id = 402, name = "Ruined Pelt", quality = 0, bound = false },
  } }
  local game = load({ chat = world, prepare = function(g)
    local env = g.env
    env.C_Container = {
      GetContainerNumSlots = function(bag) return bags[bag] and 4 or 0 end,
      GetContainerItemInfo = function(bag, slot)
        local entry = bags[bag] and bags[bag][slot]
        if not entry then return nil end
        return { hyperlink = "|cffa335ee|Hitem:" .. entry.id .. "::::::::70:::::|h[" .. entry.name .. "]|h|r", itemID = entry.id, quality = entry.quality, isBound = entry.bound }
      end,
    }
    env.C_TooltipInfo = { GetBagItem = function(bag, slot)
      local entry = bags[bag] and bags[bag][slot]
      if not entry or not entry.trade then return { lines = {} } end
      return { lines = { { leftText = "You may trade this item with players that were also eligible to loot this item for the next " .. entry.trade .. " (including time offline)." } } }
    end }
    env.C_Item = { GetItemIconByID = function(id) return 133000 + id end }
    env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, Show = function() end, Hide = function() end }
    env.UnitClass = function() return "Mage", "MAGE" end
  end })
  eq(string.find(game.output(), "could not start listening", 1, true), nil)
  game.say("session") -- no word: the loot master's window
  local panel = game.named.IntrepidManagerLootSession
  is_true(game.visible(panel))
  is_true(buttonWith(game, "Start session") ~= nil)
  game.fire(buttonWith(game, "Add from bags"), "OnClick", "LeftButton")
  local picker = game.named.IntrepidManagerBags
  is_true(game.visible(picker))
  -- the better items first: only the Crown; nothing is ticked
  game.fire(buttonWith(game, "Add selected") or buttonWith(game, "Refresh"), "OnClick", "LeftButton")
  local pick
  for _, widget in ipairs(game.frames) do
    if game.state(widget).kind == "Button" and game.state(widget).parent and game.visible(widget) and game.state(widget).width > 300 and game.state(widget).height <= 40 then pick = pick or widget end
  end
  is_true(pick ~= nil)
  game.fire(pick, "OnClick", "LeftButton")
  game.fire(buttonWith(game, "Add selected (1)"), "OnClick", "LeftButton")
  eq(game.visible(picker), false)
  is_true(string.find(game.output(), "queued 1. ", 1, true) ~= nil)
  game.fire(buttonWith(game, "Start session"), "OnClick", "LeftButton")
  -- no night is loaded: the question first, then Custom, whose name starts as the date (Start keeps it)
  is_true(game.visible(game.named.IntrepidManagerChoice))
  eq(string.find(game.output(), "started:", 1, true), nil)
  game.fire(buttonWith(game, "Custom"), "OnClick", "LeftButton")
  local named = game.named.IntrepidManagerText
  is_true(game.visible(named))
  eq(string.find(game.output(), "started:", 1, true), nil)
  game.fire(buttonWith(game, "Start"), "OnClick", "LeftButton")
  eq(game.visible(named), false)
  is_true(string.find(game.output(), "started: 1 item, 60 seconds.", 1, true) ~= nil)
  is_true(string.match(game.output(), "Filed under: %a%a%a, %a%a%a %d+ %(no raid%)%.") ~= nil) -- (the date: "Wed, Dec 9")
  local offers = game.named.IntrepidManagerOffers
  is_true(game.visible(offers)) -- the loot master is offered too
  game.fire(buttonWith(game, "Upgrade"), "OnClick", "LeftButton")
  is_true(string.find(game.output(), "item 1: Upgrade", 1, true) ~= nil)
  is_true(buttonWith(game, "End session") ~= nil)
  game.fire(buttonWith(game, "End session"), "OnClick", "LeftButton")
  is_true(string.find(game.output(), "over (you ended it): 1 raider answered.", 1, true) ~= nil)
  is_true(game.visible(offers)) -- it stays a moment, showing what was answered
  game.advance(2.5)
  eq(game.visible(offers), false) -- and closes by itself once nothing is on offer
  is_true(buttonWith(game, "New session") ~= nil)
  game.fire(buttonWith(game, "New session"), "OnClick", "LeftButton")
  is_true(buttonWith(game, "Start session") ~= nil)
  eq(string.find(game.output(), "error: ", 1, true), nil)
  eq(string.find(game.output(), "window error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

-- Every text shown in a widget and its children and regions.
local function shownTexts(game, widget, found)
  found = found or {}
  local mine = game.state(widget)
  if mine.kind == "FontString" and mine.text and game.visible(widget) then found[#found + 1] = mine.text end
  for _, region in ipairs(mine.regions) do shownTexts(game, region, found) end
  for _, child in ipairs(mine.children) do shownTexts(game, child, found) end
  return found
end

test("/im versions on the whole addon opens the version window, asks the group, and lists who answered and who has no addon", function()
  local world = FakeChat.new()
  local other = UI.new()
  world.join(other, "Mirelle Dunmore").class = "MAGE"
  local game = load({ chat = world, prepare = function(g) g.env.UnitClass = function() return "Warrior", "WARRIOR" end end })
  eq(string.find(game.output(), "could not start listening", 1, true), nil)
  game.say("versions")
  local window = game.named.IntrepidManagerVersions
  is_true(game.visible(window))
  local texts = table.concat(shownTexts(game, window), "|")
  is_true(string.find(texts, "Jorren Ashvale", 1, true) ~= nil)
  is_true(string.find(texts, "Mirelle Dunmore", 1, true) ~= nil)
  is_true(string.find(texts, "ASKING THE GROUP...", 1, true) ~= nil)
  is_true(string.find(texts, "waiting...", 1, true) ~= nil)
  game.advance(6)
  texts = table.concat(shownTexts(game, window), "|")
  is_true(string.find(texts, "not installed", 1, true) ~= nil)
  is_true(string.find(texts, "YOUR GROUP", 1, true) ~= nil)
  is_true(string.find(texts, "You have " .. tocField("Version"), 1, true) ~= nil)
  -- the button of the loot master's window does the same
  game.say("session")
  local before = #world.delivered
  game.fire(buttonWith(game, "Versions"), "OnClick", "LeftButton")
  world.advance(1)
  is_true(#world.delivered > before)
  game.fire(buttonWith(game, "Check again"), "OnClick", "LeftButton")
  eq(string.find(game.output(), "error: ", 1, true), nil)
  eq(string.find(game.output(), "window error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("on the whole addon the loot master awards an item, trades with the winner from the window, and the item shows as given", function()
  local world = FakeChat.new()
  local other = UI.new()
  world.join(other, "Mirelle Dunmore").class = "MAGE"
  local trade
  local game = load({ chat = world, prepare = function(g)
    trade = FakeTrade.install(g, { bags = { [0] = { [1] = { id = 101, name = "Crown of the Fallen" }, [2] = { id = 102, name = "Ring of Ash" } } } })
    g.env.C_Item = { GetItemIconByID = function(id) return 133000 + id end }
    g.env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, Show = function() end, Hide = function() end }
  end })
  eq(string.find(game.output(), "could not start listening", 1, true), nil)
  game.say("session add " .. FakeTrade.link(101, "Crown of the Fallen") .. " " .. FakeTrade.link(102, "Ring of Ash"))
  game.say("session start 30 date") -- (no night is loaded: the date only)
  game.say("session") -- the loot master's window
  local panel = game.named.IntrepidManagerLootSession
  is_true(game.visible(panel))
  game.say("award 1 Mirelle Dunmore")
  is_true(string.find(game.output(), "is awarded to Mirelle Dunmore.", 1, true) ~= nil)
  -- the winner has a row of her own in the window, with Trade and an x; nothing is traded before the button
  eq(#trade.calls, 0)
  local button = buttonWith(game, "Trade")
  is_true(button ~= nil)
  is_true(buttonWith(game, "x") ~= nil)
  game.fire(button, "OnClick", "LeftButton")
  deep_eq(trade.calls[1], { "initiate", "party1" })
  world.advance(3)
  is_true(trade.slots[1] ~= nil and string.find(trade.slots[1], "Hitem:101:", 1, true) ~= nil)
  eq(trade.slots[2], nil) -- item 2 was not won by anybody and stays in the bags
  is_true(string.find(game.output(), "Mirelle Dunmore can have the item: it is in the trade window.", 1, true) ~= nil)
  trade.accept()
  world.advance(3)
  local texts = table.concat(shownTexts(game, panel), "|")
  is_true(string.find(texts, "given", 1, true) ~= nil)
  eq(buttonWith(game, "Trade"), nil) -- nothing left to trade
  eq(string.find(game.output(), "error: ", 1, true), nil)
  eq(string.find(game.output(), "window error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

-- The first widget below `widget` (itself included) for which `test` is true.
local function findBelow(game, widget, test)
  local mine = game.state(widget)
  if test(mine, widget) then return widget end
  for _, list in ipairs({ mine.regions, mine.children }) do
    for _, child in ipairs(list) do
      local found = findBelow(game, child, test)
      if found then return found end
    end
  end
end

test("on the whole addon the night from the Raid Desk is imported in its window, the awards of a session are exported, and the string reads", function()
  local nightText = read_file(SPEC .. "fixtures/synthetic/night.j.txt")
  local reader = load_core({}, "Crc32", "Json", "Envelope", "Ids", "Check", "Night")
  local member = reader.Night.read(nightText).roster[1] -- somebody of the night's roster is in the group
  local world = FakeChat.new()
  world.join(UI.new(), member.name .. " " .. member.surname).class = "MAGE"
  local game = load({ chat = world, prepare = function(g)
    FakeTrade.install(g, { bags = { [0] = { [1] = { id = 900001, name = "Blade of the Fixture" } } } })
    g.env.C_Item = { GetItemIconByID = function(id) return 133000 + id end }
    g.env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, Show = function() end, Hide = function() end }
    local base = g.clock
    g.env.GetServerTime = function() return 1796867000 + math.floor(g.clock - base) end -- the night was copied 13 minutes ago
  end })
  eq(string.find(game.output(), "could not start listening", 1, true), nil)
  -- the import window takes the pasted night
  game.say("import")
  local window = game.named.IntrepidManagerImport
  is_true(game.visible(window))
  local box = findBelow(game, window, function(mine) return mine.kind == "EditBox" end)
  game.paste(box, nightText)
  game.advance(1)
  local importButton = buttonWith(game, "Import")
  is_true(importButton ~= nil)
  game.fire(importButton, "OnClick", "LeftButton")
  local db = game.env.IntrepidManagerDB
  is_true(db.night ~= nil)
  eq(db.night.phase, 1)
  eq(#db.night.priorities, 24)
  is_true(table.concat(shownTexts(game, window), "|"):find("In the addon now: Night of 2026-12-09", 1, true) ~= nil)
  -- a session, an award of the first priority's item to somebody of the night's roster, the trade
  game.say("session add " .. FakeTrade.link(900001, "Blade of the Fixture"))
  game.say("session start 30")
  game.say("award 1 " .. member.name .. " " .. member.surname)
  eq(db.awards.log[1].toId, member.id)
  game.say("export")
  local export = game.named.IntrepidManagerExport
  is_true(game.visible(export))
  local text = findBelow(game, export, function(mine) return mine.kind == "EditBox" end)
  local shown = game.state(text).text
  is_true(string.sub(shown, 1, 13) == "IM1:awards:j:")
  local exchange = game.ns.Game.Exchange.new({ db = {} })
  eq(exchange.verify(shown), 1)
  local read = game.ns.Envelope.read(shown, "awards")
  eq(read.model.awards[1].itemId, 900001)
  eq(read.model.awards[1].delivery.state, "assigned")
  eq(read.model.awards[1].phase, 1)
  eq(read.model.awards[1].raid, "raid-20261209")
  eq(read.model.awards[1].toId, member.id)
  local priority
  for _, p in ipairs(db.night.priorities) do
    if p.itemId == 900001 then priority = p end
  end
  eq(read.model.awards[1].priority, priority.id)
  eq(string.find(game.output(), "error: ", 1, true), nil)
  eq(string.find(game.output(), "window error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("on the whole addon Start with an old night asks above the main window: Cancel and Escape start nothing, Import a new night opens the import window, File under starts it", function()
  local world = FakeChat.new()
  world.join(UI.new(), "Mirelle Dunmore").class = "MAGE"
  local game = load({ chat = world, prepare = function(g)
    FakeTrade.install(g, { bags = { [0] = { [1] = { id = 101, name = "Crown of the Fallen" } } } })
    g.env.C_Item = { GetItemIconByID = function(id) return 133000 + id end }
    g.env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, Show = function() end, Hide = function() end }
    local base = g.clock
    g.env.GetServerTime = function() return 1796867000 + math.floor(g.clock - base) end
  end })
  local db = game.env.IntrepidManagerDB
  db.night = { id = "n-oldnight0001", at = 1796867000 - 3 * 86400, phase = 2, roster = {}, priorities = {},
    raid = { id = "raid-20261206", date = "2026-12-06", name = "Molten Core" } }
  game.say("")
  game.say("session add " .. FakeTrade.link(101, "Crown of the Fallen"))
  local panel = game.named.IntrepidManagerLootSession
  is_true(string.find(table.concat(shownTexts(game, panel), "|"), "Filed under: Molten Core, Sun, Dec 6 (night copied 3 days ago)", 1, true) ~= nil)
  local sends = world.sends
  local function start()
    game.fire(buttonWith(game, "Start session"), "OnClick", "LeftButton")
    return game.named.IntrepidManagerChoice
  end
  -- Cancel
  local choice = start()
  is_true(game.visible(choice))
  eq(game.state(choice).strata, "FULLSCREEN_DIALOG") -- above the main window (HIGH)
  eq(game.state(game.named.IntrepidManagerMain).strata, "HIGH")
  local texts = table.concat(shownTexts(game, choice), "|")
  for _, text in ipairs({ "File this session under", "The night loaded was copied 3 days ago." }) do
    is_true(string.find(texts, text, 1, true) ~= nil)
  end
  for _, label in ipairs({ "File under Molten Core, Sun, Dec 6", "Import a new night", "Custom", "Cancel" }) do
    is_true(buttonWith(game, label) ~= nil)
  end
  game.fire(buttonWith(game, "Cancel"), "OnClick", "LeftButton")
  eq(game.visible(choice), false)
  -- Escape (the game hides the frames of its list)
  choice = start()
  local listed = false
  for _, name in ipairs(game.env.UISpecialFrames) do listed = listed or name == "IntrepidManagerChoice" end
  is_true(listed)
  choice:Hide()
  -- Import a new night: the import window, and no session
  start()
  game.fire(buttonWith(game, "Import a new night"), "OnClick", "LeftButton")
  eq(game.visible(choice), false)
  is_true(game.visible(game.named.IntrepidManagerImport))
  game.named.IntrepidManagerImport:Hide()
  world.advance(5)
  eq(world.sends, sends)
  eq(string.find(game.output(), "started:", 1, true), nil)
  is_true(buttonWith(game, "Start session") ~= nil)
  -- File under: the session starts under that raid, and its award carries it
  start()
  game.fire(buttonWith(game, "File under Molten Core, Sun, Dec 6"), "OnClick", "LeftButton")
  is_true(string.find(game.output(), "started: 1 item, 60 seconds.", 1, true) ~= nil)
  is_true(string.find(game.output(), "Filed under: Molten Core, Sun, Dec 6 (night copied 3 days ago).", 1, true) ~= nil)
  eq(string.find(game.output(), "import tonight's night", 1, true), nil)
  is_true(string.find(table.concat(shownTexts(game, panel), "|"), "Filed under: Molten Core, Sun, Dec 6 (night copied 3 days ago)", 1, true) ~= nil)
  game.say("award 1 Mirelle Dunmore")
  eq(db.awards.log[1].raid, "raid-20261206")
  eq(db.awards.log[1].phase, 2)
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("on the whole addon a /reload in a session brings it back at login: the main window on Loot session, the chat line, the same award", function()
  local world = FakeChat.new()
  world.join(UI.new(), "Mirelle Dunmore").class = "MAGE"
  local function prepare(g)
    FakeTrade.install(g, { bags = { [0] = { [1] = { id = 101, name = "Crown of the Fallen" }, [2] = { id = 102, name = "Ring of Ash" } } } })
    g.env.C_Item = { GetItemIconByID = function(id) return 133000 + id end }
    g.env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, Show = function() end, Hide = function() end }
  end
  local game = load({ chat = world, prepare = prepare })
  game.send("PLAYER_LOGIN")
  game.say("session add " .. FakeTrade.link(101, "Crown of the Fallen") .. " " .. FakeTrade.link(102, "Ring of Ash"))
  game.say("session start 60 date")
  game.say("award 1 Mirelle Dunmore")
  world.advance(5)
  local firstId = game.env.IntrepidManagerDB.awards.log[1].id
  -- /reload: the game writes the file and the addon loads again on what it wrote; nothing opens before the login
  local saved = Saved.roundTrip(game.env.IntrepidManagerDB)
  local again = load({ chat = world, rejoin = game.client, clock = game.clock, prepare = function(g)
    prepare(g)
    g.env.IntrepidManagerDB = saved
  end })
  local main = again.named.IntrepidManagerMain
  eq(main ~= nil and again.visible(main), false)
  again.send("PLAYER_LOGIN")
  again.send("PLAYER_ENTERING_WORLD")
  is_true(string.find(again.output(), "your loot session of 1:30 AM is back: 2 items, 1 awarded, 1 to hand out, ", 1, true) ~= nil)
  main = again.named.IntrepidManagerMain
  is_true(again.visible(main))
  is_true(again.visible(again.named.IntrepidManagerLootSession)) -- (its page: the Loot session tab)
  is_true(again.visible(again.named.IntrepidManagerOffers)) -- and the loot master's own answer window
  local texts = table.concat(shownTexts(again, again.named.IntrepidManagerLootSession), "|")
  is_true(string.find(texts, "Crown of the Fallen", 1, true) ~= nil)
  is_true(string.match(texts, "Filed under: %a%a%a, %a%a%a %d+ %(no raid%)") ~= nil)
  -- the open offers go to the group again a moment later
  world.advance(4)
  is_true(string.find(again.output(), "the open offers went to the group again", 1, true) ~= nil)
  -- Award again: the award the item had is taken back and a new one made, never a second award
  again.say("award 1 Jorren Ashvale")
  local log = again.env.IntrepidManagerDB.awards.log
  eq(#log, 2)
  eq(log[1].id, firstId)
  eq(log[1].status, "removed")
  eq(log[2].session, log[1].session)
  eq(string.find(again.output(), "error", 1, true), nil)
  deep_eq(again.audit(), {})
end)

test("/im award and /im trade answer on the whole addon: no session yet, and the help names both", function()
  local world = FakeChat.new()
  local game = load({ chat = world })
  game.say("trade")
  is_true(string.find(game.output(), "there is no session.", 1, true) ~= nil)
  game.say("trade Mirelle Dunmore")
  is_true(string.find(game.output(), "there is no session to give items from.", 1, true) ~= nil)
  game.say("award 1 Mirelle Dunmore")
  is_true(string.find(game.output(), "there is no session to award from.", 1, true) ~= nil)
  game.say("award banana")
  is_true(string.find(game.output(), "use /im award <item number> <name>", 1, true) ~= nil)
  game.say("trade stop")
  is_true(string.find(game.output(), "Trade: nothing is running.", 1, true) ~= nil)
  game.say("help")
  is_true(string.find(game.output(), "/im award <item> <name>, /im trade <name>", 1, true) ~= nil)
  eq(string.find(game.output(), "error: ", 1, true), nil)
end)

test("/im drops on the whole addon: a boss killed and looted in a dungeon, then the drops window holds it; every word runs", function()
  local BOSS = 990011
  local corpse = "Creature-0-4170-389-12-" .. BOSS .. "-0000000001"
  local game = load({ loot = function(g)
    FakeLoot.install(g, { items = {} })
    local env = g.env
    env.IsInInstance = function() return true, "party" end
    env.GetInstanceInfo = function() return "Hollow Test Keep", "party", 1, "Normal", 5, 0, false, 9100 end
    env.UnitGUID = function(unit) if unit == "boss1" then return corpse end end
    env.C_LootHistory = { GetSortedDropsForEncounter = function() return {} end }
    env.C_Item = { GetItemIconByID = function(id) return 133000 + id end, GetItemInfo = function() return nil end }
    env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, Show = function() end, Hide = function() end }
  end })
  game.say("drops")
  is_true(string.find(game.output(), "Nothing to export yet", 1, true) ~= nil)
  game.say("drops list")
  is_true(string.find(game.output(), "The drop log is empty.", 1, true) ~= nil)

  game.send("ENCOUNTER_START", 3001, "The Fixture Warden", 1, 5)
  game.send("ENCOUNTER_END", 3001, "The Fixture Warden", 1, 5, 1)
  local loot = FakeLoot.install(game, { items = { { id = 900101, name = "Fixture Robe", quality = 3, source = corpse } } })
  game.send("LOOT_READY", false)
  loot.close()

  game.say("drops list")
  is_true(string.find(game.output(), "1. Hollow Test Keep (dungeon, 5 players): 1 creature, 1 boss, 1 item", 1, true) ~= nil)
  game.say("drops")
  is_true(string.find(game.output(), "1 zone seen in the last 7 days: 1 creature, 1 item seen in the game.", 1, true) ~= nil)
  local text
  for _, frame in ipairs(game.frames) do
    local state = game.state(frame)
    if type(state.text) == "string" and string.find(state.text, "^IM1:drops:") then text = state.text end
  end
  is_true(text ~= nil)
  local read = game.ns.Envelope.read(text, "drops")
  is_true(read.ok)
  eq(read.model.zones[1].sources[1].name, "The Fixture Warden")
  eq(read.model.zones[1].sources[1].itemIds[1], 900101)
  is_true(game.ns.Drops.check(read.model).ok)
  -- every other word: no error reaches the chat
  for _, words in ipairs({ "drops all", "drops 1", "drops 1, 1", "drops 7", "drops dj Hollow Test Keep", "drops nonsense" }) do game.say(words) end
  is_true(string.find(game.output(), "There is no zone 7.", 1, true) ~= nil)
  is_true(string.find(game.output(), "DungeonJournal isn't installed or isn't loaded.", 1, true) ~= nil)
  is_true(string.find(game.output(), "/im drops exports the zones seen in the last 7 days", 1, true) ~= nil)
  eq(string.find(game.output(), "error: ", 1, true), nil)
  eq(string.find(game.output(), "the drop log could not start", 1, true), nil) -- (this test has no chat stand-in, so the message test may not start)
  deep_eq(game.audit(), {})
  -- the boss's item now says where it drops, from this client's own window
  eq(game.env.IntrepidManagerDB.drops.zones["9100:1"].sources["n" .. BOSS].items[900101].n, 1)
end)

-------------------------------------------------------------------------------------------------------------
-- The main window on the whole addon: /im, /im show, /im help and the commands that open a tab, the buttons, the minimap button and
-- the key binding's function.
-------------------------------------------------------------------------------------------------------------

-- The whole addon with a group of two, the tooltip and item stand-ins the windows need, and (options.minimap) a minimap.
local function loadWithMain(options)
  options = options or {}
  local world = FakeChat.new()
  world.join(UI.new(), "Mirelle Dunmore").class = "MAGE"
  local game = load({ chat = world, raider = options.raider, skip = options.skip, prepare = function(g)
    g.env.C_Item = { GetItemIconByID = function(id) return 133000 + id end }
    g.env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, SetText = function() end, AddLine = function() end,
      Show = function() end, Hide = function() end }
    g.env.UnitClass = function() return "Warrior", "WARRIOR" end
    g.env.debugprofilestop = function() return g.clock * 1000 end
    if options.minimap then
      local minimap = g.env.CreateFrame("Frame", "Minimap", g.env.UIParent)
      minimap:SetSize(140, 140)
      minimap:SetPoint("TOPRIGHT", -40, -40)
    end
    if options.prepare then options.prepare(g) end
  end })
  game.world = world
  return game
end

local function mainTab(game)
  local db = game.env.IntrepidManagerDB
  return db.settings and db.settings.mainTab
end

-- The tab button whose label says `title`.
local function tabButton(game, title)
  for _, widget in ipairs(game.frames) do
    local mine = game.state(widget)
    if mine.kind == "Button" and game.visible(widget) then
      for _, region in ipairs(mine.regions) do
        if game.state(region).kind == "FontString" and game.state(region).text == title then return widget end
      end
    end
  end
end

test("/im with no words opens the main window on Loot session the first time; /im show brings it back; it opens on the last tab", function()
  local game = loadWithMain()
  local before = #game.printed
  game.say("")
  local main = game.named.IntrepidManagerMain
  is_true(game.visible(main))
  eq(mainTab(game), "session")
  is_true(game.visible(game.named.IntrepidManagerLootSession))
  eq(#game.printed, before) -- the window, not the list of commands
  game.say("show")
  is_true(game.visible(main)) -- it never closes it
  game.fire(tabButton(game, "History"), "OnClick", "LeftButton")
  eq(mainTab(game), "history")
  is_true(game.visible(game.named.IntrepidManagerHistory))
  eq(game.visible(game.named.IntrepidManagerLootSession), false)
  main:Hide() -- Escape
  eq(game.visible(game.named.IntrepidManagerHistory), false)
  game.say("SHOW")
  is_true(game.visible(main))
  eq(mainTab(game), "history")
  local listed = false
  for _, name in ipairs(game.env.UISpecialFrames) do listed = listed or name == "IntrepidManagerMain" end
  is_true(listed)
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("/im help prints the list of commands, with show and help in it", function()
  local game = loadWithMain()
  game.say("help")
  local text = game.output()
  is_true(string.find(text, "Commands: /im (opens or closes the main window: Loot session, History, Priorities, Raid Desk, Group and Settings), /im show (opens it), /im help (this list)", 1, true) ~= nil)
  is_true(string.find(text, "/im selftest [label]", 1, true) ~= nil)
  is_true(string.find(text, "/im history [words or stats]", 1, true) ~= nil)
  eq(game.named.IntrepidManagerMain, nil) -- nothing was opened
end)

test("/im session, /im history <words> and /im versions open the main window on their tab; the panel's buttons switch tabs", function()
  local game = loadWithMain()
  game.say("session")
  is_true(game.visible(game.named.IntrepidManagerMain))
  eq(mainTab(game), "session")
  is_true(game.visible(game.named.IntrepidManagerLootSession))
  is_true(string.find(game.output(), "For the loot master", 1, true) == nil) -- (the line is in the window, not the chat)
  game.say("history jorren")
  eq(mainTab(game), "history")
  is_true(game.visible(game.named.IntrepidManagerHistory))
  local search
  for _, widget in ipairs(game.frames) do
    if game.state(widget).kind == "EditBox" and game.visible(widget) then search = search or widget end
  end
  eq(game.state(search).text, "jorren")
  game.say("history stats")
  is_true(string.find(game.output(), "History: 0 awards", 1, true) ~= nil)
  eq(mainTab(game), "history")
  game.say("versions")
  eq(mainTab(game), "group")
  is_true(game.visible(game.named.IntrepidManagerVersions))
  is_true(buttonWith(game, "Check again") ~= nil)
  -- the loot session panel's History and Versions buttons
  game.say("session")
  game.fire(buttonWith(game, "History"), "OnClick", "LeftButton")
  eq(mainTab(game), "history")
  game.fire(tabButton(game, "Loot session"), "OnClick", "LeftButton")
  game.fire(buttonWith(game, "Versions"), "OnClick", "LeftButton")
  eq(mainTab(game), "group")
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("/im import, /im export and /im drops still open their own windows, and so do the Raid Desk tab's buttons", function()
  local game = loadWithMain()
  for _, entry in ipairs({ { "import", "IntrepidManagerImport" }, { "export", "IntrepidManagerExport" }, { "drops", "IntrepidManagerDrops" } }) do
    game.say(entry[1])
    local window = game.named[entry[2]]
    is_true(game.visible(window))
    eq(game.state(window).parent, game.env.UIParent) -- a window of its own, not docked
    window:Hide()
  end
  eq(game.visible(game.named.IntrepidManagerMain), false) -- (they do not open the main window)
  game.say("")
  game.fire(tabButton(game, "Raid Desk"), "OnClick", "LeftButton")
  eq(mainTab(game), "desk")
  local texts = table.concat(shownTexts(game, game.named.IntrepidManagerMain), "|")
  is_true(string.find(texts, "No night has been imported yet.", 1, true) ~= nil)
  is_true(string.find(texts, "No awards to export yet.", 1, true) ~= nil)
  is_true(string.find(texts, "The drop log is empty", 1, true) ~= nil)
  game.fire(buttonWith(game, "Import a night"), "OnClick", "LeftButton")
  is_true(game.visible(game.named.IntrepidManagerImport))
  game.fire(buttonWith(game, "Export awards"), "OnClick", "LeftButton")
  is_true(game.visible(game.named.IntrepidManagerExport))
  is_true(string.find(game.output(), "No awards to export yet.", 1, true) ~= nil) -- as /im export says it
  game.fire(buttonWith(game, "Drop list"), "OnClick", "LeftButton")
  is_true(game.visible(game.named.IntrepidManagerDrops))
  eq(string.find(game.output(), "error", 1, true), nil)
end)

test("Answer window and Voting window say plainly that nothing is on offer and no vote is open, then open those windows in a session", function()
  local game = loadWithMain()
  game.say("")
  local main = game.named.IntrepidManagerMain
  game.fire(buttonWith(game, "Answer window"), "OnClick", "LeftButton")
  local texts = table.concat(shownTexts(game, main), "|")
  is_true(string.find(texts, "Nothing is on offer right now.", 1, true) ~= nil)
  eq(game.named.IntrepidManagerOffers ~= nil and game.visible(game.named.IntrepidManagerOffers), false)
  game.fire(buttonWith(game, "Voting window"), "OnClick", "LeftButton")
  texts = table.concat(shownTexts(game, main), "|")
  is_true(string.find(texts, "No vote is open.", 1, true) ~= nil)
  -- a session: the answer window pops up by itself (the loot master is offered too), a click on Answer window brings it back
  FakeTrade.install(game, { bags = { [0] = { [1] = { id = 101, name = "Crown of the Fallen" } } } })
  game.say("session add " .. FakeTrade.link(101, "Crown of the Fallen"))
  game.say("session start 30 date")
  local offers = game.named.IntrepidManagerOffers
  is_true(game.visible(offers))
  eq(game.state(offers).parent, game.env.UIParent) -- not docked
  offers:Hide()
  game.fire(buttonWith(game, "Answer window"), "OnClick", "LeftButton")
  is_true(game.visible(offers))
  eq(string.find(game.output(), "error", 1, true), nil)
end)

test("Settings on the whole addon: no council rank to type; the box hides the minimap button", function()
  local game = loadWithMain({ minimap = true })
  game.send("PLAYER_LOGIN")
  local button = game.named.IntrepidManagerMinimapButton
  is_true(button ~= nil)
  is_true(game.visible(button))
  game.say("")
  game.fire(tabButton(game, "Settings"), "OnClick", "LeftButton")
  for _, widget in ipairs(game.frames) do
    is_true(not (game.state(widget).kind == "EditBox" and game.visible(widget))) -- no rank box: the rank is fixed in the addon
  end
  eq(buttonWith(game, "Save"), nil)
  local check
  for _, widget in ipairs(game.frames) do
    if game.state(widget).kind == "CheckButton" and game.visible(widget) then check = widget end
  end
  eq(game.state(check).checked, true)
  check:SetChecked(false)
  game.fire(check, "OnClick", "LeftButton")
  eq(game.visible(button), false)
  eq(game.env.IntrepidManagerDB.settings.minimapHidden, true)
  check:SetChecked(true)
  game.fire(check, "OnClick", "LeftButton")
  is_true(game.visible(button))
  eq(game.env.IntrepidManagerDB.settings.minimapHidden, nil)
  eq(string.find(game.output(), "error", 1, true), nil)
end)

test("the minimap button is made at login and opens or closes the main window; the key binding's function does the same", function()
  local game = loadWithMain({ minimap = true, prepare = function(g) g.env.IntrepidManagerDB = { settings = { minimapAngle = 90 } } end })
  eq(game.named.IntrepidManagerMinimapButton, nil) -- not before login
  game.send("PLAYER_LOGIN")
  local button = game.named.IntrepidManagerMinimapButton
  eq(game.state(button).points[1].y, 80) -- the angle kept from before
  game.fire(button, "OnClick", "LeftButton")
  local main = game.named.IntrepidManagerMain
  is_true(game.visible(main))
  game.fire(button, "OnClick", "LeftButton")
  eq(game.visible(main), false)
  game.env.IntrepidManager_ToggleMain()
  is_true(game.visible(main))
  game.env.IntrepidManager_ToggleMain()
  eq(game.visible(main), false)
  eq(game.env.BINDING_HEADER_INTREPIDMANAGER, "Intrepid Manager")
  eq(game.env.BINDING_NAME_INTREPIDMANAGER_TOGGLE, "Open or close Intrepid Manager")
  game.send("PLAYER_LOGIN") -- (a second login event makes no second button)
  local buttons = 0
  for _, widget in ipairs(game.frames) do
    if game.state(widget).name == "IntrepidManagerMinimapButton" then buttons = buttons + 1 end
  end
  eq(buttons, 1)
  eq(string.find(game.output(), "error", 1, true), nil)
end)

test("without a minimap, login makes no button and says nothing; the window still opens from /im", function()
  local game = loadWithMain()
  local before = #game.printed
  game.send("PLAYER_LOGIN")
  eq(game.named.IntrepidManagerMinimapButton, nil)
  eq(#game.printed, before)
  game.say("")
  is_true(game.visible(game.named.IntrepidManagerMain))
end)

test("/im window main shows the main window on invented data; the other demos are unchanged", function()
  local game = loadWithMain()
  game.say("window main")
  local demo = game.named.IntrepidManagerMainDemo
  is_true(game.visible(demo))
  is_true(string.find(game.output(), "Showing the main window (compact, stock frame) on sample data.", 1, true) ~= nil)
  eq(game.named.IntrepidManagerMain, nil) -- the real one is not touched
  for _, title in ipairs({ "History", "Raid Desk", "Group", "Settings", "Loot session" }) do
    game.fire(tabButton(game, title), "OnClick", "LeftButton")
  end
  game.say("window main roomy")
  game.say("window")
  is_true(game.visible(game.named.IntrepidManagerSession))
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("the main window opens at the top left, where the loot session window opened before, clear of the answer window at the top right", function()
  local game = loadWithMain()
  game.say("")
  local point = game.state(game.named.IntrepidManagerMain).points[1]
  eq(point.point, "TOPLEFT")
  eq(point.relativePoint, "TOPLEFT")
  eq(point.x, 40)
  eq(point.y, -90)
end)

test("if the game refuses the main window, the windows open on their own as in 0.0.28 and the answer window still pops up", function()
  local game = loadWithMain()
  game.ns.UI.MainWindow.new = function() error("BasicFrameTemplateWithInset is not there", 0) end
  game.say("")
  local panel = game.named.IntrepidManagerLootSession
  is_true(game.visible(panel))
  eq(game.state(panel).parent, game.env.UIParent) -- a window of its own, not docked
  eq(game.named.IntrepidManagerMain, nil)
  local text = game.output()
  is_true(string.find(text, "window error: BasicFrameTemplateWithInset is not there", 1, true) ~= nil)
  is_true(string.find(text, "the main window could not be made (BasicFrameTemplateWithInset is not there): /im help lists the typed commands.",
    1, true) ~= nil)
  game.say("history")
  is_true(game.visible(game.named.IntrepidManagerHistory))
  game.say("versions")
  is_true(game.visible(game.named.IntrepidManagerVersions))
  game.env.IntrepidManager_ToggleMain() -- the key binding and the minimap button open the loot session window then
  is_true(game.visible(panel))
  FakeTrade.install(game, { bags = { [0] = { [1] = { id = 101, name = "Crown of the Fallen" } } } })
  game.say("session add " .. FakeTrade.link(101, "Crown of the Fallen"))
  game.say("session start 30") -- no night: the question opens on its own, above the loot session window
  local choice = game.named.IntrepidManagerChoice
  is_true(game.visible(choice))
  game.fire(buttonWith(game, "Custom"), "OnClick", "LeftButton")
  eq(game.visible(choice), false)
  game.fire(buttonWith(game, "Start"), "OnClick", "LeftButton")
  is_true(game.visible(game.named.IntrepidManagerOffers))
end)

test("a minimap button the game refuses halfway is hidden, the chat says why, and the window still opens from /im", function()
  local game = loadWithMain({ minimap = true })
  game.ns.UI.MinimapButton.new = function()
    game.env.CreateFrame("Button", "IntrepidManagerMinimapButton", game.named.Minimap)
    error("SetHighlightTexture is not there", 0)
  end
  game.send("PLAYER_LOGIN")
  local half = game.named.IntrepidManagerMinimapButton
  is_true(half ~= nil)
  eq(game.visible(half), false)
  is_true(string.find(game.output(), "the minimap button could not be made: SetHighlightTexture is not there", 1, true) ~= nil)
  game.say("")
  is_true(game.visible(game.named.IntrepidManagerMain))
end)

test("/im opens and closes the main window, like the minimap button and the key; /im show only opens it", function()
  local game = loadWithMain()
  local main
  game.say("")
  main = game.named.IntrepidManagerMain
  is_true(game.visible(main))
  game.say("")
  eq(game.visible(main), false)
  game.say("show")
  is_true(game.visible(main))
  game.say("show")
  is_true(game.visible(main))
  eq(string.find(game.output(), "error", 1, true), nil)
end)

test("a council rank saved by builds 0.0.26 to 0.0.29 is ignored and cleared: the council is Officer Alt and higher", function()
  local game = loadWithMain({ prepare = function(g) g.env.IntrepidManagerDB = { settings = { councilRank = "Initiate" } } end })
  game.say("council")
  eq(game.env.IntrepidManagerDB.settings.councilRank, nil)
  is_true(string.find(game.output(), "Officer Alt", 1, true) ~= nil)
  is_true(string.find(game.output(), "Initiate", 1, true) == nil)
  game.say("council rank Initiate")
  eq(game.env.IntrepidManagerDB.settings.councilRank, nil)
  is_true(string.find(game.output(), "It is fixed in the addon.", 1, true) ~= nil)
end)

-- The tab titles along the bottom of the main window, left to right.
local function shownTabTitles(game)
  local list = {}
  for _, title in ipairs({ "Loot session", "History", "Priorities", "Raid Desk", "Group", "Settings" }) do
    local button = tabButton(game, title)
    if button then list[#list + 1] = { title, button:GetLeft() } end
  end
  table.sort(list, function(a, b) return a[2] < b[2] end)
  local titles = {}
  for i, entry in ipairs(list) do titles[i] = entry[1] end
  return titles
end

test("a raider (a Member) gets History, Priorities, Group and Settings: /im opens on History, and /im help lists only a raider's commands", function()
  local game = loadWithMain({ raider = true })
  game.say("")
  is_true(game.visible(game.named.IntrepidManagerMain))
  deep_eq(shownTabTitles(game), { "History", "Priorities", "Group", "Settings" })
  is_true(game.visible(game.named.IntrepidManagerHistory))
  eq(game.visible(game.named.IntrepidManagerLootSession), false)
  eq(buttonWith(game, "Export"), nil) -- the loot history's Export is the loot master's
  game.say("help")
  local text = game.output()
  is_true(string.find(text, "Commands: /im (opens or closes the main window: History, Priorities, Group and Settings), /im show (opens it), /im help (this list), /im version, /im offers (what is on offer), /im respond <item> <bis, up, os or pass> [note], /im votes (the voting window), /im council, /im versions, /im history [words], /im sync (your copy of the priorities)", 1, true) ~= nil)
  for _, word in ipairs({ "/im session", "/im award", "/im export", "/im import", "/im selftest", "/im drops" }) do
    eq(string.find(text, word, 1, true), nil)
  end
  eq(string.find(text, "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("after a /reload over 0.0.40 (0.0.41's new files not loaded) History, help and Settings work, and one line says to restart", function()
  for _, raider in ipairs({ true, false }) do
    local game = loadWithMain({ raider = raider, skip = { ["core/PriorityView.lua"] = true, ["net/PrioSync.lua"] = true } })
    local restart = "restart the game to finish installing this build: a /reload does not load its new files"
    is_true(string.find(game.output(), restart, 1, true) ~= nil)
    eq(string.find(game.output(), "could not start", 1, true), nil)
    game.say("")
    is_true(game.visible(game.named.IntrepidManagerMain))
    eq(tabButton(game, "Priorities"), nil) -- (the tab waits for the restart)
    game.fire(tabButton(game, "History"), "OnClick", "LeftButton")
    is_true(game.visible(game.named.IntrepidManagerHistory))
    game.fire(tabButton(game, "Settings"), "OnClick", "LeftButton")
    game.say("help")
    is_true(string.find(game.output(), "Commands: /im", 1, true) ~= nil)
    game.say("history stats")
    is_true(string.find(game.output(), "History: 0 awards", 1, true) ~= nil)
    local before = #game.printed
    game.say("sync")
    eq(#game.printed, before + 1)
    is_true(string.find(game.printed[#game.printed], restart, 1, true) ~= nil)
    eq(string.find(game.output(), "error", 1, true), nil)
    deep_eq(game.audit(), {})
  end
end)

test("an Officer gets all six tabs and every command; a raider who types /im session add gets the Loot session tab with the session", function()
  local officer = loadWithMain()
  officer.say("")
  deep_eq(shownTabTitles(officer), { "Loot session", "History", "Priorities", "Raid Desk", "Group", "Settings" })
  officer.say("help")
  is_true(string.find(officer.output(), "/im session [add, bags, start, results, end or decided]", 1, true) ~= nil)
  local raider = loadWithMain({ raider = true })
  raider.say("")
  deep_eq(shownTabTitles(raider), { "History", "Priorities", "Group", "Settings" })
  raider.say("session add |cffa335ee|Hitem:401::::::::70:::::|h[Crown of the Fallen]|h|r")
  deep_eq(shownTabTitles(raider), { "Loot session", "History", "Priorities", "Raid Desk", "Group", "Settings" })
  raider.say("help")
  is_true(string.find(raider.output(), "/im session [add, bags, start, results, end or decided]", 1, true) ~= nil)
  eq(string.find(raider.output(), "error", 1, true), nil)
  deep_eq(raider.audit(), {})
end)

test("on the whole addon, a raider's History shows the award a loot master made in a session they were in", function()
  local world = FakeChat.new()
  local function prepare(g)
    g.env.C_Item = {
      GetItemIconByID = function(id) return 133000 + id end,
      GetItemInfo = function(item)
        local id = tonumber(string.match(item, "item:(%d+)"))
        return "Crown " .. id, "|cffa335ee|Hitem:" .. id .. "::::::::70:::::|h[Crown " .. id .. "]|h|r", 4
      end,
    }
    g.env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, SetText = function() end, AddLine = function() end,
      AddDoubleLine = function() end, Show = function() end, Hide = function() end }
    g.env.UnitClass = function() return "Warrior", "WARRIOR" end
    g.env.debugprofilestop = function() return g.clock * 1000 end
  end
  local master = load({ chat = world, name = "Bram Tollet", prepare = prepare })
  local raider = load({ chat = world, raider = true, prepare = prepare })
  master.say("session add |cffa335ee|Hitem:401::::::::70:::::|h[Crown 401]|h|r")
  master.say("session start 60 date")
  world.advance(2)
  raider.say("respond 1 up")
  world.advance(1)
  master.say("award 1 Jorren Ashvale")
  world.advance(2)
  local seen = raider.env.IntrepidManagerDB.seen.log
  eq(#seen, 1)
  deep_eq({ seen[1].item, seen[1].to, seen[1].master, seen[1].itemId }, { "Crown 401", "Jorren Ashvale", "Bram Tollet", 401 })
  eq(master.env.IntrepidManagerDB.seen, nil) -- the loot master's own award is in its awards log, never seen
  raider.say("history")
  is_true(raider.visible(raider.named.IntrepidManagerHistory))
  local found = false
  for _, widget in ipairs(raider.frames) do
    for _, region in ipairs(raider.state(widget).regions) do
      local state = raider.state(region)
      if state.kind == "FontString" and state.text == "Crown 401" and raider.visible(region) then found = true end
    end
  end
  is_true(found)
  eq(string.find(raider.output(), "error", 1, true), nil)
  deep_eq(raider.audit(), {})
end)

-- The visible font string that says `words`, and the button it is on (its parent), or nil.
local function onScreen(game, words)
  for _, widget in ipairs(game.frames) do
    for _, region in ipairs(game.state(widget).regions) do
      local state = game.state(region)
      if state.kind == "FontString" and state.text == words and game.visible(region) then return region, widget end
    end
  end
end

test("on the whole addon, outside a group: a practice, logged from History, its winner changed from the names, then taken back", function()
  local world = FakeChat.new()
  local game = load({ chat = world, prepare = function(g)
    g.env.C_Item = {
      GetItemIconByID = function(id) return 133000 + id end,
      GetItemInfo = function(item)
        local id = tonumber(string.match(item, "item:(%d+)"))
        return "Crown " .. id, "|cffa335ee|Hitem:" .. id .. "::::::::70:::::|h[Crown " .. id .. "]|h|r", 4
      end,
    }
    g.env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, SetText = function() end, AddLine = function() end,
      AddDoubleLine = function() end, Show = function() end, Hide = function() end }
    g.env.UnitClass = function() return "Warrior", "WARRIOR" end
    local base = g.clock
    g.env.GetServerTime = function() return 1796867000 + math.floor(g.clock - base) end
    -- (the night imported before this login)
    g.env.IntrepidManagerDB = { night = { id = "n-tonight0001", at = 1796867000 - 3600, phase = 2, priorities = {},
      roster = { { id = "r-ness", name = "Ness", surname = "Coyle" }, { id = "r-first", name = "Firstonly" } },
      raid = { id = "raid-20261209", date = "2026-12-09", name = "Molten Core" } } }
  end })
  game.client.inGroup = false
  local db = game.env.IntrepidManagerDB
  eq(db.night.id, "n-tonight0001")
  game.say("")
  game.say("session add |cffa335ee|Hitem:401::::::::70:::::|h[Crown 401]|h|r")
  game.fire(buttonWith(game, "Start session"), "OnClick", "LeftButton")
  local choice = game.named.IntrepidManagerChoice
  is_true(game.visible(choice))
  for _, label in ipairs({ "Practice", "Log it under Molten Core, Wed, Dec 9", "Custom", "Cancel" }) do
    is_true(buttonWith(game, label) ~= nil)
  end
  game.fire(buttonWith(game, "Practice"), "OnClick", "LeftButton")
  is_true(string.find(game.output(), "practice (you are not in a group): 1 item", 1, true) ~= nil)
  game.say("award 1 Jorren Ashvale")
  eq(#db.practice.log, 1)
  eq(db.awards, nil)
  -- History: the practice award, marked; a right click, Log this practice, under tonight's raid
  game.say("history")
  local _, line = onScreen(game, "Practice")
  is_true(line ~= nil)
  game.fire(line, "OnClick", "RightButton")
  local _, logIt = onScreen(game, "Log this practice")
  game.fire(logIt, "OnClick", "LeftButton")
  is_true(game.visible(choice))
  is_true(onScreen(game, "Log this practice") ~= nil) -- (the dialog's title)
  game.fire(buttonWith(game, "Log it under Molten Core, Wed, Dec 9"), "OnClick", "LeftButton")
  is_true(string.find(game.output(), "1 practice award logged. Filed under: Molten Core, Wed, Dec 9", 1, true) ~= nil)
  eq(#db.practice.log, 0)
  deep_eq({ db.awards.log[1].to, db.awards.log[1].raid, db.awards.log[1].practice }, { "Jorren Ashvale", "raid-20261209", nil })
  -- Change winner: the night's full names, the winners, Disenchant and Guild bank (never a first name alone)
  line = nil
  for _, widget in ipairs(game.frames) do
    local mine = game.state(widget)
    if mine.kind == "Button" and game.visible(widget) then
      for _, region in ipairs(mine.regions) do
        if game.state(region).text == "Crown 401" and game.state(region).kind == "FontString" then line = widget end
      end
    end
  end
  game.fire(line, "OnClick", "RightButton")
  game.fire(select(2, onScreen(game, "Change winner")), "OnClick", "LeftButton")
  for _, name in ipairs({ "Ness Coyle", "Jorren Ashvale", "Disenchant", "Guild bank" }) do is_true(onScreen(game, name) ~= nil) end
  eq(onScreen(game, "Firstonly"), nil)
  game.fire(select(2, onScreen(game, "Ness Coyle")), "OnClick", "LeftButton")
  local list = {}
  for _, record in ipairs(db.awards.log) do list[#list + 1] = { record.to, record.status or "", record.toId or "" } end
  deep_eq(list, { { "Jorren Ashvale", "removed", "" }, { "Ness Coyle", "", "r-ness" } })
  -- Take back, after a yes
  game.fire(line, "OnClick", "RightButton")
  game.fire(select(2, onScreen(game, "Take back")), "OnClick", "LeftButton")
  is_true(onScreen(game, "Take back this award?") ~= nil)
  eq(db.awards.log[2].status, nil)
  game.fire(buttonWith(game, "Take back"), "OnClick", "LeftButton")
  eq(db.awards.log[2].status, "removed")
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

-- The visible text that matches `pattern`, and its frame.
local function onScreenMatch(game, pattern)
  for _, widget in ipairs(game.frames) do
    for _, region in ipairs(game.state(widget).regions) do
      local state = game.state(region)
      if state.kind == "FontString" and type(state.text) == "string" and string.match(state.text, pattern) and game.visible(region) then
        return region, widget
      end
    end
  end
end

-- The edit box inside `window`.
local function editBoxIn(game, window)
  for _, widget in ipairs(game.frames) do
    local mine = game.state(widget)
    if mine.kind == "EditBox" then
      local up = mine.parent
      while up do
        if up == window then return widget end
        up = game.state(up).parent
      end
    end
  end
end

-- The award line of the loot history that shows `item`.
local function historyLine(game, item)
  for _, widget in ipairs(game.frames) do
    local mine = game.state(widget)
    if mine.kind == "Button" and game.visible(widget) then
      for _, region in ipairs(mine.regions) do
        if game.state(region).text == item and game.state(region).kind == "FontString" then return widget end
      end
    end
  end
end

test("on the whole addon: Custom names a session, an item given is taken back from History, the session renamed, then deleted", function()
  local world = FakeChat.new()
  local game = load({ chat = world, prepare = function(g)
    g.env.C_Item = {
      GetItemIconByID = function(id) return 133000 + id end,
      GetItemInfo = function(item)
        local id = tonumber(string.match(item, "item:(%d+)"))
        return "Crown " .. id, "|cffa335ee|Hitem:" .. id .. "::::::::70:::::|h[Crown " .. id .. "]|h|r", 4
      end,
    }
    g.env.GameTooltip = { SetOwner = function() end, SetHyperlink = function() end, SetText = function() end, AddLine = function() end,
      AddDoubleLine = function() end, Show = function() end, Hide = function() end }
    g.env.UnitClass = function() return "Warrior", "WARRIOR" end
    local base = g.clock
    g.env.GetServerTime = function() return 1796867000 + math.floor(g.clock - base) end
  end })
  game.client.inGroup = false
  game.say("")
  game.say("session add |cffa335ee|Hitem:401::::::::70:::::|h[Crown 401]|h|r |cffa335ee|Hitem:402::::::::70:::::|h[Crown 402]|h|r")
  -- Start: alone, no night: Practice, Import a new night or Custom; Custom asks the name
  game.fire(buttonWith(game, "Start session"), "OnClick", "LeftButton")
  for _, label in ipairs({ "Practice", "Import a new night", "Custom", "Cancel" }) do is_true(buttonWith(game, label) ~= nil) end
  game.fire(buttonWith(game, "Custom"), "OnClick", "LeftButton")
  local named = game.named.IntrepidManagerText
  is_true(game.visible(named))
  local box = editBoxIn(game, named)
  is_true(string.match(box:GetText(), "^%a%a%a, %a%a%a %d+$") ~= nil) -- (today: "Wed, Dec 9")
  game.paste(box, "Alt run")
  game.fire(buttonWith(game, "Start"), "OnClick", "LeftButton")
  is_true(string.find(game.output(), "Filed under: Alt run (no raid).", 1, true) ~= nil)
  -- both items awarded and given: one kept, one to the guild bank
  game.say("award 1 Jorren Ashvale")
  game.say("award 2 guild bank")
  game.say("trade Jorren Ashvale") -- (one's own name: the items awarded to (you), kept)
  game.say("trade guild bank")
  local db = game.env.IntrepidManagerDB
  deep_eq({ db.awards.log[1].label, db.awards.log[1].delivery.state, db.awards.log[2].delivery.state }, { "Alt run", "received", "received" })
  -- History: Take back on the item given (0.0.36 refused it), after a yes; the line is marked meanwhile
  game.say("history")
  local line = historyLine(game, "Crown 401")
  game.fire(line, "OnClick", "RightButton")
  game.fire(select(2, onScreen(game, "Take back")), "OnClick", "LeftButton")
  is_true(onScreen(game, "Take back this award?") ~= nil)
  game.fire(buttonWith(game, "Take back"), "OnClick", "LeftButton")
  eq(db.awards.log[1].status, "removed")
  eq(string.find(game.output(), "was given already", 1, true), nil)
  local saved
  for _, player in pairs(db.live.players) do saved = player.master end
  deep_eq({ saved.items[1].winner, saved.items[1].given }, { nil, nil })
  is_true(onScreen(game, "Taken back") ~= nil)
  -- Rename: a right click on the night on the left (its one raid)
  local _, night = onScreenMatch(game, "^Alt run, ")
  game.fire(night, "OnClick", "RightButton")
  game.fire(select(2, onScreen(game, "Rename")), "OnClick", "LeftButton")
  box = editBoxIn(game, named)
  eq(box:GetText(), "Alt run")
  game.paste(box, "Alt run with Bram")
  game.fire(buttonWith(game, "Rename"), "OnClick", "LeftButton")
  deep_eq({ db.awards.log[1].label, db.awards.log[2].label }, { "Alt run with Bram", "Alt run with Bram" })
  is_true(onScreenMatch(game, "^Alt run with Bram, ") ~= nil)
  -- Delete this session: only once the words are typed
  _, night = onScreenMatch(game, "^Alt run with Bram, ")
  game.fire(night, "OnClick", "RightButton")
  game.fire(select(2, onScreen(game, "Delete this session")), "OnClick", "LeftButton")
  is_true(onScreen(game, "Delete this session?") ~= nil)
  is_true(onScreen(game, "Alt run with Bram: 2 awards") ~= nil)
  box = editBoxIn(game, named)
  game.paste(box, "delete")
  local delete = buttonWith(game, "Delete")
  eq(game.state(delete).enabled, false)
  game.fire(delete, "OnClick", "LeftButton")
  eq(#db.awards.log, 2)
  game.paste(box, "delete this session")
  eq(game.state(delete).enabled, true)
  game.fire(delete, "OnClick", "LeftButton")
  eq(#db.awards.log, 0)
  is_true(string.find(game.output(), "2 awards deleted.", 1, true) ~= nil)
  is_true(onScreen(game, "No awards yet.") ~= nil)
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("on the whole addon a login clears Quick Session Mode and a /reload keeps it (PLAYER_ENTERING_WORLD's two flags)", function()
  local game = load()
  game.send("PLAYER_LOGIN")
  game.env.IntrepidManagerDB.settings = game.env.IntrepidManagerDB.settings or {}
  game.env.IntrepidManagerDB.settings.quickSession = { choice = "date", label = "Alt run" }
  game.send("PLAYER_ENTERING_WORLD", false, true)
  deep_eq(game.env.IntrepidManagerDB.settings.quickSession, { choice = "date", label = "Alt run" })
  game.send("PLAYER_ENTERING_WORLD", true, false)
  eq(game.env.IntrepidManagerDB.settings.quickSession, nil)
  eq(string.find(game.output(), "error", 1, true), nil)
end)

-------------------------------------------------------------------------------------------------------------
-- The drops window's DungeonJournal picker on the whole addon, with an invented journal (DungeonJournal is All Rights Reserved: none
-- of its data is used here) and a dungeon run in the drop log.
-------------------------------------------------------------------------------------------------------------

local PICKER_BOSS = 990011

-- An invented DungeonJournal, its dungeons not in A to Z order; Hollow Spire's list is incomplete, and Hollow Test Keep is the
-- dungeon of the drop log's run.
local function inventedJournal()
  local function row(id, name) return { id, name, "Chest, Cloth", 3 } end
  return {
    ORDER = { "Hollow Spire", "Hollow Test Keep", "Ember Vault", "Ashen Gate" },
    DB = {
      ["Hollow Spire"] = { fullItemsTBD = true, bosses = { { name = "Spire Keeper", npcID = 990051, loot = { row(900501, "Keeper Wrap") } } } },
      ["Hollow Test Keep"] = { bosses = { { name = "The Fixture Warden", npcID = PICKER_BOSS, loot = { row(900101, "Fixture Robe"), row(900105, "Fixture Gloves") } } } },
      ["Ember Vault"] = { bosses = {
        { name = "Cinder Matron", npcID = 990041, loot = { row(900401, "Cinder Band"), row(900402, "Ash Mantle") } },
        { name = "Smolder Twins", loot = { row(900403, "Twin Blade") } },
      } },
      ["Ashen Gate"] = { bosses = { { name = "Gate Warden", npcID = 990061, loot = { row(900601, "Warden Helm") } } } },
    },
  }
end

-- The whole addon with the main window's stand-ins, DungeonJournal (unless options.noJournal), and a boss of Hollow Test Keep killed
-- and looted, so the drop log holds one zone. options.raider: the player is a Member.
local function loadForPicker(options)
  options = options or {}
  local corpse = "Creature-0-4170-389-12-" .. PICKER_BOSS .. "-0000000001"
  local game = loadWithMain({ raider = options.raider, prepare = function(g)
    if not options.noJournal then g.env.ForeverDungeonJournal_NS = inventedJournal() end
    FakeLoot.install(g, { items = {} })
    g.env.IsInInstance = function() return true, "party" end
    g.env.GetInstanceInfo = function() return "Hollow Test Keep", "party", 1, "Normal", 5, 0, false, 9100 end
    g.env.UnitGUID = function(unit) if unit == "boss1" then return corpse end end
    g.env.C_LootHistory = { GetSortedDropsForEncounter = function() return {} end }
    g.env.C_Item = { GetItemIconByID = function(id) return 133000 + id end, GetItemInfo = function() return nil end }
  end })
  game.send("ENCOUNTER_START", 3001, "The Fixture Warden", 1, 5)
  game.send("ENCOUNTER_END", 3001, "The Fixture Warden", 1, 5, 1)
  local loot = FakeLoot.install(game, { items = { { id = 900101, name = "Fixture Robe", quality = 3, source = corpse } } })
  game.send("LOOT_READY", false)
  loot.close()
  return game
end

-- What the drops window shows: its string read back (nil when empty), the zones' names in it, and every text shown in it.
local function dropsShown(game)
  local window = game.named.IntrepidManagerDrops
  local text = game.state(editBoxIn(game, window)).text
  local result = { texts = table.concat(shownTexts(game, window), "|"), names = {}, text = text }
  if text and text ~= "" then
    local read = game.ns.Envelope.read(text, "drops")
    is_true(read.ok)
    is_true(game.ns.Drops.check(read.model).ok)
    result.model = read.model
    for i, zone in ipairs(read.model.zones) do result.names[i] = zone.name end
  end
  return result
end

-- The picker's line of a dungeon (the row frame) and its box, or nil when no line shows it.
local function pickerLine(game, name)
  local _, frame = onScreen(game, name)
  if not frame or game.state(frame).kind ~= "Button" then return nil end
  for _, child in ipairs(game.state(frame).children) do
    if game.state(child).kind == "CheckButton" then return frame, child end
  end
end

-- The drop log's box of the picker (its label says "The drop log's zones ...").
local function logZonesBox(game)
  local _, section = onScreenMatch(game, "^The drop log's zones ")
  if not section then return nil end
  for _, child in ipairs(game.state(section).children) do
    if game.state(child).kind == "CheckButton" then return child end
  end
end

-- The box "Add DungeonJournal's lists" of the drops window (its label sits beside it on the window's body).
local function journalBoxOf(game)
  local _, body = onScreen(game, "Add DungeonJournal's lists")
  for _, child in ipairs(game.state(body).children) do
    if game.state(child).kind == "CheckButton" then return child end
  end
end

test("the drops window's DungeonJournal picker on the whole addon: A to Z, ticking puts a dungeon in the string and takes it out", function()
  local game = loadForPicker()
  game.say("drops")
  local shown = dropsShown(game)
  deep_eq(shown.names, { "Hollow Test Keep" })
  is_true(string.find(shown.texts, "DUNGEONJOURNAL", 1, true) ~= nil)
  -- every dungeon of the journal, A to Z, with its counts; the incomplete one marked
  local lines = {}
  for _, name in ipairs({ "Ashen Gate", "Ember Vault", "Hollow Spire", "Hollow Test Keep" }) do
    local frame = pickerLine(game, name)
    is_true(frame ~= nil)
    lines[#lines + 1] = game.state(frame).points[1].y
  end
  for i = 2, #lines do is_true(lines[i] < lines[i - 1]) end
  is_true(findBelow(game, (pickerLine(game, "Ember Vault")), function(mine) return mine.text == "2 bosses, 3 items" end) ~= nil)
  is_true(findBelow(game, (pickerLine(game, "Hollow Spire")), function(mine) return mine.text == "incomplete" end) ~= nil)
  eq(findBelow(game, (pickerLine(game, "Ember Vault")), function(mine) return mine.text == "incomplete" end), nil)
  local logBox = logZonesBox(game)
  eq(game.state(logBox).checked, true)
  is_true(onScreen(game, "The drop log's zones seen in the last 7 days") ~= nil)

  -- ticked by its box: the string, the sentence and the count change at once
  local _, emberBox = pickerLine(game, "Ember Vault")
  emberBox:SetChecked(true)
  game.fire(emberBox, "OnClick", "LeftButton")
  shown = dropsShown(game)
  deep_eq(shown.names, { "Hollow Test Keep", "Ember Vault" })
  is_true(string.find(shown.texts, "1 zone seen in the last 7 days and 1 dungeon from DungeonJournal: 3 creatures, 1 item seen in the game, plus 3 from DungeonJournal.", 1, true) ~= nil)
  is_true(string.find(shown.texts, game.ns.UI.Kit.characters(#shown.text), 1, true) ~= nil)
  eq(shown.model.journal, "ForeverDungeonJournal/" .. tocField("Version"))
  -- ticked by a click on its line; the dungeons come A to Z after the drop log's zones
  game.fire((pickerLine(game, "Ashen Gate")), "OnClick", "LeftButton")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep", "Ashen Gate", "Ember Vault" })
  -- cleared again
  game.fire((pickerLine(game, "Ember Vault")), "OnClick", "LeftButton")
  eq(game.state(emberBox).checked, false)
  deep_eq(dropsShown(game).names, { "Hollow Test Keep", "Ashen Gate" })
  -- the dungeon of the drop log ticked too: its lists go onto the log's zone, no second zone
  game.fire((pickerLine(game, "Hollow Test Keep")), "OnClick", "LeftButton")
  shown = dropsShown(game)
  deep_eq(shown.names, { "Hollow Test Keep", "Ashen Gate" })
  deep_eq(shown.model.zones[1].sources[1].journal, { 900101, 900105 })
  game.fire((pickerLine(game, "Hollow Test Keep")), "OnClick", "LeftButton")

  -- the drop log's zones left out: only the dungeons ticked; "Add DungeonJournal's lists" is off meanwhile
  logBox:SetChecked(false)
  game.fire(logBox, "OnClick", "LeftButton")
  shown = dropsShown(game)
  deep_eq(shown.names, { "Ashen Gate" })
  is_true(string.find(shown.texts, "1 dungeon from DungeonJournal: 1 creature, plus 1 from DungeonJournal.", 1, true) ~= nil)
  eq(game.state(journalBoxOf(game)).enabled, false)
  -- nothing ticked and the drop log left out: nothing to export
  game.fire((pickerLine(game, "Ashen Gate")), "OnClick", "LeftButton")
  shown = dropsShown(game)
  eq(shown.text, "")
  is_true(string.find(shown.texts, "Nothing to export yet.", 1, true) ~= nil)
  game.fire((pickerLine(game, "Ashen Gate")), "OnClick", "LeftButton")

  -- Drop list in the Raid Desk tab (as plain /im drops): the drop log's zones ticked again, the dungeon ticked remembered
  game.fire(buttonWith(game, "Done"), "OnClick", "LeftButton")
  game.say("")
  game.fire(tabButton(game, "Raid Desk"), "OnClick", "LeftButton")
  game.fire(buttonWith(game, "Drop list"), "OnClick", "LeftButton")
  is_true(game.visible(game.named.IntrepidManagerDrops))
  eq(game.state(logZonesBox(game)).checked, true)
  eq(game.state(select(2, pickerLine(game, "Ashen Gate"))).checked, true)
  deep_eq(dropsShown(game).names, { "Hollow Test Keep", "Ashen Gate" })
  -- remembered in memory only: the saved variables never hold the dungeons ticked
  local saved = Saved.write(game.env.IntrepidManagerDB)
  for _, name in ipairs({ "Ashen Gate", "Ember Vault", "Hollow Spire" }) do eq(string.find(saved, name, 1, true), nil) end
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("/im drops dj on the whole addon: the window opens with that dungeon alone ticked and the drop log's zones left out", function()
  local game = loadForPicker()
  game.say("drops")
  game.fire((pickerLine(game, "Ashen Gate")), "OnClick", "LeftButton")
  game.say("drops dj ember vault")
  is_true(string.find(game.output(), "1 dungeon from DungeonJournal: 2 creatures, plus 3 from DungeonJournal.", 1, true) ~= nil)
  deep_eq(dropsShown(game).names, { "Ember Vault" })
  eq(game.state(select(2, pickerLine(game, "Ember Vault"))).checked, true)
  eq(game.state(select(2, pickerLine(game, "Ashen Gate"))).checked, false)
  eq(game.state(logZonesBox(game)).checked, false)
  is_true(onScreen(game, "The drop log's zones seen in the last 7 days") ~= nil)
  -- "Add DungeonJournal's lists" waits for the drop log's zones; ticking the drop log's box brings the last 7 days back
  local journalBox = journalBoxOf(game)
  eq(game.state(journalBox).enabled, false)
  local logBox = logZonesBox(game)
  logBox:SetChecked(true)
  game.fire(logBox, "OnClick", "LeftButton")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep", "Ember Vault" })
  eq(game.state(journalBox).enabled ~= false, true)
  -- the box "Add DungeonJournal's lists" still adds the journal's items to the drop log's zones
  journalBox:SetChecked(true)
  game.fire(journalBox, "OnClick", "LeftButton")
  local shown = dropsShown(game)
  deep_eq(shown.model.zones[1].sources[1].journal, { 900101, 900105 })
  is_true(string.find(shown.texts, "plus 5 from DungeonJournal.", 1, true) ~= nil)
  -- a name the journal does not have, as before
  game.say("drops dj Nowhere Hall")
  is_true(string.find(game.output(), "DungeonJournal has no dungeon called 'Nowhere Hall'. /im dj list shows them.", 1, true) ~= nil)
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("below the council's rank /im drops opens the window as before, without the picker; /im drops dj still works for them", function()
  local game = loadForPicker({ raider = true })
  game.say("drops")
  local window = game.named.IntrepidManagerDrops
  is_true(game.visible(window))
  local shown = dropsShown(game)
  deep_eq(shown.names, { "Hollow Test Keep" })
  eq(string.find(shown.texts, "DUNGEONJOURNAL", 1, true), nil)
  eq(string.find(shown.texts, "The drop log's zones", 1, true), nil)
  eq(pickerLine(game, "Ember Vault"), nil)
  is_true(string.find(shown.texts, "Add DungeonJournal's lists", 1, true) ~= nil)
  local short = game.state(window).height
  game.say("drops dj Ember Vault")
  deep_eq(dropsShown(game).names, { "Ember Vault" })
  eq(game.state(window).height, short)
  -- plain /im drops: the drop log's zones alone again, as before the picker
  game.say("drops")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep" })
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("without DungeonJournal the officer's drops window has no picker", function()
  local game = loadForPicker({ noJournal = true })
  game.say("drops")
  local shown = dropsShown(game)
  deep_eq(shown.names, { "Hollow Test Keep" })
  eq(string.find(shown.texts, "DUNGEONJOURNAL", 1, true), nil)
  eq(string.find(shown.texts, "The drop log's zones", 1, true), nil)
  eq(string.find(shown.texts, "can't import", 1, true), nil)
  eq(string.find(game.output(), "error", 1, true), nil)
end)

test("the drops window on screen follows the player's rank: the picker and its dungeons go when the rank is below the council's", function()
  local game = loadForPicker()
  game.say("drops")
  local window = game.named.IntrepidManagerDrops
  local tall = game.state(window).height
  game.fire((pickerLine(game, "Ember Vault")), "OnClick", "LeftButton")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep", "Ember Vault" })
  game.client.guild = { name = "Test Guild", rank = "Member", index = 3 }
  game.send("PLAYER_GUILD_UPDATE")
  eq(pickerLine(game, "Ember Vault"), nil)
  eq(logZonesBox(game), nil)
  is_true(game.state(window).height < tall)
  deep_eq(dropsShown(game).names, { "Hollow Test Keep" }) -- (no dungeon the player cannot see or clear)
  -- the rank back: the picker and the dungeon ticked come back
  game.client.guild = { name = "Test Guild", rank = "Officer", index = 1 }
  game.send("PLAYER_GUILD_UPDATE")
  eq(game.state(select(2, pickerLine(game, "Ember Vault"))).checked, true)
  deep_eq(dropsShown(game).names, { "Hollow Test Keep", "Ember Vault" })
  eq(string.find(game.output(), "error", 1, true), nil)
end)

test("on the whole addon the dungeon /im drops dj ticked is for its window only: Drop list, /im drops, all and numbers leave it out", function()
  local game = loadForPicker()
  local function dj()
    game.say("drops dj ember vault")
    deep_eq(dropsShown(game).names, { "Ember Vault" })
    game.fire(buttonWith(game, "Done"), "OnClick", "LeftButton")
  end
  dj()
  game.say("drops")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep" })
  eq(game.state(select(2, pickerLine(game, "Ember Vault"))).checked, false)
  is_true(string.find(game.output(), "1 zone seen in the last 7 days: ", 1, true) ~= nil)
  eq(string.find(game.output(), "1 zone seen in the last 7 days and 1 dungeon", 1, true), nil)
  dj()
  game.say("drops all")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep" })
  dj()
  game.say("drops 1")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep" })
  dj()
  game.say("")
  game.fire(tabButton(game, "Raid Desk"), "OnClick", "LeftButton")
  game.fire(buttonWith(game, "Drop list"), "OnClick", "LeftButton")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep" })
  eq(game.state(select(2, pickerLine(game, "Ember Vault"))).checked, false)
  -- a dungeon ticked in the picker after /im drops dj stays ticked, and so does the typed one once its line was clicked
  game.say("drops dj ember vault")
  game.fire((pickerLine(game, "Ashen Gate")), "OnClick", "LeftButton")
  game.say("drops")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep", "Ashen Gate" })
  game.say("drops dj ember vault")
  game.fire((pickerLine(game, "Ember Vault")), "OnClick", "LeftButton")
  game.fire((pickerLine(game, "Ember Vault")), "OnClick", "LeftButton")
  game.say("drops")
  deep_eq(dropsShown(game).names, { "Hollow Test Keep", "Ember Vault" })
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("on the whole addon a queue change keeps the drops window's string; a change of who sees the picker builds it again", function()
  local game = loadForPicker()
  game.say("drops")
  local before = dropsShown(game).text
  is_true(before ~= nil and before ~= "")
  game.say("session add " .. FakeTrade.link(101, "Crown of the Fallen"))
  eq(dropsShown(game).text, before)
  -- a raider's own session gives them the loot master's tools: the picker comes into the open window
  local raider = loadForPicker({ raider = true })
  raider.say("drops")
  eq(pickerLine(raider, "Ember Vault"), nil)
  raider.say("session add " .. FakeTrade.link(101, "Crown of the Fallen"))
  is_true(pickerLine(raider, "Ember Vault") ~= nil)
  deep_eq(dropsShown(raider).names, { "Hollow Test Keep" })
  eq(string.find(game.output(), "error", 1, true), nil)
  eq(string.find(raider.output(), "error", 1, true), nil)
end)

-------------------------------------------------------------------------------------------------------------
-- The Priorities tab on the whole addon (ADDON-004 as proposed): IntrepidManager.lua's model for the window's choices, and the
-- choices in the saved variables over a /reload.
-------------------------------------------------------------------------------------------------------------

-- A night as the addon keeps it, two named zones; the player (Jorren Ashvale) is on the blade.
local function prioritiesNight()
  return {
    id = "n-prio00000001", at = 1796866200 - 7200, phase = 2,
    zones = { { zoneId = 991, name = "Hollow Test Barrow" }, { zoneId = 992, name = "Sunken Fixture Halls" } },
    roster = { { k = 1, id = "r-jorren", name = "Jorren", surname = "Ashvale", class = "Warrior" },
      { k = 2, id = "r-mirelle", name = "Mirelle", surname = "Dunmore", class = "Mage" } },
    bosses = { { npcId = 990001, name = "Grimtooth the Test Boss", zoneId = 991 }, { npcId = 990003, name = "Mordrek the Late", zoneId = 992 } },
    priorities = {
      { id = "pr-blade", item = "Blade of the Fixture", itemId = 900101, zoneId = 991, npcId = 990001, encounter = "Grimtooth the Test Boss",
        note = "Tanks first", lines = { { k = 1 } } },
      { id = "pr-shawl", item = "Shawl of Finished Business", itemId = 900104, zoneId = 991, npcId = 990001,
        encounter = "Grimtooth the Test Boss", lines = { { k = 2, awarded = true } } },
      { id = "pr-boots", item = "Boots of the Hollow", itemId = 900106, zoneId = 992, npcId = 990003, encounter = "Mordrek the Late",
        lines = { { k = 2 } } },
    },
  }
end

-- How many visible font strings say `words` (an item picked shows in the list and as the title on the right).
local function timesOnScreen(game, words)
  local n = 0
  for _, widget in ipairs(game.frames) do
    for _, region in ipairs(game.state(widget).regions) do
      local state = game.state(region)
      if state.kind == "FontString" and state.text == words and game.visible(region) then n = n + 1 end
    end
  end
  return n
end

test("on the whole addon the Priorities tab shows the night for the choices made, and a /reload brings the choices back", function()
  local game = loadWithMain({ prepare = function(g) g.env.IntrepidManagerDB = { night = prioritiesNight() } end })
  game.say("")
  game.fire(tabButton(game, "Priorities"), "OnClick", "LeftButton")
  is_true(onScreen(game, "Copied 2 hours ago: 3 priorities.") ~= nil)
  is_true(onScreen(game, "Hollow Test Barrow  2") ~= nil)
  is_true(onScreen(game, "GRIMTOOTH THE TEST BOSS  2") ~= nil)
  local _, blade = onScreen(game, "Blade of the Fixture")
  is_true(blade ~= nil)
  is_true(onScreen(game, "Tanks first") ~= nil) -- (everyone sees the council notes: PriorityView.AUDIENCE)
  -- the zone dropdown: Sunken Fixture Halls
  game.fire(buttonWith(game, "Zone: All zones"), "OnClick", "LeftButton")
  local _, line = onScreen(game, "Sunken Fixture Halls")
  game.fire(line, "OnClick", "LeftButton")
  is_true(buttonWith(game, "Zone: Sunken Fixture Halls") ~= nil)
  eq(onScreen(game, "Blade of the Fixture"), nil)
  -- a heading closed, and Hide completed & unassigned
  local _, boss = onScreen(game, "MORDREK THE LATE  1")
  eq(timesOnScreen(game, "Boots of the Hollow"), 2)
  game.fire(boss, "OnClick", "LeftButton")
  eq(timesOnScreen(game, "Boots of the Hollow"), 1) -- (the title on the right only)
  local hide = game.state(onScreen(game, "Hide completed & unassigned")).points[1].relativeTo -- (a box's label sits right of it)
  eq(game.state(hide).kind, "CheckButton")
  hide:SetChecked(true)
  game.fire(hide, "OnClick", "LeftButton")
  deep_eq(game.env.IntrepidManagerDB.settings.priorities, { zone = 992, collapsed = { "b:992|mordrek the late" }, hide = true })
  -- /reload: the game writes the file and the addon loads again on what it wrote
  local saved = Saved.roundTrip(game.env.IntrepidManagerDB)
  local again = loadWithMain({ prepare = function(g) g.env.IntrepidManagerDB = saved end })
  again.say("")
  is_true(again.visible(again.named.IntrepidManagerMain))
  is_true(buttonWith(again, "Zone: Sunken Fixture Halls") ~= nil) -- (the window opens on the tab picked last: Priorities)
  is_true(onScreen(again, "MORDREK THE LATE  1") ~= nil)
  eq(timesOnScreen(again, "Boots of the Hollow"), 1)
  eq(string.find(game.output(), "error", 1, true), nil)
  eq(string.find(again.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
  deep_eq(again.audit(), {})
end)

test("on the whole addon the Priorities tab dates a received line from the copy, with the year only when it is not this one", function()
  local night = prioritiesNight()
  night.priorities[2].lines = { { k = 2, awarded = true, awardedAt = "2026-11-28" }, { k = 1, awarded = true, awardedAt = "2025-11-28" },
    { k = 2 } }
  local game = loadWithMain({ prepare = function(g) g.env.IntrepidManagerDB = { night = night } end })
  game.say("")
  game.fire(tabButton(game, "Priorities"), "OnClick", "LeftButton")
  local _, shawl = onScreen(game, "Shawl of Finished Business")
  game.fire(shawl, "OnClick", "LeftButton")
  -- (the game's clock is in 2026: date("*t") gives the year)
  is_true(onScreen(game, "RECEIVED Nov 28") ~= nil)
  is_true(onScreen(game, "RECEIVED Nov 28, 2025") ~= nil)
  is_true(onScreen(game, "NEXT UP") ~= nil)
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("on the whole addon a raider's Priorities tab shows the same night, Only mine follows the player's own name", function()
  local game = loadWithMain({ raider = true, prepare = function(g) g.env.IntrepidManagerDB = { night = prioritiesNight() } end })
  game.say("")
  game.fire(tabButton(game, "Priorities"), "OnClick", "LeftButton")
  is_true(onScreen(game, "Boots of the Hollow") ~= nil)
  local mine = game.state(onScreen(game, "Only mine")).points[1].relativeTo
  eq(game.state(mine).kind, "CheckButton")
  mine:SetChecked(true)
  game.fire(mine, "OnClick", "LeftButton")
  eq(timesOnScreen(game, "Blade of the Fixture"), 2) -- Jorren Ashvale's, picked
  eq(timesOnScreen(game, "Boots of the Hollow"), 0)
  eq(game.env.IntrepidManagerDB.settings.priorities.mine, true)
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("on the whole addon a night a build before 0.0.44 imported shows the zone names of the copy's text it keeps, read once", function()
  -- 0.0.41 to 0.0.43 kept the night without `zones` (their merge did not know it) and the copy's text with it, names and all
  local text = read_file(SPEC .. "fixtures/night-scoped.j.txt")
  local reader = load_core({}, "Crc32", "Json", "Envelope", "Ids", "Check", "Night")
  local night = reader.Night.merge(nil, reader.Night.read(text), 1796866200)
  night.zones, night.text = nil, text
  local game = loadWithMain({ prepare = function(g) g.env.IntrepidManagerDB = { night = night } end })
  game.say("")
  game.fire(tabButton(game, "Priorities"), "OnClick", "LeftButton")
  is_true(onScreen(game, "Hollow Test Barrow  2") ~= nil)
  eq(onScreen(game, "Zone 991  2"), nil)
  is_true(buttonWith(game, "Zone: All zones") ~= nil)
  deep_eq(game.env.IntrepidManagerDB.night.zones, { { zoneId = 991, name = "Hollow Test Barrow" } })
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)

test("on the whole addon a night copied without zone names heads each zone with its bosses' zone part, and each boss without it", function()
  -- (the loot owner's game check of 0.0.44: a Raid Desk before spec draft 7 writes no `zones`, and its encounters as
  -- "<zone> . <boss>"; the tab said "Zone <id>" with "<ZONE> . <BOSS>" under it)
  local night = prioritiesNight()
  night.zones = nil
  for _, priority in ipairs(night.priorities) do
    local zone = priority.zoneId == 991 and "Hollow Test Barrow" or "Sunken Fixture Halls"
    priority.encounter = zone .. " \194\183 " .. priority.encounter
  end
  local game = loadWithMain({ prepare = function(g) g.env.IntrepidManagerDB = { night = night } end })
  game.say("")
  game.fire(tabButton(game, "Priorities"), "OnClick", "LeftButton")
  is_true(onScreen(game, "Hollow Test Barrow  2") ~= nil)
  is_true(onScreen(game, "GRIMTOOTH THE TEST BOSS  2") ~= nil)
  is_true(onScreen(game, "Sunken Fixture Halls  1") ~= nil)
  is_true(onScreen(game, "MORDREK THE LATE  1") ~= nil)
  eq(onScreen(game, "Zone 991  2"), nil)
  eq(onScreen(game, "HOLLOW TEST BARROW \194\183 GRIMTOOTH THE TEST BOSS  2"), nil)
  -- the dropdown says the same names, and a pick shows the boss alone
  game.fire(buttonWith(game, "Zone: All zones"), "OnClick", "LeftButton")
  eq(onScreen(game, "Zone 992"), nil)
  local _, line = onScreen(game, "Sunken Fixture Halls")
  game.fire(line, "OnClick", "LeftButton")
  is_true(buttonWith(game, "Zone: Sunken Fixture Halls") ~= nil)
  is_true(onScreen(game, "MORDREK THE LATE  1") ~= nil)
  eq(game.env.IntrepidManagerDB.night.zones, nil) -- (the names are the tab's; the night is kept as it came)
  eq(string.find(game.output(), "error", 1, true), nil)
  deep_eq(game.audit(), {})
end)
