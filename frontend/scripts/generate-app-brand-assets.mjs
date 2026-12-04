import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'
import path from 'node:path'
import JSZip from 'jszip'
import sharp from 'sharp'

const projectRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const imageRoot = path.join(projectRoot, 'static', 'images')
const resourceRoot = path.join(projectRoot, 'unpackage', 'res')
const iconRoot = path.join(resourceRoot, 'icons')
const adaptiveRoot = path.join(iconRoot, 'android-adaptive')
const androidSplashRoot = path.join(resourceRoot, 'splashscreen', 'android')
const iosRoot = path.join(resourceRoot, 'ios')
const storyboardRoot = path.join(iosRoot, 'storyboard')
const previewRoot = path.join(resourceRoot, 'preview')

const iconSource = await readFile(path.join(imageRoot, 'linkx-app-icon.png'))
const wordmarkSource = await readFile(path.join(imageRoot, 'linkx-logo.png'))
const splashSource = await readFile(path.join(imageRoot, 'linkx-entry-reference.jpg'))
const tracedMarkSvg = await readFile(path.join(imageRoot, 'linkx-mark-vector.svg'), 'utf8')

await Promise.all([
  mkdir(iconRoot, { recursive: true }),
  mkdir(adaptiveRoot, { recursive: true }),
  mkdir(androidSplashRoot, { recursive: true }),
  mkdir(storyboardRoot, { recursive: true }),
  mkdir(previewRoot, { recursive: true }),
])

const legacyIconSizes = [20, 29, 36, 40, 48, 58, 60, 72, 76, 80, 87, 96, 120, 144, 152, 167, 180, 192, 512, 1024]

function iconCardSvg(size) {
  const scale = size / 1024
  return Buffer.from(`
    <svg width="${size}" height="${size}" viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">
      <defs>
        <radialGradient id="bg" cx="50%" cy="42%" r="72%">
          <stop offset="0" stop-color="#F8FBFF"/>
          <stop offset="1" stop-color="#E7F1FF"/>
        </radialGradient>
        <filter id="shadow" x="-20%" y="-20%" width="140%" height="150%">
          <feDropShadow dx="0" dy="${Math.max(4, Math.round(18 * scale))}" stdDeviation="${Math.max(5, Math.round(24 * scale))}" flood-color="#3D73C7" flood-opacity="0.22"/>
        </filter>
      </defs>
      <rect width="1024" height="1024" fill="url(#bg)"/>
      <rect x="76" y="70" width="872" height="872" rx="220" fill="#FFFFFF" stroke="#D3E5FF" stroke-width="5" filter="url(#shadow)"/>
      <ellipse cx="512" cy="512" rx="352" ry="352" fill="none" stroke="#E4EFFF" stroke-width="5"/>
    </svg>
  `)
}

async function buildIconMaster() {
  const mark = await sharp(Buffer.from(tracedMarkSvg))
    .resize(572, 572, { fit: 'contain', kernel: sharp.kernel.lanczos3 })
    .png()
    .toBuffer()

  return sharp(iconCardSvg(1024))
    .composite([{ input: mark, left: 226, top: 226 }])
    .flatten({ background: '#EAF3FF' })
    .removeAlpha()
    .png({ compressionLevel: 9, adaptiveFiltering: true })
    .toBuffer()
}

const iconMaster = await buildIconMaster()

await Promise.all(legacyIconSizes.map(async (size) => {
  const output = await sharp(iconMaster)
    .resize(size, size, { kernel: sharp.kernel.lanczos3 })
    .removeAlpha()
    .png({ compressionLevel: 9, adaptiveFiltering: true })
    .toBuffer()
  await writeFile(path.join(iconRoot, `${size}x${size}.png`), output)
}))

await writeFile(path.join(iconRoot, 'android-play-store-512x512.png'), await sharp(iconMaster)
  .resize(512, 512, { kernel: sharp.kernel.lanczos3 })
  .removeAlpha()
  .png({ compressionLevel: 9, adaptiveFiltering: true })
  .toBuffer())

const adaptiveCard = Buffer.from(`
  <svg width="432" height="432" viewBox="0 0 432 432" xmlns="http://www.w3.org/2000/svg">
    <defs>
      <filter id="shadow" x="-30%" y="-30%" width="160%" height="170%">
        <feDropShadow dx="0" dy="7" stdDeviation="10" flood-color="#3D73C7" flood-opacity="0.24"/>
      </filter>
    </defs>
    <rect x="72" y="66" width="288" height="288" rx="74" fill="#FFFFFF" stroke="#D3E5FF" stroke-width="2" filter="url(#shadow)"/>
    <circle cx="216" cy="210" r="115" fill="none" stroke="#E4EFFF" stroke-width="2"/>
  </svg>
`)
const adaptiveMark = await sharp(Buffer.from(tracedMarkSvg)).resize(190, 190, { fit: 'contain' }).png().toBuffer()
await writeFile(path.join(adaptiveRoot, 'foreground-432x432.png'), await sharp(adaptiveCard)
  .composite([{ input: adaptiveMark, left: 121, top: 115 }])
  .png({ compressionLevel: 9, adaptiveFiltering: true })
  .toBuffer())
await writeFile(path.join(adaptiveRoot, 'background-432x432.png'), await sharp({
  create: { width: 432, height: 432, channels: 3, background: '#EAF3FF' },
}).png({ compressionLevel: 9 }).toBuffer())

const monochromeSvg = Buffer.from(tracedMarkSvg.replace(/url\(#linkx-gradient\)/g, '#FFFFFF'))
await writeFile(path.join(adaptiveRoot, 'monochrome-432x432.png'), await sharp(monochromeSvg)
  .resize(260, 260, { fit: 'contain' })
  .extend({ top: 86, right: 86, bottom: 86, left: 86, background: { r: 0, g: 0, b: 0, alpha: 0 } })
  .png({ compressionLevel: 9, adaptiveFiltering: true })
  .toBuffer())

async function renderCover(width, height) {
  return sharp(splashSource)
    .resize(width, height, { fit: 'cover', position: 'centre', kernel: sharp.kernel.lanczos3 })
    .removeAlpha()
    .png({ compressionLevel: 9, adaptiveFiltering: true })
    .toBuffer()
}

async function renderPad(width, height) {
  const background = await sharp(splashSource)
    .resize(width, height, { fit: 'cover', position: 'centre' })
    .blur(Math.max(18, Math.round(width / 60)))
    .modulate({ brightness: 1.04, saturation: 0.82 })
    .png()
    .toBuffer()
  const foreground = await sharp(splashSource)
    .resize(width, height, {
      fit: 'contain',
      position: 'centre',
      background: { r: 0, g: 0, b: 0, alpha: 0 },
    })
    .png()
    .toBuffer()
  return sharp(background)
    .composite([{ input: foreground, blend: 'over' }])
    .removeAlpha()
    .png({ compressionLevel: 9, adaptiveFiltering: true })
    .toBuffer()
}

async function renderLandscape(width, height) {
  const background = await sharp(splashSource)
    .resize(width, height, { fit: 'cover', position: 'centre' })
    .blur(Math.max(18, Math.round(width / 70)))
    .modulate({ brightness: 1.08, saturation: 0.78 })
    .png()
    .toBuffer()
  const wash = Buffer.from(`
    <svg width="${width}" height="${height}" xmlns="http://www.w3.org/2000/svg">
      <rect width="100%" height="100%" fill="#EAF3FF" fill-opacity="0.52"/>
      <ellipse cx="18%" cy="20%" rx="32%" ry="70%" fill="#8CAEFF" fill-opacity="0.10"/>
    </svg>
  `)
  const markWidth = Math.round(width * 0.42)
  const wordmark = await sharp(wordmarkSource)
    .resize({ width: markWidth, fit: 'contain', kernel: sharp.kernel.lanczos3 })
    .png()
    .toBuffer()
  const wordmarkMeta = await sharp(wordmark).metadata()
  return sharp(background)
    .composite([
      { input: wash, left: 0, top: 0 },
      {
        input: wordmark,
        left: Math.round((width - markWidth) / 2),
        top: Math.round((height - wordmarkMeta.height) / 2),
      },
    ])
    .removeAlpha()
    .png({ compressionLevel: 9, adaptiveFiltering: true })
    .toBuffer()
}

const androidSplashes = [
  [480, 762],
  [720, 1242],
  [1080, 1882],
]
await Promise.all(androidSplashes.map(async ([width, height]) => {
  await writeFile(path.join(androidSplashRoot, `${width}x${height}.png`), await renderCover(width, height))
}))

const iosStoryboardFiles = new Map([
  ['dc_linkx_launch_portrait@2x.png', await renderCover(750, 1624)],
  ['dc_linkx_launch_portrait@3x.png', await renderCover(1125, 2436)],
  ['dc_linkx_launch_pad@2x.png', await renderPad(1536, 2048)],
  ['dc_linkx_launch_pad@3x.png', await renderPad(2304, 3072)],
  ['dc_linkx_launch_landscape@2x.png', await renderLandscape(1624, 750)],
  ['dc_linkx_launch_landscape@3x.png', await renderLandscape(2436, 1125)],
])

const storyboard = `<?xml version="1.0" encoding="UTF-8"?>
<document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" toolsVersion="32700.99.1234" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES" launchScreen="YES" useTraitCollections="YES" useSafeAreas="YES" colorMatched="YES" initialViewController="01J-lp-oVM">
    <device id="retina6_5" orientation="portrait" appearance="light"/>
    <dependencies>
        <deployment identifier="iOS"/>
        <plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="22685"/>
        <capability name="Safe area layout guides" minToolsVersion="9.0"/>
        <capability name="documents saved in the Xcode 8 format" minToolsVersion="8.0"/>
    </dependencies>
    <scenes>
        <scene sceneID="EHf-IW-A2E">
            <objects>
                <viewController id="01J-lp-oVM" sceneMemberID="viewController">
                    <view key="view" contentMode="scaleToFill" id="Ze5-6b-2t3">
                        <rect key="frame" x="0.0" y="0.0" width="414" height="896"/>
                        <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
                        <subviews>
                            <imageView clipsSubviews="YES" userInteractionEnabled="NO" contentMode="scaleAspectFill" image="dc_linkx_launch_pad.png" translatesAutoresizingMaskIntoConstraints="NO" id="pad-bg"/>
                            <imageView clipsSubviews="YES" userInteractionEnabled="NO" contentMode="scaleAspectFill" image="dc_linkx_launch_landscape.png" translatesAutoresizingMaskIntoConstraints="NO" id="landscape-bg"/>
                            <imageView clipsSubviews="YES" userInteractionEnabled="NO" contentMode="scaleAspectFill" image="dc_linkx_launch_portrait.png" translatesAutoresizingMaskIntoConstraints="NO" id="portrait-bg"/>
                        </subviews>
                        <viewLayoutGuide key="safeArea" id="IW3-oA-Ytg"/>
                        <color key="backgroundColor" red="0.9176470588" green="0.9529411765" blue="1" alpha="1" colorSpace="calibratedRGB"/>
                        <constraints>
                            <constraint firstItem="pad-bg" firstAttribute="top" secondItem="Ze5-6b-2t3" secondAttribute="top" id="pad-top"/>
                            <constraint firstItem="pad-bg" firstAttribute="leading" secondItem="Ze5-6b-2t3" secondAttribute="leading" id="pad-leading"/>
                            <constraint firstAttribute="trailing" secondItem="pad-bg" secondAttribute="trailing" id="pad-trailing"/>
                            <constraint firstAttribute="bottom" secondItem="pad-bg" secondAttribute="bottom" id="pad-bottom"/>
                            <constraint firstItem="landscape-bg" firstAttribute="top" secondItem="Ze5-6b-2t3" secondAttribute="top" id="landscape-top"/>
                            <constraint firstItem="landscape-bg" firstAttribute="leading" secondItem="Ze5-6b-2t3" secondAttribute="leading" id="landscape-leading"/>
                            <constraint firstAttribute="trailing" secondItem="landscape-bg" secondAttribute="trailing" id="landscape-trailing"/>
                            <constraint firstAttribute="bottom" secondItem="landscape-bg" secondAttribute="bottom" id="landscape-bottom"/>
                            <constraint firstItem="portrait-bg" firstAttribute="top" secondItem="Ze5-6b-2t3" secondAttribute="top" id="portrait-top"/>
                            <constraint firstItem="portrait-bg" firstAttribute="leading" secondItem="Ze5-6b-2t3" secondAttribute="leading" id="portrait-leading"/>
                            <constraint firstAttribute="trailing" secondItem="portrait-bg" secondAttribute="trailing" id="portrait-trailing"/>
                            <constraint firstAttribute="bottom" secondItem="portrait-bg" secondAttribute="bottom" id="portrait-bottom"/>
                        </constraints>
                        <variation key="default">
                            <mask key="subviews">
                                <exclude reference="pad-bg"/>
                                <exclude reference="landscape-bg"/>
                                <exclude reference="portrait-bg"/>
                            </mask>
                        </variation>
                        <variation key="heightClass=compact">
                            <mask key="subviews"><include reference="landscape-bg"/></mask>
                        </variation>
                        <variation key="heightClass=regular-widthClass=compact">
                            <mask key="subviews"><include reference="portrait-bg"/></mask>
                        </variation>
                        <variation key="heightClass=regular-widthClass=regular">
                            <mask key="subviews"><include reference="pad-bg"/></mask>
                        </variation>
                    </view>
                </viewController>
                <placeholder placeholderIdentifier="IBFirstResponder" id="iYj-Kq-Ea1" userLabel="First Responder" sceneMemberID="firstResponder"/>
            </objects>
        </scene>
    </scenes>
    <resources>
        <image name="dc_linkx_launch_pad.png" width="768" height="1024"/>
        <image name="dc_linkx_launch_landscape.png" width="812" height="375"/>
        <image name="dc_linkx_launch_portrait.png" width="375" height="812"/>
    </resources>
</document>
`

await writeFile(path.join(storyboardRoot, 'LINKXLaunchScreen.storyboard'), storyboard, 'utf8')
for (const [name, data] of iosStoryboardFiles) {
  await writeFile(path.join(storyboardRoot, name), data)
}

const archive = new JSZip()
const fixedDate = new Date('2026-01-01T00:00:00.000Z')
archive.file('LINKXLaunchScreen.storyboard', storyboard, { date: fixedDate })
for (const [name, data] of iosStoryboardFiles) {
  archive.file(name, data, { binary: true, date: fixedDate })
}
await writeFile(path.join(iosRoot, 'LINKX-LaunchScreen.zip'), await archive.generateAsync({
  type: 'nodebuffer',
  compression: 'DEFLATE',
  compressionOptions: { level: 9 },
  platform: 'UNIX',
}))

const previewIcon = await sharp(iconMaster).resize(420, 420).png().toBuffer()
const previewPhone = await sharp(await renderCover(1125, 2436)).resize({ height: 820 }).png().toBuffer()
const previewPad = await sharp(await renderPad(1536, 2048)).resize({ height: 650 }).png().toBuffer()
const phoneMeta = await sharp(previewPhone).metadata()
const padMeta = await sharp(previewPad).metadata()
const previewBackground = Buffer.from(`
  <svg width="1800" height="1100" xmlns="http://www.w3.org/2000/svg">
    <rect width="1800" height="1100" rx="48" fill="#F4F8FE"/>
    <text x="80" y="86" font-family="sans-serif" font-size="38" font-weight="700" fill="#0C1830">LINKX App packaging assets</text>
    <text x="80" y="132" font-family="sans-serif" font-size="24" fill="#64748B">iOS / Android icon and launch screen preview</text>
    <rect x="58" y="178" width="520" height="520" rx="42" fill="#FFFFFF" stroke="#D9E6F7"/>
    <rect x="632" y="178" width="${phoneMeta.width + 44}" height="${phoneMeta.height + 44}" rx="34" fill="#FFFFFF" stroke="#D9E6F7"/>
    <rect x="${720 + phoneMeta.width}" y="178" width="${padMeta.width + 44}" height="${padMeta.height + 44}" rx="34" fill="#FFFFFF" stroke="#D9E6F7"/>
    <text x="110" y="762" font-family="sans-serif" font-size="28" font-weight="600" fill="#0C1830">App icon</text>
    <text x="${654}" y="1040" font-family="sans-serif" font-size="28" font-weight="600" fill="#0C1830">iPhone Storyboard</text>
    <text x="${742 + phoneMeta.width}" y="874" font-family="sans-serif" font-size="28" font-weight="600" fill="#0C1830">iPad Storyboard</text>
  </svg>
`)
await writeFile(path.join(previewRoot, 'app-brand-assets-preview.png'), await sharp(previewBackground)
  .composite([
    { input: previewIcon, left: 108, top: 228 },
    { input: previewPhone, left: 654, top: 200 },
    { input: previewPad, left: 742 + phoneMeta.width, top: 200 },
  ])
  .png({ compressionLevel: 9, adaptiveFiltering: true })
  .toBuffer())

console.log(`Generated LINKX app icons and launch assets in ${resourceRoot}`)
