import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('../pages/live/watch.vue', import.meta.url), 'utf8')
const screenStart = source.indexOf("await actLiveInteraction(streamId.value, 'screen_start')")
const screenPublish = source.indexOf('await guest.startScreenShare')
assert.ok(screenPublish > 0 && screenStart > screenPublish, 'guest screen is published before the host is told to mix it')
const body = source.slice(source.indexOf('async function attachCohostRemoteVideo(state)'), source.indexOf('\nasync function stopGuestScreen'))
assert.ok(body.includes('startRemoteVideo'))
function fixture({ joined = false, tick = async () => {}, start = async () => {} } = {}) {
  const calls = [], view = {}, micJoined = { value: joined }, playing = { value: false }
  const rtc = { startRemoteVideo: async value => { calls.push(['start', value]); await start() },
    stopRemoteVideo: async value => { calls.push(['stop', value]) } }
  const deps = { document: { getElementById: () => view }, getIMUserID: () => 'synthetic-guest',
    TRTC: { TYPE: { STREAM_TYPE_MAIN: 'main', STREAM_TYPE_SUB: 'sub' } }, nextTick: tick, micJoined, playing }
  const sut = new Function('initial', ...Object.keys(deps), `
    let micRtc=initial, disposed=false, hostRtcUserId='', hostCreatorId='synthetic-host';
    let attachedRemoteUserId='', attachedRemoteStreamType='';
    let remoteMainVideoIds = new Set();
    ${body}
    return {attach:attachCohostRemoteVideo,markMain:(id)=>remoteMainVideoIds.add(String(id)),leave:()=>{micRtc=null;micJoined.value=false},
      state:()=>({attachedRemoteUserId,attachedRemoteStreamType,playing:playing.value})};
  `)(rtc, ...Object.values(deps))
  return { ...sut, calls, micJoined, view }
}
const state = { host_rtc_user_id: 'synthetic-host-rtc', participants: [] }
const early = fixture()
await early.attach(state)
assert.deepEqual(early.calls, [], 'A remote-available event before LEB teardown must not attach to the old player view')
early.micJoined.value = true
await early.attach(state)
assert.equal(early.calls.length, 1)
assert.equal(early.calls[0][1].userId, 'synthetic-host-rtc')
await early.attach(state)
assert.equal(early.calls.length, 1, 'Repeated snapshot must not duplicate the active subscription')

let resumeTick
const tickPending = fixture({ joined: true, tick: () => new Promise(resolve => { resumeTick = resolve }) })
const beforeAttach = tickPending.attach(state)
tickPending.leave(); resumeTick(); await beforeAttach
assert.deepEqual(tickPending.calls, [], 'Leaving at nextTick must not start a remote subscription')

let resumeStart
const startPending = fixture({ joined: true, start: () => new Promise(resolve => { resumeStart = resolve }) })
const afterAttach = startPending.attach(state)
await Promise.resolve()
startPending.leave(); resumeStart(); await afterAttach
assert.equal(startPending.state().attachedRemoteUserId, '')
assert.equal(startPending.state().playing, false, 'Late remote start must not revive an exited session')

const presenter = fixture({ joined: true })
await presenter.attach({ ...state, screen_presenter_id: 'synthetic-host' })
assert.equal(presenter.calls[0][1].streamType, 'sub')
await presenter.attach(state)
assert.deepEqual(presenter.calls.map(row => row[0]), ['start', 'stop', 'start'])

const guestScreen = fixture({ joined: true })
await guestScreen.attach({ ...state, screen_presenter_id: 'guest', participants: [{ user_id: 'guest', rtc_user_id: 'guest-rtc', screen_status: 'active' }] })
assert.equal(guestScreen.calls[0][1].userId, 'guest-rtc')
assert.equal(guestScreen.calls[0][1].streamType, 'sub')

const guestCamera = fixture({ joined: true })
guestCamera.markMain('guest-rtc')
await guestCamera.attach({ ...state, screen_presenter_id: 'guest', participants: [{ user_id: 'guest', rtc_user_id: 'guest-rtc', screen_status: 'active' }] })
assert.equal(guestCamera.calls[0][1].userId, 'guest-rtc')
assert.equal(guestCamera.calls[0][1].streamType, 'main')

const approvedIdle = fixture({ joined: true })
await approvedIdle.attach({ ...state, screen_presenter_id: 'guest', participants: [{ user_id: 'guest', rtc_user_id: 'guest-rtc', screen_status: 'approved' }] })
assert.equal(approvedIdle.calls[0][1].userId, 'synthetic-host-rtc')
assert.equal(approvedIdle.calls[0][1].streamType, 'main')
console.log('PASS cohost remote lifecycle: 9 real-source scenarios, inert SDK/DOM only')
