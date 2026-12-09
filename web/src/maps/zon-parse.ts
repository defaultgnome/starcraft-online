// Parses a map `.zon` into `MapFile`. Follows the schema's shape, one function per level, no
// recursion. Errors are returned, never thrown. Engine limits are the editor's validation.
import { lex, type Token } from "./zon-lexer.ts";
import {
  type MapComments,
  type MapFile,
  type MapTerrain,
  type ParseResult,
  type Point,
  type Segment,
  type TerrainKind,
  terrain_kinds,
  type ZonError,
} from "./schema.ts";

/** Soft limit: fields in one struct and items in one list; more is an error. */
const struct_field_count_max = 64;
const list_item_count_max = 1 << 16;

const i32_min = -(2 ** 31);
const i32_max = 2 ** 31 - 1;
const u8_max = 255;
const u16_max = 65535;

class ParseFailure extends Error {
  readonly zon_error: ZonError;

  constructor(zon_error: ZonError) {
    super(zon_error.message);
    this.zon_error = zon_error;
  }
}

export function parseMapZon(text: string): ParseResult {
  const lexed = lex(text);
  if (!lexed.ok) return lexed;
  try {
    return { ok: true, value: new Parser(lexed.tokens).parseMap() };
  } catch (failure) {
    if (failure instanceof ParseFailure) return { ok: false, error: failure.zon_error };
    throw failure;
  }
}

type FieldHandler = (name: string) => void;

class Parser {
  /** Tokens other than comments. */
  private readonly tokens: Token[] = [];
  /** `leading[i]`: comments directly before `tokens[i]`. */
  private readonly leading: Token[][] = [];
  private comment_total = 0;
  private comment_kept = 0;
  private index = 0;
  private readonly comments: MapComments = { header: [], terrain: [] };

  constructor(all_tokens: readonly Token[]) {
    let pending: Token[] = [];
    for (const token of all_tokens) {
      if (token.kind === "comment") {
        pending.push(token);
        this.comment_total += 1;
      } else {
        this.tokens.push(token);
        this.leading.push(pending);
        pending = [];
      }
    }
  }

  parseMap(): { map: MapFile; comments: MapComments; dropped_comment_count: number } {
    this.comments.header = this.claimOwnLine(0);
    const open = this.expectStructOpen();
    let name: string | undefined;
    let width: number | undefined;
    let height: number | undefined;
    let art: string | null = null;
    let terrain: MapTerrain[] | undefined;
    this.forEachField(open, ["name", "width", "height", "art", "terrain"], (field) => {
      if (field === "name") name = this.parseString();
      else if (field === "width") width = this.parseInt(i32_min, i32_max);
      else if (field === "height") height = this.parseInt(i32_min, i32_max);
      else if (field === "art") art = this.parseOptional(() => this.parseString());
      else terrain = this.parseTerrainList();
    });
    const eof = this.peek();
    if (eof.kind !== "eof") this.fail("expected end of file after the map", eof);
    if (name === undefined) this.failAt("missing field .name", open);
    if (width === undefined) this.failAt("missing field .width", open);
    if (height === undefined) this.failAt("missing field .height", open);
    if (terrain === undefined) this.failAt("missing field .terrain", open);
    const dropped_comment_count = this.comment_total - this.comment_kept;
    return {
      map: { name, width, height, art, terrain },
      comments: this.comments,
      dropped_comment_count,
    };
  }

  // Token cursor.

  private peek(): Token {
    return this.tokens[this.index] as Token;
  }

  private next(): Token {
    const token = this.peek();
    if (token.kind !== "eof") this.index += 1;
    return token;
  }

  private describe(token: Token): string {
    return token.kind === "eof" ? "end of file" : `"${token.text}"`;
  }

  private failAt(message: string, token: Token): never {
    throw new ParseFailure({ message, line: token.line, column: token.column });
  }

  private fail(message: string, token: Token): never {
    return this.failAt(`${message}, found ${this.describe(token)}`, token);
  }

  private claimOwnLine(token_index: number): string[] {
    const kept = (this.leading[token_index] ?? []).filter((comment) => comment.own_line);
    this.comment_kept += kept.length;
    return kept.map((comment) => comment.text);
  }

  // Structure.

  private expectStructOpen(): Token {
    const token = this.peek();
    if (token.kind !== "dot_brace") this.fail('expected ".{"', token);
    return this.next();
  }

  private expectEquals(field: string): void {
    const token = this.peek();
    if (token.kind !== "equals") this.fail(`expected "=" after .${field}`, token);
    this.next();
  }

  /** After a value: a comma, or the closing brace (which the caller's loop sees). */
  private skipComma(): void {
    if (this.peek().kind === "comma") this.next();
  }

  private forEachField(open: Token, allowed: readonly string[], handle: FieldHandler): void {
    const seen = new Set<string>();
    for (let count = 0; count <= struct_field_count_max; count += 1) {
      const token = this.next();
      if (token.kind === "rbrace") return;
      if (token.kind !== "dot_ident") this.fail('expected a field name like ".size" or "}"', token);
      if (!allowed.includes(token.text)) this.failAt(`unknown field .${token.text}`, token);
      if (seen.has(token.text)) this.failAt(`duplicate field .${token.text}`, token);
      seen.add(token.text);
      this.expectEquals(token.text);
      handle(token.text);
      const after = this.peek();
      if (after.kind !== "comma" && after.kind !== "rbrace")
        this.fail('expected "," or "}"', after);
      this.skipComma();
    }
    this.failAt("too many fields in one struct", open);
  }

  // Values.

  private parseInt(min: number, max: number): number {
    const token = this.next();
    if (token.kind !== "int") this.fail("expected a whole number", token);
    const value = token.value as number;
    if (value < min || value > max) {
      this.failAt(`${token.text} is out of range (${min} to ${max})`, token);
    }
    return value;
  }

  private parseString(): string {
    const token = this.next();
    if (token.kind !== "string") this.fail("expected a string", token);
    return token.value as string;
  }

  private parseKind(): TerrainKind {
    const token = this.next();
    const kind = terrain_kinds.find((candidate) => candidate === token.text);
    if (token.kind !== "dot_ident" || kind === undefined) {
      this.fail(`expected one of ${terrain_kinds.map((k) => `.${k}`).join(", ")}`, token);
    }
    return kind;
  }

  /** `null`, or whatever `inner` parses. */
  private parseOptional<T>(inner: () => T): T | null {
    if (this.peek().kind !== "null") return inner();
    this.next();
    return null;
  }

  // Lists.

  private forEachItem(open: Token, parseItem: (index: number) => void): void {
    for (let count = 0; count <= list_item_count_max; count += 1) {
      if (this.peek().kind === "rbrace") {
        this.next();
        return;
      }
      parseItem(count);
      const after = this.peek();
      if (after.kind !== "comma" && after.kind !== "rbrace")
        this.fail('expected "," or "}"', after);
      this.skipComma();
    }
    this.failAt("too many items in one list", open);
  }

  private parseTerrainList(): MapTerrain[] {
    const open = this.expectStructOpen();
    const list: MapTerrain[] = [];
    this.forEachItem(open, () => {
      this.comments.terrain.push(this.claimOwnLine(this.index));
      list.push(this.parseTerrain());
    });
    return list;
  }

  private parseTerrain(): MapTerrain {
    const open = this.expectStructOpen();
    const piece: Partial<MapTerrain> = { on: null, access_points: [], group: null, art: null };
    const names = ["footprint", "size", "kind", "on", "access_points", "group", "art"] as const;
    this.forEachField(open, names, (field) => {
      if (field === "footprint") piece.footprint = this.parsePointList();
      else if (field === "size") piece.size = this.parseInt(0, u8_max);
      else if (field === "kind") piece.kind = this.parseKind();
      else if (field === "on") piece.on = this.parseOptional(() => this.parseInt(0, u16_max));
      else if (field === "access_points") piece.access_points = this.parseSegmentList();
      else if (field === "group") piece.group = this.parseOptional(() => this.parseInt(0, u16_max));
      else piece.art = this.parseOptional(() => this.parseString());
    });
    if (piece.footprint === undefined) this.failAt("missing field .footprint", open);
    if (piece.size === undefined) this.failAt("missing field .size", open);
    if (piece.kind === undefined) this.failAt("missing field .kind", open);
    return piece as MapTerrain;
  }

  private parsePointList(): Point[] {
    const open = this.expectStructOpen();
    const list: Point[] = [];
    this.forEachItem(open, () => list.push(this.parsePoint()));
    return list;
  }

  private parseSegmentList(): Segment[] {
    const open = this.expectStructOpen();
    const list: Segment[] = [];
    this.forEachItem(open, () => list.push(this.parseSegment()));
    return list;
  }

  private parseSegment(): Segment {
    const open = this.expectStructOpen();
    let a: Point | undefined;
    let b: Point | undefined;
    this.forEachField(open, ["a", "b"], (field) => {
      if (field === "a") a = this.parsePoint();
      else b = this.parsePoint();
    });
    if (a === undefined) this.failAt("missing field .a", open);
    if (b === undefined) this.failAt("missing field .b", open);
    return { a, b };
  }

  private parsePoint(): Point {
    const open = this.expectStructOpen();
    let x: number | undefined;
    let y: number | undefined;
    this.forEachField(open, ["x", "y"], (field) => {
      if (field === "x") x = this.parseInt(i32_min, i32_max);
      else y = this.parseInt(i32_min, i32_max);
    });
    if (x === undefined) this.failAt("missing field .x", open);
    if (y === undefined) this.failAt("missing field .y", open);
    return { x, y };
  }
}
