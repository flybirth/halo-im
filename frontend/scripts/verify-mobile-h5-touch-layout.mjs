import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { compileStyle, parse } from '@vue/compiler-sfc'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const targets = {
  app: 'App.vue',
  nav: 'components/NavBar/index.vue',
  contactChoose: 'pages/common/contactChoose/index.vue',
  createGroup: 'pages/common/createGroup/index.vue',
  groupCard: 'pages/common/groupCard/index.vue',
  userCard: 'pages/common/userCard/index.vue',
}
const sources = Object.fromEntries(
  Object.entries(targets).map(([key, relative]) => [key, readFileSync(path.join(root, relative), 'utf8')]),
)
const chatSource = readFileSync(path.join(root, 'pages/conversation/chat/index.vue'), 'utf8')
const failures = []
const check = (condition, message) => {
  if (!condition) failures.push(message)
}
const escapeRegExp = (value) => value.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
const ruleBody = (source, selector) => {
  const match = source.match(new RegExp(`${escapeRegExp(selector)}\\s*\\{([\\s\\S]*?)\\}`))
  return match?.[1] || ''
}
const hasDeclaration = (body, property, value) => new RegExp(
  `(?:^|[;\\s])${escapeRegExp(property)}\\s*:\\s*${escapeRegExp(value)}\\s*(?:[;!]|$)`,
).test(body)
const normalizedScriptHash = (source) => {
  const blocks = [...source.matchAll(/<script(?:\s[^>]*)?>(.*?)<\/script>/gis)].map((match) => match[1])
  return createHash('sha256').update(blocks.join('\n').replace(/\r\n/g, '\n')).digest('hex')
}

// Presentation work may change template/style only. Keep every target Vue script byte-for-byte frozen.
const frozen = JSON.parse(readFileSync(path.join(root, 'scripts/frozen-boundaries.json'), 'utf8'))
for (const relative of Object.values(targets)) {
  check(
    frozen.vueScriptBlocks?.[relative] === normalizedScriptHash(sources[Object.keys(targets).find((key) => targets[key] === relative)]),
    `${relative}: Vue <script> block must remain frozen`,
  )
}

const searchButton = ruleBody(sources.app, '.search-btn')
check(hasDeclaration(searchButton, 'min-width', '44px'), 'App.vue .search-btn must have min-width: 44px')
check(hasDeclaration(searchButton, 'min-height', '44px'), 'App.vue .search-btn must have min-height: 44px')
check(!/\bheight\s*:\s*68rpx\b/.test(searchButton), 'App.vue .search-btn must not rely on a fixed 68rpx touch height')

for (const [key, label] of [['groupCard', 'groupCard'], ['userCard', 'userCard']]) {
  const actionButton = ruleBody(sources[key], '.action-btn')
  check(hasDeclaration(actionButton, 'min-width', '44px'), `${label} .action-btn must have min-width: 44px`)
  check(hasDeclaration(actionButton, 'min-height', '44px'), `${label} .action-btn must have min-height: 44px`)
}

const contactRow = ruleBody(sources.contactChoose, '.friend-item')
const contactConfirm = ruleBody(sources.contactChoose, '.confirm-btn')
check(hasDeclaration(contactRow, 'min-width', '44px'), 'contactChoose .friend-item must have min-width: 44px')
check(hasDeclaration(contactRow, 'min-height', '44px'), 'contactChoose .friend-item must have min-height: 44px')
check(hasDeclaration(contactConfirm, 'min-width', '44px'), 'contactChoose .confirm-btn must have min-width: 44px')
check(hasDeclaration(contactConfirm, 'min-height', '44px'), 'contactChoose .confirm-btn must have min-height: 44px')

const createTemplate = sources.createGroup.match(/<template>([\s\S]*?)<\/template>/)?.[1] || ''
const createInput = ruleBody(sources.createGroup, '.input-field')
const removeButton = ruleBody(sources.createGroup, '.tag-remove')
const addMemberButton = ruleBody(sources.createGroup, '.add-member-btn')
const createButton = ruleBody(sources.createGroup, '.create-btn')
check(hasDeclaration(createInput, 'min-width', '44px'), 'createGroup .input-field must have min-width: 44px')
check(hasDeclaration(createInput, 'min-height', '44px'), 'createGroup .input-field must have min-height: 44px')
check(/<button\b[^>]*class="tag-remove"[^>]*@click="removeMember\(m\)"/.test(createTemplate), 'createGroup remove-member control must be a semantic button')
check(hasDeclaration(removeButton, 'min-width', '44px'), 'createGroup .tag-remove must have min-width: 44px')
check(hasDeclaration(removeButton, 'min-height', '44px'), 'createGroup .tag-remove must have min-height: 44px')
check(hasDeclaration(addMemberButton, 'min-width', '44px'), 'createGroup .add-member-btn must have min-width: 44px')
check(hasDeclaration(addMemberButton, 'min-height', '44px'), 'createGroup .add-member-btn must have min-height: 44px')
check(hasDeclaration(createButton, 'min-width', '44px'), 'createGroup .create-btn must have min-width: 44px')
check(hasDeclaration(createButton, 'min-height', '44px'), 'createGroup .create-btn must have min-height: 44px')

const contactTemplate = sources.contactChoose.match(/<template>([\s\S]*?)<\/template>/)?.[1] || ''
const footer = ruleBody(sources.contactChoose, '.footer')
check(
  /padding-bottom\s*:\s*calc\([^;{}]*\+\s*env\(safe-area-inset-bottom\)\s*\)/.test(footer),
  'contactChoose .footer must explicitly add env(safe-area-inset-bottom) with calc()',
)
check(!/class="footer\s+safe-area-bottom"/.test(contactTemplate), 'contactChoose footer must not depend on the global safe-area-bottom utility')

const navContent = ruleBody(sources.nav, '.nav-content')
const navTitle = ruleBody(sources.nav, '.nav-title')
const navSides = sources.nav.match(/\.nav-left\s*,\s*\.nav-right\s*\{([\s\S]*?)\}/)?.[1] || ''
check(hasDeclaration(navContent, 'position', 'relative'), 'NavBar .nav-content must establish the title positioning context')
check(hasDeclaration(navTitle, 'position', 'absolute'), 'NavBar title must use absolute positioning')
check(hasDeclaration(navTitle, 'left', '50%'), 'NavBar title must be anchored at 50%')
check(/transform\s*:\s*translateX\(-50%\)/.test(navTitle), 'NavBar title must translate by -50% for geometric centering')
check(/max-width\s*:\s*calc\(100%\s*-\s*\(2\s*\*\s*var\(--nav-title-side-guard\)\)\)/.test(navTitle), 'NavBar title width must reserve equal left/right click guards')
check(hasDeclaration(navTitle, 'pointer-events', 'none'), 'NavBar title must not intercept side-control taps')
check(hasDeclaration(navSides, 'position', 'relative') && hasDeclaration(navSides, 'z-index', '1'), 'NavBar side controls must stay above the centered title')

const chatTemplate = chatSource.match(/<template>([\s\S]*?)<\/template>/)?.[1] || ''
const chatActionCount = (chatTemplate.match(/class="chat-tool-button"/g) || []).length
const chatActionButton = ruleBody(chatSource, '.chat-tool-button')
const chatActionHeader = ruleBody(chatSource, '.chat-header-actions')
const chatActionWidth = Number(chatActionButton.match(/(?:^|;)\s*width\s*:\s*(\d+)px/)?.[1])
const chatActionGap = Number(chatActionHeader.match(/(?:^|;)\s*gap\s*:\s*(\d+)px/)?.[1])
const chatActionsWidth = chatActionCount * chatActionWidth + Math.max(0, chatActionCount - 1) * chatActionGap
check(chatActionCount === 3, 'chat header source must expose three action targets')
check(hasDeclaration(chatActionButton, 'min-width', '44px'), 'chat header action source must keep min-width: 44px')
check(hasDeclaration(chatActionButton, 'min-height', '44px'), 'chat header action source must keep min-height: 44px')
check(chatActionsWidth === 140, 'NavBar chat guard must be derived from the rendered 3×44px controls and 2×4px gaps')

const chatGuardSelector = String.raw`\.nav-bar\s+:deep\(\.nav-content:has\(\.chat-header-actions\)\)`
const portraitChatGuard = new RegExp(`${chatGuardSelector}\\s*\\{[\\s\\S]*?--nav-title-side-guard\\s*:\\s*calc\\(140px\\s*\\+\\s*24rpx\\)`).test(sources.nav)
const landscapeChatGuard = new RegExp(`@media\\s*\\(orientation:\\s*landscape\\)[\\s\\S]*?${chatGuardSelector}\\s*\\{[\\s\\S]*?--nav-title-side-guard\\s*:\\s*152px`).test(sources.nav)
check(portraitChatGuard, 'NavBar must reserve 3×44px + gaps + portrait padding for chat header actions')
check(landscapeChatGuard, 'NavBar must reserve 3×44px + gaps + landscape padding for chat header actions')

const { descriptor: navDescriptor } = parse(sources.nav, { filename: targets.nav })
const compiledNavStyles = navDescriptor.styles.map((style, index) => compileStyle({
  source: style.content,
  filename: targets.nav,
  id: 'data-v-contract',
  scoped: style.scoped,
  index,
}))
const compileErrors = compiledNavStyles.flatMap((result) => result.errors)
const compiledNavCss = compiledNavStyles.map((result) => result.code).join('\n')
check(compileErrors.length === 0, 'NavBar scoped styles must compile without errors')
check(!compiledNavCss.includes(':deep('), 'NavBar compiled CSS must not retain the Vue-only :deep() pseudo-class')
check(
  /\.nav-bar\[data-v-contract\]\s+\.nav-content:has\(\.chat-header-actions\)/.test(compiledNavCss),
  'NavBar compiled CSS must detect the slotted chat action group',
)

// Source-backed geometry model for the required H5 widths. The title stays centered and its
// equal guard reaches (but never enters) the 44px side targets / 140px chat action group.
for (const width of [320, 360, 390, 430, 844]) {
  const landscape = width === 844
  const padding = landscape ? 12 : width * 24 / 750
  const guard = chatActionsWidth + padding
  const titleLeft = guard
  const titleRight = width - guard
  const rightActionsLeft = width - padding - chatActionsWidth
  const leftTargetRight = padding + 44
  check(
    portraitChatGuard && landscapeChatGuard
      && titleRight >= titleLeft
      && Math.abs((titleLeft + titleRight) / 2 - width / 2) < 0.001
      && titleLeft >= leftTargetRight
      && titleRight <= rightActionsLeft + 0.001,
    `NavBar geometry must be centered and non-overlapping at ${width}px`,
  )
}

if (failures.length > 0) {
  console.error(`Mobile H5 touch/layout contract: FAIL (${failures.length})`)
  failures.forEach((failure, index) => console.error(`${index + 1}. ${failure}`))
  process.exit(1)
}

console.log('Mobile H5 touch/layout contract: PASS (6 frozen scripts, 5 viewport geometries)')
