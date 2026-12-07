//! TypeScript declarations from Zig types, by comptime reflection (ADR-0021). The output
//! describes exactly what `std.json.Stringify` emits for those types:
//!
//! - struct -> interface, fields in declaration order (void fields are refused: std.json
//!   writes them but cannot read them back)
//! - enum -> union of string literals
//! - union(enum) -> `{ tag: Payload } | ...`; a void payload is `{}`
//! - ?T -> `T | null` (null optional fields are emitted, so fields are never `?:`)
//! - []const u8 -> string; other slices and arrays -> `T[]`
//! - integers up to 53 bits -> number; wider integers and floats are refused
//! - a struct declaring `EnvelopeMessage` -> one object shape per message kind (see
//!   `server/src/envelope.zig`)
//!
//! Named Zig types keep their name, nested declarations joined (`Decision.Choice` becomes
//! `DecisionChoice`); anonymous types are named after their parent and field.

const std = @import("std");

pub const Root = struct {
    name: []const u8,
    type: type,
};

/// Hard limit: distinct types reachable from one file's roots.
const type_count_max = 256;
/// Hard limit: nesting of optionals and slices around one field type.
const wrapper_depth_max = 8;

const Registry = struct {
    names: [type_count_max][]const u8 = undefined,
    types: [type_count_max]type = undefined,
    count: usize = 0,
};

/// Declarations for `roots` and every type they reach, roots first.
pub fn generate(comptime roots: []const Root) []const u8 {
    comptime {
        @setEvalBranchQuota(200_000);
        var registry: Registry = .{};
        for (roots) |root| _ = register(&registry, root.type, root.name);
        var out: []const u8 = "";
        var index: usize = 0;
        // The registry grows while declarations are emitted; it is bounded by `type_count_max`.
        while (index < registry.count) : (index += 1) {
            out = out ++ declaration(&registry, registry.names[index], registry.types[index]);
        }
        return out;
    }
}

fn declaration(registry: *Registry, name: []const u8, T: type) []const u8 {
    if (@hasDecl(T, "EnvelopeMessage")) return envelopeDeclaration(registry, name, T);
    if (@hasDecl(T, "jsonStringify")) @compileError(name ++ ": custom JSON encoding not supported");
    return switch (@typeInfo(T)) {
        .@"struct" => structDeclaration(registry, name, T),
        .@"enum" => "export type " ++ name ++ " = " ++ enumLiterals(T) ++ ";\n\n",
        .@"union" => unionDeclaration(registry, name, T),
        else => @compileError(name ++ ": only structs, enums and tagged unions are declared"),
    };
}

fn structDeclaration(registry: *Registry, name: []const u8, T: type) []const u8 {
    const info = @typeInfo(T).@"struct";
    if (info.is_tuple) @compileError(name ++ ": tuples are not supported");
    var out: []const u8 = "export interface " ++ name ++ " {\n";
    for (info.field_names, info.field_types) |field_name, field_type| {
        if (field_type == void) @compileError(name ++ "." ++ field_name ++ ": void field");
        const expression = typeExpression(registry, field_type, name ++ pascalCase(field_name));
        out = out ++ "  " ++ propertyName(field_name) ++ ": " ++ expression ++ ";\n";
    }
    return out ++ "}\n\n";
}

fn unionDeclaration(registry: *Registry, name: []const u8, T: type) []const u8 {
    const info = @typeInfo(T).@"union";
    if (info.tag_type == null) @compileError(name ++ ": untagged unions cannot be encoded");
    var out: []const u8 = "export type " ++ name ++ " =\n";
    for (info.field_names, info.field_types) |field_name, field_type| {
        const payload = if (field_type == void)
            "Record<string, never>"
        else
            typeExpression(registry, field_type, name ++ pascalCase(field_name));
        out = out ++ "  | { " ++ propertyName(field_name) ++ ": " ++ payload ++ " }\n";
    }
    return out[0 .. out.len - 1] ++ ";\n\n";
}

fn envelopeDeclaration(registry: *Registry, name: []const u8, T: type) []const u8 {
    const Message = T.EnvelopeMessage;
    const info = @typeInfo(T).@"struct";
    var head: []const u8 = "";
    for (info.field_names, info.field_types) |field_name, field_type| {
        if (std.mem.eql(u8, field_name, "message")) continue;
        const expression = typeExpression(registry, field_type, name ++ pascalCase(field_name));
        head = head ++ propertyName(field_name) ++ ": " ++ expression ++ "; ";
    }
    const message_info = @typeInfo(Message).@"union";
    var out: []const u8 = "export type " ++ name ++ " =\n";
    for (message_info.field_names, message_info.field_types) |kind, payload_type| {
        const payload = typeExpression(registry, payload_type, name ++ pascalCase(kind));
        out = out ++ "  | { " ++ head ++ "type: \"" ++ kind ++ "\"; payload: " ++ payload ++ " }\n";
    }
    return out[0 .. out.len - 1] ++ ";\n\n";
}

const Wrapper = enum { optional, array };

/// The TypeScript expression for a field type. Named types are registered for declaration.
fn typeExpression(registry: *Registry, T: type, suggested_name: []const u8) []const u8 {
    var wrappers: [wrapper_depth_max]Wrapper = undefined;
    var wrapper_count: usize = 0;
    var inner = T;
    // Peel optionals and arrays outside in; bounded by `wrapper_depth_max`.
    while (unwrap(inner)) |unwrapped| {
        if (wrapper_count == wrapper_depth_max) @compileError(@typeName(T) ++ ": nested too deep");
        wrappers[wrapper_count] = unwrapped.wrapper;
        wrapper_count += 1;
        inner = unwrapped.child;
    }
    var out = baseExpression(registry, inner, suggested_name);
    var index = wrapper_count;
    while (index > 0) {
        index -= 1;
        out = switch (wrappers[index]) {
            .optional => out ++ " | null",
            .array => if (std.mem.indexOfScalar(u8, out, ' ') == null)
                out ++ "[]"
            else
                "(" ++ out ++ ")[]",
        };
    }
    return out;
}

const Unwrapped = struct { wrapper: Wrapper, child: type };

fn unwrap(T: type) ?Unwrapped {
    return switch (@typeInfo(T)) {
        .optional => |optional| .{ .wrapper = .optional, .child = optional.child },
        .pointer => |pointer| switch (pointer.size) {
            .slice => if (pointer.child == u8)
                null
            else
                .{ .wrapper = .array, .child = pointer.child },
            else => @compileError(@typeName(T) ++ ": only slices are encoded"),
        },
        .array => |array| if (array.child == u8)
            @compileError(@typeName(T) ++ ": [N]u8 is a string or an array depending on its bytes")
        else
            .{ .wrapper = .array, .child = array.child },
        else => null,
    };
}

fn baseExpression(registry: *Registry, T: type, suggested_name: []const u8) []const u8 {
    if (T == []const u8 or T == []u8) return "string";
    return switch (@typeInfo(T)) {
        .bool => "boolean",
        .int => |int| if (int.bits <= 53) "number" else @compileError(@typeName(T) ++
            ": wider than 53 bits, a JavaScript number cannot hold it"),
        .@"struct", .@"enum", .@"union" => register(registry, T, suggested_name),
        else => @compileError(@typeName(T) ++ ": not encodable"),
    };
}

/// Returns the TypeScript name of `T`, queueing it for declaration on first sight.
fn register(registry: *Registry, T: type, suggested_name: []const u8) []const u8 {
    for (registry.types[0..registry.count], registry.names[0..registry.count]) |known, name| {
        if (known == T) return name;
    }
    const name = declaredName(T) orelse suggested_name;
    for (registry.names[0..registry.count]) |known_name| {
        if (std.mem.eql(u8, known_name, name)) @compileError("two types are named " ++ name);
    }
    if (registry.count == type_count_max) @compileError("more than type_count_max types");
    registry.names[registry.count] = name;
    registry.types[registry.count] = T;
    registry.count += 1;
    return name;
}

/// `game_view.GameView` -> `GameView`, `decision.Decision.Choice` -> `DecisionChoice`.
/// Null for anonymous and generic types, which take a name from their context.
fn declaredName(T: type) ?[]const u8 {
    const full = @typeName(T);
    if (std.mem.indexOf(u8, full, "__") != null) return null;
    if (std.mem.indexOfScalar(u8, full, '(') != null) return null;
    var name: []const u8 = "";
    var segments = std.mem.splitScalar(u8, full, '.');
    while (segments.next()) |segment| {
        if (std.ascii.isUpper(segment[0])) name = name ++ segment;
    }
    return if (name.len == 0) null else name;
}

fn enumLiterals(T: type) []const u8 {
    const info = @typeInfo(T).@"enum";
    if (info.mode == .nonexhaustive) @compileError(@typeName(T) ++ ": non-exhaustive enum");
    var out: []const u8 = "";
    for (info.field_names, 0..) |field_name, index| {
        out = out ++ (if (index == 0) "" else " | ") ++ "\"" ++ field_name ++ "\"";
    }
    return out;
}

fn pascalCase(snake: []const u8) []const u8 {
    var out: []const u8 = "";
    var words = std.mem.splitScalar(u8, snake, '_');
    while (words.next()) |word| {
        if (word.len == 0) continue;
        out = out ++ [_]u8{std.ascii.toUpper(word[0])} ++ word[1..];
    }
    return out;
}

fn propertyName(name: []const u8) []const u8 {
    for (name, 0..) |char, index| {
        const valid = std.ascii.isAlphabetic(char) or char == '_' or
            (index > 0 and std.ascii.isDigit(char));
        if (!valid) return "\"" ++ name ++ "\"";
    }
    return name;
}

const Sample = struct {
    label: []const u8,
    count: u16,
    flag: bool,
    missing: ?u8 = null,
    points: []const Point,
    kind: Kind,
    actions: []const Action,

    const Point = struct { x: i32, y: i32 };
    const Kind = enum { small, large };
    const Action = union(enum) {
        wait,
        go: struct { to: Point },
    };
};

const sample: Sample = .{
    .label = "a",
    .count = 2,
    .flag = true,
    .points = &.{.{ .x = 1, .y = -1 }},
    .kind = .large,
    .actions = &.{ .wait, .{ .go = .{ .to = .{ .x = 3, .y = 4 } } } },
};

test "std.json emits the shapes the declarations assume" {
    const encoded = try std.json.Stringify.valueAlloc(std.testing.allocator, sample, .{});
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqualStrings(
        \\{"label":"a","count":2,"flag":true,"missing":null,"points":[{"x":1,"y":-1}],
    ++
        \\"kind":"large","actions":[{"wait":{}},{"go":{"to":{"x":3,"y":4}}}]}
    , encoded);
    const parsed = try std.json.parseFromSlice(Sample, std.testing.allocator, encoded, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(Sample.Kind.large, parsed.value.kind);
    try std.testing.expectEqual(@as(i32, 4), parsed.value.actions[1].go.to.y);
}

test "generate" {
    const expected =
        \\export interface Sample {
        \\  label: string;
        \\  count: number;
        \\  flag: boolean;
        \\  missing: number | null;
        \\  points: SamplePoint[];
        \\  kind: SampleKind;
        \\  actions: SampleAction[];
        \\}
        \\
        \\export interface SamplePoint {
        \\  x: number;
        \\  y: number;
        \\}
        \\
        \\export type SampleKind = "small" | "large";
        \\
        \\export type SampleAction =
        \\  | { wait: Record<string, never> }
        \\  | { go: SampleActionGo };
        \\
        \\export interface SampleActionGo {
        \\  to: SamplePoint;
        \\}
        \\
        \\
    ;
    const generated = comptime generate(&.{.{ .name = "Sample", .type = Sample }});
    try std.testing.expectEqualStrings(expected, generated);
}

test "typeExpression wraps optionals and arrays in order" {
    comptime var registry: Registry = .{};
    const nested = comptime typeExpression(&registry, ?[]const ?u8, "Unused");
    try std.testing.expectEqualStrings("(number | null)[] | null", nested);
    try std.testing.expectEqualStrings("\"2026.12.0\"", comptime propertyName("2026.12.0"));
}
