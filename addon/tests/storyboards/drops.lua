-- The drops window, in the states a loot master meets: nothing recorded yet, the zones of the last 7 days, DungeonJournal's lists
-- added, the DungeonJournal picker (a dungeon ticked beside the drop log's zones, then the ticked dungeons alone), the same window
-- roomy and with the flat frame. The window is the addon's real code (IntrepidManager/ui/); the string is made by the real code from
-- an invented drop log and an invented journal (DungeonJournal's own data is All Rights Reserved and never used here). Invented ids
-- and names only.

local FILES = { "core/Crc32", "core/Json", "core/Envelope", "core/Ids", "core/DropLog", "core/Drops", "ui/Kit", "ui/DropsWindow" }

return function(story)
  story.describe("Drops window",
    "The drops string to copy for the Raid Desk's drop list import: which creatures dropped which items in the zones picked, "
    .. "never who looted them. A box adds DungeonJournal's lists when the player has that addon, and the loot master picks "
    .. "whole dungeons from DungeonJournal in the picker.")

  local T0 = 1796866200

  -- A window in a fresh game, open with the view-model `make(ns)` returns.
  local function open(options, make)
    local game = story.reset({})
    local ns = {}
    for _, file in ipairs(FILES) do game.load("IntrepidManager/" .. file .. ".lua", ns) end
    local kit = ns.UI.Kit.new({ density = options and options.density, chrome = options and options.chrome })
    local window = ns.UI.DropsWindow.new(kit, {})
    window.open(make and make(ns) or {})
    return window, game
  end

  -- An invented journal's dungeons, as game/DungeonJournal's dungeons() gives them (not in A to Z order); Hollow Spire's list is
  -- incomplete.
  local JOURNAL = {
    { name = "Hollow Spire", bosses = 3, items = 22, partial = true },
    { name = "Ember Vault", bosses = 4, items = 31 },
    { name = "Ashen Gate", bosses = 2, items = 14 },
    { name = "Hollow Test Keep", bosses = 1, items = 3 },
    { name = "Quiet Crypt", bosses = 5, items = 40 },
    { name = "Lorem Barrow", bosses = 3, items = 19 },
    { name = "Vault of Ipsum", bosses = 6, items = 52 },
    { name = "Gloom Archive", bosses = 4, items = 27 },
    { name = "Sunken Test Halls", bosses = 2, items = 11 },
    { name = "Cinder Depths", bosses = 7, items = 64 },
  }

  -- A ticked dungeon as a candidate zone (the shape game/DungeonJournal's zone() gives): one boss per count, a few items each.
  local function journalZone(entry, index)
    local zone = { name = entry.name, kind = "dungeon", players = 5, partial = entry.partial, sources = {}, zoneWide = {}, skipped = 0 }
    for b = 1, entry.bosses do
      local ids = {}
      for i = 1, 3 do ids[i] = 950000 + index * 100 + b * 10 + i end
      zone.sources[b] = { npcId = 995000 + index * 10 + b, name = entry.name .. " Boss " .. b, kind = "boss", itemIds = ids }
    end
    return zone
  end

  -- An invented dungeon run (a boss, a rare and trash) and, when asked, DungeonJournal's lists and the dungeons ticked.
  local function sample(ns, change)
    change = change or {}
    local db = {}
    local log = ns.DropLog.new(db)
    local zone = { instanceId = 9100, difficultyId = 1, name = "Hollow Test Keep", instanceType = "party", maxPlayers = 5 }
    local function corpse(npc) return "Creature-0-4170-389-12-" .. npc .. "-01" end
    log.encounterStart(zone, 3001, "The Fixture Warden")
    log.bossUnit(990011, "The Fixture Warden")
    log.encounterEnd(zone, 3001, "The Fixture Warden", true, T0)
    log.window(zone, { slots = {
      { itemId = 900101, name = "Fixture Robe", quality = 3, sources = { corpse(990011) } },
      { itemId = 900102, name = "Fixture Boots", quality = 2, sources = { corpse(990011) } },
    } }, T0 + 10)
    log.unit(990012, "Lord Lorem", "rare")
    log.window(zone, { slots = { { itemId = 900103, name = "Lorem Ring", quality = 2, sources = { corpse(990012) } } } }, T0 + 20)
    local options = { at = T0 + 3600, id = "d-tpt9k0-8vbn", version = "0.0.43", dateOf = function(t) return os.date("!%Y-%m-%d", t) end }
    local lines = change.picker and ns.Drops.journalRows(JOURNAL, change.ticked or {}) or nil
    local extra = {}
    for index, line in ipairs(lines or {}) do
      if line.ticked then extra[#extra + 1] = journalZone(line, index) end
    end
    options.extra = extra
    if change.logZones == false then options.keys = {} end
    if change.journal or #extra > 0 then
      options.journal = { version = "2.0.3" }
      if change.journal then
        options.journal.zoneFor = function()
          return { name = "Hollow Test Keep", sources = { { npcId = 990011, name = "The Fixture Warden", kind = "boss", itemIds = { 900101, 900105, 900106 } } } }
        end
      end
    end
    local model, counts = ns.Drops.build(db.drops, options)
    return {
      text = counts.zones > 0 and ns.Drops.encode(model) or nil, zones = counts.zones - counts.dungeons, dungeons = counts.dungeons,
      sources = counts.sources, seen = counts.seen, journal = counts.journal, scope = "seen in the last 7 days",
      logZones = change.logZones ~= false, journalAvailable = true, includeJournal = change.journal == true, picker = lines,
    }
  end

  open(nil, function() return { journalAvailable = false } end)
  story.snap("Nothing recorded yet (and DungeonJournal not installed: its box is off)")

  local window, game = open(nil, function(ns) return sample(ns) end)
  game.fire(window.parts.scroll, "OnMouseDown", "LeftButton")
  story.snap("A dungeon run: the boss, the rare and their items; the string is ready to copy (a raider's window, or no DungeonJournal: no picker)")

  open(nil, function(ns) return sample(ns, { journal = true }) end)
  story.snap("DungeonJournal's lists added: the boss's other items as journal evidence")

  open(nil, function(ns) return sample(ns, { picker = true, ticked = { ["Ember Vault"] = true } }) end)
  story.snap("The loot master with DungeonJournal: its dungeons A to Z (Hollow Spire's list incomplete), Ember Vault ticked beside the drop log's zones; the list scrolls")

  open(nil, function(ns) return sample(ns, { picker = true, logZones = false, ticked = { ["Ashen Gate"] = true, ["Hollow Spire"] = true } }) end)
  story.snap("The drop log's zones left out: only the two dungeons ticked (Add DungeonJournal's lists waits for the drop log's zones)")

  open({ density = "roomy" }, function(ns) return sample(ns, { picker = true, ticked = { ["Ember Vault"] = true } }) end)
  story.snap("The picker roomy")

  open({ density = "roomy" }, function(ns) return sample(ns) end)
  story.snap("The same window roomy")

  open({ chrome = "flat" }, function(ns) return sample(ns, { picker = true, ticked = { ["Ember Vault"] = true } }) end)
  story.snap("The picker with the flat frame")
end
