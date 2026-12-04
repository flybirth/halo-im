import config from '@/config/index.js'
import { getBusinessToken, isLoggedIn } from '@/utils/storage.js'

let socket = null
let connecting = null
let reconnectTimer = null
let heartbeatTimer = null
let reconnectAttempt = 0
let opened = false
let authenticated = false
let manualClose = false
let uniSocketTask = false
let lastSequence = 0
const channels = new Set()
const listeners = new Map()
const seenEvents = new Set()
const channelSequences = new Map()

function wsUrl() {
  const origin = String(config.getBusinessUrl() || '').replace(/\/$/, '')
  if (!origin) return ''
  return `${origin.replace(/^http/i, 'ws')}/realtime/ws`
}
function emit(type, payload) {
  for (const handler of listeners.get(type) || []) {
    try { handler(payload) } catch (error) { console.warn('[Realtime] listener failed:', error) }
  }
  for (const handler of listeners.get('*') || []) {
    try { handler(payload) } catch (error) { console.warn('[Realtime] wildcard listener failed:', error) }
  }
}
function clearTimers() {
  if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = null }
  if (heartbeatTimer) { clearInterval(heartbeatTimer); heartbeatTimer = null }
}
function scheduleReconnect() {
  if (manualClose || !isLoggedIn() || reconnectTimer) return
  const delay = [1000, 2000, 4000, 8000, 15000, 30000][Math.min(reconnectAttempt++, 5)]
  reconnectTimer = setTimeout(() => { reconnectTimer = null; connect() }, delay)
}
function send(message) {
  if (!socket || !opened) return false
  try {
    const data = JSON.stringify(message)
    if (uniSocketTask) socket.send({ data })
    else socket.send(data)
    return true
  } catch { return false }
}
function handleMessage(raw) {
  let event
  try { event = JSON.parse(typeof raw === 'string' ? raw : raw?.data || '') } catch { return }
  if (!event || typeof event !== 'object') return
  if (event.type === 'ready') {
    authenticated = true
    reconnectAttempt = 0
    console.log('[Realtime] auth ready:', { connectionId: event.connection_id, subscriptions: event.subscriptions || [] })
    emit('ready', event)
    for (const channel of channels) send({ type: 'subscribe', channel })
    const sequences = {}
    for (const channel of channels) sequences[channel] = Number(channelSequences.get(channel) || 0)
    send({ type: 'resync', channels: [...channels], sequences })
    return
  }
  if (event.type === 'pong') { emit('pong', event); return }
  if (event.type === 'hello') return
  if (event.type === 'resync_required') { emit('resync_required', event); return }
  if (event.type === 'subscribed') { console.log('[Realtime] subscribed:', event.channel); emit('subscribed', event); return }
  if (event.type === 'error') { console.warn('[Realtime] server error:', event); emit('error', event); return }
  if (!event.type || !event.channel) return
  const eventId = String(event.event_id || '')
  if (eventId && seenEvents.has(eventId)) return
  if (eventId) {
    seenEvents.add(eventId)
    if (seenEvents.size > 2000) seenEvents.delete(seenEvents.values().next().value)
  }
  const channel = String(event.channel)
  const sequence = Number(event.sequence || 0)
  const previous = Number(channelSequences.get(channel) || 0)
  if (sequence > previous + 1 && previous > 0) {
    emit('resync_required', { type: 'resync_required', channel, reason: 'sequence_gap', expected: previous + 1, received: sequence })
    send({ type: 'resync', channels: [channel], sequences: { [channel]: previous } })
  }
  if (sequence > previous) channelSequences.set(channel, sequence)
  if (sequence > lastSequence) lastSequence = sequence
  emit(event.type, event)
  emit('*', event)
}
function bindSocket(target) {
  const onOpen = () => {
    opened = true
    reconnectAttempt = 0
    console.log('[Realtime] websocket opened:', { url: wsUrl() })
    send({
      type: 'auth',
      request_id: `auth-${Date.now()}`,
      token: getBusinessToken(),
      client: typeof uni !== 'undefined' ? 'uni' : 'h5',
      protocol_version: 1,
      last_sequence: lastSequence,
    })
    heartbeatTimer = setInterval(() => send({ type: 'ping', client_time_ms: Date.now() }), 25000)
    emit('open', {})
  }
  const onMessage = event => handleMessage(event?.data ?? event)
  const onError = error => { console.warn('[Realtime] websocket error:', error); emit('error', error) }
  const onClose = () => {
    opened = false
    authenticated = false
    clearTimers()
    socket = null
    console.warn('[Realtime] websocket closed; reconnect scheduled')
    emit('close', {})
    scheduleReconnect()
  }
  if (typeof target.addEventListener === 'function') {
    target.addEventListener('open', onOpen)
    target.addEventListener('message', onMessage)
    target.addEventListener('error', onError)
    target.addEventListener('close', onClose)
  } else {
    target.onOpen?.(onOpen)
    target.onMessage?.(onMessage)
    target.onError?.(onError)
    target.onClose?.(onClose)
  }
}
export function connect() {
  if (connecting) { console.log('[Realtime] connect already in progress'); return connecting }
  if (opened) { console.log('[Realtime] connect skipped: already opened'); return Promise.resolve(true) }
  manualClose = false
  const url = wsUrl()
  if (!url || !isLoggedIn()) {
    console.log('[Realtime] connect skipped:', { hasUrl: Boolean(url), url, loggedIn: isLoggedIn() })
    return Promise.resolve(false)
  }
  connecting = new Promise(resolve => {
    let settled = false
    const done = value => { if (!settled) { settled = true; resolve(value) } }
    let connectTimer = setTimeout(() => {
      console.warn('[Realtime] websocket connect timeout:', url)
      try { socket?.close?.() } catch {}
      done(false)
    }, 10000)
    const finish = value => { clearTimeout(connectTimer); done(value) }
    try {
      const preferUniSocket = typeof uni !== 'undefined' && typeof uni.connectSocket === 'function' && typeof plus !== 'undefined'
      if (!preferUniSocket && typeof WebSocket !== 'undefined') {
      console.log('[Realtime] connecting websocket:', url)
      socket = new WebSocket(url)
        uniSocketTask = false
        bindSocket(socket)
        socket.addEventListener('open', () => finish(true), { once: true })
        socket.addEventListener('error', error => { console.warn('[Realtime] websocket connect error:', error); finish(false) }, { once: true })
      } else if (typeof uni !== 'undefined' && uni.connectSocket) {
        console.log('[Realtime] using uni.connectSocket:', url)
        // App-Plus versions differ: some return a SocketTask, while older
        // runtimes expose socket callbacks on the global uni object. Bind
        // both forms so an otherwise successful handshake is not mistaken
        // for a timeout.
        const task = uni.connectSocket({
          url,
          success: (result) => console.log('[Realtime] uni connect success:', result),
          fail: (error) => { console.log('[Realtime] uni connect fail:', error); finish(false) },
          complete: (result) => console.log('[Realtime] uni connect complete:', result),
        })
        const taskMethods = task ? {
          onOpen: typeof task.onOpen === 'function',
          onMessage: typeof task.onMessage === 'function',
          onError: typeof task.onError === 'function',
          onClose: typeof task.onClose === 'function',
        } : null
        console.log('[Realtime] uni socket task:', { available: Boolean(task), methods: taskMethods })
        socket = task || {
          send: ({ data }) => uni.sendSocketMessage({ data }),
          close: () => uni.closeSocket(),
        }
        uniSocketTask = true
        if (task) {
          bindSocket(task)
          if (typeof task.onOpen === 'function') task.onOpen(() => finish(true))
          if (typeof task.onError === 'function') task.onError((error) => { console.warn('[Realtime] uni websocket connect failed:', error); finish(false) })
        }
        // Global callbacks are required by some Android base runtimes. They
        // are harmless on runtimes that also provide SocketTask callbacks.
        const useGlobalSocketEvents = !task
        if (useGlobalSocketEvents && typeof uni.onSocketOpen === 'function') uni.onSocketOpen(event => {
          console.log('[Realtime] uni global socket opened:', event)
          finish(true)
        })
        if (useGlobalSocketEvents && typeof uni.onSocketError === 'function') uni.onSocketError(error => {
          console.warn('[Realtime] uni global socket error:', error)
          finish(false)
        })
        if (useGlobalSocketEvents && typeof uni.onSocketMessage === 'function') uni.onSocketMessage(event => {
          console.log('[Realtime] uni global socket message')
          handleMessage(event)
        })
        if (useGlobalSocketEvents && typeof uni.onSocketClose === 'function') uni.onSocketClose(event => {
          console.log('[Realtime] uni global socket closed:', event)
          if (socket && (task ? socket === task : uniSocketTask)) {
            opened = false
            authenticated = false
            clearTimers()
            socket = null
            emit('close', event || {})
            scheduleReconnect()
          }
        })
      } else finish(false)
    } catch (error) {
      console.warn('[Realtime] websocket connect exception:', error)
      emit('error', error)
      finish(false)
    } finally {
      setTimeout(() => { connecting = null }, 0)
    }
  })
  return connecting
}
export function close() {
  manualClose = true
  clearTimers()
  channels.clear()
  opened = false
  authenticated = false
  try { socket?.close?.() } catch {}
  socket = null
  connecting = null
  lastSequence = 0
  channelSequences.clear()
  seenEvents.clear()
}
export async function subscribe(channel, handler) {
  const normalized = String(channel || '').trim()
  if (!normalized) return () => {}
  if (handler) {
    const set = listeners.get('*') || new Set()
    set.add(handler)
    listeners.set('*', set)
  }
  channels.add(normalized)
  await connect()
  if (!authenticated) await new Promise(resolve => { const off = on('ready', () => { off(); resolve() }); setTimeout(() => { off(); resolve() }, 10000) })
  console.log('[Realtime] subscribing:', normalized)
  const subscribed = await new Promise(resolve => {
    let settled = false
    let timer = null
    const finish = value => {
      if (settled) return
      settled = true
      if (timer) clearTimeout(timer)
      offSubscribed()
      offError()
      resolve(value)
    }
    const offSubscribed = on('subscribed', event => {
      if (event?.channel === normalized) finish(true)
    })
    const offError = on('error', event => {
      if (event?.channel === normalized) finish(false)
    })
    timer = setTimeout(() => finish(false), 5000)
    if (!send({ type: 'subscribe', channel: normalized })) finish(false)
  })
  if (!subscribed) {
    channels.delete(normalized)
    if (handler) listeners.get('*')?.delete(handler)
    throw new Error(`realtime.subscribe_failed:${normalized}`)
  }
  return () => {
    channels.delete(normalized)
    if (handler) listeners.get('*')?.delete(handler)
    send({ type: 'unsubscribe', channel: normalized })
  }
}
export async function subscribeMany(channelNames = []) {
  const normalized = [...new Set(channelNames.map(value => String(value || '').trim()).filter(Boolean))]
  if (!normalized.length) return () => {}
  normalized.forEach(channel => channels.add(channel))
  await connect()
  if (!authenticated) await new Promise(resolve => { const off = on('ready', () => { off(); resolve() }); setTimeout(() => { off(); resolve() }, 10000) })
  console.log('[Realtime] subscribing many:', normalized)
  if (!send({ type: 'subscribe', channels: normalized, request_id: `sub-${Date.now()}` })) console.warn('[Realtime] subscribe-many send failed:', normalized)
  return () => {
    normalized.forEach(channel => channels.delete(channel))
    send({ type: 'unsubscribe', channels: normalized, request_id: `unsub-${Date.now()}` })
  }
}
export function on(type, handler) {
  const set = listeners.get(type) || new Set()
  set.add(handler)
  listeners.set(type, set)
  return () => set.delete(handler)
}
export function isConnected() { return opened }
export default { connect, close, subscribe, subscribeMany, on, isConnected }
