import assert from 'node:assert/strict'

// Explicit real staging transport acceptance, NOT a fake RTC implementation.
// The caller owns fresh browser contexts, exact host/WebSocket allowlists and
// Chromium fake-device flags. This helper never opens a physical capture device,
// logs credentials, fetches APIs directly, substitutes responses or retries calls.
// Install before navigation a read-only __linkxRTCProbe with fakeDevices:true and
// snapshot(): [{id,connectionState,stats:[native getStats white-listed fields]}].
const CALL_PATH = '/front/api/call/'
const ROUTE = '**/front/api/call/**'
const SAFE_ORIGINS = new Set(['http://127.0.0.1:5173', 'http://localhost:5173', 'https://test.linkx.buzz'])
const FIELDS = ['bytesSent', 'bytesReceived', 'packetsSent', 'packetsReceived', 'framesEncoded', 'framesDecoded', 'totalAudioEnergy', 'audioLevel']
const pause = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds))

class PendingCall extends Error {
  constructor(reason) { super(reason); this.name = 'PendingCall' }
}

// Classification is not a network allowlist. The runner still blocks disallowed
// URLs. Only exact, independently identified non-RTC requests are non-fatal;
// Unknown destinations are rejected by the runner. Allowed SDK endpoint
// failures remain recorded while native fallback has a bounded recovery window.
export function stagingCallNetworkFailure(rawURL, { websocket = false, method = 'GET', resourceType = '' } = {}) {
  let url
  try { url = new URL(rawURL) } catch { return { critical: true, kind: 'unidentified-network' } }
  if (url.username || url.password) return { critical: true, kind: 'unidentified-network' }
  if (websocket) {
    if (['ws://127.0.0.1:5173', 'ws://localhost:5173'].includes(url.origin) && url.pathname === '/') return { critical: false, kind: 'local-vite-hmr' }
    return { critical: true, kind: 'signalling-websocket' }
  }
  if (url.origin === 'https://cn-shanghai-aliyun-cloudauth.oss-cn-shanghai.aliyuncs.com' && url.pathname === '/web_sdk_js/jsvm_all.js' && method === 'GET' && resourceType === 'script') return { critical: false, kind: 'blocked-legacy-cloudauth-script' }
  if (url.origin === 'https://yun.tim.qq.com' && url.pathname === '/v5/AVQualityReportSvc/C2S' && method === 'POST') return { critical: false, kind: 'rtc-quality-telemetry' }
  if (url.pathname.startsWith(CALL_PATH)) return { critical: true, kind: 'call-business-api' }
  if (SAFE_ORIGINS.has(url.origin)) return { critical: false, kind: 'other-first-party-request' }
  return { critical: true, kind: 'unknown-or-rtc-provider' }
}

// Export the pure measurement gate for offline tests; require a stable stats ID
// in the same peer connection, so a reconnect/new cumulative counter cannot be
// mistaken for an increment of a previously observed transport.
export function stagingCallTransportDelta(before, after) {
  const previous = new Map()
  for (const pc of before || []) for (const row of pc.stats || []) previous.set(`${pc.id}:${row.id}`, row)
  const result = { inbound: { audio: false, video: false }, outbound: { audio: false, video: false }, samples: [] }
  for (const pc of after || []) {
    if (pc.connectionState !== 'connected') continue
    for (const row of pc.stats || []) {
      if (!['inbound-rtp', 'outbound-rtp'].includes(row.type) || !['audio', 'video'].includes(row.kind)) continue
      const old = previous.get(`${pc.id}:${row.id}`)
      if (!old || old.type !== row.type || old.kind !== row.kind) continue
      const direction = row.type === 'inbound-rtp' ? 'inbound' : 'outbound'
      const bytes = direction === 'inbound' ? 'bytesReceived' : 'bytesSent'
      const packets = direction === 'inbound' ? 'packetsReceived' : 'packetsSent'
      const frames = direction === 'inbound' ? 'framesDecoded' : 'framesEncoded'
      const difference = key => Number.isFinite(row[key]) && Number.isFinite(old[key]) ? row[key] - old[key] : null
      const sample = { direction, kind: row.kind, bytes: difference(bytes), packets: difference(packets) }
      if (row.kind === 'video') sample.frames = difference(frames)
      if (row.kind === 'audio') sample.audioEnergy = difference('totalAudioEnergy')
      result.samples.push(sample)
      if (sample.bytes > 0 && sample.packets > 0 && (row.kind !== 'video' || sample.frames > 0)) result[direction][row.kind] = true
    }
  }
  result.passed = ['inbound', 'outbound'].every(direction => result[direction].audio && result[direction].video)
  return result
}

async function readCall(page) {
  return page.evaluate(() => {
    let store
    for (const selector of ['#desktop-call-surface', '.desktop-messages']) {
      for (let instance = document.querySelector(selector)?.__vueParentComponent; instance; instance = instance.parent) {
        if (instance.setupState?.callStore) { store = instance.setupState.callStore; break }
      }
      if (store) break
    }
    if (!store) return null
    const safeFeedback = value => String(value || '').replace(/(?:https?|wss?):\/\/[^\s)]+/g, '[URL]').replace(/[A-Za-z0-9+/_=.-]{24,}/g, '[ID]').slice(0, 250)
    return { status: store.status, active: Boolean(store.isActive), accepting: Boolean(store.accepting), muted: Boolean(store.muted), camera: Boolean(store.cameraEnabled), direction: store.direction, peer: String(store.peer?.userID || ''), roomName: String(store.roomName || ''), callUUID: String(store.callUUID || ''), callType: store.callType, provider: store.mediaProvider, audio: Boolean(store.hasRemoteAudio), mediaError: Boolean(store.microphoneError || store.connectionError), feedback: [safeFeedback(store.microphoneError), safeFeedback(store.connectionError)].filter(Boolean) }
  })
}

async function assertOwner(client) {
  const identity = await client.page.evaluate(() => {
    for (let instance = document.querySelector('.pc-workspace')?.__vueParentComponent; instance; instance = instance.parent) {
      const state = instance.setupState
      if (typeof state?.getLoginUserIDSync === 'function') return { business: String(state.getIMUserID()), sdk: String(state.getLoginUserIDSync()), ready: state.isIMSessionReady() }
    }
    return null
  })
  assert.deepEqual(identity, { business: String(client.record.userID), sdk: String(client.record.userID), ready: true }, 'Test identity must still own both business and SDK sessions')
}

async function readProbe(page) {
  return page.evaluate(async fields => {
    const probe = window.__linkxRTCProbe
    if (!probe || probe.fakeDevices !== true || typeof probe.snapshot !== 'function') return null
    const values = await probe.snapshot()
    if (!Array.isArray(values)) return null
    return values.map(pc => ({ id: String(pc.id).slice(0, 100), connectionState: String(pc.connectionState), stats: (Array.isArray(pc.stats) ? pc.stats : []).map(row => ({
      id: String(row.id).slice(0, 150), type: String(row.type), kind: String(row.kind || row.mediaType || ''),
      ...Object.fromEntries(fields.filter(key => Number.isFinite(row[key])).map(key => [key, row[key]])),
    })).filter(row => ['inbound-rtp', 'outbound-rtp'].includes(row.type)) }))
  }, FIELDS)
}

async function renderedMedia(page) {
  return page.evaluate(() => {
    const measure = selector => {
      const video = document.querySelector(selector)
      return video ? { readyState: video.readyState, width: video.videoWidth, height: video.videoHeight, paused: video.paused, renderedFrames: video.getVideoPlaybackQuality?.().totalVideoFrames ?? null } : null
    }
    const layout = Object.fromEntries(['#desktop-call-surface', '.video-stage', '#local-call-video', '#remote-call-video', '.call-info', '.call-brand', '.call-controls'].map(selector => {
      const element = document.querySelector(selector), rect = element?.getBoundingClientRect(), style = element && getComputedStyle(element)
      return [selector, rect ? { x:rect.x, y:rect.y, width:rect.width, height:rect.height, right:rect.right, bottom:rect.bottom, position:style.position, left:style.left, transform:style.transform, inline:element.getAttribute('style') } : null]
    }))
    return { surface: Boolean(document.querySelector('#desktop-call-surface.is-video-call')), local: measure('#local-call-video video'), remote: measure('#remote-call-video video'), layout }
  })
}

export async function runStagingCall({ a, b, report, shot, run, openPeer }) {
  assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1', 'Explicit staging acceptance opt-in required')
  assert.deepEqual([a?.record?.account, b?.record?.account].sort(), ['flutter-test-0312-a', 'flutter-test-0312-b'])
  assert.ok(a.record.userID && b.record.userID && String(a.record.userID) !== String(b.record.userID), 'Only two independent dedicated test IDs are permitted')
  assert.match(String(run), /^[A-Za-z0-9T_.:-]{8,60}$/)
  assert.equal(typeof openPeer, 'function')
  const clients = [[a, b, 'a'], [b, a, 'b']]
  for (const [client] of clients) assert.ok(client.context && SAFE_ORIGINS.has(new URL(client.page.url()).origin), 'Only the explicit staging runner is allowed')
  let stage = 'preflight', roomName = '', callUUID = '', startRequested = false, fatal = null, cleaned = false, cleanupStarted = false
  const writes = { initiate: 0, accept: 0, reject: 0, getToken: 0, end: 0, signal: 0 }
  const blocked = [], api = [], providerErrors = [], disposers = []
  const endAcknowledged = new Set()
  let result, failure
  const failPending = reason => { fatal ||= new PendingCall(reason) }
  const check = () => { if (fatal) throw fatal }
  async function until(read, predicate, timeout, reason) {
    const deadline = Date.now() + timeout
    do { check(); const value = await read(); check(); if (predicate(value)) return value; await pause(250) } while (Date.now() < deadline)
    throw new PendingCall(reason)
  }
  const ownCall = (state, peer, incoming = null) => Boolean(state && state.roomName === roomName && roomName && state.peer === String(peer.record.userID) && state.callType === 'c100' && (!callUUID || !state.callUUID || state.callUUID === callUUID) && (incoming === null || state.direction === (incoming ? 'incoming' : 'outgoing')))

  for (const [client, peer, label] of clients) {
    const guard = async route => {
      const request = route.request(), pathname = new URL(request.url()).pathname
      if (request.method() === 'GET' && [`${CALL_PATH}status`, `${CALL_PATH}records`].includes(pathname)) return route.fallback()
      let body
      try { body = request.postDataJSON() } catch { body = null }
      let action = ''
      if (request.method() === 'POST' && body && typeof body === 'object') {
        if (!fatal && startRequested && label === 'a' && !roomName && writes.initiate === 0 && pathname === `${CALL_PATH}initiate` && String(body.userID) === String(peer.record.userID) && body.callType === 'c100' && Number(body.maxParticipants) === 2) action = 'initiate'
        if (roomName && String(body.roomName || '') === roomName) {
          if (!fatal && !cleanupStarted && label === 'b' && writes.accept === 0 && pathname === `${CALL_PATH}respond` && body.action === 'accept') action = 'accept'
          if (cleanupStarted && label === 'b' && writes.reject === 0 && pathname === `${CALL_PATH}respond` && body.action === 'reject') action = 'reject'
          if (!fatal && !cleanupStarted && pathname === `${CALL_PATH}getToken` && writes.getToken < 6) action = 'getToken'
          // Existing app timeout/end retries may clean up only this exact room.
          if (pathname === `${CALL_PATH}end` && writes.end < 4) action = 'end'
          if (pathname === `${CALL_PATH}signal` && body.action === 'no_reply' && String(body.recvID) === String(peer.record.userID) && writes.signal < 2) action = 'signal'
        }
      }
      if (!action) { blocked.push({ client: label, path: pathname, method: request.method() }); failPending('Call safety guard rejected an unexpected write; no scope expansion or replay'); return route.abort('blockedbyclient') }
      writes[action]++
      return route.fallback()
    }
    await client.context.route(ROUTE, guard)
    disposers.push(() => client.context.unroute(ROUTE, guard))
    const response = async response => {
      const pathname = new URL(response.url()).pathname
      if (!pathname.startsWith(CALL_PATH)) return
      try {
        const payload = await response.json()
        const success = response.status() === 200 && payload?.code !== null && payload?.code !== undefined && [0, 200].includes(Number(payload.code))
        api.push({ client: label, path: pathname, status: response.status(), code: Number(payload?.code) })
        if (!success) { failPending('Real call API rejected the operation'); return }
        if (label === 'a' && pathname === `${CALL_PATH}initiate` && writes.initiate === 1) {
          const data = payload?.data
          if (!data?.roomName || typeof data.roomName !== 'string') { failPending('Call initiate ACK did not identify a room'); return }
          roomName = data.roomName; callUUID = String(data.callUUID || '')
        }
        if (pathname === `${CALL_PATH}end`) {
          const body = response.request().postDataJSON()
          if (String(body?.roomName) === roomName) endAcknowledged.add(label)
        }
        if (cleanupStarted && pathname === `${CALL_PATH}respond`) {
          const body = response.request().postDataJSON()
          if (String(body?.roomName) === roomName && body?.action === 'reject') endAcknowledged.add(label)
        }
      } catch { failPending('Call API returned an unreadable response') }
    }
    const requestFailed = request => {
      const url = new URL(request.url()), error = request.failure()?.errorText || ''
      const classification = stagingCallNetworkFailure(request.url(), { method: request.method(), resourceType: request.resourceType() })
      providerErrors.push({ client: label, origin: url.origin, path: url.pathname, error: String(error).slice(0, 100), ...classification })
      // A single provider endpoint can fail while the real SDK recovers on a
      // backup. Preserve every error but judge transport by bounded native
      // packet/frame measurements. Business-call rejection remains fatal.
      if (url.pathname.startsWith(CALL_PATH)) failPending('Call business request failed')
    }
    const socket = socket => {
      socket.on('socketerror', () => {
        const classification = stagingCallNetworkFailure(socket.url(), { websocket: true })
        providerErrors.push({ client: label, origin: new URL(socket.url()).origin, websocket: true, ...classification })
      })
    }
    client.page.on('response', response); client.page.on('requestfailed', requestFailed); client.page.on('websocket', socket)
    disposers.push(() => { client.page.off('response', response); client.page.off('requestfailed', requestFailed); client.page.off('websocket', socket) })
  }

  try {
    await openPeer(a, b.record); await openPeer(b, a.record)
    await assertOwner(a); await assertOwner(b)
    const baseline = await Promise.all(clients.map(async ([client]) => {
      const state = await readCall(client.page)
      if (!state || state.active) throw new PendingCall('Existing or uninspectable call context; no call was started')
      const probe = await readProbe(client.page)
      if (!probe) throw new PendingCall('Read-only RTC observer with fake-device declaration is required')
      if (probe.some(pc => ['connected', 'connecting'].includes(pc.connectionState))) throw new PendingCall('Existing RTC transport must not be mixed into this test')
      return new Set(probe.map(pc => pc.id))
    }))
    stage = 'outgoing'
    await a.page.bringToFront(); await assertOwner(a)
    check()
    startRequested = true
    await a.page.getByRole('button', { name: '发起视频通话', exact: true }).click()
    await until(() => readCall(a.page), state => ownCall(state, b, false) && state.active, 30000, 'Outgoing room was not confirmed')
    stage = 'incoming'
    await b.page.bringToFront()
    await until(() => readCall(b.page), state => ownCall(state, a, true) && state.status === 'ringing', 20000, 'Matching incoming video call did not appear')
    await assertOwner(b); check()
    await shot(b.page, 'call-incoming-b')
    const denyFirstCapture = process.env.LINKX_STAGING_DENY_CAPTURE_ONCE === '1'
    if (denyFirstCapture) {
      await b.context.clearPermissions()
      await b.context.grantPermissions([], { origin: new URL(b.page.url()).origin })
      const permissions = await b.page.evaluate(() => Promise.all(['camera','microphone'].map(async name => (await navigator.permissions.query({ name })).state)))
      assert.deepEqual(permissions, ['denied','denied'], 'Native browser permissions must actually be denied before the failure test')
    }
    await b.page.locator('#desktop-call-surface .incoming-actions .round-action.accept').click()
    if (denyFirstCapture) {
      stage = 'permission-recovery'
      const denied = await until(() => readCall(b.page), state => ownCall(state, a, true) && state.status === 'connection_failed' && state.mediaError, 10000, 'Denied camera/microphone permission did not produce recoverable feedback')
      assert.ok(denied.feedback.every(text => !/[A-Za-z]{3}/.test(text)), 'Device failure feedback must be Chinese, not SDK diagnostics')
      assert.equal(writes.accept, 0, 'Denied local permission must not accept the invitation on the server')
      await shot(b.page, 'call-permission-denied-b')
      await b.context.grantPermissions(['camera','microphone'], { origin: new URL(b.page.url()).origin })
      await b.page.locator('#desktop-call-surface .media-health-banner .connection-retry-button').click()
    }
    stage = 'connected'
    for (const [client, peer] of clients) await until(() => readCall(client.page), state => ownCall(state, peer) && state.status === 'connected' && state.audio && !state.mediaError, 30000, 'RTC did not establish both remote media states')
    for (const [client] of clients) {
      await client.page.bringToFront()
      const unlock = client.page.locator('#desktop-call-surface .audio-unlock-banner')
      if (await unlock.isVisible()) { check(); await unlock.click() }
    }
    stage = 'controls'
    await a.page.bringToFront()
    const showControls = () => a.page.locator('#desktop-call-surface .video-stage').click({ position: { x: 8, y: 8 } })
    await showControls()
    await a.page.locator('.call-controls .round-action').filter({ hasText: /^静音$/ }).click()
    await until(() => readCall(a.page), state => state?.muted, 5000, 'Mute did not update the actual call state')
    await a.page.locator('.call-controls .round-action').filter({ hasText: '取消静音' }).click()
    await until(() => readCall(a.page), state => state && !state.muted, 5000, 'Unmute did not recover')
    await a.page.locator('.call-controls .round-action').filter({ hasText: /^摄像头$/ }).click()
    await until(async () => ({ state: await readCall(a.page), capture: await a.page.evaluate(() => window.__linkxRTCProbe.captureSnapshot()) }), value => value.state && !value.state.camera && value.capture.tracks.filter(track => track.kind === 'video').every(track => track.readyState === 'ended'), 5000, 'Camera-off must release owned video capture, not merely hide the preview')
    await a.page.locator('.call-controls .round-action').filter({ hasText: /^摄像头$/ }).click()
    await until(() => readCall(a.page), state => state?.camera && !state.mediaError, 10000, 'Camera-on did not recover')
    await a.page.locator('.pc-nav-item').filter({ hasText: '消息' }).click()
    await until(() => readCall(a.page), state => ownCall(state, b, false) && state.status === 'connected', 5000, 'Navigating to messages lost the call')
    await a.page.locator('.pc-session-banner button').filter({ hasText: '返回会话' }).click()
    await a.page.locator('#desktop-call-surface').waitFor({ state: 'visible' })
    const controls = { muteUnmute: true, cameraOffReleasesCapture: true, cameraOn: true, navigateAndReturn: true, permissionDeniedRecovery: denyFirstCapture }
    stage = 'transport-measurement'
    const snapshots = async () => Promise.all(clients.map(async ([client], index) => {
      const rows = await readProbe(client.page)
      if (!rows) throw new PendingCall('RTC observer became unavailable')
      return rows.filter(pc => !baseline[index].has(pc.id))
    }))
    const first = await until(snapshots, states => states.every(rows => {
      const samples = stagingCallTransportDelta(rows, rows).samples
      return ['inbound', 'outbound'].every(direction => ['audio', 'video'].every(kind => samples.some(row => row.direction === direction && row.kind === kind && row.bytes !== null && row.packets !== null && (kind !== 'video' || row.frames !== null))))
    }), 15000, 'Native WebRTC stats are unavailable for one or more audio/video directions')
    const sampledAt = Date.now()
    await pause(4000); check()
    const measurements = await until(async () => {
      const next = await snapshots()
      return next.map((rows, index) => stagingCallTransportDelta(first[index], rows))
    }, states => states.every(state => state.passed), 15000, 'Audio/video packet or encoded/decoded frame increments were not confirmed in both directions')
    const holdMilliseconds = Number(process.env.LINKX_STAGING_CALL_HOLD_MS || 0)
    assert.ok(Number.isInteger(holdMilliseconds) && holdMilliseconds >= 0 && holdMilliseconds <= 120000, 'Call stability hold must be explicitly bounded to two minutes')
    let holdMeasurements = null
    if (holdMilliseconds) {
      const beforeHold = await snapshots(), untilAt = Date.now() + holdMilliseconds
      report('accepted call stability interval started', { holdMilliseconds })
      while (Date.now() < untilAt) {
        await pause(Math.min(5000, untilAt - Date.now())); check()
        for (const [client, peer] of clients) {
          const state = await readCall(client.page)
          assert.ok(ownCall(state, peer) && state.active && state.status === 'connected', 'An accepted call must not be ended by the pending-invitation expiry worker')
        }
      }
      holdMeasurements = (await snapshots()).map((rows,index) => stagingCallTransportDelta(beforeHold[index],rows))
      assert.ok(holdMeasurements.every(value=>value.passed), 'Both audio/video directions must continue across the stability interval')
    }
    for (const [client] of clients) await client.page.locator('#desktop-call-surface .video-stage').click({ position:{x:8,y:8} })
    const media = await Promise.all(clients.map(([client]) => renderedMedia(client.page)))
    const assertLayout = (view, width) => {
      const surface=view.layout['#desktop-call-surface']
      assert.ok(surface && surface.x>=0 && surface.right<=width+1, 'Embedded call surface must fit the PC content column, not 100vw')
      for(const selector of ['#local-call-video','.call-brand','.call-info','.call-controls']) {
        const box=view.layout[selector]
        assert.ok(box && box.width>0 && box.x>=surface.x-1 && box.right<=surface.right+1, `${selector} must remain visible within the call surface`)
      }
    }
    for (const view of media) {
      assert.ok(view.surface, 'Desktop video surface must be mounted')
      for (const kind of ['local', 'remote']) assert.ok(view[kind]?.readyState >= 2 && view[kind].width > 0 && view[kind].height > 0 && !view[kind].paused, 'Both actual video elements must render media')
      assertLayout(view,1440)
    }
    for (const [client, peer, label] of clients) {
      await assertOwner(client)
      assert.ok(ownCall(await readCall(client.page), peer), 'Measurement must still belong to this exact test call')
      await shot(client.page, `call-connected-${label}`)
    }
    await a.page.setViewportSize({width:1024,height:768})
    await a.page.locator('#desktop-call-surface .video-stage').click({position:{x:8,y:8}})
    const compactMedia=await renderedMedia(a.page)
    assertLayout(compactMedia,1024)
    await shot(a.page,'call-connected-1024-a')
    check()
    result = { status: 'passed', input: 'Chromium synthetic microphone/camera', realSignalling: true, realRTCTransport: true, physicalDeviceVerified: false, acousticPlaybackVerified: false, latencyVerified: false, controls, sampleMilliseconds: Date.now() - sampledAt, measurements, holdMilliseconds, holdMeasurements, media, compactMedia }
  } catch (error) {
    failure = error
    result = { status: error instanceof PendingCall ? 'pending' : 'failed', stage, reason: error instanceof PendingCall ? error.message : 'Actual call UI or transport assertion failed; inspect this run screenshots', physicalDeviceVerified: false, acousticPlaybackVerified: false, latencyVerified: false }
    result.statesAtFailure = await Promise.all(clients.map(async ([client]) => client.page.isClosed() ? null : readCall(client.page).catch(() => null)))
    for (const [client, , label] of clients) if (!client.page.isClosed()) await shot(client.page, `call-${result.status}-${label}`).catch(() => {})
  } finally {
    cleanupStarted = true
    // No /end request for guessed IDs, unrelated calls or a replaced account.
    if (roomName) {
      for (const [client, peer] of clients) {
        if (client.page.isClosed()) continue
        try {
          await assertOwner(client)
          const state = await readCall(client.page)
          if (!state?.active || !ownCall(state, peer)) continue
          await client.page.bringToFront()
          await client.page.locator('#desktop-call-surface .video-stage').click({ position: { x: 8, y: 8 }, timeout: 3000 })
          if (!ownCall(await readCall(client.page), peer)) continue
          const incoming = state.direction === 'incoming' && state.status === 'ringing'
          await client.page.locator(`#desktop-call-surface ${incoming ? '.incoming-actions' : '.call-controls'} .round-action.reject`).click({ timeout: 3000 })
          break
        } catch { /* Report cleanup pending; never issue a direct/guessed API end. */ }
      }
      const deadline = Date.now() + 12000
      while (Date.now() < deadline) {
        const states = await Promise.all(clients.map(([client]) => client.page.isClosed() ? null : readCall(client.page).catch(() => null)))
        if (states.every(state => state && !state.active) && endAcknowledged.size > 0) { cleaned = true; break }
        await pause(250)
      }
    } else cleaned = writes.initiate === 0
    if (!result) result = { status: 'failed', stage, reason: 'Call helper did not complete' }
    result.cleanup = { confirmed: cleaned, roomKnown: Boolean(roomName), endAcknowledged: endAcknowledged.size > 0, exactRoomOnly: true }
    result.cleanup.localStates = await Promise.all(clients.map(async ([client]) => client.page.isClosed() ? null : readCall(client.page).catch(() => null)))
    const captureSnapshot = () => Promise.all(clients.map(async ([client]) => client.page.isClosed() ? null : client.page.evaluate(() => window.__linkxRTCProbe?.captureSnapshot?.() || []).catch(() => null)))
    result.capture = await captureSnapshot()
    // SDK-owned (non-custom) capture is released by asynchronous stopLocalVideo.
    // Wait a bounded cleanup window; never count closing the browser as cleanup.
    const captureDeadline = Date.now() + 5000
    while (Date.now() < captureDeadline && !result.capture.every(value => value?.tracks?.every(track => track.readyState === 'ended'))) {
      await pause(100)
      result.capture = await captureSnapshot()
    }
    result.cleanup.captureReleased = result.capture.every(value => value && Array.isArray(value.tracks) && value.tracks.every(track => track.readyState === 'ended'))
    if (!result.cleanup.captureReleased) { result.status = 'failed'; result.reason = 'Owned capture tracks remained live after hangup' }
    result.createdRoomName = roomName || null
    result.writes = writes; result.api = api; result.blocked = blocked; result.providerErrors = providerErrors
    if (!cleaned) { result.status = 'pending'; result.cleanup.followup = 'Inspect only this run call before further testing; no automatic new call or guessed-room cleanup' }
    report('real A/B PC video call transport', result)
    for (const dispose of disposers.reverse()) await Promise.resolve().then(dispose).catch(() => {})
  }
  if (failure && !(failure instanceof PendingCall)) throw new Error(`STAGING_CALL_FAILED_${stage.toUpperCase().replace(/[^A-Z0-9_]/g, '_')}`)
  return result
}
