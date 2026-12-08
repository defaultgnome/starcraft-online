import solid from "@solidjs/vite-plugin";
import tailwind from "@tailwindcss/vite";
import { defineConfig } from "vitest/config";

// The server reads the same variable. `xfwd` hands it the browser's address, for rate limits.
declare const process: { env: Record<string, string | undefined> };
const server_origin = `http://localhost:${process.env.SC_PORT ?? 8080}`;

const wasm_tests = "**/*.wasm.test.ts";

export default defineConfig({
  plugins: [solid(), tailwind()],
  server: {
    // `engine/load.ts` imports `zig-out/bin/engine.wasm`, which `zig build` writes.
    fs: { allow: [".", "../zig-out/bin"] },
    proxy: {
      "/api": { target: server_origin, xfwd: true },
      "/ws": { target: server_origin, ws: true, xfwd: true },
    },
  },
  test: {
    projects: [
      // `unit` needs no `zig build`; `wasm` runs the real engine.wasm.
      { extends: true, test: { name: "unit", exclude: ["**/node_modules/**", wasm_tests] } },
      { extends: true, test: { name: "wasm", include: [wasm_tests] } },
    ],
  },
});
