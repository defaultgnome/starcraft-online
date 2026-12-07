import { defineConfig } from "vite";
import solid from "@solidjs/vite-plugin";
import tailwind from "@tailwindcss/vite";

// Port 8080 is a placeholder until the server's real port is decided.
const server_origin = "http://localhost:8080";

export default defineConfig({
  plugins: [solid(), tailwind()],
  server: {
    proxy: {
      "/api": server_origin,
      "/ws": { target: server_origin, ws: true },
    },
  },
});
