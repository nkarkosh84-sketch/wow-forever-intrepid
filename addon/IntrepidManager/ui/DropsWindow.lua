-- Intrepid Manager: the drops window (/im drops, and Drop list in the Raid Desk tab). Frames only: it shows the drops string it was
-- given and calls the callbacks it was given; the engine decides what the string holds (core/Drops.lua builds it from the drop log
-- and DungeonJournal's lists).
--
-- The loot master copies the string (the box takes the keyboard and selects everything when it is clicked, or Select all does it; the
-- box cannot be edited) for the Raid Desk's drop list import. The window says what the string holds, and a box adds DungeonJournal's
-- lists to the drop log's zones when the player has that addon.
--
-- The DungeonJournal picker, a section under the sentence, shows only when the view-model has `picker` (the engine gives it to the
-- loot master's tools, with DungeonJournal loaded): a box for the drop log's zones (cleared, the string holds only the dungeons
-- ticked), then every dungeon of the journal on a line of its own, in the order given (A to Z), with a box, its name, its bosses and
-- items, and "incomplete" when the journal says its list is. A click on the line or its box ticks or clears the dungeon. The list
-- scrolls when it is longer than its frame; opening the window shows the first dungeon ticked. Without `picker` the section is not
-- there and the window is as short as it was before the picker.
--
-- The view-model (read only; the engine builds it):
--   vm = {
--     text        = "IM1:drops:j:...",   -- the drops string, or nil or "" when there is nothing to export
--     zones       = 2,                   -- how many of the drop log's zones it holds
--     dungeons    = 1,                   -- how many dungeons from DungeonJournal alone it holds (ticked in the picker)
--     sources = 9, seen = 21,            -- how many creatures, and items seen in the game
--     journal     = 40,                  -- item ids from DungeonJournal
--     scope       = "seen in the last 7 days",  -- which of the drop log's zones (for the sentence and the drop log's box)
--     logZones    = true,                -- the drop log's zones are in the string (false after /im drops dj, or the box cleared)
--     journalAvailable = true,           -- DungeonJournal is installed: "Add DungeonJournal's lists" can be ticked (with logZones)
--     includeJournal   = false,          -- the box "Add DungeonJournal's lists" is ticked
--     picker      = { { name = "Ember Vault", bosses = 4, items = 31, partial = true?, ticked = true? }, ... },  -- or nil: no picker
--   }
--
-- The callbacks (each in pcall; the engine answers the first three with update() and the view-model built again):
--   journal(on)         the box "Add DungeonJournal's lists" was ticked or cleared
--   logZones(on)        the drop log's box was ticked or cleared
--   dungeon(name, on)   a dungeon of the picker was ticked or cleared (its name as the picker's line has it)
--   done()              Done was pressed (the window has closed itself)
--
-- DropsWindow.summary(vm) is the sentence about the string, DropsWindow.counts(line) a picker line's bosses and items, and
-- DropsWindow.logLabel(vm) the drop log's box, for the tests and the pictures.

local _, ns = ...

local DropsWindow = {}
ns.UI = ns.UI or {}
ns.UI.DropsWindow = DropsWindow

local NAME = "IntrepidManagerDrops"
local EMPTY = "Nothing to export yet."
local VISIBLE = 8 -- picker lines in view; more scroll
local INCOMPLETE = "incomplete"

local function number(n)
  return string.format("%.0f", n or 0)
end

local function plural(n, one, many)
  return number(n) .. " " .. (n == 1 and one or many)
end

-- The sentence about what the string holds, and whether there is anything: "2 zones seen in the last 7 days and 1 dungeon from
-- DungeonJournal: 12 creatures, 21 items seen in the game, plus 40 from DungeonJournal."
function DropsWindow.summary(vm)
  local zones, dungeons = vm.zones or 0, vm.dungeons or 0
  if not vm.text or vm.text == "" or zones + dungeons == 0 then return EMPTY, false end
  local what = {}
  if zones > 0 then what[#what + 1] = plural(zones, "zone", "zones") .. (vm.scope and (" " .. vm.scope) or "") end
  if dungeons > 0 then what[#what + 1] = plural(dungeons, "dungeon", "dungeons") .. " from DungeonJournal" end
  local parts = { plural(vm.sources or 0, "creature", "creatures") }
  if (vm.seen or 0) > 0 then parts[#parts + 1] = plural(vm.seen, "item", "items") .. " seen in the game" end
  local sentence = table.concat(what, " and ") .. ": " .. table.concat(parts, ", ")
  if (vm.journal or 0) > 0 then sentence = sentence .. ", plus " .. number(vm.journal) .. " from DungeonJournal" end
  return sentence .. ".", true
end

-- A picker line's counts: "4 bosses, 31 items", "1 boss, 1 item".
function DropsWindow.counts(line)
  return plural(line.bosses or 0, "boss", "bosses") .. ", " .. plural(line.items or 0, "item", "items")
end

-- The drop log's box: "The drop log's zones seen in the last 7 days".
function DropsWindow.logLabel(vm)
  return "The drop log's zones " .. (vm.scope or "seen in the last 7 days")
end

function DropsWindow.new(kit, callbacks)
  callbacks = callbacks or {}
  local m, colors = kit.m, kit.colors
  local self = {}

  local function call(name, ...)
    local callback = callbacks[name]
    if callback then return callback(...) end
  end

  -- the numbers everything else is placed by
  local pad, gap, header = m.pad, m.gap, m.header
  local width = m.windowWidth - 120
  local inner = width - 10 - pad * 2
  local boxHeight = m.row * 8
  local summaryTop = pad
  local pickerTop = summaryTop + 2 * header + gap -- the picker section when it shows, else the string's heading
  -- in the picker section, from its top: the drop log's box, the journal's heading, then its list in a frame
  local rowHeight = m.row
  local listHeight = rowHeight * VISIBLE
  local listHeadTop = m.check + gap
  local listTop = listHeadTop + header + 1
  local pickerHeight = listTop + listHeight + 1 + gap
  local rowWidth = inner - m.bar - 2
  local countsWidth = m.name == "roomy" and 170 or 136
  local markWidth = m.name == "roomy" and 86 or 68
  local nameWidth = rowWidth - 2 - m.check - 2 - countsWidth - markWidth - gap * 3
  local logWidth = inner - m.check - 2
  -- the string's heading with the picker or without it; the box and the buttons follow it
  local function headTopFor(picker) return pickerTop + (picker and pickerHeight or 0) end
  local function buttonsTopFor(picker) return headTopFor(picker) + header + boxHeight + gap * 2 end
  local function heightFor(picker) return buttonsTopFor(picker) + m.button + pad + 28 end

  local window = kit.window({ name = NAME, title = "Intrepid Manager - Export drops", width = width, height = heightFor(false) })
  local body = window.body

  local summary = kit.label(body, "", { wrap = true, width = inner })
  summary:SetPoint("TOPLEFT", pad, -summaryTop)

  -- the DungeonJournal picker
  local section = CreateFrame("Frame", nil, body)
  section:SetSize(width - 10, pickerHeight)
  section:SetPoint("TOPLEFT", 0, -pickerTop)
  local logBox = kit.check(section, "")
  logBox:SetPoint("TOPLEFT", pad, 0)
  logBox.label:SetWidth(logWidth)
  local listHead = kit.label(section, "DUNGEONJOURNAL", { font = "gold" })
  listHead:SetPoint("TOPLEFT", pad, -listHeadTop)
  local well = kit.well(section, pad, listTop, inner, listHeight)
  local list = kit.scrollList(section, inner, listHeight)
  list.frame:SetPoint("TOPLEFT", pad, -listTop)

  local heading = kit.label(body, "DROPS STRING", { font = "gold" })
  local count = kit.label(body, "", { width = 160, justify = "RIGHT", color = colors.muted })

  local area = kit.textArea(body, inner, boxHeight)
  local scroll, edit = area.scroll, area.edit

  local journal = kit.check(body, "Add DungeonJournal's lists")
  local doneButton = kit.button(body, "Done", { primary = true, width = 70 })
  local selectButton = kit.button(body, "Select all", { width = 90 })
  selectButton:SetPoint("TOPRIGHT", doneButton, "TOPLEFT", -gap, 0)

  -- Everything under the picker moves down when it shows, and the window grows.
  local function place(picker)
    local headTop, buttonsTop = headTopFor(picker), buttonsTopFor(picker)
    heading:ClearAllPoints()
    heading:SetPoint("TOPLEFT", pad, -headTop)
    count:ClearAllPoints()
    count:SetPoint("TOPRIGHT", -pad, -headTop)
    area.region:ClearAllPoints()
    area.region:SetPoint("TOPLEFT", pad, -(headTop + header))
    journal:ClearAllPoints()
    journal:SetPoint("TOPLEFT", pad, -buttonsTop)
    doneButton:ClearAllPoints()
    doneButton:SetPoint("TOPRIGHT", -pad, -buttonsTop)
    window.frame:SetHeight(heightFor(picker))
  end

  local shown = "" -- the string in the box: the box is read only, whatever is typed is put back

  local function selectAll()
    edit:SetFocus()
    edit:HighlightText()
  end

  edit:SetScript("OnTextChanged", kit.safe(function(_, userInput)
    if userInput and edit:GetText() ~= shown then
      edit:SetText(shown)
      edit:HighlightText()
    end
  end))
  edit:SetScript("OnEditFocusGained", kit.safe(function() edit:HighlightText() end))
  area.scroll:SetScript("OnMouseDown", kit.safe(selectAll))
  selectButton:SetScript("OnClick", kit.safe(selectAll))
  doneButton:SetScript("OnClick", kit.safe(function()
    window.hide()
    call("done")
  end))
  journal:SetScript("OnClick", kit.safe(function(box) call("journal", box:GetChecked() == true) end))
  logBox:SetScript("OnClick", kit.safe(function(box) call("logZones", box:GetChecked() == true) end))

  -- The picker's lines: a box, the name, the counts and the incomplete mark. A click on the line ticks or clears its box.
  local rows, lines = {}, {}

  local function makeRow(index)
    local row = {}
    local frame = CreateFrame("Button", nil, list.content)
    frame:SetSize(rowWidth, rowHeight)
    frame:SetPoint("TOPLEFT", 0, -(index - 1) * rowHeight)
    kit.fill(frame, index % 2 == 1 and colors.panel or colors.panelAlt)
    row.box = kit.check(frame, "")
    row.box:SetPoint("LEFT", 2, 0)
    row.name = row.box.label
    row.name:SetWidth(nameWidth)
    row.mark = kit.label(frame, "", { width = markWidth, justify = "RIGHT", color = colors.warn })
    row.mark:SetPoint("RIGHT", -gap, 0)
    row.counts = kit.label(frame, "", { width = countsWidth, justify = "RIGHT", color = colors.muted })
    row.counts:SetPoint("RIGHT", row.mark, "LEFT", -gap, 0)
    local function tell()
      if row.data then call("dungeon", row.data.name, row.box:GetChecked() == true) end
    end
    row.box:SetScript("OnClick", kit.safe(tell))
    frame:SetScript("OnClick", kit.safe(function()
      if not row.data then return end
      row.box:SetChecked(not row.box:GetChecked())
      tell()
    end))
    row.frame = frame
    rows[index] = row
    return row
  end

  local function paintRow(row, line)
    row.data = line
    row.frame:Show()
    row.box:SetChecked(line.ticked == true)
    row.name:SetText(kit.fitAround("", line.name, "", nameWidth))
    row.counts:SetText(DropsWindow.counts(line))
    row.mark:SetText(line.partial and INCOMPLETE or "")
  end

  function self.update(vm)
    vm = vm or {}
    local sentence, any = DropsWindow.summary(vm)
    summary:SetText(sentence)
    local color = any and colors.good or colors.muted
    summary:SetTextColor(color[1], color[2], color[3])
    shown = any and vm.text or ""
    edit:SetText(shown)
    scroll:SetVerticalScroll(0)
    count:SetText(shown ~= "" and kit.characters(#shown) or "")
    local logOn = vm.logZones ~= false
    journal:SetChecked(vm.includeJournal == true)
    if vm.journalAvailable and logOn then journal:Enable() else journal:Disable() end
    if any then selectButton:Enable() else selectButton:Disable() end

    local picker = type(vm.picker) == "table" and vm.picker or nil
    place(picker ~= nil)
    section:SetShown(picker ~= nil)
    logBox:SetChecked(logOn)
    logBox.label:SetText(kit.fit(DropsWindow.logLabel(vm), logWidth))
    lines = picker or {}
    for i, line in ipairs(lines) do paintRow(rows[i] or makeRow(i), line) end
    for i = #lines + 1, #rows do
      rows[i].data = nil
      rows[i].frame:Hide()
    end
    list.setContentHeight(#lines * rowHeight)
  end

  -- Show the window with this view-model; the string is ready to copy, and the picker shows its first dungeon ticked.
  function self.open(vm)
    self.update(vm)
    list.scrollTo(0)
    for i, line in ipairs(lines) do
      if line.ticked then
        list.reveal((i - 1) * rowHeight, rowHeight)
        break
      end
    end
    window.show()
  end

  function self.show() window.show() end
  function self.hide() window.hide() end
  function self.toggle() window.toggle() end
  function self.isShown() return window.isShown() end
  self.window = window
  self.parts = {
    summary = summary, heading = heading, count = count, region = area.region, scroll = scroll, edit = edit,
    journal = journal, selectButton = selectButton, doneButton = doneButton,
    section = section, logBox = logBox, listHead = listHead, well = well, list = list, rows = rows,
  }
  self.metrics = { rowHeight = rowHeight, visible = VISIBLE, heightFor = heightFor, nameWidth = nameWidth }

  self.update({})
  window.frame:Hide()
  return self
end
