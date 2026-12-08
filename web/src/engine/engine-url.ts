// `zig build` writes it; Vite serves it in dev and emits it hashed into dist.
import url from "../../../zig-out/bin/engine.wasm?url";

export const engine_wasm_url = url;
