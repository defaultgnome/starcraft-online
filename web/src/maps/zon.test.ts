import { describe, expect, it } from "vitest";
import seed_text from "../fixtures/map_seed.zon?raw";
import { mapFileName } from "./files";
import type { MapFile, ParsedMap } from "./schema";
import { map_file_bytes_max } from "./zon-lexer";
import { parseMapZon } from "./zon-parse";
import { serializeMapZon } from "./zon-serialize";

function parseOk(text: string): ParsedMap {
  const result = parseMapZon(text);
  if (!result.ok)
    throw new Error(`${result.error.line}:${result.error.column} ${result.error.message}`);
  return result.value;
}

function parseError(text: string) {
  const result = parseMapZon(text);
  if (result.ok) throw new Error("expected a parse error");
  return result.error;
}

const piece = {
  footprint: [
    { x: -100, y: -200 },
    { x: 300, y: -200 },
    { x: 300, y: 400 },
  ],
  size: 255,
  kind: "ramp" as const,
  on: 0,
  access_points: [{ a: { x: -100, y: -200 }, b: { x: 300, y: -200 } }],
  group: 7,
  art: 'quo"te \\ back é 日本 \n tab\t \u0001',
};

const full: MapFile = {
  name: 'Dust "Bowl"',
  width: 5400,
  height: 3600,
  art: "dust_bowl.png",
  terrain: [{ ...piece, on: null, group: null, art: null, access_points: [], kind: "wall" }, piece],
};

describe("seed golden", () => {
  it("serializes the parsed seed to identical bytes", () => {
    const parsed = parseOk(seed_text);
    expect(serializeMapZon(parsed.map, parsed.comments)).toBe(seed_text);
    expect(parsed.map.terrain).toHaveLength(3);
    expect(parsed.map.terrain[2]?.on).toBe(1);
    expect(parsed.dropped_comment_count).toBe(0);
  });
});

describe("round trip", () => {
  it("keeps every optional field, negatives and awkward strings", () => {
    expect(parseOk(serializeMapZon(full)).map).toEqual(full);
  });

  it("writes the background art after the size, and only when set", () => {
    expect(serializeMapZon(full)).toContain('    .height = 3600,\n    .art = "dust_bowl.png",\n');
    expect(serializeMapZon({ ...full, art: null })).not.toContain("\n    .art");
  });

  it("keeps an empty terrain list", () => {
    const empty: MapFile = { name: "E", width: 1, height: 2, art: null, terrain: [] };
    const text = serializeMapZon(empty);
    expect(text).toContain(".terrain = .{},");
    expect(parseOk(text).map).toEqual(empty);
  });

  it("writes -0 as 0", () => {
    const map: MapFile = { ...full, terrain: [{ ...piece, footprint: [{ x: -0, y: 0 }] }] };
    expect(serializeMapZon(map)).not.toContain("-0");
  });

  it("refuses to write a line wider than 100 columns", () => {
    expect(() => serializeMapZon({ ...full, name: "x".repeat(120) })).toThrow(RangeError);
  });

  const files = import.meta.glob("../../../data/maps/*.zon", {
    query: "?raw",
    import: "default",
    eager: true,
  }) as Record<string, string>;

  it("round-trips every shipped map", () => {
    expect(Object.keys(files).length).toBeGreaterThan(0);
    for (const [file, text] of Object.entries(files)) {
      const first = parseOk(text);
      expect(parseOk(serializeMapZon(first.map, first.comments)).map, file).toEqual(first.map);
    }
  });
});

describe("comments", () => {
  const text = `// header one
//
// header two
.{ // eol one
    .name = "C", // eol two
    .width = 10,
    .height = 10,
    .terrain = .{
        // above first
        //   indented
        .{
            // nested
            .footprint = .{ .{ .x = 0, .y = 0 } },
            .size = 1,
            .kind = .wall,
        },
        .{ .footprint = .{}, .size = 1, .kind = .grass }, // after second
        // above third
        .{ .footprint = .{}, .size = 1, .kind = .grass },
        // before the closing brace
    },
}
// after everything
`;

  it("keeps header and piece comments and counts the rest", () => {
    const parsed = parseOk(text);
    expect(parsed.comments.header).toEqual(["header one", "", "header two"]);
    expect(parsed.comments.terrain).toEqual([["above first", "  indented"], [], ["above third"]]);
    expect(parsed.dropped_comment_count).toBe(6);
  });

  it("writes kept comments back", () => {
    const parsed = parseOk(text);
    const again = serializeMapZon(parsed.map, parsed.comments);
    expect(again.startsWith("// header one\n//\n// header two\n.{\n")).toBe(true);
    expect(again).toContain("        // above first\n        //   indented\n        .{\n");
    expect(parseOk(again).comments).toEqual(parsed.comments);
  });
});

describe("errors", () => {
  const head = '.{ .name = "a", .width = 1, .height = 1, .terrain = .{';
  const wrap = (item: string): string => `${head} ${item} } }`;
  const ok_item = ".footprint = .{}, .size = 1, .kind = .wall";

  it("accepts CRLF and free field order", () => {
    const lines = [".{", "    .terrain = .{},", "    .height = 2,", "    .width = 1,"];
    const text = `${[...lines, '    .name = "n",', "}"].join("\r\n")}\r\n`;
    expect(parseOk(text).map).toEqual({ name: "n", width: 1, height: 2, art: null, terrain: [] });
  });

  it("names the unknown field with its position", () => {
    const error = parseError(`.{\n    .nom = "a",\n}`);
    expect(error).toMatchObject({ line: 2, column: 5 });
    expect(error.message).toContain("unknown field .nom");
  });

  it("rejects a duplicate field", () => {
    expect(parseError(wrap(`.{ ${ok_item}, .size = 2 },`)).message).toContain(
      "duplicate field .size",
    );
  });

  it("rejects a missing kind and missing map fields", () => {
    expect(parseError(wrap(".{ .footprint = .{}, .size = 1 },")).message).toContain(
      "missing field .kind",
    );
    expect(parseError(".{}").message).toContain("missing field .name");
  });

  it("rejects a bad enum value", () => {
    expect(parseError(wrap(".{ .footprint = .{}, .size = 1, .kind = .lava },")).message).toContain(
      "expected one of",
    );
  });

  it("rejects size 256 and out-of-range ids", () => {
    expect(
      parseError(wrap(".{ .footprint = .{}, .size = 256, .kind = .wall },")).message,
    ).toContain("out of range");
    expect(parseError(wrap(`.{ ${ok_item}, .on = 65536 },`)).message).toContain("out of range");
    expect(parseError(wrap(`.{ ${ok_item}, .group = -1 },`)).message).toContain("out of range");
  });

  it("accepts null optionals and rejects x beyond i32", () => {
    expect(
      parseOk(wrap(`.{ ${ok_item}, .on = null, .group = null, .art = null },`)).map.terrain,
    ).toHaveLength(1);
    expect(
      parseError(
        wrap(".{ .footprint = .{ .{ .x = 2147483648, .y = 0 } }, .size = 1, .kind = .wall },"),
      ).message,
    ).toContain("out of range");
  });

  it("rejects hex and float numbers", () => {
    expect(parseError('.{ .name = "a", .width = 0x10, }').message).toContain("hex");
    expect(parseError('.{ .name = "a", .width = 1.5, }').message).toContain("floating point");
  });

  it("accepts digit separators", () => {
    expect(parseOk(`.{ .name = "a", .width = 1_000, .height = 1, .terrain = .{} }`).map.width).toBe(
      1000,
    );
  });

  it("rejects an unterminated string and unknown escapes", () => {
    expect(parseError('.{ .name = "abc\n}').message).toContain("unterminated string");
    expect(parseError('.{ .name = "a\\q" }').message).toContain('unknown escape "\\q"');
  });

  it("rejects doc comments and multiline strings", () => {
    expect(parseError("/// doc\n.{}").message).toContain("doc comments");
    expect(parseError(".{ .name = \\\\text }").message).toContain("multiline");
  });

  it("rejects input over the size limit", () => {
    const error = parseError(" ".repeat(map_file_bytes_max + 1));
    expect(error.message).toContain("1 MiB");
  });

  it("rejects trailing junk and a missing equals", () => {
    expect(parseError(`${wrap(`.{ ${ok_item} },`)} .{}`).message).toContain("expected end of file");
    expect(parseError('.{ .name "a" }').message).toContain('expected "=" after .name');
  });
});

describe("mapFileName", () => {
  it("folds a display name to a file name", () => {
    expect(mapFileName("Dust Bowl")).toBe("dust_bowl");
    expect(mapFileName("  Café -- 2! ")).toBe("cafe_2");
    expect(mapFileName("???")).toBe("");
  });
});
