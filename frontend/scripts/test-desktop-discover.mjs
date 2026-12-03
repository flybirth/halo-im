import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { computed, effectScope, nextTick, reactive, ref, watch } from 'vue'

// Real production setup with Vue's own refs/watchers. All configuration and
// content are synthetic in-memory values; no HTTP, login or browser navigation.
const read = path => readFileSync(new URL(path, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const loadModule = async path => import(`data:text/javascript;base64,${Buffer.from(read(path)).toString('base64')}`)
const { createOwnedRequest } = await loadModule('../desktop/services/ownedRequest.js')
const { safeContentUrl } = await loadModule('../desktop/navigation.js')
const browser = await loadModule('../desktop/services/desktopBrowser.js')
const sfc = read('../desktop/components/DesktopDiscover.vue')
const source = sfc.match(/<script setup>([\s\S]*?)<\/script>/)[1].replace(/^import .*$/gm, '')
const article = { id: 'offline-article', title: '离线合成资讯', category: '测试', date: '2000-01-01', summary: '仅内存', paragraphs: ['无业务数据'] }
const flags = { discover_enabled: '1', discover_browser_enabled: '1', discover_apps_enabled: '1', discover_ads_enabled: '1', discover_news_enabled: '1', discover_fallback_enabled: '1' }
let passed = 0
async function test(name, action) { await action(); passed++; console.log(`PASS ${name}`) }
const deferred = () => { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no }); return { promise, resolve, reject } }
async function flush() { await nextTick(); for (let index = 0; index < 12; index++) await Promise.resolve(); await nextTick() }

async function harness(options = {}) {
  let owner = 'fixture-owner', session = 'fixture-session'
  const props = reactive({ active: options.active ?? false }), scope = effectScope(), cleanup = [], calls = []
  const control = { flags: { ...flags, ...options.flags }, apps: [], ads: [], news: [], get: options.get }
  const deps = {
    computed, ref, watch, defineProps: () => props, defineEmits: () => () => {}, defineExpose() {}, onUnmounted: callback => cleanup.push(callback),
    discoverArticles: [article], config: { initializeRuntimeOrigin: async () => {}, getBusinessUrl: () => 'https://fixture.invalid' },
    getAppConfig: () => ({ ...flags, ...options.flags }), getIMUserID: () => owner, getAuthSessionID: () => session, getBusinessToken: () => 'memory-token',
    safeContentUrl, createOwnedRequest, ...browser,
    createDesktopBusinessClient: () => ({
      get: async path => {
        calls.push(path)
        if (control.get) return control.get(path)
        if (path === '/front/api/app_config') return { code: 0, data: { ...control.flags } }
        const section = path.split('/').at(-1)
        assert.ok(['apps', 'ads', 'news'].includes(section), `unexpected route ${path}`)
        return { code: 0, data: control[section].map(row => ({ ...row })) }
      }, dispose: () => calls.push('dispose'),
    }),
  }
  const state = scope.run(() => new Function(...Object.keys(deps), `${source}\nreturn { load, openRoute, openUrl, openArticle, apps, ads, news, settings, detail, detailAllowed, fallback, loading, loaded, error, linkError }`)(...Object.values(deps)))
  await flush()
  return {
    ...state, control, calls, props,
    replaceIdentity(nextOwner, nextSession) { owner = nextOwner; session = nextSession },
    async active(value) { props.active = value; await flush() },
    dispose() { for (const callback of cleanup) callback(); scope.stop() },
  }
}

await test('real setup loads only existing discovery endpoints and bounds ads to three', async () => {
  const run = await harness()
  try {
    run.control.apps = [{ id: 1, name: '离线应用', target_url: 'https://fixture.invalid/app' }]
    run.control.ads = [1, 2, 3, 4].map(id => ({ id, title: '合成推荐' }))
    await run.active(true)
    assert.deepEqual([...run.calls].sort(), ['/front/api/app_config', '/front/api/discover/ads', '/front/api/discover/apps', '/front/api/discover/news'].sort())
    assert.equal(run.apps.value.length, 1); assert.equal(run.ads.value.length, 3); assert.equal(run.loaded.value, true)
  } finally { run.dispose() }
})

await test('refresh disabling discovery closes an already-open external detail and stops section reads', async () => {
  const run = await harness()
  try {
    run.openUrl('https://fixture.invalid/service'); assert.equal(run.detailAllowed.value, true)
    run.control.flags.discover_enabled = '0'; await run.load(); await flush()
    assert.equal(run.detail.value, null); assert.equal(run.settings.value.discover_enabled, '0')
    assert.deepEqual(run.calls, ['/front/api/app_config'])
  } finally { run.dispose() }
})

await test('direct browser/article routes cannot bypass master or section feature flags', async () => {
  for (const [flag, route, params] of [
    ['discover_enabled', '/pages/discover/browser/index', { url: 'https://fixture.invalid' }],
    ['discover_browser_enabled', '/pages/discover/browser/index', { url: 'https://fixture.invalid' }],
    ['discover_enabled', '/pages/discover/article/index', { id: article.id }],
    ['discover_news_enabled', '/pages/discover/article/index', { id: article.id }],
    ['discover_fallback_enabled', '/pages/discover/article/index', { id: article.id }],
  ]) {
    const run = await harness({ flags: { [flag]: '0' } })
    try { assert.equal(run.openRoute(route, params), true); assert.equal(run.detail.value, null); assert.ok(run.linkError.value); assert.equal(run.calls.length, 0) }
    finally { run.dispose() }
  }
})

await test('app and advertisement links use their own switches, independent of the address bar switch', async () => {
  const run = await harness({ flags: { discover_browser_enabled: '0' } })
  try {
    for (const section of ['apps', 'ads', 'news']) {
      run.openUrl(`https://fixture.invalid/${section}`, section)
      assert.equal(run.detail.value.source, section); assert.equal(run.detailAllowed.value, true)
      run.settings.value[`discover_${section}_enabled`] = '0'; await flush()
      assert.equal(run.detail.value, null)
      run.openUrl(`https://fixture.invalid/${section}`, section); assert.equal(run.detail.value, null)
    }
    // These are the production template bindings, not fixture-only parameters.
    assert.match(sfc, /openUrl\(app\.target_url \|\| app\.url, 'apps'\)/)
    assert.match(sfc, /openUrl\(ad\.target_url, 'ads'\)/)
    assert.match(sfc, /openUrl\(item\.target_url \|\| item\.url, 'news'\)/)
  } finally { run.dispose() }
})

await test('refresh disabling browser closes browser detail but does not disable application details', async () => {
  const run = await harness()
  try {
    run.openUrl('https://fixture.invalid/browser'); run.control.flags.discover_browser_enabled = '0'
    await run.load(); await flush(); assert.equal(run.detail.value, null)
    run.openUrl('https://fixture.invalid/app', 'apps'); assert.equal(run.detail.value.source, 'apps')
    assert.equal(run.detailAllowed.value, true)
  } finally { run.dispose() }
})

await test('fallback is available only without remote news and closes when fallback permission changes', async () => {
  const run = await harness()
  try {
    assert.equal(run.fallback.value.length, 1)
    run.openRoute('/pages/discover/article/index', { id: article.id }); assert.equal(run.detail.value.article.id, article.id)
    run.control.flags.discover_fallback_enabled = '0'; run.control.news = [{ id: 1, title: '合成远程标题' }]
    await run.load(); await flush(); assert.equal(run.detail.value, null); assert.deepEqual(run.fallback.value, [])
    run.openUrl('https://fixture.invalid/news', 'news'); assert.equal(run.detailAllowed.value, true)
  } finally { run.dispose() }
})

await test('disabled sections never fetch content and discard stale section lists on refresh', async () => {
  const run = await harness()
  try {
    run.apps.value = [{ id: 1 }]; run.ads.value = [{ id: 2 }]; run.news.value = [{ id: 3 }]
    for (const section of ['apps', 'ads', 'news']) run.control.flags[`discover_${section}_enabled`] = '0'
    await run.load()
    assert.deepEqual(run.calls, ['/front/api/app_config'])
    assert.deepEqual(run.apps.value, []); assert.deepEqual(run.ads.value, []); assert.deepEqual(run.news.value, [])
  } finally { run.dispose() }
})

await test('dangerous/credential URLs and unknown articles clear stale detail so the error is actually visible', async () => {
  const run = await harness()
  try {
    for (const value of ['javascript:alert(1)', 'data:text/html,unsafe', 'file:///private', 'https://user:password@fixture.invalid', '//fixture.invalid', '']) {
      run.openUrl('https://fixture.invalid/old'); assert.ok(run.detail.value)
      run.openRoute('/pages/discover/browser/index', { url: value })
      assert.equal(run.detail.value, null, value); assert.match(run.linkError.value, /有效|不可用|未开放/)
    }
    run.openArticle(article.id); run.openArticle('missing-article')
    assert.equal(run.detail.value, null); assert.match(run.linkError.value, /不可用/)
    assert.equal(run.openRoute('/pages/unrelated/index'), false)
  } finally { run.dispose() }
})

await test('valid known article scheme resolves local content without a business request', async () => {
  const run = await harness()
  try {
    run.openUrl(`linkx://article/${article.id}`, 'news')
    assert.equal(run.detail.value.article.id, article.id); assert.equal(run.calls.length, 0)
    assert.equal(run.detailAllowed.value, true)
  } finally { run.dispose() }
})

await test('late configuration from another owner or a replaced same-owner session is ignored before section dispatch', async () => {
  for (const [owner, session] of [['other-owner', 'other-session'], ['fixture-owner', 'new-session']]) {
    const config = deferred(), run = await harness({ get: () => config.promise })
    try {
      const pending = run.load(); run.replaceIdentity(owner, session)
      config.resolve({ data: { ...flags, discover_enabled: '0' } }); await pending
      assert.equal(run.settings.value.discover_enabled, '1'); assert.deepEqual(run.calls, ['/front/api/app_config'])
    } finally { run.dispose() }
  }
})

await test('unmount ignores late configuration and content without triggering new reads', async () => {
  const config = deferred(), run = await harness({ get: () => config.promise })
  const pending = run.load(); run.dispose(); config.resolve({ data: { ...flags, discover_enabled: '0' } }); await pending
  assert.equal(run.settings.value.discover_enabled, '1'); assert.deepEqual(run.calls, ['/front/api/app_config', 'dispose'])
})

await test('partial failures and malformed section data retain prior content while surfacing a Chinese error', async () => {
  const run = await harness()
  try {
    run.apps.value = [{ id: 1, name: '保留应用' }]; run.ads.value = [{ id: 2, title: '保留推荐' }]
    run.control.get = async path => {
      if (path.endsWith('/app_config')) throw new Error('synthetic config failure')
      if (path.endsWith('/apps')) throw new Error('synthetic transport failure')
      if (path.endsWith('/ads')) return { data: { invalid: true } }
      return { data: [{ id: 3, title: '成功加载资讯' }] }
    }
    await run.load()
    assert.equal(run.apps.value[0].name, '保留应用'); assert.equal(run.ads.value[0].title, '保留推荐')
    assert.equal(run.news.value[0].title, '成功加载资讯'); assert.match(run.error.value, /部分内容未能加载/)
    assert.doesNotMatch(run.error.value, /synthetic/); assert.equal(run.loading.value, false)
  } finally { run.dispose() }
})

await test('a pending refresh blocks duplicate config and content requests', async () => {
  const config = deferred(), run = await harness({ get: async path => path.endsWith('/app_config') ? config.promise : { data: [] } })
  try {
    const pending = run.load(); await run.load(); assert.deepEqual(run.calls, ['/front/api/app_config'])
    config.resolve({ data: { ...flags } }); await pending
    assert.equal(run.calls.length, 4); assert.equal(run.loading.value, false)
  } finally { run.dispose() }
})

await test('address input preserves the mobile search provider without accepting unsafe schemes or credentials', () => {
  assert.equal(browser.desktopBrowserTarget('fixture.invalid/path'), 'https://fixture.invalid/path')
  assert.equal(browser.desktopBrowserTarget(' 搜索内容 '), 'https://www.bing.com/search?q=%E6%90%9C%E7%B4%A2%E5%86%85%E5%AE%B9')
  assert.equal(browser.desktopBrowserTarget('https://fixture.invalid/?a=1'), 'https://fixture.invalid/?a=1')
  for (const value of ['', 'javascript:alert(1)', 'file:///secret', 'https://user:secret@fixture.invalid', '//fixture.invalid']) assert.throws(() => browser.desktopBrowserTarget(value))
})
await test('recent sites are bounded/deduplicated/account-isolated and storage failures are harmless', () => {
  const values = new Map(), storage = { getItem: key => values.get(key), setItem: (key, value) => values.set(key, value), removeItem: key => values.delete(key) }
  const a = browser.createDesktopBrowserRecents('a', storage), b = browser.createDesktopBrowserRecents('b', storage)
  for (let index = 0; index < 20; index++) a.add(`https://fixture.invalid/${index}`)
  assert.equal(a.read().length, 8); assert.deepEqual(b.read(), [])
  a.add('https://fixture.invalid/19'); assert.equal(a.read().length, 8)
  b.add('https://fixture.invalid/b'); a.clear(); assert.equal(b.read().length, 1)
  const broken = browser.createDesktopBrowserRecents('a', { getItem() { throw new Error('blocked') }, setItem() { throw new Error('blocked') }, removeItem() { throw new Error('blocked') } })
  assert.deepEqual(broken.read(), []); assert.equal(broken.add('https://fixture.invalid').length, 1); assert.deepEqual(broken.clear(), [])
})
console.log(`Desktop discovery: ${passed} groups passed (actual setup; entirely offline).`)
