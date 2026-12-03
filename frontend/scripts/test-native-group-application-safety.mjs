import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'

const source = fs.readFileSync(path.join(process.cwd(), 'composables/openIMNative.js'), 'utf8')
const normalizeBlock = source.match(/function normalizeArguments\(method, inputArguments\)\s*{[\s\S]*?\r?\n}\r?\n\r?\nfunction callNative/)?.[0]
  ?.replace(/\r?\n\r?\nfunction callNative$/, '')
if (!normalizeBlock) throw new Error('Unable to extract native argument normalization')

const noArgumentMethods = new Set()
const normalizeArguments = new Function('noArgumentMethods', `${normalizeBlock}; return normalizeArguments`)(noArgumentMethods)
const application = { groupID: 'group_fixture', fromUserID: 'user_fixture', handleMsg: '同意' }

for (const method of ['acceptGroupApplication', 'refuseGroupApplication']) {
  const args = normalizeArguments(method, [application])
  assert.equal(args.length, 1, `${method} must pass one application object to the native plugin`)
  assert.deepEqual(args[0], application, `${method} must preserve the native plugin application-object contract`)
}

console.log('Native group application safety test: PASS')
