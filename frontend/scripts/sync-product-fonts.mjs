import { mkdir, writeFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const projectRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const fontRoot = path.join(projectRoot, 'static', 'fonts')
const styleRoot = path.join(projectRoot, 'styles')
const browserHeaders = {
  'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/140 Safari/537.36',
}

const sources = {
  geist: {
    font: 'https://raw.githubusercontent.com/vercel/geist-font/main/fonts/Geist/webfonts/Geist%5Bwght%5D.woff2',
    license: 'https://raw.githubusercontent.com/vercel/geist-font/main/OFL.txt',
  },
  chakra: {
    css: 'https://fonts.googleapis.com/css2?family=Chakra+Petch:wght@400;500&display=swap',
    license: 'https://raw.githubusercontent.com/google/fonts/main/ofl/chakrapetch/OFL.txt',
  },
  noto: {
    css: 'https://fonts.googleapis.com/css2?family=Noto+Sans+SC:wght@400;500;600;900&display=swap',
    license: 'https://raw.githubusercontent.com/google/fonts/main/ofl/notosanssc/OFL.txt',
  },
}

async function download(url, options = {}) {
  const response = await fetch(url, options)
  if (!response.ok) throw new Error(`Download failed (${response.status}): ${url}`)
  return response
}

async function saveBinary(url, destination) {
  const response = await download(url)
  await writeFile(destination, Buffer.from(await response.arrayBuffer()))
}

async function saveText(url, destination) {
  const response = await download(url)
  const text = (await response.text()).replace(/[ \t]+$/gm, '')
  await writeFile(destination, text, 'utf8')
}

async function localizeGoogleFontCss({ cssUrl, family, slug, cssFile, variableWeightRange = '' }) {
  const response = await download(cssUrl, { headers: browserHeaders })
  let css = await response.text()
  const urls = [...new Set(css.match(/https:\/\/fonts\.gstatic\.com\/[^)]+/g) || [])]

  if (!urls.length) throw new Error(`No font files found in ${cssUrl}`)

  for (const [index, url] of urls.entries()) {
    const filename = `${slug}-${String(index).padStart(3, '0')}.woff2`
    await saveBinary(url, path.join(fontRoot, filename))
    css = css.replaceAll(url, `/static/fonts/${filename}`)
  }

  if (variableWeightRange) {
    const blocks = css.match(/@font-face\s*{[\s\S]*?}/g) || []
    const uniqueBlocks = new Map()
    for (const block of blocks) {
      const source = block.match(/src:\s*url\(([^)]+)\)/)?.[1]
      if (source && !uniqueBlocks.has(source)) {
        uniqueBlocks.set(source, block.replace(/font-weight:\s*\d+;/, `font-weight: ${variableWeightRange};`))
      }
    }
    css = [...uniqueBlocks.values()].join('\n\n')
  }

  css = css.replaceAll(`font-family: '${family}'`, `font-family: 'LINKX ${family}'`)
  const header = '/* Generated from the official font CSS. Font files are self-hosted for H5, Android and iOS. */\n'
  await writeFile(path.join(styleRoot, cssFile), `${header}${css.trim()}\n`, 'utf8')
  return urls.length
}

await mkdir(fontRoot, { recursive: true })
await mkdir(styleRoot, { recursive: true })

await Promise.all([
  saveBinary(sources.geist.font, path.join(fontRoot, 'geist-variable.woff2')),
  saveText(sources.geist.license, path.join(fontRoot, 'LICENSE-Geist.txt')),
  saveText(sources.chakra.license, path.join(fontRoot, 'LICENSE-Chakra-Petch.txt')),
  saveText(sources.noto.license, path.join(fontRoot, 'LICENSE-Noto-Sans-SC.txt')),
])

const [chakraFiles, notoFiles] = await Promise.all([
  localizeGoogleFontCss({
    cssUrl: sources.chakra.css,
    family: 'Chakra Petch',
    slug: 'chakra-petch',
    cssFile: 'chakra-petch.css',
  }),
  localizeGoogleFontCss({
    cssUrl: sources.noto.css,
    family: 'Noto Sans SC',
    slug: 'noto-sans-sc',
    cssFile: 'noto-sans-sc.css',
    variableWeightRange: '400 900',
  }),
])

console.log(`Product fonts synchronized: Geist + ${chakraFiles} Chakra Petch subsets + ${notoFiles} Noto Sans SC subsets`)
