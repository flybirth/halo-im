import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'

export default defineConfig({
  base: '/admin-web/',
  plugins: [vue()],
  server: {
    port: 5180,
    proxy: { '/admin/api': 'http://127.0.0.1:5781' },
  },
  build: { outDir: 'dist', sourcemap: false },
})
