import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { mkdirSync, writeFileSync } from 'node:fs'
import { fileURLToPath, pathToFileURL } from 'node:url'
import path from 'node:path'

// Independent browser-native environment probe. No app import, login, business
// API, real microphone/camera or replacement of browser media/permission APIs.
assert.ok(process.env.LINKX_BROWSER_MODULE, 'Provide the installed Playwright module')
assert.ok(process.env.LINKX_BROWSER_EXECUTABLE, 'Choose an explicit installed browser')
const { chromium } = await import(pathToFileURL(process.env.LINKX_BROWSER_MODULE).href)
const directory = fileURLToPath(new URL('../../dist/desktop-verification/', import.meta.url))
mkdirSync(directory, { recursive: true })
const stamp = new Date().toISOString().replace(/[:.]/g, '-')
const result = { syntheticDevices: true, nativeMediaAndPermissionApis: true, businessAccess: false, executable: process.env.LINKX_BROWSER_EXECUTABLE, scenarios: [] }
const html = `<!doctype html><meta charset="utf-8"><title>LINKX native synthetic-device permission probe</title>
<h1>离线合成设备 · 原生权限实验</h1><p>不登录，不访问业务服务，不调用真实设备。</p><button id="capture">采集虚拟音视频</button><video autoplay muted playsinline></video><pre id="result"></pre>
<script>
window.probeStreams=[];window.probeConstraints={audio:true,video:true};
window.runProbe=async()=>{
 const started=performance.now(),events=[];let completed=false;
 const request=navigator.mediaDevices.getUserMedia(window.probeConstraints).then(async stream=>{
  if(completed){stream.getTracks().forEach(t=>t.stop());return {late:true}}
  window.probeStreams.push(stream);document.querySelector('video').srcObject=stream;
  document.querySelector('video').play().catch(()=>{});
  const tracks=stream.getTracks();for(const track of tracks) track.addEventListener('ended',()=>events.push({kind:track.kind,event:'ended',ms:Math.round(performance.now()-started)}));
  const initial=tracks.map(track=>({kind:track.kind,state:track.readyState,enabled:track.enabled}));
  await new Promise(resolve=>setTimeout(resolve,1800));
  const final=tracks.map(track=>({kind:track.kind,state:track.readyState,enabled:track.enabled}));
  tracks.forEach(t=>t.stop());document.querySelector('video').srcObject=null;
  return {ok:true,initial,final,events,elapsedMs:Math.round(performance.now()-started)};
 },error=>({ok:false,name:error.name,message:error.message,elapsedMs:Math.round(performance.now()-started)}));
 const value=await Promise.race([request,new Promise(resolve=>setTimeout(()=>resolve({ok:false,probeTimedOut:true}),6000))]);completed=true;
 window.probeResult=value;document.querySelector('#result').textContent=JSON.stringify(value);return value;
};document.querySelector('#capture').onclick=()=>{window.probeResult=null;void window.runProbe()};
</script>`
const server = createServer((request, response) => {
  if (request.url !== '/' && request.url !== '/favicon.ico') { response.writeHead(404); response.end(); return }
  response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Permissions-Policy': 'camera=(self), microphone=(self)', 'Cache-Control': 'no-store' })
  response.end(request.url === '/' ? html : '')
})
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const origin = `http://127.0.0.1:${server.address().port}`
let browser
try {
  const strategies = process.env.LINKX_MEDIA_PERMISSION_STRATEGIES?.split(',') || ['playwright', 'cdp-specific', 'fake-ui-control', 'fake-ui-cdp']
  assert.ok(strategies.every(strategy => ['playwright', 'cdp-specific', 'fake-ui-control', 'fake-ui-cdp'].includes(strategy)), 'Unknown native permission strategy')
  for (const strategy of strategies) {
    const args = ['--use-fake-device-for-media-stream', '--disable-background-networking']
    if (strategy.startsWith('fake-ui')) args.push('--use-fake-ui-for-media-stream')
    assert.ok(args.includes('--use-fake-device-for-media-stream'))
    browser = await chromium.launch({ headless: true, executablePath: process.env.LINKX_BROWSER_EXECUTABLE, args })
    const scenario = { strategy, version: browser.version(), fakeUi: strategy.startsWith('fake-ui'), steps: [], blockedRequests: [] }
    result.scenarios.push(scenario)
    const context = await browser.newContext({ serviceWorkers: 'block' })
    await context.route('**/*', route => {
      if (new URL(route.request().url()).origin === origin) return route.continue()
      scenario.blockedRequests.push(new URL(route.request().url()).origin); return route.abort('blockedbyclient')
    })
    const page = await context.newPage()
    await page.goto(origin)
    scenario.api = await page.evaluate(() => ({ secureContext: isSecureContext, getUserMediaNative: navigator.mediaDevices.getUserMedia.toString().includes('[native code]'), permissionQueryNative: navigator.permissions.query.toString().includes('[native code]') }))
    assert.equal(scenario.api.getUserMediaNative, true)
    assert.equal(scenario.api.permissionQueryNative, true)
    const pageSession = await context.newCDPSession(page), browserSession = await browser.newBrowserCDPSession()
    const { targetInfo } = await pageSession.send('Target.getTargetInfo')
    const set = async grant => {
      if (!['cdp-specific', 'fake-ui-cdp'].includes(strategy)) {
        // Playwright grants are additive per origin. Clear its accumulated map
        // before an empty grant; [] alone does not revoke an earlier grant.
        await context.clearPermissions()
        return context.grantPermissions(grant ? ['camera', 'microphone'] : [], { origin })
      }
      for (const name of ['camera', 'microphone']) await browserSession.send('Browser.setPermission', { permission: { name }, setting: grant ? 'granted' : 'denied', origin, browserContextId: targetInfo.browserContextId })
    }
    const probe = async (label, constraints = { audio: true, video: true }) => {
      const permission = await page.evaluate(async () => Object.fromEntries(await Promise.all(['camera', 'microphone'].map(async name => [name, (await navigator.permissions.query({ name })).state]))))
      await page.evaluate(value => { window.probeConstraints = value; window.probeResult = null }, constraints)
      await page.locator('#capture').click()
      await page.waitForFunction(() => window.probeResult !== null, { timeout: 10000 })
      const capture = await page.evaluate(() => window.probeResult)
      scenario.steps.push({ label, permission, constraints, capture })
      console.log(JSON.stringify({ strategy, label, permission, capture }))
    }
    await set(false); await probe('denied')
    await set(true); await probe('granted-same-page')
    await probe('granted-video-only', { audio: false, video: true })
    await page.reload(); await probe('granted-after-reload')
    await set(false); await probe('denied-again')
    await set(true); await probe('granted-again')
    scenario.nativeDenyThenRecoveryPassed = ['denied', 'denied-again'].every(label => scenario.steps.find(step => step.label === label)?.capture.name === 'NotAllowedError')
      && ['granted-same-page', 'granted-again'].every(label => {
        const captured = scenario.steps.find(step => step.label === label)?.capture
        return captured?.ok === true && captured.final.length === 2 && captured.final.every(track => track.state === 'live')
      })
    await context.close(); await browser.close(); browser = null
  }
} catch (error) {
  result.probeError = { name: error.name, message: error.message }
  process.exitCode = 1
} finally {
  await browser?.close()
  await new Promise(resolve => server.close(resolve))
  result.viableStrategies = result.scenarios.filter(scenario => scenario.nativeDenyThenRecoveryPassed).map(scenario => scenario.strategy)
  const output = path.join(directory, `native-media-permissions-${stamp}.json`)
  writeFileSync(output, JSON.stringify(result, null, 2))
  console.log(JSON.stringify({ evidence: output, viableStrategies: result.viableStrategies, probeError: result.probeError }))
}
