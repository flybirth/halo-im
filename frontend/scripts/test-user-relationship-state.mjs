import fs from 'node:fs'
import path from 'node:path'

const source = fs.readFileSync(path.join(process.cwd(), 'pages/common/userCard/index.vue'), 'utf8')
const block = source.match(/function hasPendingFriendApplication[\s\S]*?(?=\nasync function goChat)/)?.[0]
if (!block) throw new Error('Unable to extract user relationship state block')
const ref = (value) => ({ value })
const failures = []
const check = (condition, message) => { if (!condition) failures.push(message) }

function createHarness({ response, throws = false, pending = false, self = false }) {
  let calls = 0
  const factory = new Function('ref', 'checkFriend', 'sentFriendApplications', 'self', `
    const targetUserID = ref('fixture-user')
    const isFriend = ref(false)
    const relationshipStatus = ref('loading')
    const isSelf = { value: self }
    const contactStore = { sentFriendApplications }
    ${block}
    return { isFriend, relationshipStatus, loadRelationship }
  `)
  const state = factory(
    ref,
    async () => {
      calls += 1
      if (throws) throw new Error('fixture relationship failure')
      return response
    },
    pending ? [{ toUserID: 'fixture-user', handleResult: 0 }] : [],
    self,
  )
  return { state, calls: () => calls }
}

{
  const harness = createHarness({ response: { data: [{ result: 1 }] } })
  await harness.state.loadRelationship()
  check(harness.state.relationshipStatus.value === 'friend' && harness.state.isFriend.value === true, 'result=1 must become friend')
}
{
  const harness = createHarness({ response: { data: [{ result: 0 }] } })
  await harness.state.loadRelationship()
  check(harness.state.relationshipStatus.value === 'stranger' && harness.state.isFriend.value === false, 'result=0 without pending request must become stranger')
}
{
  const harness = createHarness({ response: { data: [{ result: 0 }] }, pending: true })
  await harness.state.loadRelationship()
  check(harness.state.relationshipStatus.value === 'pending', 'result=0 with pending request must become pending')
}
{
  const harness = createHarness({ response: { data: [] } })
  await harness.state.loadRelationship()
  check(harness.state.relationshipStatus.value === 'error' && harness.state.isFriend.value === false, 'malformed relationship response must fail closed')
}
{
  const harness = createHarness({ throws: true })
  await harness.state.loadRelationship()
  check(harness.state.relationshipStatus.value === 'error', 'relationship SDK failure must fail closed')
}
{
  const harness = createHarness({ self: true })
  await harness.state.loadRelationship()
  check(harness.state.relationshipStatus.value === 'self' && harness.calls() === 0, 'self profile must not query friend relationship')
}

if (failures.length) {
  console.error(`User relationship state tests: FAIL (${failures.length})`)
  failures.forEach((failure) => console.error(`- ${failure}`))
  process.exit(1)
}
console.log('User relationship state tests: PASS')
