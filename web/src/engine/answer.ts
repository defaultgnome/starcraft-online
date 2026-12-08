import type { EngineResult } from "./engine";

/** A query on the engine: not yet answerable, refused (a message to show) or answered. */
export type Answer<T> =
  | { kind: "waiting" }
  | { kind: "failed"; message: string }
  | { kind: "ok"; value: T };

export function answerOf<T>(result: EngineResult<T>): Answer<T> {
  if ("failure" in result) return { kind: "failed", message: result.failure };
  return { kind: "ok", value: result.ok };
}
