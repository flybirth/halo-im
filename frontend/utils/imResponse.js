function parseJSONContainer(value) {
  if (typeof value !== 'string') return value
  const trimmed = value.trim()
  const isContainer = trimmed.startsWith('{') || trimmed.startsWith('[')
  const isEncodedContainer = trimmed.startsWith('"') && trimmed.endsWith('"')
  if (!trimmed || (!isContainer && !isEncodedContainer)) return value
  try {
    const parsed = JSON.parse(trimmed)
    if (!isEncodedContainer) return parsed
    const nested = String(parsed || '').trim()
    return nested.startsWith('{') || nested.startsWith('[') ? parsed : value
  } catch {
    return value
  }
}

export function parseIMContainer(value, depth = 0) {
  if (depth > 8) return value
  const parsed = parseJSONContainer(value)
  if (parsed !== value) return parseIMContainer(parsed, depth + 1)
  if (Array.isArray(parsed)) {
    return parsed
      .map((item) => parseIMContainer(item, depth + 1))
      .filter((item) => item !== null && item !== undefined)
  }
  return parsed
}

export function unwrapIMData(value) {
  let current = parseIMContainer(value)
  for (let depth = 0; depth < 8; depth += 1) {
    if (!current || Array.isArray(current) || typeof current !== 'object') return current
    if (!Object.prototype.hasOwnProperty.call(current, 'data')) return current
    current = parseIMContainer(current.data)
  }
  return current
}

export function extractIMArray(value, keys = []) {
  const data = unwrapIMData(value)
  if (Array.isArray(data)) return normalizeIMObjectList(data)
  if (!data || typeof data !== 'object') return null

  for (const key of keys) {
    const candidate = unwrapIMData(data[key])
    if (Array.isArray(candidate)) return normalizeIMObjectList(candidate)
  }
  return null
}

export function normalizeIMObject(value) {
  const parsed = parseIMContainer(value)
  return parsed && !Array.isArray(parsed) && typeof parsed === 'object' ? parsed : null
}

export function normalizeIMObjectList(value) {
  if (!Array.isArray(value)) return []
  return value.map(normalizeIMObject).filter(Boolean)
}
