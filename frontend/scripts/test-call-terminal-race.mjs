import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const store = readFileSync(path.join(root, 'store/call.js'), 'utf8')
const backend = readFileSync(path.join(root, '../backend/app/controller/CallController.php'), 'utf8')

assert.match(backend, /function acquireCallTransitionLock[\s\S]*?call:transition-lock:/,
  'accept and hangup need a shared per-room transition lock')
assert.equal((backend.match(/acquireCallTransitionLock\(\$roomName, \$transitionToken\)/g) || []).length, 2,
  'both respond and end endpoints must acquire the transition lock')
assert.equal((backend.match(/releaseCallTransitionLock\(\$roomName, \$transitionToken\)/g) || []).length, 2,
  'both respond and end endpoints must release the transition lock')
assert.match(backend, /clearUserCallState\(\$callerID, \$roomName\)[\s\S]*?clearUserCallState\(\$receiverID, \$roomName\)/,
  'ending a call must clear durable state for both peers')

const acceptBody = store.match(/async function acceptIncoming\([^)]*\)[\s\S]*?\n  async function retryConnection\(\)/)?.[0] || ''
assert.match(acceptBody, /await getCallStatus\(\)[\s\S]*?serverCall\.status === 'idle'[\s\S]*?finishLocally\('通话已结束'/,
  'a rejected late acceptance must close when the server has already ended the call')
assert.match(store, /action === 2 && direction\.value === 'outgoing'[\s\S]*?if \(!isActive\.value\) return true/,
  'a delayed accept signal must not resurrect an ended caller UI')
assert.match(store, /data\.status === 'idle' && roomName\.value[\s\S]*?statusIdleConfirmations >= 2[\s\S]*?finishLocally\('通话已结束'\)/,
  'durable idle polling must recover a missed terminal signal after confirmation')

console.log('Call terminal race contract: PASS')
