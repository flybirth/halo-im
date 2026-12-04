import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { access, readFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'
import path from 'node:path'
import JSZip from 'jszip'
import sharp from 'sharp'

const projectRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const resourceRoot = path.join(projectRoot, 'unpackage', 'res')
const manifest = JSON.parse(await readFile(path.join(projectRoot, 'manifest.json'), 'utf8'))

const expectedIcons = new Map([
  ...[20, 29, 36, 40, 48, 58, 60, 72, 76, 80, 87, 96, 120, 144, 152, 167, 180, 192, 512, 1024]
    .map((size) => [`icons/${size}x${size}.png`, [size, size, false]]),
  ['icons/android-play-store-512x512.png', [512, 512, false]],
  ['icons/android-adaptive/foreground-432x432.png', [432, 432, true]],
  ['icons/android-adaptive/background-432x432.png', [432, 432, false]],
  ['icons/android-adaptive/monochrome-432x432.png', [432, 432, true]],
])

const expectedSplashes = new Map([
  ['splashscreen/android/480x762.png', [480, 762]],
  ['splashscreen/android/720x1242.png', [720, 1242]],
  ['splashscreen/android/1080x1882.png', [1080, 1882]],
  ['ios/storyboard/dc_linkx_launch_portrait@2x.png', [750, 1624]],
  ['ios/storyboard/dc_linkx_launch_portrait@3x.png', [1125, 2436]],
  ['ios/storyboard/dc_linkx_launch_pad@2x.png', [1536, 2048]],
  ['ios/storyboard/dc_linkx_launch_pad@3x.png', [2304, 3072]],
  ['ios/storyboard/dc_linkx_launch_landscape@2x.png', [1624, 750]],
  ['ios/storyboard/dc_linkx_launch_landscape@3x.png', [2436, 1125]],
])

for (const [relativePath, [width, height, shouldHaveAlpha]] of expectedIcons) {
  const metadata = await sharp(path.join(resourceRoot, relativePath)).metadata()
  assert.equal(metadata.width, width, `${relativePath} width`)
  assert.equal(metadata.height, height, `${relativePath} height`)
  assert.equal(metadata.hasAlpha, shouldHaveAlpha, `${relativePath} alpha channel`)
}

for (const [relativePath, [width, height]] of expectedSplashes) {
  const metadata = await sharp(path.join(resourceRoot, relativePath)).metadata()
  assert.equal(metadata.width, width, `${relativePath} width`)
  assert.equal(metadata.height, height, `${relativePath} height`)
  assert.equal(metadata.hasAlpha, false, `${relativePath} must be opaque`)
}

function collectPaths(value, paths = []) {
  if (typeof value === 'string' && value.startsWith('unpackage/res/')) paths.push(value)
  else if (Array.isArray(value)) value.forEach((item) => collectPaths(item, paths))
  else if (value && typeof value === 'object') Object.values(value).forEach((item) => collectPaths(item, paths))
  return paths
}

const referencedResources = collectPaths(manifest['app-plus'])
assert(referencedResources.length > 0, 'manifest must reference app packaging resources')
for (const relativePath of referencedResources) {
  await access(path.join(projectRoot, relativePath))
  const ignoreCheck = spawnSync('git', ['check-ignore', '--quiet', '--no-index', relativePath], {
    cwd: projectRoot,
    stdio: 'ignore',
  })
  assert.notEqual(ignoreCheck.status, 0, `${relativePath} is referenced by manifest.json but ignored by Git`)
}

const splashConfig = manifest['app-plus']?.distribute?.splashscreen
assert.equal(splashConfig?.iosStyle, 'storyboard', 'iOS must use App Store-compliant storyboard launch screen')
assert.equal(splashConfig?.androidStyle, 'default', 'Android must use the branded custom launch screen')
assert.equal(manifest['app-plus']?.splashscreen?.waiting, false, 'launch screen must not show the default spinner over the artwork')

const storyboardArchive = await JSZip.loadAsync(await readFile(path.join(resourceRoot, 'ios', 'LINKX-LaunchScreen.zip')))
const archiveNames = Object.keys(storyboardArchive.files).filter((name) => !storyboardArchive.files[name].dir)
assert.equal(archiveNames.filter((name) => name.endsWith('.storyboard')).length, 1, 'storyboard zip must contain exactly one storyboard')
assert(archiveNames.every((name) => !name.includes('/')), 'storyboard zip resources must be stored at archive root')
assert.equal(archiveNames.length, 7, 'storyboard zip must contain the storyboard and six image resources')

console.log(`Verified ${expectedIcons.size} icons, ${expectedSplashes.size} launch images, and the iOS storyboard archive`)
