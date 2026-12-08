# engine.wasm is a Vite asset read from zig-out

The web app imports `zig-out/bin/engine.wasm` with Vite's `?url` suffix (`web/src/engine/load.ts`). Vite serves it in dev and emits it, hashed, into `dist/assets`; the server already maps `.wasm`. Nothing is copied and nothing is committed: `zig build` runs before `pnpm build` in `scripts/check.sh` and CI, and `vite.config.ts` lets the dev server read only `../zig-out/bin/engine.wasm` (and nothing wider, so `dev.db` stays out of reach).

Pages load it lazily through `load.ts`, so the lobby and sign-in do not download it. Unit tests build the engine's typed calls over fakes, so the fast pre-commit run needs no wasm; the `*.wasm.test.ts` tests run the real file after `zig build`.

Rejected:

- **Committing the binary.** It goes stale against the Zig source and bloats history; a generated type file is small and checked, a wasm binary is neither.
- **A custom Vite plugin or copy step.** More moving parts for what `?url` already does.
