// The rules engine as the builder uses it: loading it, and its load check of the map.
import { createMemo, createSignal } from "solid-js";
import type { Answer } from "../../engine/answer";
import type { Engine } from "../../engine/engine";
import { loadEngine } from "../../engine/load";
import type { EngineResult } from "../../engine/engine";
import type { EditorState } from "../editor/state";
import { battlefieldFrom } from "../preview/model";

const load_failure = "Can't load the rules engine.";

export const waiting: Answer<never> = { kind: "waiting" };

export function createRules(present: () => EditorState) {
  const [engine, setEngine] = createSignal<Engine | null>(null);
  // The first load clears it while the page is still being set up, an owned scope.
  const [engine_error, setEngineError] = createSignal<string | null>(null, { ownedWrite: true });

  const retry = () => {
    setEngineError(null);
    loadEngine().then(setEngine, (error: unknown) => {
      setEngineError(error instanceof Error ? error.message : load_failure);
    });
  };
  retry();

  // One conversion per committed state: a viewpoint drag does not re-serialise the map.
  const battlefield = createMemo(() => battlefieldFrom(present()));
  /** The engine's load check of the map. */
  const check = createMemo(() => ask(engine(), (e) => e.checkBattlefield(battlefield())));

  return { engine, engine_error, retry, battlefield, check };
}

/** Runs one engine call; a refusal or a trap becomes a message. */
export function ask<T>(
  engine: Engine | null,
  call: (engine: Engine) => EngineResult<T>,
): Answer<T> {
  if (engine === null) return waiting;
  try {
    const result = call(engine);
    if ("failure" in result) return { kind: "failed", message: result.failure };
    return { kind: "ok", value: result.ok };
  } catch (error) {
    return { kind: "failed", message: error instanceof Error ? error.message : load_failure };
  }
}
