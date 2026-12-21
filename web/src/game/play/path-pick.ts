// The path being picked for a Move, Run, Disengage or Charge move: its Leading Model, its end,
// its preview.
import type { Unit } from "../../gen/engine";
import type { Declared } from "./charge-memory";
import {
  type PathPreviewed,
  type PathStaged,
  type Preview,
  previewOf,
  withFollowers,
} from "./path-answer";
import { createPathChanges, createPathGestures, newPick } from "./path-gestures";
import { autoCoherency } from "./path-place";
import {
  createPathStage,
  type Formation,
  formation,
  type PathPickOptions,
  setFormation,
} from "./path-stage";

export type { PathStaged, Preview } from "./path-answer";
export type { PathPickOptions } from "./path-stage";
export { type Formation, formation };

const unknown_declaration =
  "The declared Leading Model and targets are not known here; Confirm checks them.";

export function createPathPick(options: PathPickOptions) {
  const stage = createPathStage(options);
  const reset = (mode: Formation = formation()) => {
    const pick = stage.current();
    if (pick === null || pick.end === null) return;
    pick.hands = [];
    pick.selected = null;
    stage.stageEnd(pick.end, { mode });
  };

  return {
    ...createPathGestures(stage),
    ...createPathChanges(stage),
    startCharge(unit: number, distance: number, { leader, targets }: Declared) {
      const kind = "charge_move";
      stage.begin(newPick({ unit, kind, leader, stuck: null, distance, targets }));
    },
    drop: stage.drop,
    autoCoherency: () => autoCoherency(stage),
    /** A Model of the Unit whose path is open was tapped. */
    owns: (unit: number) => stage.current()?.unit === unit,
    /** The Leading Model is down. Not a signal: read it after one that moves with it. */
    committed: () => stage.current()?.committed === true,
    /** The Unit whose path is open, as a signal. */
    open: stage.open,
    formation,
    setFormation(mode: Formation) {
      if (mode === formation()) return;
      setFormation(mode);
      // Another mode starts over: the hand placements were made for the one before.
      reset(mode);
    },
    /** How many Models were put by hand. */
    handed: stage.handed,
    /** Drops the Models placed by hand (Keep shape keeps its shape). */
    reset: () => reset(),
    draggable: (unit: Unit) => stage.current()?.unit === unit.id,
    /** The Model the turn controls would turn is not round. */
    turnable: stage.turnable,
    /** What the board's engine answer says of a staged path. */
    preview(staged: PathPreviewed): Preview {
      const pick = stage.current();
      const blind = pick?.kind === "charge_move" && pick.targets === null;
      const found = previewOf(staged, options.board, blind);
      return blind ? { ...found, lines: [...found.lines, unknown_declaration] } : found;
    },
    withFollowers: (staged: PathStaged, remove: boolean) => {
      const sent = withFollowers(options, stage.current(), staged);
      return remove ? { ...sent, remove_out_of_coherency: true } : sent;
    },
  };
}
