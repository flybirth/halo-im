import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdirSync, writeFileSync } from 'node:fs'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'
import path from 'node:path'
import { chromium } from 'playwright-core'
import { installStagingRTCObserver } from './staging-rtc-observer.mjs'
import { installStagingSyntheticCapture } from './staging-synthetic-capture.mjs'
import { waitForRealBrowserCondition } from './wait-real-browser-condition.mjs'

// Published test site only. Synthetic camera/tone, REAL business APIs and RTP.
// No physical capture, personal browser profile, cloud admin API or mobile login.
assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1')
const origin = 'https://test.linkx.buzz'
const run = new Date().toISOString().replace(/[:.]/g, '-')
const title = `LINKX PUBLIC QA ${run}`
const dir = fileURLToPath(new URL('../../dist/staging-release-verification/', import.meta.url))
mkdirSync(dir, { recursive: true })
const evidence = path.join(dir, `public-live-${run}.json`)
const report = { run, origin, title, publicRelease: true, transportMocked: false, mediaSource: 'synthetic-canvas-tone', physicalDeviceAcceptance: false, events: [], failures: [], api: [], status: 'RUNNING' }
const save = () => writeFileSync(evidence, JSON.stringify(report, null, 2))
const emit = (event, data = {}) => { const row = { at: new Date().toISOString(), event, ...data }; report.events.push(row); save(); console.log(JSON.stringify(row)) }
const records = JSON.parse(execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', "$ErrorActionPreference='Stop'; $dir=Join-Path $env:LOCALAPPDATA 'linkx-tools\\test-accounts-0312'; $a=@(Import-Clixml -LiteralPath (Join-Path $dir 'accounts.clixml')) | Where-Object {$_.Account -eq 'flutter-test-0312-b' -and $_.Created}; $b=@(Import-Clixml -LiteralPath (Join-Path $dir 'meeting-route-account.clixml')) | Where-Object {$_.Account -eq 'flutter-route-20261019' -and $_.Created}; @($a,$b) | ForEach-Object { @{account=$_.Account;userID=$_.UserId;password=$_.Credential.GetNetworkCredential().Password} } | ConvertTo-Json -Compress"], { encoding: 'utf8', windowsHide: true }))
assert.deepEqual(records.map(x => x.account), ['flutter-test-0312-b', 'flutter-route-20261019'])
let browser, host, guest, stream = '', finishing = false, input, deadline, stage = 'launch'
const clients = []
const allowedCloud = h => ['web.sdk.qcloud.com', 'web.sdk.tencent.cn', 'web.sdk.cloud.tencent.cn', 'yun.tim.qq.com', 'webrtc.qq.com', 'zbbf.iesdtpd.cn', 'webrtc-signal-scheduler.tlivesource.com', 'bak-webrtc-signal-scheduler.tlivesource.com'].includes(h) || ['.cloud-rtc.com', '.cloud-rtc.net', '.rtc.qcloud.com', '.rtc.qq.com', '.rtc-web.com', '.rtc-web.io', '.tlivewebrtc.com', '.tliveplay.com'].some(suffix => h.endsWith(suffix))
async function shot(client, label) { await client.page.screenshot({ path: path.join(dir, `public-live-${run}-${label}.png`), fullPage: true }) }
async function sample(label) {
  for (const client of clients) {
    const data = await client.page.evaluate(async () => ({ rtc: await window.__linkxRTCProbe?.snapshot(), capture: window.__linkxRTCProbe?.captureSnapshot(), videos: [...document.querySelectorAll('video')].map(v => ({ width: v.videoWidth, height: v.videoHeight, time: v.currentTime, frames: v.getVideoPlaybackQuality?.().totalVideoFrames || 0, paused: v.paused })) }))
    emit(label, { client: client.label, ...data })
  }
}
async function verifyCurrentBidirectionalMedia(client) {
  // Never count a closed peer's retained counters as current media delivery.
  const baseline = await client.page.evaluate(async () => {
    const peers = (await window.__linkxRTCProbe.snapshot()).filter(p => p.connectionState === 'connected')
    return peers.flatMap(p => p.stats.map(s => ({ ...s, key: `${p.id}/${s.id}` })))
  })
  await waitForRealBrowserCondition(client.page, async before => {
    const peers = (await window.__linkxRTCProbe.snapshot()).filter(p => p.connectionState === 'connected')
    const rows = peers.flatMap(p => p.stats.map(s => ({ ...s, key: `${p.id}/${s.id}` })))
    const old = new Map(before.map(s => [s.key, s]))
    return ['inbound-rtp', 'outbound-rtp'].every(type => ['audio', 'video'].every(kind =>
      rows.some(s => {
        if (s.type !== type || s.kind !== kind) return false
        const prior = old.get(s.key) || {}
        if (type === 'inbound-rtp' && kind === 'audio') {
          return s.packetsReceived - (prior.packetsReceived || 0) >= 50
            && s.totalAudioEnergy > (prior.totalAudioEnergy || 0)
        }
        if (type === 'inbound-rtp') return s.framesDecoded - (prior.framesDecoded || 0) >= 15
        if (kind === 'audio') return s.packetsSent - (prior.packetsSent || 0) >= 50
        return s.framesEncoded - (prior.framesEncoded || 0) >= 15
      })))
  }, baseline, { timeout: 60000 })
  emit('current-bidirectional-media-progress', { client: client.label,
    currentConnectedPeersOnly: true, minimumNewAudioPacketsEachDirection: 50,
    minimumNewVideoFramesEachDirection: 15, remoteAudioEnergyIncreased: true })
}
async function api(client, route, body) {
  assert.ok(client.token)
  const response = await client.context.request.post(origin + route, { headers: { Authorization: `Bearer ${client.token}` }, data: body, maxRedirects: 0 })
  const value = await response.json()
  assert.equal(response.status(), 200); assert.equal(value.code, 0)
  return value.data
}
async function login(record, label) {
  const context = await browser.newContext({ viewport: { width: 1440, height: 1000 }, locale: 'zh-CN', serviceWorkers: 'block', permissions: ['camera', 'microphone'] })
  await context.addInitScript(installStagingSyntheticCapture, { label: label === 'host' ? 'LINKX HOST TEST' : 'LINKX COHOST TEST', keepSourcesUntilContextClose: true })
  await context.addInitScript(installStagingRTCObserver)
  await context.route('**/*', route => {
    const u = new URL(route.request().url())
    if (['data:', 'blob:'].includes(u.protocol) || u.origin === origin || (u.protocol === 'https:' && !u.port && allowedCloud(u.hostname))) return route.continue()
    emit('blocked-unreviewed-endpoint', { host: u.hostname }); return route.abort()
  })
  await context.routeWebSocket(u => !(u.protocol === 'wss:' && !u.port && (u.hostname === 'test.linkx.buzz' || allowedCloud(u.hostname))), socket => { emit('blocked-unreviewed-websocket', { host: new URL(socket.url()).hostname }); return socket.close() })
  const page = await context.newPage(), client = { label, context, page, token: '', record }
  clients.push(client); page.setDefaultTimeout(45000)
  page.on('pageerror', e => { report.failures.push({ client: label, stage, errorName: e.name }); save() })
  page.on('response', async response => {
    const u = new URL(response.url())
    if (u.origin !== origin || !u.pathname.startsWith('/front/api/live/')) return
    const value = await response.json().catch(() => null)
    const safe = { client: label, path: u.pathname, http: response.status(), code: value?.code }
    report.api.push(safe)
    if (response.status() >= 400 || (value && value.code !== 0)) report.failures.push({ ...safe, stage })
    if (label === 'host' && u.pathname === '/front/api/live/start' && value?.code === 0 && value.data?.title === title) {
      assert.match(value.data.stream_id, /^live_[a-f0-9]{20}$/)
      stream = value.data.stream_id; report.streamId = stream; emit('owned-stream-created', { streamId: stream })
    }
    save()
  })
  page.on('console', message => {
    const match = message.text().match(/\[CDNStreaming\] server failed:\s*(start mix|stop mix|start tencent cdn|start given cdn)[\s\S]*?\berrCode:\s*(-?\d{1,10})\b/)
    if (match) emit('cdn-error-code', { client: label, operation: match[1], code: Number(match[2]) })
  })
  await page.goto(origin + '/#/pages/desktop/index', { waitUntil: 'domcontentloaded', timeout: 60000 })
  await page.locator('#pc-account').fill(record.account); await page.locator('#pc-password').fill(record.password)
  const pending = page.waitForResponse(r => new URL(r.url()).pathname === '/front/api/login' && r.request().method() === 'POST')
  await page.getByRole('button', { name: '登录', exact: true }).click()
  const response = await pending, value = await response.json()
  assert.equal(response.status(), 200); assert.equal(value.code, 0); assert.equal(value.data.user_id, record.userID)
  client.token = value.data.token; record.password = ''
  await page.locator('.pc-workspace').waitFor({ timeout: 90000 })
  emit('public-login', { client: label, businessOwnerVerified: true })
  return client
}
async function liveSection(client) {
  await client.page.locator('.pc-sidebar').getByRole('button', { name: '直播', exact: true }).click()
  await client.page.locator('#pc-live-id').waitFor()
}
async function connectGuest() {
  stage = 'cohost'
  guest = await login(records[1], 'guest')
  await liveSection(guest)
  await guest.page.locator('#pc-live-id').fill(stream)
  await guest.page.getByRole('button', { name: '进入直播', exact: true }).click()
  await guest.page.locator('.desktop-live-watch').waitFor()
  const play = guest.page.getByRole('button', { name: '点击播放', exact: true })
  if (await play.isVisible().catch(() => false)) await play.click()
  await guest.page.waitForFunction(() => [...document.querySelectorAll('video')].some(v => v.videoWidth > 0 && (v.getVideoPlaybackQuality?.().totalVideoFrames || 0) > 10), null, { timeout: 75000 })
  emit('public-viewer-decoded-video')
  const captureCount = () => guest.page.evaluate(() => window.__linkxRTCProbe.captureSnapshot().requests.length)
  assert.equal(await captureCount(), 0)
  stage = 'cohost-request'
  const requested = guest.page.waitForResponse(response => new URL(response.url()).pathname === '/front/api/live/interaction'
    && response.request().method() === 'POST' && response.request().postDataJSON()?.action === 'request')
  await guest.page.getByText('申请连麦', { exact: true }).click()
  const requestResponse = await requested
  assert.equal(requestResponse.status(), 200); assert.equal((await requestResponse.json()).code, 0)
  // Names are mutable. Resolve the displayed name only after matching the
  // dedicated immutable ID, and guard the eventual UI approval request too.
  const moderationResponse = await host.context.request.get(origin + '/front/api/live/interaction', {
    headers: { Authorization: `Bearer ${host.token}` }, params: { stream_id: stream }, maxRedirects: 0,
  })
  const moderation = await moderationResponse.json()
  assert.equal(moderationResponse.status(), 200); assert.equal(moderation.code, 0)
  const candidates = moderation.data.participants.filter(person => person.user_id === records[1].userID && person.status === 'pending')
  assert.equal(candidates.length, 1)
  const participant = candidates[0]
  assert.equal(moderation.data.participants.filter(person => person.name === participant.name).length, 1, 'Refuse ambiguous display names')
  let approvals = 0
  await host.context.route('**/front/api/live/interaction', route => {
    const request = route.request()
    if (request.method() !== 'POST') return route.fallback()
    const body = request.postDataJSON()
    if (body?.action !== 'approve') return route.fallback()
    if (body.stream_id !== stream || body.user_id !== records[1].userID || approvals !== 0) {
      report.failures.push({ stage: 'cohost-approval-target-guard', errorName: 'UnsafeTarget' }); save()
      return route.abort('blockedbyclient')
    }
    approvals++
    return route.fallback()
  })
  stage = 'cohost-approve'
  const row = host.page.locator('.moderation-row').filter({ has: host.page.locator('.moderation-name').getByText(participant.name, { exact: true }) })
  const approved = host.page.waitForResponse(response => new URL(response.url()).pathname === '/front/api/live/interaction'
    && response.request().method() === 'POST' && response.request().postDataJSON()?.action === 'approve')
  await row.getByText('同意', { exact: true }).click()
  const approvalResponse = await approved
  assert.equal(approvalResponse.status(), 200); assert.equal((await approvalResponse.json()).code, 0)
  assert.equal(approvals, 1)
  emit('cohost-approval-target-verified', { exactDedicatedUserID: true, approvals })
  stage = 'cohost-confirm'
  await guest.page.getByText('确认开麦加入', { exact: true }).waitFor()
  assert.equal(await captureCount(), 0)
  await guest.page.getByText('确认开麦加入', { exact: true }).click()
  await guest.page.getByText('退出连麦', { exact: true }).waitFor({ timeout: 75000 })
  await waitForRealBrowserCondition(guest.page, async () => (await window.__linkxRTCProbe.snapshot()).some(p => p.connectionState === 'connected' && p.stats.some(s => s.type === 'outbound-rtp' && s.kind === 'audio' && s.bytesSent > 0)), null, { timeout: 45000 })
  emit('cohost-confirmed-with-real-outbound-audio', { captureBeforeConfirmation: 0 })
  await guest.page.getByText('关闭麦克风', { exact: true }).click()
  await guest.page.getByText('开启麦克风', { exact: true }).waitFor(); await sample('cohost-muted')
  await guest.page.getByText('开启麦克风', { exact: true }).click()
  await guest.page.getByText('关闭麦克风', { exact: true }).waitFor(); await sample('cohost-unmuted')
  await Promise.all([verifyCurrentBidirectionalMedia(host), verifyCurrentBidirectionalMedia(guest)])
  await sample('cohost-current-media-verified')
  await shot(host, 'host-cohost'); await shot(guest, 'guest-cohost')
}
async function finish(reason) {
  if (finishing) return
  finishing = true; clearTimeout(deadline); input?.close()
  try {
    if (stream && host?.token) {
      const id = stream
      if (guest && await guest.page.getByText('退出连麦', { exact: true }).isVisible().catch(() => false)) {
        await guest.page.getByText('退出连麦', { exact: true }).click()
        await guest.page.getByText('申请连麦', { exact: true }).waitFor()
        emit('cohost-left')
      }
      // Cleanup only the exact stream created by this run, after matching title.
      const access = await host.context.request.get(origin + '/front/api/live/access', { headers: { Authorization: `Bearer ${host.token}` }, maxRedirects: 0 })
      const current = await access.json()
      assert.equal(current.code, 0)
      if (current.data?.active) {
        assert.equal(current.data.active.stream_id, id); assert.equal(current.data.active.title, title)
        await api(host, '/front/api/live/stop', { stream_id: id })
      }
      report.cleanup = { stopped: true, streamId: id }
      emit('owned-stream-stopped', report.cleanup)
    }
  } catch (e) { report.failures.push({ stage: 'cleanup', errorName: e.name }); report.cleanup = { unconfirmed: true, streamId: stream } }
  for (const c of clients) { c.token = ''; c.record.password = '' }
  await browser?.close(); report.status = report.failures.length ? 'FAIL' : 'PASS'; report.finishedReason = reason
  save(); console.log(JSON.stringify({ status: report.status, evidence, cleanup: report.cleanup }))
  process.exitCode = report.failures.length ? 1 : 0
}
try {
  browser = await chromium.launch({ headless: true, executablePath: 'C:/Program Files/Google/Chrome/Application/chrome.exe', args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--autoplay-policy=no-user-gesture-required'] })
  host = await login(records[0], 'host'); await liveSection(host)
  const access = host.page.waitForResponse(r => new URL(r.url()).pathname === '/front/api/live/access')
  await host.page.getByRole('button', { name: '我的直播', exact: true }).click()
  const body = await (await access).json(); assert.equal(body.code, 0); assert.equal(body.data.can_start, true); assert.equal(body.data.active, null)
  await host.page.locator('.desktop-live-studio .title-input input').fill(title)
  stage = 'publish'; await host.page.getByText('开始直播', { exact: true }).click()
  await host.page.locator('.live-pill.is-live').waitFor({ timeout: 90000 }); assert.ok(stream)
  await shot(host, 'published'); await sample('host-published')
  await connectGuest()
  stage = 'mobile-hold'; emit('ready-for-mobile', { streamId: stream, commands: ['sample', 'stop'], holdMinutes: 8 })
  deadline = setTimeout(() => void finish('maximum-hold'), 8 * 60000)
  input = createInterface({ input: process.stdin })
  let chain = Promise.resolve()
  input.on('line', line => { chain = chain.then(async () => { if (finishing) return; if (line.trim() === 'stop') await finish('operator-stop'); else if (line.trim() === 'sample') await sample('operator-sample') }).catch(async e => { report.failures.push({ stage, errorName: e.name }); await finish('control-failure') }) })
  input.on('close', () => { if (!finishing) void finish('input-closed') })
} catch (e) {
  report.failures.push({ stage, errorName: e.name }); emit('failed', { stage, errorName: e.name })
  for (const c of clients) await shot(c, c.label + '-failed').catch(() => {})
  await sample('failure-state').catch(() => {}); await finish('startup-failure')
}
