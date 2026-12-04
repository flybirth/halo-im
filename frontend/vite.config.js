import { defineConfig, loadEnv } from 'vite'
import path from 'path'
import uni from '@dcloudio/vite-plugin-uni'
import { createDesktopCompiler, desktopStylesPlugin } from './desktop/build/native-controls.mjs'

export default defineConfig(({ mode }) => {
  const env = loadEnv(mode, __dirname, '')
  const serverOrigin = String(env.VITE_SERVER_ORIGIN || '').trim()
  const browserClient = !process.env.UNI_PLATFORM || process.env.UNI_PLATFORM === 'h5'

  return {
    resolve: {
      alias: {
        '@': path.resolve(__dirname),
        // OpenIM 3.8.3-hotfix.0 still imports the generated protocol module
        // by its pre-bundle path. The published protocol package now exposes
        // the same generated symbols from its root entry instead.
        '@openim/protocol/lib/pb/sdkws/sdkws': path.resolve(__dirname, 'shims/openimSdkws.js'),
      },
    },
    server: {
      host: '0.0.0.0',
      port: 5173,
      watch: {
        ignored: ['**/flutter/build/**', '**/flutter/.dart_tool/**', '**/flutter/android/.gradle/**'],
      },
      proxy: serverOrigin ? {
        '^/(front|uploads|openim)(/|$)': { target: serverOrigin, changeOrigin: true, secure: true },
        '/realtime/ws': { target: serverOrigin, ws: true },
        '^/(msg|auth|user|group|friend|conversation|third|manager|jssdk|object)(/|$)': { target: serverOrigin, changeOrigin: true, secure: true },
      } : {},
    },
    plugins: [
      ...(browserClient ? [desktopStylesPlugin()] : []),
      uni(browserClient ? { vueOptions: { compiler: createDesktopCompiler() } } : {}),
    ],
    esbuild: {
      drop: mode === 'production' ? ['console', 'debugger'] : [],
    },
  }
})
