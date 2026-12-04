const LINKX_NAME = /LINKX|LinkX|Linkx|linkx/g

export function brandCopy(value) {
  return String(value ?? '').replace(LINKX_NAME, 'Halo')
}

export function brandRecord(record, keys = ['title', 'subtitle', 'name', 'description', 'badge', 'summary', 'source']) {
  if (!record || typeof record !== 'object') return record
  const next = { ...record }
  for (const key of keys) {
    if (key in next && next[key] != null) next[key] = brandCopy(next[key])
  }
  return next
}

export function brandList(list, keys) {
  return Array.isArray(list) ? list.map((item) => brandRecord(item, keys)) : []
}
