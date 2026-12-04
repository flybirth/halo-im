function normalizeBadgeCount(count) {
  const value = Number(count || 0)
  return Number.isFinite(value) ? Math.max(0, Math.floor(value)) : 0
}

export function updateUnreadBadge(count) {
  const value = normalizeBadgeCount(count)

  try {
    if (value > 0) {
      uni.setTabBarBadge({
        index: 0,
        text: value > 99 ? '99+' : String(value),
        fail: () => {},
      })
    } else {
      uni.removeTabBarBadge({ index: 0, fail: () => {} })
    }
  } catch {}

  // #ifdef APP-PLUS
  try {
    if (typeof plus !== 'undefined' && plus.runtime?.setBadgeNumber) {
      plus.runtime.setBadgeNumber(value)
    }
  } catch (error) {
    console.warn('[App] update desktop badge failed:', error)
  }
  // #endif
}

export function clearUnreadBadge() {
  updateUnreadBadge(0)
}

export function updateContactApplicationBadge(count) {
  const value = normalizeBadgeCount(count)

  try {
    if (value > 0) {
      uni.setTabBarBadge({
        index: 1,
        text: value > 99 ? '99+' : String(value),
        fail: () => {},
      })
    } else {
      uni.removeTabBarBadge({ index: 1, fail: () => {} })
    }
  } catch {}
}
