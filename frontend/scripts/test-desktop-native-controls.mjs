import assert from 'node:assert/strict'
import { fileURLToPath } from 'node:url'
import { readdirSync, readFileSync } from 'node:fs'
import path from 'node:path'
import compilerSfc from '@vue/compiler-sfc'
import { createRequire } from 'node:module'
import { createDesktopCompiler, isDesktopSource, nativeControlStyles, desktopStylesPlugin } from '../desktop/build/native-controls.mjs'

const require = createRequire(import.meta.url)
const { transformH5BuiltInComponents } = require('@dcloudio/uni-cli-shared')
const { isH5NativeTag, isH5CustomElement } = require('@dcloudio/uni-shared')
const frontend = fileURLToPath(new URL('../', import.meta.url))
const compiler = createDesktopCompiler()
const filename = path.join(frontend, 'desktop/components/Fixture.vue')
const mobileOptions = { isNativeTag: isH5NativeTag, isCustomElement: isH5CustomElement, nodeTransforms: [transformH5BuiltInComponents] }
const source = '<form @submit.prevent="submit"><label for="file">文件</label><input id="file" type="file" @change="change" /><input v-model="text" /><textarea v-model="text" /><button type="submit">发送</button><audio controls /><video controls /></form>'
let checks = 0
function test(name, fn) { fn(); checks++; console.log(`PASS ${name}`) }

test('desktop template compiles to native form, file, v-model and media controls under Uni options', () => {
  const result = compiler.compileTemplate({ source, filename, id: 'native-fixture', compilerOptions: mobileOptions })
  assert.deepEqual(result.errors, [])
  assert.doesNotMatch(result.code, /resolveComponent\("(?:v-uni-|uni-)?(?:input|button|form|audio|video|textarea)/)
  assert.match(result.code, /vModelText/)
  assert.match(result.code, /"data-pc-native": "input"/)
  assert.match(result.code, /createElement\w*\("form"/)
  assert.match(result.code, /onChange/)
})
test('production inline script templates keep native controls and reactive v-model', () => {
  const sfc = compiler.parse(`<template>${source}</template><script setup>import { ref } from 'vue'; const text = ref(''); function submit() {} function change() {}</script>`, { filename }).descriptor
  const result = compiler.compileScript(sfc, { id: 'inline', inlineTemplate: true, templateOptions: { compilerOptions: mobileOptions } })
  assert.match(result.content, /vModelText/)
  assert.doesNotMatch(result.content, /resolveComponent\("v-uni-/)
  assert.match(result.content, /"data-pc-native": "button"/)
})
test('existing mobile pages retain Uni component compilation unchanged', () => {
  const options = { source, filename: path.join(frontend, 'pages/login/index.vue'), id: 'old-page', compilerOptions: mobileOptions }
  assert.deepEqual(compiler.compileTemplate(options), compilerSfc.compileTemplate(options))
  assert.equal(isDesktopSource(path.join(frontend, '../unrelated/desktop/foo.vue')), false)
  assert.equal(isDesktopSource(path.join(frontend, 'pages/desktop/index.vue')), true)
})
test('native CSS survives Uni without changing animation selectors or attribute strings', () => {
  const css = 'input, button:hover, .form textarea::placeholder { color: red } [title="input"] { color: blue } @keyframes x { from { opacity: 0 } to { opacity: 1 } }'
  const result = nativeControlStyles(css)
  assert.match(result, /\[data-pc-native=(?:")?input/)
  assert.match(result, /\[data-pc-native=(?:")?button(?:")?\]:hover/)
  assert.match(result, /\[title="input"\]/)
  assert.match(result, /from \{ opacity: 0 \}/)
  assert.equal(desktopStylesPlugin().transform(css, path.join(frontend, 'pages/login/login.css')), null)
  const sfc = `<template><input /></template><script setup>const text = 'input'</script><style scoped>input { width: 100% }</style>`
  const protectedSfc = desktopStylesPlugin().transform(sfc, filename).code
  assert.match(protectedSfc, /<template><input \/><\/template>/)
  assert.match(protectedSfc, /const text = 'input'/)
  assert.match(protectedSfc, /\[data-pc-native=(?:")?input/)
  assert.equal(desktopStylesPlugin().transform(sfc, path.join(frontend, 'pages/login/index.vue')), null)
})
test('all desktop components compile in production inline mode with the scoped compiler', () => {
  for (const file of ['pages/desktop/index.vue', ...readdirSync(path.join(frontend, 'desktop/components')).filter(name => name.endsWith('.vue')).map(name => `desktop/components/${name}`)]) {
    const name = path.join(frontend, file)
    const { descriptor, errors } = compiler.parse(readFileSync(name, 'utf8'), { filename: name })
    assert.deepEqual(errors, [])
    const result = compiler.compileScript(descriptor, { id: name, inlineTemplate: true, templateOptions: { compilerOptions: mobileOptions } })
    assert.doesNotMatch(result.content, /resolveComponent\("v-uni-/, file)
    for (const style of descriptor.styles) assert.deepEqual(compiler.compileStyle({ source: style.content, filename: name, id: name }).errors, [], file)
  }
})
console.log(`Desktop native controls: ${checks} groups passed.`)
