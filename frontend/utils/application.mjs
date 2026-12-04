export function normalizeApplicationTimestamp(value) {
  const timestamp = Number(value || 0)
  if (!Number.isFinite(timestamp) || timestamp <= 0) return 0
  return timestamp < 1e12 ? timestamp * 1000 : timestamp
}

export function applicationTimestamp(application, type = 'friend') {
  const preferred = type === 'group' ? application?.reqTime : application?.createTime
  const fallback = type === 'group' ? application?.createTime : application?.reqTime
  return normalizeApplicationTimestamp(preferred) || normalizeApplicationTimestamp(fallback)
}

export function compareApplications(left, right, type = 'friend') {
  const leftPending = Number(left?.handleResult) === 0 ? 1 : 0
  const rightPending = Number(right?.handleResult) === 0 ? 1 : 0
  if (leftPending !== rightPending) return rightPending - leftPending
  return applicationTimestamp(right, type) - applicationTimestamp(left, type)
}
