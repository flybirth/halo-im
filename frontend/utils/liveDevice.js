// iPad may use a desktop Safari UA; touch-capable Macs reported by Safari
// are iPads. Screen size alone must not turn a narrow desktop into a phone.
// Broadcast stays on this desktop check. After antivirus repackaging the
// Android package name keeps changing, so the phone must only watch and
// cohost and must never start a live because an applicationId matches.
export function isLiveDesktop() {
  // #ifdef H5
  if (typeof navigator === 'undefined') return false
  const mobile = /Android|iPhone|iPad|iPod|Mobile/i.test(navigator.userAgent)
  const ipad = /Mac/i.test(navigator.platform || '') && navigator.maxTouchPoints > 1
  return !mobile && !ipad
  // #endif
  // #ifndef H5
  return false
  // #endif
}
