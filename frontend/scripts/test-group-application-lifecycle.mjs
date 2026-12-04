import fs from 'node:fs'
import path from 'node:path'

const root = path.resolve(process.cwd(), '..')
const read = (relativePath) => fs.readFileSync(path.join(root, relativePath), 'utf8')
const failures = []
const check = (condition, message) => { if (!condition) failures.push(message) }

const goGroup = read('openim-server/internal/rpc/group/group.go')
const goCallback = read('openim-server/internal/rpc/group/callback.go')
const goConfig = read('openim-server/pkg/common/config/config.go')
const goConstants = read('openim-server/pkg/callbackstruct/constant.go')
const webhookConfig = read('openim-server/config/webhooks.yml')
const phpWebhook = read('backend/app/service/OpenImWebhookService.php')
const reconciliationCommand = read('backend/app/command/ReconcileGroupMembers.php')
const applicationPage = read('frontend/pages/contact/applicationList/index.vue')
const contactStore = read('frontend/store/contact.js')
const nativeOpenIM = read('frontend/composables/openIMNative.js')

check(
  goConstants.includes('CallbackAfterGroupApplicationResponseCommand'),
  'Go must define an after-group-application-response callback command',
)
check(
  goConfig.includes('AfterGroupApplicationResponse') && webhookConfig.includes('afterGroupApplicationResponse:'),
  'Go webhook configuration must expose and enable the post-approval callback',
)
check(
  goCallback.includes('webhookAfterGroupApplicationResponse'),
  'Go must implement the post-approval webhook sender',
)
check(
  goGroup.includes('g.webhookAfterGroupApplicationResponse'),
  'GroupApplicationResponse must emit a webhook after the database commit',
)
check(
  phpWebhook.includes("case 'callbackAfterGroupApplicationResponseCommand'")
    && phpWebhook.includes('handleAfterGroupApplicationResponse'),
  'PHP must consume the post-approval callback',
)
check(
  phpWebhook.includes('upsertMember($groupId, $imUserId, 3)')
    && phpWebhook.includes('refreshMemberCount($groupId)'),
  'PHP accepted-application handling must idempotently restore membership and count',
)
check(
  reconciliationCommand.includes("im:reconcile-group-members")
    && reconciliationCommand.includes('OpenImService::getGroupMembers')
    && reconciliationCommand.includes("Db::table('group_members')->insert"),
  'A repeatable command must backfill historical OpenIM/MySQL membership drift',
)
check(
  applicationPage.includes('confirmGroupApplicationResult')
    && applicationPage.includes('optimisticallyResolveGroupApplication'),
  'APP must confirm final state and update the pending application immediately',
)
check(
  contactStore.includes('applicationIdentity') && contactStore.includes('createTime'),
  'Repeated group applications must use an identity that distinguishes request generations',
)
check(
  !nativeOpenIM.includes("method === 'acceptGroupApplication'")
    && !nativeOpenIM.includes("method === 'refuseGroupApplication'"),
  'Native group application responses must preserve the plugin application-object contract',
)
check(
  contactStore.includes('resolvedGroupApplicationResults')
    && contactStore.includes('mergeReceivedGroupApplications'),
  'A stale native application-list refresh must not restore an application already resolved locally',
)

if (failures.length) {
  console.error(`Group application lifecycle tests: FAIL (${failures.length})`)
  failures.forEach((failure) => console.error(`- ${failure}`))
  process.exit(1)
}

console.log('Group application lifecycle tests: PASS')
