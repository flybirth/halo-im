import path from 'node:path'
import { fileURLToPath } from 'node:url'
import compilerSfc from '@vue/compiler-sfc'
import compilerDom from '@vue/compiler-dom'
import postcss from 'postcss'
import selectorParser from 'postcss-selector-parser'

const frontend = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..')
const nativeTags = new Set(['button', 'input', 'textarea', 'form', 'label', 'video', 'audio', 'canvas', 'progress'])

export function isDesktopSource(filename = '') {
  const relative = path.relative(frontend, String(filename).split('?')[0]).replaceAll('\\', '/')
  return relative === 'pages/desktop/index.vue' || relative.startsWith('desktop/')
}

// Uni intentionally maps HTML-named controls to mobile components. The new
// browser client needs actual DOM controls (FileList, form submit, focus, IME,
// native media events). Use Vue's DOM compiler only for the desktop subtree.
// Never rewrite tags to <component :is>: that loses native v-model semantics.
export function nativeTemplateOptions(options = {}) {
  return {
    ...options,
    ast: undefined,
    compiler: compilerDom,
    compilerOptions: {
      ...options.compilerOptions,
      isNativeTag: compilerDom.parserOptions.isNativeTag,
      isVoidTag: compilerDom.parserOptions.isVoidTag,
      isCustomElement: () => false,
      directiveTransforms: {},
      nodeTransforms: [(node) => {
        if (node.type !== 1 || !nativeTags.has(node.tag)) return
        node.props.push({ type: 6, name: 'data-pc-native', value: { type: 2, content: node.tag, loc: node.loc }, loc: node.loc })
      }],
    },
  }
}

// Uni's global PostCSS pass also rewrites `input` to `uni-input`. Attribute
// selectors keep desktop rules scoped and survive that mobile-only mapping.
export function nativeControlStyles(source) {
  const root = postcss.parse(source)
  root.walkRules(rule => {
    if (!rule.selector) return
    rule.selector = selectorParser(selectors => {
      selectors.walkTags(tag => {
        if (!nativeTags.has(tag.value)) return
        tag.replaceWith(selectorParser.attribute({ attribute: 'data-pc-native', operator: '=', value: tag.value, quoteMark: '"' }))
      })
    }).processSync(rule.selector)
  })
  return root.toString()
}

export function createDesktopCompiler(base = compilerSfc) {
  return {
    ...base,
    // Resolve at call time, preserving Uni's existing parse compatibility hook.
    parse: (...args) => base.parse(...args),
    compileScript(descriptor, options) {
      return base.compileScript(descriptor, isDesktopSource(descriptor.filename)
        ? { ...options, templateOptions: nativeTemplateOptions(options.templateOptions) }
        : options)
    },
    compileTemplate(options) {
      return base.compileTemplate(isDesktopSource(options.filename) ? nativeTemplateOptions(options) : options)
    },
    compileStyle(options) {
      return base.compileStyle(isDesktopSource(options.filename) ? { ...options, source: nativeControlStyles(options.source) } : options)
    },
    compileStyleAsync(options) {
      return base.compileStyleAsync(isDesktopSource(options.filename) ? { ...options, source: nativeControlStyles(options.source) } : options)
    },
  }
}

export function desktopStylesPlugin() {
  return {
    name: 'linkx-desktop-native-styles',
    enforce: 'pre',
    transform(code, id) {
      if (!isDesktopSource(id)) return null
      const [filename, query = ''] = id.split('?')
      if (filename.endsWith('.css') || (filename.endsWith('.vue') && /(?:^|&)type=style(?:&|$)/.test(query))) {
        return { code: nativeControlStyles(code), map: null }
      }
      if (!filename.endsWith('.vue') || query) return null
      // Vite may run its global CSS pass before compileStyleAsync. Protect the
      // original style blocks before the SFC is split into style requests.
      const { descriptor, errors } = compilerSfc.parse(code, { filename })
      if (errors.length) throw errors[0]
      let transformed = code
      for (const style of [...descriptor.styles].reverse()) {
        transformed = transformed.slice(0, style.loc.start.offset) + nativeControlStyles(style.content) + transformed.slice(style.loc.end.offset)
      }
      return { code: transformed, map: null }
    },
  }
}
