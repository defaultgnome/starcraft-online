// The Deploy being picked: the Entry Edges it may come over and the spot it goes to.
import { createSignal } from "solid-js";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { DeployCheck, GameView, Point } from "../../gen/engine";
import type { BoardModel, DeployPick } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { baseReach } from "../board/base-shape";
import { baseOfProfile, ownEntryStretches, startLines } from "./entry-edge";
import { onMap, type Preview } from "./path-pick";
import type { Staged } from "./staged";
import { turnable, turned } from "./turn";

export interface EntryPickOptions {
  view: () => GameView;
  seat: () => number | null;
  content: () => ContentData;
  engine: () => Engine | null;
  board: BoardModel;
  stage: (staged: Staged | null) => void;
}

/** What the engine says of a Deploy to a spot, or why it could not. */
type Checked = { kind: "ok"; check: DeployCheck } | { kind: "failed"; message: string };

export function createEntryPick(options: EntryPickOptions) {
  // A plain value: a tap in the tick the Deploy was chosen must see it.
  let picked: number | null = null;
  // Bumped as a Deploy opens or closes, which the plain value cannot say.
  const [opened, setOpened] = createSignal(0, { ownedWrite: true });
  const bump = () => setOpened((count) => count + 1);
  // The way the Leading Model ends facing (R-192), and the spot last aimed.
  let facing = 0;
  let aimed: Point | null = null;
  const { baseOf, checkOf, pickOf } = deployLookups(options);

  const aim = (to: Point) => {
    if (picked === null) return;
    aimed = to;
    const pick = pickOf(picked, to, facing);
    options.board.setDeployPick(pick);
    options.stage({
      kind: "deploy",
      unit: picked,
      leader: 0,
      from: pick.ghost?.from ?? null,
      to,
      ...(facing === 0 ? {} : { facing }),
    });
  };

  return {
    preview: ({ unit, to }: Extract<Staged, { kind: "deploy" }>): Preview =>
      deployPreview(checkOf(unit, to)),
    start(unit: number) {
      picked = unit;
      bump();
      facing = 0;
      aimed = null;
      options.board.setDeployPick(pickOf(unit, null, facing));
    },
    drop() {
      picked = null;
      bump();
      aimed = null;
      options.board.setDeployPick(null);
    },
    /** A tap on empty board says where the Leading Model goes, when a Deploy is being picked. */
    tapEnd(world: Point): boolean {
      if (picked === null) return false;
      aim(onMap(options.view(), world));
      return true;
    },
    turnable: () => {
      opened();
      const base = picked === null ? null : baseOf(picked);
      return base !== null && turnable(base);
    },
    /** Turns the Leading Model where it will be set; false where it is round. */
    turn(step: number): boolean {
      const base = picked === null ? null : baseOf(picked);
      if (picked === null || base === null || !turnable(base)) return false;
      facing = turned(facing, step);
      if (aimed !== null) aim(aimed);
      return true;
    },
  };
}

/** What the engine and the content say of a Deploy: the Entry Edges, the Base and the check. */
function deployLookups(options: EntryPickOptions) {
  const edges = () => {
    const seat = options.seat();
    return seat === null ? [] : ownEntryStretches(options.view(), options.content(), seat);
  };
  const baseOf = (unit: number) => {
    const id = options.view().units.find((other) => other.id === unit)?.profile;
    const profile = options.content().units.find((other) => other.id === id);
    return profile === undefined ? null : baseOfProfile(profile);
  };
  const checkOf = (unit: number, to: Point): Checked => {
    const engine = options.engine();
    if (engine === null) return { kind: "failed", message: "The rules are not loaded yet." };
    const answer = engine.checkDeploy(options.view(), unit, to);
    return "failure" in answer
      ? { kind: "failed", message: answer.failure }
      : { kind: "ok", check: answer.ok };
  };
  /** The Entry Edges, and how far a Leading Model gets from where it starts on them. */
  const pickOf = (unit: number, to: Point | null, facing: number): DeployPick => {
    const stretches = edges();
    const base = baseOf(unit);
    // The reach does not depend on the spot: any one tells it.
    const found = checkOf(unit, to ?? { x: 0, y: 0 });
    // The start lines move out by the Base's reach, whichever way it ends up facing (the engine's
    // `entryAlong`), so an oval or cross starts off the table by its full length.
    const reach =
      found.kind === "ok" && found.check.reach > 0 && base !== null
        ? { lines: startLines(stretches, baseReach(base)), distance: found.check.reach }
        : null;
    const ghost =
      to === null || found.kind !== "ok" || found.check.from === null || base === null
        ? null
        : { at: to, from: found.check.from, base, facing, ok: found.check.within };
    return { edges: stretches, reach, ghost };
  };
  return { baseOf, checkOf, pickOf };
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
