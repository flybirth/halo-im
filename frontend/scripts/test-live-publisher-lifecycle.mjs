import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const page = readFileSync(new URL('../pages/live/index.vue', import.meta.url), 'utf8')
const helpers = await import(`data:text/javascript;base64,${Buffer.from(readFileSync(new URL('../utils/livePublisherState.js', import.meta.url), 'utf8')).toString('base64')}`)
const { createLivePublishBarrier } = await import(`data:text/javascript;base64,${Buffer.from(readFileSync(new URL('../utils/livePublishBarrier.js', import.meta.url), 'utf8')).toString('base64')}`)
const { createDesktopMediaApi } = await import(`data:text/javascript;base64,${Buffer.from(readFileSync(new URL('../desktop/services/desktopMediaApi.js', import.meta.url), 'utf8')).toString('base64')}`)
const script = page.match(/<script setup>([\s\S]*?)<\/script>/)[1]
  .replace(/^import .*$/gm, '')
  .replace(/\/\/ #ifndef H5[\s\S]*?\/\/ #endif/g, '')
const deferred = () => { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }
const session = (id = 'live_fixture') => ({ id: 1, stream_id: id, status: 'starting', tencent_credentials: { userID: 'fixture', sdkAppID: 1, roomID: 2, userSig: 'test-only-not-a-real-signature' } })

function harness(overrides = {}, { desktopMode = false } = {}) {
  const calls = []; const toasts = []; const storage = new Map(); const listeners = new Map(); let unmount
  const sdkListeners = new Map()
  const sdkEvent = (event, value) => sdkListeners.get(event)?.(value)
  const sdk = {
    on(event, fn) { sdkListeners.set(event, fn) }, off(event, fn) { if (sdkListeners.get(event) === fn) sdkListeners.delete(event) }, async enterRoom() { calls.push('enter') },
    async startLocalAudio() { calls.push('audio'); sdkEvent('publish-state-changed', { mediaType: 'audio', state: 'started' }) },
    async startLocalVideo() { calls.push('video'); sdkEvent('publish-state-changed', { mediaType: 'video', state: 'started' }) }, async startPlugin() { calls.push('publish') },
    async stopPlugin() { calls.push('stop-plugin') }, async stopLocalVideo() {}, async stopLocalAudio() {},
    async exitRoom() {}, destroy() { calls.push('destroy') },
  }
  const deps = {
    ...helpers,
    createLivePublishBarrier,
    defineProps: () => ({ desktopMode }), defineEmits: () => () => {}, defineExpose() {},
    getAuthSessionID: () => 'fixture-session', createDesktopMediaApi,
    createDesktopMediaBusiness: () => ({ get() { assert.fail('legacy page must not use desktop HTTP transport') }, post() { assert.fail('legacy page must not use desktop HTTP transport') }, dispose() {} }),
    ref: value => ({ value }), computed: fn => ({ get value() { return fn() } }), nextTick: async () => {},
    onMounted() {}, onUnmounted: fn => { unmount = fn },
    document: {
      hidden: false,
      getElementById: () => ({}),
      removeEventListener() {},
      createElement(tag) {
        if (tag !== 'canvas') return { style: {}, addEventListener() {}, click() {} }
        const ctx = new Proxy({}, { get: (_, prop) => (prop in { fillStyle: 1 } ? '' : () => {}), set: () => true })
        return { width: 0, height: 0, getContext: () => ctx, captureStream: () => ({ getVideoTracks: () => [{ kind: 'video', readyState: 'live', stop() {} }] }) }
      },
    },
    window: {
      AudioContext: class {
        createOscillator() { return { connect() {}, start() {} } }
        createGain() { return { gain: { value: 0 }, connect() {} } }
        createMediaStreamDestination() { return { stream: { getAudioTracks: () => [{ kind: 'audio', readyState: 'live', stop() {} }] } } }
      },
      MediaStreamAudioDestinationNode: function MediaStreamAudioDestinationNode() {},
    },
    setInterval: () => 1, clearInterval() {},
    console: { warn() {} },
    uni: { showToast: value => toasts.push(value), setStorageSync: (key, value) => storage.set(key, value), showModal: async () => ({ confirm: true }) },
    getLiveAccess: async () => ({ data: { can_start: true, active: null } }),
    getLiveList: async () => { calls.push('list'); return { data: [] } },
    startLive: async () => { calls.push('start'); return { data: session() } },
    markLiveReady: async () => { calls.push('ready'); return { data: { status: 'live' } } },
    stopLive: async () => { calls.push('stop'); return {} },
    heartbeatLiveHost: async () => ({}), getLiveChat: async () => ({ data: [] }),
    getLiveInteraction: async () => ({ data: { status: 'starting' } }),
    getIMUserID: () => 'fixture', stopCapture() {}, humanizeLiveError: (_, fallback) => fallback,
    TRTC: { create: () => { calls.push('create-sdk'); return sdk }, TYPE: { SCENE_LIVE: 'live', ROLE_ANCHOR: 'anchor', STREAM_TYPE_MAIN: 'main', STREAM_TYPE_SUB: 'sub' }, EVENT: { PUBLISH_STATE_CHANGED: 'publish-state-changed', REMOTE_AUDIO_AVAILABLE: 'remote-audio-available', REMOTE_VIDEO_AVAILABLE: 'remote-video-available', REMOTE_VIDEO_UNAVAILABLE: 'remote-video-unavailable', SCREEN_SHARE_STOPPED: 'screen-share-stopped' } },
    CDNStreaming: {}, PublishMode: { PublishMixStreamToCDN: 'mix' },
    realtime: {
      on: (event, fn) => { listeners.set(event, fn); return () => listeners.delete(event) },
      subscribe: async () => () => {}, isConnected: () => true,
    },
    ...overrides,
  }
  // The real page now chooses original API functions or the owned desktop
  // transport. Inject that namespace, not duplicate top-level declarations.
  const apiNames = ['getLiveAccess', 'getLiveList', 'getLiveVirtualViewers', 'setLiveVirtualViewers', 'getLiveReservations', 'createLiveReservation', 'cancelLiveReservation', 'subscribeLiveReservation', 'unsubscribeLiveReservation', 'getLivePermissionApplications', 'applyLivePermission', 'startLive', 'markLiveReady', 'stopLive', 'heartbeatLiveHost', 'getLiveChat', 'sendLiveChat', 'getLiveInteraction', 'actLiveInteraction']
  deps.originalLiveApi = Object.fromEntries(apiNames.map(name => [name, deps[name] || (async () => ({ data: [] }))]))
  for (const name of apiNames) delete deps[name]
  const factory = new Function(...Object.keys(deps), `${script}\nreturn {
    liveSession, clientState, starting, stopping, needsLiveRefresh, publisherNotice, loading,
    beginLive, resumeLive, endLive, checkLiveState, syncModeration, subscribeLiveRealtime,
    destroyPublisher, failPublisherStart, connectPublisher, mixOptions, participants, presenterId,
    cameraEnabled, microphoneEnabled, remoteMainVideo, screenSharing, studioCopy,
    noteRemoteMainVideo,
    setSession(value) { liveSession.value = value }, setRtc(value) { rtc = value },
    setAttempt(value) { publisherAttempt = value }, setStage(value) { publisherStage = value },
    setClient(value) { clientState.value = value },
    getRtc() { return rtc }, getAttempt() { return publisherAttempt },
    enable() { canStart.value = true; isDesktop.value = true; loading.value = false },
  }`)
  return { state: factory(...Object.values(deps)), calls, toasts, storage, sdk, sdkEvent, sdkListeners, listeners, unmount: () => unmount() }
}

let checks = 0
async function test(name, fn) { await fn(); checks++; console.log(`PASS ${name}`) }

assert.match(page, /const studioPushing = computed\(\(\) => clientState\.value === 'live' \|\| clientState\.value === 'preparing'\)/)
assert.match(page, /v-if="liveSession && !studioPushing" class="resume-banner"/)
assert.match(page, /v-if="!studioPushing" class="primary-button"/)
assert.match(page, /!studioPushing\.value \|\| cameraBusy\.value/)
assert.match(page, /:disabled="clientState !== 'live'"/)
assert.match(page, /async function publishScreenAudioMix\(stream\)/)
assert.match(page, /if \(screenAudioMixed\)/)
assert.match(page, /const plan = audienceOpenPlan\(readyData\)/)
assert.match(page, /if \(!plan\.open\)/)

await test('reservation clocks without a zone are China time, and only live opens', async () => {
  const opens = Date.parse('2026-11-14T19:45:00+08:00')
  assert.equal(helpers.audienceOpenTimeMs('2026-11-14 19:45:00'), opens)
  assert.equal(helpers.audienceOpenTimeMs('2026-11-14T19:45:00+08:00'), opens)
  assert.equal(helpers.audienceOpenTimeMs('2026-11-14 19:45:00Z'), Date.parse('2026-11-14T19:45:00Z'))
  assert.equal(helpers.audienceOpenTimeMs(''), 0)
  const early = helpers.audienceOpenPlan({ status: 'starting', audience_opens_at: '2026-11-14 19:45:00' }, opens - 2000)
  assert.equal(early.open, false)
  assert.equal(early.waitUntil, opens)
  const crossed = helpers.audienceOpenPlan({ status: 'starting', audience_opens_at: '2026-11-14 19:45:00' }, opens + 2000)
  assert.equal(crossed.open, false)
  assert.equal(crossed.waitUntil, opens + 2000 + helpers.AUDIENCE_OPEN_RETRY_MS)
  const opened = helpers.audienceOpenPlan({ status: 'live', audience_opens_at: '2026-11-14 19:45:00' }, opens - 2000)
  assert.equal(opened.open, true)
  const bare = helpers.audienceOpenPlan({ status: 'starting' }, 1_000)
  assert.equal(bare.open, false)
  assert.equal(bare.waitUntil, 1_000 + helpers.AUDIENCE_OPEN_RETRY_MS)
})

await test('a future reservation stays in preparation and does not open the audience', async () => {
  const h = harness({
    startLive: async () => {
      h.calls.push('start')
      return { data: { ...session(), audience_opens_at: '2099-01-01 09:00:00' } }
    },
  })
  h.state.enable()
  const captured = deferred()
  h.sdk.startLocalVideo = async () => { captured.resolve() }
  const starting = h.state.beginLive()
  await captured.promise
  h.sdkEvent('publish-state-changed', { mediaType: 'audio', state: 'started' })
  h.sdkEvent('publish-state-changed', { mediaType: 'video', state: 'started' })
  await starting
  assert.equal(h.state.clientState.value, 'preparing')
  assert.match(h.state.studioCopy.value, /准备中/)
  assert.equal(h.calls.includes('publish'), true)
  assert.equal(h.calls.includes('ready'), false)
  assert.equal(h.toasts.at(-1)?.title, '已开始准备，观众到点才看得到')
  h.unmount()
})

await test('a starting reply after the reserved clock stays preparing and retries', async () => {
  const timers = []
  let readyCount = 0
  const h = harness({
    setTimeout: (fn, ms) => { timers.push({ fn, ms }); return timers.length },
    markLiveReady: async () => {
      readyCount += 1
      h.calls.push('ready')
      if (readyCount === 1) return { data: { status: 'starting', audience_opens_at: '2000-01-01 00:00:00' } }
      return { data: { status: 'live' } }
    },
  })
  h.state.enable()
  const captured = deferred()
  h.sdk.startLocalVideo = async () => { captured.resolve() }
  const starting = h.state.beginLive()
  await captured.promise
  h.sdkEvent('publish-state-changed', { mediaType: 'audio', state: 'started' })
  h.sdkEvent('publish-state-changed', { mediaType: 'video', state: 'started' })
  await starting
  assert.equal(h.state.clientState.value, 'preparing')
  assert.equal(h.state.liveSession.value.status, 'starting')
  assert.equal(readyCount, 1)
  assert.equal(h.toasts.some((item) => item.title === '观众现在可以看了'), false)
  assert.equal(h.toasts.at(-1)?.title, '已开始准备，观众到点才看得到')
  assert.equal(timers.length, 1)
  assert.ok(timers[0].ms > 0)
  assert.ok(timers[0].ms <= helpers.AUDIENCE_OPEN_RETRY_MS)
  timers[0].fn()
  await new Promise((resolve) => setTimeout(resolve, 0))
  assert.equal(readyCount, 2)
  assert.equal(h.state.clientState.value, 'live')
  assert.equal(h.state.liveSession.value.status, 'live')
  assert.equal(h.toasts.at(-1)?.title, '观众现在可以看了')
  h.unmount()
})

await test('a future ready reply keeps waiting instead of trusting the computer clock', async () => {
  const timers = []
  const h = harness({
    setTimeout: (fn, ms) => { timers.push({ fn, ms }); return timers.length },
    markLiveReady: async () => {
      h.calls.push('ready')
      return { data: { status: 'starting', audience_opens_at: '2099-01-01 09:00:00' } }
    },
  })
  h.state.enable()
  const captured = deferred()
  h.sdk.startLocalVideo = async () => { captured.resolve() }
  const starting = h.state.beginLive()
  await captured.promise
  h.sdkEvent('publish-state-changed', { mediaType: 'audio', state: 'started' })
  h.sdkEvent('publish-state-changed', { mediaType: 'video', state: 'started' })
  await starting
  assert.equal(h.state.clientState.value, 'preparing')
  assert.equal(h.calls.filter((item) => item === 'ready').length, 1)
  assert.equal(timers.length, 1)
  assert.ok(timers[0].ms > 60 * 60 * 1000)
  h.unmount()
})

await test('a reloaded reservation says to reconnect and still waits for the clock', async () => {
  const h = harness()
  h.state.setSession({ ...session(), audience_opens_at: '2099-01-01 09:00:00' })
  h.state.setClient('idle')
  assert.match(h.state.studioCopy.value, /恢复直播/)
  assert.match(h.state.studioCopy.value, /预约时间/)
  h.unmount()
})

await test('capture completion cannot start CDN mixing before both server publish confirmations', async () => {
  const h = harness(); h.state.enable()
  const captured = deferred()
  h.sdk.startLocalAudio = async () => { h.calls.push('audio') }
  h.sdk.startLocalVideo = async () => { h.calls.push('video'); captured.resolve() }
  const starting = h.state.beginLive()
  await captured.promise
  h.sdkEvent('publish-state-changed', { mediaType: 'audio', state: 'started' })
  for (let i = 0; i < 5; i++) await Promise.resolve()
  assert.equal(h.calls.includes('publish'), false)
  assert.equal(h.calls.includes('ready'), false)
  h.sdkEvent('publish-state-changed', { mediaType: 'video', state: 'started' })
  await starting
  assert.equal(h.state.clientState.value, 'live')
  assert.equal(h.state.cameraEnabled.value, false)
  assert.equal(h.state.microphoneEnabled.value, false)
  assert.equal(h.sdkListeners.has('publish-state-changed'), false)
})

await test('page exit while awaiting publication cancels mix and removes listener', async () => {
  const h = harness(); h.state.enable(); const captured = deferred()
  h.sdk.startLocalVideo = async () => { captured.resolve() }
  const starting = h.state.beginLive(); await captured.promise
  for (let i = 0; i < 5; i++) await Promise.resolve()
  h.unmount(); await starting
  h.sdkEvent('publish-state-changed', { mediaType: 'video', state: 'started' })
  assert.equal(h.calls.includes('publish'), false); assert.equal(h.calls.includes('ready'), false)
  assert.equal(h.sdkListeners.has('publish-state-changed'), false)
})

await test('guest presentation layout uses valid ordered cloud layers', async () => {
  const h = harness()
  h.state.participants.value = [{ user_id: 'guest', rtc_user_id: 'guest-rtc', status: 'active', screen_status: 'active' }]
  h.state.presenterId.value = 'guest'
  const layout = h.state.mixOptions(session()).mix.videoLayoutList
  assert.deepEqual(layout.map(item => item.zOrder), [1, 2])
  assert.equal(layout[1].fixedVideoStreamType, 'sub')
})

await test('audio-only cohost stays off the picture and is mixed into the audience audio', async () => {
  const h = harness()
  h.state.cameraEnabled.value = true
  h.state.participants.value = [
    { user_id: 'voice', rtc_user_id: 'voice-rtc', status: 'active', name: '只说话' },
    { user_id: 'waiting', rtc_user_id: 'waiting-rtc', status: 'pending', name: '还没开麦' },
    { user_id: 'cam', rtc_user_id: 'cam-rtc', status: 'active', name: '有画面' },
  ]
  h.state.remoteMainVideo.value = ['cam-rtc']
  const mix = h.state.mixOptions(session()).mix
  assert.deepEqual(mix.audioMixUserList.map(item => item.userId), ['cam-rtc', 'fixture', 'voice-rtc'])
  assert.deepEqual(mix.videoLayoutList.map(item => [item.fixedVideoUser.userId, item.fixedVideoStreamType]), [
    ['fixture', 'main'],
  ])
})

await test('an audio-only cohost republishes audience audio without changing the picture', async () => {
  const h = harness({
    getLiveInteraction: async () => ({ data: { status: 'live', participants: h.state.participants.value, screen_presenter_id: '' } }),
    document: { hidden: false, removeEventListener() {}, getElementById: () => null },
  })
  h.sdk.muteRemoteAudio = async () => {}
  h.sdk.updatePlugin = async () => h.calls.push('mix')
  h.state.setSession(session())
  h.state.setRtc(h.sdk)
  h.state.setClient('live')
  h.state.cameraEnabled.value = true
  await h.state.syncModeration()
  const before = h.calls.filter(item => item === 'mix').length
  h.state.participants.value = [{ user_id: 'voice', rtc_user_id: 'voice-rtc', status: 'active', name: '只说话' }]
  await h.state.syncModeration()
  assert.equal(h.calls.filter(item => item === 'mix').length, before + 1)
  const mix = h.state.mixOptions(session()).mix
  assert.deepEqual(mix.videoLayoutList.map(item => item.fixedVideoUser.userId), ['fixture'])
  assert.deepEqual(mix.audioMixUserList.map(item => item.userId), ['fixture', 'voice-rtc'])
})

await test('only the guest the host approved can take the picture', async () => {
  const h = harness()
  h.state.cameraEnabled.value = true
  h.state.participants.value = [
    { user_id: 'first', rtc_user_id: 'first-rtc', status: 'active', screen_status: 'none', name: '先连上' },
    { user_id: 'guest', rtc_user_id: 'guest-rtc', status: 'active', screen_status: 'approved', name: '被同意' },
  ]
  h.state.presenterId.value = 'guest'
  h.state.remoteMainVideo.value = ['first-rtc', 'guest-rtc']
  const layout = h.state.mixOptions(session()).mix.videoLayoutList
  assert.deepEqual(layout.map(item => item.fixedVideoUser.userId), ['guest-rtc'])
})

await test('a guest camera replaces screen share and the host picture', async () => {
  const h = harness()
  h.state.cameraEnabled.value = true
  h.state.screenSharing.value = true
  h.state.participants.value = [{ user_id: 'guest', rtc_user_id: 'guest-rtc', status: 'active', screen_status: 'active', name: '主讲' }]
  h.state.presenterId.value = 'guest'
  h.state.remoteMainVideo.value = ['guest-rtc']
  const layout = h.state.mixOptions(session()).mix.videoLayoutList
  assert.deepEqual(layout.map(item => [item.fixedVideoUser.userId, item.fixedVideoStreamType, item.zOrder]), [
    ['guest-rtc', 'main', 1],
  ])
})

await test('a guest screen track that arrives after approval is mixed again', async () => {
  const h = harness({
    getLiveInteraction: async () => ({ data: { status: 'live', screen_presenter_id: 'guest', participants: [
      { user_id: 'guest', rtc_user_id: 'guest-rtc', status: 'active', screen_status: 'active', name: '主讲' },
    ] } }),
    document: { hidden: false, removeEventListener() {}, getElementById: (id) => id === 'live-guest-screen' ? { id } : null },
  })
  h.sdk.muteRemoteAudio = async () => {}
  h.sdk.updatePlugin = async () => h.calls.push('mix')
  h.sdk.startRemoteVideo = async () => {}
  h.sdk.stopRemoteVideo = async () => {}
  h.state.setSession(session())
  h.state.setRtc(h.sdk)
  h.state.setClient('live')
  h.state.cameraEnabled.value = true
  await h.state.syncModeration()
  const before = h.calls.filter((item) => item === 'mix').length
  assert.ok(before >= 1)
  h.state.noteRemoteMainVideo('guest-rtc', 'sub', true)
  for (let i = 0; i < 8; i += 1) await Promise.resolve()
  assert.equal(h.calls.filter((item) => item === 'mix').length, before + 1)
  assert.deepEqual(h.state.mixOptions(session()).mix.videoLayoutList.map((item) => [item.fixedVideoUser.userId, item.fixedVideoStreamType]), [
    ['fixture', 'main'],
    ['guest-rtc', 'sub'],
  ])
})

await test('an approved guest screen share covers the host camera', async () => {
  const h = harness()
  h.state.cameraEnabled.value = true
  h.state.participants.value = [{ user_id: 'guest', rtc_user_id: 'guest-rtc', status: 'active', screen_status: 'active', name: '主讲' }]
  h.state.presenterId.value = 'guest'
  const layout = h.state.mixOptions(session()).mix.videoLayoutList
  assert.deepEqual(layout.map(item => [item.fixedVideoUser.userId, item.fixedVideoStreamType, item.zOrder]), [
    ['fixture', 'main', 1],
    ['guest-rtc', 'sub', 2],
  ])
})

await test('the host camera replaces the host screen share', async () => {
  const h = harness()
  h.state.cameraEnabled.value = true
  h.state.screenSharing.value = true
  const layout = h.state.mixOptions(session()).mix.videoLayoutList
  assert.deepEqual(layout.map(item => [item.fixedVideoUser.userId, item.fixedVideoStreamType]), [
    ['fixture', 'main'],
  ])
})

await test('host preview shows the guest camera as the picture viewers get', async () => {
  const h = harness({
    getLiveInteraction: async () => ({ data: { status: 'live', screen_presenter_id: 'cam', participants: [
      { user_id: 'voice', rtc_user_id: 'voice-rtc', status: 'active', name: '只说话' },
      { user_id: 'cam', rtc_user_id: 'cam-rtc', status: 'active', screen_status: 'approved', name: '有画面' },
    ] } }),
    document: { hidden: false, removeEventListener() {}, getElementById: (id) => id === 'live-guest-camera' ? { id } : null },
  })
  h.sdk.muteRemoteAudio = async () => {}
  h.sdk.updatePlugin = async (_name, options) => h.calls.push(['mix', options.mix.videoLayoutList.map(item => item.fixedVideoUser.userId)])
  h.sdk.startRemoteVideo = async (value) => h.calls.push(['remote', value.userId, value.streamType, value.view && value.view.id])
  h.sdk.stopRemoteVideo = async () => h.calls.push('stop-remote')
  h.state.setSession(session())
  h.state.setRtc(h.sdk)
  h.state.setClient('live')
  h.state.cameraEnabled.value = true
  h.state.remoteMainVideo.value = ['cam-rtc']
  await h.state.syncModeration()
  assert.deepEqual(h.calls.filter(item => Array.isArray(item)), [
    ['mix', ['cam-rtc']],
    ['remote', 'cam-rtc', 'main', 'live-guest-camera'],
  ])
})

await test('starting and unknown snapshots do not destroy a preparing publisher', async () => {
  for (const status of ['starting', undefined, 'unexpected']) {
    const h = harness({ getLiveInteraction: async () => ({ data: { status } }) })
    h.state.setSession(session()); h.state.setRtc(h.sdk)
    await h.state.syncModeration()
    assert.equal(h.state.liveSession.value.stream_id, 'live_fixture')
    assert.equal(h.state.getRtc(), h.sdk)
    assert.equal(h.calls.includes('destroy'), false)
  }
})
await test('explicit terminal snapshot cleans up current session', async () => {
  const h = harness({ getLiveInteraction: async () => ({ data: { status: 'stopped' } }) })
  h.state.setSession(session()); h.state.setRtc(h.sdk)
  await h.state.syncModeration()
  assert.equal(h.state.liveSession.value, null); assert.ok(h.calls.includes('destroy'))
})
await test('late terminal snapshot cannot remove a new stream or new attempt', async () => {
  for (const sameStream of [false, true]) {
    const response = deferred(); const h = harness({ getLiveInteraction: () => response.promise })
    h.state.setSession(session()); const request = h.state.syncModeration()
    h.state.setSession(session(sameStream ? 'live_fixture' : 'live_new')); h.state.setAttempt(1)
    response.resolve({ data: { status: 'stopped' } }); await request
    assert.ok(h.state.liveSession.value); assert.equal(h.calls.includes('destroy'), false)
  }
})
await test('realtime ready during startup preserves starting and reaches /ready', async () => {
  const h = harness(); h.state.enable()
  const enter = deferred(); h.sdk.enterRoom = () => enter.promise
  // Use the actual subscription callback while /start has only created starting.
  const pending = h.state.beginLive()
  for (let i = 0; i < 12; i++) await Promise.resolve()
  assert.equal(typeof h.listeners.get('ready'), 'function')
  h.listeners.get('ready')()
  for (let i = 0; i < 5; i++) await Promise.resolve()
  assert.equal(h.state.liveSession.value.stream_id, 'live_fixture')
  assert.equal(h.calls.includes('destroy'), false)
  enter.resolve()
  await pending
  assert.equal(h.state.clientState.value, 'live')
  assert.ok(h.calls.includes('ready')); assert.equal(h.calls.includes('stop'), false)
})
await test('cancelled enterRoom completion never starts capture or publication', async () => {
  const enter = deferred(); const h = harness(); h.state.enable()
  h.sdk.enterRoom = () => enter.promise
  const pending = h.state.beginLive()
  for (let i = 0; i < 12; i++) await Promise.resolve()
  h.unmount(); enter.resolve(); await pending
  assert.equal(h.calls.includes('audio'), false); assert.equal(h.calls.includes('publish'), false)
  assert.equal(h.calls.includes('ready'), false)
})
await test('unconfirmed stop retains session and requires read-only state check', async () => {
  const h = harness({ stopLive: async () => { throw new Error('timeout') } })
  h.state.enable(); h.state.setSession(session()); h.state.setStage('publish')
  await h.state.failPublisherStart(new Error('WebRTC timeout'), session(), 0)
  assert.ok(h.state.liveSession.value); assert.equal(h.state.needsLiveRefresh.value, true)
  assert.ok(h.calls.includes('list')); assert.match(h.state.publisherNotice.value, /尚未确认/)
  await h.state.beginLive(); await h.state.resumeLive()
  assert.equal(h.calls.includes('start'), false); assert.equal(h.calls.includes('create-sdk'), false)
})
await test('confirmed cleanup clears session and refreshes list', async () => {
  const h = harness(); h.state.setSession(session()); h.state.setStage('connect')
  await h.state.failPublisherStart(new Error('network'), session(), 0)
  assert.equal(h.state.liveSession.value, null); assert.equal(h.state.needsLiveRefresh.value, false)
  assert.deepEqual(h.calls.filter(item => ['stop', 'list'].includes(item)), ['stop', 'list'])
})
await test('unknown create outcome cannot automatically create another broadcast', async () => {
  let creates = 0
  const h = harness({ startLive: async () => { creates++; throw new Error('timeout') } }); h.state.enable()
  await h.state.beginLive(); await h.state.beginLive()
  assert.equal(creates, 1); assert.equal(h.state.needsLiveRefresh.value, true)
  await h.state.checkLiveState()
  assert.equal(h.state.needsLiveRefresh.value, false)
  assert.equal(creates, 1)
})
await test('late /start after page exit cannot install publisher state', async () => {
  const response = deferred(); const h = harness({ startLive: () => response.promise }); h.state.enable()
  const pending = h.state.beginLive(); h.unmount(); response.resolve({ data: session() }); await pending
  assert.equal(h.state.liveSession.value, null); assert.equal(h.calls.includes('create-sdk'), false)
})
await test('old SDK cleanup is a barrier and cannot destroy replacement SDK', async () => {
  const exit = deferred(); const h = harness(); h.state.enable(); h.state.setRtc(h.sdk)
  h.sdk.exitRoom = () => exit.promise
  const cleanup = h.state.destroyPublisher(); assert.equal(h.state.getRtc(), null)
  const pending = h.state.beginLive()
  for (let i = 0; i < 15; i++) await Promise.resolve()
  assert.equal(h.calls.includes('create-sdk'), false)
  exit.resolve(); await cleanup; await pending
  assert.equal(h.state.clientState.value, 'live')
  assert.ok(h.calls.indexOf('destroy') < h.calls.indexOf('create-sdk'))
})
await test('safe stage evidence persists without raw SDK error or signatures', async () => {
  const h = harness(); h.state.setStage('publish')
  await h.state.failPublisherStart({ code: '0x4004', name: 'TRTCError', message: 'secret-userSig https://host/?txSecret=secret' }, null, 0)
  const record = h.storage.get('LastLivePublishError')
  assert.deepEqual(Object.keys(record).sort(), ['time', 'stage', 'errorCode', 'serverErrorCode', 'errorName'].sort())
  assert.equal(record.stage, 'publish'); assert.equal(record.errorCode, 16388)
  assert.doesNotMatch(JSON.stringify(record), /secret|userSig|https/)
  const malicious = helpers.livePublisherDiagnostic('secret-stage', { code: 'https://secret', name: 'secret-name' })
  assert.equal(malicious.stage, 'unknown'); assert.equal(malicious.errorCode, null); assert.equal(malicious.errorName, 'unknown')
  const embedded = helpers.livePublisherDiagnostic('publish', new Error('[CDNStreaming] server failed errCode: -123 errMsg: https://host/?txSecret=secret'))
  assert.equal(embedded.errorCode, -123); assert.doesNotMatch(JSON.stringify(embedded), /secret|https/)
  const providerError = { code: 5999, name: 'RtcError', message: '[CDNStreaming] server failed: start mix errCode: -102083 errMsg: Please enable relayed-push https://host/?txSecret=secret' }
  const wrapped = helpers.livePublisherDiagnostic('publish', providerError)
  assert.equal(wrapped.errorCode, 5999); assert.equal(wrapped.serverErrorCode, -102083); assert.equal(wrapped.errorName, 'RtcError')
  assert.doesNotMatch(JSON.stringify(wrapped), /secret|https/)
  assert.match(helpers.livePublisherFailure('publish', providerError), /转推尚未开通/)
  assert.doesNotMatch(helpers.livePublisherFailure('connect', providerError), /转推尚未开通/)
})
await test('late old subscription settles before reusing the same channel', async () => {
  const first = deferred(); const events = []; let subscriptions = 0
  const h = harness({ realtime: {
    on: () => () => {}, isConnected: () => true,
    subscribe: async () => {
      subscriptions++; events.push(`subscribe-${subscriptions}`)
      if (subscriptions === 1) await first.promise
      return () => events.push('unsubscribe-old')
    },
  } })
  h.state.setSession(session())
  const old = h.state.subscribeLiveRealtime('live_fixture')
  await Promise.resolve(); h.state.setAttempt(1)
  const replacement = h.state.subscribeLiveRealtime('live_fixture')
  await Promise.resolve(); assert.equal(subscriptions, 1)
  first.resolve(); await Promise.all([old, replacement])
  assert.deepEqual(events, ['subscribe-1', 'unsubscribe-old', 'subscribe-2'])
})
await test('actual startup failures record connect/audio/publish/ready stage', async () => {
  for (const stage of ['connect', 'audio', 'publish', 'ready']) {
    const failure = () => { throw Object.assign(new Error('network timeout fixture'), { code: 123 }) }
    const h = harness(stage === 'ready' ? { markLiveReady: failure } : {}); h.state.enable()
    if (stage === 'connect') h.sdk.enterRoom = failure
    if (stage === 'audio') h.sdk.startLocalAudio = failure
    if (stage === 'publish') h.sdk.startPlugin = failure
    await h.state.beginLive()
    assert.equal(h.storage.get('LastLivePublishError').stage, stage)
    assert.equal(h.state.starting.value, false)
  }
})

await test('new desktop publisher uses the owned facade while retaining start-ready contracts', async () => {
  const requests = []
  const h = harness({
    startLive: () => assert.fail('desktop must not call legacy start'),
    markLiveReady: () => assert.fail('desktop must not call legacy ready'),
    createDesktopMediaBusiness: () => ({
      get: async (url, data) => { requests.push(['get', url, data]); return { data: url.endsWith('/interaction') ? { status: 'starting' } : [] } },
      post: async (url, data) => { requests.push(['post', url, data]); return { data: url.endsWith('/start') ? session() : { status: 'live' } } },
      dispose() {},
    }),
  }, { desktopMode: true })
  h.state.enable(); await h.state.beginLive()
  assert.equal(h.state.clientState.value, 'live')
  assert.deepEqual(requests.find(([, url]) => url.endsWith('/start')), ['post', '/front/api/live/start', { title: 'LINKX 直播', push_farm: 0 }])
  assert.deepEqual(requests.find(([, url]) => url.endsWith('/ready')), ['post', '/front/api/live/ready', { live_id: 1, stream_id: 'live_fixture' }])
  assert.ok(h.calls.includes('publish'))
})

await test('desktop account/session change after start response cannot acquire media or mark ready', async () => {
  let currentSession = 'fixture-session'
  const response = deferred(), writes = []
  const h = harness({
    getAuthSessionID: () => currentSession,
    createDesktopMediaBusiness: () => ({
      get: async () => ({ data: [] }),
      post: (url) => { writes.push(url); return response.promise }, dispose() {},
    }),
  }, { desktopMode: true })
  h.state.enable(); const pending = h.state.beginLive()
  for (let index = 0; index < 8; index++) await Promise.resolve()
  assert.deepEqual(writes, ['/front/api/live/start']); currentSession = 'other-session'
  response.resolve({ data: session() }); await pending
  assert.deepEqual(writes, ['/front/api/live/start'])
  assert.equal(h.calls.includes('create-sdk'), false); assert.equal(h.calls.includes('audio'), false); assert.equal(h.state.liveSession.value, null)
})

console.log(`Live publisher lifecycle: PASS (${checks} regression groups)`)
