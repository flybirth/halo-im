import assert from 'node:assert/strict'
import { existsSync, readFileSync, readdirSync, statSync } from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import sharp from 'sharp'

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const read = (relative) => readFileSync(path.join(root, relative), 'utf8')
const productRequirements = read('../PRODUCT_REQUIREMENTS.md')

const html = read('index.html')
const app = read('App.vue')
const tokens = read('styles/linkx.css')
const chakraCss = read('styles/chakra-petch.css')
const notoCss = read('styles/noto-sans-sc.css')
const nav = read('components/NavBar/index.vue')
const pages = JSON.parse(read('pages.json'))
const manifest = JSON.parse(read('manifest.json'))
const login = read('pages/login/index.vue')
const call = read('pages/call/index.vue')

async function assertPngIcon(relativePath, expectedColor, message) {
  const absolutePath = path.join(root, relativePath)
  const { data, info } = await sharp(absolutePath).ensureAlpha().raw().toBuffer({ resolveWithObject: true })
  assert.equal(info.width, 96, `${relativePath} must be 96px wide`)
  assert.equal(info.height, 96, `${relativePath} must be 96px high`)
  const target = expectedColor.match(/[\da-f]{2}/gi).map((part) => Number.parseInt(part, 16))
  let found = false
  for (let offset = 0; offset < data.length; offset += info.channels) {
    if (data[offset + 3] === 0) continue
    if (target.every((value, channel) => Math.abs(data[offset + channel] - value) <= 2)) {
      found = true
      break
    }
  }
  assert.ok(found, message)
}

assert.match(productRequirements, /常规拉丁界面文案使用 \*\*Geist Sans\*\*/, 'product requirements must retain Geist Sans as the mandatory UI typeface')
assert.match(productRequirements, /品牌拉丁文字使用 \*\*Chakra Petch\*\*/, 'product requirements must retain Chakra Petch as the mandatory display typeface')
assert.match(productRequirements, /所有中文字符使用 \*\*Noto Sans SC\*\*/, 'product requirements must retain Noto Sans SC as the mandatory CJK typeface')
assert.match(productRequirements, /H5、Android、iOS 必须使用同一套/, 'mandatory typography must remain consistent across all three clients')
assert.match(productRequirements, /禁止运行时依赖 Google Fonts/, 'runtime font CDN use must stay forbidden')

assert.match(html, /viewport-fit=cover/, 'H5 viewport must support safe areas')
assert.doesNotMatch(html, /user-scalable=no|maximum-scale=1/, 'H5 must not disable user zoom')
assert.match(html, /<title>Halo<\/title>/, 'H5 document title must use Halo')
assert.match(html, /name="theme-color" content="#0068FF"/i, 'H5 theme color must match the Halo Zalo-blue shell')
assert.match(app, /@import ['"]\.\/styles\/linkx\.css['"]/, 'App must import the LINKX design system')

for (const token of [
  '--linkx-blue: #0068FF',
  '--linkx-blue-deep: #0047B3',
  '--linkx-blue-soft: #E8F1FF',
  '--linkx-ink: #1A1A1A',
  '--linkx-bg: #ffffff',
  '--linkx-paper: #ffffff',
  '--linkx-chat-bg: #E8ECF1',
  '--linkx-bubble-out: #DBEBFF',
  '--linkx-badge: #F5325B',
  '--im-primary: var(--linkx-blue)',
  '--im-primary-deep: var(--linkx-blue-deep)',
]) {
  assert.ok(tokens.includes(token), `missing LINKX mobile token: ${token}`)
}
assert.match(tokens, /@font-face[\s\S]*?LINKX Geist[\s\S]*?geist-variable\.woff2/, 'Geist variable font must be bundled locally')
assert.match(tokens, /--linkx-font-sans:[^;]+LINKX Geist[^;]+LINKX Noto Sans SC/, 'shared UI font stack is missing')
assert.match(tokens, /--linkx-font-display:[^;]+LINKX Chakra Petch[^;]+LINKX Geist/, 'shared display font stack is missing')
assert.match(chakraCss, /LINKX Chakra Petch/, 'self-hosted Chakra Petch stylesheet is missing')
assert.match(notoCss, /LINKX Noto Sans SC/, 'self-hosted Noto Sans SC stylesheet is missing')
assert.doesNotMatch(`${tokens}\n${chakraCss}\n${notoCss}`, /https?:\/\/(?:fonts\.googleapis|fonts\.gstatic)\.com/, 'font stylesheets must not make runtime CDN requests')
assert.match(tokens, /--linkx-weight-title:\s*550/, 'contact-page title weight must remain the product baseline')
assert.doesNotMatch(tokens, /#app\s+:is\([\s\S]{0,400}\.intro-title/, 'global typography must not override the approved contact-page hierarchy')
assert.match(tokens, /--im-radius-lg:\s*36rpx/, 'LINKX large surface radius is missing')
assert.match(tokens, /#app \.primary-btn[\s\S]*?border-radius:\s*22rpx/, 'primary buttons must use the rounded LINKX geometry')
assert.match(tokens, /#app \.primary-btn[\s\S]*?#0068FF/, 'primary buttons must use the Halo Zalo-blue fill')
assert.match(tokens, /#app \.call-page[\s\S]*?#07142e/, 'call stage must retain a deep navy media shell')
assert.match(tokens, /min-height:\s*100dvh/, 'full-height pages must use dynamic viewport height')
assert.match(tokens, /prefers-reduced-motion/, 'global motion must honor reduced-motion preference')
assert.doesNotMatch(tokens, /#00f554/i, 'the discarded fluorescent-green primary must not remain active')
assert.match(tokens, /Shared press feedback[\s\S]*?\[role="button"\][\s\S]*?:active/, 'shared button press feedback is missing')
assert.match(tokens, /\.conversation-item[\s\S]*?\.menu-item[\s\S]*?:active/, 'shared row press feedback is missing')
assert.match(tokens, /touch-action:\s*manipulation/, 'touch controls must avoid delayed or ambiguous taps')
assert.match(tokens, /\[aria-disabled="true"\][\s\S]*?pointer-events:\s*none/, 'disabled controls must not animate or accept presses')

const typographyFiles = []
const collectTypographyFiles = (directory) => {
  for (const entry of readdirSync(directory)) {
    const fullPath = path.join(directory, entry)
    if (statSync(fullPath).isDirectory()) collectTypographyFiles(fullPath)
    else if (/\.(?:vue|css|scss)$/.test(entry)) typographyFiles.push(fullPath)
  }
}
collectTypographyFiles(path.join(root, 'pages'))
collectTypographyFiles(path.join(root, 'components'))
typographyFiles.push(path.join(root, 'App.vue'), path.join(root, 'styles/linkx.css'))
for (const file of typographyFiles) {
  const source = readFileSync(file, 'utf8')
  assert.doesNotMatch(source, /font-weight:\s*(?:6[1-9]\d|[7-9]\d\d|bold|bolder)(?:\s*!important)?\s*;/i, `${path.relative(root, file)} uses an excessively heavy interface weight`)
}

const contactPage = read('pages/contact/index/index.vue')
const conversationPage = read('pages/conversation/list/index.vue')
const conversationReference = read('pages/conversation/list/message-list-reference.css')
assert.match(contactPage, /<NavBar title="通讯录"[^>]*variant="primary"[^>]*align="start"/, 'contact title must use the shared primary navigation treatment')
assert.match(contactPage, /\.quick-title\s*\{[^}]*font-size:\s*14px;[^}]*font-weight:\s*600;/, 'contact quick actions must use the approved compact hierarchy')
assert.match(contactPage, /\.section-heading\s*\{[^}]*font-size:\s*11px;[^}]*font-weight:\s*600;/, 'contact section labels must use the approved compact hierarchy')
assert.match(contactPage, /\.friend-name\s*\{[^}]*font-size:\s*15px;[^}]*font-weight:\s*600;/, 'contact names must use the approved reference scale and weight')
assert.match(conversationPage, /style scoped src="\.\/message-list-reference\.css"/, 'message list must load its reviewed reference stylesheet')
assert.match(conversationReference, /\.header-title\s*\{[^}]*font-size:\s*18px;[^}]*font-weight:\s*600;/, 'message title must use the reviewed reference hierarchy')
assert.match(conversationReference, /\.item-name\s*\{[^}]*font-size:\s*15px;[^}]*font-weight:\s*600;/, 'message names must match the contact-name hierarchy')

assert.doesNotMatch(nav, /safe-area-top/, 'NavBar must not combine the global safe-area class with inline padding')
assert.match(nav, /max\(env\(safe-area-inset-top\),\s*var\(--nav-status-bar-height\)\)/, 'NavBar must avoid safe-area double counting')
assert.match(nav, /\.nav-title\s*\{[\s\S]*?font-family:\s*var\(--linkx-font-sans[\s\S]*?font-size:\s*15px;[\s\S]*?font-weight:\s*600;/, 'navigation titles must use the shared refined typography baseline')
assert.match(nav, /\.nav-bar--primary \.nav-title\s*\{[\s\S]*?font-size:\s*18px;/, 'primary navigation titles must preserve the reviewed larger hierarchy')
assert.match(nav, /min-width:\s*44px/, 'back target must be at least 44 CSS px')
assert.match(nav, /min-height:\s*44px/, 'back target must be at least 44 CSS px')

assert.equal(pages.globalStyle.navigationBarTitleText, 'Halo')
assert.equal(pages.globalStyle.navigationBarTextStyle, 'white')
assert.equal(pages.globalStyle.navigationBarBackgroundColor.toLowerCase(), '#0068ff')
assert.equal(pages.globalStyle.backgroundColor.toLowerCase(), '#ffffff')
assert.equal(pages.tabBar.color.toLowerCase(), '#8a8a8a')
assert.equal(pages.tabBar.selectedColor.toLowerCase(), '#0068ff')
assert.equal(pages.tabBar.backgroundColor.toLowerCase(), '#ffffff')
assert.equal(manifest.name, 'Halo')
assert.equal(manifest.uniStatistics?.enable, false, 'uni statistics must stay disabled for privacy')

for (const asset of [
  'static/images/linkx-logo.png',
  'static/images/linkx-logo-wintermute.png',
  'static/images/linkx-mark.png',
  'static/fonts/geist-variable.woff2',
  'static/fonts/LICENSE-Geist.txt',
  'static/fonts/LICENSE-Chakra-Petch.txt',
  'static/fonts/LICENSE-Noto-Sans-SC.txt',
]) {
  assert.ok(existsSync(path.join(root, asset)), `missing LINKX asset: ${asset}`)
}
assert.ok(readdirSync(path.join(root, 'static/fonts')).filter((name) => /^chakra-petch-\d+\.woff2$/.test(name)).length >= 8, 'Chakra Petch local subsets are incomplete')
assert.ok(readdirSync(path.join(root, 'static/fonts')).filter((name) => /^noto-sans-sc-\d+\.woff2$/.test(name)).length >= 100, 'Noto Sans SC local subsets are incomplete')
assert.match(login, /linkx-logo\.png/, 'login must use the light-shell LINKX logo')
assert.match(call, /linkx-logo-wintermute\.png/, 'call screen must use the black-shell logo variant')
assert.equal(pages.tabBar.height, '64px', 'native App tab bar must match the reviewed 64px mobile layout')
assert.equal(pages.tabBar.fontSize, '11px', 'native App tab labels must match the reviewed mobile type scale')
assert.equal(pages.tabBar.iconWidth, '24px', 'native App tab icons must remain clearly visible at 24px')
assert.equal(pages.tabBar.spacing, '4px', 'native App tab icon-label spacing must match the reviewed layout')
for (const item of pages.tabBar.list) {
  assert.match(item.iconPath, /reference-tab-[a-z-]+\.png$/, `inactive tab icon is not in the reviewed reference set: ${item.pagePath}`)
  assert.match(item.selectedIconPath, /reference-tab-[a-z-]+-active\.png$/, `active tab icon is not in the reviewed reference set: ${item.pagePath}`)
  assert.ok(existsSync(path.join(root, item.iconPath)), `missing tab icon: ${item.iconPath}`)
  assert.ok(existsSync(path.join(root, item.selectedIconPath)), `missing active tab icon: ${item.selectedIconPath}`)
  await assertPngIcon(item.iconPath, '#94A3B8', `inactive tab icon must use the reference slate tone: ${item.pagePath}`)
  await assertPngIcon(item.selectedIconPath, '#0068FF', `active tab icon must use the Halo Zalo-blue tone: ${item.pagePath}`)
}

console.log('LINKX mobile foundation contract: PASS')
