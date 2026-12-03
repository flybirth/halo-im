// Runs before application scripts. This observes native connections and counters;
// it does not replace signalling, media, SDP, ICE or getStats results.
// Only install when Chromium was launched with synthetic capture-device flags.
export function installStagingRTCObserver() {
  const Native = window.RTCPeerConnection
  if (typeof Native !== 'function') return
  const peers = new Map()
  const captureRequests = []
  const tracks = new Map()
  const nativeStop = window.MediaStreamTrack?.prototype.stop
  if (nativeStop) window.MediaStreamTrack.prototype.stop = function (...args) {
    const row = tracks.get(this)
    if (row) {
      row.stops ||= []
      row.stops.push({ at: Date.now(), before: this.readyState, stack: String(new Error().stack || '').split('\n').slice(1, 9).map(line => line.replace(/https?:\/\/[^\s)]+/g, value => { try { const url = new URL(value); return url.pathname } catch { return '[URL]' } })).join('\n') })
    }
    return Reflect.apply(nativeStop, this, args)
  }
  const nativeCapture = navigator.mediaDevices?.getUserMedia?.bind(navigator.mediaDevices)
  if (nativeCapture) navigator.mediaDevices.getUserMedia = constraints => {
    const video = constraints?.video
    const row = { audio: Boolean(constraints?.audio), video: Boolean(video), startedAt: Date.now(), state: 'pending',
      videoConstraints: typeof video === 'object' ? Object.fromEntries(['width', 'height', 'frameRate', 'facingMode', 'resizeMode'].filter(key => video[key] !== undefined).map(key => [key, video[key]])) : {},
      deviceConstraint: typeof video?.deviceId === 'object' ? Object.keys(video.deviceId) : typeof video?.deviceId,
    }
    captureRequests.push(row)
    const promise = nativeCapture(constraints)
    promise.then(stream => {
      row.state = 'resolved'; row.audioTracks = stream.getAudioTracks().length; row.videoTracks = stream.getVideoTracks().length; row.completedAt = Date.now()
      for (const track of stream.getTracks()) {
        const meta = { kind: track.kind, capturedAt: row.completedAt, initial: track.readyState }
        tracks.set(track, meta)
        track.addEventListener('ended', () => { meta.endedEventAt = Date.now() })
      }
    }, error => { row.state = 'rejected'; row.errorName = String(error?.name || 'Error'); row.completedAt = Date.now() })
    return promise
  }
  let sequence = 0
  window.RTCPeerConnection = new Proxy(Native, {
    construct(target, args, newTarget) {
      const peer = Reflect.construct(target, args, newTarget)
      peers.set(`pc-${++sequence}`, peer)
      return peer
    },
  })
  const fields = ['bytesSent', 'bytesReceived', 'packetsSent', 'packetsReceived', 'framesEncoded', 'framesDecoded', 'audioLevel', 'totalAudioEnergy']
  Object.defineProperty(window, '__linkxRTCProbe', { value: {
    fakeDevices: true,
    captureSnapshot: () => ({ requests: captureRequests.map(row => ({ ...row })), tracks: [...tracks].map(([track, row]) => ({ ...row, readyState: track.readyState, enabled: track.enabled })) }),
    async snapshot() {
      return Promise.all([...peers].map(async ([id, peer]) => {
        const stats = [], transport = [], channels = []
        try {
          const native = await peer.getStats()
          native.forEach(row => {
            if (row.type === 'transport') transport.push({
              dtlsState: row.dtlsState, iceState: row.iceState,
              bytesSent: row.bytesSent, bytesReceived: row.bytesReceived,
              selectedCandidatePair: row.selectedCandidatePairId ? (() => {
                const pair = native.get(row.selectedCandidatePairId)
                const local = pair && native.get(pair.localCandidateId)
                const remote = pair && native.get(pair.remoteCandidateId)
                return pair ? { state: pair.state, nominated: pair.nominated,
                  bytesSent: pair.bytesSent, bytesReceived: pair.bytesReceived,
                  currentRoundTripTime: pair.currentRoundTripTime,
                  localType: local?.candidateType, remoteType: remote?.candidateType,
                  protocol: local?.protocol, relayProtocol: local?.relayProtocol } : null
              })() : null,
            })
            if (row.type === 'data-channel') channels.push({ state: row.state,
              messagesSent: row.messagesSent, messagesReceived: row.messagesReceived,
              bytesSent: row.bytesSent, bytesReceived: row.bytesReceived })
            if (!['inbound-rtp', 'outbound-rtp'].includes(row.type)) return
            stats.push({ id: row.id, type: row.type, kind: row.kind || row.mediaType,
              ...Object.fromEntries(fields.filter(key => Number.isFinite(row[key])).map(key => [key, row[key]])) })
          })
        } catch { /* Closed connections may no longer expose stats. */ }
        const senders = peer.getSenders().map(sender => {
          const params = sender.getParameters()
          return { track: sender.track ? { kind: sender.track.kind, state: sender.track.readyState,
            enabled: sender.track.enabled, muted: sender.track.muted } : null,
            transportState: sender.transport?.state,
            encodings: (params.encodings || []).map(row => ({ active: row.active, maxBitrate: row.maxBitrate, scaleResolutionDownBy: row.scaleResolutionDownBy })),
            codecs: (params.codecs || []).map(row => row.mimeType) }
        })
        return { id, connectionState: peer.connectionState, iceConnectionState: peer.iceConnectionState,
          signalingState: peer.signalingState, stats, transport, channels, senders }
      }))
    },
  } })
}
