// An ability's path, aimed on the same stage as a Move's: the Leading Model's end, then the other
// Models by hand. A Unit an ability brings or sets (SUMMON, MORPH, a card's Unit, a Deep Tunnel,
// a Faction Indicator) is held by the board as a stand-in while it arrives.
import type { Point } from "../../gen/engine";
import type { LeadingModelDrag } from "../board/board-state";
import { type DraftPath, type Draft, pathMover } from "./ability-draft";
import type { AbilityPickOptions } from "./ability-pick";
import { withFollowers } from "./path-answer";
import { createPathChanges, createPathGestures, newPick } from "./path-gestures";
import { autoCoherency } from "./path-place";
import { createPathStage } from "./path-stage";
import { createArrivalLeader, deployReachOf } from "./arrival-leader";
import type { Staged } from "./staged";

export function createAbilityPath(
  options: AbilityPickOptions,
  onPath: (path: DraftPath | null) => void,
) {
  const stage = createPathStage({
    ...options,
    lone: true,
    stage: (staged) =>
      onPath(
        staged !== null && "leader" in staged && "to" in staged
          ? { leader: staged.leader, to: staged.to, facing: staged.facing ?? null }
          : null,
      ),
  });
  // Plain values: a tap in the tick the path was opened must see them.
  let key: string | null = null;
  let arrives = false;

  const shades = shading(options, stage);
  const { leader, dropShading } = shades;
  const drop = () => {
    stage.drop();
    key = null;
    arrives = false;
    options.board.setArriving(null);
    dropShading();
  };

  return {
    /** Opens, moves or closes the path to follow the draft; true where it was opened anew. */
    sync(draft: Draft): boolean {
      const mover =
        draft.aim === "path" ? pathMover(options.view(), options.content(), draft) : null;
      const next =
        mover === null
          ? null
          : JSON.stringify([mover.unit, mover.ability, mover.deploy, mover.standIn?.models.length]);
      // A path taken back out of the draft starts the stage anew.
      const open = stage.current();
      const cleared = draft.path === null && open !== null && open.end !== null;
      if (next === key && !cleared) return false;
      drop();
      if (mover === null) return true;
      key = next;
      options.board.setArriving(mover.standIn);
      arrives =
        mover.standIn !== null ||
        mover.deploy !== null ||
        (draft.mode === "input" && mover.ability !== null);
      const start = { unit: mover.unit, kind: "move", leader: 0, stuck: null } as const;
      const pick = newPick({ ...start, distance: null, targets: [] });
      const { ability, deploy } = mover;
      stage.begin({ ...pick, chosen: true, ability, deploy });
      shades.shadeDeploy();
      return true;
    },
    committed: leader.committed,
    drop,
    ...gesturesOf(options, stage, { arrives: () => arrives, ...shades }),
  };
}

type PathStage = ReturnType<typeof createPathStage>;

/** The shading an ability path shows, and the Leading Model of an arrival. */
function shading(options: AbilityPickOptions, stage: PathStage) {
  let zones = false;
  /** A Deploy's shading is the engine's `deployReach`: the stage shows none for it. */
  const shadeDeploy = () => {
    const pick = stage.current();
    const via = pick?.deploy?.via;
    const asking = pick != null && via !== undefined && !leader.committed();
    options.board.setDeployReach(asking ? deployReachOf(pick) : null);
    // The Zones of Influence are drawn while a Unit is set from Reserves.
    if (zones !== (via !== undefined))
      options.board.setDeployPick(via === undefined ? null : { edges: [] });
    zones = via !== undefined;
  };
  const leader = createArrivalLeader(stage, options, shadeDeploy);
  return {
    leader,
    shadeDeploy,
    dropShading: () => {
      options.board.setDeployReach(null);
      if (zones) options.board.setDeployPick(null);
      zones = false;
    },
  };
}

type Shades = ReturnType<typeof shading> & { arrives: () => boolean };

/** Taps, drags and turns of an ability path. */
function gesturesOf(options: AbilityPickOptions, stage: PathStage, shades: Shades) {
  const { leader, shadeDeploy } = shades;
  const gestures = createPathGestures(stage);
  const changes = createPathChanges(stage);
  return {
    tapEnd(world: Point): boolean {
      if (stage.current() === null) return false;
      return shades.arrives() ? leader.tapEnd(world) : gestures.tapEnd(world);
    },
    draggable: (unitId: number) =>
      stage.current()?.unit === unitId && (!shades.arrives() || leader.committed()),
    // ponytail: an arrival's Leading Model is re-aimed by a tap; Followers down, X starts over.
    drag(drag: LeadingModelDrag) {
      if (shades.arrives()) return leader.drag(drag);
      if (stage.current()?.unit === drag.unit) gestures.drag(drag);
    },
    turnable: stage.turnable,
    turn(step: number): boolean {
      if (shades.arrives()) return leader.turn(step);
      const done = changes.turn(step);
      shadeDeploy();
      return done;
    },
    autoCoherency: () => autoCoherency(stage),
    /** The staged ability with every Model placed by hand sent in its path. */
    withFollowers<S extends Staged>(staged: S): S {
      const pick = stage.current();
      if (pick === null || !("path" in staged) || staged.path === null) return staged;
      const sent = withFollowers(options, pick, { unit: pick.unit, ...staged.path });
      const { followers = [], follower_facings = [] } = sent;
      return { ...staged, path: { ...staged.path, followers, follower_facings } };
    },
  };
}
