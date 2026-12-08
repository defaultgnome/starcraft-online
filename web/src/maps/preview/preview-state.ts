// The preview's reactive state: the lazily loaded engine, the live load check, the line of
// sight with its two draggable viewpoints, and the gap clearance layer. Results reach the
// canvas as overlays through the page's hooks.
import { createEffect, createMemo, createSignal, onSettled } from "solid-js";
import { loadEngine, type Engine } from "../../engine/engine";
import { engine_wasm_url } from "../../engine/engine-url";
import type { ClearanceObstacles, LineOfSight, WasmResult } from "../../gen/engine";
import type { EditorPage } from "../page/page-state";
import { createGrabber } from "./grabber";
import { shapesOverlay } from "./draw-shapes";
import {
  battlefieldFrom,
  clampToBattlefield,
  lineOfSightInput,
  loadFailure,
  type LoadFailure,
  type Sight,
  sightStart,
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

  // One conversion per committed state: a viewpoint drag does not re-serialise the map.
  const battlefield = createMemo(() => battlefieldFrom(page.present()));
  const check = createMemo(() => ask(engine(), (e) => e.checkBattlefield(battlefield())));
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
    return ask(engine(), (e) => e.lineOfSight(lineOfSightInput(battlefield(), sight())));
  });
  const clearance = createMemo((): Answer<ClearanceObstacles> => {
    if (clearance_mode() === "off" || !loads()) return waiting;
    return ask(engine(), (e) => e.clearanceObstacles(battlefield()));
  });

  const grabber = createGrabber({
    sight,
    reach: () => grab_px / page.view().scale,
    place: (world) => clampToBattlefield(page.present(), world),
    move: (which, to) => setSight((current) => ({ ...current, [which]: to })),
  });
  // Only while the points are drawn and listed: hidden ones must not swallow clicks.
  createEffect(
    () => los_on() && loads(),
    (shown) => {
      grabber.cancel();
      if (shown) page.setWorldPointer(grabber.handle, grabber.cancel);
      else page.setWorldPointer(null);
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
