import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const frontendRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const repositoryRoot = path.resolve(frontendRoot, '..')
const read = (relative) => readFileSync(path.join(frontendRoot, relative), 'utf8')
const readRepository = (relative) => readFileSync(path.join(repositoryRoot, relative), 'utf8')

for (const relative of ['pages/thirdLogin', 'pages/thirdLogin/index.vue']) {
  assert.equal(existsSync(path.join(frontendRoot, relative)), false, `retired external-login path must not exist: ${relative}`)
}

const pages = JSON.parse(read('pages.json')).pages.map((page) => page.path)
assert.equal(pages.includes('pages/thirdLogin/index'), false, 'external-login route must not be registered')
for (const requiredRoute of ['pages/login/index', 'pages/login/register', 'pages/login/forgotPassword']) {
  assert.equal(pages.includes(requiredRoute), true, `first-party account route must remain registered: ${requiredRoute}`)
}

const authApi = read('api/auth.js')
assert.doesNotMatch(authApi, /\bthirdLogin\b|\/front\/api\/third_login/i, 'external-login API must not return')
for (const requiredExport of ['login', 'registerByEmail', 'sendRegistrationCode', 'logout', 'sendResetCode', 'resetPassword']) {
  assert.match(authApi, new RegExp(`export function ${requiredExport}\\b`), `first-party auth API must remain: ${requiredExport}`)
}

const loginPage = read('pages/login/index.vue')
assert.doesNotMatch(loginPage, /quickAccounts|quickAccountPassword|handleQuickLogin|im_(?:alice|bob|carol|david)_0806/, 'first-party login must not expose bundled default accounts')
assert.match(loginPage, /await login\([\s\S]*?await completeAppAuthentication\(data\)/, 'first-party business login must retain the shared complete IM authentication flow')
assert.match(read('services/app-authentication.js'), /await loginSDK\(data\.user_id,\s*data\.im_token,[\s\S]*?saveAuthPayload\(data\)/, 'shared first-party completion authenticates IM before saving credentials')

const runtimeConfig = `${read('config/index.js')}\n${read('config/runtime-origin.js')}`
assert.match(runtimeConfig, /IM_RUNTIME_HOSTS[\s\S]*?selectReachableAppOrigin/, 'runtime domain failover must remain enabled')
assert.equal(
  read('vite.config.js').includes('^/(msg|auth|user|group|friend|conversation|third|manager|jssdk|object)(/|$)'),
  true,
  'OpenIM core /third proxy must remain available for object upload, push tokens, and badges',
)

const sourceExtensions = new Set(['.css', '.js', '.json', '.scss', '.uts', '.vue'])
const runtimeRoots = ['api', 'components', 'composables', 'config', 'pages', 'store', 'styles', 'utils']
const runtimeFiles = []

function collectFiles(absolute, targetFiles, extensions) {
  for (const entry of readdirSync(absolute)) {
    const child = path.join(absolute, entry)
    if (statSync(child).isDirectory()) collectFiles(child, targetFiles, extensions)
    else if (extensions.has(path.extname(child))) targetFiles.push(child)
  }
}

for (const relative of runtimeRoots) collectFiles(path.join(frontendRoot, relative), runtimeFiles, sourceExtensions)
runtimeFiles.push(path.join(frontendRoot, 'App.vue'), path.join(frontendRoot, 'pages.json'))

const forbiddenExternalAuth = /(?:pages\/thirdLogin|\bthirdLogin\b|third_login|third[-_ ]party\s+(?:authentication|login)|external\s+(?:sso|login)|\bSSO\b)/i
const violations = runtimeFiles
  .filter((absolute) => forbiddenExternalAuth.test(readFileSync(absolute, 'utf8')))
  .map((absolute) => path.relative(frontendRoot, absolute).replaceAll('\\', '/'))

assert.deepEqual(violations, [], `external SSO/login behavior must not remain in frontend runtime code:\n${violations.join('\n')}`)

const deletedBackendFiles = [
  'backend/app/command/SyncThirdOrders.php',
  'backend/app/controller/ThirdAuthController.php',
  'backend/app/controller/admin/BusinessController.php',
  'backend/app/job/ThirdUserSyncJob.php',
  'backend/app/middleware/IpWhitelist.php',
  'backend/app/service.php',
  'backend/app/service/AdminBusinessService.php',
  'backend/app/service/ThirdOrderSyncService.php',
  'backend/app/service/ThirdPartyOrderClient.php',
  'backend/app/service/ThirdUserProvisionService.php',
  'backend/app/service/UserCreditService.php',
  'backend/config/queue.php',
  'backend/database/test_cleanup_third_orders_for_resync.sql',
]
for (const relative of deletedBackendFiles) {
  assert.equal(existsSync(path.join(repositoryRoot, relative)), false, `retired external-business file must not exist: ${relative}`)
}

const backendComposer = readRepository('backend/composer.json')
assert.doesNotMatch(backendComposer, /topthink\/think-queue/i, 'unused queue runtime must not return')
assert.doesNotMatch(readRepository('backend/composer.lock'), /topthink\/think-queue/i, 'unused queue package must not remain locked')

const backendUserController = readRepository('backend/app/controller/UserController.php')
assert.equal(
  (backendUserController.match(/UserAccountService::ensureCustomerFriends\(\$user\)/g) || []).length,
  0,
  'first-party registration and login must not auto-provision official customer service as a friend',
)
assert.doesNotMatch(
  readRepository('backend/app/service/UserAccountService.php'),
  /ensureCustomerFriends|OpenImService::importFriend/,
  'account identity maintenance must not add configured customer-service friends',
)
assert.doesNotMatch(
  readRepository('backend/app/command/BackfillImAccounts.php'),
  /sync(?:OpenIm|Local)CustomerFriends|OpenImService::importFriend/,
  'account backfill must not recreate customer-service friend relationships',
)
for (const requiredFlow of ['OpenImService::ensureUserRegistered', 'OpenImService::getUserToken', 'UserAccountService::recordInvitation']) {
  assert.equal(backendUserController.includes(requiredFlow), true, `first-party account flow must remain: ${requiredFlow}`)
}
assert.match(readRepository('backend/app/service/OpenImService.php'), /function ensureUserRegistered[\s\S]*?self::registerUser\(/, 'idempotent account provisioning must still create a missing first-party IM identity')

const backendRuntimeFiles = []
for (const relative of ['backend/app', 'backend/config', 'backend/route']) {
  collectFiles(path.join(repositoryRoot, relative), backendRuntimeFiles, new Set(['.php']))
}
for (const relative of ['deploy/compose.prod.yml', 'backend/docker-compose.yml', 'openim-server/docker-compose.yml']) {
  backendRuntimeFiles.push(path.join(repositoryRoot, relative))
}

const forbiddenExternalBusiness = /(?:ThirdAuthController|ThirdUserSyncJob|ThirdUserProvisionService|SyncThirdOrders|ThirdOrderSyncService|ThirdPartyOrderClient|UserCreditService|AdminBusinessService|BusinessController|\/front\/api\/third_(?:login|sync_users)|admin\/api\/business|third_user_sync|third_(?:aes|sync_ip|public_group|order_sync)_|\bthird_(?:uid|parent_uid)\b|\bthird_(?:sync_tasks|party_orders|party_order_credit_details|order_sync_logs)\b|\buser_credit(?:s|_logs)\b|business:(?:view|edit))/i
const backendViolations = backendRuntimeFiles
  .filter((absolute) => forbiddenExternalBusiness.test(readFileSync(absolute, 'utf8')))
  .map((absolute) => path.relative(repositoryRoot, absolute).replaceAll('\\', '/'))
assert.deepEqual(
  backendViolations,
  [],
  `external SSO, user-sync, order, credit, or admin-business runtime behavior must not remain:\n${backendViolations.join('\n')}`,
)

const cleanupMigrationPath = 'backend/database/migrations/20260814_remove_external_business_metadata.sql'
assert.equal(existsSync(path.join(repositoryRoot, cleanupMigrationPath)), true, 'non-destructive external-business metadata cleanup migration must exist')
const cleanupMigration = readRepository(cleanupMigrationPath)
assert.doesNotMatch(cleanupMigration, /\b(?:DROP|ALTER|TRUNCATE|UPDATE)\b/i, 'metadata cleanup must not change historical tables or records')
assert.doesNotMatch(
  cleanupMigration,
  /DELETE[\s\S]{0,120}\b(?:users|third_sync_tasks|third_party_orders|third_order_sync_logs|third_party_order_credit_details|user_credits|user_credit_logs)\b/i,
  'metadata cleanup must not delete historical users, orders, credits, sync tasks, or logs',
)
for (const metadata of ['business:view', 'business:edit', 'third_aes_key', 'third_sync_ip_whitelist', 'third_order_sync_url']) {
  assert.match(cleanupMigration, new RegExp(metadata), `metadata cleanup must remove retired entry: ${metadata}`)
}

console.log(`Removed external integration boundary: PASS (${runtimeFiles.length + backendRuntimeFiles.length} runtime files checked)`)
