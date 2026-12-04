import fs from 'node:fs'
import path from 'node:path'

const source = fs.readFileSync(path.join(process.cwd(), 'pages/conversation/groupMembers/index.vue'), 'utf8')
const block = source.match(/function roleAllowsMode[\s\S]*?(?=\nfunction onMemberClick)/)?.[0]
if (!block) throw new Error('Unable to extract group member loading block')
const ref = (value) => ({ value })
const failures = []
const check = (condition, message) => { if (!condition) failures.push(message) }

function createHarness({ initialGroup = null, roleAfterFetch = 20, getGroupMemberList }) {
  let loadHandler
  const calls = []
  const factory = new Function('ref', 'watch', 'onLoad', 'getGroupMemberList', 'calls', 'roleAfterFetch', 'uni', `
    const currentGroup = ref(${JSON.stringify(initialGroup)})
    const currentMemberInGroup = ref(null)
    const members = ref([])
    const loading = ref(true)
    const mode = ref('normal')
    const searchKeyword = ref('')
    const searchResult = ref([])
    const friendList = ref([])
    const inviteLoading = ref(false)
    const inviteLoadError = ref(false)
    const contactStore = { getFriendList: async () => { friendList.value = [] } }
    const activeGroupID = ref('')
    const contextError = ref('')
    const groupMemberPolicies = ref(new Map())
    const groupPolicyDisabled = ref(null)
    const groupDiscoveryDisabled = false
    const groupMemberDisplayName = (member) => member?.nickname || '群成员'
    const canOpenGroupMemberProfile = () => true
    const parseGroupMemberPolicy = () => ({ map: new Map(), disabled: null })
    const groupApi = { getGroupMembers: async () => ({ data: [] }) }
    const conversationStore = {
      getCurrentGroup: async (groupID) => {
        calls.push(['group', groupID])
        currentGroup.value = { groupID }
      },
      getCurrentMemberInGroup: async (groupID) => {
        calls.push(['member', groupID])
        currentMemberInGroup.value = roleAfterFetch == null ? null : { groupID, roleLevel: roleAfterFetch }
      },
    }
    ${block}
    return { members, loading, mode, activeGroupID, contextError, retryLoadMembers }
  `)
  const state = factory(
    ref,
    () => {},
    (handler) => { loadHandler = handler },
    getGroupMemberList,
    calls,
    roleAfterFetch,
    { navigateBack: () => calls.push(['back']), showToast: () => {} },
  )
  return { state, calls, load: (query) => loadHandler(query) }
}

{
  const harness = createHarness({ getGroupMemberList: async () => [] })
  await harness.load({})
  check(harness.state.loading.value === false, 'missing group context must leave loading state')
  check(Boolean(harness.state.contextError.value), 'missing group context must show an error')
  await harness.state.retryLoadMembers()
  check(harness.calls.some(([name]) => name === 'back'), 'missing group context retry action must navigate back')
}

{
  const fixtureMembers = [{ userID: 'fixture-user' }]
  const harness = createHarness({ getGroupMemberList: async () => ({ data: fixtureMembers }) })
  await harness.load({ groupID: 'fixture-group' })
  check(harness.state.activeGroupID.value === 'fixture-group', 'route groupID must become active group context')
  check(harness.calls.some(([name, id]) => name === 'group' && id === 'fixture-group'), 'route groupID must refresh group details')
  check(harness.calls.some(([name, id]) => name === 'member' && id === 'fixture-group'), 'route groupID must refresh current member role')
  check(harness.state.members.value === fixtureMembers, 'valid member response must populate members')
  check(harness.state.contextError.value === '' && harness.state.loading.value === false, 'valid member response must end ready without an error')
}

{
  let fail = true
  const harness = createHarness({
    initialGroup: { groupID: 'fixture-group' },
    getGroupMemberList: async () => {
      if (fail) throw new Error('fixture failure')
      return { data: [] }
    },
  })
  await harness.load({})
  check(Boolean(harness.state.contextError.value) && harness.state.loading.value === false, 'member request failure must be retryable and not remain loading')
  fail = false
  await harness.state.retryLoadMembers()
  check(harness.state.contextError.value === '' && harness.state.loading.value === false, 'successful retry must clear the member error')
}

{
  let memberRequests = 0
  const harness = createHarness({
    roleAfterFetch: 20,
    getGroupMemberList: async () => { memberRequests += 1; return { data: [] } },
  })
  await harness.load({ groupID: 'fixture-group', mode: 'invite' })
  check(harness.state.contextError.value === '', 'ordinary group members must be allowed to open invite mode')
  check(memberRequests === 1, 'ordinary group member invite mode must load the current member list')
}

{
  let memberRequests = 0
  const harness = createHarness({
    roleAfterFetch: 60,
    getGroupMemberList: async () => { memberRequests += 1; return { data: [] } },
  })
  await harness.load({ groupID: 'fixture-group', mode: 'transfer' })
  check(Boolean(harness.state.contextError.value), 'administrator transfer deep link must fail closed')
  await harness.state.retryLoadMembers()
  check(memberRequests === 0, 'unauthorized transfer deep link must be blocked before loading action data')
}

{
  let memberRequests = 0
  const harness = createHarness({
    roleAfterFetch: '100',
    getGroupMemberList: async () => { memberRequests += 1; return { data: [] } },
  })
  await harness.load({ groupID: 'fixture-group', mode: 'transfer' })
  check(harness.state.contextError.value === '', 'string role 100 must be normalized for owner transfer mode')
  check(memberRequests === 1, 'authorized owner transfer mode must load candidate members')
}

if (failures.length) {
  console.error(`Group member context tests: FAIL (${failures.length})`)
  failures.forEach((failure) => console.error(`- ${failure}`))
  process.exit(1)
}
console.log('Group member context tests: PASS')
