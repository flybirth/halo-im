import assert from 'node:assert/strict'
import { pathToFileURL } from 'node:url'
import { mkdirSync, writeFileSync } from 'node:fs'
import { installStagingRTCObserver } from './staging-rtc-observer.mjs'

// Synthetic-device diagnostic only. No login, business API, physical devices or RTC.
const { chromium } = await import(pathToFileURL(process.env.LINKX_BROWSER_MODULE).href)
const browser = await chromium.launch({ headless: true, executablePath: process.env.LINKX_BROWSER_EXECUTABLE,
  args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] })
const pages = []
const result = { browser: browser.version(), executable: process.env.LINKX_BROWSER_EXECUTABLE, run: new Date().toISOString(), physicalDevices: false, businessNetwork: false, passed: false }
try {
  for (let i = 0; i < 2; i++) {
    const context = await browser.newContext()
    await context.route('**/*', route => route.fulfill({ contentType: 'text/html', body: '<video autoplay muted playsinline></video>' }))
    await context.addInitScript(installStagingRTCObserver)
    const page = await context.newPage()
    await page.goto('http://127.0.0.1:5173/native-camera-probe')
    pages.push(page)
  }
  for (const page of pages) await page.evaluate(async () => {
    const stream = await navigator.mediaDevices.getUserMedia({ audio: true, video: { width: { ideal: 960 }, height: { ideal: 540 }, frameRate: { ideal: 24 } } })
    document.querySelector('video').srcObject = stream
    await document.querySelector('video').play()
  })
  await new Promise(resolve => setTimeout(resolve, 4000))
  const snapshots = await Promise.all(pages.map(page => page.evaluate(() => ({ capture: window.__linkxRTCProbe.captureSnapshot(), frames: document.querySelector('video').getVideoPlaybackQuality().totalVideoFrames }))))
  result.snapshots = snapshots
  assert.ok(snapshots.every(row => row.frames > 10 && row.capture.tracks.every(track => track.readyState === 'live')), 'Both native synthetic cameras must remain live and produce frames for four seconds')
  result.passed = true
} catch (error) {
  result.error = { name: error.name, message: error.message }
  result.snapshots = await Promise.all(pages.map(page => page.evaluate(() => ({ capture: window.__linkxRTCProbe.captureSnapshot(), frames: document.querySelector('video').getVideoPlaybackQuality().totalVideoFrames })).catch(() => null)))
  process.exitCode = 1
} finally {
  const directory = new URL('../../dist/desktop-staging-verification/', import.meta.url)
  mkdirSync(directory, { recursive: true })
  writeFileSync(new URL(`camera-device-${result.run.replace(/[:.]/g, '-')}.json`, directory), JSON.stringify(result, null, 2))
  console.log(JSON.stringify(result))
  await browser.close()
}
