export function projectFeatures(info = {}) {
  const source = info && typeof info === 'object' && !Array.isArray(info) ? info : {}
  const raw = source.features && typeof source.features === 'object' && !Array.isArray(source.features)
    ? source.features
    : source
  return {
    video_call: Boolean(raw.video_call),
    meeting: Boolean(raw.meeting),
    live: Boolean(raw.live),
  }
}

export function hasProjectFeature(info, key) {
  return Boolean(projectFeatures(info)[key])
}

export function denyProjectFeature(key) {
  const titles = {
    video_call: '当前项目未开通通话功能',
    meeting: '当前项目未开通会议功能',
    live: '当前项目未开通直播功能',
  }
  uni.showToast({ title: titles[key] || '当前项目未开通该功能', icon: 'none' })
  setTimeout(() => {
    try { uni.navigateBack() } catch { /* already at root */ }
  }, 300)
}
