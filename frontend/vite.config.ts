import { defineConfig } from 'vitest/config';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  clearScreen: false,
  server: { port: 1420, strictPort: true, fs: { allow: ['.', '../resources/themes'] } },
  test: { environment: 'jsdom', setupFiles: ['./src/__tests__/setup.ts'] },
});
