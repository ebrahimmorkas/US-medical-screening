import react from '@vitejs/plugin-react'
import { defineConfig, loadEnv } from 'vite'

// https://vite.dev/config/
export default defineConfig(({ mode }) => {
  // Read the backend's PORT from backend/.env so the proxy always matches it
  const backendEnv = loadEnv(mode, '../backend', '')
  const backendUrl = `http://localhost:${backendEnv.PORT || 5000}`

  return {
    plugins: [react()],
    server: {
      // Forward /api calls to the Express backend during development
      proxy: {
        '/api': backendUrl,
      },
    },
  }
})
