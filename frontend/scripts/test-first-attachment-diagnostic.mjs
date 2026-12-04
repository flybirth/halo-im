import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const chat = readFileSync(new URL('../pages/conversation/chat/index.vue', import.meta.url), 'utf8')
const source = chat.match(/function logFirstAttachmentFailure\(error\) \{[^]*?\n\}/)?.[0]
assert.ok(source)
assert.match(chat, /catch \(error\) \{\s*logFirstAttachmentFailure\(error\)/)
const helper = readFileSync(new URL('../utils/imError.js', import.meta.url), 'utf8')
const { describeIMError, logIMError } = await import(`data:text/javascript;base64,${Buffer.from(helper).toString('base64')}`)
const diagnose = new Function('describeIMError', 'logIMError', `${source};return logFirstAttachmentFailure`)(describeIMError, logIMError)
const logs = [], original = console.error
try {
  console.error = (...args) => logs.push(args)
  for (const code of [1002, 'token=synthetic-secret', '-3001']) {
    diagnose({ code, message: 'network https://synthetic.invalid?txSecret=never-log-this', token: 'never-log-token', file: { content: 'never-log-file' } })
  }
} finally { console.error = original }
assert.equal(logs.length, 3)
assert.deepEqual(logs.map(row => row[1].code), ['1002', '', '-3001'])
for (const [scope, diagnostic] of logs) {
  assert.equal(scope, '[IM][attachment-first-send]')
  assert.ok(['network', 'permission', 'sync', 'sdk'].includes(diagnostic.message))
  assert.deepEqual(Object.keys(diagnostic.error).sort(), ['errCode', 'message'])
}
assert.doesNotMatch(JSON.stringify(logs), /txSecret|synthetic-secret|never-log|https:\/\//)
console.log('First attachment diagnostic: PASS, real logger excludes raw SDK errors and credentials')
