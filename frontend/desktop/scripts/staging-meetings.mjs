import assert from 'node:assert/strict'

// Real UI acceptance helper, called only by the explicitly opted-in staging
// runner after it has authenticated two independent dedicated test accounts.
// No direct business requests, credentials, mocked responses, media capture,
// permission changes or meeting joins. An explicit resume may target only the
// exact appointment previously created for the same run marker and account.
export async function runStagingMeetings({ a, b, report, shot, run, resume = null }) {
  assert.equal(process.env.LINKX_REAL_STAGING_TEST, '1', 'Explicit staging acceptance opt-in required')
  assert.ok(a?.page && a?.context && a?.record?.userID)
  assert.ok(b?.page && b?.context && b?.record?.userID)
  for (const client of [a, b]) assert.ok(['127.0.0.1', 'localhost', 'test.linkx.buzz'].includes(new URL(client.page.url()).hostname), 'Only the local staging runner or test site is permitted')
  assert.notEqual(String(a.record.userID), String(b.record.userID), 'Independent test accounts required')
  assert.match(String(run), /^[A-Za-z0-9T_.:-]{8,60}$/, 'Safe unique run marker required')
  assert.ok(resume === null || (typeof resume === 'object' && !Array.isArray(resume)), 'Resume requires an explicit meetingID object')
  const resumeID = resume === null ? '' : String(resume.meetingID || '')
  if (resume !== null) assert.match(resumeID, /^[1-9]\d*$/, 'Resume requires the exact previously created meetingID')
  const title = `LINKX PC会议验收 ${run}`
  const updatedTitle = `${title} 已修改`
  const root = '/front/api/meeting'
  const routePattern = '**/front/api/meeting/**'
  const writes = { create: 0, update: 0, cancel: 0 }
  const blocked = []
  let created = null, cancelled = false, stage = 'permissions', invitationText = '', clipboardComparison = null
  const permissions = {}
  const targetID = () => String(created?.meeting_id || created?.id || '')
  const stageError = () => new Error(`STAGING_MEETING_FAILED_${stage.toUpperCase().replace(/[^A-Z0-9_]/g, '_')}`)
  const normalizeClipboardLines = value => String(value).replace(/\r\n/g, '\n')
  function safeFailure(failure) {
    // Keep the useful first-line Playwright/assertion diagnosis, never raw
    // request URLs, headers, credentials, assertion diffs or clipboard content.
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
  const endpoint = response => new URL(response.url()).pathname
  const waiting = (page, suffix, method = 'GET') => page.waitForResponse(response => endpoint(response) === `${root}${suffix}` && response.request().method() === method, { timeout: 45000 })
  async function data(response) {
    assert.equal(response.status(), 200, 'Meeting endpoint must return HTTP 200')
    const payload = await response.json()
    assert.ok(payload && typeof payload === 'object' && [0, 200].includes(Number(payload.code)), 'Meeting endpoint must confirm a business success')
    assert.ok(Object.hasOwn(payload, 'data'), 'Meeting endpoint must provide data')
    return payload.data
  }
  function list(body) {
    const rows = Array.isArray(body) ? body : body?.data ?? body?.items
    assert.ok(Array.isArray(rows), 'Meeting list must contain records')
    return rows
  }
  const enabled = value => value === true || value === 1 || value === '1'
  const permissionFlags = body => Object.fromEntries(['start', 'join', 'schedule', 'invite'].map(key => [key, enabled(body?.permissions?.[`can_${key}`])]))
  const sameCreated = row => row && String(row.meeting_id || row.id || '') === targetID() && String(row.meeting_code) === String(created.meeting_code) && String(row.creator_id) === String(a.record.userID)

  // Refuse dangerous accidental UI regressions instead of supplying fake data.
  // fallback() retains the runner's existing origin allowlist and real network.
  function writeGuard(client, isOwner) {
    return async route => {
      const request = route.request(), pathname = new URL(request.url()).pathname
      if (request.method() === 'GET') return route.fallback()
      let body
      try { body = request.postDataJSON() } catch { body = null }
      let action = ''
      if (isOwner && request.method() === 'POST' && body && typeof body === 'object') {
        if (!resumeID && pathname === `${root}/schedule` && body.title === title && !created && writes.create === 0 && !body.password) action = 'create'
        if (created && targetID() && String(body.meeting_id || '') === targetID() && String(created.creator_id) === String(client.record.userID)) {
          if (pathname === `${root}/schedule/update` && body.title === updatedTitle && writes.update === 0 && writes.cancel === 0) action = 'update'
          if (pathname === `${root}/schedule/cancel` && writes.cancel === 0 && (!body.id || String(body.id) === targetID())) action = 'cancel'
        }
      }
      if (!action) {
        blocked.push({ client: isOwner ? 'a' : 'b', path: pathname, method: request.method() })
        return route.abort('blockedbyclient')
      }
      writes[action]++
      return route.fallback()
    }
  }
  const guards = [[a, writeGuard(a, true)], [b, writeGuard(b, false)]]
  async function center(client) {
    await client.page.bringToFront()
    await client.page.locator('.pc-nav-item').filter({ hasText: /^会议$/ }).click()
    const view = client.page.getByRole('region', { name: '会议中心', exact: true })
    await view.waitFor({ state: 'visible', timeout: 45000 })
    await view.getByRole('button', { name: '刷新', exact: true }).waitFor({ state: 'visible', timeout: 45000 })
    return view
  }
  async function refresh(client, view) {
    const responses = await Promise.all([
      waiting(client.page, '/config'), waiting(client.page, '/my-rooms'),
      view.getByRole('button', { name: '刷新', exact: true }).click(),
    ])
    const flags = permissionFlags(await data(responses[0]))
    const rows = list(await data(responses[1]))
    await view.getByRole('button', { name: '刷新', exact: true }).waitFor({ state: 'visible', timeout: 45000 })
    return { flags, rows }
  }
  async function readAccess(client, label) {
    const view = await center(client), snapshot = await refresh(client, view)
    for (const [key, text] of [['start', '发起会议'], ['join', '加入会议'], ['schedule', '预约会议']]) {
      assert.equal(await view.getByRole('button', { name: text, exact: true }).isEnabled(), snapshot.flags[key], 'Action must match actual permission')
    }
    const responses = await Promise.all([
      waiting(client.page, '/config'), waiting(client.page, '/permission/applications'),
      view.getByRole('button', { name: '权限与申请记录', exact: true }).click(),
    ])
    const accessFlags = permissionFlags(await data(responses[0])), records = list(await data(responses[1]))
    const dialog = client.page.getByRole('dialog', { name: '会议权限', exact: true })
    await dialog.getByRole('button', { name: '刷新', exact: true }).waitFor({ state: 'visible' })
    await client.page.waitForFunction(() => {
      const button = document.querySelector('.access-dialog .records-heading button')
      return button && !button.disabled
    }, null, { timeout: 45000 })
    for (const [key, text] of [['start', '发起会议'], ['join', '加入会议'], ['schedule', '预约会议']]) {
      const checkbox = dialog.locator('.capabilities label').filter({ hasText: text }).getByRole('checkbox')
      assert.equal(await checkbox.isChecked(), accessFlags[key])
      if (accessFlags[key]) assert.equal(await checkbox.isDisabled(), true)
    }
    assert.equal(await dialog.getByRole('alert').count(), 0, 'Permission records must not show an error')
    assert.equal(await dialog.locator('ul > li').count(), records.length)
    if (!records.length) await dialog.getByText('暂无申请记录', { exact: true }).waitFor()
    await shot(client.page, `meetings-permissions-${label}`)
    await dialog.getByRole('button', { name: '关闭', exact: true }).click()
    report(`meeting permission and application records read ${label}`, { status: 'passed', permissions: accessFlags, recordCount: records.length, changedPermissions: false })
    return accessFlags
  }
  const rowFor = (view, exactTitle) => view.locator('.meeting-row').filter({ has: a.page.getByRole('heading', { name: exactTitle, exact: true }) })
  async function closeInvitation(page) {
    const dialog = page.getByRole('dialog', { name: '邀请参会', exact: true })
    if (await dialog.isVisible()) await dialog.getByRole('button', { name: '关闭', exact: true }).click()
  }
  async function copyInvitation(view, exactTitle) {
    const page = a.page
    let dialog = page.getByRole('dialog', { name: '邀请参会', exact: true })
    if (!(await dialog.isVisible())) {
      await rowFor(view, exactTitle).getByRole('button', { name: '邀请', exact: true }).click()
      await dialog.waitFor({ state: 'visible', timeout: 45000 })
    }
    const rendered = await dialog.locator('.invitation-text').textContent()
    assert.ok(rendered.includes(exactTitle) && rendered.includes(String(created.meeting_code)), 'Invitation must describe this run only')
    await a.context.grantPermissions(['clipboard-read', 'clipboard-write'], { origin: new URL(page.url()).origin })
    await dialog.getByRole('button', { name: '复制完整邀请', exact: true }).click()
    await dialog.getByRole('status').filter({ hasText: '邀请信息已复制，可粘贴分享' }).waitFor({ timeout: 10000 })
    const copied = await page.evaluate(() => navigator.clipboard.readText())
    const normalizedCopied = normalizeClipboardLines(copied), normalizedRendered = normalizeClipboardLines(rendered)
    clipboardComparison = {
      copiedLength: copied.length, renderedLength: rendered.length,
      copiedCRLF: (copied.match(/\r\n/g) || []).length, renderedCRLF: (rendered.match(/\r\n/g) || []).length,
      rawMatch: copied === rendered, normalizedMatch: normalizedCopied === normalizedRendered,
    }
    assert.equal(normalizedCopied, normalizedRendered, 'Actual browser clipboard must match the displayed invitation after CRLF normalization only')
    assert.equal(await page.locator('.pc-media-workspace').count(), 0, 'Copying invitations must not join or mount media')
    // Textarea values normalize Windows CRLF to LF as well. No trimming or
    // whitespace folding: every non-line-ending character must remain exact.
    invitationText = normalizedCopied
    await shot(page, exactTitle === title ? 'meetings-invitation-before-join' : 'meetings-invitation-after-edit')
    await closeInvitation(page)
    report('meeting invitation copied without entering a room', { status: 'passed', afterEdit: exactTitle !== title, actualClipboardVerified: true, clipboardComparison, mediaMounted: false })
  }
  try {
    for (const [client, handler] of guards) await client.context.route(routePattern, handler)
    permissions.a = await readAccess(a, 'a')
    permissions.b = await readAccess(b, 'b')
    if (!permissions.a.schedule) {
      report('meeting schedule lifecycle pending', { status: 'pending', reason: 'Dedicated account A has no scheduling permission; no permission changes or applications were submitted' })
      return { status: 'pending', permissions, writes }
    }
    stage = resumeID ? 'schedule-resume-verify' : 'schedule-create'
    let view = await center(a)
    if (resumeID) {
      const snapshot = await refresh(a, view)
      const candidates = snapshot.rows.filter(row => String(row.meeting_id || row.id || '') === resumeID)
      assert.equal(candidates.length, 1, 'Explicit resume ID must appear exactly once in fresh owned meetings; no fallback creation is allowed')
      const actual = candidates[0]
      assert.ok(actual.title === title && String(actual.creator_id) === String(a.record.userID) && actual.status === 'scheduled' && actual.created_mode === 'scheduled', 'Resume requires the exact original run title, owner and scheduled state')
      assert.match(String(actual.meeting_code || ''), /^\d{6,9}$/)
      created = actual
      assert.equal(writes.create, 0, 'Resume must not create an appointment')
      report('previous run appointment verified for explicit resume', { status: 'passed', meetingID: targetID(), exactRunTitleVerified: true, ownerVerified: true, scheduledStateVerified: true, createRequests: 0 })
    } else {
      await view.getByRole('button', { name: '预约会议', exact: true }).click()
      const form = a.page.getByRole('dialog', { name: '预约会议', exact: true })
      await form.getByLabel('会议主题', { exact: true }).fill(title)
      const localTime = await a.page.evaluate(() => { const date = new Date(Date.now() + 2 * 60 * 60 * 1000); return new Date(date.getTime() - date.getTimezoneOffset() * 60000).toISOString().slice(0, 16) })
      await form.getByLabel('开始时间（你的本地时间）', { exact: true }).fill(localTime)
      const [createdResponse] = await Promise.all([waiting(a.page, '/schedule', 'POST'), form.getByRole('button', { name: '保存预约', exact: true }).click()])
      const actual = await data(createdResponse)
      assert.ok(actual && String(actual.creator_id) === String(a.record.userID) && actual.title === title && actual.status === 'scheduled' && actual.created_mode === 'scheduled', 'Created appointment must belong to this run and account')
      assert.match(String(actual.meeting_id || actual.id || ''), /^[1-9]\d*$/)
      assert.match(String(actual.meeting_code || ''), /^\d{6,9}$/)
      created = actual
      await form.waitFor({ state: 'hidden', timeout: 45000 })
      report('new run appointment created through desktop UI', { status: 'passed', meetingID: targetID(), createRequests: writes.create, mediaMounted: false })
    }
    await rowFor(view, title).waitFor({ state: 'visible', timeout: 45000 })
    assert.equal(await rowFor(view, title).count(), 1)
    assert.equal(await a.page.locator('.pc-media-workspace').count(), 0)
    if (permissions.a.invite) {
      stage = 'invitation-copy'
      // Saving a permitted appointment automatically opens its invitation.
      if (!resumeID) await a.page.getByRole('dialog', { name: '邀请参会', exact: true }).waitFor({ state: 'visible', timeout: 45000 })
      await copyInvitation(view, title)
    } else report('pre-join invitation copy pending', { status: 'pending', reason: 'Dedicated account A has no invitation permission' })

    if (invitationText && permissions.b.join) {
      stage = 'invitation-paste-only'
      const peerView = await center(b)
      await peerView.getByRole('button', { name: '加入会议', exact: true }).click()
      const join = b.page.getByRole('dialog', { name: '加入会议', exact: true })
      await join.getByLabel('会议号或邀请信息', { exact: true }).fill(invitationText)
      assert.equal(await join.getByLabel('会议号或邀请信息', { exact: true }).inputValue(), invitationText)
      await shot(b.page, 'meetings-invitation-pasted-no-join')
      await join.getByRole('button', { name: '取消', exact: true }).click()
      assert.equal(await b.page.locator('.pc-media-workspace').count(), 0)
      report('independent B pasted copied invitation without submitting join', { status: 'passed', joined: false })
    }

    stage = 'schedule-update'
    view = await center(a)
    await closeInvitation(a.page)
    let ownedRow = rowFor(view, title)
    await ownedRow.locator('summary').click()
    await ownedRow.getByRole('button', { name: '修改预约', exact: true }).click()
    const edit = a.page.getByRole('dialog', { name: '修改预约', exact: true })
    await edit.waitFor({ state: 'visible', timeout: 45000 })
    await edit.getByLabel('会议主题', { exact: true }).fill(updatedTitle)
    const updatedTime = await a.page.evaluate(() => { const date = new Date(Date.now() + 3 * 60 * 60 * 1000); return new Date(date.getTime() - date.getTimezoneOffset() * 60000).toISOString().slice(0, 16) })
    await edit.getByLabel('开始时间（你的本地时间）', { exact: true }).fill(updatedTime)
    const [updatedResponse] = await Promise.all([waiting(a.page, '/schedule/update', 'POST'), edit.getByRole('button', { name: '保存修改', exact: true }).click()])
    const updated = await data(updatedResponse)
    assert.ok(sameCreated(updated) && updated.status === 'scheduled' && updated.title === updatedTitle, 'Update must preserve the exact meeting identity')
    assert.notEqual(updated.scheduled_start_at, created.scheduled_start_at)
    await edit.waitFor({ state: 'hidden', timeout: 45000 })
    await rowFor(view, updatedTitle).waitFor({ state: 'visible', timeout: 45000 })
    const changed = await refresh(a, view)
    assert.equal(changed.rows.filter(row => sameCreated(row) && row.title === updatedTitle && row.scheduled_start_at === updated.scheduled_start_at).length, 1, 'Edited title and time must survive fresh server readback')
    report('appointment title and time edited and read back', { status: 'passed', sameMeetingID: true, sameMeetingCode: true, updateRequests: writes.update })
    if (permissions.a.invite) await copyInvitation(view, updatedTitle)

    stage = 'schedule-cancel'
    ownedRow = rowFor(view, updatedTitle)
    await ownedRow.locator('summary').click()
    await ownedRow.getByRole('button', { name: '取消预约', exact: true }).click()
    let confirmation = a.page.getByRole('dialog', { name: '取消这场预约？', exact: true })
    await confirmation.waitFor({ state: 'visible' })
    assert.equal(await confirmation.locator('.cancel-title').textContent(), updatedTitle)
    await confirmation.getByRole('button', { name: '保留预约', exact: true }).click()
    assert.equal(writes.cancel, 0, 'Dismissing confirmation must not cancel')
    await ownedRow.locator('summary').click()
    await ownedRow.getByRole('button', { name: '取消预约', exact: true }).click()
    confirmation = a.page.getByRole('dialog', { name: '取消这场预约？', exact: true })
    const [cancelledResponse] = await Promise.all([waiting(a.page, '/schedule/cancel', 'POST'), confirmation.getByRole('button', { name: '确认取消预约', exact: true }).click()])
    const result = await data(cancelledResponse)
    assert.ok(sameCreated(result) && result.status === 'cancelled', 'Cancel ACK must identify the created appointment')
    cancelled = true
    await confirmation.waitFor({ state: 'hidden', timeout: 45000 })
    const final = await refresh(a, view), matching = final.rows.filter(sameCreated)
    assert.equal(matching.length, 1, 'Cancelled appointment should remain in owned history')
    assert.equal(matching[0].status, 'cancelled')
    ownedRow = rowFor(view, updatedTitle)
    await ownedRow.getByText('已取消', { exact: true }).waitFor()
    assert.equal(await ownedRow.getByRole('button', { name: /^(邀请|主持会议|进入|取消预约|修改预约)$/ }).count(), 0)
    assert.equal(await ownedRow.locator('summary').count(), 0)
    await shot(a.page, 'meetings-cancelled-readback')
    assert.deepEqual(writes, { create: resumeID ? 0 : 1, update: 1, cancel: 1 })
    assert.deepEqual(blocked, [], 'No unexpected meeting writes or joins are permitted')
    report('appointment cancellation confirmed and freshly read back', { status: 'passed', meetingID: targetID(), preservedHistory: true, noJoinOrMedia: true, writes })
    report('meeting runtime scope remains limited', { status: 'pending', reason: 'Host/join, participants, discussion delivery, screen share and real audio/video were intentionally not exercised in this no-capture phase' })
    return { status: 'passed', scope: 'real schedule/copy/update/cancel and permission-records UI only', permissions, createdMeetingID: targetID(), resumed: Boolean(resumeID), cancelled, writes }
  } catch (failure) {
    // Leave an unknown outcome for explicit readback, never repeat a write or
    // silently clean up a meeting whose server identity has not been confirmed.
    report('meeting staging step failed', { status: 'failed', stage, ...safeFailure(failure), clipboardComparison, requestedResumeID: resumeID || null, createdMeetingID: targetID() || null, createdByThisRun: Boolean(created), resumed: Boolean(resumeID), cancellationConfirmed: cancelled, writes, blocked, followup: created && !cancelled ? 'Inspect only this run meeting before any manual cleanup; no automatic retry performed' : 'No additional writes performed' })
    throw stageError()
  } finally {
    invitationText = ''
    for (const [client, handler] of guards) await client.context.unroute(routePattern, handler)
  }
}
