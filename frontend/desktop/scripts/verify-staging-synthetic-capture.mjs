import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { chromium } from 'playwright-core'
import { installStagingSyntheticCapture } from './staging-synthetic-capture.mjs'
assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1')
const server = createServer((_, res) => { res.setHeader('Content-Type', 'text/html'); res.end('<!doctype html><html><body><video muted autoplay playsinline></video></body></html>') })
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
let browser
try {
  browser = await chromium.launch({ headless: true, executablePath: process.env.LINKX_BROWSER_EXECUTABLE || 'C:/Program Files/Google/Chrome/Application/chrome.exe', args: ['--autoplay-policy=no-user-gesture-required'] })
  const context = await browser.newContext(); await context.addInitScript(installStagingSyntheticCapture, { label: 'LINKX HOST TEST' })
  const page = await context.newPage(); await page.goto(`http://127.0.0.1:${server.address().port}`)
  const before = await page.evaluate(async () => { const stream = await navigator.mediaDevices.getUserMedia({ audio: true, video: { width: 1280, height: 720, frameRate: 15 } }); window.testStream = stream; const video = document.querySelector('video'); video.srcObject = stream; await video.play(); return { frames: video.getVideoPlaybackQuality().totalVideoFrames, tracks: stream.getTracks().map(t => ({ kind: t.kind, state: t.readyState })) } })
  await page.waitForTimeout(4000)
  const after = await page.evaluate(() => { const v = document.querySelector('video'); return { frames: v.getVideoPlaybackQuality().totalVideoFrames, width: v.videoWidth, height: v.videoHeight, sourceFrames: window.__linkxSyntheticCapture.videoFrames, tracks: window.testStream.getTracks().map(t => ({ kind: t.kind, state: t.readyState })) } })
  assert.ok(after.frames > before.frames); assert.equal(after.width, 1280); assert.equal(after.height, 720); assert.ok(after.tracks.every(t => t.state === 'live'))
  const cleanup = await page.evaluate(() => { window.testStream.getTracks().forEach(t => t.stop()); return { closed: window.__linkxSyntheticCapture.closed, tracks: window.testStream.getTracks().map(t => ({ kind: t.kind, state: t.readyState })) } })
  assert.equal(cleanup.closed, 2); assert.ok(cleanup.tracks.every(t => t.state === 'ended'))
  console.log(JSON.stringify({ passed: true, mode: 'canvas-tone', deviceCaptureAcceptance: false, networkMediaAcceptance: false, before, after, cleanup }))
} finally { await browser?.close(); await new Promise(resolve => server.close(resolve)) }
