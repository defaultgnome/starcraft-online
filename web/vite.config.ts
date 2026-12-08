import solid from "@solidjs/vite-plugin";
import tailwind from "@tailwindcss/vite";
import { defineConfig } from "vitest/config";
import { mapFiles } from "./vite/map-files.ts";

// The server reads the same variable. `xfwd` hands it the browser's address, for rate limits.
const server_origin = `http://localhost:${process.env.SC_PORT ?? 8080}`;

const wasm_tests = "**/*.wasm.test.ts";

export default defineConfig({
  plugins: [solid(), tailwind(), mapFiles()],
  server: {
    // `engine/load.ts` imports `zig-out/bin/engine.wasm`, which `zig build` writes. `allow`
    // replaces the default, so keep ".". Never allow "..": it would serve dev.db.
    fs: { allow: [".", "../zig-out/bin/engine.wasm"] },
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
