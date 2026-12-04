import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import vm from 'node:vm'

const source = readFileSync(new URL('../pages/conversation/list/index.vue', import.meta.url), 'utf8')
const restore = source.match(/function restoreInboxTabBar\(\) \{[\s\S]*?\n\}/)?.[0]
assert.ok(restore, 'inbox must own tab-bar restoration')
assert.match(source, /onShow\(async \(\) => \{\s*restoreInboxTabBar\(\)/,
  'restore before data loading, permission requests and sync early returns')
assert.match(restore, /#ifdef APP-PLUS[\s\S]*#endif/, 'leave H5 unchanged')

let route = 'pages/conversation/list/index'
let hidden = true
let shows = 0
const queued = []
const context = vm.createContext({
  nextTick: (callback) => queued.push(callback),
  getCurrentPages: () => route ? [{ route }] : [],
  uni: { showTabBar: (options) => {
    assert.equal(options.animation, false)
    hidden = false
    shows++
  } },
  console,
})
vm.runInContext(restore, context)
const onShow = () => vm.runInContext('restoreInboxTabBar()', context)
const flush = () => { while (queued.length) queued.shift()() }

// Both incoming from inbox and returning to an existing chat leave the
// global tab bar hidden until the user actually returns to the inbox.
for (const origin of ['pages/conversation/list/index', 'pages/conversation/chat/index']) {
  route = origin
  hidden = true
  route = 'pages/call/index'
  route = 'pages/conversation/chat/index'
  assert.equal(hidden, true)
  route = 'pages/conversation/list/index'
  onShow()
  flush()
  assert.equal(hidden, false, `restore after call originating from ${origin}`)
}

// An incoming call or login redirect can replace the route before nextTick.
for (const replacement of ['pages/call/index', 'pages/conversation/chat/index', 'pages/login/index', '']) {
  route = 'pages/conversation/list/index'
  onShow()
  route = replacement
  const before = shows
  flush()
  assert.equal(shows, before, `must not show tab bar on ${replacement}`)
}

// Minimized calls/navigation failures expose the inbox, which still needs tabs.
route = 'pages/conversation/list/index'
hidden = true
onShow()
flush()
assert.equal(hidden, false)
context.uni.showTabBar = undefined
onShow()
assert.doesNotThrow(flush)
console.log('Call -> chat -> inbox tab-bar regression: PASS (mocked lifecycle)')
