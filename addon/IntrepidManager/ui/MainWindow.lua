-- Intrepid Manager: the main window (/im or /im show, the minimap button, a key of the player's choice). One window with a tab for
-- each part of the addon, along the bottom: Loot session, History, Priorities, Raid Desk, Group and Settings. Frames only: it shows the models it
-- is given and calls the callbacks it was given.
--
-- The loot session panel (ui/SessionPanel), the loot history (ui/HistoryWindow) and the version list (ui/VersionWindow) are the
-- addon's own windows, docked in the pages of their tabs: main.dock(id) is what kit.window needs for that. The Raid Desk page, the
-- council beside the version list, and the Settings page are built here. "Answer window" and "Voting window", bottom right on every
-- tab, open those two windows again (they also open by themselves during a session); when there is nothing to show, a short line left
-- of them says so (main.say). No line explains a tab: the loot owner wants no text that only says what a control does (2026-11-16).
--
-- Who sees which tab (the loot owner's decisions 1b and 2a of 2026-11-16): Loot session and Raid Desk are the loot master's tools, shown
-- only when callbacks.audience() says lootMaster (the guild rank the council starts at or higher, or a session of their own); everyone
-- sees History, Group and Settings. Priorities (ADDON-004 as proposed) shows unless callbacks.audience() says priorities = false
-- (core/PriorityView.access: who sees the guild's priorities is the maintainer's decision). The tabs that show sit side by side from the left. A raider's window opens on History; the tab
-- kept in settings.mainTab is not changed by that, so it comes back when the loot master's tools do. Without the callback every tab
-- shows (the sample windows).
--
-- The window has one size: the largest page (the loot history) plus the bar at the bottom; smaller pages sit at the top left. The tab picked last is kept in settings.mainTab and the window opens on it.
--
--   local main = ns.UI.MainWindow.new(kit, callbacks, { settings = IntrepidManagerDB.settings })
--   local panel = ns.UI.SessionPanel.new(kit, panelCallbacks, { dock = main.dock("session") })   -- and the others
--   main.ready()                    -- every docked window is in: size the window and build the pages of its own
--   main.open()                     -- on the last tab; main.open("history") on that one
--   main.refreshTabs()              -- ask the audience again (the guild told the rank, a session began or ended)
--
-- The callbacks (each in pcall):
--   refresh = { session = fn, history = fn, group = fn }   repaint the docked window of that tab with the data of now: called when the
--                     tab is picked (a click, /im, /im show, the key, the minimap button), not when the docked window opened itself
--                     (it has just painted itself)
--   deskModel()       the Raid Desk tab: { night = "Night of 2026-12-09, ..." (the night in the addon) or nil, sessionOpen = false,
--                     awards = { count, new, changed, hasNight, everything, left } (what /im export would hold),
--                     drops = { zones, recent } (zones in the drop log, and of them those seen in the last 7 days) }
--   importNight(), exportAwards(), drops()   the three buttons of the Raid Desk tab
--   prioritiesModel(state) the Priorities tab: { headline = "Copied 2 hours ago: 87 priorities." (core/PriorityView.headline),
--                     view = core/PriorityView.rows's answer for `state` }, state being the window's choices as PriorityView.rows
--                     takes them ({ zone, mine, hide, collapsed, during, openAll }); the window keeps them in settings.priorities
--                     (core/PriorityView.prefs)
--   councilModel()    the council beside the version list: { rank, names = { "Jorren Ashvale", ... }, why = "you are not in a guild" or nil }
--   settingsModel()   the Settings tab: { minimapShown, version, quick } (the council rank is fixed in the addon: the Group tab shows
--                     it); quick = { on, choice ("night", "date" or "practice"), label (Custom's name) } for the loot master, nil for
--                     anyone else (Quick Session Mode does not show)
--   minimap(shown)    the box "Show the minimap button" was ticked or cleared
--   quickReset()      Quick Session Mode's Reset
--   answers()         "Answer window": nil when it opened the window, else the sentence that says why not ("Nothing is on offer...")
--   voting()          "Voting window": the same
--   audience()        { lootMaster = true or false, priorities = true or false }: whether the loot master's tabs show, and the
--                     Priorities tab (missing: it shows) (asked when the window opens, a tab is
--                     picked, or main.refreshTabs() is called)
--
-- options: settings (where the tab picked and the Priorities tab's choices are kept: IntrepidManagerDB.settings), name (the global
-- name, for Escape and the saved position; default IntrepidManagerMain).
--
-- MainWindow.TABS, MainWindow.visibleTabs(audience), MainWindow.nightLine(model), MainWindow.awardsLine(awards),
-- MainWindow.dropsLine(drops) and MainWindow.councilLines(model) are the tabs and the sentences, for the tests.

local _, ns = ...

local MainWindow = {}
ns.UI = ns.UI or {}
ns.UI.MainWindow = MainWindow

local NAME = "IntrepidManagerMain"

-- lootMaster: the tab is one of the loot master's tools.
MainWindow.TABS = {
  { id = "session", title = "Loot session", lootMaster = true },
  { id = "history", title = "History" },
  { id = "priorities", title = "Priorities", priorities = true },
  { id = "desk", title = "Raid Desk", lootMaster = true },
  { id = "group", title = "Group" },
  { id = "settings", title = "Settings" },
}

-- The tabs that show for `audience` ({ lootMaster }; nil: every tab), in order.
function MainWindow.visibleTabs(audience)
  local list = {}
  for _, spec in ipairs(MainWindow.TABS) do
    local master = not spec.lootMaster or audience == nil or audience.lootMaster
    local priorities = not spec.priorities or audience == nil or audience.priorities ~= false
    if master and priorities then list[#list + 1] = spec end
  end
  return list
end


local KEY_LINE = "Game Menu, Key Bindings, AddOns, Intrepid Manager."
local HELP_LINE = "/im help lists the typed commands."

-- The Priorities tab: its two checkboxes (the first as the Raid Desk's Loot priorities toolbar says it), the picture of an item the
-- game has no icon for (game/CouncilSession's too), and why the list is empty (core/PriorityView.rows's `empty`).
MainWindow.HIDE = "Hide completed & unassigned"
MainWindow.MINE = "Only mine"
MainWindow.QUESTION_MARK = "Interface\\Icons\\INV_Misc_QuestionMark"
MainWindow.EMPTY_WHY = {
  mine = "You are on none of these lists.",
  hide = "Every item here is completed or unassigned.",
}

-- Quick Session Mode in Settings: the loot owner's words (2026-11-17), with "until you log out or close WoW" as the login clears it.
MainWindow.QUICK_TEXT = "Quick Session Mode chooses your selected session category for the remainder of your WoW session until you"
  .. " log out or close WoW. Persists through /reload. Use Reset button here to reset the state and allow you to run a different"
  .. " session category."

-- What Quick Session Mode keeps now: "On: Custom, Alt run", "On: the night's raid", "On: Practice" or "Off".
function MainWindow.quickLine(quick)
  if type(quick) ~= "table" or not quick.on then return "Off" end
  if quick.choice == "date" then return "On: Custom, " .. (string.gsub(tostring(quick.label or "the date"), "|", "||")) end
  if quick.choice == "practice" then return "On: Practice" end
  return "On: the night's raid"
end

local function count(n, one, many)
  return string.format("%.0f", n or 0) .. " " .. ((n == 1) and one or many)
end

-- The status of the night: "In the addon now: Night of 2026-12-09, ..." or that there is none.
function MainWindow.nightLine(model)
  if model and type(model.night) == "string" and model.night ~= "" then return "In the addon now: " .. model.night end
  return "No night has been imported yet."
end

-- What Export awards would hold, as /im export: "5 awards to export: 3 new, 2 changed since the night was copied."
function MainWindow.awardsLine(awards)
  awards = awards or {}
  local n = awards.count or 0
  if n == 0 then return "No awards to export yet." end
  local text = count(n, "award", "awards") .. " to export"
  if awards.everything then return text .. " (everything, not only what is new)." end
  if not awards.hasNight then return text .. " from the last 14 days (no night is loaded)." end
  local parts = {}
  if (awards.new or 0) > 0 then parts[#parts + 1] = string.format("%.0f", awards.new) .. " new" end
  if (awards.changed or 0) > 0 then parts[#parts + 1] = string.format("%.0f", awards.changed) .. " changed since the night was copied" end
  if #parts == 0 then return text .. "." end
  return text .. ": " .. table.concat(parts, ", ") .. "."
end

-- What the drop log holds: "The drop log holds 2 zones, 1 of them seen in the last 7 days."
function MainWindow.dropsLine(drops)
  drops = drops or {}
  local zones = drops.zones or 0
  if zones == 0 then return "The drop log is empty: it counts the loot windows inside dungeons and raids." end
  return "The drop log holds " .. count(zones, "zone", "zones") .. ", " .. string.format("%.0f", drops.recent or 0)
    .. (zones == 1 and " of it" or " of them") .. " seen in the last 7 days."
end

-- The council beside the version list: the heading of the names, the rank line, and why only the loot master votes (or nil).
function MainWindow.councilLines(model)
  model = model or {}
  local names = model.names or {}
  local rank = model.rank or "?"
  local heading = "AT THAT RANK IN YOUR GROUP (" .. #names .. ")"
  local rankLine = "The guild rank " .. rank .. " and every rank above it."
  local why = model.why and ("Only the loot master votes: " .. model.why .. ".") or nil
  return heading, rankLine, why
end

function MainWindow.new(kit, callbacks, options)
  callbacks, options = callbacks or {}, options or {}
  local m, colors = kit.m, kit.colors
  local settings = options.settings or {}
  local self = {}

  -- A callback in pcall: its answer, or nil after reporting the error the way the kit does.
  local report = kit.safe(function(err) error(err, 0) end)
  local function ask(name, ...)
    local callback = callbacks[name]
    if not callback then return nil end
    local ok, result = pcall(callback, ...)
    if not ok then
      report(result)
      return nil
    end
    return result
  end

  -- the numbers everything else is placed by
  local pad, gap, header = m.pad, m.gap, m.header
  local roomy = m.name == "roomy"
  local tabWidth, tabHeight = roomy and 108 or 88, m.button + 4
  local buttonWidth = roomy and 128 or 104
  local topHeight = 0 -- (the pages start right under the title)
  local barHeight = gap + tabHeight + pad -- the tabs and the two buttons
  -- (room for the tabs, the two buttons and the line a button writes: the Priorities tab made six, 2026-11-21)
  local messageRoom = roomy and 230 or 210
  local minWidth = pad * 2 + #MainWindow.TABS * tabWidth + (#MainWindow.TABS - 1) * 2 + gap * 4 + buttonWidth * 2 + gap + messageRoom
  local minHeight = 300

  local window = kit.window({ name = options.name or NAME, title = "Intrepid Manager", width = minWidth + 10,
    height = minHeight + topHeight + barHeight + 28, strata = "HIGH",
    -- where the loot session window opened before 0.0.29: clear of the answer window, which opens at the top right
    anchor = { point = "TOPLEFT", x = 40, y = -90 } })
  local frame, body = window.frame, window.body

  local rule = body:CreateTexture(nil, "BORDER")
  rule:SetColorTexture(colors.line[1], colors.line[2], colors.line[3], 1)
  rule:SetHeight(1)
  rule:SetPoint("BOTTOMLEFT", pad, pad + tabHeight + math.floor(gap / 2))
  rule:SetPoint("BOTTOMRIGHT", -pad, pad + tabHeight + math.floor(gap / 2))

  local tabs, byId, pages, docked = {}, {}, {}, {}
  local current = "session"
  local built = false
  local audience -- what callbacks.audience() said last (nil: every tab shows)
  local shown = {} -- id -> true for the tabs that show
  local fallback = false -- the tab on screen stands in for settings.mainTab, which does not show
  local painters = {} -- id -> function that repaints a page built here

  -- the pages: one frame each under the title; only the picked one is shown
  for _, spec in ipairs(MainWindow.TABS) do
    local page = CreateFrame("Frame", nil, body)
    page:SetSize(minWidth, minHeight)
    page:SetPoint("TOPLEFT", 0, -topHeight)
    page:Hide()
    pages[spec.id] = page
    byId[spec.id] = spec
  end
  if byId[settings.mainTab] then current = settings.mainTab end

  -- the tabs, along the bottom: a flat button each, the picked one in gold with a gold edge on top
  local function paintTab(tab)
    local picked = tab.id == current
    local ground = picked and colors.selected or colors.panelAlt
    tab.ground:SetColorTexture(ground[1], ground[2], ground[3], 1)
    local color = picked and colors.gold or colors.text
    tab.label:SetTextColor(color[1], color[2], color[3])
    tab.edge:SetShown(picked)
  end

  local select -- (below)
  for i, spec in ipairs(MainWindow.TABS) do
    local tab = { id = spec.id }
    local button = CreateFrame("Button", nil, body)
    button:SetSize(tabWidth, tabHeight)
    button:SetPoint("BOTTOMLEFT", pad + (i - 1) * (tabWidth + 2), pad)
    tab.ground = kit.fill(button, colors.panelAlt)
    tab.edge = button:CreateTexture(nil, "ARTWORK")
    tab.edge:SetColorTexture(colors.gold[1], colors.gold[2], colors.gold[3], 1)
    tab.edge:SetHeight(2)
    tab.edge:SetPoint("TOPLEFT", 0, 0)
    tab.edge:SetPoint("TOPRIGHT", 0, 0)
    tab.hover = kit.fill(button, colors.hover, "HIGHLIGHT")
    tab.label = kit.label(button, kit.fit(spec.title, tabWidth - 8), { font = "gold", justify = "CENTER", width = tabWidth - 8 })
    tab.label:SetPoint("CENTER", 0, 0)
    button:SetScript("OnClick", kit.safe(function() select(spec.id) end))
    tab.button = button
    tabs[i] = tab
  end

  local votingButton = kit.button(body, "Voting window", { width = buttonWidth })
  votingButton:SetPoint("BOTTOMRIGHT", -pad, pad + math.floor((tabHeight - m.button) / 2))
  local answerButton = kit.button(body, "Answer window", { width = buttonWidth })
  answerButton:SetPoint("RIGHT", votingButton, "LEFT", -gap, 0)
  -- what a button had to say (in orange), left of the two buttons; its width is set once the window has its size
  local message = kit.label(body, "", { color = colors.warn, width = 10, justify = "RIGHT" })
  message:SetPoint("RIGHT", answerButton, "LEFT", -gap * 2, 0)

  -- Ask who this player is (callbacks.audience) and show the tabs for them, side by side from the left. When the tab on screen is no
  -- longer among them, the first one that is takes its place; settings.mainTab keeps the one picked, and it comes back when it shows
  -- again.
  local function layoutTabs()
    audience = nil
    if callbacks.audience then audience = ask("audience") or { lootMaster = true } end
    shown = {}
    local slot = 0
    for _, spec in ipairs(MainWindow.visibleTabs(audience)) do shown[spec.id] = true end
    for _, tab in ipairs(tabs) do
      if shown[tab.id] then
        tab.button:ClearAllPoints()
        tab.button:SetPoint("BOTTOMLEFT", pad + slot * (tabWidth + 2), pad)
        tab.button:Show()
        slot = slot + 1
      else
        tab.button:Hide()
      end
    end
    if not shown[current] then
      current = MainWindow.visibleTabs(audience)[1].id
      fallback = true
    elseif fallback and byId[settings.mainTab] and shown[settings.mainTab] then
      current = settings.mainTab
      fallback = false
    end
  end

  -- What a button had to say, left of the two buttons; picking a tab clears it.
  local function clear() message:SetText("") end
  function self.say(text)
    message:SetText(kit.fit(text, message:GetWidth() or 10))
  end

  -------------------------------------------------------------------------------------------------------------
  -- The pages built here
  -------------------------------------------------------------------------------------------------------------

  local parts = { tabs = tabs, pages = pages, message = message, answer = answerButton, voting = votingButton }
  local LOOKS = { gold = { font = "gold" }, muted = { color = colors.muted }, warn = { color = colors.warn } }

  -- A one line label at x, y of the page, `width` wide, its text cut to fit: look is nil (plain), "gold", "muted" or "warn".
  local function line(page, text, x, y, width, look)
    local o = LOOKS[look] or {}
    local label = kit.label(page, text and kit.fit(text, width) or "", { font = o.font, color = o.color, width = width })
    label:SetPoint("TOPLEFT", x, -y)
    return label
  end

  -- The Raid Desk: three rows, each a heading, what is there now, and the button that opens its window; the night's row has a third
  -- line for the warning while a session is open.
  local function buildDesk(page, width)
    local rowHeight = header * 3 + gap * 2 + 2
    local textWidth = width - buttonWidth - gap * 2
    local y = pad
    local rows = {}
    local function row(key, title, buttonText)
      local entry = {}
      entry.head = line(page, title, pad, y, textWidth, "gold")
      entry.status = line(page, "", pad, y + header + 1, textWidth)
      entry.help = line(page, "", pad, y + header * 2 + 2, textWidth, "warn")
      entry.button = kit.button(page, buttonText, { width = buttonWidth, primary = true })
      entry.button:SetPoint("TOPLEFT", pad + width - buttonWidth, -(y + header - 2))
      local divider = page:CreateTexture(nil, "BORDER")
      divider:SetColorTexture(colors.line[1], colors.line[2], colors.line[3], 1)
      divider:SetSize(width, 1)
      divider:SetPoint("TOPLEFT", pad, -(y + rowHeight + gap))
      rows[key] = entry
      y = y + rowHeight + gap * 3
      return entry
    end
    local night = row("night", "IMPORT A NIGHT", "Import a night")
    local awards = row("awards", "EXPORT AWARDS", "Export awards")
    local drops = row("drops", "DROP LIST", "Drop list")
    night.button:SetScript("OnClick", kit.safe(function() ask("importNight") end))
    awards.button:SetScript("OnClick", kit.safe(function() ask("exportAwards") end))
    drops.button:SetScript("OnClick", kit.safe(function() ask("drops") end))
    parts.desk = rows
    painters.desk = function()
      local model = ask("deskModel") or {}
      night.status:SetText(kit.fit(MainWindow.nightLine(model), textWidth))
      night.help:SetText(model.sessionOpen and kit.fit("End the loot session before importing a night.", textWidth) or "")
      awards.status:SetText(kit.fit(MainWindow.awardsLine(model.awards), textWidth))
      drops.status:SetText(kit.fit(MainWindow.dropsLine(model.drops), textWidth))
    end
  end

  -- Priorities (ADDON-004 as proposed, the loot owner's decisions of 2026-11-30): the guild's loot priorities the addon has, read
  -- only, painted from core/PriorityView.rows. Top: the zone dropdown, Collapse all and Expand all, the two checkboxes and the
  -- headline. Left: a heading for each zone (with All zones) and each boss, each opening and closing with a click, and under them
  -- the items, each with its icon; hovering an item shows the game's tooltip of it. Right: the picked item (its icon and the same
  -- tooltip), its council note (when the player may see it) and its lines in order, the player's own on a lighter ground, each
  -- with its tag at the right end as the Raid Desk labels it (PriorityView.tag: RECEIVED, DONE in the muted color; TOP PICK or
  -- NEXT UP in gold, with the next line's number). The addon adds the date the copy gives after RECEIVED; the Raid Desk's list
  -- shows none.
  -- The zone, the closed headings and both checkboxes are kept in settings.priorities (PriorityView.prefs); while Only mine is on
  -- every heading starts open, and what is closed then lasts until it is turned off (PriorityView's collapse scope).
  local function buildPriorities(page, pageWidth, pageHeight)
    local View = ns.PriorityView
    if not View then return end -- (a /reload over 0.0.40: the tab does not show until the game restarts)
    local prefs = View.prefs(settings)
    local cs = { saved = prefs.collapsed, scope = "", during = {} }
    local view = View.rows(nil)
    local picked -- the id of the item on the right

    local zoneHeight, bossHeight, itemHeight = m.itemRow, m.row + 2, m.itemRow -- (an item's icon is as tall as its row)
    local leftWidth = roomy and 400 or 320
    local zoneWidth, allWidth = roomy and 230 or 190, roomy and 104 or 88
    local toolTop = pad
    local top = toolTop + m.button + gap * 2
    local listHeight = pageHeight - top - pad
    local rightX = pad + leftWidth + gap * 2
    local rightWidth = pageWidth - rightX - pad
    local titleSize = m.itemRow
    local titleWidth = rightWidth - titleSize - gap
    local noteLines = 3
    local linesTop = top + titleSize + 2 + noteLines * header + gap
    local rowWidth = leftWidth - m.bar - 2
    local indent, markerWidth = roomy and 14 or 10, roomy and 12 or 10
    -- (kit.fit counts the text font's characters: a zone's name is in the bigger title font, a boss's in capitals)
    local zoneFit, bossFit = roomy and 0.75 or 0.83, 0.85
    local numberWidth = 26
    local lineWidth = rightWidth - m.bar - 2
    local nameWidth = lineWidth - numberWidth - gap * 3
    local tagMax = math.floor(nameWidth / 2) -- (a tag never takes more than half the room of the name)

    -- The top: the zone dropdown, Collapse all, Expand all, the two checkboxes, and the headline at the right.
    local paint, paintRows, paintRight, items -- (below)
    local zoneDrop = kit.dropdown(page, { width = zoneWidth, popupWidth = zoneWidth + (roomy and 80 or 70), prefix = "Zone: ",
      pick = function(choice)
        prefs.zone = choice.id
        items.scrollTo(0)
        paint()
      end })
    zoneDrop.button:SetPoint("TOPLEFT", pad, -toolTop)
    local collapseButton = kit.button(page, "Collapse all", { width = allWidth })
    collapseButton:SetPoint("LEFT", zoneDrop.button, "RIGHT", gap * 2, 0)
    local expandButton = kit.button(page, "Expand all", { width = allWidth })
    expandButton:SetPoint("LEFT", collapseButton, "RIGHT", gap, 0)
    -- (a box's label as wide as its text, so the next control follows it)
    local function labelWidth(label, text)
      local ok, width = pcall(function() return label:GetStringWidth() end)
      if ok and type(width) == "number" and width > 0 then return math.ceil(width) + 2 end
      return math.ceil(#text * (roomy and 7.5 or 6.5))
    end
    local hideBox = kit.check(page, MainWindow.HIDE)
    hideBox:SetPoint("LEFT", expandButton, "RIGHT", gap * 4, 0)
    local hideWidth = labelWidth(hideBox.label, MainWindow.HIDE)
    hideBox.label:SetWidth(hideWidth)
    local mineBox = kit.check(page, MainWindow.MINE)
    mineBox:SetPoint("LEFT", hideBox.label, "RIGHT", gap * 3, 0)
    local mineWidth = labelWidth(mineBox.label, MainWindow.MINE)
    mineBox.label:SetWidth(mineWidth)
    local toolRight = pad + zoneWidth + gap * 2 + allWidth * 2 + gap + gap * 4 + m.check + 2 + hideWidth + gap * 3 + m.check + 2 + mineWidth
    local headlineWidth = math.max(40, pageWidth - pad - toolRight - gap * 4)
    local headline = kit.label(page, "", { color = colors.muted, width = headlineWidth, justify = "RIGHT" })
    headline:SetPoint("RIGHT", page, "TOPRIGHT", -pad, -(toolTop + math.floor(m.button / 2)))

    -- Left: the headings and items.
    items = kit.scrollList(page, leftWidth, listHeight)
    items.frame:SetPoint("TOPLEFT", pad, -top)
    kit.fill(items.frame, colors.panelAlt)
    local itemsEmpty = kit.label(items.content, "", { color = colors.muted, width = leftWidth - 20 })
    itemsEmpty:SetPoint("TOPLEFT", gap, -4)

    -- Right: the picked item's icon and name (hover: its tooltip), its council note, its lines.
    local titleIcon = page:CreateTexture(nil, "ARTWORK")
    titleIcon:SetSize(titleSize, titleSize)
    titleIcon:SetPoint("TOPLEFT", rightX, -top)
    titleIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92) -- (an icon file has a thin frame of its own)
    local title = kit.label(page, "", { font = "gold", width = titleWidth })
    title:SetPoint("LEFT", titleIcon, "RIGHT", gap, 0)
    local titleHit = CreateFrame("Frame", nil, page)
    titleHit:SetSize(rightWidth, titleSize)
    titleHit:SetPoint("TOPLEFT", rightX, -top)
    titleHit:EnableMouse(true)
    local note = kit.label(page, "", { color = colors.muted, width = rightWidth, wrap = true })
    note:SetPoint("TOPLEFT", rightX, -(top + titleSize + 2))
    note:SetMaxLines(noteLines)
    local lines = kit.scrollList(page, rightWidth, pageHeight - linesTop - pad)
    lines.frame:SetPoint("TOPLEFT", rightX, -linesTop)
    kit.fill(lines.frame, colors.panelAlt)
    local itemRows, lineRows = {}, {}
    parts.priorities = { headline = headline, zone = zoneDrop, collapse = collapseButton, expand = expandButton, hide = hideBox,
      mine = mineBox, items = items, itemsEmpty = itemsEmpty, titleIcon = titleIcon, title = title, titleHit = titleHit, note = note,
      lines = lines, itemRows = itemRows, lineRows = lineRows }

    -- An item's picture: the game's icon by its id, else the question mark. When the game has no picture for the id yet, it is
    -- asked for the item, and the list is painted again when GET_ITEM_INFO_RECEIVED says the item came.
    local waiting, asked = {}, {}
    local events = CreateFrame("Frame", nil, page)
    events:Hide() -- (a hidden frame still gets its events; it draws nothing)
    parts.priorities.events = events
    local listening = false
    local function listen(on)
      if on == listening then return end
      listening = on
      if on then events:RegisterEvent("GET_ITEM_INFO_RECEIVED") else events:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
    end
    local function iconOf(itemId)
      if type(itemId) ~= "number" then return MainWindow.QUESTION_MARK end
      local ok, icon = pcall(function() return C_Item.GetItemIconByID(itemId) end)
      if ok and icon then return icon end
      if ok then
        waiting[itemId] = true
        if not asked[itemId] then
          asked[itemId] = true
          pcall(function() C_Item.RequestLoadItemDataByID(itemId) end)
        end
        listen(true)
      end
      return MainWindow.QUESTION_MARK
    end
    events:SetScript("OnEvent", kit.safe(function(_, _, itemId)
      if not waiting[itemId] then return end
      waiting[itemId] = nil
      if next(waiting) == nil then listen(false) end
      if page:IsVisible() then
        paintRows()
        paintRight()
      end
    end))

    -- The tooltip of an item: the game's own when it knows the item (C_Item.GetItemInfoInstant), else the item's name.
    local function knownItem(itemId)
      if type(itemId) ~= "number" then return false end
      local ok, answer = pcall(function() return C_Item.GetItemInfoInstant(itemId) end)
      if not ok then return true end -- (no way to ask: try the item's link)
      return answer ~= nil
    end
    -- What the tooltip shows now, from the pointer on a line of the list (entry) or on the item on the right: { owner, entry,
    -- below, id, itemId, item }; nil when it is hidden. A repaint the player did not start (main.repaint) changes what is under a
    -- pointer that has not moved, without an OnEnter or OnLeave: followTip then shows the tooltip of what is there now.
    local tip
    local function showTip(owner, item, below, entry)
      tip = nil
      if not (item and GameTooltip) then return end
      tip = { owner = owner, entry = entry, below = below, id = item.id, itemId = item.itemId, item = item.item }
      if below then
        GameTooltip:SetOwner(owner, "ANCHOR_NONE")
        GameTooltip:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
      else
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT") -- (beside the list)
      end
      if knownItem(item.itemId) then
        GameTooltip:SetHyperlink("item:" .. string.format("%.0f", item.itemId))
      else
        GameTooltip:SetText((string.gsub(tostring(item.item), "|", "||")), colors.gold[1], colors.gold[2], colors.gold[3])
      end
      GameTooltip:Show()
    end
    local function hideTip()
      tip = nil
      if GameTooltip then GameTooltip:Hide() end
    end
    -- The tooltip under the pointer (on the line `entry`, or on the right when entry is nil) once that shows `item` (nil: no item).
    local function followTip(entry, item)
      if not tip or tip.entry ~= entry then return end
      if not item then
        hideTip()
      elseif item.id ~= tip.id or item.itemId ~= tip.itemId or item.item ~= tip.item then
        showTip(tip.owner, item, tip.below, entry)
      end
    end

    -- The item on the right: the one picked while it shows; else (nothing picked yet, or it went) the first item on screen, and
    -- only when every heading shown is closed the first item under them. (An item picked stays when its heading closes.)
    local function pickedItem()
      for _, item in ipairs(view.items or {}) do
        if item.id == picked then return item end
      end
      local first
      for _, row in ipairs(view.rows or {}) do
        if row.kind == "item" then
          first = row
          break
        end
      end
      first = first or (view.items or {})[1]
      picked = first and first.id or nil
      return first
    end

    local function clicked(entry)
      local row = entry.row
      if not row then return end
      if row.kind == "item" then
        picked = row.id
        paintRows()
        paintRight()
        return
      end
      cs = View.closingIn(cs, View.collapseScope(prefs.mine), { row.key }, not row.closed)
      prefs.collapsed = cs.saved
      paint()
    end

    -- One line of the list, for a heading or an item (the lines are made once and painted again).
    local function rowEntry(i)
      local entry = itemRows[i]
      if entry then return entry end
      entry = { frame = CreateFrame("Button", nil, items.content) }
      entry.frame:SetSize(rowWidth, itemHeight)
      entry.ground = kit.fill(entry.frame, colors.panel)
      entry.picked = kit.fill(entry.frame, colors.selected, "BORDER")
      entry.hover = kit.fill(entry.frame, colors.hover, "HIGHLIGHT")
      entry.marker = kit.label(entry.frame, "", { font = "gold", justify = "CENTER", width = markerWidth })
      entry.zoneTitle = kit.label(entry.frame, "", { font = "title", width = rowWidth })
      entry.bossTitle = kit.label(entry.frame, "", { font = "gold", width = rowWidth })
      entry.icon = entry.frame:CreateTexture(nil, "ARTWORK")
      entry.icon:SetSize(itemHeight, itemHeight)
      entry.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
      entry.label = kit.label(entry.frame, "", { width = rowWidth })
      entry.frame:SetScript("OnClick", kit.safe(function() clicked(entry) end))
      entry.frame:SetScript("OnEnter", kit.safe(function(owner)
        if entry.row and entry.row.kind == "item" then showTip(owner, entry.row, nil, entry) end
      end))
      entry.frame:SetScript("OnLeave", kit.safe(hideTip))
      itemRows[i] = entry
      return entry
    end

    local function place(region, x, width)
      region:ClearAllPoints()
      region:SetPoint("LEFT", x, 0)
      if width then region:SetWidth(width) end
    end

    local function setColor(region, color) region:SetTextColor(color[1], color[2], color[3]) end

    function paintRows()
      local item = pickedItem()
      local y, nth = 0, 0
      for i, row in ipairs(view.rows or {}) do
        local entry = rowEntry(i)
        entry.row = row
        local level = row.level or 0
        local height, ground
        if row.kind == "item" then
          height = itemHeight
          nth = nth + 1
          -- (the icon lines up with the name of the boss above)
          local iconX = gap + math.max(0, level - 1) * indent + markerWidth + 2
          local nameX = iconX + itemHeight + gap
          place(entry.icon, iconX)
          entry.icon:SetTexture(iconOf(row.itemId))
          place(entry.label, nameX, rowWidth - nameX - gap)
          -- (Raid Desk text: cut, and every "|" doubled so the game shows it as typed)
          entry.label:SetText(kit.fitAround("", row.item, "", rowWidth - nameX - gap))
          setColor(entry.label, row.mine and colors.good or colors.text)
          entry.picked:SetShown(item ~= nil and row.id == item.id)
          ground = nth % 2 == 1 and colors.panel or colors.panelAlt
        else
          nth = 0
          local zone = row.kind == "zone"
          height = zone and zoneHeight or bossHeight
          local x = gap + level * indent
          place(entry.marker, x)
          entry.marker:SetText(row.closed and "+" or "-")
          local label, other = entry.bossTitle, entry.zoneTitle
          if zone then label, other = entry.zoneTitle, entry.bossTitle end
          local textX = x + markerWidth + 2
          local width = rowWidth - textX - gap
          place(label, textX, width)
          -- (a boss in capitals, upper case first so that a "|n" typed stays as typed; the count of items shown after it)
          local text = zone and tostring(row.title) or string.upper(tostring(row.title))
          label:SetText(kit.fitAround("", text, "  " .. string.format("%.0f", row.count or 0),
            math.floor(width * (zone and zoneFit or bossFit))))
          other:SetText("")
          entry.picked:Hide()
          ground = zone and colors.line or colors.track
        end
        local isItem = row.kind == "item"
        entry.icon:SetShown(isItem)
        entry.label:SetShown(isItem)
        entry.marker:SetShown(not isItem)
        entry.zoneTitle:SetShown(row.kind == "zone")
        entry.bossTitle:SetShown(row.kind == "boss")
        entry.ground:SetColorTexture(ground[1], ground[2], ground[3], 1)
        entry.frame:ClearAllPoints()
        entry.frame:SetPoint("TOPLEFT", 0, -y)
        entry.frame:SetHeight(height)
        entry.frame:Show()
        y = y + height
      end
      for i = #(view.rows or {}) + 1, #itemRows do
        itemRows[i].frame:Hide()
        itemRows[i].row = nil
      end
      if tip and tip.entry then
        local row = tip.entry.row
        followTip(tip.entry, row and row.kind == "item" and row or nil)
      end
      items.setContentHeight(y)
      local why = view.empty and MainWindow.EMPTY_WHY[view.empty] or ""
      itemsEmpty:SetText(kit.fit(why, leftWidth - 20))
    end

    function paintRight()
      local item = pickedItem()
      titleIcon:SetShown(item ~= nil)
      if item then titleIcon:SetTexture(iconOf(item.itemId)) end
      title:SetText(item and kit.fitAround("", item.item, "", titleWidth) or "")
      note:SetText(item and item.note and (string.gsub(item.note, "|", "||")) or "")
      local lineCount = item and #item.lines or 0
      for i = 1, lineCount do
        local row, entry = item.lines[i], lineRows[i]
        if not entry then
          entry = { frame = CreateFrame("Frame", nil, lines.content) }
          entry.frame:SetSize(lineWidth, m.row)
          entry.frame:SetPoint("TOPLEFT", 0, -(i - 1) * m.row)
          entry.ground = kit.fill(entry.frame, colors.panel)
          entry.number = kit.label(entry.frame, "", { width = numberWidth, justify = "RIGHT", color = colors.muted })
          entry.number:SetPoint("LEFT", 0, 0)
          entry.name = kit.label(entry.frame, "", { width = nameWidth })
          entry.name:SetPoint("LEFT", entry.number, "RIGHT", gap, 0)
          entry.tag = kit.label(entry.frame, "", { width = tagMax, justify = "RIGHT" })
          entry.tag:SetPoint("RIGHT", entry.frame, "RIGHT", -gap, 0)
          lineRows[i] = entry
        end
        entry.frame:Show()
        entry.number:SetText(tostring(row.n))
        -- the next line's number in gold, as its tag
        setColor(entry.number, row.n == item.next and colors.gold or colors.muted)
        -- the tag at the right end, as wide as its text (measured at the widest a tag may be), and the name cut to the room left
        local tagWidth = 0
        if row.tag then
          entry.tag:SetWidth(tagMax)
          entry.tag:SetText(row.tag)
          tagWidth = math.min(tagMax, labelWidth(entry.tag, row.tag))
          entry.tag:SetWidth(tagWidth)
          setColor(entry.tag, row.tagKind == "next" and colors.gold or colors.muted)
        else
          entry.tag:SetText("")
        end
        entry.tag:SetShown(row.tag ~= nil)
        local width = row.tag and (nameWidth - tagWidth - gap) or nameWidth
        entry.name:SetWidth(width)
        entry.name:SetText(kit.fitAround("", row.text, "", width))
        local color = colors.text
        if row.kind == "note" or row.awarded or row.done then
          color = colors.muted
        elseif row.class then
          color = ns.UI.Kit.classColor(row.class)
        end
        setColor(entry.name, color)
        local ground = row.me and colors.selected or (i % 2 == 1 and colors.panel or colors.panelAlt)
        entry.ground:SetColorTexture(ground[1], ground[2], ground[3], 1)
      end
      for i = lineCount + 1, #lineRows do lineRows[i].frame:Hide() end
      lines.setContentHeight(lineCount * m.row)
      followTip(nil, item)
    end

    -- Ask for the list as the choices are now, and paint all of it. A change the player makes here closes the zone list; a repaint
    -- they did not start (`keepOpen`: main.repaint after a copy came by the sync or an award, or the tab picked) leaves it open, and
    -- zoneDrop.set paints it again with the zones of now.
    function paint(keepOpen)
      if not keepOpen then zoneDrop.close() end
      local scope = View.collapseScope(prefs.mine)
      cs = View.enteringScope(cs, scope)
      local model = ask("prioritiesModel", { zone = prefs.zone, mine = prefs.mine, hide = prefs.hide, collapsed = cs.saved,
        during = cs.during, openAll = scope ~= "" }) or {}
      view = type(model.view) == "table" and model.view or View.rows(nil)
      headline:SetText(kit.fit(tostring(model.headline or ""), headlineWidth))
      hideBox:SetChecked(prefs.hide == true)
      mineBox:SetChecked(prefs.mine == true)
      local choices = {}
      for _, zone in ipairs(view.zones or {}) do
        choices[#choices + 1] = { id = zone.id, text = zone.title, count = zone.id == nil and view.count or zone.count,
          current = zone.id == view.zone }
      end
      zoneDrop.set(choices)
      collapseButton:SetEnabled(not view.allClosed and #(view.collapseKeys or {}) > 0)
      expandButton:SetEnabled(not view.noneClosed)
      paintRows()
      paintRight()
    end

    collapseButton:SetScript("OnClick", kit.safe(function()
      cs = View.closingIn(cs, View.collapseScope(prefs.mine), view.collapseKeys or {}, true)
      prefs.collapsed = cs.saved
      paint()
    end))
    expandButton:SetScript("OnClick", kit.safe(function()
      cs = View.closingIn(cs, View.collapseScope(prefs.mine), view.expandKeys or {}, false)
      prefs.collapsed = cs.saved
      paint()
    end))
    hideBox:SetScript("OnClick", kit.safe(function()
      prefs.hide = hideBox:GetChecked() == true or nil
      items.scrollTo(0)
      paint()
    end))
    mineBox:SetScript("OnClick", kit.safe(function()
      prefs.mine = mineBox:GetChecked() == true or nil
      items.scrollTo(0)
      paint()
    end))
    titleHit:SetScript("OnEnter", kit.safe(function(owner) showTip(owner, pickedItem(), true) end))
    titleHit:SetScript("OnLeave", kit.safe(hideTip))
    page:HookScript("OnHide", function()
      zoneDrop.close()
      tip = nil -- (the game hides the tooltip of a frame that hides; the pointer is no longer on the tab)
    end)

    painters.priorities = function() paint(true) end
  end

  -- The council, beside the version list: the rank, the names in the group on it, why only the loot master votes.
  local function buildCouncil(page, pageWidth, pageHeight)
    local versions = docked.group
    local x = (versions and versions.width or 0) + gap * 2
    local width = math.min(pageWidth - x - pad, roomy and 600 or 500)
    local head = line(page, "COUNCIL", x, pad + 2, width, "gold")
    local rankLine = line(page, "", x, pad + header + gap + 2, width, "muted")
    local namesHead = line(page, "", x, pad + header * 2 + gap * 3, width, "muted")
    local listTop = pad + header * 3 + gap * 3
    local footTop = pageHeight - pad - header * 2 - gap
    local rowHeight = m.row
    local visible = math.max(1, math.floor((footTop - gap - listTop) / rowHeight))
    local list = kit.scrollList(page, width, visible * rowHeight)
    list.frame:SetPoint("TOPLEFT", x, -listTop)
    local why = line(page, "", x, footTop, width, "warn")
    local rows = {}
    local nameWidth = width - m.bar - 2 - gap * 2
    parts.council = { head = head, rank = rankLine, namesHead = namesHead, list = list, why = why, rows = rows }
    painters.group = function()
      local model = ask("councilModel") or {}
      local heading, rankText, whyText = MainWindow.councilLines(model)
      rankLine:SetText(kit.fit(rankText, width))
      namesHead:SetText(kit.fit(heading, width))
      why:SetText(whyText and kit.fit(whyText, width) or "")
      local names = model.names or {}
      for i, name in ipairs(names) do
        local entry = rows[i]
        if not entry then
          entry = { frame = CreateFrame("Frame", nil, list.content) }
          entry.frame:SetSize(width - m.bar - 2, rowHeight)
          entry.frame:SetPoint("TOPLEFT", 0, -(i - 1) * rowHeight)
          kit.fill(entry.frame, i % 2 == 1 and colors.panel or colors.panelAlt)
          entry.name = kit.label(entry.frame, "", { width = nameWidth })
          entry.name:SetPoint("LEFT", gap, 0)
          rows[i] = entry
        end
        entry.frame:Show()
        entry.name:SetText(kit.fit(tostring(name), nameWidth))
      end
      for i = #names + 1, #rows do rows[i].frame:Hide() end
      list.setContentHeight(#names * rowHeight)
    end
  end

  -- Settings: Quick Session Mode (the loot master's only), the minimap button, the key, the version and the typed commands. (The
  -- council rank is not a setting: it is fixed in the addon, and the Group tab shows it.)
  local function buildSettings(page, width)
    local resetWidth = 90
    local quickHead = line(page, "QUICK SESSION MODE", pad, pad, width, "gold")
    local quickState = line(page, "", pad, pad, width - resetWidth - gap * 2)
    local quickReset = kit.button(page, "Reset", { width = resetWidth })
    local quickText = kit.label(page, MainWindow.QUICK_TEXT, { color = colors.muted, width = width, wrap = true })
    local quickHeight = header + 2 + m.button + gap + header * 2 + gap * 4
    local below = {}
    local function at(region, y) below[#below + 1] = { region = region, y = y } end
    local y = 0
    at(line(page, "MINIMAP BUTTON", pad, y, width, "gold"), y)
    y = y + header + 2
    local minimapBox = kit.check(page, "Show the minimap button")
    minimapBox.label:SetWidth(width - m.check - 2)
    at(minimapBox, y)
    y = y + m.check + gap * 4
    at(line(page, "KEY", pad, y, width, "gold"), y)
    y = y + header + 2
    local keyLine = line(page, KEY_LINE, pad, y, width)
    at(keyLine, y)
    y = y + header + gap * 4
    at(line(page, "ABOUT", pad, y, width, "gold"), y)
    y = y + header + 2
    local versionLine = line(page, "", pad, y, width)
    at(versionLine, y)
    y = y + header + 2
    local helpLine = line(page, HELP_LINE, pad, y, width, "muted")
    at(helpLine, y)
    parts.settings = { minimap = minimapBox, key = keyLine, version = versionLine, help = helpLine, quickHead = quickHead,
      quickState = quickState, quickReset = quickReset, quickText = quickText }

    -- (the sections below Quick Session Mode move up when it does not show)
    local function place(quickShown)
      local top = pad + (quickShown and quickHeight or 0)
      for _, entry in ipairs(below) do
        entry.region:ClearAllPoints()
        entry.region:SetPoint("TOPLEFT", pad, -(top + entry.y))
      end
      quickReset:ClearAllPoints()
      quickReset:SetPoint("TOPLEFT", pad + width - resetWidth, -(pad + header + 2))
      quickState:ClearAllPoints()
      quickState:SetPoint("TOPLEFT", pad, -(pad + header + 2 + math.floor((m.button - header) / 2)))
      quickText:ClearAllPoints()
      quickText:SetPoint("TOPLEFT", pad, -(pad + header + 2 + m.button + gap))
      for _, region in ipairs({ quickHead, quickState, quickReset, quickText }) do region:SetShown(quickShown) end
    end

    painters.settings = function()
      local model = ask("settingsModel") or {}
      minimapBox:SetChecked(model.minimapShown ~= false)
      versionLine:SetText(kit.fit("Intrepid Manager " .. tostring(model.version or "?") .. ".", width))
      local quick = model.quick
      place(quick ~= nil)
      if quick then
        quickState:SetText(kit.fit(MainWindow.quickLine(quick), width - resetWidth - gap * 2))
        if quick.on then quickReset:Enable() else quickReset:Disable() end
      end
    end
    minimapBox:SetScript("OnClick", kit.safe(function()
      ask("minimap", minimapBox:GetChecked() == true)
    end))
    quickReset:SetScript("OnClick", kit.safe(function()
      ask("quickReset")
      if painters.settings then painters.settings() end
    end))
    place(false)
  end

  -------------------------------------------------------------------------------------------------------------
  -- Tabs, size, opening
  -------------------------------------------------------------------------------------------------------------

  -- What kit.window needs to build a window in the page of tab `id` (spec.dock).
  function self.dock(id)
    local page = pages[id]
    return {
      page = page,
      show = function() self.open(id, true) end,
      hide = function() self.hide() end,
      isShown = function() return frame:IsShown() and current == id end,
      attach = function(dockedFrame, width, height) docked[id] = { frame = dockedFrame, width = width, height = height } end,
    }
  end

  -- Every docked window is in: the window takes the size of the largest page, and the pages of its own are built. (open does it the
  -- first time when nobody did.)
  function self.ready()
    if built then return end
    built = true
    local pageWidth, pageHeight = minWidth, minHeight
    for _, entry in pairs(docked) do
      pageWidth = math.max(pageWidth, entry.width)
      pageHeight = math.max(pageHeight, entry.height)
    end
    for _, page in pairs(pages) do page:SetSize(pageWidth, pageHeight) end
    for _, entry in pairs(docked) do entry.frame:Hide() end -- (shown with their page, see select)
    frame:SetSize(pageWidth + 10, topHeight + pageHeight + barHeight + 28)
    message:SetWidth(math.max(10, pageWidth - pad * 2 - #MainWindow.TABS * (tabWidth + 2) - buttonWidth * 2 - gap * 4))
    local contentWidth = math.min(pageWidth - pad * 2, roomy and 960 or 800)
    buildDesk(pages.desk, contentWidth)
    buildPriorities(pages.priorities, pageWidth, pageHeight)
    buildCouncil(pages.group, pageWidth, pageHeight)
    buildSettings(pages.settings, contentWidth)
    self.metrics = { width = pageWidth + 10, height = topHeight + pageHeight + barHeight + 28, pageWidth = pageWidth,
      pageHeight = pageHeight, top = topHeight, bar = barHeight }
  end

  -- Pick tab `id`: its page shows, its tab turns gold, the choice is kept, and the page is painted with the data of now (a docked
  -- window by its refresh callback, unless `quiet`: it opened itself and has just painted itself).
  function select(id, quiet)
    layoutTabs()
    if not byId[id] then id = "session" end
    if shown[id] then
      current = id
      settings.mainTab = id
      fallback = false
    else
      id = current -- (layoutTabs put a tab that shows there; the one kept in settings.mainTab stays)
    end
    for _, tab in ipairs(tabs) do paintTab(tab) end
    for key, page in pairs(pages) do page:SetShown(key == id) end
    -- a docked window shows with its page, so its OnShow (the panel's second by second repaint) runs when the page comes into view
    for key, entry in pairs(docked) do entry.frame:SetShown(key == id) end
    clear()
    if painters[id] then painters[id]() end
    if not quiet and callbacks.refresh and callbacks.refresh[id] then
      local ok, err = pcall(callbacks.refresh[id])
      if not ok then report(err) end
    end
  end
  function self.select(id)
    self.ready()
    select(id)
  end

  -- Open the window (or bring it to the front: it never closes it) on tab `id`, or on the tab picked last.
  function self.open(id, quiet)
    self.ready()
    window.show()
    frame:Raise()
    select(id or current, quiet)
  end

  -- Ask the audience again: the tabs follow, and when the tab on screen went, the window moves to the first tab that shows.
  function self.refreshTabs()
    if not built then return end
    local before = current
    layoutTabs()
    if window.isShown() and current ~= before then
      local wasFallback, kept = fallback, settings.mainTab
      select(current)
      if wasFallback then fallback, settings.mainTab = true, kept end -- (a tab standing in was not picked: settings.mainTab stays)
    else
      clear()
    end
  end

  function self.hide() window.hide() end
  function self.isShown() return window.isShown() end
  function self.toggle()
    if window.isShown() then window.hide() else self.open() end
  end
  function self.current() return current end
  function self.shownTabs()
    local list = {}
    for _, tab in ipairs(tabs) do
      if tab.button:IsShown() then list[#list + 1] = tab.id end
    end
    return list
  end

  -- Paint again the page of the tab on screen, when it is one built here (the Raid Desk after an import or an award, for example).
  function self.repaint()
    if window.isShown() and painters[current] then painters[current]() end
  end

  answerButton:SetScript("OnClick", kit.safe(function()
    local why = ask("answers")
    if type(why) == "string" and why ~= "" then self.say(why) else clear() end
  end))
  votingButton:SetScript("OnClick", kit.safe(function()
    local why = ask("voting")
    if type(why) == "string" and why ~= "" then self.say(why) else clear() end
  end))

  -- closed, the docked windows are hidden too (their OnHide stops their repaints; they show again with their page)
  frame:SetScript("OnHide", function()
    for _, entry in pairs(docked) do entry.frame:Hide() end
  end)

  for _, tab in ipairs(tabs) do paintTab(tab) end
  pages[current]:Show()
  window.hide()

  self.window, self.frame, self.parts = window, frame, parts
  return self
end
