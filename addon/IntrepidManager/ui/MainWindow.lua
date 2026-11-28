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
--   prioritiesModel() the Priorities tab: { headline = "Copied 2 hours ago: 87 priorities." (core/PriorityView.headline),
--                     view = core/PriorityView.build's answer }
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
-- options: settings (where the tab picked is kept: IntrepidManagerDB.settings), name (the global name, for Escape and the saved
-- position; default IntrepidManagerMain).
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

  -- Priorities (ADDON-004 as proposed): the guild's loot priorities the addon has, read only. Left: the items under their encounter;
  -- right: the picked item, its council note (when the player may see it) and its lines in order, the player's own on a lighter
  -- ground. "Only mine" keeps the items the player is on and has not received.
  local function buildPriorities(page, pageWidth, pageHeight)
    local rowHeight = m.row
    local leftWidth = roomy and 380 or 300
    local boxWidth = 110
    local top = pad + header + gap
    local listHeight = pageHeight - top - pad
    local rightX = pad + leftWidth + gap * 2
    local rightWidth = pageWidth - rightX - pad
    local noteLines = 3
    local linesTop = top + header + 2 + noteLines * header + gap
    local headline = line(page, "", pad, pad, pageWidth - pad * 2 - boxWidth - gap, "muted")
    local mineBox = kit.check(page, "Only mine")
    mineBox:SetPoint("TOPLEFT", pageWidth - pad - boxWidth, -(pad - math.floor((m.check - header) / 2)))
    local items = kit.scrollList(page, leftWidth, listHeight)
    items.frame:SetPoint("TOPLEFT", pad, -top)
    kit.fill(items.frame, colors.panelAlt)
    local itemsEmpty = kit.label(items.content, "", { color = colors.muted, width = leftWidth - 20 })
    itemsEmpty:SetPoint("TOPLEFT", gap, -4)
    local title = line(page, "", rightX, top, rightWidth, "gold")
    local note = kit.label(page, "", { color = colors.muted, width = rightWidth, wrap = true })
    note:SetPoint("TOPLEFT", rightX, -(top + header + 2))
    note:SetMaxLines(noteLines)
    local lines = kit.scrollList(page, rightWidth, pageHeight - linesTop - pad)
    lines.frame:SetPoint("TOPLEFT", rightX, -linesTop)
    kit.fill(lines.frame, colors.panelAlt)
    local itemRows, lineRows = {}, {}
    local textWidth = leftWidth - m.bar - 2 - gap * 2
    local numberWidth = 26
    local nameWidth = rightWidth - m.bar - 2 - numberWidth - gap * 3
    local mineOnly, picked = false, nil
    local view = { groups = {} }
    parts.priorities = { headline = headline, mine = mineBox, items = items, itemsEmpty = itemsEmpty, title = title, note = note,
      lines = lines, itemRows = itemRows, lineRows = lineRows }

    local paintLines -- (below)

    local function itemRow(i)
      local entry = itemRows[i]
      if entry then return entry end
      entry = { frame = CreateFrame("Button", nil, items.content) }
      entry.frame:SetSize(leftWidth - m.bar - 2, rowHeight)
      entry.frame:SetPoint("TOPLEFT", 0, -(i - 1) * rowHeight)
      entry.ground = kit.fill(entry.frame, colors.panel)
      entry.picked = kit.fill(entry.frame, colors.selected, "ARTWORK")
      entry.hover = kit.fill(entry.frame, colors.hover, "HIGHLIGHT")
      entry.label = kit.label(entry.frame, "", { width = textWidth })
      entry.label:SetPoint("LEFT", gap, 0)
      entry.heading = kit.label(entry.frame, "", { font = "gold", width = textWidth })
      entry.heading:SetPoint("LEFT", gap, 0)
      entry.frame:SetScript("OnClick", kit.safe(function()
        if entry.item then
          picked = entry.item.id
          paintLines()
        end
      end))
      itemRows[i] = entry
      return entry
    end

    local function lineRow(i)
      local entry = lineRows[i]
      if entry then return entry end
      entry = { frame = CreateFrame("Frame", nil, lines.content) }
      entry.frame:SetSize(rightWidth - m.bar - 2, rowHeight)
      entry.frame:SetPoint("TOPLEFT", 0, -(i - 1) * rowHeight)
      entry.ground = kit.fill(entry.frame, colors.panel)
      entry.number = kit.label(entry.frame, "", { width = numberWidth, justify = "RIGHT", color = colors.muted })
      entry.number:SetPoint("LEFT", 0, 0)
      entry.name = kit.label(entry.frame, "", { width = nameWidth })
      entry.name:SetPoint("LEFT", entry.number, "RIGHT", gap, 0)
      lineRows[i] = entry
      return entry
    end

    -- The items that show (every one, or only the player's), as rows: a heading for each encounter, then its items.
    local function shownRows()
      local rows = {}
      for _, group in ipairs(view.groups or {}) do
        local first = true
        for _, item in ipairs(group.items) do
          if not mineOnly or item.mine then
            if first then
              rows[#rows + 1] = { heading = group.title }
              first = false
            end
            rows[#rows + 1] = { item = item }
          end
        end
      end
      return rows
    end

    local function pickedItem(rows)
      local firstItem
      for _, row in ipairs(rows) do
        if row.item then
          if row.item.id == picked then return row.item end
          firstItem = firstItem or row.item
        end
      end
      picked = firstItem and firstItem.id or nil
      return firstItem
    end

    function paintLines()
      local rows = shownRows()
      local item = pickedItem(rows)
      for i, row in ipairs(rows) do
        local entry = itemRow(i)
        entry.frame:Show()
        entry.item = row.item
        if row.heading then
          -- (Raid Desk text: cut, and every "|" doubled so the game shows it as typed; upper case first, so "|n" stays as typed)
          entry.heading:SetText(kit.fitAround("", string.upper(row.heading), "", textWidth))
          entry.heading:Show()
          entry.label:SetText("")
          entry.picked:Hide()
          entry.frame:EnableMouse(false)
        else
          entry.heading:Hide()
          entry.label:SetText(kit.fitAround("", row.item.item, "", textWidth))
          local color = row.item.mine and colors.good or colors.text
          entry.label:SetTextColor(color[1], color[2], color[3])
          entry.picked:SetShown(item ~= nil and row.item.id == item.id)
          entry.frame:EnableMouse(true)
        end
        local ground = i % 2 == 1 and colors.panel or colors.panelAlt
        entry.ground:SetColorTexture(ground[1], ground[2], ground[3], 1)
      end
      for i = #rows + 1, #itemRows do
        itemRows[i].frame:Hide()
        itemRows[i].item = nil
      end
      items.setContentHeight(#rows * rowHeight)
      local any = (view.count or 0) > 0
      itemsEmpty:SetText(#rows == 0 and any and mineOnly and "You are on none of these lists." or "")

      title:SetText(item and kit.fitAround("", item.item, "", rightWidth) or "")
      note:SetText(item and item.note and (string.gsub(item.note, "|", "||")) or "")
      local lineCount = item and #item.lines or 0
      for i = 1, lineCount do
        local row, entry = item.lines[i], lineRow(i)
        entry.frame:Show()
        entry.number:SetText(tostring(row.n))
        -- the next line in gold, as the Raid Desk's TOP PICK or NEXT UP
        local numberColor = row.n == item.next and colors.gold or colors.muted
        entry.number:SetTextColor(numberColor[1], numberColor[2], numberColor[3])
        local after = ""
        if row.awarded then after = " (received)" elseif row.done then after = " (done)" end
        entry.name:SetText(kit.fitAround("", row.text, after, nameWidth))
        local color = colors.text
        if row.kind == "note" or row.awarded or row.done then
          color = colors.muted
        elseif row.class then
          color = ns.UI.Kit.classColor(row.class)
        end
        entry.name:SetTextColor(color[1], color[2], color[3])
        local ground = row.me and colors.selected or (i % 2 == 1 and colors.panel or colors.panelAlt)
        entry.ground:SetColorTexture(ground[1], ground[2], ground[3], 1)
      end
      for i = lineCount + 1, #lineRows do lineRows[i].frame:Hide() end
      lines.setContentHeight(lineCount * rowHeight)
    end

    mineBox:SetScript("OnClick", kit.safe(function()
      mineOnly = mineBox:GetChecked() == true
      items.scrollTo(0)
      paintLines()
    end))

    painters.priorities = function()
      local model = ask("prioritiesModel") or {}
      view = type(model.view) == "table" and model.view or { groups = {} }
      headline:SetText(kit.fit(tostring(model.headline or ""), pageWidth - pad * 2 - boxWidth - gap))
      paintLines()
    end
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
