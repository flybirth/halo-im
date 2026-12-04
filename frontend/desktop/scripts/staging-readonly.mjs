import assert from 'node:assert/strict'

// Optional real-staging UI phase. The caller owns authentication and browser
// lifecycle. This helper never performs direct requests, starts media, opens a
// stream, submits account changes, or opens external links. Search forms are
// read-only GET requests. Existing server-side read reconciliation is unchanged.
export async function runStagingReadonly({ a, b, report, shot, run }) {
  assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1', 'Explicit staging opt-in required')
  assert.match(String(run), /^[A-Za-z0-9T_.:-]{8,60}$/)
  assert.ok(a?.page && a?.context && a?.record?.userID && b?.page && b?.context && b?.record?.userID)
  assert.notEqual(String(a.record.userID), String(b.record.userID))
  const allowedOrigins = new Set(['http://127.0.0.1:5173', 'https://test.linkx.buzz'])
  for (const client of [a, b]) assert.ok(allowedOrigins.has(new URL(client.page.url()).origin), 'Only staging is permitted')
  const blocked = [], completed = [], pending = []
  let stage = 'initial-safety', activeClient = 'a'
  class AccessPending extends Error { constructor(path) { super('STAGING_READ_ACCESS_PENDING'); this.path = path } }
  function safeFailure(failure) {
    const errorName = String(failure?.name || 'Error').replace(/[^A-Za-z0-9_]/g, '').slice(0, 60) || 'Error'
    const messageFirstLine = String(failure?.message || 'Unknown failure').split(/\r?\n/, 1)[0]
      .replace(/\u001b\[[0-9;]*m/g, '')
      .replace(/\b(?:https?|wss?|webrtc):\/\/[^\s"'<>]+/gi, '[URL]')
      .replace(/\bBearer\s+\S+/gi, 'Bearer [REDACTED]')
      .replace(/\b(password|pwd|token|txSecret|userSig|secret|authorization|licenseKey)["']?\s*[:=]\s*["']?[^\s"'&},;]+/gi, '$1=[REDACTED]')
      .replace(/[A-Za-z0-9_-]{32,}/g, '[OPAQUE]')
      .replace(/[\u0000-\u001f\u007f]/g, ' ').slice(0, 300)
    return { errorName, messageFirstLine }
  }
  const guards = [a, b].map((client, index) => [client, async route => {
    const request = route.request()
    if (request.method() === 'GET') return route.fallback()
    blocked.push({ client: index ? 'b' : 'a', path: new URL(request.url()).pathname, method: request.method() })
    return route.abort('blockedbyclient')
  }])
  const waiting = (page, path, matches = () => true) => page.waitForResponse(response => {
    const url = new URL(response.url())
    return url.pathname === path && response.request().method() === 'GET' && matches(url)
  }, { timeout: 45000 })
  async function read(response) {
    const payload = await response.json().catch(() => null)
    if (response.status() === 403 || (response.status() === 200 && Number(payload?.code) === 403)) throw new AccessPending(new URL(response.url()).pathname)
    assert.equal(response.status(), 200, 'A real read must return HTTP 200')
    assert.ok(payload && typeof payload === 'object' && payload.code === 0 && Object.hasOwn(payload, 'data'), 'A real read must explicitly confirm code 0 and data')
    return payload.data
  }
  const object = value => { assert.ok(value && typeof value === 'object' && !Array.isArray(value), 'Expected real business object'); return value }
  function rows(value) {
    if (Array.isArray(value)) return value
    for (const key of ['records', 'list', 'items']) if (Array.isArray(value?.[key])) return value[key]
    assert.fail('Expected explicit business list; null/error is never an empty list')
  }
  async function identity(client) {
    const value = await client.page.evaluate(() => {
      for (let instance = document.querySelector('.pc-workspace')?.__vueParentComponent; instance; instance = instance.parent) {
        const state = instance.setupState
        if (state && typeof state.getLoginUserIDSync === 'function') return { business: state.getIMUserID(), sdk: state.getLoginUserIDSync() }
      }
      return null
    })
    assert.equal(String(value?.business || ''), String(client.record.userID), 'Business identity must remain the dedicated account')
    assert.equal(String(value?.sdk || ''), String(client.record.userID), 'SDK identity must remain the dedicated account')
    assert.equal(await client.page.locator('.pc-media-workspace').count(), 0, 'Read-only navigation must never mount media')
  }
  async function section(client, name) {
    await client.page.bringToFront()
    await identity(client)
    await client.page.locator('.pc-nav-item').filter({ hasText: new RegExp(`^${name}$`) }).click()
    const view = client.page.locator('.pc-main .pc-page:visible')
    await view.getByRole('heading', { name, level: 1, exact: true }).waitFor({ timeout: 45000 })
    assert.equal(await view.count(), 1)
    return view
  }
  async function ready(client, selector) {
    await client.page.waitForFunction(selector => {
      const control = document.querySelector(selector)
      return control && !control.disabled
    }, selector, { timeout: 45000 })
  }
  async function noErrors(view) { assert.equal(await view.getByRole('alert').count(), 0, 'A visible read error cannot be accepted as success') }
  async function account(client) {
    const view = await section(client, '我的')
    await ready(client, '.pc-account > .pc-page-heading button')
    return view
  }
  async function accountRead(client, label, path) {
    const view = await account(client)
    const [response] = await Promise.all([
      waiting(client.page, path),
      view.getByRole('navigation', { name: '账号设置', exact: true }).getByRole('button', { name: label, exact: true }).click(),
    ])
    const value = object(await read(response))
    await ready(client, '.pc-account > .pc-page-heading button')
    await noErrors(view)
    return { view, value }
  }
  async function live(client, label) {
    const view = await section(client, '直播')
    const [response] = await Promise.all([waiting(client.page, '/front/api/live/list'), view.getByRole('button', { name: '刷新', exact: true }).click()])
    const values = rows(await read(response))
    await view.getByRole('button', { name: '刷新', exact: true }).waitFor({ state: 'visible', timeout: 45000 })
    await noErrors(view)
    const expected = values.filter(row => row?.stream_id && (!row.status || row.status === 'live'))
    const cards = view.locator('.stream-card')
    assert.equal(await cards.count(), expected.length)
    for (let index = 0; index < expected.length; index++) {
      assert.equal(await cards.nth(index).getByRole('heading', { level: 2 }).textContent(), expected[index].title || 'LINKX 直播')
      assert.equal((await cards.nth(index).locator('p').textContent()).trim(), `直播 ID：${expected[index].stream_id}`)
      assert.equal(await cards.nth(index).getByRole('button', { name: '观看', exact: true }).count(), 1)
    }
    if (!expected.length) await view.getByRole('heading', { name: '现在还没有直播', exact: true }).waitFor()
    assert.equal(await view.locator('#pc-live-id').inputValue(), '')
    assert.equal(await view.getByRole('button', { name: '进入直播', exact: true }).isDisabled(), true)
    await shot(client.page, `readonly-live-${label}`)
    report(`real live listing ${label}`, { status: 'passed', count: expected.length, openedStream: false, capture: false })
    pending.push({ client: label, scope: 'live-media', reason: expected.length ? 'Existing streams were listed, never opened or modified' : 'No active stream; playback was not claimed' })
  }
  async function favorites(client, label) {
    const view = await section(client, '收藏')
    await ready(client, '.favorite-search button')
    for (const keyword of ['', `LINKX PC只读检索 ${run}`]) {
      await view.getByRole('textbox', { name: '搜索收藏', exact: true }).fill(keyword)
      const [response] = await Promise.all([
        waiting(client.page, '/front/api/favorite/list', url => url.searchParams.get('keyword') === keyword && url.searchParams.get('page') === '1'),
        view.getByRole('button', { name: '搜索', exact: true }).click(),
      ])
      const values = rows(await read(response))
      await ready(client, '.favorite-search button')
      await noErrors(view)
      const cards = view.locator('.favorites-grid > .favorite')
      assert.equal(await cards.count(), values.length)
      for (let index = 0; index < values.length; index++) {
        assert.equal(await cards.nth(index).locator('.sender').textContent(), values[index].sender_name || 'LINKX 用户')
        assert.equal(await cards.nth(index).locator('.summary').textContent(), values[index].content_summary || '收藏的消息')
      }
      if (!values.length) await view.getByRole('heading', { name: '还没有相关收藏', exact: true }).waitFor()
      report(`real favorites ${keyword ? 'search' : 'list'} ${label}`, { status: 'passed', count: values.length, mutated: false, openedOriginal: false })
      await shot(client.page, `readonly-favorites-${keyword ? 'search' : 'list'}-${label}`)
    }
  }
  async function profile(client, label) {
    const { view, value } = await accountRead(client, '个人资料', '/front/api/user/profile')
    assert.equal(String(value.user_id), String(client.record.userID))
    assert.equal(value.username, client.record.account)
    assert.equal(await view.getByLabel('昵称', { exact: true }).inputValue(), String(value.nickname || ''))
    assert.equal(await view.getByLabel('个性签名', { exact: true }).inputValue(), String(value.signature || ''))
    assert.equal(await view.getByLabel('生日', { exact: true }).inputValue(), String(value.birthday || '').slice(0, 10))
    assert.equal(await view.getByRole('button', { name: '保存修改', exact: true }).isDisabled(), true)
    await shot(client.page, `readonly-profile-${label}`)
    report(`real own profile ${label}`, { status: 'passed', ownerMatched: true, unsavedChanges: false })
  }
  async function privacy(client, label) {
    const { view, value } = await accountRead(client, '隐私', '/front/api/user/privacy')
    await view.getByRole('heading', { name: '隐私', exact: true }).waitFor()
    for (const [key, text] of [['online_visibility', '谁可以查看我的在线状态'], ['group_invite_permission', '谁可以邀请我加入群聊']]) {
      assert.ok(Object.hasOwn(value, key) && [0, 1, 2, '0', '1', '2'].includes(value[key]), `Privacy ${key} must explicitly be an enum value`)
      // For a wrapping label, Playwright includes the SELECT's OPTION text in
      // getByLabel's full text. Match the caption's label, then require exactly
      // one SELECT and independently verify the direct-text caption precisely.
      const control = view.locator('.pc-account-form > label').filter({ hasText: new RegExp(`^${text}`) }).locator('select')
      await control.waitFor({ state: 'visible' })
      assert.equal(await control.count(), 1, `Privacy ${key} must identify exactly one select`)
      const caption = await control.evaluate(element => [...element.closest('label').childNodes].filter(node => node.nodeType === Node.TEXT_NODE).map(node => node.textContent).join('').trim())
      assert.equal(caption, text, `Privacy ${key} visible caption must match`)
      assert.equal(await control.isEnabled(), true, `Privacy ${key} must finish loading before comparison`)
      assert.equal(await control.inputValue(), String(Number(value[key])), `Privacy ${key} must match the real server value`)
    }
    assert.ok(Object.hasOwn(value, 'allow_group_friend_add') && [0, 1, '0', '1', true, false].includes(value.allow_group_friend_add), 'Privacy group friend addition must explicitly be a boolean or zero/one')
    assert.equal(await view.getByLabel('允许群成员通过群聊添加我为好友', { exact: true }).isChecked(), Number(value.allow_group_friend_add) === 1, 'Privacy checkbox must match the real server value')
    await shot(client.page, `readonly-privacy-${label}`)
    report(`real privacy settings ${label}`, { status: 'passed', changedSettings: false })
  }
  async function invitations(client, label) {
    const { view, value } = await accountRead(client, '邀请好友', '/front/api/user/invite_info')
    assert.ok(typeof value.invite_code === 'string' && value.invite_code.length > 0)
    object(value.stats)
    assert.ok(Array.isArray(value.records) && Array.isArray(value.trend))
    const metrics = ['total', 'today', 'week', 'active'].map(key => { assert.ok(Object.hasOwn(value.stats, key) && Number.isFinite(Number(value.stats[key])) && Number(value.stats[key]) >= 0); return Number(value.stats[key]) })
    assert.equal((await view.locator('.pc-invite-code').textContent()).trim(), value.invite_code)
    assert.deepEqual((await view.locator('.pc-invite-metrics strong').allTextContents()).map(Number), metrics)
    assert.equal(await view.locator('.pc-invite-record').count(), value.records.length)
    assert.equal(await view.locator('.pc-invite-trend > div').count(), value.trend.length)
    const link = new URL(value.invite_link)
    assert.ok(['http:', 'https:'].includes(link.protocol) && !link.username && !link.password)
    const invitationQuery = new URLSearchParams(link.hash.includes('?') ? link.hash.split('?')[1] : link.search)
    assert.equal(invitationQuery.get('invitation_code'), value.invite_code)
    if (!allowedOrigins.has(link.origin)) pending.push({ client: label, scope: 'invitation-target', reason: 'Test API returned an invitation host outside staging; no link was opened or copied', host: link.hostname })
      else {
        assert.equal(link.origin, 'https://test.linkx.buzz')
        assert.equal(link.hash.split('?')[0], '#/pages/login/register')
        report(`real staging invitation target ${label}`, { status: 'passed', host: link.hostname, registrationPath: true, invitationCodeMatched: true })
      }
    await shot(client.page, `readonly-invitation-statistics-${label}`)
    report(`real invitation statistics ${label}`, { status: 'passed', recordCount: value.records.length, trendDays: value.trend.length, openedOrCopiedLink: false })
  }
  async function preferences(client, label) {
    const view = await account(client), nav = view.getByRole('navigation', { name: '账号设置', exact: true })
    const permission = await client.page.evaluate(() => typeof Notification === 'undefined' ? 'unsupported' : Notification.permission)
    await nav.getByRole('button', { name: '消息通知', exact: true }).click()
    await view.getByRole('heading', { name: '消息通知', exact: true }).waitFor()
    await view.getByText('需要保持 LINKX 网页打开并联网。关闭网页后的离线推送不受浏览器版支持；锁屏是否显示由浏览器和系统决定。', { exact: true }).waitFor()
    assert.equal(await client.page.evaluate(() => typeof Notification === 'undefined' ? 'unsupported' : Notification.permission), permission)
    await nav.getByRole('button', { name: '账号安全', exact: true }).click()
    await view.getByRole('heading', { name: '修改密码', exact: true }).waitFor()
    for (const text of ['当前密码', '新密码', '再次输入新密码']) assert.equal(await view.getByLabel(text, { exact: true }).inputValue(), '')
    await nav.getByRole('button', { name: '帮助与反馈', exact: true }).click()
    await view.getByRole('heading', { name: '常见问题', exact: true }).waitFor()
    assert.equal(await view.getByRole('button', { name: '提交反馈', exact: true }).isDisabled(), true)
    await nav.getByRole('button', { name: '关于 linkx', exact: true }).click()
    const line = view.getByText(/^当前线路：/)
    assert.equal(await line.count(), 0, 'Internal route information must not appear by default')
    for (let index = 0; index < 5; index++) await view.getByRole('button', { name: '版本信息', exact: true }).click()
    await line.waitFor()
    const shownOrigin = (await line.textContent()).replace(/^当前线路：/, '').trim()
    assert.ok(allowedOrigins.has(shownOrigin), 'Desktop route must remain pinned to staging')
    await shot(client.page, `readonly-about-route-${label}`)
    await nav.getByRole('button', { name: '消息通知', exact: true }).click()
    assert.equal(await line.count(), 0, 'Diagnostic reveal must reset when leaving About')
    await noErrors(view)
    report(`account navigation and safe defaults ${label}`, { status: 'passed', notificationPermissionUnchanged: true, credentialFieldsEmpty: true, versionRevealRequiresFiveClicks: true })
  }
  async function perform(client, label, name, action) {
    activeClient = label; stage = name
    try { await action(client, label); await identity(client); completed.push({ client: label, scope: name }) }
    catch (failure) {
      if (!(failure instanceof AccessPending)) throw failure
      // Denial must be visible as an error; never treat an empty fallback as a
      // successful read or silently grant permission for test convenience.
      await client.page.locator('.pc-main .pc-page:visible').getByRole('alert').first().waitFor({ state: 'visible', timeout: 45000 })
      const item = { client: label, scope: name, endpoint: failure.path, reason: 'Real endpoint denied access; permission was not changed' }
      pending.push(item)
      report(`read-only ${name} ${label} requires access`, { status: 'pending', ...item })
    }
  }
  try {
    for (const [client, handler] of guards) await client.context.route('**/front/api/**', handler)
    for (const [label, client] of [['a', a], ['b', b]]) {
      for (const [name, action] of [['live-list', live], ['favorites', favorites], ['own-profile', profile], ['privacy', privacy], ['invitation-statistics', invitations], ['account-navigation', preferences]]) await perform(client, label, name, action)
    }
    assert.deepEqual(blocked, [], 'No business mutations should be attempted during read-only acceptance')
    for (const item of pending) report('read-only scope still pending', { status: 'pending', ...item })
    report('real read-only navigation complete', { status: 'passed', completedScopes: completed.length, pendingScopes: pending.length, businessWrites: 0, mediaJoinedOrCaptured: false })
    return { status: pending.length ? 'partial' : 'passed', completed, pending, businessWrites: 0, mediaJoinedOrCaptured: false }
  } catch (failure) {
    report('real read-only navigation failed', { status: 'failed', stage, client: activeClient, ...safeFailure(failure), completedScopes: completed.length, pending, blocked, mediaJoinedOrCaptured: false })
    throw new Error(`STAGING_READONLY_FAILED_${stage.toUpperCase().replace(/[^A-Z0-9_]/g, '_')}`)
  } finally {
    for (const [client, handler] of guards) await client.context.unroute('**/front/api/**', handler)
  }
}
