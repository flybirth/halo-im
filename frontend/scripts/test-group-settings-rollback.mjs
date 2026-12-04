import fs from 'node:fs'
import path from 'node:path'

const source = fs.readFileSync(path.join(process.cwd(), 'pages/conversation/groupSettings/index.vue'), 'utf8')
const toggleBlock = source.match(/async function togglePin[\s\S]*?(?=\nfunction clearChat)/)?.[0]
const updateBlock = source.match(/function updateCurrentConversation\(patch\)\s*{[\s\S]*?\n}/)?.[0]
if (!toggleBlock || !updateBlock) throw new Error('Unable to extract group settings functions')

const ref = (value) => ({ value })
const failures = []
const check = (condition, message) => { if (!condition) failures.push(message) }

function createHarness({ setConversation, setPinned }) {
  const updates = []
  const conversationStore = { updateConversations: (value) => updates.push({ ...value }) }
  const uni = { showToast: () => {} }
  const chatSettingApi = { setPinned }
  const factory = new Function('ref', 'setConversation', 'chatSettingApi', 'uni', 'conversationStore', `
    const currentConversation = ref({ conversationID: 'group_fixture', isPinned: false })
    const isPinned = ref(false)
    const pinPending = ref(false)
    ${toggleBlock}
    ${updateBlock}
    return { currentConversation, isPinned, pinPending, togglePin }
  `)
  return { state: factory(ref, setConversation, chatSettingApi, uni, conversationStore), updates }
}

{
  const sdkCalls = []
  const harness = createHarness({
    setConversation: async (payload) => sdkCalls.push({ ...payload }),
    setPinned: async () => { throw new Error('fixture backend failure') },
  })
  await harness.state.togglePin({ detail: { value: true } })
  check(JSON.stringify(sdkCalls.map((item) => item.isPinned)) === JSON.stringify([true, false]), 'pin failure must apply and restore SDK state')
  check(harness.state.isPinned.value === false, 'pin failure must restore local state')
  check(harness.updates.at(-1)?.isPinned === false, 'pin failure must restore conversation row')
  check(harness.state.pinPending.value === false, 'pin pending flag must clear after failure')
}

if (failures.length) {
  console.error(`Group settings rollback tests: FAIL (${failures.length})`)
  failures.forEach((failure) => console.error(`- ${failure}`))
  process.exit(1)
}
console.log('Group settings rollback tests: PASS')
