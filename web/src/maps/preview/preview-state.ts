// The preview's reactive state: the lazily loaded engine, the live load check, the line of
// sight with its two draggable viewpoints, and the gap clearance layer. Results reach the
// canvas as overlays through the page's hooks.
import { createEffect, createMemo, createSignal, onSettled } from "solid-js";
import { loadEngine, type Engine } from "../../engine/engine";
import { engine_wasm_url } from "../../engine/engine-url";
import type { ClearanceObstacles, LineOfSight, WasmResult } from "../../gen/engine";
import type { EditorPage, WorldPointerHandler } from "../page/page-state";
import { shapesOverlay } from "./draw-shapes";
import {
  battlefieldFrom,
  clampToBattlefield,
  lineOfSightInput,
  loadFailure,
  type LoadFailure,
  type Sight,
  sightStart,
  viewpointAt,
} from "./model";
import { type ClearanceSize, clearanceShapes, sightShapes } from "./shapes";

export type ClearanceMode = "off" | ClearanceSize;

/** A query on the engine: not yet answerable, refused (a message to show) or answered. */
export type Answer<T> =
  | { kind: "waiting" }
  | { kind: "failed"; message: string }
  | { kind: "ok"; value: T };

/** Soft limit: how close a press must land to a viewpoint to grab it. */
const grab_px = 12;
const load_failure = "Can't load the rules engine.";

export type Preview = ReturnType<typeof createPreview>;

export function createPreview(page: EditorPage) {
  const [engine, setEngine] = createSignal<Engine | null>(null);
  const [engine_error, setEngineError] = createSignal<string | null>(null);
  const [los_on, setLosOn] = createSignal(false);
  const [clearance_mode, setClearanceMode] = createSignal<ClearanceMode>("off");
  const [sight_raw, setSight] = createSignal<Sight>({
    ...sightStart(page.present()),
    radius: 1,
    size: 1,
    flying: false,
  });

  const loadRules = () => {
    setEngineError(null);
    loadEngine(engine_wasm_url).then(setEngine, (error: unknown) => {
      setEngineError(error instanceof Error ? error.message : load_failure);
    });
  };

  // A new map may be smaller: keep the viewpoints on the battlefield the engine sees.
  const sight = createMemo((): Sight => {
    const state = page.present();
    const raw = sight_raw();
    return {
      ...raw,
      a: clampToBattlefield(state, raw.a),
      b: clampToBattlefield(state, raw.b),
    };
  });

  const check = createMemo(() =>
    ask(engine(), (e) => e.checkBattlefield(battlefieldFrom(page.present()))),
  );
  const failure = (): LoadFailure | null => {
    const answer = check();
    const problem = answer.kind === "ok" ? answer.value.problem : null;
    return problem === null ? null : loadFailure(page.present(), problem);
  };
  const loads = () => {
    const answer = check();
    return answer.kind === "ok" && answer.value.problem === null;
  };

  const line_of_sight = createMemo((): Answer<LineOfSight> => {
    if (!los_on() || !loads()) return waiting;
    return ask(engine(), (e) => e.lineOfSight(lineOfSightInput(page.present(), sight())));
  });
  const clearance = createMemo((): Answer<ClearanceObstacles> => {
    if (clearance_mode() === "off" || !loads()) return waiting;
    return ask(engine(), (e) => e.clearanceObstacles(battlefieldFrom(page.present())));
  });

  const grab = viewpointGrabber(page, sight, setSight);
  createEffect(
    () => los_on(),
    (on) => {
      page.setWorldPointer(on ? grab : null);
    },
  );
  createEffect(
    () => {
      const state = page.present();
      const overlays = [];
      const clearance_answer = clearance();
      const mode = clearance_mode();
      if (mode !== "off" && clearance_answer.kind === "ok") {
        const shapes = clearanceShapes(state, clearance_answer.value, mode);
        overlays.push(shapesOverlay("preview-clearance", shapes));
      }
      const sight_answer = line_of_sight();
      if (sight_answer.kind === "ok") {
        const shapes = sightShapes(state, sight(), sight_answer.value);
        overlays.push(shapesOverlay("preview-sight", shapes));
      }
      return overlays;
    },
    (overlays) => {
      page.setOverlays(overlays);
    },
  );

  onSettled(() => {
    loadRules();
    return () => {
      page.setOverlays([]);
      page.setWorldPointer(null);
    };
  });

  return {
    engine_error,
    retry: loadRules,
    engine_ready: () => engine() !== null,
    check,
    failure,
    loads,
    los_on,
    setLosOn,
    sight,
    setSight,
    line_of_sight,
    clearance_mode,
    setClearanceMode,
    clearance,
  };
}

const waiting: Answer<never> = { kind: "waiting" };

/** Runs one engine call; a refusal or a trap becomes a message. */
function ask<T>(engine: Engine | null, call: (engine: Engine) => WasmResult<T>): Answer<T> {
  if (engine === null) return waiting;
  try {
    const result = call(engine);
    if ("failure" in result) return { kind: "failed", message: result.failure };
    return { kind: "ok", value: result.ok };
  } catch (error) {
    return { kind: "failed", message: error instanceof Error ? error.message : load_failure };
  }
}

/** Pointer hook: a press near a viewpoint drags it; every other event goes to the editor. */
function viewpointGrabber(
  page: EditorPage,
  sight: () => Sight,
  setSight: (update: (sight: Sight) => Sight) => void,
): WorldPointerHandler {
  let grabbed: "a" | "b" | null = null;
  return (phase, input) => {
    if (input.button !== 0) return false;
    if (phase === "down") {
      grabbed = viewpointAt(sight(), input.world, grab_px / page.view().scale);
      return grabbed !== null;
    }
    if (grabbed === null) return false;
    const which = grabbed;
    const to = clampToBattlefield(page.present(), input.world);
    setSight((current) => ({ ...current, [which]: to }));
    if (phase === "up") grabbed = null;
    return true;
  };
}
