// The preview's reactive state: the page's engine and load check, the line of sight with its
// two draggable viewpoints, and the gap clearance layer. Results reach the canvas as overlays
// through the page's hooks.
import { createEffect, createMemo, createSignal, onSettled } from "solid-js";
import type { Answer } from "../../engine/answer";
import type { ClearanceObstacles, LineOfSight } from "../../gen/engine";
import { ask, type EditorPage, waiting } from "../page/page-state";
import { createGrabber } from "./grabber";
import { shapesOverlay } from "./draw-shapes";
import {
  clampToBattlefield,
  lineOfSightInput,
  loadFailure,
  type LoadFailure,
  type Sight,
  sightStart,
} from "./model";
import { type ClearanceSize, clearanceShapes, sightShapes } from "./shapes";

export type ClearanceMode = "off" | ClearanceSize;

/** Soft limit: how close a press must land to a viewpoint to grab it. */
const grab_px = 12;

export type Preview = ReturnType<typeof createPreview>;

// biome-ignore lint/complexity/noExcessiveLinesPerFunction: split tracked in follow-up
export function createPreview(page: EditorPage) {
  const { engine, battlefield, check } = page;
  const [los_on, setLosOn] = createSignal(false);
  const [clearance_mode, setClearanceMode] = createSignal<ClearanceMode>("off");
  const [sight_raw, setSight] = createSignal<Sight>({
    ...sightStart(page.present()),
    radius: 1,
    size: 1,
    flying: false,
  });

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

  // The panel names the first problem; the problems list shows them all.
  const failure = (): LoadFailure | null => {
    const answer = check();
    const problem = answer.kind === "ok" ? answer.value.problems[0] : undefined;
    return problem === undefined ? null : loadFailure(page.present(), problem);
  };
  const loads = () => {
    const answer = check();
    return answer.kind === "ok" && answer.value.problems.length === 0;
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
    return () => {
      page.setOverlays([]);
      page.setWorldPointer(null);
    };
  });

  return {
    engine_error: page.engine_error,
    retry: page.retry,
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
