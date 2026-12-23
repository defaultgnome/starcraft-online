//! One build for the whole repo: engine library, server binary, `engine.wasm`, and the
//! generated TypeScript types and content JSON for `web/`.
//!
//! - `zig build`: everything into `zig-out/` (generated files under `zig-out/gen/`).
//!   `engine.wasm` is ReleaseSmall unless `-Doptimize` or `--release` says otherwise.
//! - `zig build test`: data, engine, server and generator tests.
//! - `zig build fuzz`: random games for `-Dseconds=N` (60), or one with `-Dseed=N`;
//!   `-Drecord=N` stores game N in the replay corpus.
//! - `zig build gen`: writes the generated files into the source tree.
//! - `zig build run`: runs the server.

const std = @import("std");
const RulesVersion = @import("engine/src/rules_version.zig").RulesVersion;

const data_json_path = "web/public/data/data-" ++ RulesVersion.current.label() ++ ".json";

const Modules = struct {
    data: *std.Build.Module,
    engine: *std.Build.Module,
    envelope: *std.Build.Module,
    api: *std.Build.Module,
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const modules = addModules(b, target, optimize);

    const engine_lib = b.addLibrary(.{ .name = "engine", .root_module = modules.engine });
    b.installArtifact(engine_lib);

    const server = b.addExecutable(.{
        .name = "server",
        .root_module = b.createModule(.{
            .root_source_file = b.path("server/src/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "data", .module = modules.data },
                .{ .name = "engine", .module = modules.engine },
                .{ .name = "envelope", .module = modules.envelope },
                .{ .name = "api", .module = modules.api },
            },
        }),
    });
    addServerDependencies(b, server.root_module, target, optimize);
    // A stored game the room's tests replay. It is seed_2 because the room refuses `timeout`
    // commands and one room test needs a card draft: the game must have a draft and no timeouts.
    server.root_module.addAnonymousImport("replay_seed_2", .{
        .root_source_file = b.path("engine/tests/replays/v2026_12/seed_2.json"),
    });
    b.installArtifact(server);
    // The browser downloads the wasm, so size wins: ReleaseSmall is a third smaller gzipped than
    // ReleaseFast (#49). The queries the web calls today stay under 0.1 ms; the movement queries
    // it does not call yet take 0.4 to 4.6 ms, 1.3x to 3.1x as long as in ReleaseFast. Only
    // asking gets Debug.
    const asked = b.user_input_options.contains("optimize") or b.graph.release_mode != .off;
    b.installArtifact(addWasm(b, if (asked) optimize else .ReleaseSmall));

    const run_server = b.addRunArtifact(server);
    run_server.addPassthruArgs();
    // The web dev server imports engine.wasm from zig-out, so running installs it first.
    run_server.step.dependOn(b.getInstallStep());
    // `zig build run` is the developer's start: emailed links go to the log (SC_DEV=1) unless the
    // environment already says otherwise.
    if (b.graph.environ_map.get("SC_DEV") == null) run_server.setEnvironmentVariable("SC_DEV", "1");
    b.step("run", "Run the server").dependOn(&run_server.step);

    addGen(b);

    const test_step = b.step("test", "Run data, engine, server and generator tests");
    const gen_module = genModule(b, modules, target, optimize);
    const tested = [_]*std.Build.Module{
        modules.data,
        modules.engine,
        modules.envelope,
        modules.api,
        server.root_module,
        gen_module,
        engineTestsModule(b, modules, "root.zig", target, optimize),
    };
    for (tested) |module| {
        const tests = b.addTest(.{ .root_module = module });
        test_step.dependOn(&b.addRunArtifact(tests).step);
    }
    addFuzz(b, target, test_step);
}

/// The random games run in ReleaseSafe whatever `-Doptimize` says: asserts stay on, and Debug
/// would make the 20 games of `zig build test` take minutes.
fn addFuzz(b: *std.Build, target: std.Build.ResolvedTarget, test_step: *std.Build.Step) void {
    const modules = addModules(b, target, .ReleaseSafe);
    const tests = b.addTest(.{
        .root_module = engineTestsModule(b, modules, "fuzz_root.zig", target, .ReleaseSafe),
    });
    const run_tests = b.addRunArtifact(tests);
    // The replay corpus is listed and read as the tests run, so a cached pass would miss new files.
    run_tests.setCwd(b.path("."));
    run_tests.has_side_effects = true;
    test_step.dependOn(&run_tests.step);

    const fuzzer = b.addExecutable(.{
        .name = "fuzz",
        .root_module = engineTestsModule(b, modules, "fuzz_main.zig", target, .ReleaseSafe),
    });
    const run = b.addRunArtifact(fuzzer);
    const fuzz_step = b.step("fuzz", "Play random games");
    if (b.option(u64, "record", "fuzz: store this game in the replay corpus")) |game| {
        run.addArgs(&.{ "record", b.fmt("{d}", .{game}) });
        const name = b.fmt("seed_{d}.json", .{game});
        const update = b.addUpdateSourceFiles();
        const stored = run.captureStdOut(.{ .basename = name });
        update.addCopyFileToSource(stored, b.fmt("engine/tests/replays/{t}/{s}", .{
            RulesVersion.current,
            name,
        }));
        fuzz_step.dependOn(&update.step);
        return;
    }
    const seed = b.option(u64, "seed", "fuzz: play this game alone");
    const seconds = b.option(u64, "seconds", "fuzz: how long to play") orelse 60;
    run.addArg(if (seed != null) "seed" else "seconds");
    run.addArg(b.fmt("{d}", .{seed orelse seconds}));
    run.has_side_effects = true;
    fuzz_step.dependOn(&run.step);
}

/// One module set per target: the build target, wasm32 and the gen host.
fn addModules(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) Modules {
    const data = b.createModule(.{
        .root_source_file = b.path("data/data.zig"),
        .target = target,
        .optimize = optimize,
    });
    const engine = b.createModule(.{
        .root_source_file = b.path("engine/src/root.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "data", .module = data }},
    });
    engine.addAnonymousImport("game_view_fixture", .{
        .root_source_file = b.path("web/src/fixtures/game_view.json"),
    });
    const envelope = b.createModule(.{
        .root_source_file = b.path("server/src/envelope.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "engine", .module = engine }},
    });
    const api = b.createModule(.{
        .root_source_file = b.path("server/src/api.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "data", .module = data },
            .{ .name = "envelope", .module = envelope },
        },
    });
    return .{ .data = data, .engine = engine, .envelope = envelope, .api = api };
}

/// HTTP, SQLite and the migrations: the server only, never wasm or the generator.
fn addServerDependencies(
    b: *std.Build,
    server: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) void {
    const httpz = b.dependency("httpz", .{ .target = target, .optimize = optimize });
    server.addImport("httpz", httpz.module("httpz"));

    // The official amalgamation (ADR-0027).
    const sqlite = b.dependency("sqlite", .{});
    const sqlite_c = b.addTranslateC(.{
        .root_source_file = sqlite.path("sqlite3.h"),
        .target = target,
        .optimize = optimize,
    });
    server.addImport("sqlite_c", sqlite_c.createModule());
    server.addCSourceFile(.{ .file = sqlite.path("sqlite3.c"), .flags = &.{
        "-DSQLITE_DQS=0",
        "-DSQLITE_THREADSAFE=1",
        "-DSQLITE_OMIT_LOAD_EXTENSION",
        "-DSQLITE_DEFAULT_FOREIGN_KEYS=1",
    } });
    server.addIncludePath(sqlite.path(""));

    server.addAnonymousImport("migrations", .{
        .root_source_file = b.path("migrations/migrations.zig"),
    });
}

fn addWasm(b: *std.Build, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const wasm_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
    const modules = addModules(b, wasm_target, optimize);
    const wasm = b.addExecutable(.{
        .name = "engine",
        .root_module = b.createModule(.{
            .root_source_file = b.path("engine/src/wasm.zig"),
            .target = wasm_target,
            .optimize = optimize,
            // Debug info is most of the file and the browser cannot use it.
            .strip = optimize != .debug,
            .imports = &.{.{ .name = "engine", .module = modules.engine }},
        }),
    });
    wasm.entry = .disabled;
    wasm.rdynamic = true;
    return wasm;
}

fn genModule(
    b: *std.Build,
    modules: Modules,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("tools/gen/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "data", .module = modules.data },
            .{ .name = "engine", .module = modules.engine },
            .{ .name = "envelope", .module = modules.envelope },
            .{ .name = "api", .module = modules.api },
        },
    });
}

/// Tests that reach the engine only through its public interface.
fn engineTestsModule(
    b: *std.Build,
    modules: Modules,
    root: []const u8,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.OptimizeMode,
) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path(b.fmt("engine/tests/{s}", .{root})),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "data", .module = modules.data },
            .{ .name = "engine", .module = modules.engine },
        },
    });
}

/// The generator always runs on the build host, whatever `-Dtarget` says.
fn addGen(b: *std.Build) void {
    const host = b.graph.host;
    const gen = b.addExecutable(.{
        .name = "gen",
        .root_module = genModule(b, addModules(b, host, .Debug), host, .Debug),
    });
    const outputs = [_]struct { arg: []const u8, path: []const u8 }{
        .{ .arg = "engine", .path = "web/src/gen/engine.d.ts" },
        .{ .arg = "data", .path = "web/src/gen/data.d.ts" },
        .{ .arg = "api", .path = "web/src/gen/api.d.ts" },
        .{ .arg = "versions", .path = "web/src/gen/versions.ts" },
        .{ .arg = "limits", .path = "web/src/gen/limits.ts" },
        .{ .arg = "json", .path = data_json_path },
    };
    const update = b.addUpdateSourceFiles();
    for (outputs) |output| {
        const run = b.addRunArtifact(gen);
        run.addArg(output.arg);
        const generated = run.captureStdOut(.{ .basename = std.fs.path.basename(output.path) });
        update.addCopyFileToSource(generated, output.path);
        const install_path = b.fmt("gen/{s}", .{std.fs.path.basename(output.path)});
        const install = b.addInstallFileWithDir(generated, .prefix, install_path);
        b.getInstallStep().dependOn(&install.step);
    }
    // One label per line: scripts/check.sh reads which data-<label>.json files may exist.
    var labels: []const u8 = "";
    for (std.enums.values(RulesVersion)) |version| {
        labels = b.fmt("{s}{s}\n", .{ labels, version.label() });
    }
    const versions_file = b.addWriteFiles().add("versions.txt", labels);
    const install_versions = b.addInstallFileWithDir(versions_file, .prefix, "gen/versions.txt");
    b.getInstallStep().dependOn(&install_versions.step);
    b.step("gen", "Write generated TypeScript and content JSON into web/").dependOn(&update.step);
}
