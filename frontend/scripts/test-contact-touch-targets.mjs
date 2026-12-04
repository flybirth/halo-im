import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const read = file => readFileSync(new URL(`../${file}`, import.meta.url), 'utf8')
const create = read('pages/common/createGroup/index.vue')
const choose = read('pages/common/contactChoose/index.vue')
assert.match(create, /<button class="member-remove"[^>]*:aria-label=[^>]*@click="removeMember\(member\)"/, 'member removal remains an explicitly labelled actionable button')
const remove = create.match(/\.member-remove\{([^}]+)\}/)?.[1]
assert.ok(remove)
for (const property of ['width', 'height', 'min-height']) assert.ok(Number(remove.match(new RegExp(`(?:^|;)${property}:(\\d+)px`))?.[1]) >= 44, `${property} must retain a 44px removal hit target`)
assert.match(remove, /flex:0 0 44px/, 'flex row must not squeeze the hit target')
const confirms = [...choose.matchAll(/\.confirm-btn\{([^}]+)\}/g)].map(match => match[1])
assert.equal(confirms.length, 2, 'check both portrait and landscape overrides')
for (const rule of confirms) for (const property of ['height', 'min-height']) assert.ok(Number(rule.match(new RegExp(`(?:^|;)${property}:(\\d+)px`))?.[1]) >= 44, `${property} must remain 44px in each orientation`)
assert.match(choose, /class="confirm-btn" :disabled="selected\.length === 0" @click="handleConfirm"/, 'selection gating and submit action remain intact')
assert.match(choose, /env\(safe-area-inset-bottom\)/, 'safe-area padding must be retained')
for (const [file, selector] of [['pages/common/groupCard/index.vue', '.group-state button'], ['pages/common/userCard/index.vue', '.relationship-retry']]) {
  const source = read(file)
  const rule = source.slice(source.indexOf(`${selector} {`)).split('}')[0]
  assert.match(rule, /min-height: 44px;/, `${file} retry target must remain at least 44px`)
  assert.match(rule, /min-width: 96px;/)
}
const chat = read('pages/conversation/chat/index.vue')
const overrides = [...chat.matchAll(/\.chatroom-uikit-h5 \.chat-tool-button\s*\{([^}]+)\}/g)].map(match => match[1])
let dimensionRules = 0
for (const rule of overrides) for (const property of ['width', 'height', 'min-width', 'min-height']) {
  const size = rule.match(new RegExp(`(?:^|;)\\s*${property}:\\s*(\\d+)px`))
  if (size) { dimensionRules++; assert.ok(Number(size[1]) >= 44, `later old-H5 override must not shrink ${property}`) }
}
assert.ok(dimensionRules >= 4, 'test the effective old-H5 override, not only an earlier general rule')
console.log('Legacy H5 touch targets: PASS, member removal, portrait/landscape confirm, card retries and final chat overrides all 44px')
