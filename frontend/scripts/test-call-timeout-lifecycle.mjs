import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('../store/call.js', import.meta.url), 'utf8')
const from = source.indexOf('  function startCallTimeout(')
const until = source.indexOf('  async function disconnectRoom(', from)
assert.ok(from >= 0 && until > from, 'Execute the actual timeout and clear functions from the call store')
const functions = source.slice(from, until)
const retryFrom = source.indexOf('  async function retryConnection(')
const retryUntil = source.indexOf('  async function rejectIncoming(', retryFrom)
assert.ok(retryFrom >= 0 && retryUntil > retryFrom, 'Execute the actual manual connection retry function')
const retryFunction = source.slice(retryFrom, retryUntil)
const helperSource = readFileSync(new URL('../utils/callPendingDeadline.js', import.meta.url), 'utf8')
const { createCallPendingDeadline } = await import(`data:text/javascript;base64,${Buffer.from(helperSource).toString('base64')}`)
const errorSource = readFileSync(new URL('../utils/callMediaError.js', import.meta.url), 'utf8')
const { callMediaErrorMessage } = await import(`data:text/javascript;base64,${Buffer.from(errorSource).toString('base64')}`)
const deferred = () => { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }

function fixture({ accepted = false, state = 'calling', direction = 'outgoing', signal, statusResponse, end, nativePermission, prepare, respond, token, connect } = {}) {
  let clock = 1000, sequence = 0
  const timers = new Map(), events = []
  const pendingCallDeadline = createCallPendingDeadline({ now: () => clock })
  const setTimeout = (callback, delay) => { const id = ++sequence; timers.set(id, { callback, due: clock + delay, delay }); return id }
  const clearTimeout = id => timers.delete(id)
  const app = new Function('deps', `
    const {pendingCallDeadline,setTimeout,clearTimeout,events,signal,statusResponse,end,callMediaErrorMessage}=deps;
    const CALL_TIMEOUT_MS=60000;
    let timeoutTimer=null,callSession=1,callAccepted=deps.accepted,inviteTimeoutInFlight='';
    const roomName={value:'room-a'},peer={value:{userID:'peer-a'}},status={value:deps.state},isActive={value:true};
    const direction={value:deps.direction},isVideo={value:true},accepting={value:false},connectionError={value:''},networkStatus={value:''};
    const record=(type,extra={})=>events.push({type,room:roomName.value,session:callSession,...extra});
    const console={warn:(...args)=>record('warning')};
    const sendCallSignal=payload=>{record('signal',{payload});return signal?signal(payload):Promise.resolve({data:{status:'idle'}})};
    const getCallStatus=()=>{record('status');return statusResponse?statusResponse():Promise.resolve({data:{status:'idle'}})};
    const endCall=(target,options)=>{record('end',{target,options});return end?end(target):Promise.resolve({data:{status:'idle'}})};
    const disconnectRoom=options=>{record('disconnect',{options});return Promise.resolve()};
    const retryEndCall=target=>record('retry-end',{target});
    const stopCallRingtone=()=>record('ringtone-stop');
    const finishLocally=reason=>{record('finish',{reason});status.value='ended';isActive.value=false;};
    const markMediaReconnecting=()=>record('media-reconnecting');
    const requestNativeCallPermissions=()=>{record('permission');return deps.nativePermission?deps.nativePermission():Promise.resolve()};
    const prepareH5LocalMedia=()=>{record('prepare');return deps.prepare?deps.prepare():Promise.resolve()};
    const respondCall=payload=>{record('respond',{payload});return deps.respond?deps.respond(payload):Promise.resolve({data:{status:'in_call',expiresAt:0,serverNow:1900000000000}})};
    const getCallToken=(target,options)=>{record('token',{target,options});return deps.token?deps.token(target):Promise.resolve({data:{expiresAt:1900000020000,serverNow:1900000000000}})};
    const applyMediaCredentials=data=>record('credentials',{data});
    const connectRoomWithRetry=options=>{record('connect',{options});return deps.connect?deps.connect(options):Promise.resolve()};
    const describeConnectionError=error=>callMediaErrorMessage(error,{stage:'connect',device:'both'});
    ${functions}
    ${retryFunction}
    return {startCallTimeout,clearCallTimeout,retryConnection,roomName,status,isActive,accepting,connectionError,
      state:()=>({session:callSession,accepted:callAccepted,room:roomName.value,status:status.value,active:isActive.value,accepting:accepting.value,inviteTimeoutInFlight}),
      accept:(next='connected')=>{callAccepted=true;status.value=next;},
      replace:(nextRoom='room-b')=>{clearCallTimeout();pendingCallDeadline.clear();inviteTimeoutInFlight='';callSession++;roomName.value=nextRoom;peer.value={userID:'peer-b'};callAccepted=false;status.value='calling';isActive.value=true;accepting.value=false;}
    };
  `)({ pendingCallDeadline, setTimeout, clearTimeout, events, signal, statusResponse, end, accepted, state, direction, nativePermission, prepare, respond, token, connect, callMediaErrorMessage })
  return { app, timers, events, advance(ms) { clock += ms }, runNext() {
    const entry = [...timers.entries()].sort((a, b) => a[1].due - b[1].due)[0]
    assert.ok(entry, 'Expected an armed fake timer')
    const [id, timer] = entry; timers.delete(id); clock = Math.max(clock, timer.due)
    return timer.callback()
  }, count(type) { return events.filter(event => event.type === type).length } }
}

let passed = 0, failed = 0
async function test(name, run) {
  try { await run(); passed++; console.log(`PASS ${name}`) }
  catch (error) { failed++; console.error(`FAIL ${name}\n${error.stack}`) }
}
const timing = remaining => ({ status: 'ringing', expiresAt: 1900000000000 + remaining, serverNow: 1900000000000 })

await test('no_reply returning in_call preserves the accepted call and arms only media connection timeout', async () => {
  const f = fixture({ signal: async () => ({ data: { status: 'in_call', roomName: 'room-a' } }) })
  f.app.startCallTimeout(timing(2000)); await f.runNext()
  assert.equal(f.count('signal'), 1); assert.equal(f.events.find(e => e.type === 'signal').payload.action, 'no_reply')
  assert.equal(f.count('end'), 0); assert.equal(f.count('retry-end'), 0); assert.equal(f.count('disconnect'), 0); assert.equal(f.count('finish'), 0)
  assert.equal(f.app.state().accepted, true); assert.equal(f.app.state().status, 'connecting')
  assert.equal(f.timers.size, 1); assert.equal([...f.timers.values()][0].delay, 60000)
})
await test('failed no_reply followed by authoritative in_call status cannot hang up an accepted call', async () => {
  const f = fixture({ signal: async () => { throw new Error('network interruption') }, statusResponse: async () => ({ data: { status: 'in_call', roomName: 'room-a' } }) })
  f.app.startCallTimeout(timing(1)); await f.runNext()
  assert.equal(f.count('status'), 1); assert.equal(f.app.state().accepted, true)
  for (const type of ['end', 'retry-end', 'disconnect', 'finish']) assert.equal(f.count(type), 0)
})
await test('acceptance during pending confirmation preserves an already connected media session', async () => {
  const reply = deferred(), f = fixture({ signal: () => reply.promise })
  f.app.startCallTimeout(timing(1)); const firing = f.runNext()
  f.app.accept('connected'); reply.resolve({ data: { status: 'idle' } }); await firing
  assert.equal(f.app.state().status, 'connected'); assert.equal(f.timers.size, 0)
  for (const type of ['end', 'retry-end', 'disconnect', 'finish']) assert.equal(f.count(type), 0)
})
await test('unanswered invitation finishes locally without an end request or end retry', async () => {
  const f = fixture(); f.app.startCallTimeout(timing(1)); await f.runNext()
  assert.equal(f.count('signal'), 1); assert.equal(f.count('finish'), 1)
  assert.equal(f.events.find(e => e.type === 'finish').reason, '无人接听')
  assert.equal(f.count('end'), 0); assert.equal(f.count('retry-end'), 0); assert.equal(f.count('disconnect'), 0)
})
await test('unknown confirmation after both network reads fail does not blindly end a possibly accepted call', async () => {
  const f = fixture({ signal: async () => { throw new Error('network') }, statusResponse: async () => { throw new Error('still offline') } })
  f.app.startCallTimeout(timing(1)); await f.runNext()
  assert.equal(f.count('finish'), 1); assert.equal(f.count('end'), 0); assert.equal(f.count('retry-end'), 0)
  assert.equal(f.events.find(e => e.type === 'finish').reason, '等待接听已结束')
})
await test('another room in_call status is not mistaken for acceptance of this room', async () => {
  const f = fixture({ signal: async () => ({ data: { status: 'in_call', roomName: 'unrelated-room' } }) })
  f.app.startCallTimeout(timing(1)); await f.runNext()
  assert.equal(f.app.state().accepted, false); assert.equal(f.count('finish'), 1); assert.equal(f.count('end'), 0)
})
await test('old invitation callback cannot finish or alter a replacement call after no_reply resolves', async () => {
  const reply = deferred(), f = fixture({ signal: () => reply.promise })
  f.app.startCallTimeout(timing(1)); const firing = f.runNext()
  f.app.replace(); f.app.startCallTimeout(timing(50000)); reply.resolve({ data: { status: 'idle' } }); await firing
  assert.equal(f.app.state().room, 'room-b'); assert.equal(f.app.state().status, 'calling'); assert.equal(f.app.state().active, true)
  assert.equal(f.count('finish'), 0); assert.equal(f.count('end'), 0); assert.equal(f.timers.size, 1)
})
await test('already queued timeout ignores replaced call/session before sending any signal', async () => {
  const f = fixture(); f.app.startCallTimeout(timing(1)); const stale = [...f.timers.values()][0].callback
  f.app.replace(); f.app.startCallTimeout(timing(40000)); await stale()
  assert.equal(f.events.length, 0); assert.equal(f.app.state().room, 'room-b'); assert.equal(f.timers.size, 1)
})
await test('accepted media connection timeout still ends the current accepted call', async () => {
  const f = fixture({ accepted: true, state: 'connecting' }); f.app.startCallTimeout({ status: 'in_call', expiresAt: 0, serverNow: 1900000000000 })
  assert.equal([...f.timers.values()][0].delay, 60000); await f.runNext()
  assert.equal(f.count('signal'), 0); assert.equal(f.count('end'), 1); assert.equal(f.count('finish'), 1)
  assert.equal(f.events.find(e => e.type === 'finish').reason, '连接失败，通话已结束')
})
await test('failed end for the still-owned accepted call may retry that exact room', async () => {
  const f = fixture({ accepted: true, state: 'connection_failed', end: async () => { throw new Error('end failed') } })
  f.app.startCallTimeout(); await f.runNext()
  assert.equal(f.count('retry-end'), 1); assert.equal(f.events.find(e => e.type === 'retry-end').target, 'room-a'); assert.equal(f.count('finish'), 1)
})
await test('accepted timeout end success arriving after replacement cannot disconnect or finish the new call', async () => {
  const ending = deferred(), f = fixture({ accepted: true, state: 'connecting', end: () => ending.promise })
  f.app.startCallTimeout(); const firing = f.runNext(); assert.equal(f.count('end'), 1)
  f.app.replace(); f.app.startCallTimeout(timing(40000)); ending.resolve({ data: { status: 'idle' } }); await firing
  assert.equal(f.app.state().status, 'calling'); assert.equal(f.app.state().active, true)
  assert.equal(f.events.filter(e => e.session === 2 && ['disconnect', 'finish'].includes(e.type)).length, 0)
})
await test('accepted timeout end rejection arriving after replacement cannot retry or finish under the new session', async () => {
  const ending = deferred(), f = fixture({ accepted: true, state: 'connecting', end: () => ending.promise })
  f.app.startCallTimeout(); const firing = f.runNext()
  f.app.replace(); f.app.startCallTimeout(timing(40000)); ending.reject(new Error('late end failure')); await firing
  assert.equal(f.app.state().status, 'calling'); assert.equal(f.app.state().active, true)
  assert.equal(f.count('retry-end'), 0); assert.equal(f.events.filter(e => e.session === 2 && ['disconnect', 'finish'].includes(e.type)).length, 0)
})
await test('server-relative polling clears the old timer but cannot move the original deadline later', async () => {
  const f = fixture(); f.app.startCallTimeout(timing(10000)); const initialDue = [...f.timers.values()][0].due
  f.advance(3000); f.app.startCallTimeout(timing(10000)); assert.equal(f.timers.size, 1); assert.equal([...f.timers.values()][0].due, initialDue)
  f.advance(3000); f.app.startCallTimeout({}); assert.equal([...f.timers.values()][0].due, initialDue)
  await f.runNext(); assert.equal(f.count('signal'), 1)
})
await test('clearCallTimeout cancels the browser timer without resetting the invitation deadline', async () => {
  const f = fixture(); f.app.startCallTimeout(timing(12000)); f.advance(5000); f.app.clearCallTimeout(); assert.equal(f.timers.size, 0)
  f.app.startCallTimeout({}); assert.equal([...f.timers.values()][0].delay, 7000)
})
await test('expired pending polls and an already queued duplicate callback submit only one in-flight no_reply', async () => {
  const reply = deferred(), f = fixture({ signal: () => reply.promise })
  f.app.startCallTimeout(timing(1)); const duplicate = [...f.timers.values()][0].callback, firing = f.runNext()
  f.app.startCallTimeout(timing(1)); f.app.startCallTimeout({}); await duplicate()
  assert.equal(f.count('signal'), 1); assert.equal(f.timers.size, 0); assert.equal(f.app.state().inviteTimeoutInFlight, '1:room-a')
  reply.resolve({ data: { status: 'in_call', roomName: 'room-a' } }); await firing
  assert.equal(f.app.state().inviteTimeoutInFlight, ''); assert.equal(f.app.state().accepted, true)
  assert.equal(f.timers.size, 1); assert.equal([...f.timers.values()][0].delay, 60000)
})
await test('old timeout confirmation finally cannot release a replacement call confirmation lock', async () => {
  const first = deferred(), second = deferred(), f = fixture({ signal: payload => payload.roomName === 'room-a' ? first.promise : second.promise })
  f.app.startCallTimeout(timing(1)); const oldFiring = f.runNext()
  f.app.replace(); f.app.startCallTimeout(timing(1)); const currentFiring = f.runNext()
  assert.equal(f.app.state().inviteTimeoutInFlight, '2:room-b')
  first.resolve({ data: { status: 'idle' } }); await oldFiring
  assert.equal(f.app.state().inviteTimeoutInFlight, '2:room-b'); assert.equal(f.count('finish'), 0)
  f.app.startCallTimeout(timing(1)); assert.equal(f.timers.size, 0); assert.equal(f.count('signal'), 2)
  second.resolve({ data: { status: 'in_call', roomName: 'room-b' } }); await currentFiring
  assert.equal(f.app.state().inviteTimeoutInFlight, ''); assert.equal(f.app.state().accepted, true); assert.equal(f.count('end'), 0)
})

await test('incoming unaccepted retry requests permissions before one explicit accept and then connects', async () => {
  const f = fixture({ state: 'connection_failed', direction: 'incoming' }); await f.app.retryConnection()
  assert.deepEqual(f.events.filter(e => ['permission', 'prepare', 'respond', 'credentials', 'connect'].includes(e.type)).map(e => e.type), ['permission', 'prepare', 'respond', 'credentials', 'connect'])
  assert.deepEqual(f.events.find(e => e.type === 'respond').payload, { roomName: 'room-a', action: 'accept' })
  assert.equal(f.count('token'), 0); assert.equal(f.app.state().accepted, true); assert.equal(f.app.state().accepting, false)
  assert.equal([...f.timers.values()][0].delay, 60000)
})
await test('outgoing pending retry renews only its token and never invents remote acceptance', async () => {
  const f = fixture({ state: 'connection_failed' }); await f.app.retryConnection()
  assert.equal(f.count('respond'), 0); assert.equal(f.count('token'), 1); assert.equal(f.count('connect'), 1)
  assert.equal(f.app.state().accepted, false); assert.equal([...f.timers.values()][0].delay, 20000)
})
await test('already accepted incoming retry renews credentials without accepting twice', async () => {
  const f = fixture({ accepted: true, state: 'connection_failed', direction: 'incoming' }); await f.app.retryConnection()
  assert.equal(f.count('respond'), 0); assert.equal(f.count('token'), 1); assert.equal(f.app.state().accepted, true)
})
await test('denied device permission makes no acceptance/token/media request and keeps Chinese feedback', async () => {
  const f = fixture({ state: 'connection_failed', direction: 'incoming', nativePermission: async () => { throw new DOMException('private permission detail', 'NotAllowedError') } })
  await f.app.retryConnection()
  for (const type of ['prepare', 'respond', 'token', 'credentials', 'connect']) assert.equal(f.count(type), 0)
  assert.equal(f.app.state().status, 'connection_failed'); assert.equal(f.app.state().accepting, false)
  assert.match(f.app.connectionError.value, /权限未开启/); assert.doesNotMatch(f.app.connectionError.value, /private|NotAllowedError/)
})
await test('late permission grant after call replacement cannot start capture for the new call', async () => {
  const permission = deferred(), f = fixture({ state: 'connection_failed', nativePermission: () => permission.promise })
  const retrying = f.app.retryConnection(); f.app.replace(); f.app.accepting.value = true
  permission.resolve(); await retrying
  for (const type of ['prepare', 'respond', 'token', 'credentials', 'connect', 'disconnect', 'finish']) assert.equal(f.count(type), 0)
  assert.equal(f.app.state().room, 'room-b'); assert.equal(f.app.state().accepting, true)
})
await test('late permission grant after same-session cancellation cannot start capture or accept', async () => {
  const permission = deferred(), f = fixture({ state: 'connection_failed', direction: 'incoming', nativePermission: () => permission.promise })
  const retrying = f.app.retryConnection(); f.app.isActive.value = false; f.app.status.value = 'ended'
  permission.resolve(); await retrying
  for (const type of ['prepare', 'respond', 'token', 'connect']) assert.equal(f.count(type), 0)
  assert.equal(f.app.state().status, 'ended')
})
await test('capture completion after replacement cannot submit acceptance or publish stale credentials', async () => {
  const capture = deferred(), f = fixture({ state: 'connection_failed', direction: 'incoming', prepare: () => capture.promise })
  const retrying = f.app.retryConnection(); await Promise.resolve(); assert.equal(f.count('prepare'), 1)
  f.app.replace(); f.app.accepting.value = true; capture.resolve(); await retrying
  for (const type of ['respond', 'token', 'credentials', 'connect', 'finish']) assert.equal(f.count(type), 0)
  assert.equal(f.app.state().accepting, true)
})
await test('late successful accept response cannot accept or connect a replacement room', async () => {
  const response = deferred(), f = fixture({ state: 'connection_failed', direction: 'incoming', respond: () => response.promise })
  const retrying = f.app.retryConnection(); await Promise.resolve(); await Promise.resolve(); assert.equal(f.count('respond'), 1)
  f.app.replace(); response.resolve({ data: { expiresAt: 0, serverNow: 1900000000000 } }); await retrying
  assert.equal(f.app.state().accepted, false); assert.equal(f.app.state().room, 'room-b')
  assert.equal(f.count('credentials'), 0); assert.equal(f.count('connect'), 0); assert.equal(f.timers.size, 0)
})
await test('expired pending token response cannot resurrect media or become acceptance', async () => {
  const f = fixture({ state: 'connection_failed', token: async () => ({ data: { status: 'calling', expiresAt: 1899999999000, serverNow: 1900000000000 } }) })
  await f.app.retryConnection()
  assert.equal(f.count('credentials'), 0); assert.equal(f.count('connect'), 0); assert.equal(f.app.state().accepted, false)
})
await test('manual retry is single-flight while waiting for permission and does not clear the current lock early', async () => {
  const permission = deferred(), f = fixture({ state: 'connection_failed', nativePermission: () => permission.promise })
  const first = f.app.retryConnection(), second = f.app.retryConnection(); await second
  assert.equal(f.count('permission'), 1); assert.equal(f.app.state().accepting, true)
  permission.resolve(); await first; assert.equal(f.count('token'), 1); assert.equal(f.app.state().accepting, false)
})

console.log(`Call timeout lifecycle: ${passed} passed, ${failed} failed (actual store functions and real deadline helper; synthetic clock and API only).`)
if (failed) process.exitCode = 1
