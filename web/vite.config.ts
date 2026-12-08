import { defineConfig } from "vite";
import solid from "@solidjs/vite-plugin";
import tailwind from "@tailwindcss/vite";

// The server reads the same variable. `xfwd` hands it the browser's address, for rate limits.
declare const process: { env: Record<string, string | undefined> };
const server_origin = `http://localhost:${process.env.SC_PORT ?? 8080}`;

export default defineConfig({
  plugins: [solid(), tailwind()],
  server: {
    // `allow` replaces the default, so keep ".". Never allow "..": it would serve dev.db.
    fs: { allow: [".", "../zig-out/bin/engine.wasm"] },
    proxy: {
      "/api": { target: server_origin, xfwd: true },
      "/ws": { target: server_origin, ws: true, xfwd: true },
    },
  },
});
