import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const frontendRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const repositoryRoot = path.resolve(frontendRoot, '..')
const forbiddenFeature = /(?:red[_ -]?packet|redPacket|wallet|红包|钱包)/i

const removedPaths = [
  'frontend/api/redPacket.js',
  'frontend/api/wallet.js',
  'frontend/pages/conversation/chat/components/MessageItem/RedPacketRender.vue',
  'backend/app/controller/RedPacketController.php',
  'backend/app/controller/WalletController.php',
  'backend/app/controller/admin/RedPacketController.php',
  'backend/app/controller/admin/WalletController.php',
  'backend/app/model/RedPacket.php',
  'backend/app/model/RedPacketRecord.php',
  'backend/app/model/Wallet.php',
  'backend/app/service/RedPacketService.php',
  'backend/app/service/WalletService.php',
  'backend/app/service/AdminRedPacketService.php',
  'backend/app/service/AdminWalletService.php',
  'backend/app/service/PublicCreditRedPacketService.php',
  'backend/app/service/ThirdOrderRedPacketScheduleService.php',
  'backend/app/service/ThirdPartyTransferService.php',
  'backend/app/job/RedPacketSyncJob.php',
  'backend/app/job/RedPacketRefundJob.php',
  'backend/app/job/SendRedPacketGrabMessageJob.php',
  'backend/app/job/ProcessSingleThirdOrderRedPacketJob.php',
  'backend/app/command/CreatePublicCreditRedPacket.php',
  'backend/app/command/DispatchDueThirdOrderRedPackets.php',
  'backend/app/command/ProcessThirdOrderRedPackets.php',
  'backend/scripts/test_single_order_red_packet.sh',
]

for (const relative of removedPaths) {
  assert.equal(existsSync(path.join(repositoryRoot, relative)), false, `removed feature path must not exist: ${relative}`)
}

const sourceExtensions = new Set(['.css', '.js', '.json', '.md', '.mjs', '.php', '.scss', '.sh', '.sql', '.uts', '.vue', '.yml', '.yaml'])
const ignoredDirectories = new Set(['.git', 'dist', 'node_modules', 'unpackage', 'vendor'])

function collectFiles(relativeRoot) {
  const absoluteRoot = path.join(repositoryRoot, relativeRoot)
  if (!existsSync(absoluteRoot)) return []

  const files = []
  const visit = (absolute) => {
    for (const entry of readdirSync(absolute)) {
      if (ignoredDirectories.has(entry)) continue
      const child = path.join(absolute, entry)
      if (statSync(child).isDirectory()) visit(child)
      else if (sourceExtensions.has(path.extname(child))) files.push(child)
    }
  }
  visit(absoluteRoot)
  return files
}

const runtimeRoots = [
  'frontend/api',
  'frontend/components',
  'frontend/composables',
  'frontend/config',
  'frontend/pages',
  'frontend/store',
  'frontend/styles',
  'frontend/utils',
  'backend/app',
  'backend/config',
  'backend/route',
  'backend/scripts',
  'deploy',
]

const runtimeFiles = runtimeRoots.flatMap(collectFiles)
runtimeFiles.push(
  path.join(repositoryRoot, 'frontend/pages.json'),
  path.join(repositoryRoot, 'backend/README.md'),
  path.join(repositoryRoot, 'backend/postman_test.json'),
  path.join(repositoryRoot, 'backend/setup_configs.php'),
  path.join(repositoryRoot, 'backend/setup_configs.sql'),
  path.join(repositoryRoot, 'openim-server/docker-compose.yml'),
)

const violations = []
for (const absolute of runtimeFiles) {
  if (!existsSync(absolute)) continue
  const source = readFileSync(absolute, 'utf8')
    .replaceAll('20260814_remove_wallet_red_packet_admin_surfaces.sql', '')
  if (forbiddenFeature.test(source)) {
    violations.push(path.relative(repositoryRoot, absolute).replaceAll('\\', '/'))
  }
}

assert.deepEqual(
  violations,
  [],
  `wallet/red-packet behavior must not remain in active product code:\n${violations.join('\n')}`,
)

const cleanupMigration = path.join(
  repositoryRoot,
  'backend/database/migrations/20260814_remove_wallet_red_packet_admin_surfaces.sql',
)
assert.equal(existsSync(cleanupMigration), true, 'the non-destructive admin-surface cleanup migration must exist')
const cleanupSql = readFileSync(cleanupMigration, 'utf8')
assert.doesNotMatch(
  cleanupSql,
  /\b(?:DROP|TRUNCATE|ALTER)\s+(?:TABLE\s+)?`?(?:wallets|wallet_bills|red_packets|red_packet_records|public_red_packet_batches|red_packet_allocations|third_party_transfer_logs|messages|admin_logs)`?/i,
  'cleanup migration must preserve historical financial and audit tables',
)
assert.doesNotMatch(
  cleanupSql,
  /\bDELETE\s+FROM\s+`?(?:wallets|wallet_bills|red_packets|red_packet_records|public_red_packet_batches|red_packet_allocations|third_party_transfer_logs|messages|admin_logs)`?/i,
  'cleanup migration must preserve historical financial and audit rows',
)

console.log(`Removed wallet/red-packet boundary: PASS (${runtimeFiles.length} runtime files checked)`)
