// Tokens of the ZON subset a map file uses. Errors are returned, never thrown.
import type { ZonError } from "./schema.ts";

/** Soft limit: bytes of one map file the lexer accepts; larger input is an error. */
export const map_file_bytes_max = 1 << 20;

export type TokenKind =
  | "dot_brace"
  | "rbrace"
  | "dot_ident"
  | "equals"
  | "comma"
  | "int"
  | "string"
  | "null"
  | "comment"
  | "eof";

export interface Token {
  kind: TokenKind;
  /** Source text; for `dot_ident` the name without the dot; for `comment` the trimmed body. */
  text: string;
  line: number;
  column: number;
  /** Only meaningful for `comment`: nothing but whitespace before it on its line. */
  own_line: boolean;
  /** `int` value, or the decoded `string`. */
  value: number | string;
}

export type LexResult = { ok: true; tokens: Token[] } | { ok: false; error: ZonError };

class LexFailure extends Error {
  readonly zon_error: ZonError;

  constructor(zon_error: ZonError) {
    super(zon_error.message);
    this.zon_error = zon_error;
  }
}

const escape_simple: Readonly<Record<string, string>> = {
  "\\": "\\",
  '"': '"',
  "'": "'",
  n: "\n",
  r: "\r",
  t: "\t",
};

export function lex(source: string): LexResult {
  const text = source.startsWith("﻿") ? source.slice(1) : source;
  if (text.length > map_file_bytes_max) {
    return { ok: false, error: { message: "map file is larger than 1 MiB", line: 1, column: 1 } };
  }
  try {
    return { ok: true, tokens: new Lexer(text).run() };
  } catch (failure) {
    if (failure instanceof LexFailure) return { ok: false, error: failure.zon_error };
    throw failure;
  }
}

function isDigit(char: string | undefined): boolean {
  return char !== undefined && char >= "0" && char <= "9";
}

function isIdentStart(char: string | undefined): boolean {
  return char !== undefined && /[A-Za-z_]/.test(char);
}

function isIdentPart(char: string | undefined): boolean {
  return char !== undefined && /[A-Za-z0-9_]/.test(char);
}

class Lexer {
  private position = 0;
  private line = 1;
  private line_start = 0;
  private readonly tokens: Token[] = [];
  private readonly text: string;

  constructor(text: string) {
    this.text = text;
  }

  run(): Token[] {
    // Every pass consumes at least one character, so `length + 1` passes always suffice.
    for (let pass = 0; pass <= this.text.length; pass += 1) {
      this.skipWhitespace();
      if (this.position >= this.text.length) break;
      this.lexToken();
    }
    this.push("eof", "", this.position, "");
    return this.tokens;
  }

  private column(at: number): number {
    return at - this.line_start + 1;
  }

  private fail(message: string, at: number): never {
    throw new LexFailure({ message, line: this.line, column: this.column(at) });
  }

  private push(kind: TokenKind, text: string, start: number, value: number | string): void {
    const own_line = kind === "comment" && this.text.slice(this.line_start, start).trim() === "";
    const column = this.column(start);
    this.tokens.push({ kind, text, line: this.line, column, own_line, value });
  }

  private skipWhitespace(): void {
    for (; this.position < this.text.length; this.position += 1) {
      const char = this.text[this.position];
      if (char === "\n") {
        this.line += 1;
        this.line_start = this.position + 1;
      } else if (char !== " " && char !== "\t" && char !== "\r") {
        return;
      }
    }
  }

  private lexToken(): void {
    const start = this.position;
    const char = this.text[start];
    if (char === "/") return this.lexComment(start);
    if (char === '"') return this.lexString(start);
    if (char === "-" || isDigit(char)) return this.lexInt(start);
    if (char === "}" || char === "=" || char === ",") return this.lexPunctuation(start, char);
    if (char === ".") return this.lexDot(start);
    if (isIdentStart(char)) return this.lexWord(start);
    if (char === "{") this.fail('expected "." before "{"', start);
    if (char === "\\") this.fail("multiline strings are not supported", start);
    return this.fail(`unexpected character ${JSON.stringify(char)}`, start);
  }

  private lexPunctuation(start: number, char: string): void {
    this.position += 1;
    if (char === "}") this.push("rbrace", char, start, "");
    else if (char === "=") this.push("equals", char, start, "");
    else this.push("comma", char, start, "");
  }

  private lexComment(start: number): void {
    if (this.text[start + 1] !== "/") this.fail('unexpected character "/"', start);
    const third = this.text[start + 2];
    // Zig: exactly `///` is a doc comment, `////` and longer are plain comments.
    if (third === "/" && this.text[start + 3] !== "/") {
      this.fail("doc comments (///) are not allowed in ZON", start);
    }
    if (third === "!") this.fail("container doc comments (//!) are not allowed in ZON", start);
    let end = this.text.indexOf("\n", start);
    if (end < 0) end = this.text.length;
    let body = this.text.slice(start + 2, end).replace(/\r$/, "");
    if (body.startsWith(" ")) body = body.slice(1);
    this.push("comment", body, start, "");
    this.position = end;
  }

  private lexDot(start: number): void {
    const next = this.text[start + 1];
    if (next === "{") {
      this.position += 2;
      this.push("dot_brace", ".{", start, "");
    } else if (isIdentStart(next)) {
      let end = start + 1;
      while (isIdentPart(this.text[end])) end += 1;
      this.position = end;
      this.push("dot_ident", this.text.slice(start + 1, end), start, "");
    } else {
      this.fail('expected "{" or a name after "."', start);
    }
  }

  private lexWord(start: number): void {
    let end = start;
    while (isIdentPart(this.text[end])) end += 1;
    const word = this.text.slice(start, end);
    if (word !== "null") this.fail(`unexpected word "${word}" (only null is allowed)`, start);
    this.position = end;
    this.push("null", word, start, "");
  }

  private lexInt(start: number): void {
    const negative = this.text[start] === "-";
    let end = negative ? start + 1 : start;
    const digits_start = end;
    while (isDigit(this.text[end]) || this.text[end] === "_") end += 1;
    const after = this.text[end];
    if (end === digits_start) this.fail('expected digits after "-"', start);
    if (after === "." || after === "e" || after === "E") {
      this.fail("floating point numbers are not allowed; use whole 1/100 inch", start);
    }
    if (isIdentPart(after)) {
      this.fail("hex, octal and binary numbers are not allowed; use decimal", start);
    }
    const raw_digits = this.text.slice(digits_start, end);
    if (raw_digits.endsWith("_") || raw_digits.includes("__")) {
      this.fail('"_" must sit between two digits', start);
    }
    const digits = raw_digits.replaceAll("_", "");
    if (digits.length > 1 && digits.startsWith("0")) this.fail("leading zero in number", start);
    this.position = end;
    this.push("int", this.text.slice(start, end), start, (negative ? -1 : 1) * Number(digits) + 0);
  }

  private lexString(start: number): void {
    let out = "";
    for (let at = start + 1; at < this.text.length; at += 1) {
      const char = this.text[at] as string;
      if (char === '"') {
        this.position = at + 1;
        this.push("string", this.text.slice(start, at + 1), start, out);
        return;
      }
      if (char === "\n") break;
      if (char < " " || char === "\x7f")
        this.fail("control character in string; use an escape", at);
      if (char !== "\\") {
        out += char;
        continue;
      }
      const escaped = this.readEscape(at);
      out += escaped.text;
      at = escaped.end - 1;
    }
    this.fail("unterminated string", start);
  }

  /** `at` is the backslash. Returns the decoded text and the index after the escape. */
  private readEscape(at: number): { text: string; end: number } {
    const code = this.text[at + 1];
    const simple = code === undefined ? undefined : escape_simple[code];
    if (simple !== undefined) return { text: simple, end: at + 2 };
    if (code === "x") {
      const hex = this.text.slice(at + 2, at + 4);
      if (!/^[0-9a-fA-F]{2}$/.test(hex)) this.fail("\\x needs two hex digits", at);
      const byte = Number.parseInt(hex, 16);
      if (byte > 0x7f) this.fail("\\x escapes above 7f are not valid UTF-8", at);
      return { text: String.fromCharCode(byte), end: at + 4 };
    }
    if (code === "u" && this.text[at + 2] === "{") {
      const close = this.text.indexOf("}", at + 3);
      const hex = close < 0 ? "" : this.text.slice(at + 3, close);
      const point = /^[0-9a-fA-F]{1,6}$/.test(hex) ? Number.parseInt(hex, 16) : -1;
      const surrogate = point >= 0xd800 && point <= 0xdfff;
      if (point < 0 || point > 0x10ffff || surrogate) this.fail("bad \\u{...} escape", at);
      return { text: String.fromCodePoint(point), end: close + 1 };
    }
    return this.fail(`unknown escape "\\${code ?? ""}"`, at);
  }
}
