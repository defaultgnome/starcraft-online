import { describe, expect, it } from "vitest";
import { isMapFileName } from "./files";
import type { MapFile } from "./schema";
import { parseMapZon } from "./zon-parse";
import { serializeMapZon } from "./zon-serialize";

function message(text: string): string {
  const result = parseMapZon(text);
  if (result.ok) throw new Error("expected a parse error");
  return result.error.message;
}

function parseOk(text: string) {
  const result = parseMapZon(text);
  if (!result.ok) throw new Error(result.error.message);
  return result.value;
}

const map = (name: string, width = "1"): string =>
  `.{ .name = ${name}, .width = ${width}, .height = 1, .terrain = .{} }`;

describe("lexer parity with Zig", () => {
  it("rejects stray underscores in numbers", () => {
    expect(message(map('"a"', "5_"))).toContain("_");
    expect(message(map('"a"', "1__0"))).toContain("_");
  });

  it("rejects raw control characters in strings", () => {
    expect(message(map('"a\tb"'))).toContain("control character");
    expect(message(map('"a\u0001b"'))).toContain("control character");
  });

  it("rejects //! but treats //// as a plain comment", () => {
    expect(message(`//! doc\n${map('"a"')}`)).toContain("//!");
    expect(parseOk(`//// plain\n${map('"a"')}`).comments.header).toEqual(["// plain"]);
  });

  it("skips a leading BOM", () => {
    expect(parseOk(`﻿${map('"a"')}`).map.name).toBe("a");
  });
});

describe("serializer guards", () => {
  const base: MapFile = { name: "n", width: 1, height: 1, art: null, terrain: [] };

  it("refuses non-integers, out-of-range numbers, line breaks and lone surrogates", () => {
    expect(() => serializeMapZon({ ...base, width: 1.5 })).toThrow(RangeError);
    expect(() => serializeMapZon({ ...base, width: 2 ** 31 })).toThrow(RangeError);
    expect(() => serializeMapZon(base, { header: ["a\nb"], terrain: [] })).toThrow(RangeError);
    expect(() => serializeMapZon({ ...base, name: "a\ud800" })).toThrow(RangeError);
  });
});

describe("isMapFileName", () => {
  it("rejects Windows device names and odd names", () => {
    for (const name of ["con", "nul", "com1", "lpt9", "", "A", "a.b", "../x"]) {
      expect(isMapFileName(name), name).toBe(false);
    }
    expect(isMapFileName("console")).toBe(true);
    expect(isMapFileName("dust_bowl")).toBe(true);
  });
});
