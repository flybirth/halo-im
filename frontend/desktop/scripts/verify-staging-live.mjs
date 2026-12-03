import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdirSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import path from 'node:path'
import { createInterface } from 'node:readline'
import { chromium } from 'playwright-core'
import { installStagingRTCObserver } from './staging-rtc-observer.mjs'
import { installStagingSyntheticCapture } from './staging-synthetic-capture.mjs'
import { recordLiveApiFailure } from './staging-live-result.mjs'

// Explicit three-client staging acceptance. Never imports a personal browser
// profile, captures a physical device, replaces transport or signs in mobile A.
// Input commands: sample, cohost, mute, unmute, leave, stop.
assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1')
const origin = 'http://127.0.0.1:5173', target = 'https://test.linkx.buzz'
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const run = new Date().toISOString().replace(/[:.]/g, '-')
const artifacts = path.join(frontend, 'dist/desktop-staging-verification')
mkdirSync(artifacts, { recursive: true })
const evidence = path.join(artifacts, `live-${run}.json`)
const title = `LINKX 三端验证 ${run}`
const canvasCapture = process.env.LINKX_STAGING_CANVAS_CAPTURE === '1'
const cleanupTarget = process.env.LINKX_LIVE_CLEANUP_STREAM || ''
const cleanupTitle = process.env.LINKX_LIVE_CLEANUP_TITLE || ''
if (cleanupTarget) {
  assert.match(cleanupTarget, /^live_[a-z0-9]+$/)
  assert.match(cleanupTitle, /^LINKX 三端验证 \d{4}-\d{2}-\d{2}T[0-9Z-]+$/)
}
const result = { run, target, syntheticCapture: canvasCapture ? 'canvas-tone' : 'chromium-fake-device', deviceCaptureAcceptance: false, realTransport: true, stage: 'initializing', events: [], responses: [], blocked: [], failures: [], screenshots: [] }
const save = () => writeFileSync(evidence, JSON.stringify(result, null, 2))
const emit = (event, facts = {}) => { const row = { at: new Date().toISOString(), event, ...facts }; result.events.push(row); save(); console.log(JSON.stringify(row)) }
const hostAllowed = host => ['schedule.cloud-rtc.com', 'schedule.cloud-rtc.net', 'schedule.rtc-web.com', 'schedule.rtc-web.io', 'intl-schedule.cloud-rtc.com', 'web.sdk.qcloud.com', 'web.sdk.tencent.cn', 'web.sdk.cloud.tencent.cn', 'yun.tim.qq.com', 'webrtc-signal-scheduler.tlivesource.com', 'bak-webrtc-signal-scheduler.tlivesource.com', 'zbbf.iesdtpd.cn'].includes(host) || ['.cloud-rtc.com', '.cloud-rtc.net', '.rtc.qcloud.com', '.rtc.qq.com', '.rtc-web.com', '.rtc-web.io', '.tlivewebrtc.com', '.tliveplay.com'].some(suffix => host.endsWith(suffix))
const socketAllowed = u => (u.protocol === 'ws:' && u.origin === origin.replace('http:', 'ws:')) || (u.protocol === 'wss:' && !u.port && (u.hostname === new URL(target).hostname || hostAllowed(u.hostname) || u.hostname === 'webrtc.qq.com'))
const records = JSON.parse(execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', "$ErrorActionPreference='Stop'; $dir=Join-Path $env:LOCALAPPDATA 'linkx-tools\\test-accounts-0312'; $hostRecord=@(Import-Clixml -LiteralPath (Join-Path $dir 'accounts.clixml')) | Where-Object {$_.Account -eq 'flutter-test-0312-b' -and $_.Created}; $guestRecord=@(Import-Clixml -LiteralPath (Join-Path $dir 'meeting-route-account.clixml')) | Where-Object {$_.Account -eq 'flutter-route-20261019' -and $_.Created}; @($hostRecord,$guestRecord) | ForEach-Object { @{account=$_.Account;userID=$_.UserId;password=$_.Credential.GetNetworkCredential().Password} } | ConvertTo-Json -Compress"], { encoding: 'utf8', windowsHide: true }))
assert.deepEqual(records.map(r => r.account), ['flutter-test-0312-b', 'flutter-route-20261019'])
assert.ok(records.every(r => r.userID && r.password))
let browser, host, guest, ownedStream = '', closeRequested = false, finishing = false, input, timeout
const clients = []
function stage(name) { result.stage = name; emit('stage', { name }) }
async function screenshot(client, name) { const file = `live-${run}-${name}.png`; await client.page.screenshot({ path: path.join(artifacts, file), fullPage: true }); result.screenshots.push(file); save() }
async function uiState(client) {
  return client.page.evaluate(() => {
    const node = document.querySelector('.desktop-live-studio,.desktop-live-watch')
    let state
    for (let inst = node?.__vueParentComponent; inst; inst = inst.parent) if (inst.setupState?.clientState !== undefined || inst.setupState?.cohostStatus !== undefined) { state = inst.setupState; break }
    if (!state) return { mounted: false }
    const session = state.liveSession
    return { mounted: true, clientState: state.clientState, loading: state.loading, starting: state.starting, streamID: session?.stream_id || state.streamId || '', canStart: state.canStart, cohostStatus: state.cohostStatus, micJoined: state.micJoined, micMuted: state.micMuted, liveStatus: state.liveStatus, playing: state.playing, needsPlaybackGesture: state.needsPlaybackGesture, microphoneEnabled: state.microphoneEnabled, cameraEnabled: state.cameraEnabled, participantCount: state.participants?.length ?? 0 }
  })
}
async function sample(label = 'sample') {
  for (const client of clients) {
    const facts = await client.page.evaluate(async () => ({ rtc: await window.__linkxRTCProbe?.snapshot(), capture: window.__linkxRTCProbe?.captureSnapshot(), syntheticSource: window.__linkxSyntheticCapture ? { ...window.__linkxSyntheticCapture } : null, video: [...document.querySelectorAll('video')].map(v => ({ width: v.videoWidth, height: v.videoHeight, currentTime: v.currentTime, paused: v.paused, frames: v.getVideoPlaybackQuality?.().totalVideoFrames ?? null })) })).catch(() => ({ pageUnavailable: true }))
    emit(label, { client: client.label, state: await uiState(client).catch(() => ({})), ...facts })
  }
}
async function identity(client) {
  const actual = await client.page.evaluate(() => { for (let i = document.querySelector('.pc-workspace')?.__vueParentComponent; i; i = i.parent) if (typeof i.setupState?.getLoginUserIDSync === 'function') return { business: i.setupState.getIMUserID(), sdk: i.setupState.getLoginUserIDSync(), ready: i.setupState.isIMSessionReady() }; return null })
  assert.deepEqual(actual, { business: client.record.userID, sdk: client.record.userID, ready: true })
}
async function login(record, label) {
  stage(`login-${label}`)
  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN', serviceWorkers: 'block', permissions: ['camera', 'microphone'] })
  if (canvasCapture) await context.addInitScript(installStagingSyntheticCapture, { label: label === 'host' ? 'LINKX HOST TEST' : 'LINKX COHOST TEST', keepSourcesUntilContextClose: true })
  await context.addInitScript(installStagingRTCObserver)
  await context.route('**/*', route => {
    const u = new URL(route.request().url())
    if (['data:', 'blob:'].includes(u.protocol) || u.origin === origin || u.origin === target || (u.protocol === 'https:' && !u.port && hostAllowed(u.hostname))) return route.continue()
    result.blocked.push({ client: label, host: u.hostname, kind: 'http' }); save(); return route.abort('blockedbyclient')
  })
  await context.routeWebSocket(u => !socketAllowed(u), socket => { result.blocked.push({ client: label, host: new URL(socket.url()).hostname, kind: 'websocket' }); save(); return socket.close({ code: 1008, reason: 'Unreviewed test endpoint' }) })
  const page = await context.newPage(), client = { context, page, record, label, active: null }
  clients.push(client); page.setDefaultTimeout(20000)
  page.on('websocket', socket => {
    // Observe native signalling only. Never retain URLs, signatures, SDP,
    // usernames, full packets or arbitrary error strings.
    const observe = (direction, frame) => {
      if (typeof frame.payload !== 'string') return
      let value
      try { value = JSON.parse(frame.payload) } catch { return }
      const cmd = value?.cmd
      if (cmd !== 'start_mcu_mix' && cmd !== 781) return
      const message = String(value.msg ?? value.errMsg ?? '')
      const safeMessage = message.length <= 160 && /^[a-zA-Z ,:_()\[\].-]+$/.test(message) && /\s/.test(message) && !/token|sig|key|secret|password|authorization/i.test(message) ? message : null
      emit('mix-signal', { client: label, direction, cmd,
        seq: Number.isSafeInteger(value.seq) ? value.seq : null,
        code: Number.isSafeInteger(value.code) ? value.code : null,
        safeMessage, atMs: Date.now() })
    }
    socket.on('framesent', frame => observe('sent', frame))
    socket.on('framereceived', frame => observe('received', frame))
  })
  page.on('pageerror', e => { result.failures.push({ client: label, type: 'browser-runtime', errorName: String(e.name) }); save() })
  page.on('console', async message => {
    // Provider errors may contain signed options. Read only bounded numeric
    // server codes from a fixed diagnostic prefix; never persist original text.
    const text = message.text()
    if (text.includes('[CDNStreaming] server failed:')) {
      const match = text.match(/\[CDNStreaming\] server failed:\s*(start mix|stop mix|start tencent cdn|start given cdn)[\s\S]*?\berrCode:\s*(-?\d{1,10})\b/)
      if (match) {
        const lower = text.toLowerCase()
        const categories = {
          timeout: /timed?\s*out|timeout/.test(lower),
          noInput: /no[ _-]?(input|stream)|stream[^\n]{0,24}(not found|not exist)|input[^\n]{0,24}(not found|not exist)/.test(lower),
          relay: /relay|relayed|旁路/.test(lower),
          auth: /auth|permission|forbid|credential|signature/.test(lower),
          invalid: /invalid|illegal|parameter/.test(lower),
        }
        emit('cdn-server-error', { client: label, operation: match[1], serverCode: Number(match[2]), relayDisabled: Number(match[2]) === -102083, categories })
      }
    }
    if (!message.text().startsWith('[LivePublisher] start failed')) return
    const diagnostic = await message.args()[1]?.evaluate(value => ({ stage: ['create','connect','audio','video','publish','ready'].includes(value?.stage) ? value.stage : 'unknown', errorCode: Number.isSafeInteger(value?.errorCode) ? value.errorCode : null, serverErrorCode: Number.isSafeInteger(value?.serverErrorCode) ? value.serverErrorCode : null, errorName: ['Error','TRTCError','RtcError','NotFoundError','NotAllowedError','TypeError','TimeoutError'].includes(value?.errorName) ? value.errorName : 'unknown' })).catch(() => null)
    client.publisherFailed = diagnostic || { stage: 'unknown' }; emit('publisher-failed-diagnostic', { client: label, ...client.publisherFailed })
  })
  page.on('response', async response => {
    const pathname = new URL(response.url()).pathname
    if (!pathname.startsWith('/front/api/')) return
    const body = await response.json().catch(() => null)
    const row = { client: label, path: pathname, http: response.status(), code: body?.code, msgKey: body?.msg_key }
    result.responses.push(row)
    recordLiveApiFailure(result, row, result.stage)
    if (pathname.endsWith('/live/access') && body?.code === 0) client.active = { canStart: body.data?.can_start, streamID: body.data?.active?.stream_id || '', title: body.data?.active?.title || '' }
    if (label === 'host' && pathname.endsWith('/live/start') && body?.code === 0 && body.data?.title === title && /^live_[a-z0-9]+$/.test(body.data?.stream_id || '')) { ownedStream = body.data.stream_id; result.streamID = ownedStream; emit('owned-stream-created', { streamID: ownedStream, sdkAppID: Number.isSafeInteger(body.data?.tencent_credentials?.sdkAppID) ? body.data.tencent_credentials.sdkAppID : null }) }
    if (pathname.startsWith('/front/api/live/')) { console.log(JSON.stringify({ response: row })); save() }
  })
  await page.goto(`${origin}/#/pages/desktop/index`, { waitUntil: 'domcontentloaded', timeout: 60000 })
  await page.locator('#pc-account').fill(record.account); await page.locator('#pc-password').fill(record.password)
  await page.getByRole('button', { name: '登录', exact: true }).click()
  await page.locator('.pc-workspace').waitFor({ timeout: 90000 }); await identity(client); record.password = ''
  emit('login-ready', { client: label, exactBusinessAndSdkOwner: true }); await screenshot(client, `${label}-login`)
  return client
}
async function openLiveSection(client) { await client.page.locator('.pc-sidebar').getByRole('button', { name: '直播', exact: true }).click(); await client.page.locator('#pc-live-id').waitFor() }
async function connectGuest() {
  assert.ok(ownedStream); assert.ok(host); await identity(host)
  stage('guest-login'); guest ||= await login(records[1], 'cohost')
  await openLiveSection(guest); await guest.page.locator('#pc-live-id').fill(ownedStream)
  await guest.page.getByRole('button', { name: '进入直播', exact: true }).click()
  await guest.page.locator('.desktop-live-watch').waitFor(); await guest.page.getByText('申请连麦', { exact: true }).waitFor({ timeout: 45000 })
  const before = await guest.page.evaluate(() => window.__linkxRTCProbe.captureSnapshot().requests.length)
  assert.equal(before, 0, 'Passive viewer must not capture')
  stage('guest-request'); await guest.page.getByText('申请连麦', { exact: true }).click()
  const row = host.page.locator('.moderation-row').filter({ hasText: records[1].account })
  await row.getByText('同意', { exact: true }).waitFor({ timeout: 45000 })
  assert.equal(await guest.page.evaluate(() => window.__linkxRTCProbe.captureSnapshot().requests.length), 0)
  await row.getByText('同意', { exact: true }).click()
  await guest.page.getByText('确认开麦加入', { exact: true }).waitFor({ timeout: 45000 })
  assert.equal(await guest.page.evaluate(() => window.__linkxRTCProbe.captureSnapshot().requests.length), 0)
  emit('cohost-permission-flow', { beforeConfirmationCaptureRequests: 0 })
  await guest.page.getByText('确认开麦加入', { exact: true }).click()
  await guest.page.getByText('退出连麦', { exact: true }).waitFor({ timeout: 60000 })
  stage('cohost-connected'); await screenshot(host, 'host-with-cohost'); await screenshot(guest, 'cohost-joined'); await sample('cohost-initial')
}
async function stopOwned() {
  if (!ownedStream || !host || closeRequested) return
  // Let an application's owned startup-failure cleanup finish first; never
  // race it with a second stop write just because the diagnostic was emitted.
  await host.page.waitForFunction(() => {
    for (let n = document.querySelector('.desktop-live-studio')?.__vueParentComponent; n; n = n.parent) if (n.setupState?.starting !== undefined) return !n.setupState.starting
    return true
  }, null, { timeout: 25000 })
  const state = await uiState(host)
  if (!state.streamID) { result.cleanup = { noActiveUIStream: true, ownedStream }; return }
  assert.equal(state.streamID, ownedStream, 'Refuse cleanup of another stream')
  await identity(host)
  await host.page.getByText('停止直播', { exact: true }).click()
  const modal = host.page.locator('.uni-modal').filter({ hasText: /停止直播|结束直播/ })
  if (await modal.isVisible().catch(() => false)) await modal.locator('.uni-modal__btn_primary').click()
  await host.page.getByText('开始直播', { exact: true }).waitFor({ timeout: 25000 })
  closeRequested = true; result.cleanup = { confirmedUIStopped: true, ownedStream }; emit('owned-stream-stopped', { streamID: ownedStream })
}
async function finish(reason) {
  if (finishing) return; finishing = true; clearTimeout(timeout); input?.close()
  try { await stopOwned() } catch (e) { result.cleanup = { unconfirmed: true, streamID: ownedStream, errorName: e.name }; emit('cleanup-unconfirmed', result.cleanup) }
  if (host && !result.cleanup?.unconfirmed) {
    emit('final-ui', { relayConfigurationNotice: await host.page.getByText('直播转推尚未开通，请管理员完成腾讯云配置后重试', { exact: true }).first().isVisible().catch(() => false) })
    await screenshot(host, 'host-stopped').catch(() => {})
  }
  await browser?.close().catch(() => {}); result.finishedReason = reason; save(); console.log(JSON.stringify({ evidence, finished: reason })); process.exitCode = result.failures.length ? 1 : 0
}
try {
  stage('launch')
  browser = await chromium.launch({ headless: true, executablePath: process.env.LINKX_BROWSER_EXECUTABLE || 'C:/Program Files/Google/Chrome/Application/chrome.exe', args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--autoplay-policy=no-user-gesture-required'] })
  host = await login(records[0], 'host'); await openLiveSection(host)
  await host.page.getByRole('button', { name: '我的直播', exact: true }).click()
  await host.page.locator('.desktop-live-studio').waitFor()
  await host.page.waitForFunction(() => { let n = document.querySelector('.desktop-live-studio')?.__vueParentComponent; for (; n; n = n.parent) if (n.setupState?.loading !== undefined) return n.setupState.loading === false; return false })
  const hostState = await uiState(host)
  assert.ok(hostState.canStart, 'Dedicated host lacks live permission')
  if (cleanupTarget) {
    assert.equal(hostState.streamID, cleanupTarget, 'Refuse cleanup of any other room')
    assert.equal(host.active?.title, cleanupTitle, 'Refuse cleanup without exact test title')
    ownedStream = cleanupTarget
    await finish('exact-test-room-cleanup')
  } else {
  assert.equal(hostState.streamID, '', 'Refuse ownership of existing stream')
  stage('host-title-input')
  emit('input-structure', { nodes: await host.page.evaluate(() => [...document.querySelectorAll('.title-input,input,button')].filter(n => n.closest('.desktop-live-studio')).map(n => ({ tag: n.tagName, className: n.className, type: n.type, placeholder: n.getAttribute('placeholder'), rect: {width:n.getBoundingClientRect().width,height:n.getBoundingClientRect().height}, childTags: [...n.children].map(c => c.tagName) }))) })
  await host.page.locator('.title-input input').fill(title)
  stage('host-publish'); await host.page.getByText('开始直播', { exact: true }).click()
  const publicationDeadline = Date.now() + 75000
  let nextPublishSample = 0
  while (Date.now() < publicationDeadline && !(await host.page.locator('.live-pill.is-live').isVisible())) {
    if (host.publisherFailed) throw new Error('Publisher failed; see safe diagnostic')
    if (process.env.LINKX_LIVE_TRACE === '1' && Date.now() >= nextPublishSample) {
      await sample('publishing')
      nextPublishSample = Date.now() + 1500
    }
    await host.page.waitForTimeout(500)
  }
  assert.equal(await host.page.locator('.live-pill.is-live').isVisible(), true)
  assert.ok(ownedStream, 'Must observe exact generated test stream')
  await screenshot(host, 'host-published'); await sample('host-published')
  if (process.env.LINKX_LIVE_DIAGNOSTIC_ONLY === '1') {
    await finish('diagnostic-publication-success')
  } else {
  emit('ready-for-mobile', { streamID: ownedStream, commands: ['sample', 'cohost', 'mute', 'unmute', 'leave', 'stop'], maxHoldMinutes: 20 })
  timeout = setTimeout(() => void finish('maximum-hold-elapsed'), 20 * 60000)
  input = createInterface({ input: process.stdin }); let commandChain = Promise.resolve()
  input.on('close', () => { if (!finishing) void finish('control-input-closed') })
  input.on('line', line => { commandChain = commandChain.then(async () => {
    const command = line.trim(); if (finishing) return
    if (command === 'stop') return finish('operator-stop')
    if (command === 'sample') return sample()
    if (command === 'cohost') return connectGuest()
    if (['mute', 'unmute', 'leave'].includes(command) && guest) { await identity(guest); const name = { mute: '关闭麦克风', unmute: '开启麦克风', leave: '退出连麦' }[command]; await guest.page.getByText(name, { exact: true }).click(); await sample(command); return }
    emit('ignored-command')
  }).catch(async e => { result.failures.push({ stage: result.stage, errorName: e.name }); emit('command-failed', { stage: result.stage, errorName: e.name }); for (const c of clients) await screenshot(c, `${c.label}-command-failure`).catch(() => {}); await sample('failure-state').catch(() => {}) }) })
  }
  }
} catch (e) {
  result.failures.push({ stage: result.stage, errorName: e.name }); emit('run-failed', { stage: result.stage, errorName: e.name })
  for (const c of clients) await screenshot(c, `${c.label}-failure`).catch(() => {})
  await sample('failure-state').catch(() => {}); await finish('startup-failure')
}
