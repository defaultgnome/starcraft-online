# Zig pinned to 0.17.1; upgrades are gated

`.minimum_zig_version = "0.17.1"` in `build.zig.zon`, and CI installs the same version. No dev builds, no version manager. Zig is pre-1.0, so std, ZON and even the PRNG can change under us. Upgrades go on their own branch, only once `http.zig` and `websocket.zig` support the new version, and merge only when the dice golden test, both replay corpus checks, ZON parsing and all scenario tests pass. Never in the week a unit drop ships.
