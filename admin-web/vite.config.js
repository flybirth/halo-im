import path from 'node:path'
import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'

export default defineConfig({
  base: '/admin-web/',
  plugins: [vue()],
  resolve: {
    alias: {
      '/static/images/linkx-mark-vector.svg': path.resolve(
        __dirname,
        'public/static/images/linkx-mark-vector.svg',
      ),
    },
  },
  server: {
    port: 5180,
    proxy: {
      '/admin/api': {
        target: process.env.ADMIN_API_ORIGIN || 'http://127.0.0.1:5781',
        changeOrigin: true,
        secure: true,
      },
    },
  },
  build: { outDir: 'dist', sourcemap: false },
})
