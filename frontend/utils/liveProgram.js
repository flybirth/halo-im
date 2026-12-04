// Local music and video chosen by the host. The studio plays the file and
// publishes its picture and original sound. This does not change the viewer's
// playback protocol.

export function programKind(file) {
  const type = String(file?.type || '').toLowerCase()
  const name = String(file?.name || '').toLowerCase()
  if (type.startsWith('audio/') || /\.(mp3|m4a|aac|wav|ogg|flac)$/.test(name)) return 'audio'
  if (type.startsWith('video/') || /\.(mp4|m4v|webm|mov)$/.test(name)) return 'video'
  return ''
}

export function programClock(current, duration) {
  const format = (value) => {
    const total = Math.max(0, Math.floor(Number(value) || 0))
    const minutes = Math.floor(total / 60)
    const seconds = total % 60
    return `${minutes}:${String(seconds).padStart(2, '0')}`
  }
  return `${format(current)} / ${format(duration)}`
}
