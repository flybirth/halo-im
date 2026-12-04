import assert from 'node:assert/strict'

export const LIVE_ID = /^live_[a-f0-9]{20}$/
export function assertOwnedRoom(room, { stream, title, userID }) {
  assert.ok(room && typeof room === 'object')
  assert.match(room.stream_id, LIVE_ID)
  if (stream) assert.equal(room.stream_id, stream)
  assert.equal(room.title, title)
  assert.equal(room.creator_id, userID)
  return room.stream_id
}

export function safeCloudEvidence(value, stream) {
  assert.match(stream, LIVE_ID)
  assert.equal(value.read_only, true)
  assert.equal(value.mutation_performed, false)
  assert.equal(value.record?.stream_id, stream)
  assert.ok(['starting', 'live', 'stopped'].includes(value.record.status))
  assert.ok(['active', 'inactive', 'forbid', 'unknown'].includes(value.cloud?.state))
  const inactive = ['inactive', 'forbid'].includes(value.cloud.state)
  assert.equal(value.verified_inactive, inactive)
  const record = { stream_id: stream, status: value.record.status }
  for (const key of ['host_last_seen_at', 'started_at', 'stopped_at']) {
    const timestamp = value.record[key]
    assert.ok(timestamp === null || /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(timestamp))
    record[key] = timestamp
  }
  const cloud = { state: value.cloud.state }
  if (typeof value.cloud.request_id === 'string' && /^[a-f0-9-]{16,64}$/i.test(value.cloud.request_id)) {
    cloud.request_id = value.cloud.request_id
  }
  // Never copy arbitrary provider fields, exception messages or signed URLs.
  return { read_only: true, mutation_performed: false, record, cloud, verified_inactive: inactive }
}

export function safeFailure(error, stage, apiContext = null) {
  const knownNames = ['Error', 'AssertionError', 'TypeError', 'SyntaxError', 'AbortError', 'TimeoutError']
  return { stage, errorName: knownNames.includes(error?.name) ? error.name : 'Error',
    ...(apiContext ? { api: apiContext } : {}) }
}
