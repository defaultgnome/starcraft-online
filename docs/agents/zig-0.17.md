# Zig 0.17.1 gotchas

Std changes that older Zig knowledge gets wrong. Check the installed std source (`zig env` → `lib_dir`)
before guessing an API.

## Language and builtins

- `**` array repeat is gone. Use `@splat`: `const ids: [n]u8 = @splat('x');`.
- `zig fmt` rewrites `@intFromEnum` to `@backingInt`.
- `std.builtin` is an alias of `std.lang`.
- `std.builtin.Type` struct / enum / union info holds parallel arrays `field_names`, `field_types`,
  `field_attrs` instead of `.fields`. Read a default with `field_attrs[i].defaultValue(T)`.

## `main` and I/O

- `main` takes `std.process.Init`: `init.io`, args via `init.minimal.args.toSlice(arena)`.
- stdout: `std.Io.File.Writer.init(.stdout(), io, &buffer)`.

## `std.json`

- Encode with `std.json.Stringify.valueAlloc` or `Stringify.value(v, options, *std.Io.Writer)`.
  A custom `jsonStringify` takes `*std.json.Stringify`.
- A `[]const u8` that is valid UTF-8 is written as a JSON **string**, even small numbers: dice faces
  1–6 became `"\u0001…"`. Use `[]const u4` (or any non-`u8` int) for byte-sized numbers.
- A struct with a `void` field stringifies but does not parse back. Void union payloads are fine
  (`{ "pass": {} }`). The TS generator refuses void struct fields.
- Tagged unions encode as a one-key object `{ "move": { … } }`. Null optionals are always written,
  so generated TS uses `T | null`, never `?:`.
- JS numbers lose precision above 2^53: wire integers are `u32` or smaller. The generator refuses
  anything wider than 53 bits.

## Build system

- `build.zig.zon` needs a real `.fingerprint`; `zig build` prints the value to use.
- `@embedFile` outside the module's directory: add the file with `addAnonymousImport(name, …)` and
  embed it by that name (how `web/src/fixtures/game_view.json` reaches the engine tests).
- `build.zig` can `@import` a plain source file such as `engine/src/rules_version.zig`.
- wasm32-freestanding library: `entry = .disabled` plus `rdynamic = true` (also exports
  `__stack_pointer`).
- Create each module set once per target and reuse it; separate `addModule` graphs run the same
  tests twice.
