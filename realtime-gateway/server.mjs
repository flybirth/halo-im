import http from 'node:http'
import crypto from 'node:crypto'
import { WebSocketServer } from 'ws'
import Redis from 'ioredis'
import jwt from 'jsonwebtoken'

const port = Number(process.env.PORT || 8091)
const secret = String(process.env.JWT_SECRET || '')
const redisUrl = String(process.env.REDIS_URL || 'redis://127.0.0.1:6379')
const maxSubscriptions = Math.max(1, Number(process.env.REALTIME_MAX_SUBSCRIPTIONS || 50))
const pubsub = new Redis(redisUrl)
// A subscribed Redis connection cannot execute stream/query commands.
const commands = new Redis(redisUrl)
const subscriptions = new Map()
const clients = new Set()

function json(ws, value) {
  if (ws.readyState === ws.OPEN) ws.send(JSON.stringify(value))
}
function channelKey(channel) {
  return `realtime:pub:${channel}`
}
function validChannel(channel) {
  return /^(user:[A-Za-z0-9_.:-]+|live:[A-Za-z0-9_.:-]+|meeting:\d+|call:[A-Za-z0-9_.:-]+|conversation:[A-Za-z0-9_.:-]+|group:[A-Za-z0-9_.:-]+|system)$/.test(channel)
}
function identityFromToken(token) {
  if (!secret || !token) return null
  try {
    const decoded = jwt.verify(token, secret, { algorithms: ['HS256'] })
    const data = decoded?.data || {}
    const userId = String(data.user_id || '')
    return userId ? { userId, token } : null
  } catch {
    return null
  }
}
function canSubscribe(identity, channel) {
  if (!identity || !validChannel(channel)) return false
  if (channel === 'system') return true
  if (channel.startsWith('user:')) return channel === `user:${identity.userId}`
  // Meeting and live membership are checked by PHP authorization endpoints.
  // Other namespaces remain fail-closed until their own authorization rules
  // are implemented in the backend.
  return channel.startsWith('meeting:') || channel.startsWith('live:')
}
async function replayChannel(ws, channel, afterSequence = 0) {
  if (!canSubscribe(ws.identity, channel) || !(await authorizeMeeting(ws.identity, channel))) return
  try {
    const rows = await commands.xrevrange('realtime:events', '+', '-', 'COUNT', 10000)
    const events = []
    for (const row of rows || []) {
      const fields = Array.isArray(row) ? row[1] : row
      const raw = Array.isArray(fields) ? fields[1] : fields?.event
      if (!raw) continue
      try {
        const event = JSON.parse(raw)
        if (event.channel === channel && Number(event.sequence || 0) > Number(afterSequence || 0)) events.push(event)
      } catch {}
    }
    events.reverse().forEach(event => json(ws, event))
  } catch (error) {
    console.warn('realtime replay failed', { channel, reason: error.message })
    json(ws, { type: 'resync_required', channel, reason: 'replay_failed' })
  }
}
async function authorizeMeeting(identity, channel) {
  if (!channel.startsWith('meeting:') && !channel.startsWith('live:')) return true
  const endpoint = channel.startsWith('live:')
    ? String(process.env.BACKEND_LIVE_AUTHORIZE_URL || 'http://php-backend:8080/front/api/live/realtime/authorize')
    : String(process.env.BACKEND_AUTHORIZE_URL || 'http://php-backend:8080/front/api/realtime/authorize')
  try {
    const response = await fetch(endpoint, {
      method: 'POST',
      headers: { Authorization: `Bearer ${identity.token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ channel }),
      signal: AbortSignal.timeout(3000),
    })
    const body = await response.json()
    return response.ok && Number(body?.code) === 0 && body?.data?.allowed === true
  } catch {
    return false
  }
}
async function subscribe(ws, channel, requestId = '') {
  if (!canSubscribe(ws.identity, channel)) return json(ws, { type: 'error', code: 'forbidden', channel, request_id: requestId })
  if (!(await authorizeMeeting(ws.identity, channel))) return json(ws, { type: 'error', code: 'forbidden', channel, request_id: requestId })
  if (ws.channels.has(channel)) return json(ws, { type: 'subscribed', channel, request_id: requestId })
  if (ws.channels.size >= maxSubscriptions) return json(ws, { type: 'error', code: 'subscription_limit' })
  ws.channels.add(channel)
  let set = subscriptions.get(channel)
  if (!set) {
    set = new Set()
    subscriptions.set(channel, set)
  }
  set.add(ws)
  await pubsub.subscribe(channelKey(channel))
  json(ws, { type: 'subscribed', channel, request_id: requestId })
}
async function unsubscribe(ws, channel, requestId = '') {
  if (!ws.channels.delete(channel)) return
  const set = subscriptions.get(channel)
  if (!set) return
  set.delete(ws)
  if (!set.size) {
    subscriptions.delete(channel)
    await pubsub.unsubscribe(channelKey(channel))
  }
  json(ws, { type: 'unsubscribed', channel, request_id: requestId })
}
pubsub.on('message', (redisChannel, raw) => {
  const channel = redisChannel.slice('realtime:pub:'.length)
  const targets = subscriptions.get(channel)
  if (!targets) return
  let event
  try { event = JSON.parse(raw) } catch { return }
  if (!event?.type || event.channel !== channel) return
  for (const ws of targets) {
    json(ws, event)
  }
})

const server = http.createServer((req, res) => {
  if (req.url === '/healthz') {
    res.writeHead(200, { 'content-type': 'application/json' })
    res.end(JSON.stringify({ ok: true, clients: clients.size }))
    return
  }
  res.writeHead(404)
  res.end()
})
const wss = new WebSocketServer({ noServer: true, maxPayload: 128 * 1024 })
server.on('upgrade', (req, socket, head) => {
  if (!req.url?.startsWith('/realtime/ws')) return socket.destroy()
  wss.handleUpgrade(req, socket, head, ws => wss.emit('connection', ws, req))
})
wss.on('connection', ws => {
  ws.id = crypto.randomUUID()
  ws.channels = new Set()
  ws.identity = null
  ws.authenticated = false
  ws.isAlive = true
  clients.add(ws)
  ws.on('pong', () => { ws.isAlive = true })
  json(ws, { type: 'hello', protocol_version: 1 })
  const authTimeout = setTimeout(() => {
    if (!ws.authenticated) {
      json(ws, { type: 'error', code: 'auth_timeout' })
      ws.close(4001, 'authentication timeout')
    }
  }, 8000)
  ws.on('message', async raw => {
    let message
    try { message = JSON.parse(raw.toString()) } catch { return json(ws, { type: 'error', code: 'invalid_json' }) }
    if (message.type === 'auth') {
      const identity = identityFromToken(String(message.token || ''))
      if (!identity) return json(ws, { type: 'error', code: 'unauthorized' })
      ws.identity = identity
      ws.authenticated = true
      clearTimeout(authTimeout)
      ws.lastSequence = Number(message.last_sequence || 0)
      return json(ws, {
        type: 'ready',
        request_id: message.request_id || '',
        connection_id: ws.id,
        server_time_ms: Date.now(),
        resumable: true,
        subscriptions: [...ws.channels],
      })
    }
    if (!ws.identity) return json(ws, { type: 'error', code: 'unauthorized' })
    if (message.type === 'ping') return json(ws, { type: 'pong', server_time_ms: Date.now() })
    if (message.type === 'subscribe') {
      const requested = Array.isArray(message.channels) ? message.channels : [message.channel]
      const requestedChannels = [...new Set(requested.map(value => String(value || '').trim()).filter(Boolean))]
      for (const channel of requestedChannels) await subscribe(ws, channel, String(message.request_id || ''))
      return
    }
    if (message.type === 'unsubscribe') {
      const requested = Array.isArray(message.channels) ? message.channels : [message.channel]
      const requestedChannels = [...new Set(requested.map(value => String(value || '').trim()).filter(Boolean))]
      for (const channel of requestedChannels) await unsubscribe(ws, channel, String(message.request_id || ''))
      return
    }
    if (message.type === 'resync') {
      const requested = Array.isArray(message.channels) ? message.channels : [message.channel]
      const sequences = message.sequences && typeof message.sequences === 'object' ? message.sequences : {}
      const list = requested.filter(Boolean).map(String)
      for (const channel of list) await replayChannel(ws, channel, Number(sequences[channel] || message.after_sequence || 0))
      return json(ws, { type: 'resync_complete', channels: list })
    }
  })
  ws.on('close', async () => {
    clearTimeout(authTimeout)
    clients.delete(ws)
    for (const channel of [...ws.channels]) await unsubscribe(ws, channel)
  })
})
setInterval(() => {
  for (const ws of clients) {
    if (!ws.isAlive) { ws.terminate(); continue }
    ws.isAlive = false
    ws.ping()
  }
}, 30000).unref()
server.listen(port, '0.0.0.0', () => console.log(`realtime gateway listening on ${port}`))
