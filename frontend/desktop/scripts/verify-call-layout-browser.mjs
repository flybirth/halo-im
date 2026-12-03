import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { compileStyle } from '@vue/compiler-sfc'

// CSS-only fixture: production styles plus an inert copy of the call surface.
// No account, store, media SDK, capture, API or business operation is initialized.
const frontend = fileURLToPath(new URL('../../', import.meta.url))
const artifacts = path.join(frontend, 'dist/desktop-verification')
const read = file => readFileSync(path.join(frontend, file), 'utf8')
const components = ['pages/desktop/index.vue', 'desktop/components/DesktopMediaWorkspace.vue', 'pages/call/index.vue', 'desktop/components/DesktopCallDevices.vue']
const css = components.flatMap(filename => {
  // Read style blocks only: Uni renderjs intentionally adds a second script.
  const styles = [...read(filename).matchAll(/<style\b[^>]*>([\s\S]*?)<\/style>/g)]
  assert.ok(styles.length, `Missing production styles: ${filename}`)
  return styles.map(style => {
    const result = compileStyle({ source: style[1], filename, id: 'data-v-call-layout', scoped: true })
    assert.deepEqual(result.errors, [])
    return result.code
  })
}).join('\n')
const html = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><link rel="stylesheet" href="/styles/linkx.css"><link rel="stylesheet" href="/desktop/desktop.css"><link rel="stylesheet" href="/fixture.css"><style>html,body{margin:0}uni-view,uni-text{display:block}.call-brand{height:26px}.fixture-avatar{width:110px;height:110px;border-radius:50%;background:#bdd4ff}.fixture-note{font-size:12px}</style></head><body><div id="app"><main class="pc-workspace"><aside class="pc-sidebar"><img class="pc-logo" src="/static/images/linkx-logo.png"><p class="fixture-note">离线布局验证</p></aside><section class="pc-main"><div class="pc-session-banner"><span>离开此视图不会结束会话</span><button>收起</button></div><div class="pc-view"><section class="pc-media-workspace"><header class="pc-media-heading"><div><span class="pc-media-kind">通话</span><p>通话与讨论同屏进行</p></div><button>结束通话</button></header><uni-view id="desktop-call-surface" class="call-page desktop-call is-video-call"><img class="call-brand call-overlay" src="/static/images/linkx-logo-wintermute.png"><uni-view class="video-stage"><uni-view id="remote-call-video" class="remote-video video-primary"></uni-view><uni-view id="local-call-video" class="local-video video-thumbnail mirrored"></uni-view></uni-view><uni-view class="audio-stage" hidden><uni-view class="call-avatar-shell fixture-avatar"></uni-view></uni-view><uni-view class="call-info call-overlay"><uni-text class="peer-name">布局验证参与者名字很长也应完整留在区域内</uni-text><uni-text class="call-status">00:05</uni-text></uni-view><uni-view class="media-health-banner has-error" hidden><uni-text>请允许使用摄像头和麦克风，然后重试</uni-text><button class="connection-retry-button">重新连接</button></uni-view><uni-view class="call-controls call-overlay"><uni-view class="round-action control"><uni-view class="action-icon"></uni-view><uni-text class="action-label">静音</uni-text></uni-view><uni-view class="round-action control video-control"><uni-view class="action-icon"></uni-view><uni-text class="action-label">摄像头</uni-text></uni-view><uni-view class="round-action control video-control"><uni-view class="action-icon"></uni-view><uni-text class="action-label">扬声器</uni-text></uni-view><uni-view class="round-action reject"><uni-view class="action-icon"></uni-view><uni-text class="action-label">挂断</uni-text></uni-view><uni-view class="round-action control"><uni-view class="action-icon"></uni-view><uni-text class="action-label">更多</uni-text></uni-view></uni-view><div class="pc-call-devices"><button class="device-toggle">设备设置</button></div></uni-view></section></div></section></main></div></body></html>`
const server = createServer((request, response) => {
  const pathname = new URL(request.url, 'http://127.0.0.1').pathname
  response.setHeader('Cache-Control', 'no-store')
  if (pathname === '/') { response.setHeader('Content-Type', 'text/html; charset=utf-8'); response.end(html); return }
  if (pathname === '/fixture.css') { response.setHeader('Content-Type', 'text/css'); response.end(css); return }
  if (/^\/(styles\/|static\/(fonts|images)\/|desktop\/desktop.css$)/.test(pathname)) {
    const file = path.resolve(frontend, `.${decodeURIComponent(pathname)}`), relative = path.relative(frontend, file)
    if (!relative.startsWith('..') && !path.isAbsolute(relative) && existsSync(file)) {
      response.setHeader('Content-Type', ({ '.css': 'text/css', '.woff2': 'font/woff2', '.png': 'image/png' })[path.extname(file)] || 'application/octet-stream')
      response.end(readFileSync(file)); return
    }
  }
  response.writeHead(404); response.end()
})
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const origin = `http://127.0.0.1:${server.address().port}`, results = [], errors = [], blocked = []
let browser
try {
  const { chromium } = await import(process.env.LINKX_BROWSER_MODULE ? pathToFileURL(process.env.LINKX_BROWSER_MODULE).href : 'playwright-core')
  browser = await chromium.launch({ headless: true, ...(process.env.LINKX_BROWSER_EXECUTABLE ? { executablePath: process.env.LINKX_BROWSER_EXECUTABLE } : {}) })
  const context = await browser.newContext({ locale: 'zh-CN', serviceWorkers: 'block', reducedMotion: 'reduce' })
  await context.route('**/*', route => {
    if (new URL(route.request().url()).origin !== origin) { blocked.push(route.request().url()); return route.abort('blockedbyclient') }
    return route.continue()
  })
  const page = await context.newPage()
  page.on('pageerror', error => errors.push(error.message))
  mkdirSync(artifacts, { recursive: true })
  for (const viewport of [{ width: 1440, height: 960 }, { width: 1024, height: 768 }, { width: 640, height: 900 }, { width: 1024, height: 480 }]) {
    await page.setViewportSize(viewport)
    await page.goto(origin)
    // Preserve production scoped-selector specificity without initializing Vue.
    await page.evaluate(() => { for (const node of document.querySelectorAll('*')) node.setAttribute('data-v-call-layout', '') })
    await page.evaluate(() => document.fonts.ready)
    for (const mode of ['video', 'video-dialing', 'audio', 'video-error']) {
      await page.evaluate(mode => {
        const surface = document.querySelector('#desktop-call-surface'), audio = mode === 'audio'
        surface.classList.toggle('is-audio-call', audio); surface.classList.toggle('is-video-call', !audio)
        // The real video template has .video-stage immediately before .call-info.
        surface.insertBefore(document.querySelector('.audio-stage'), document.querySelector('.video-stage'))
        document.querySelector('.call-info').classList.toggle('is-dialing', mode === 'video-dialing')
        document.querySelector('.video-stage').style.display = audio ? 'none' : ''
        document.querySelector('.audio-stage').style.display = audio ? '' : 'none'
        document.querySelector('.media-health-banner').style.display = mode === 'video-error' ? '' : 'none'
        for (const node of document.querySelectorAll('.video-control')) node.style.display = audio ? 'none' : ''
      }, mode)
      const metrics = await page.evaluate(() => {
        const selectors = ['.pc-main', '#desktop-call-surface', '.video-stage', '.video-thumbnail', '.call-brand', '.call-info', '.peer-name', '.call-controls', '.action-icon', '.reject .action-label', '.audio-stage', '.media-health-banner', '.pc-call-devices']
        return Object.fromEntries(selectors.map(selector => {
          const node = document.querySelector(selector), rect = node.getBoundingClientRect(), style = getComputedStyle(node)
          return [selector, { x: rect.x, y: rect.y, width: rect.width, height: rect.height, right: rect.right, bottom: rect.bottom, display: style.display, position: style.position }]
        }))
      })
      const main = metrics['.pc-main'], surface = metrics['#desktop-call-surface'], controls = metrics['.call-controls']
      assert.ok(Math.abs(surface.width - main.width) <= 1, 'Call must use remaining workspace width, not 100vw')
      const inside = (child, parent, label) => { assert.ok(child.x >= parent.x - 1 && child.y >= parent.y - 1 && child.right <= parent.right + 1 && child.bottom <= parent.bottom + 1, `${label} outside parent at ${viewport.width}x${viewport.height} ${mode}: ${JSON.stringify({ child, parent })}`) }
      for (const selector of ['.call-brand', '.call-info', '.peer-name', '.call-controls', '.pc-call-devices']) inside(metrics[selector], surface, selector)
      assert.equal(controls.display, 'flex', 'Mobile audio grid must not override PC toolbar')
      assert.equal(metrics['.action-icon'].width, 44)
      assert.notEqual(metrics['.reject .action-label'].display, 'none', 'PC hangup label must remain visible')
      if (mode !== 'audio') {
        inside(metrics['.video-thumbnail'], metrics['.video-stage'], 'thumbnail')
        assert.ok(Math.abs(metrics['.video-stage'].bottom - (surface.bottom - 120)) <= 1, 'Video stage reserves the control region')
        assert.ok(metrics['.video-thumbnail'].y >= metrics['.pc-call-devices'].bottom + 8, 'Device button must not cover thumbnail')
        assert.ok(Math.abs(metrics['.call-info'].x - surface.x - 160) <= 1, 'Video name must be placed from left edge, not shifted from flex center')
        assert.ok(Math.abs(metrics['.call-info'].y - surface.y - 24) <= 1, 'Dialing state must not inherit mobile top margin')
      } else {
        inside(metrics['.audio-stage'], surface, 'audio avatar')
        assert.ok(metrics['.call-info'].y >= metrics['.audio-stage'].bottom + 8, 'Audio identity must not overlap avatar')
        assert.ok(metrics['.call-info'].bottom <= controls.y, 'Audio identity must not overlap controls')
      }
      if (mode === 'video-error') { inside(metrics['.media-health-banner'], surface, 'error feedback'); assert.ok(metrics['.media-health-banner'].bottom <= controls.y, 'Error feedback must not cover controls') }
      if (viewport.height > 500) await page.screenshot({ path: path.join(artifacts, `call-layout-${mode}-${viewport.width}.png`) })
      results.push({ viewport, mode, metrics })
    }
  }
  assert.deepEqual(errors, []); assert.deepEqual(blocked, [])
  writeFileSync(path.join(artifacts, 'call-layout-results.json'), JSON.stringify({ scope: 'offline CSS-only fixture; no account, media capture or business API; real RTC verified separately', results, errors, blocked }, null, 2))
  console.log(`PASS PC call layout: ${results.length} viewport/state cases; surface bounds, branding, metadata, thumbnail, toolbar and feedback. CSS-only, not media acceptance.`)
} finally { if (browser) await browser.close(); await new Promise(resolve => server.close(resolve)) }
