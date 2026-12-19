-- Window Dials: the Hammerspoon half of streamdeck-window-dials (MIT license).
-- Load it from ~/.hammerspoon/init.lua with one line:   require('window-dials')
--
-- The Stream Deck plugin asks for things with URLs like  hammerspoon://wd-window?action=pick&step=1&token=…
-- and reads the answer from a small file in ~/Library/Application Support/WindowDials. Only those files are written.
--   wd-window  action=pick&step=n    turn: step through the open windows, front to back, each coming to the front
--              action=send           push: the front window goes to the next screen, into a free spot
--              action=fill           hold the push or tap the strip: fill its screen; again: put it back
--   wd-tabs    action=step&step=n    turn: switch tabs at once (step=0: just say where you are)
--              action=push           push: back to the tab you were on before turning; push again to flip back
--   wd-apps    dir=next|prev&steps=n turn: like holding Command and pressing Tab; dir=commit switches to it
--   wd-copy    mode=smart|paste      copies when something new is selected, otherwise pastes
-- Answers: "<token>\t<name>\t<what happened>\t<kind>\t<app icon file>" (kind: pick, sent, fill, back, error),
-- and for wd-copy "<token> copied" or "<token> pasted".

local M = {}
local RS = string.char(30)

-- "(3) Video title - YouTube" -> "Video title": the strip already shows the site below the title, so drop unread
-- counts and the last " | ", " - ", " — " part (usually the site's name).
function M.cleanTabTitle(t)
  t = (t or ''):gsub('^%(%d+%+?%)%s*', '')
  local cut
  for _, sep in ipairs({ ' | ', ' - ', ' — ', ' – ' }) do
    local from = 1
    while true do
      local i = t:find(sep, from, true)
      if not i then break end
      if not cut or i > cut then cut = i end
      from = i + 1
    end
  end
  if cut and cut > 4 then t = t:sub(1, cut - 1) end
  return t
end

function M.tabHost(url)
  local h = (url or ''):match('^%a+://([^/?#]+)')
  return h and (h:gsub('^www%.', '')) or ''
end

-- A string as an AppleScript literal.
function M.asString(v)
  local s = tostring(v or ''):gsub('\\', '\\\\'):gsub('"', '\\"')
  return '"' .. s .. '"'
end

M.TAB_APPS = {
  ['com.apple.Safari'] = { app = 'Safari', cur = 'index of current tab of w', set = 'set current tab of w to tab j of w', title = 'name' },
  ['com.google.Chrome'] = { app = 'Google Chrome', cur = 'active tab index of w', set = 'set active tab index of w to j', title = 'title' },
}

-- AppleScript for a browser. mode 'step' moves by step; mode 'back' goes to the tab with wantUrl (checked at wantIdx
-- first). Returns "j RS n RS title RS url RS i RS url-of-i" (i = the tab left), or "gone" when the tab to go back to
-- isn't in the front window any more.
function M.tabScript(b, mode, step, wantUrl, wantIdx)
  local L = {
    'tell application "' .. b.app .. '"',
    'set w to front window',
    'set n to count of tabs of w',
    'set i to ' .. b.cur,
    'set iu to ""',
    'try', 'set iu to URL of tab i of w', 'end try',
    'if iu is missing value then set iu to ""',
  }
  if mode == 'step' then
    L[#L + 1] = 'set j to (i + (' .. tostring(math.floor(tonumber(step) or 0)) .. ') - 1) mod n'
    L[#L + 1] = 'if j < 0 then set j to j + n'
    L[#L + 1] = 'set j to j + 1'
  else
    for _, line in ipairs({
      'set j to 0',
      'set want to ' .. M.asString(wantUrl),
      'set wantIdx to ' .. tostring(math.floor(tonumber(wantIdx) or 0)),
      'if wantIdx > 0 and wantIdx < (n + 1) then',
      '  set hu to ""', '  try', '    set hu to URL of tab wantIdx of w', '  end try',
      '  if hu is missing value then set hu to ""',
      '  if hu = want then set j to wantIdx',
      'end if',
      'if j = 0 and want is not "" then',
      '  repeat with k from 1 to n',
      '    set hu to ""', '    try', '      set hu to URL of tab k of w', '    end try',
      '    if hu = want then', '      set j to k', '      exit repeat', '    end if',
      '  end repeat',
      'end if',
      'if j = 0 then return "gone"',
    }) do L[#L + 1] = line end
  end
  for _, line in ipairs({
    'if j is not i then ' .. b.set,
    'set t to tab j of w',
    'set nm to ""', 'set u to ""',
    'try', 'set nm to ' .. b.title .. ' of t', 'end try',
    'try', 'set u to URL of t', 'end try',
    'if nm is missing value then set nm to ""',
    'if u is missing value then set u to ""',
    'return (j as text) & (character id 30) & (n as text) & (character id 30) & nm & (character id 30) & u & (character id 30) & (i as text) & (character id 30) & iu',
    'end tell',
  }) do L[#L + 1] = line end
  return table.concat(L, '\n')
end

-- Where a w x h window lands on a screen with usable area f = {x, y, w, h}: of 15 spots (5 across, 3 down), the one
-- whose top-left corner is furthest from the other windows' corners. So windows overlap, but each stays clickable.
function M.freeSpot(f, w, h, corners)
  local best, bestScore = nil, -1
  for _, fy in ipairs({ 0, 0.5, 1 }) do
    for _, fx in ipairs({ 0, 0.25, 0.5, 0.75, 1 }) do
      local x, y = f.x + math.floor((f.w - w) * fx), f.y + math.floor((f.h - h) * fy)
      local score = math.huge
      for _, c in ipairs(corners) do score = math.min(score, math.abs(c.x - x) + math.abs(c.y - y)) end
      if score > bestScore then best, bestScore = { x = x, y = y, w = w, h = h }, score end
    end
  end
  return best
end

-- A window keeps its size when it moves, but never more than 90 % of the new screen, or 60 % of a wide one.
function M.fitSize(win, screen)
  local w = math.min(win.w, math.floor(screen.w * 0.9))
  local h = math.min(win.h, math.floor(screen.h * 0.92))
  if screen.w >= 2000 then w = math.min(w, math.floor(screen.w * 0.6)) end
  return w, h
end

-- "Built-in Retina Display" -> "Laptop"; other screens keep their own name.
function M.screenLabel(name)
  name = name or ''
  if name:find('Built%-in') or name:find('Retina') then return 'Laptop' end
  return name
end

-- A token from the plugin: letters, digits, - and _ only.
function M.okToken(t)
  t = tostring(t or '')
  return t ~= '' and #t <= 64 and t:match('^[A-Za-z0-9_-]+$') ~= nil
end

if not hs then return M end -- loaded by the tests, without Hammerspoon

local DIR = os.getenv('HOME') .. '/Library/Application Support/WindowDials'
local OUT = { window = DIR .. '/window.txt', tabs = DIR .. '/tabs.txt', copy = DIR .. '/copy.txt' }
hs.fs.mkdir(DIR)

local function writeOut(kind, params, payload)
  if not (params and M.okToken(params.token)) then return end
  local f = io.open(OUT[kind] .. '.tmp', 'w')
  if not f then return end
  f:write(payload); f:close()
  os.rename(OUT[kind] .. '.tmp', OUT[kind])
end

-- The app's icon as an 80 px PNG (40 pt) for the knob's strip, made once per app.
local function appIconFile(app)
  local id = app and app:bundleID()
  if not id then return '' end
  local dir = DIR .. '/app-icons'
  local file = dir .. '/' .. id .. '.png'
  if hs.fs.attributes(file) then return file end
  hs.fs.mkdir(dir)
  local ok, saved = pcall(function()
    local img = hs.image.imageFromAppBundle(id)
    return img and img:setSize({ w = 40, h = 40 }):saveToFile(file)
  end)
  return (ok and saved) and file or ''
end

---------------------------------------------------------------- Window knob

local fillFrom = {} -- window id -> its frame before Fill
local pick = { list = nil, idx = 1, timer = nil }
local function near(a, b)
  return math.abs(a.x - b.x) < 24 and math.abs(a.y - b.y) < 24 and math.abs(a.w - b.w) < 40 and math.abs(a.h - b.h) < 40
end
local function pickable()
  local out = {}
  for _, w in ipairs(hs.window.orderedWindows()) do
    local a = w:application()
    if w:isStandard() and w:isVisible() and a and a:bundleID() ~= 'org.hammerspoon.Hammerspoon' then out[#out + 1] = w end
  end
  return out
end
local function landing(win, screen)
  local f = screen:frame()
  local w, h = M.fitSize(win:frame(), f)
  local corners = {}
  for _, o in ipairs(hs.window.orderedWindows()) do
    if o:id() ~= win:id() and o:isStandard() and o:screen() == screen then local of = o:frame(); corners[#corners + 1] = { x = of.x, y = of.y } end
  end
  local s = M.freeSpot({ x = f.x, y = f.y, w = f.w, h = f.h }, w, h, corners)
  return hs.geometry.rect(s.x, s.y, s.w, s.h)
end

hs.urlevent.bind('wd-window', function(_, params)
  params = params or {}
  local function report(app, status, kind, icon)
    writeOut('window', params, table.concat({ params.token or '', app or '', status or '', kind or '', icon or '' }, '\t'))
  end
  local action = params.action or 'pick'

  if action == 'pick' then
    local step = math.floor(tonumber(params.step or '1') or 1)
    if not pick.list then pick.list, pick.idx = pickable(), 1 end
    local list = pick.list
    if pick.timer then pick.timer:stop() end
    pick.timer = hs.timer.doAfter(4, function() pick.list, pick.timer = nil, nil end) -- a fresh list after 4 s still
    for i = #list, 1, -1 do -- drop windows closed since the list was taken
      if not list[i]:application() then table.remove(list, i); if pick.idx > i then pick.idx = pick.idx - 1 end end
    end
    if #list == 0 then return report('No windows', 'Nothing open to pick', 'error') end
    pick.idx = ((pick.idx - 1 + step) % #list) + 1
    local w = list[pick.idx]
    w:focus()
    local a = w:application()
    return report(a:name(), ('Picked %d/%d · %s'):format(pick.idx, #list, M.screenLabel(w:screen() and w:screen():name())), 'pick', appIconFile(a))
  end

  local win = hs.window.focusedWindow()
  if not win or not win:isStandard() then return report('No window', 'Click a window first', 'error') end
  local app = win:application()
  local name, icon = app and app:name() or '', appIconFile(app)

  if action == 'fill' then
    local sf, id = win:screen():frame(), win:id()
    if fillFrom[id] and near(win:frame(), sf) then
      win:setFrame(fillFrom[id], 0)
      fillFrom[id] = nil
      return report(name, 'Put back', 'back', icon)
    end
    fillFrom[id] = win:frame()
    win:setFrame(sf, 0)
    return report(name, 'Filled the ' .. M.screenLabel(win:screen() and win:screen():name()), 'fill', icon)
  end

  if action == 'send' then
    local screens = hs.screen.allScreens()
    if #screens < 2 then return report(name, 'Only one screen', 'error', icon) end
    table.sort(screens, function(a, b) return a:fullFrame().x < b:fullFrame().x end)
    local cur, target = win:screen(), nil
    for i, s in ipairs(screens) do if s == cur then target = screens[(i % #screens) + 1] end end
    target = target or screens[1]
    local spot = landing(win, target)
    pcall(function() win:moveToScreen(target, false, true, 0) end)
    win:setFrame(spot, 0)
    win:focus()
    pick.list = nil -- the order changed: a fresh list on the next turn
    return report(name, 'Sent to ' .. M.screenLabel(target:name()), 'sent', icon)
  end
end)

------------------------------------------------------------------ Tabs knob
-- Every turn switches tabs at once, in any app. Safari and Chrome: AppleScript moves the front window's tab and the
-- strip names it. Other apps: their own menu command (Next Tab, Next Session, Next Editor…), else Shift-Cmd-] / [.
-- The push goes back to the tab you were on before you turned, found again by its address even if tabs were opened
-- or closed meanwhile. A turn starts a new "where I came from" after 4 s without turning.

local TAB_GAP = 4
local tabMemory = {} -- bundle id -> { lastTurnAt, net, back = steps to undo | last = { url, idx } }
local TAB_MENU = {
  next = { 'Next Session', 'Show Next Tab', 'Select Next Tab', 'Next Tab', 'Next Editor', 'Open Next Editor' },
  prev = { 'Previous Session', 'Show Previous Tab', 'Select Previous Tab', 'Previous Tab', 'Previous Editor', 'Open Previous Editor' },
}
local tabMenuCache = {}
local function tabMenuItem(app, what)
  local id = app:bundleID() or app:name()
  tabMenuCache[id] = tabMenuCache[id] or {}
  local c = tabMenuCache[id]
  if c[what] == nil then
    c[what] = false
    for _, name in ipairs(TAB_MENU[what]) do if app:findMenuItem(name) then c[what] = name; break end end
  end
  return c[what] or nil
end

hs.urlevent.bind('wd-tabs', function(_, params)
  params = params or {}
  local action = params.action or 'step'
  local app = hs.application.frontmostApplication()
  local id = app and app:bundleID() or ''
  local icon = appIconFile(app)
  local appName = app and app:name() or 'Tabs'
  local function report(title, status, kind)
    writeOut('tabs', params, table.concat({ params.token or '', title or '', status or '', kind or '', icon or '' }, '\t'))
  end
  if not app then return report('No app', 'Nothing in front', 'error') end

  local mem = tabMemory[id] or { lastTurnAt = 0, net = 0 }
  tabMemory[id] = mem
  local browser = M.TAB_APPS[id]
  local now = hs.timer.secondsSinceEpoch()

  local function runBrowser(script, done)
    hs.task.new('/usr/bin/osascript', function(code, out, err)
      out = (out or ''):gsub('\n$', '')
      if code ~= 0 or out == '' then print('window-dials: tabs in ' .. id .. ' failed: ' .. (err or '')); return report(appName, 'Could not switch', 'error') end
      if out == 'gone' then return report(appName, 'Last tab is closed', 'error') end
      local p = {}
      for x in (out .. RS):gmatch('(.-)' .. RS) do p[#p + 1] = x end
      done(p)
    end, { '-e', script }):start()
  end
  local function tabName(p)
    local title, host = M.cleanTabTitle(p[3] or ''), M.tabHost(p[4] or '')
    return title ~= '' and title or (host ~= '' and host or 'Untitled'), host
  end
  local function stepApp(step)
    local item = tabMenuItem(app, step < 0 and 'prev' or 'next')
    for _ = 1, math.abs(step) do
      if item then app:selectMenuItem(item) else hs.eventtap.keyStroke({ 'cmd', 'shift' }, step < 0 and '[' or ']', 0) end
    end
    return item or (step < 0 and 'Previous tab' or 'Next tab')
  end
  local function frontTitle()
    local w = app:focusedWindow()
    local t = w and w:title() or ''
    return t ~= '' and t or appName
  end

  if action == 'step' then
    local step = math.max(-20, math.min(20, math.floor(tonumber(params.step or '1') or 1)))
    local fresh = now - mem.lastTurnAt > TAB_GAP
    if browser then
      if step ~= 0 then mem.lastTurnAt = now end
      return runBrowser(M.tabScript(browser, 'step', step), function(p)
        if step ~= 0 and fresh then mem.last = { url = p[6] or '', idx = tonumber(p[5]) } end
        local name, host = tabName(p)
        report(name, ('%s/%s · %s'):format(p[1] or '?', p[2] or '?', host ~= '' and host or 'tab'), 'pick')
      end)
    end
    if step == 0 then local t = frontTitle(); return report(t, t ~= appName and appName or 'Turn to switch', 'pick') end
    if fresh then mem.net = 0 end
    mem.net = mem.net + step
    mem.back = mem.net
    mem.lastTurnAt = now
    local what = stepApp(step)
    hs.timer.doAfter(0.15, function() report(frontTitle(), what .. (math.abs(step) > 1 and (' ×' .. math.abs(step)) or ''), 'pick') end)
    return
  end

  if action == 'push' then
    mem.lastTurnAt = 0 -- the next turn starts from wherever this lands
    if browser then
      if not mem.last then return report(appName, 'Turn first, then push', 'pick') end
      return runBrowser(M.tabScript(browser, 'back', 0, mem.last.url, mem.last.idx), function(p)
        mem.last = { url = p[6] or '', idx = tonumber(p[5]) } -- push again = flip back
        report(tabName(p), ('Back to tab %s/%s'):format(p[1] or '?', p[2] or '?'), 'sent')
      end)
    end
    if not mem.back or mem.back == 0 then return report(appName, 'Turn first, then push', 'pick') end
    stepApp(-mem.back)
    mem.back = -mem.back
    mem.net = 0
    hs.timer.doAfter(0.15, function() report(frontTitle(), 'Back to last tab', 'sent') end)
  end
end)

------------------------------------------------------------------ Apps knob
-- Holds Command down while the knob turns, stepping through the app switcher with Tab / Shift-Tab, and lets go on
-- push (or 3 s after the last turn), which switches to the highlighted app. A push with no turn is Cmd-Tab: back to
-- the last app.

local apps = { active = false, timer = nil }
local function appsRelease()
  if apps.timer then apps.timer:stop(); apps.timer = nil end
  if apps.active then apps.active = false; hs.eventtap.event.newKeyEvent(hs.keycodes.map.cmd, false):post() end
end
hs.urlevent.bind('wd-apps', function(_, params)
  params = params or {}
  local dir = params.dir or 'next'
  if dir == 'commit' then
    if apps.active then appsRelease() else hs.eventtap.keyStroke({ 'cmd' }, 'tab', 0) end
    return
  end
  if not apps.active then apps.active = true; hs.eventtap.event.newKeyEvent(hs.keycodes.map.cmd, true):post() end
  local mods = dir == 'prev' and { 'cmd', 'shift' } or { 'cmd' }
  for _ = 1, math.max(1, math.min(20, tonumber(params.steps or '1') or 1)) do
    hs.eventtap.event.newKeyEvent(mods, 'tab', true):post()
    hs.eventtap.event.newKeyEvent(mods, 'tab', false):post()
  end
  if apps.timer then apps.timer:stop() end
  apps.timer = hs.timer.doAfter(3.0, appsRelease)
end)

------------------------------------------------------------- Copy / Paste key
-- 1. If the focused text field reports its selection (Accessibility): nothing selected -> paste; the selection is
--    what the clipboard already holds -> paste.
-- 2. Otherwise press Cmd-C and watch the clipboard for about 0.25 s: it changed to something new -> a new selection
--    was copied. Unchanged (nothing selected) or the same as before -> paste.

local TEXT_ROLES = { AXTextField = true, AXTextArea = true, AXComboBox = true, AXSearchField = true }
WindowDialsCopy = { timer = nil } -- global, so the timer isn't garbage-collected
hs.urlevent.bind('wd-copy', function(_, params)
  params = params or {}
  local function report(what) writeOut('copy', params, tostring(params.token) .. ' ' .. what) end
  local function paste() hs.eventtap.keyStroke({ 'cmd' }, 'v', 0); report('pasted') end
  if WindowDialsCopy.timer then WindowDialsCopy.timer:stop(); WindowDialsCopy.timer = nil end
  if params.mode == 'paste' then return paste() end

  local selected = nil -- nil: can't tell
  pcall(function()
    local el = hs.axuielement.systemWideElement():attributeValue('AXFocusedUIElement')
    if el and TEXT_ROLES[el:attributeValue('AXRole') or ''] then selected = el:attributeValue('AXSelectedText') end
  end)
  local before, beforeText = hs.pasteboard.changeCount(), hs.pasteboard.getContents()
  if selected == '' or (selected ~= nil and selected == beforeText) then return paste() end

  hs.eventtap.keyStroke({ 'cmd' }, 'c', 0)
  local tries = 0
  WindowDialsCopy.timer = hs.timer.doEvery(0.03, function()
    tries = tries + 1
    local changed = hs.pasteboard.changeCount() ~= before
    if not changed and tries < 8 then return end
    WindowDialsCopy.timer:stop(); WindowDialsCopy.timer = nil
    local now = hs.pasteboard.getContents()
    if changed and not (now ~= nil and now == beforeText) then report('copied') else paste() end
  end)
end)

return M
