// TEST ONLY: replace camera/microphone acquisition with genuine browser media
// tracks from canvas/WebAudio. No signalling, RTP, HTTP or stats substitution.
// The caller must use an isolated test browser context and explicit opt-in.
export function installStagingSyntheticCapture({ label = 'LINKX TEST', keepSourcesUntilContextClose = false } = {}) {
  const resources = new Set()
  const safeLabel = String(label).replace(/[^a-zA-Z0-9 _-]/g, '').slice(0, 40)
  const ledger = { mode: 'canvas-tone', deviceCaptureAcceptance: false, keepSourcesUntilContextClose, created: 0, videoFrames: 0, closed: 0 }
  Object.defineProperty(window, '__linkxSyntheticCapture', { value: ledger })
  const number = (value, fallback, low, high) => {
    const candidate = typeof value === 'number' ? value : value?.ideal ?? value?.exact ?? value?.max
    return Math.max(low, Math.min(high, Number.isFinite(candidate) ? candidate : fallback))
  }
  const watch = (track, cleanup) => {
    const original = track.stop.bind(track)
    let closed = false
    const releaseSource = () => { if (!resources.delete(releaseSource)) return; cleanup() }
    const release = () => { if (closed) return; closed = true; ledger.closed++; if (!keepSourcesUntilContextClose) releaseSource() }
    // SDKs may clone tracks and stop the original. For transport tests retain
    // generated sources until context teardown; this is not capture-release acceptance.
    resources.add(releaseSource); track.addEventListener('ended', release, { once: true })
    track.stop = () => { try { original() } finally { release() } }
  }
  Object.defineProperty(navigator.mediaDevices, 'getUserMedia', { configurable: true, writable: true, value: async constraints => {
    if (!constraints?.audio && !constraints?.video) throw new TypeError('At least one test media type is required')
    const stream = new MediaStream(); ledger.created++
    if (constraints.video) {
      const options = typeof constraints.video === 'object' ? constraints.video : {}
      const canvas = document.createElement('canvas')
      canvas.width = number(options.width, 1280, 160, 1280); canvas.height = number(options.height, 720, 90, 720)
      const fps = number(options.frameRate, 15, 1, 30), ctx = canvas.getContext('2d')
      let count = 0
      const draw = () => {
        const w = canvas.width, h = canvas.height; count++; ledger.videoFrames++
        ctx.fillStyle = safeLabel.includes('COHOST') ? '#182a5c' : '#11423d'; ctx.fillRect(0, 0, w, h)
        ctx.fillStyle = '#ffffff'; ctx.font = `bold ${Math.max(20, Math.floor(h / 10))}px sans-serif`
        ctx.fillText(safeLabel, 32, h * .24)
        ctx.font = `${Math.max(16, Math.floor(h / 16))}px monospace`
        ctx.fillText(`FRAME ${count}`, 32, h * .45); ctx.fillText(`UTC-MS ${Date.now()}`, 32, h * .61)
        ctx.fillStyle = '#f9bc4a'; ctx.fillRect((count * 13) % Math.max(1, w - 80), h * .78, 80, h * .12)
      }
      draw(); const captured = canvas.captureStream(fps), track = captured.getVideoTracks()[0]
      const timer = setInterval(draw, 1000 / fps)
      watch(track, () => clearInterval(timer)); stream.addTrack(track)
    }
    if (constraints.audio) {
      const audio = new AudioContext(), destination = audio.createMediaStreamDestination()
      const oscillator = audio.createOscillator(), gain = audio.createGain()
      oscillator.frequency.value = safeLabel.includes('COHOST') ? 784 : 523
      gain.gain.value = .035; oscillator.connect(gain); gain.connect(destination); oscillator.start(); await audio.resume()
      const track = destination.stream.getAudioTracks()[0]
      watch(track, () => { try { oscillator.stop() } catch {} void audio.close().catch(() => {}) })
      stream.addTrack(track)
    }
    return stream
  } })
  window.addEventListener('pagehide', () => { for (const close of [...resources]) close() }, { once: true })
}
