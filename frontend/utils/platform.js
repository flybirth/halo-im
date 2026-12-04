const OPENIM_PLATFORM = Object.freeze({
  IOS: 1,
  ANDROID: 2,
  WEB: 5,
  ANDROID_PAD: 8,
  IPAD: 9,
})

export function resolveOpenIMPlatformID(systemInfo = {}) {
  const uniPlatform = String(systemInfo.uniPlatform || '').toLowerCase()
  if (uniPlatform === 'web' || uniPlatform === 'h5') return OPENIM_PLATFORM.WEB

  const osName = String(systemInfo.osName || systemInfo.platform || '').toLowerCase()
  const deviceType = String(systemInfo.deviceType || '').toLowerCase()
  const isTablet = deviceType === 'pad' || deviceType === 'tablet'

  if (osName === 'ios') return isTablet ? OPENIM_PLATFORM.IPAD : OPENIM_PLATFORM.IOS
  if (osName === 'android') return isTablet ? OPENIM_PLATFORM.ANDROID_PAD : OPENIM_PLATFORM.ANDROID
  return OPENIM_PLATFORM.WEB
}

export function getOpenIMPlatformID() {
  if (globalThis.LinkxIOSShell?.version === 1) return OPENIM_PLATFORM.IOS
  try {
    return resolveOpenIMPlatformID(uni.getSystemInfoSync?.() || {})
  } catch {
    return OPENIM_PLATFORM.WEB
  }
}

