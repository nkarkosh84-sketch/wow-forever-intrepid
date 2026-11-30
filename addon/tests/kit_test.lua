-- The widget kit (IntrepidManager/ui/Kit.lua) on the strict stand-in widgets. Invented names only.

local UI = dofile("tests/support/strict_ui.lua")
local StockTemplates = dofile("tests/support/stock_templates.lua")
local Layout = dofile("tests/support/layout.lua")

-- A game with the stock templates, the kit loaded and a kit made.
local function setup(options, known, stock)
  local game = UI.new({ known = known })
  if stock ~= false then StockTemplates.install(game) end
  local ns = {}
  game.load("IntrepidManager/ui/Kit.lua", ns)
  return game, ns.UI.Kit.new(options), ns.UI.Kit
end

local function near(actual, expected)
  if math.abs(actual - expected) > 0.001 then error("expected " .. expected .. ", got " .. tostring(actual), 2) end
end

test("both densities have every size and only font objects the probe found", function()
  local game, _, Kit = setup()
  for name, m in pairs(Kit.DENSITIES) do
    for _, key in ipairs({ "row", "itemRow", "icon", "headIcon", "pad", "gap", "button", "input", "inputFont", "check", "header",
        "windowWidth", "windowHeight", "leftWidth", "bar", "banner", "colPos", "colName", "colRole", "colHere", "popupWidth" }) do
      is_true(type(m[key]) == "number")
    end
    for _, key in ipairs({ "text", "gold", "title" }) do
      is_true(game.known.present.fonts[m[key]] ~= nil)
    end
    eq(m.name, name)
  end
  is_true(Kit.DENSITIES.compact.row < Kit.DENSITIES.roomy.row)
  is_true(Kit.DENSITIES.compact.itemRow < Kit.DENSITIES.roomy.itemRow)
  is_true(Kit.DENSITIES.compact.windowWidth < Kit.DENSITIES.roomy.windowWidth)
end)

test("a name of a class gives its color in any capitalization, anything else the plain text color", function()
  local _, _, Kit = setup()
  deep_eq(Kit.classColor("Warrior"), Kit.CLASS_COLORS.warrior)
  deep_eq(Kit.classColor("WARRIOR"), Kit.CLASS_COLORS.warrior)
  deep_eq(Kit.classColor("Death Knight"), Kit.CLASS_COLORS.deathknight)
  deep_eq(Kit.classColor("DEATHKNIGHT"), Kit.CLASS_COLORS.deathknight)
  deep_eq(Kit.classColor("Gnome"), Kit.COLORS.text)
  deep_eq(Kit.classColor(nil), Kit.COLORS.text)
  deep_eq(Kit.classColor(7), Kit.COLORS.text)
  eq(#Kit.CLASS_COLORS.mage, 3)
end)

test("an item quality gives its color, an unknown one the common color", function()
  local _, _, Kit = setup()
  deep_eq(Kit.qualityColor(4), { 0.64, 0.21, 0.93 })
  deep_eq(Kit.qualityColor(0), { 0.62, 0.62, 0.62 })
  deep_eq(Kit.qualityColor(9), Kit.QUALITY_COLORS[1])
  deep_eq(Kit.qualityColor(nil), Kit.QUALITY_COLORS[1])
end)

test("a color becomes the hex of a color escape", function()
  local _, _, Kit = setup()
  eq(Kit.hex({ 1, 0.5, 0 }), "ff8000")
  eq(Kit.hex({ 0, 0, 0 }), "000000")
  eq(Kit.hex({ 2, -1, 0.2 }), "ff0033")
  eq(Kit.colored({ 0.64, 0.21, 0.93 }, "Blade"), "|cffa336edBlade|r")
  eq(Kit.colored({ 1, 1, 1 }, 42), "|cffffffff42|r")
end)

test("a label is one line in the density's font, in the given color and justification", function()
  local game, kit = setup()
  local frame = game.env.CreateFrame("Frame")
  local label = kit.label(frame, "Jorren Ashvale", { width = 100, justify = "RIGHT", color = { 1, 0, 0 } })
  local mine = game.state(label)
  eq(mine.fontObject, "GameFontHighlightSmall")
  eq(mine.justifyH, "RIGHT")
  eq(mine.justifyV, "MIDDLE")
  eq(mine.wordWrap, false)
  eq(mine.width, 100)
  eq(mine.text, "Jorren Ashvale")
  deep_eq(mine.textColor, { 1, 0, 0 })
  local gold = kit.label(frame, nil, { font = "gold", wrap = true })
  eq(game.state(gold).fontObject, "GameFontNormalSmall")
  eq(game.state(gold).wordWrap, nil)
  eq(game.state(gold).text, nil)
  local _, roomy = setup({ density = "roomy" })
  local game2, kit2 = setup({ density = "roomy" })
  eq(game2.state(kit2.label(game2.env.CreateFrame("Frame"), "x", { font = "title" })).fontObject, "GameFontNormalLarge")
  is_true(roomy ~= nil)
end)

test("a button is a stock button as tall as the density says; the primary one is red", function()
  local game, kit = setup()
  local frame = game.env.CreateFrame("Frame")
  local primary = kit.button(frame, "Give", { primary = true, width = 64 })
  local plain = kit.button(frame, "Cancel")
  eq(game.state(primary).templates[1], "UIPanelButtonTemplate")
  eq(game.state(plain).templates[1], "UIPanelButtonGrayTemplate")
  deep_eq({ primary:GetSize() }, { 64, 20 })
  deep_eq({ plain:GetSize() }, { 80, 20 })
  eq(game.state(primary).text, "Give")
  local game2, kit2 = setup({ density = "roomy" })
  eq(game2.state(kit2.button(game2.env.CreateFrame("Frame"), "x")).height, 24)
end)

test("an edit box is one line, the density's font size, and Enter and Escape only leave it", function()
  local game, kit = setup()
  local box = kit.input(game.env.CreateFrame("Frame"), { width = 150, maxLetters = 40 })
  eq(game.state(box).kind, "EditBox")
  eq(game.state(box).templates[1], "InputBoxTemplate")
  deep_eq({ box:GetSize() }, { 150, 18 })
  eq(game.state(box).size, 11)
  eq(game.state(box).autoFocus, false)
  eq(game.state(box).maxLetters, 40)
  box:SetFocus()
  game.fire(box, "OnEnterPressed")
  eq(box:HasFocus(), false)
  box:SetFocus()
  game.fire(box, "OnEscapePressed")
  eq(box:HasFocus(), false)
end)

test("a check box has its label to the right", function()
  local game, kit = setup()
  local box = kit.check(game.env.CreateFrame("Frame"), "Council")
  deep_eq({ box:GetSize() }, { 16, 16 })
  eq(game.state(box.label).text, "Council")
  local point = game.state(box.label).points[1]
  eq(point.point, "LEFT")
  eq(point.relativeTo, box)
  eq(point.relativePoint, "RIGHT")
end)

test("an item icon has a border in the quality's color and a picture", function()
  local game, kit = setup()
  local icon = kit.icon(game.env.CreateFrame("Frame"), 14, 4, "Interface\\Icons\\INV_Sword_27")
  deep_eq(game.state(icon).backdropBorderColor, { 0.64, 0.21, 0.93, 1 })
  eq(game.state(icon).backdrop.edgeSize, 1)
  eq(game.state(icon.art).texture, "Interface\\Icons\\INV_Sword_27")
  local big = kit.icon(game.env.CreateFrame("Frame"), 30, 3, nil)
  eq(game.state(big).backdrop.edgeSize, 2)
  eq(game.state(big.art).texture, nil)
  kit.setIcon(icon, 2, "Interface\\Icons\\Other")
  deep_eq(game.state(icon).backdropBorderColor, { 0.12, 1, 0, 1 })
  eq(game.state(icon.art).texture, "Interface\\Icons\\Other")
end)

test("a frame that Escape closes is registered once", function()
  local game, kit = setup()
  kit.escapeCloses("IntrepidTest")
  kit.escapeCloses("IntrepidTest")
  kit.escapeCloses("IntrepidOther")
  deep_eq(game.env.UISpecialFrames, { "IntrepidTest", "IntrepidOther" })
end)

test("a scroll list scrolls by the wheel, three lines at a time, and keeps inside its range", function()
  local game, kit = setup()
  local list = kit.scrollList(game.env.CreateFrame("Frame"), 200, 100)
  list.frame:SetPoint("TOPLEFT")
  list.setContentHeight(400)
  eq(game.state(list.content).height, 400)
  eq(game.state(list.content).width, 194)
  eq(list.frame:GetVerticalScroll(), 0)
  game.fire(list.frame, "OnMouseWheel", -1)
  eq(list.frame:GetVerticalScroll(), 48)
  game.fire(list.frame, "OnMouseWheel", -1)
  eq(list.frame:GetVerticalScroll(), 96)
  game.fire(list.frame, "OnMouseWheel", 1)
  eq(list.frame:GetVerticalScroll(), 48)
  list.scrollBy(10000)
  eq(list.frame:GetVerticalScroll(), 300)
  list.scrollBy(-10000)
  eq(list.frame:GetVerticalScroll(), 0)
  list.scrollTo(120)
  eq(list.frame:GetVerticalScroll(), 120)
  list.scrollTo(999)
  eq(list.frame:GetVerticalScroll(), 300)
end)

test("the scroll bar shows only when the content is taller than the view, and its thumb follows the scroll", function()
  local game, kit = setup()
  local list = kit.scrollList(game.env.CreateFrame("Frame"), 200, 100)
  list.frame:SetPoint("TOPLEFT")
  local function bar()
    local regions = game.state(list.frame).regions
    return regions[1], regions[2]
  end
  list.setContentHeight(80)
  local track, thumb = bar()
  eq(game.state(track).shown, false)
  eq(game.state(thumb).shown, false)
  list.setContentHeight(400)
  eq(game.state(track).shown, true)
  eq(game.state(thumb).shown, true)
  eq(game.state(thumb).height, 25) -- the view is a quarter of the content
  eq(game.state(thumb).points[1].y, 0)
  list.scrollTo(300)
  near(-game.state(thumb).points[1].y, 75)
  list.setContentHeight(10)
  eq(list.frame:GetVerticalScroll(), 0)
  eq(game.state(thumb).shown, false)
  list.setContentHeight(10000)
  eq(game.state(thumb).height, 12) -- never thinner than 12 pixels
end)

test("a scroll list can change its view height and reveal a line", function()
  local game, kit = setup()
  local list = kit.scrollList(game.env.CreateFrame("Frame"), 200, 100)
  list.frame:SetPoint("TOPLEFT")
  list.setContentHeight(400)
  list.setViewHeight(60)
  eq(game.state(list.frame).height, 60)
  eq(list.view, 60)
  list.scrollTo(0)
  list.reveal(100, 16) -- below the view: scroll so the line is the last one in view
  eq(list.frame:GetVerticalScroll(), 56)
  list.reveal(20, 16) -- above: scroll up to it
  eq(list.frame:GetVerticalScroll(), 20)
  list.reveal(30, 16) -- already in view
  eq(list.frame:GetVerticalScroll(), 20)
end)

test("a stock window uses the template's parts, sets its title and size, and is Escape-closable and movable", function()
  local game, kit = setup()
  local window = kit.window({ name = "IntrepidTestWindow", title = "Loot", width = 300, height = 200 })
  eq(window.chrome, "stock")
  eq(game.state(window.frame).templates[1], "BasicFrameTemplateWithInset")
  eq(rawget(window.frame, "Inset"), nil) -- the real stock frame has none: its inset is a texture, which the kit's own body covers
  local anchors = game.state(window.body).points
  deep_eq({ anchors[1].point, anchors[1].x, anchors[1].y, anchors[2].point, anchors[2].x, anchors[2].y }, { "TOPLEFT", 4, -24, "BOTTOMRIGHT", -6, 4 })
  eq(window.title, rawget(window.frame, "TitleText"))
  eq(game.state(window.title).text, "Loot")
  deep_eq({ window.frame:GetSize() }, { 300, 200 })
  eq(game.state(window.frame).strata, "DIALOG")
  eq(game.state(window.frame).scale, 1)
  eq(game.env.IntrepidTestWindow, window.frame)
  deep_eq(game.env.UISpecialFrames, { "IntrepidTestWindow" })
  eq(game.state(window.frame).clamped, true)
  eq(game.state(window.frame).movable, true)
  deep_eq(game.state(window.frame).drag, { "LeftButton" })
  eq(game.state(window.frame).mouse, true)
  deep_eq(game.audit(), {})
  window.setTitle("Other")
  eq(game.state(window.title).text, "Other")
  window.hide()
  eq(window.isShown(), false)
  window.show()
  is_true(window.isShown())
  window.toggle()
  eq(window.isShown(), false)
  window.toggle()
  is_true(window.isShown())
  eq(game.state(window.frame).points[1].point, "CENTER")
end)

test("a window uses the density's size by default and the scale it was given", function()
  local game, kit = setup({ density = "roomy", scale = 1.25 })
  local window = kit.window({ name = "IntrepidTestWindow" })
  deep_eq({ window.frame:GetSize() }, { 830, 620 })
  eq(game.state(window.frame).scale, 1.25)
end)

test("the close button hides the stock window and then runs onClose; a failing onClose is reported, not raised", function()
  local reported
  local game, kit = setup({ onError = function(message) reported = message end })
  local closed = 0
  local window = kit.window({ name = "IntrepidTestWindow", onClose = function() closed = closed + 1 end })
  local close = rawget(window.frame, "CloseButton")
  game.fire(close, "OnClick")
  eq(closed, 1)
  local failing = kit.window({ name = "IntrepidTestOther", onClose = function() error("boom") end })
  game.fire(rawget(failing.frame, "CloseButton"), "OnClick")
  is_true(string.find(reported, "boom", 1, true) ~= nil)
end)

test("when the stock frame has none of the parts the kit makes its own title, close button and body", function()
  local game, kit = setup(nil, nil, false) -- no stock parts installed
  local window = kit.window({ name = "IntrepidTestWindow", title = "Loot", width = 300, height = 200 })
  eq(window.chrome, "stock")
  eq(rawget(window.frame, "TitleText"), nil)
  eq(game.state(window.title).text, "Loot")
  is_true(window.body ~= nil)
  local body = Layout.new(game).rect(window.body)
  local frame = Layout.new(game).rect(window.frame)
  is_true(body.left > frame.left and body.right < frame.right and body.top < frame.top and body.bottom > frame.bottom)
  -- its own close button hides the window
  local close
  for _, child in ipairs(game.state(window.frame).children) do
    if game.state(child).kind == "Button" then close = child end
  end
  game.fire(close, "OnClick")
  eq(window.isShown(), false)
end)

test("when the game refuses the stock frame the kit makes a flat one that works the same", function()
  local known = UI.load_known()
  known.present.templates.BasicFrameTemplateWithInset = nil
  known.absent.templates.BasicFrameTemplateWithInset = "probe"
  local game, kit = setup(nil, known)
  local window = kit.window({ name = "IntrepidTestWindow", title = "Loot", width = 300, height = 200 })
  eq(window.chrome, "flat")
  is_true(game.state(window.frame).backdrop ~= nil)
  eq(game.state(window.title).text, "Loot")
  deep_eq({ window.frame:GetSize() }, { 300, 200 })
  deep_eq(game.env.UISpecialFrames, { "IntrepidTestWindow" })
  local flat = setup({ chrome = "flat" })
  is_true(flat ~= nil)
  local game2, kit2 = setup({ chrome = "flat" })
  eq(kit2.window({ name = "IntrepidFlat" }).chrome, "flat")
  eq(#game2.state(game2.env.IntrepidFlat).templates, 1) -- only BackdropTemplate, nothing of the stock frame
  eq(game2.state(game2.env.IntrepidFlat).templates[1], "BackdropTemplate")
end)

test("a window remembers where it was left and opens there next time", function()
  local positions = {}
  local game, kit = setup({ positions = positions })
  local window = kit.window({ name = "IntrepidTestWindow", width = 300, height = 200 })
  game.fire(window.frame, "OnDragStart")
  eq(game.counts.StartMoving, 1)
  window.frame:ClearAllPoints()
  window.frame:SetPoint("TOPLEFT", game.env.UIParent, "BOTTOMLEFT", 120, 700)
  game.fire(window.frame, "OnDragStop")
  eq(game.counts.StopMovingOrSizing, 1)
  deep_eq(positions.IntrepidTestWindow, { left = 120, top = 700 })

  local game2, kit2 = setup({ positions = positions })
  local again = kit2.window({ name = "IntrepidTestWindow", width = 300, height = 200 })
  local rect = Layout.new(game2).rect(again.frame)
  near(rect.left, 120)
  near(rect.top, 700)
end)

test("a handler wrapped by safe reports an error and carries on; without onError it prints", function()
  local game, kit = setup()
  local wrapped = kit.safe(function(a, b) error("bad " .. a .. b) end)
  wrapped("x", "y")
  eq(#game.printed, 1)
  is_true(string.find(game.printed[1], "bad xy", 1, true) ~= nil)
  local seen
  local _, quiet = setup({ onError = function(message) seen = message end })
  quiet.safe(function() error("quiet") end)()
  is_true(string.find(seen, "quiet", 1, true) ~= nil)
  local result
  kit.safe(function(...) result = { ... } end)(1, 2, 3)
  deep_eq(result, { 1, 2, 3 })
  kit.safe(nil)() -- nothing to call is an error like any other
  eq(#game.printed, 2)
end)

test("fill covers its parent with a color and layers matter", function()
  local game, kit = setup()
  local frame = game.env.CreateFrame("Frame")
  local fill = kit.fill(frame, { 0.1, 0.2, 0.3 }, "BORDER")
  deep_eq(game.state(fill).color, { 0.1, 0.2, 0.3, 1 })
  eq(game.state(fill).layer, "BORDER")
  eq(game.state(fill).allPoints, frame)
  eq(game.state(kit.fill(frame, { 0, 0, 0, 0.5 })).layer, "BACKGROUND")
end)

test("a scroll list has its size, takes the wheel, and draws its bar flush to its right edge", function()
  local game, kit = setup()
  local parent = game.env.CreateFrame("Frame")
  parent:SetSize(300, 200)
  parent:SetPoint("BOTTOMLEFT", 20, 20)
  local list = kit.scrollList(parent, 200, 100)
  list.frame:SetPoint("TOPLEFT", 10, -10)
  deep_eq({ list.frame:GetSize() }, { 200, 100 })
  eq(game.state(list.frame).wheel, true)
  list.setContentHeight(400)
  local layout = Layout.new(game)
  local frame = layout.rect(list.frame)
  local regions = game.state(list.frame).regions
  local track, thumb = layout.rect(regions[1]), layout.rect(regions[2])
  near(track.right, frame.right)
  near(track.width, 4)
  near(track.top, frame.top)
  near(track.bottom, frame.bottom)
  near(thumb.right, frame.right)
  near(thumb.width, 4)
  near(thumb.top, frame.top) -- at the top while the list is not scrolled
  deep_eq(game.state(regions[1]).color, { 0.2, 0.18, 0.16, 1 })
  deep_eq(game.state(regions[2]).color, { 0.55, 0.5, 0.42, 1 })
  list.scrollTo(300)
  near(Layout.new(game).rect(regions[2]).bottom, frame.bottom) -- at the bottom when scrolled all the way
end)

test("a scroll list keeps its bar in step when the view or the scroll changes, and never has no height", function()
  local game, kit = setup()
  local list = kit.scrollList(game.env.CreateFrame("Frame"), 200, 100)
  list.frame:SetPoint("TOPLEFT")
  local thumb = game.state(list.frame).regions[2]
  list.setContentHeight(400)
  eq(game.state(thumb).height, 25)
  list.setViewHeight(200)
  eq(game.state(thumb).height, 100)
  list.scrollBy(50)
  near(-game.state(thumb).points[1].y, 25) -- (200 - 100) * 50 / 200
  list.scrollBy(1000)
  near(-game.state(thumb).points[1].y, 100)
  list.setContentHeight(0)
  eq(list.height, 1)
  eq(list.frame:GetVerticalScroll(), 0)
  eq(game.state(thumb).shown, false)
end)

test("a scroll list scrolls to a line only when it is not already in view, to the pixel", function()
  local game, kit = setup()
  local list = kit.scrollList(game.env.CreateFrame("Frame"), 200, 100)
  list.frame:SetPoint("TOPLEFT")
  list.setContentHeight(400)
  list.scrollTo(50)
  list.reveal(50, 16) -- its top is the top of the view
  eq(list.frame:GetVerticalScroll(), 50)
  list.reveal(134, 16) -- its bottom is the bottom of the view
  eq(list.frame:GetVerticalScroll(), 50)
  list.reveal(135, 16) -- one pixel below
  eq(list.frame:GetVerticalScroll(), 51)
  list.reveal(49, 16) -- one pixel above
  eq(list.frame:GetVerticalScroll(), 49)
end)

test("the flat frame has a dark backdrop, a gold edge, a body and a close button of its own", function()
  local game, kit = setup({ chrome = "flat" })
  local window = kit.window({ name = "IntrepidFlat", title = "Loot", width = 300, height = 200 })
  local mine = game.state(window.frame)
  eq(mine.backdrop.bgFile, "Interface\\Buttons\\WHITE8X8")
  eq(mine.backdrop.edgeFile, "Interface\\Buttons\\WHITE8X8")
  eq(mine.backdrop.edgeSize, 1)
  deep_eq(mine.backdropColor, { 0.082, 0.075, 0.067, 0.97 })
  near(mine.backdropBorderColor[1], 0.6)
  near(mine.backdropBorderColor[2], 0.492)
  eq(mine.backdropBorderColor[3], 0)
  eq(mine.backdropBorderColor[4], 1)
  eq(game.state(window.title).fontObject, "GameFontNormal")
  local layout = Layout.new(game)
  local frame, title, body = layout.rect(window.frame), layout.rect(window.title), layout.rect(window.body)
  near(title.top, frame.top - 6)
  near(body.left, frame.left + 4)
  near(body.top, frame.top - 24)
  near(body.right, frame.right - 4)
  near(body.bottom, frame.bottom + 4)
  eq(#game.state(window.body).regions, 1)
  deep_eq(game.state(game.state(window.body).regions[1]).color, { 0.063, 0.055, 0.047, 1 })
  local close
  for _, child in ipairs(mine.children) do
    if game.state(child).kind == "Button" then close = child end
  end
  deep_eq({ close:GetSize() }, { 18, 18 })
  local closeRect = layout.rect(close)
  near(closeRect.right, frame.right - 4)
  near(closeRect.top, frame.top - 4)
  eq(game.state(game.state(close).regions[2]).text, "x")
  deep_eq(game.state(game.state(close).regions[1]).color, { 0.5, 0.12, 0.1, 1 })
end)

test("the kit's regions carry the colors it was given", function()
  local game, kit = setup()
  local frame = game.env.CreateFrame("Frame")
  eq(game.state(kit.fill(frame, { 0.1, 0.2, 0.3 })).color[4], 1)
  eq(game.state(kit.fill(frame, { 0.1, 0.2, 0.3, 0.25 })).color[4], 0.25)
end)

test("an icon of 24 pixels or more has a two pixel edge, smaller ones one pixel, and the picture sits inside the edge", function()
  local game, kit = setup()
  local parent = game.env.CreateFrame("Frame")
  parent:SetSize(100, 100)
  parent:SetPoint("BOTTOMLEFT", 10, 10)
  for _, case in ipairs({ { 14, 1 }, { 23, 1 }, { 24, 2 }, { 30, 2 } }) do
    local icon = kit.icon(parent, case[1], 3, "Interface\\Icons\\X")
    icon:SetPoint("TOPLEFT", 0, 0)
    eq(game.state(icon).backdrop.edgeSize, case[2])
    local layout = Layout.new(game)
    local frame, art = layout.rect(icon), layout.rect(icon.art)
    near(art.left, frame.left + case[2])
    near(art.right, frame.right - case[2])
    near(art.top, frame.top - case[2])
    near(art.bottom, frame.bottom + case[2])
  end
end)

test("a window can be dragged without saved positions, or without a name, and nothing goes wrong", function()
  local game, kit = setup()
  local window = kit.window({ name = "IntrepidNoPositions" })
  game.fire(window.frame, "OnDragStart")
  game.fire(window.frame, "OnDragStop")
  eq(#game.printed, 0)
  local positions = {}
  local game2, kit2 = setup({ positions = positions })
  local unnamed = kit2.window({})
  game2.fire(unnamed.frame, "OnDragStop")
  eq(#game2.printed, 0)
  deep_eq(positions, {})
  deep_eq(game2.env.UISpecialFrames, {}) -- no name, nothing for Escape to close
end)

test("an edit box without a template is given the size and file of one of the game's font objects", function()
  local game, kit = setup()
  local box = game.env.CreateFrame("EditBox")
  kit.setFont(box)
  eq(game.state(box).size, 10)
  eq(game.state(box).fontPath, "Fonts\\FRIZQT__.TTF")
  kit.setFont(box, "NumberFontNormal")
  eq(game.state(box).size, 14)
  local game2, roomy = setup({ density = "roomy" })
  local box2 = game2.env.CreateFrame("EditBox")
  roomy.setFont(box2)
  eq(game2.state(box2).size, 12)
end)

test("a stock frame that does have an Inset frame (another build of the client) has it used for the body", function()
  local game, kit = setup()
  local make = game.templates.BasicFrameTemplateWithInset
  game.templates.BasicFrameTemplateWithInset = function(frame, g)
    make(frame, g)
    local inset = g.env.CreateFrame("Frame", nil, frame)
    inset:SetPoint("TOPLEFT", 4, -24)
    inset:SetPoint("BOTTOMRIGHT", -6, 4)
    frame.Inset = inset
  end
  local window = kit.window({ name = "IntrepidTestWindowInset", title = "Loot", width = 300, height = 200 })
  eq(window.chrome, "stock")
  eq(window.body, rawget(window.frame, "Inset"))
end)

test("a text area is a scrolling multi-line edit box that keeps everything, takes a click anywhere and leaves on Escape", function()
  local game, kit = setup()
  local parent = game.env.CreateFrame("Frame")
  local area = kit.textArea(parent, 400, 120)
  local state = game.state
  deep_eq({ area.region:GetSize() }, { 400, 120 })
  eq(state(area.edit).kind, "EditBox")
  eq(state(area.edit).multiLine, true)
  eq(state(area.edit).maxLetters, 0)
  eq(state(area.edit).autoFocus, false)
  eq(state(area.edit).size, 10) -- the density's text font, given with GetFont and SetFont
  deep_eq(state(area.edit).textInsets, { 4, 4, 3, 3 })
  eq(state(area.scroll).templates[1], "UIPanelScrollFrameTemplate")
  eq(state(area.scroll).scrollChild, area.edit)
  eq(area.barRoom, 26)
  deep_eq({ area.scroll:GetSize() }, { 374, 120 }) -- the bar of the stock scroll frame sits beside the box
  deep_eq({ area.edit:GetSize() }, { 374, 120 })
  deep_eq(state(state(area.region).regions[1]).color, { 0.098, 0.09, 0.08, 1 })
  game.fire(area.scroll, "OnMouseDown", "LeftButton")
  eq(area.edit:HasFocus(), true)
  game.fire(area.edit, "OnEscapePressed")
  eq(area.edit:HasFocus(), false)
  deep_eq(game.audit(), {})
end)

test("a text area of a game that refuses the stock scroll frame is a plain one, as wide as the area", function()
  local known = UI.load_known()
  known.present.templates.UIPanelScrollFrameTemplate = nil
  local game, kit = setup(nil, known)
  local area = kit.textArea(game.env.CreateFrame("Frame"), 400, 120)
  eq(game.state(area.scroll).templates[1], nil)
  eq(area.barRoom, 0)
  deep_eq({ area.scroll:GetSize() }, { 400, 120 })
  deep_eq({ area.edit:GetSize() }, { 400, 120 })
end)

test("a count of characters is in groups of three and says character for one", function()
  local _, kit, Kit = setup()
  eq(Kit.characters(1), "1 character")
  eq(Kit.characters(0), "0 characters")
  eq(Kit.characters(999), "999 characters")
  eq(Kit.characters(1000), "1,000 characters")
  eq(Kit.characters(1234567), "1,234,567 characters")
  eq(kit.characters(12345), "12,345 characters")
end)

test("text is cut to a limit of bytes with three dots, never inside a character, and short text is left alone", function()
  local _, _, Kit = setup()
  eq(Kit.cutText("short", 10), "short")
  eq(Kit.cutText("exactly ten", 11), "exactly ten")
  eq(Kit.cutText("a longer text than the limit", 12), "a longer ...")
  eq(Kit.cutText(nil, 5), "")
  eq(Kit.cutText("abcdefgh", 3), "...")
  eq(Kit.cutText("abcdefgh", 0), "...")
  -- an accented e is two bytes: a cut between them goes one byte further back
  eq(Kit.cutText(string.rep("a", 7) .. "\195\169\195\169\195\169", 11), string.rep("a", 7) .. "...")
  eq(Kit.cutText(string.rep("a", 8) .. "\195\169\195\169", 12), string.rep("a", 8) .. "\195\169\195\169") -- (12 bytes fit a limit of 12)
  eq(Kit.cutText(string.rep("a", 8) .. "\195\169\195\169", 11), string.rep("a", 8) .. "...") -- (cut between two characters)
  eq(Kit.cutText("\240\144\128\128\240\144\128\128\240\144\128\128", 9), "\240\144\128\128...") -- (one four byte character and the dots)
end)

test("a label's text is fitted to its box: about 6.5 pixels a character in the compact density, 7.5 in the roomy one", function()
  local _, compact = setup({ density = "compact" })
  local _, roomy = setup({ density = "roomy" })
  eq(compact.fit("short", 130), "short")
  eq(compact.fit(string.rep("x", 40), 130), string.rep("x", 17) .. "...")
  eq(roomy.fit(string.rep("x", 40), 130), string.rep("x", 14) .. "...")
  eq(compact.fit("anything", 5), "a...") -- a box too small for four characters still takes four
  eq(#compact.fit(string.rep("x", 40), 5), 4)
end)

test("a window of the clear kind is a flat translucent dark panel with a thin border, whatever the kit's chrome", function()
  for _, chrome in ipairs({ "stock", "flat" }) do
    local game, kit = setup({ chrome = chrome })
    local window = kit.window({ name = "ClearOne", title = "Clear", chrome = "clear" })
    eq(window.chrome, "clear")
    local frame = game.state(window.frame)
    is_true(frame.backdropColor[4] < 0.9)
    is_true(frame.backdropColor[1] < 0.1)
    local plain = kit.window({ name = "PlainOne", title = "Plain" })
    eq(plain.chrome, chrome)
  end
end)

test("a window opens where its own anchor says until it is dragged, and a saved place wins over the anchor", function()
  local game, kit = setup()
  local anchored = kit.window({ name = "AnchoredOne", title = "A", anchor = { point = "TOPRIGHT", x = -40, y = -90 } })
  local point = game.state(anchored.frame).points[1]
  eq(point.point, "TOPRIGHT")
  eq(point.relativePoint, "TOPRIGHT")
  eq(point.x, -40)
  eq(point.y, -90)
  local centered = kit.window({ name = "CenteredOne", title = "C" })
  eq(game.state(centered.frame).points[1].point, "CENTER")
  local game2, remembering = setup({ positions = { SavedOne = { left = 100, top = 500 } } })
  local saved = remembering.window({ name = "SavedOne", title = "S", anchor = { point = "TOPRIGHT", x = -40, y = -90 } })
  local place = game2.state(saved.frame).points[1]
  eq(place.point, "TOPLEFT")
  eq(place.relativePoint, "BOTTOMLEFT")
  eq(place.x, 100)
  eq(place.y, 500)
end)

test("the pictures of classes are the game's own files for the nine classes seen to draw, and nothing for the others", function()
  local _, _, Kit = setup()
  eq(Kit.classIconFile("WARRIOR"), "Interface\\Icons\\ClassIcon_Warrior")
  eq(Kit.classIconFile("mage"), "Interface\\Icons\\ClassIcon_Mage")
  eq(Kit.classIconFile("Druid"), "Interface\\Icons\\ClassIcon_Druid")
  for _, token in ipairs({ "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }) do
    is_true(Kit.classIconFile(token) ~= nil)
  end
  eq(Kit.classIconFile("DEATHKNIGHT"), nil)
  eq(Kit.classIconFile(nil), nil)
  eq(Kit.classIconFile(7), nil)
end)

-- A host for docked windows: a page in a frame of its own, and a dock that records what the kit asks of it.
local function dockHost(game, tabShown)
  local host = { frame = game.env.CreateFrame("Frame", nil, game.env.UIParent), calls = {}, on = tabShown ~= false }
  host.frame:SetSize(900, 500)
  host.frame:SetPoint("CENTER")
  host.page = game.env.CreateFrame("Frame", nil, host.frame)
  host.page:SetSize(900, 450)
  host.page:SetPoint("TOPLEFT", 0, -20)
  host.dock = {
    page = host.page,
    show = function()
      host.calls[#host.calls + 1] = "show"
      host.frame:Show()
    end,
    hide = function()
      host.calls[#host.calls + 1] = "hide"
      host.frame:Hide()
    end,
    isShown = function() return host.frame:IsShown() and host.on end,
    attach = function(frame, width, height) host.attached = { frame, width, height } end,
  }
  return host
end

test("a docked window is a plain frame at the top left of the page, as big as its body was: no chrome, title, drag, saved place or Escape", function()
  local game, kit = setup({ positions = { IntrepidDocked = { left = 10, top = 700 } } })
  local host = dockHost(game)
  local window = kit.window({ name = "IntrepidDocked", title = "Docked", width = 400, height = 300, chrome = "clear", dock = host.dock,
    anchor = { point = "TOPLEFT", x = 40, y = -90 } })
  eq(window.chrome, "docked")
  eq(window.body, window.frame)
  local mine = game.state(window.frame)
  eq(mine.kind, "Frame")
  eq(#mine.templates, 0)
  eq(mine.parent, host.page)
  deep_eq({ mine.width, mine.height }, { 390, 272 }) -- the body of a 400 by 300 stock window
  deep_eq({ mine.points[1].point, mine.points[1].relativeTo, mine.points[1].x, mine.points[1].y }, { "TOPLEFT", host.page, 0, 0 })
  eq(#mine.points, 1) -- the saved place and the anchor are the host's business
  deep_eq(host.attached, { window.frame, 390, 272 })
  deep_eq(game.env.UISpecialFrames, {})
  eq(mine.movable, nil)
  eq(mine.drag, nil)
  eq(mine.scripts.OnDragStart, nil)
  eq(#mine.children, 0) -- no close button
  eq(game.visible(window.title), false) -- the host has the title bar
  window.setTitle("Other")
  eq(game.state(window.title).text, "Other")
  eq(game.env.IntrepidDocked, window.frame) -- the name stays, for the tests and the facts
  deep_eq(game.audit(), {})
end)

test("a docked window: show opens the host on its page, isShown follows the host, hide closes the host only on its page", function()
  local game, kit = setup()
  local host = dockHost(game, false)
  host.frame:Hide()
  local window = kit.window({ name = "IntrepidDocked", title = "Docked", width = 400, height = 300, dock = host.dock })
  eq(window.isShown(), false)
  window.hide() -- the host does not show this page: nothing happens
  deep_eq(host.calls, {})
  window.show()
  deep_eq(host.calls, { "show" })
  eq(window.isShown(), false) -- the host is open on another page
  host.on = true
  is_true(window.isShown())
  window.frame:Hide() -- (the host hides the frame with its page)
  eq(window.isShown(), false)
  window.frame:Show()
  window.toggle()
  deep_eq(host.calls, { "show", "hide" })
  eq(window.isShown(), false)
  window.toggle()
  deep_eq(host.calls, { "show", "hide", "show" })
  is_true(window.isShown())
end)

test("a window made without a host is the same as before: it has a frame of its own", function()
  local game, kit = setup()
  local window = kit.window({ name = "IntrepidPlain", title = "Plain", width = 400, height = 300 })
  eq(window.chrome, "stock")
  eq(game.state(window.frame).parent, game.env.UIParent)
  eq(window.dock, nil)
  deep_eq(game.env.UISpecialFrames, { "IntrepidPlain" })
end)

test("a dropdown: its button names the current choice, the list over the window marks it, a pick closes the list and is passed on", function()
  local game, kit = setup()
  local parent = game.env.CreateFrame("Frame", nil, game.env.UIParent)
  parent:SetSize(400, 300)
  parent:SetPoint("CENTER")
  local picked = {}
  local dd = kit.dropdown(parent, { width = 160, popupWidth = 220, lines = 3, prefix = "Zone: ",
    pick = function(choice) picked[#picked + 1] = choice.id end })
  dd.button:SetPoint("TOPLEFT", 4, -4)
  local function shown(field)
    local out = {}
    for _, line in ipairs(dd.lines) do
      if game.visible(line.frame) then out[#out + 1] = game.state(line[field]).text end
    end
    return out
  end
  dd.set({ { id = 1, text = "All zones", count = 5 }, { id = 2, text = "Hollow |Test", count = 3, current = true },
    { id = 3, text = "No zone" } })
  eq(game.state(dd.button).text, "Zone: Hollow ||Test")
  eq(game.visible(dd.popup), false)
  eq(game.state(dd.popup).strata, "FULLSCREEN_DIALOG")
  game.fire(dd.button, "OnClick", "LeftButton")
  is_true(dd.isOpen())
  deep_eq(shown("text"), { "All zones", "Hollow ||Test", "No zone" })
  deep_eq(shown("count"), { "5", "3", "" })
  deep_eq({ game.visible(dd.lines[1].selected), game.visible(dd.lines[2].selected) }, { false, true })
  eq(dd.list.view, 3 * kit.m.row)
  game.fire(dd.lines[3].frame, "OnClick", "LeftButton")
  deep_eq(picked, { 3 })
  eq(dd.isOpen(), false)
  -- the button again closes it without a pick; more choices than lines scroll; fewer lines hide the rest
  game.fire(dd.button, "OnClick", "LeftButton")
  game.fire(dd.button, "OnClick", "LeftButton")
  eq(dd.isOpen(), false)
  dd.set({ { id = 1, text = "A" }, { id = 2, text = "B" }, { id = 3, text = "C" }, { id = 4, text = "D", current = true } })
  dd.open()
  eq(dd.list.view, 3 * kit.m.row)
  eq(dd.list.height, 4 * kit.m.row)
  dd.set({ { id = 1, text = "Only", current = true } })
  deep_eq(shown("text"), { "Only" })
  eq(game.state(dd.popup).height, kit.m.row + kit.m.gap * 2)
  deep_eq(picked, { 3 })
  deep_eq(game.audit(), {})
end)
