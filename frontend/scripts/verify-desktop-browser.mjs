import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { readFileSync, existsSync, mkdirSync, writeFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { createDesktopCompiler } from '../desktop/build/native-controls.mjs'

// Isolated, offline browser verification. No saved browser profile, account,
// server write, real message, camera or microphone is used by this test.
const frontend = fileURLToPath(new URL('../', import.meta.url))
const distribution = path.join(frontend, 'dist/build/h5')
const artifacts = path.join(frontend, 'dist/desktop-verification')
assert.ok(existsSync(path.join(distribution, 'index.html')), 'Build H5 first')
const modulePath = process.env.LINKX_BROWSER_MODULE
const { chromium } = await import(modulePath ? pathToFileURL(modulePath).href : 'playwright-core')
const compiler = createDesktopCompiler()
const fixtureSource = `<template><main class="pc-login"><form @submit.prevent="count++"><label for="text">输入</label><input id="text" v-model="text" ref="input" /><textarea id="multiline" v-model="text" /><button id="send" :disabled="!text" type="submit">发送</button><input id="file" type="file" @change="fileName = $event.target.files[0]?.name || ''" /><output id="value">{{ text }}</output><output id="file-name">{{ fileName }}</output><output id="count">{{ count }}</output><button id="focus" type="button" @click="input.focus()">聚焦输入框</button></form></main></template><script setup>import { ref } from 'vue'; const text = ref(''), fileName = ref(''), count = ref(0), input = ref(null)</script>`
const descriptor = compiler.parse(fixtureSource, { filename: path.join(frontend, 'desktop/components/OfflineFixture.vue') }).descriptor
const fixtureJS = compiler.compileScript(descriptor, { id: 'offline-controls', inlineTemplate: true }).content
const fixtureHtml = '<!doctype html><html><head><meta charset="UTF-8"><script type="importmap">{"imports":{"vue":"/__vue.js"}}</script></head><body><div id="app"></div><script type="module">import { createApp } from "vue"; import Fixture from "/__fixture.js"; createApp(Fixture).mount("#app")</script></body></html>'
const mime = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png', '.woff2': 'font/woff2', '.wasm': 'application/wasm' }
const server = createServer((request, response) => {
  try {
    const pathname = new URL(request.url, 'http://127.0.0.1').pathname
    if (pathname === '/__fixture.html') { response.setHeader('Content-Type', 'text/html; charset=utf-8'); response.end(fixtureHtml); return }
    if (pathname === '/__fixture.js') { response.setHeader('Content-Type', 'text/javascript'); response.end(fixtureJS); return }
    if (pathname === '/__vue.js') { response.setHeader('Content-Type', 'text/javascript'); response.end(readFileSync(path.join(frontend, 'node_modules/vue/dist/vue.runtime.esm-browser.prod.js'))); return }
    const file = path.resolve(distribution, `.${decodeURIComponent(pathname === '/' ? '/index.html' : pathname)}`)
    const relative = path.relative(distribution, file)
    if (relative.startsWith('..') || path.isAbsolute(relative) || !existsSync(file)) { response.writeHead(404); response.end(); return }
    response.setHeader('Content-Type', `${mime[path.extname(file)] || 'application/octet-stream'}; charset=utf-8`)
    response.end(readFileSync(file))
  } catch { response.writeHead(404); response.end() }
})
await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const origin = `http://127.0.0.1:${server.address().port}`
let browser
const results = [], errors = [], blocked = []
try {
  browser = await chromium.launch({ headless: true, ...(process.env.LINKX_BROWSER_EXECUTABLE ? { executablePath: process.env.LINKX_BROWSER_EXECUTABLE } : {}) })
  const context = await browser.newContext({ viewport: { width: 1440, height: 960 }, locale: 'zh-CN', serviceWorkers: 'block' })
  await context.route('**/*', route => {
    const url = new URL(route.request().url())
    if (url.origin !== origin || /^\/(front|auth|user|msg|group|friend|conversation|manager|object|jssdk)(\/|$)/.test(url.pathname)) {
      blocked.push({ host: url.hostname, path: url.pathname })
      return route.abort('blockedbyclient')
    }
    return route.continue()
  })
  const page = await context.newPage()
  page.on('pageerror', error => errors.push(error.message))
  await page.goto(`${origin}/#/pages/desktop/index`, { waitUntil: 'domcontentloaded' })
  await page.locator('input#pc-account').waitFor({ state: 'visible', timeout: 20000 })
  assert.equal(await page.locator('.pc-login uni-input, .pc-login uni-button, .pc-login uni-form').count(), 0)
  assert.equal(await page.locator('form button[type="submit"]').count(), 1)
  await page.locator('label[for="pc-account"]').click()
  assert.equal(await page.evaluate(() => document.activeElement.id), 'pc-account')
  await page.locator('#pc-account').fill('offline-ui-fixture')
  await page.locator('#pc-password').fill('not-a-real-password')
  // Stop before the real login handler: this tests Enter/form semantics only.
  await page.evaluate(() => { window.__submits = 0; window.__offlineSubmitGuard = event => { event.preventDefault(); event.stopImmediatePropagation(); window.__submits++ }; document.querySelector('.pc-login form').addEventListener('submit', window.__offlineSubmitGuard, true) })
  await page.locator('#pc-password').press('Enter')
  assert.equal(await page.evaluate(() => window.__submits), 1)
  const color = await page.locator('.pc-login .pc-login-submit').evaluate(element => getComputedStyle(element).backgroundColor)
  assert.equal(color, 'rgb(22, 93, 255)', 'Native button must retain desktop CSS after Uni processing')
  assert.equal(await page.locator('#pc-account').evaluate(element => Math.round(element.getBoundingClientRect().width)), 380, 'Scoped input/form styles must survive the global Uni CSS pass')
  results.push('Built H5: native DOM, label focus, keyboard submit and desktop button CSS')
  await page.locator('#pc-account').fill('')
  await page.locator('#pc-password').fill('')
  await page.evaluate(async () => { document.activeElement?.blur(); await document.fonts.ready })
  mkdirSync(artifacts, { recursive: true })
  await page.screenshot({ path: path.join(artifacts, 'desktop-login-1440.png'), fullPage: true })
  for (const width of [1024, 780, 640]) {
    await page.setViewportSize({ width, height: 900 })
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), true, `horizontal overflow at ${width}`)
    assert.equal(await page.locator('#pc-account').isVisible(), true)
  }
  results.push('Login layout: no horizontal overflow at 1440 / 1024 / 780 / 640 px')

  // These are the actual production registration/recovery forms, not fixtures.
  // We exercise only local transitions and validation: no code email, signup,
  // password reset or authentication request is ever submitted.
  await page.evaluate(() => document.querySelector('.pc-login form').removeEventListener('submit', window.__offlineSubmitGuard, true))
  for (const width of [1440, 1024, 640]) {
    await page.setViewportSize({ width, height: 960 })
    await page.getByRole('button', { name: '立即注册', exact: true }).click()
    await page.locator('#pc-username').waitFor()
    assert.equal(await page.evaluate(() => document.activeElement.tagName), 'H2')
    await page.locator('#pc-password').fill('offline-secret-not-real')
    await page.locator('#pc-code').fill('123456')
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), true, `registration overflow at ${width}`)
    await page.locator('.pc-login-submit').click()
    assert.match(await page.locator('[role="alert"]').textContent(), /邮箱/)
    await page.locator('#pc-password').fill(''); await page.locator('#pc-code').fill('')
    await page.evaluate(async () => { document.activeElement?.blur(); await document.fonts.ready })
    await page.screenshot({ path: path.join(artifacts, `desktop-register-${width}.png`), fullPage: true })
    await page.getByRole('button', { name: '← 返回登录', exact: true }).click()
    await page.getByRole('button', { name: '忘记密码？', exact: true }).click()
    assert.equal(await page.locator('#pc-password').inputValue(), '')
    assert.equal(await page.locator('#pc-code').inputValue(), '')
    assert.equal(await page.locator('#pc-username').count(), 0)
    await page.locator('.pc-login-submit').click()
    assert.match(await page.locator('[role="alert"]').textContent(), /邮箱/)
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth + 1), true, `recovery overflow at ${width}`)
    await page.evaluate(async () => { document.activeElement?.blur(); await document.fonts.ready })
    await page.screenshot({ path: path.join(artifacts, `desktop-recover-${width}.png`), fullPage: true })
    await page.getByRole('button', { name: '← 返回登录', exact: true }).click()
    assert.equal(await page.locator('#pc-password').inputValue(), '')
  }
  results.push('Built H5 account forms: register/recovery transitions, focus, Chinese validation, secret cleanup and responsive layout; no writes')

  await page.goto(`${origin}/__fixture.html`)
  await page.locator('#text').waitFor()
  assert.equal(await page.locator('#send').isDisabled(), true)
  await page.locator('#text').fill('中文输入')
  assert.equal(await page.locator('#value').textContent(), '中文输入')
  assert.equal(await page.locator('#send').isEnabled(), true)
  await page.locator('#text').press('Enter')
  assert.equal(await page.locator('#count').textContent(), '1')
  await page.locator('#text').evaluate(element => {
    element.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }))
    element.value = '组合中'
    element.dispatchEvent(new InputEvent('input', { bubbles: true, isComposing: true }))
  })
  assert.equal(await page.locator('#value').textContent(), '中文输入', 'IME must not commit a partially composed value')
  await page.locator('#text').evaluate(element => element.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true })))
  assert.equal(await page.locator('#value').textContent(), '组合中')
  await page.locator('#multiline').fill('换行\n第二行')
  assert.equal(await page.locator('#value').textContent(), '换行\n第二行')
  await page.locator('#file').setInputFiles({ name: '离线验证.txt', mimeType: 'text/plain', buffer: Buffer.from('Offline browser fixture only') })
  assert.equal(await page.locator('#file-name').textContent(), '离线验证.txt')
  await page.locator('#focus').click()
  assert.equal(await page.evaluate(() => document.activeElement.id), 'text')
  results.push('Scoped compiler fixture: reactive input/textarea, IME composition, FileList, DOM refs and submit')
  assert.deepEqual(errors, [], 'Unexpected browser exceptions')
  writeFileSync(path.join(artifacts, 'results.json'), JSON.stringify({ scope: 'offline local browser only; no real-account, delivery, media or deployment acceptance', results, browserErrors: errors, externalRequestsBlocked: blocked.length }, null, 2))
  results.forEach(result => console.log(`PASS ${result}`))
  console.log(`Browser evidence: ${path.relative(frontend, artifacts)}`)
} finally {
  if (browser) await browser.close()
  await new Promise(resolve => server.close(resolve))
}
