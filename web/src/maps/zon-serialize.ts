// Writes a map in the canonical layout of `data/maps/hollowmere_divide.zon`: 4-space indent, a
// trailing comma on every entry, one point per line, optional fields only when set.
import type { MapComments, MapFile, MapTerrain, Point, Segment } from "./schema.ts";

/** Hard limit: `scripts/check.sh` rejects wider lines in `.zon` files. */
const line_columns_max = 100;

export function serializeMapZon(map: MapFile, comments?: MapComments): string {
  const lines: string[] = [];
  for (const text of comments?.header ?? []) lines.push(commentLine(text, 0));
  lines.push(".{");
  lines.push(`    .name = ${quote(map.name)},`);
  lines.push(`    .width = ${num(map.width)},`);
  lines.push(`    .height = ${num(map.height)},`);
  if (map.art !== null) lines.push(`    .art = ${quote(map.art)},`);
  if (map.terrain.length === 0) {
    lines.push("    .terrain = .{},");
  } else {
    lines.push("    .terrain = .{");
    map.terrain.forEach((piece, index) => {
      for (const text of comments?.terrain[index] ?? []) lines.push(commentLine(text, 2));
      pushTerrain(lines, piece);
    });
    lines.push("    },");
  }
  lines.push("}");
  for (const [index, line] of lines.entries()) {
    if (line.length > line_columns_max) {
      throw new RangeError(`line ${index + 1} is wider than ${line_columns_max} columns`);
    }
  }
  return `${lines.join("\n")}\n`;
}

function num(value: number): string {
  if (!Number.isInteger(value)) throw new RangeError(`${value} is not a whole number`);
  if (value < -(2 ** 31) || value > 2 ** 31 - 1) throw new RangeError(`${value} does not fit i32`);
  return String(value + 0);
}

function point(p: Point): string {
  return `.{ .x = ${num(p.x)}, .y = ${num(p.y)} }`;
}

function segment(s: Segment): string {
  return `.{ .a = ${point(s.a)}, .b = ${point(s.b)} }`;
}

function commentLine(text: string, depth: number): string {
  if (text.includes("\n") || text.includes("\r"))
    throw new RangeError("a comment line cannot contain a line break");
  const body = text === "" ? "" : ` ${text}`;
  return `${"    ".repeat(depth)}//${body}`;
}

/** Escapes `\ " \n \r \t`; other control characters as `\xNN`; the rest as is. */
function quote(value: string): string {
  let out = '"';
  for (const char of value) {
    const code = char.codePointAt(0) as number;
    if (code >= 0xd800 && code <= 0xdfff) throw new RangeError("text holds a lone surrogate");
    if (char === "\\") out += "\\\\";
    else if (char === '"') out += '\\"';
    else if (char === "\n") out += "\\n";
    else if (char === "\r") out += "\\r";
    else if (char === "\t") out += "\\t";
    else if (code < 0x20 || code === 0x7f) out += `\\x${code.toString(16).padStart(2, "0")}`;
    else out += char;
  }
  return `${out}"`;
}

function pushTerrain(lines: string[], piece: MapTerrain): void {
  lines.push("        .{");
  lines.push("            .footprint = .{");
  for (const vertex of piece.footprint) lines.push(`                ${point(vertex)},`);
  lines.push("            },");
  lines.push(`            .size = ${num(piece.size)},`);
  lines.push(`            .kind = .${piece.kind},`);
  if (piece.on !== null) lines.push(`            .on = ${num(piece.on)},`);
  if (piece.access_points.length > 0) {
    lines.push("            .access_points = .{");
    for (const access of piece.access_points) lines.push(`                ${segment(access)},`);
    lines.push("            },");
  }
  if (piece.group !== null) lines.push(`            .group = ${num(piece.group)},`);
  if (piece.art !== null) lines.push(`            .art = ${quote(piece.art)},`);
  lines.push("        },");
}
