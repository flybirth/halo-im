// Capture inside the click gesture, before any network approval confirmation.
// Do not pass width, height, frameRate, or displaySurface. On Windows, Chrome
// turns a landscape window into a portrait frame when those are set, so the
// shared desktop shows up sideways in a narrow strip. TRTC's 1080p_2 profile
// then calls applyConstraints(1920x1080) and rotates it again, so the publish
// profile has to match the track that is actually sent.
const sessions = new WeakMap()

export async function captureLiveScreen() {
  if (!navigator.mediaDevices?.getDisplayMedia) throw new Error('当前浏览器不支持投屏，请使用电脑 Chrome 或 Edge')
  // Ask for the video's own sound. Width, height, frameRate, and displaySurface
  // stay unset: those turn a landscape window sideways on Windows.
  const picture = { video: true, selfBrowserSurface: 'exclude', surfaceSwitching: 'exclude' }
  const attempts = [
    { ...picture, audio: true, systemAudio: 'include' },
    { ...picture, audio: true },
    { ...picture, audio: false },
  ]
  let lastError = null
  for (const constraints of attempts) {
    try {
      const stream = await navigator.mediaDevices.getDisplayMedia(constraints)
      try {
        return uprightScreen(stream)
      } catch (error) {
        stopCapture(stream)
        throw error
      }
    } catch (error) {
      lastError = error
      if (error?.name === 'NotAllowedError' || error?.name === 'AbortError') throw error
    }
  }
  throw lastError || new Error('当前浏览器不支持投屏，请使用电脑 Chrome 或 Edge')
}

export function screenShareProfile(stream) {
  const saved = stream && sessions.get(stream)?.profile
  if (saved) return saved
  const settings = stream?.getVideoTracks?.()[0]?.getSettings?.() || {}
  return encodeProfile(settings.width, settings.height, settings.frameRate)
}

export function stopCapture(stream) {
  const session = stream && sessions.get(stream)
  if (session) {
    session.stopped = true
    sessions.delete(stream)
    clearInterval(session.timer)
    try { session.reader?.cancel() } catch {}
    try { session.writer?.close() } catch {}
    try { session.video?.pause() } catch {}
    if (session.video) {
      session.video.srcObject = null
      session.video.remove()
    }
    try { session.source?.stop() } catch {}
  }
  stream?.getTracks?.().forEach((track) => {
    try { track.stop() } catch {}
  })
}

function uprightScreen(stream) {
  const track = stream.getVideoTracks()[0]
  const settings = track?.getSettings?.() || {}
  const audioTracks = stream.getAudioTracks?.().filter((item) => item.readyState === 'live') || []
  const withSound = (picture) => {
    for (const audio of audioTracks) {
      if (!picture.getAudioTracks().includes(audio)) picture.addTrack(audio)
    }
    return picture
  }
  const plain = () => {
    remember(stream, { profile: encodeProfile(settings.width, settings.height, settings.frameRate) })
    return withSound(stream)
  }
  if (!track || !shouldUpright(settings)) return plain()
  // The address bar in a captured Chrome window landed on the right, so the
  // portrait frame is the landscape window rotated 90 degrees clockwise.
  // Keep the original track alive; stopping this MediaStream would end it.
  try {
    return withSound(rotateCounterClockwise(track, settings))
  } catch {
    return plain()
  }
}

function shouldUpright(settings) {
  const width = settings.width || 0
  const height = settings.height || 0
  if (!width || !height || width >= height) return false
  return typeof screen === 'undefined' || screen.width >= screen.height
}

function rotateCounterClockwise(track, settings) {
  const srcW = settings.width
  const srcH = settings.height
  const outW = even(srcH)
  const outH = even(srcW)
  const profile = encodeProfile(outW, outH, settings.frameRate)
  if (typeof MediaStreamTrackProcessor === 'function' && typeof MediaStreamTrackGenerator === 'function' && typeof VideoFrame === 'function' && typeof OffscreenCanvas === 'function') {
    return rotateWithProcessor(track, outW, outH, profile)
  }
  return rotateWithCanvas(track, outW, outH, profile)
}

function rotateWithProcessor(track, outW, outH, profile) {
  const processor = new MediaStreamTrackProcessor({ track })
  const generator = new MediaStreamTrackGenerator({ kind: 'video' })
  const reader = processor.readable.getReader()
  const writer = generator.writable.getWriter()
  const canvas = new OffscreenCanvas(outW, outH)
  const ctx = canvas.getContext('2d', { alpha: false })
  if (!ctx) throw new Error('画面转正失败')
  const stream = new MediaStream([generator])
  const session = { stopped: false, source: track, reader, writer, profile }
  remember(stream, session)
  track.addEventListener('ended', () => stopCapture(stream))
  const pump = async () => {
    try {
      while (!session.stopped) {
        const { value, done } = await reader.read()
        if (done || !value || session.stopped) {
          value?.close?.()
          break
        }
        const timestamp = value.timestamp
        drawUpright(ctx, value, outW, outH)
        value.close()
        if (session.stopped) break
        const frame = new VideoFrame(canvas, { timestamp })
        try { await writer.write(frame) } finally { frame.close() }
      }
    } catch {}
  }
  pump()
  return stream
}

function rotateWithCanvas(track, outW, outH, profile) {
  const video = document.createElement('video')
  video.muted = true
  video.playsInline = true
  video.srcObject = new MediaStream([track])
  video.style.cssText = 'position:fixed;left:0;top:0;width:1px;height:1px;opacity:0;pointer-events:none'
  document.body.appendChild(video)
  const canvas = document.createElement('canvas')
  canvas.width = outW
  canvas.height = outH
  const ctx = canvas.getContext('2d', { alpha: false })
  if (!ctx) throw new Error('画面转正失败')
  const fps = Math.max(5, Math.min(30, Math.round(profile.frameRate || 15)))
  const output = canvas.captureStream(fps)
  const stream = new MediaStream(output.getVideoTracks())
  const session = { stopped: false, source: track, video, profile }
  remember(stream, session)
  const draw = () => {
    if (session.stopped || video.readyState < 2) return
    drawUpright(ctx, video, outW, outH)
  }
  const start = () => {
    if (session.stopped) return
    draw()
    session.timer = setInterval(draw, Math.round(1000 / fps))
  }
  video.play().then(start).catch(start)
  track.addEventListener('ended', () => stopCapture(stream))
  return stream
}

function drawUpright(ctx, source, outW, outH) {
  ctx.setTransform(1, 0, 0, 1, 0, 0)
  ctx.clearRect(0, 0, outW, outH)
  ctx.translate(0, outH)
  ctx.rotate(-Math.PI / 2)
  ctx.drawImage(source, 0, 0, outH, outW)
}

function encodeProfile(width, height, frameRate) {
  const w = Math.max(2, Math.round(width) || 1280)
  const h = Math.max(2, Math.round(height) || 720)
  const fps = typeof frameRate === 'number' && frameRate > 0 ? frameRate : 15
  const bitrate = Math.max(900, Math.min(4500, Math.round((w * h) / (1920 * 1080) * 4000)))
  return { width: w, height: h, frameRate: fps, bitrate }
}

function even(value) {
  const rounded = Math.max(2, Math.round(value) || 2)
  return rounded - (rounded % 2)
}

function remember(stream, session) {
  sessions.set(stream, session)
}
