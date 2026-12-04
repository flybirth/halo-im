import assert from 'node:assert/strict'
import fs from 'node:fs'
import path from 'node:path'

const source = fs.readFileSync(path.join(process.cwd(), 'pages/contact/applicationList/index.vue'), 'utf8')
assert.match(source, /v-if="isApplicationActionable\(app\)"/, 'resolved applications must hide their action buttons immediately')
assert.match(source, /function isApplicationActionable\(app\)[\s\S]*?!handledApplicationKeys\.has\(key\)/, 'action visibility must include the locally committed state')
const actionableBlock = source.match(/function isApplicationActionable\(app\)\s*{[\s\S]*?\r?\n}/)?.[0]
const guardBlock = source.match(/function canProcessApplication\(app\)\s*{[\s\S]*?\r?\n}/)?.[0]
const acceptBlock = source.match(/async function handleAccept\(app\)\s*{[\s\S]*?(?=\r?\nfunction handleReject)/)?.[0]
const rejectBlock = source.match(/function handleReject\(app\)\s*{[\s\S]*?(?=\r?\n<\/script>)/)?.[0]
if (!actionableBlock || !guardBlock || !acceptBlock || !rejectBlock) throw new Error('Unable to extract group application action handlers')

const ref = (value) => ({ value })
function createHarness(options = {}) {
  const calls = { accept: 0, reject: 0, modal: 0 }
  const modalCompletes = []
  const factory = new Function(
    'ref',
    'acceptGroupApplication',
    'refuseGroupApplication',
    'applicationKey',
    'applicationName',
    'optimisticallyResolveGroupApplication',
    'confirmGroupApplicationResult',
    'contactStore',
    'uni',
    `
    const activeTab = ref('group')
    const processingKey = ref('')
    const confirmationKey = ref('')
    const direction = ref('received')
    const handledApplicationKeys = new Set()
    ${actionableBlock}
    ${guardBlock}
    ${acceptBlock}
    ${rejectBlock}
    return { handleAccept, handleReject, submitReject }
  `,
  )
  const handler = factory(
    ref,
    async (...args) => { calls.accept += 1; return options.acceptImpl?.(...args) },
    async (...args) => { calls.reject += 1; return options.rejectImpl?.(...args) },
    (app) => `received_${app.groupID}_${app.userID}_${app.createTime}`,
    (app) => app.userID,
    () => {},
    options.confirmImpl || (async () => true),
    { getGroupList: async () => {} },
    {
      showToast: () => {},
      showModal: (options) => {
        calls.modal += 1
        modalCompletes.push(options.complete)
      },
    },
  )
  return { handler, calls, modalCompletes }
}

const application = () => ({ groupID: 'group_fixture', userID: 'user_fixture', createTime: 1, handleResult: 0 })

{
  const { handler, calls } = createHarness()
  const app = application()
  await Promise.all([handler.handleAccept(app), handler.handleAccept(app)])
  await handler.handleAccept(app)
  assert.equal(calls.accept, 1, 'accept must be single-flight and committed after success')
}

{
  const { handler, calls } = createHarness({
    acceptImpl: async () => { throw new Error('native callback was lost') },
    confirmImpl: async () => true,
  })
  const app = application()
  await handler.handleAccept(app)
  await handler.handleAccept(app)
  assert.equal(calls.accept, 1, 'authoritatively confirmed success must be committed after a native callback error')
}

{
  const { handler, calls } = createHarness({
    acceptImpl: async () => { throw new Error('native rejection') },
    confirmImpl: async (_app, _expected, originalError) => { throw originalError },
  })
  const app = application()
  await handler.handleAccept(app)
  await handler.handleAccept(app)
  assert.equal(calls.accept, 2, 'a genuinely failed action must release the lock for an explicit retry')
}

{
  const { handler, calls } = createHarness()
  const app = application()
  await handler.submitReject(app)
  await handler.submitReject(app)
  assert.equal(calls.reject, 1, 'reject must be committed after success')
}

{
  const { handler, calls, modalCompletes } = createHarness()
  const app = application()
  handler.handleReject(app)
  handler.handleReject(app)
  assert.equal(calls.modal, 1, 'reject confirmation must be single-flight')
  modalCompletes[0]({ confirm: false })
  handler.handleReject(app)
  assert.equal(calls.modal, 2, 'a cancelled rejection may be opened again')
  assert.equal(calls.reject, 0, 'cancelling rejection must not call the SDK')
}

console.log('Group application action idempotency test: PASS')
