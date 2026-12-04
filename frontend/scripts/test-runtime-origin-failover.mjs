import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import {
  APP_RUNTIME_ORIGINS,
  IM_RUNTIME_HOSTS,
  PRIMARY_ORIGIN,
  normalizeAppOrigin,
  normalizeHttpsOrigin,
  normalizeRemoteRuntimeOrigins,
  orderAppOrigins,
  selectReachableAppOrigin,
} from '../config/runtime-origin.js'

const read = (relative) => readFileSync(new URL(`../${relative}`, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const app = read('App.vue')
const request = read('api/request.js')
const push = read('api/push.js')
const sdk = read('composables/useIMSDK.js')
const runtimeConfig = read('config/index.js')
const remoteConfigNormalizer = runtimeConfig.match(/function normalizeRemoteConfigUrl[\s\S]*?\n}\n\nfunction parseRemoteConfigPayload/)?.[0] || ''

assert.deepEqual(APP_RUNTIME_ORIGINS, [], 'the bundle must not contain entry domains')
assert.equal(PRIMARY_ORIGIN, '', 'the bundle must not contain a primary fallback domain')
assert.equal(normalizeAppOrigin('https://dapp.tiga.live'), '', 'domains are accepted only when published by S3')
assert.equal(normalizeHttpsOrigin('http://edge.linkx.example'), '', 'remote entries must reject plain HTTP')
assert.equal(normalizeHttpsOrigin('https://user:secret@edge.linkx.example'), '', 'remote entries must reject credentials')
assert.equal(normalizeHttpsOrigin('https://edge.linkx.example/api'), '', 'remote entries must be origin-only')

const arrayRemoteOrigins = normalizeRemoteRuntimeOrigins([
  { id: 1, domain: 'https://edge-a.linkx.example/' },
  { id: 2, domain: 'http://unsafe.linkx.example' },
  'https://edge-b.linkx.example',
])
assert.deepEqual(arrayRemoteOrigins, ['https://edge-a.linkx.example', 'https://edge-b.linkx.example'], 'remote entries must be sanitized')

const objectRemoteOrigins = normalizeRemoteRuntimeOrigins({
  version: 1,
  domains: [
    { id: 1, domain: 'https://edge-c.linkx.example' },
    { id: 2, domain: 'https://edge-c.linkx.example' },
  ],
})
assert.deepEqual(objectRemoteOrigins, ['https://edge-c.linkx.example'], 'remote entries must be deduplicated')
assert.deepEqual(orderAppOrigins('', '', objectRemoteOrigins), objectRemoteOrigins, 'only S3-published entries may be candidates')
assert.ok(IM_RUNTIME_HOSTS.has('edge-c.linkx.example'), 'remote entries must join the media host allowlist')

const cachedRemote = 'https://edge-b.linkx.example'
assert.equal(orderAppOrigins(cachedRemote, '', arrayRemoteOrigins)[0], cachedRemote, 'a cached entry still published by S3 must be reused first')

const staleStored = 'https://removed.example'
assert.deepEqual(orderAppOrigins(staleStored, '', []), [], 'a stale stored entry must never become a fallback')

const probes = []
const selected = await selectReachableAppOrigin({
  storedOrigin: staleStored,
  remoteOrigins: ['https://edge-live.example'],
  probe: async (origin) => { probes.push(origin); return origin === 'https://edge-live.example' },
})
assert.deepEqual(probes, ['https://edge-live.example'], 'only the S3 candidate must be probed')
assert.equal(selected, 'https://edge-live.example', 'selection must return a reachable S3 origin')

const remoteProbes = []
const selectedRemote = await selectReachableAppOrigin({
  remoteOrigins: arrayRemoteOrigins,
  probe: async (origin) => { remoteProbes.push(origin); return origin === 'https://edge-b.linkx.example' },
})
assert.ok(remoteProbes.every((origin) => arrayRemoteOrigins.includes(origin)), 'only S3 entries must be probed')
assert.equal(selectedRemote, 'https://edge-b.linkx.example', 'a healthy S3 entry must become the active origin')
assert.equal(await selectReachableAppOrigin({ remoteOrigins: arrayRemoteOrigins }), arrayRemoteOrigins[0], 'without probing, only the first S3 entry is eligible')

const cachedRemoteProbes = []
const selectedCachedRemote = await selectReachableAppOrigin({
  storedOrigin: cachedRemote,
  remoteOrigins: arrayRemoteOrigins,
  probe: async (origin) => { cachedRemoteProbes.push(origin); return origin === cachedRemote },
})
assert.equal(cachedRemoteProbes[0], cachedRemote, 'a cached entry still published by S3 must be probed first')
assert.equal(selectedCachedRemote, cachedRemote, 'a healthy cached S3 entry must remain active')

const staleStoredProbes = []
const selectedStaleStored = await selectReachableAppOrigin({
  storedOrigin: staleStored,
  remoteOrigins: arrayRemoteOrigins,
  probe: async (origin) => { staleStoredProbes.push(origin); return origin === staleStored },
})
assert.ok(staleStoredProbes.every((origin) => arrayRemoteOrigins.includes(origin)), 'a removed stored entry must not be probed')
assert.equal(selectedStaleStored, '', 'a removed stored entry must never be selected')

const noRemoteProbes = []
const selectedWithoutRemote = await selectReachableAppOrigin({
  storedOrigin: staleStored,
  currentOrigin: 'https://built-in.example',
  remoteOrigins: [],
  probe: async (origin) => { noRemoteProbes.push(origin); return true },
})
assert.equal(selectedWithoutRemote, '', 'an empty S3 document must not fall back to any bundled or cached domain')
assert.deepEqual(noRemoteProbes, [], 'no probe is allowed when S3 supplied no candidate')

assert.equal(await selectReachableAppOrigin({ probe: async () => false }), '', 'selection must not mark an unreachable entry as healthy')
assert.match(app, /await config\.initializeRuntimeOrigin\(\)[\s\S]*?loadAppConfig\(\)/, 'App startup must select one entry before making business requests')
assert.match(request, /config\.initializeRuntimeOrigin\(\)\.then[\s\S]*?config\.getBusinessUrl\(\)/, 'business requests must wait for the selected entry')
assert.match(request, /LastBusinessRequestError/, 'business requests must preserve the latest App failure for diagnostics')
assert.match(request, /statusCode < 200 \|\| statusCode >= 300[\s\S]*?error\.statusCode = statusCode/, 'business requests must preserve non-2xx HTTP status details')
assert.match(request, /data\.code === 401[\s\S]*?!options\.ignoreAuthExpired[\s\S]*?exitExpiredSession/, 'auxiliary silent requests must be able to ignore global auth expiry handling')
assert.match(push, /\/front\/api\/push\/bind[\s\S]*?silent:\s*true[\s\S]*?ignoreAuthExpired:\s*true/, 'APNs token binding must not force logout when the backend endpoint is missing or unauthorized')
assert.match(request, /Invalid business response/, 'HTML and other non-JSON gateway responses must not be parsed as business payloads')
assert.match(sdk, /initSDK\(\)[\s\S]*?await config\.initializeRuntimeOrigin\(\)/, 'OpenIM initialization must wait for the same selected entry')
assert.match(runtimeConfig, /config\.BUSINESS_URL[\s\S]*?config\.API_URL[\s\S]*?config\.WS_URL/, 'business API, OpenIM API and WebSocket must switch as one unit')
assert.match(runtimeConfig, /parsed\.pathname === '\/front\/api\/media\/avatar'/, 'private S3 avatar proxy URLs must follow the active LINKX entry domain')
assert.match(runtimeConfig, /VITE_APP_REMOTE_CONFIG_URL/, 'the S3 JSON URL must have a dedicated environment setting')
assert.doesNotMatch(remoteConfigNormalizer, /new URL\(/, 'native S3 URL validation must not depend on the browser URL constructor')
assert.match(remoteConfigNormalizer, /\^https:/, 'the native-safe S3 URL validator must still require HTTPS')
assert.match(runtimeConfig, /REMOTE_CONFIG_TIMEOUT_MS = 12000/, 'the first S3 bootstrap must tolerate slower mobile DNS and TLS setup')
assert.match(runtimeConfig, /LinkxRemoteRuntimeOrigins[\s\S]*?fetchRemoteRuntimeOrigins/, 'a valid S3 candidate list must be cached for the next S3-confirmed startup')
assert.match(runtimeConfig, /cachedRemoteOrigins[\s\S]*?remoteOriginsPromise\s*=\s*loadRemoteRuntimeOrigins\(\)[\s\S]*?selectReachableAppOrigin/, 'a cached entry is only prioritized after S3 refresh')
assert.match(runtimeConfig, /ORIGIN_PROBE_API_PATH = '\/front\/api\/app_config'[\s\S]*?uni\.request\([\s\S]*?Number\(data\.code\) === 0/, 'entry probing must validate the business configuration API response')
assert.doesNotMatch(runtimeConfig, /uni\.getImageInfo\(/, 'entry probing must not depend on image loading')
assert.doesNotMatch(runtimeConfig, /\/healthz/, 'entry probing must not depend on a backend health endpoint')
assert.match(runtimeConfig, /S3 candidates loaded:[\s\S]*?selected origin:[\s\S]*?source:/, 'App debugging must report the S3 candidates and selected origin source')
assert.doesNotMatch(runtimeConfig, /using cached candidates|offline fallback|built-in fallback/i, 'runtime bootstrap must not advertise a domain fallback')

console.log('Runtime origin failover contract: PASS')
