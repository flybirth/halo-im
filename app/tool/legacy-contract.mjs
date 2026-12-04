import { readFile, readdir, mkdir, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { createHash } from 'node:crypto'
import { classifyLegacyClientOperations } from './legacy-client-scopes.mjs'

const client = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const legacy = path.resolve(client, '..')
const write = process.argv.includes('--write')
const files = (await readdir(path.join(legacy, 'api'))).filter(name => name.endsWith('.js')).map(name => `api/${name}`)
files.push('services/auth-session.js', 'pages.json', 'composables/useIMSDK.js', 'config/runtime-origin.js', 'config/constants.js')
files.push('pages/profile/editInfo/index.vue', 'pages/conversation/groupSettings/index.vue')
const sources = Object.fromEntries(await Promise.all(files.map(async name => [name, await readFile(path.join(legacy, name), 'utf8')])))
const endpoints = new Map()
for (const [file, source] of Object.entries(sources)) {
  for (const match of source.matchAll(/\b(get|post)\(\s*['"]([^'"]+)['"]/g)) {
    const method = match[1].toUpperCase(), route = match[2]
    const key = `${method} ${route}`
    if (!endpoints.has(key)) endpoints.set(key, { method, path: route, source: file })
  }
  // Avatar uploads in the legacy client call uni.uploadFile directly rather
  // than the shared HTTP facade. Include only those literal existing routes.
  for (const match of source.matchAll(/\/front\/api\/(?:user|group)\/upload_avatar/g)) {
    endpoints.set(`POST ${match[0]}`, { method: 'POST', path: match[0], source: file });
  }
}
endpoints.set('POST /front/api/auth/refresh', { method: 'POST', path: '/front/api/auth/refresh', source: 'services/auth-session.js' })
endpoints.set('POST /msg/get_group_message_read_status', { method: 'POST', path: '/msg/get_group_message_read_status', source: 'api/openim.js' })
endpoints.set('POST /group/get_full_join_group_ids', { method: 'POST', path: '/group/get_full_join_group_ids', source: 'api/openim.js' })
const pages = JSON.parse(sources['pages.json']).pages.map(page => ({ path: page.path, title: page.style.navigationBarTitleText }))
const sdkOperations = [...sources['composables/useIMSDK.js'].matchAll(/export\s+(?:async\s+)?function\s+(\w+)\s*\(/g)].map(match => match[1])
const snapshot = {
  description: 'Compatibility inventory, NOT implementation or acceptance status.',
  pages,
  endpoints: [...endpoints.values()].sort((a, b) => `${a.path}:${a.method}`.localeCompare(`${b.path}:${b.method}`)),
  sdkOperations,
  sourceHashes: Object.fromEntries(Object.entries(sources).map(([file, source]) => [file, createHash('sha256').update(source.replaceAll('\r\n', '\n')).digest('hex')])),
}
const destination = path.join(client, 'contracts/legacy-contract.json')
const output = `${JSON.stringify(snapshot, null, 2)}\n`
const scopes = classifyLegacyClientOperations(snapshot)
if (write) {
  await mkdir(path.dirname(destination), { recursive: true })
  await writeFile(destination, output)
} else if (await readFile(destination, 'utf8') !== output) {
  throw new Error('Legacy contract changed. Review compatibility and explicitly refresh the inventory; do not alter the backend to satisfy Flutter.')
}
// Every concrete business route referenced by the Flutter client must already
// exist in the legacy inventory. This does not claim payload/feature parity.
async function dartFiles(dir) {
  const entries = await readdir(dir, { withFileTypes: true });
  return (await Promise.all(entries.map(entry => entry.isDirectory()
    ? dartFiles(path.join(dir, entry.name))
    : entry.name.endsWith('.dart') ? [path.join(dir, entry.name)] : []))).flat();
}
const knownPaths = new Set(snapshot.endpoints.map(endpoint => endpoint.path));
knownPaths.add('/front/api/media/avatar'); // Existing resource path, not a mutation.
for (const file of await dartFiles(path.join(client, 'lib'))) {
  const source = await readFile(file, 'utf8');
  for (const match of source.matchAll(/['"](\/front\/api\/[a-z_][a-z_\/]+)['"]/g)) {
    if (!knownPaths.has(match[1])) throw new Error(`Unknown backend route ${match[1]} in ${path.relative(client, file)}`);
  }
}
console.log(`Legacy contracts ${write ? 'recorded' : 'verified'}: ${pages.length} pages, ${endpoints.size} HTTP operations, ${sdkOperations.length} SDK facade operations.`)
console.log(`Platform inventory: ${scopes.mobilePages.length} mobile business pages + ${scopes.desktopPages.length} desktop entry; ${scopes.sharedFacade.length} shared facade operations + ${scopes.h5CacheHelpers.length} H5 cache helpers. Inventory is not feature acceptance.`)
