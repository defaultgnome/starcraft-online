// Pure decisions behind saving a map file; file-state.ts does the I/O around them.
import type { MapFile } from "../schema";
import { parseMapZon } from "../zon-parse";
import { counted } from "../../ui/values";

/** What to do after a failed write: 409 the file changed on disk, 412 the name already exists. */
export function writeFailureAction(
  status: number | null,
): "conflict" | "confirm_overwrite" | "report" {
  if (status === 409) return "conflict";
  if (status === 412) return "confirm_overwrite";
  return "report";
}

export function describeCause(cause: unknown): string {
  return cause instanceof Error ? cause.message : String(cause);
}

/** True when the text parses back to the same map: a save must never write a different map. */
export function readsBack(text: string, map: MapFile): boolean {
  const again = parseMapZon(text);
  return again.ok && sameValue(again.value.map, map);
}

/** Structural equality of plain data, whatever order the keys were built in. */
export function sameValue(left: unknown, right: unknown): boolean {
  const sorted = (_key: string, value: unknown): unknown => {
    if (typeof value !== "object" || value === null || Array.isArray(value)) return value;
    return Object.fromEntries(Object.entries(value).sort(([a], [b]) => a.localeCompare(b)));
  };
  return JSON.stringify(left, sorted) === JSON.stringify(right, sorted);
}

export function savedMessage(name: string, problem_count: number): string {
  if (problem_count === 0) return `Saved ${name}.zon`;
  const problems = counted(problem_count, "problem");
  return `Saved ${name}.zon with ${problems}: zig build test fails if registered`;
}
