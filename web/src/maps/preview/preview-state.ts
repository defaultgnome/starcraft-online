// The preview's reactive state: the page's engine and load check, the line of sight with its
// two draggable viewpoints, and the gap clearance layer. Results reach the canvas as overlays
// through the page's hooks.
import { createEffect, createMemo, createSignal, onSettled, type Setter } from "solid-js";
import type { Answer } from "../../engine/answer";
import type { ClearanceObstacles, LineOfSight } from "../../gen/engine";
import type { EditorPage } from "../page/page-state";
import { ask, waiting } from "../page/rules";
import { createGrabber } from "./grabber";
import {
  clampSight,
  clampToBattlefield,
  firstFailure,
  lineOfSightInput,
  loadsCleanly,
  type Sight,
  sightStart,
} from "./model";
import { type ClearanceMode, previewOverlays } from "./overlays";

/** Soft limit: how close a press must land to a viewpoint to grab it. */
const grab_px = 12;

export type Preview = ReturnType<typeof createPreview>;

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

  const sight = createMemo(() => clampSight(page.present(), sight_raw()));

  const failure = () => firstFailure(page.present(), check());
  const loads = () => loadsCleanly(check());

  const line_of_sight = createMemo((): Answer<LineOfSight> => {
    if (!los_on() || !loads()) return waiting;
    return ask(engine(), (e) => e.lineOfSight(lineOfSightInput(battlefield(), sight())));
  });
  const clearance = createMemo((): Answer<ClearanceObstacles> => {
    if (clearance_mode() === "off" || !loads()) return waiting;
    return ask(engine(), (e) => e.clearanceObstacles(battlefield()));
  });

  // Only while the points are drawn and listed: hidden ones must not swallow clicks.
  grabViewpoints(page, sight, setSight, () => los_on() && loads());
  createEffect(
    () =>
      previewOverlays(page.present(), {
        clearance: clearance(),
        mode: clearance_mode(),
        sight: sight(),
        line_of_sight: line_of_sight(),
      }),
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

/** Lets the pointer drag the two viewpoints while `shown`. */
function grabViewpoints(
  page: EditorPage,
  sight: () => Sight,
  setSight: Setter<Sight>,
  shown: () => boolean,
) {
  const grabber = createGrabber({
    sight,
    reach: () => grab_px / page.view().scale,
    place: (world) => clampToBattlefield(page.present(), world),
    move: (which, to) => setSight((current) => ({ ...current, [which]: to })),
  });
  createEffect(shown, (on) => {
    grabber.cancel();
    if (on) page.setWorldPointer(grabber.handle, grabber.cancel);
    else page.setWorldPointer(null);
  });
}
