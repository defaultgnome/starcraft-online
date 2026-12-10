// The Deploy being picked: the Entry Edges it may come over and the spot it goes to.
import type { Engine } from "../../engine/engine";
import type { DeployCheck, GameView, Point } from "../../gen/engine";
import type { BoardModel, DeployPick } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { onMap, type Preview } from "./path-pick";
import type { Staged } from "./staged";

export interface EntryPickOptions {
  view: () => GameView;
  engine: () => Engine | null;
  board: BoardModel;
  stage: (staged: Staged | null) => void;
}

/** What the engine says of a Deploy to a spot, or why it could not. */
type Checked = { kind: "ok"; check: DeployCheck } | { kind: "failed"; message: string };

export function createEntryPick(options: EntryPickOptions) {
  // A plain value: a tap in the tick the Deploy was chosen must see it.
  let picked: number | null = null;
  const checkOf = (unit: number, to: Point): Checked => {
    const engine = options.engine();
    if (engine === null) return { kind: "failed", message: "The rules are not loaded yet." };
    const answer = engine.checkDeploy(options.view(), unit, to);
    return "failure" in answer
      ? { kind: "failed", message: answer.failure }
      : { kind: "ok", check: answer.ok };
  };
  /** The Entry Edges, and how far a Leading Model gets from where it starts on them. */
  const pickOf = (unit: number, to: Point | null): DeployPick => {
    // The edges and the reach do not depend on the spot: any one tells them.
    const found = checkOf(unit, to ?? { x: 0, y: 0 });
    if (found.kind !== "ok") return { edges: [], reach: null, ghost: null };
    const { edges, starts, radius, reach, from, within } = found.check;
    return {
      edges,
      reach: reach > 0 ? { lines: starts, distance: reach } : null,
      ghost: to === null || from === null ? null : { at: to, from, radius, ok: within },
    };
  };

  return {
    preview: ({ unit, to }: Extract<Staged, { kind: "deploy" }>): Preview =>
      deployPreview(checkOf(unit, to)),
    start(unit: number) {
      picked = unit;
      options.board.setDeployPick(pickOf(unit, null));
    },
    drop() {
      picked = null;
      options.board.setDeployPick(null);
    },
    /** A tap on empty board says where the Leading Model goes, when a Deploy is being picked. */
    tapEnd(world: Point): boolean {
      if (picked === null) return false;
      const to = onMap(options.view(), world);
      const pick = pickOf(picked, to);
      options.board.setDeployPick(pick);
      options.stage({
        kind: "deploy",
        unit: picked,
        leader: 0,
        from: pick.ghost?.from ?? null,
        to,
      });
      return true;
    },
  };
}

/**
 * What the engine measured for the Deploy: the best start over the Entry Edges and the length from
 * it. Walls and Zones of Influence are left to Confirm. A Deploy never removes Models for
 * Coherency: the engine refuses it instead (rules 8.5.5), so it has no warning.
 */
function deployPreview(checked: Checked): Preview {
  if (checked.kind === "failed") return { lines: [checked.message], ready: false, lost: [] };
  const { from, length, reach, within } = checked.check;
  if (reach === 0) return { lines: ["It cannot move."], ready: false, lost: [] };
  if (from === null) {
    return { lines: ["You have no Entry Edge to Deploy from."], ready: false, lost: [] };
  }
  const lines = [`Deploy ${inchLabel(length)}`];
  if (!within) lines.push(`More than its Speed of ${inchLabel(reach)}.`);
  return { lines, ready: within, lost: [] };
}
