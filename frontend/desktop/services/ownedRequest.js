// A completed request belongs to both its account and its latest UI intent.
// Invalidate on disposal; a late response must not populate another account.
export function createOwnedRequest(getOwner) {
  let revision = 0, disposed = false
  return {
    begin() {
      const version = ++revision, owner = getOwner()
      return () => !disposed && version === revision && Boolean(owner) && owner === getOwner()
    },
    invalidate() { revision++ },
    dispose() { disposed = true; revision++ },
  }
}

export function unwrapRecords(response, keys = ['records', 'list', 'items']) {
  const data = response?.data ?? response
  if (Array.isArray(data)) return data
  for (const key of keys) if (Array.isArray(data?.[key])) return data[key]
  throw new Error('收到的列表内容不完整，请重试')
}
