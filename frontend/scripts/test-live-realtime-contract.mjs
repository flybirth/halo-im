import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const frontendRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const repoRoot = path.resolve(frontendRoot, '..')
const read = relative => readFileSync(path.join(repoRoot, relative), 'utf8')

const gateway = read('realtime-gateway/server.mjs')
const realtimeClient = read('frontend/services/system-realtime.js')
const realtimeService = read('backend/app/service/RealtimeEventService.php')
const liveController = read('backend/app/controller/LiveController.php')
const interactionService = read('backend/app/service/LiveInteractionService.php')
const expiryService = read('backend/app/service/LiveExpiryService.php')
const routes = read('backend/route/app.php')
const watch = read('frontend/pages/live/watch.vue')
const host = read('frontend/pages/live/index.vue')
const checklist = read('docs/LIVE_WEBSOCKET_OPTIMIZATION_TASKS.md')

assert.match(gateway, /live:\[A-Za-z0-9_\.:-\]+/, 'gateway must accept live channels')
assert.match(gateway, /BACKEND_LIVE_AUTHORIZE_URL/, 'gateway must authorize live channels through PHP')
assert.match(gateway, /message\.type === 'resync'/, 'gateway must support replay resync')
assert.match(realtimeService, /public static function publishLive/, 'backend must expose a live event publisher')
assert.match(routes, /front\/api\/live\/realtime\/authorize/, 'live channel authorization route must be registered')
assert.match(liveController, /live\.chat\.message/, 'chat sends must publish live events')
assert.match(liveController, /live\.interaction\.changed/, 'interaction changes must publish live events')
assert.match(liveController, /previousPresenter/, 'screen stop events must notify the previous presenter')
assert.match(expiryService, /live\.host\.expired/, 'cloud-confirmed background expiry must publish a terminal event')
assert.match(expiryService, /queryStreamState/, 'expiry must verify the cloud stream state')
assert.doesNotMatch(liveController, /expireStaleHosts\(/, 'page requests must not trigger destructive expiry')
assert.match(interactionService, /live\.permission_revoked/, 'permission revocation must publish a terminal event')
assert.match(realtimeClient, /realtime\.subscribe_failed/, 'client must fall back when the gateway rejects a subscription')

for (const [name, source] of [['watch', watch], ['host', host]]) {
  assert.match(source, /realtime\.subscribe\(`live:/, `${name} page must subscribe to a live channel`)
  assert.match(source, /FALLBACK_POLL_MS = 15000/, `${name} page must use low-frequency fallback polling`)
  assert.match(source, /realtime\.isConnected\(\)|liveRealtimeSubscribed/, `${name} page must stop polling while realtime is healthy`)
  assert.match(source, /resync_required/, `${name} page must resync its snapshot after a sequence gap`)
  assert.match(source, /realtime\.on\('ready'/, `${name} page must refresh its snapshot after websocket reconnect`)
}

assert.match(host, /HOST_HEARTBEAT_MS = 45000/, 'host heartbeat must remain 45 seconds')
assert.match(watch, /setInterval\(\(\) => \{\r?\n      void heartbeatLiveCohost/, 'cohost heartbeat must remain active')
assert.doesNotMatch(watch, /const WATCH_POLL_MS = 5000/, 'watch page must not retain five-second polling')
assert.doesNotMatch(host, /const CHAT_POLL_MS = 5000/, 'host page must not retain five-second chat polling')
assert.doesNotMatch(host, /const MODERATION_POLL_MS = 5000/, 'host page must not retain five-second moderation polling')

for (const marker of [
  '- [x] 建立 `live:{stream_id}` WebSocket 频道白名单。',
  '- [x] 为直播频道增加状态快照和断线重同步契约。',
  '- [x] 删除聊天、状态、互动的常态 5 秒轮询。',
  '- [x] 保留主播和嘉宾心跳，并增加 WebSocket 断线后的低频 HTTP 兜底。',
]) assert.match(checklist, new RegExp(marker.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')))

console.log('Live realtime contract: PASS')
