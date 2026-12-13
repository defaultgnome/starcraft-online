import { readFileSync } from "node:fs";
import solid from "@solidjs/vite-plugin";
import tailwind from "@tailwindcss/vite";
import { defineConfig } from "vitest/config";
import { mapFiles } from "./vite/map-files.ts";

// The server reads the same variable. `xfwd` hands it the browser's address, for rate limits.
const server_origin = `http://localhost:${process.env.SC_PORT ?? 8080}`;

// release-please bumps `.version` in build.zig.zon; that file is the one source of truth.
const app_version = /\.version = "([^"]+)"/.exec(
  readFileSync(new URL("../build.zig.zon", import.meta.url), "utf8"),
)?.[1];
if (!app_version) throw new Error("no .version in build.zig.zon");

const wasm_tests = "**/*.wasm.test.ts";

export default defineConfig({
  define: { __APP_VERSION__: JSON.stringify(app_version) },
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
      {
        extends: true,
        test: {
          name: "unit",
          exclude: ["**/node_modules/**", wasm_tests],
          // board-palette.test.ts reads the theme's tokens; unprocessed CSS imports are empty.
          css: { include: [/theme\.css/] },
        },
      },
      { extends: true, test: { name: "wasm", include: [wasm_tests] } },
    ],
  },
});
