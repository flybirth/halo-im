import assert from 'node:assert/strict'

const origins = new Set(['http://127.0.0.1:5173', 'https://test.linkx.buzz'])
const destructive = /\/msg\/(?:clear_conversation_msg|user_clear_all_msg)(?:\?|$)/
export function allowedHistoryClear({ url, body, label, owner, conversationID, armed, attempts }) {
  const target = new URL(url)
  return origins.has(target.origin) && !target.search && !target.username && !target.password
    && target.pathname === '/msg/clear_conversation_msg' && label === 'a' && armed && attempts === 0
    && body && Object.keys(body).length === 2 && body.userID === owner
    && Array.isArray(body.conversationIDs) && body.conversationIDs.length === 1 && body.conversationIDs[0] === conversationID
}
async function selected(client) {
  return client.page.evaluate(() => {
    for (let vm = document.querySelector('.desktop-messages')?.__vueParentComponent; vm; vm = vm.parent) {
      const s = vm.setupState
      if (s?.state?.conversation) return { owner: s.state.account, id: s.state.conversation.conversationID, groupID: s.state.conversation.groupID, type: Number(s.state.conversation.conversationType) }
    }
    return null
  })
}

// Called only after the parent has verified its newly created group's exact
// response identity, owner and complete A/B roster, and one text was delivered.
export async function runStagingClearHistory({ a, b, scope, textID, marker, report, shot, manager, openNewGroupChat, assertOwner }) {
  assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1')
  const group = scope.snapshot()
  assert.ok(group.verified && group.writes.create === 1 && group.writes.textIntent === 1 && group.writes.quit === 0 && group.writes.dissolve === 0)
  assert.equal(a.record.account, 'flutter-test-0312-a'); assert.equal(b.record.account, 'flutter-test-0312-b')
  await assertOwner(a); await assertOwner(b)
  const before = await selected(a)
  assert.ok(before?.id && before.owner === a.record.userID && before.groupID === group.groupID && before.type === 3)
  const record = { groupID: group.groupID, conversationID: before.id, attempts: 0, blocked: 0, acknowledged: false, minSeq: 0, status: 'pending' }
  record.beforeMessage = await a.page.evaluate(id => {
    for (let vm = document.querySelector('.desktop-messages')?.__vueParentComponent; vm; vm = vm.parent) {
      const row = vm.setupState?.state?.messages?.find(message => message.clientMsgID === id)
      if (row) return { seq: row.seq, status: row.status }
    }
    return null
  }, textID)
  let armed = false
  const checkpoint = name => report(name, { clearHistory: { ...record } })
  const handlers = [[a, 'a'], [b, 'b']].map(([client, label]) => [client, async route => {
    let body; try { body = route.request().postDataJSON() } catch {}
    let same = false
    try { await assertOwner(client); same = JSON.stringify(await selected(a)) === JSON.stringify(before) } catch {}
    if (!same || route.request().method() !== 'POST' || !allowedHistoryClear({ url: route.request().url(), body, label, owner: a.record.userID, conversationID: before.id, armed, attempts: record.attempts })) {
      record.blocked++; checkpoint('unexpected history clear blocked'); return route.abort('blockedbyclient')
    }
    armed = false; record.attempts++
    checkpoint('single exact new-group history clear reserved before transport')
    return route.fallback()
  }])
  for (const [client, handler] of handlers) await client.context.route(destructive, handler)
  try {
    const panel = await manager(a, scope)
    const managed = await a.page.evaluate(() => {
      for (let vm = document.querySelector('.pc-relations')?.__vueParentComponent; vm; vm = vm.parent) {
        const s = vm.setupState
        if (s?.conversation) return { id: s.conversation.conversationID, groupID: s.conversation.groupID, owner: s.owner }
      }
      return null
    })
    assert.deepEqual(managed, { id: before.id, groupID: group.groupID, owner: a.record.userID })
    await panel.getByRole('button', { name: '清空聊天记录', exact: true }).click()
    const dialog = a.page.getByRole('alertdialog', { name: '清空聊天记录', exact: true })
    await dialog.getByRole('checkbox', { name: '我已了解此操作的影响', exact: true }).check()
    const clearAck = a.page.waitForResponse(r => new URL(r.url()).pathname === '/msg/clear_conversation_msg' && r.request().method() === 'POST', { timeout: 45000 }).then(async r => {
      const value = await r.json(); assert.equal(r.status(), 200); assert.equal(Number(value.errCode), 0)
      record.acknowledged = true; checkpoint('new-group history clear server ACK')
    })
    const cutoff = a.page.waitForResponse(r => {
      if (new URL(r.url()).pathname !== '/conversation/get_conversations' || r.request().method() !== 'POST') return false
      try { const body = r.request().postDataJSON(); return body.ownerUserID === a.record.userID && body.conversationIDs?.length === 1 && body.conversationIDs[0] === before.id } catch { return false }
    }, { timeout: 45000 }).then(async response => {
      const value = await response.json(); assert.equal(response.status(), 200); assert.equal(Number(value.errCode), 0)
      record.minSeq = value.data?.conversations?.[0]?.minSeq
      assert.ok(Number.isSafeInteger(record.minSeq) && record.minSeq > 0)
    })
    armed = true
    await Promise.all([clearAck, cutoff, dialog.getByRole('button', { name: '确认', exact: true }).click()])
    await panel.getByRole('status').filter({ hasText: '聊天记录已清空' }).waitFor({ timeout: 45000 })
    await panel.getByRole('button', { name: '关闭管理面板', exact: true }).click()
    await openNewGroupChat(a, scope)
    assert.deepEqual(await selected(a), before)
    record.remainingMarkerRows = await a.page.locator('.message-row').filter({ hasText: marker }).count()
    checkpoint('clear result UI readback')
    assert.equal(await a.page.locator('.message-row').filter({ hasText: marker }).count(), 0)
    const clearState = await a.page.evaluate(() => {
      for (let vm = document.querySelector('.desktop-messages')?.__vueParentComponent; vm; vm = vm.parent) {
        const s = vm.setupState
        if (s?.state?.conversation) return { count: s.state.messages.length, retained: s.conversationStore.conversationList.some(c => c.conversationID === s.state.conversation.conversationID) }
      }
      return null
    })
    assert.deepEqual(clearState, { count: 0, retained: true })
    await shot(a.page, 'group-own-history-cleared-conversation-retained')
    // Returning through Contacts performs a real route/selection/history load.
    await openNewGroupChat(a, scope)
    assert.equal(await a.page.locator('.message-row').count(), 0)
    await b.page.bringToFront(); await assertOwner(b)
    assert.equal((await selected(b))?.groupID, group.groupID)
    const retained = b.page.locator('.message-row:not(.self)').filter({ hasText: marker })
    assert.equal(await retained.count(), 1); assert.equal(await retained.getAttribute('data-message-id'), textID)
    await shot(b.page, 'group-peer-history-unchanged')
    assert.equal(record.attempts, 1); assert.equal(record.blocked, 0)
    record.status = 'passed'; checkpoint('only A history cleared, conversation retained, B text preserved after A reentry')
    return record
  } catch (error) { record.status = 'failed'; checkpoint('history clear verification failed without replay'); throw error }
  finally { armed = false; for (const [client, handler] of handlers) await client.context.unroute(destructive, handler) }
}
