-- The parts of hammerspoon/window-dials.lua that don't need Hammerspoon. Run: lua tests/window-dials_test.lua
package.path = './hammerspoon/?.lua;' .. package.path
local M = require('window-dials')
local passed, failed = 0, 0
local function check(name, got, want)
  if got == want then passed = passed + 1; print('ok    ' .. name)
  else failed = failed + 1; print(('FAIL  %s: got %q, want %q'):format(name, tostring(got), tostring(want))) end
end

check('title: unread count and site dropped', M.cleanTabTitle('(3) Video title - YouTube'), 'Video title')
check('title: last separator only', M.cleanTabTitle('A - B | Site'), 'A - B')
check('title: short titles kept', M.cleanTabTitle('Hi - there'), 'Hi - there')
check('host: www dropped', M.tabHost('https://www.example.com/a?b'), 'example.com')
check('host: none', M.tabHost('about:blank'), '')
check('AppleScript string escaped', M.asString('say "hi" \\ bye'), '"say \\"hi\\" \\\\ bye"')
check('screen: built-in', M.screenLabel('Built-in Retina Display'), 'Laptop')
check('screen: other', M.screenLabel('Studio Display'), 'Studio Display')
check('token: ok', M.okToken('abc-12_x'), true)
check('token: no paths', M.okToken('../x'), false)
check('token: none', M.okToken(nil), false)

local s = M.tabScript(M.TAB_APPS['com.apple.Safari'], 'step', -2)
check('step script moves by -2', s:find('set j to (i + (-2) - 1) mod n', 1, true) ~= nil, true)
local b = M.tabScript(M.TAB_APPS['com.google.Chrome'], 'back', 0, 'https://x.y/"q"', 3)
check('back script quotes the address', b:find('set want to "https://x.y/\\"q\\""', 1, true) ~= nil, true)
check('back script checks the old place first', b:find('set wantIdx to 3', 1, true) ~= nil, true)

local w, h = M.fitSize({ w = 3000, h = 900 }, { w = 2560, h = 1400 })
check('wide screen: at most 60 % wide', w, 1536)
check('height kept', h, 900)
local spot = M.freeSpot({ x = 0, y = 0, w = 1000, h = 800 }, 400, 300, { { x = 0, y = 0 } })
check('free spot: far from the other window', spot.x == 600 and spot.y == 500, true)

print(('%d passed, %d failed'):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
