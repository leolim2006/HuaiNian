import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

export default defineConfig({
  plugins: [react()],
  server: {
    host: true,
    port: 5173,
    // Allow VS Code port forwarding / dev tunnel addresses.
    allowedHosts: true,
  },
  build: {
    chunkSizeWarningLimit: 4000,
  },
});
