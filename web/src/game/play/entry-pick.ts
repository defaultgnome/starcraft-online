// The Deploy being picked: the Entry Edges it may come over and the spot it goes to.
import type { ContentData } from "../../gen/data";
import type { GameView, Point } from "../../gen/engine";
import { units_per_inch } from "../../maps/limits";
import type { BoardModel } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { baseRadius, deployFrom, ownEntryStretches } from "./entry-edge";
import { onMap, type Preview } from "./path-pick";
import type { Staged } from "./staged";

export interface EntryPickOptions {
  view: () => GameView;
  seat: () => number | null;
  content: () => ContentData;
  board: BoardModel;
  stage: (staged: Staged | null) => void;
}

export function createEntryPick(options: EntryPickOptions) {
  // A plain value: a tap in the tick the Deploy was chosen must see it.
  let picked: number | null = null;
  const edges = () => {
    const seat = options.seat();
    return seat === null ? [] : ownEntryStretches(options.view(), options.content(), seat);
  };
  const radiusOf = (unit: number) => {
    const id = options.view().units.find((other) => other.id === unit)?.profile;
    const profile = options.content().units.find((other) => other.id === id);
    return profile === undefined ? null : baseRadius(profile.base_diameter_mm);
  };

  const speedOf = (unit: number): Speed | null => {
    const found = options.view().units.find((other) => other.id === unit);
    const profile = options.content().units.find((other) => other.id === found?.profile);
    if (found === undefined || profile === undefined) return null;
    const alone = found.model_count_starting === 1 ? profile.speed_alone_inches : null;
    const inches = alone ?? profile.speed_inches;
    // A Deploy goes by the printed Speed changed only by the Effects the Unit carries.
    return inches === null ? null : { inches, exact: found.effects.length === 0 };
  };

  /** How far from an Edge a Leading Model may end: Speed plus the Base it starts outside by. */
  const reachOf = (unit: number) => {
    const speed = speedOf(unit);
    const radius = radiusOf(unit);
    return speed?.exact && radius !== null ? speed.inches * units_per_inch + radius : null;
  };

  return {
    preview: ({ unit, from, to }: Extract<Staged, { kind: "deploy" }>): Preview =>
      deployPreview(from, to, speedOf(unit)),
    start(unit: number) {
      picked = unit;
      options.board.setDeployPick({ edges: edges(), reach: reachOf(unit), ghost: null });
    },
    drop() {
      picked = null;
      options.board.setDeployPick(null);
    },
    /** A tap on empty board says where the Leading Model goes, when a Deploy is being picked. */
    tapEnd(world: Point): boolean {
      if (picked === null) return false;
      const to = onMap(options.view(), world);
      const stretches = edges();
      const radius = radiusOf(picked);
      const from = radius === null ? null : deployFrom(stretches, radius, to);
      const speed = speedOf(picked);
      const ok = from === null || speed === null || !tooFar(from, to, speed);
      const ghost = from === null || radius === null ? null : { at: to, from, radius, ok };
      options.board.setDeployPick({ edges: stretches, reach: reachOf(picked), ghost });
      options.stage({ kind: "deploy", unit: picked, leader: 0, from, to });
      return true;
    },
  };
}

interface Speed {
  inches: number;
  /** False when an Effect may have changed it: the engine has the last word. */
  exact: boolean;
}

function tooFar(from: Point, to: Point, speed: Speed): boolean {
  return Math.hypot(to.x - from.x, to.y - from.y) > speed.inches * units_per_inch;
}

/**
 * The engine has no query for a Deploy, so the printed Speed stands in. A Deploy never removes
 * Models for Coherency: the engine refuses it instead (rules 8.5.5), so it has no warning. An
 * Effect may change the Speed, so then a long Deploy is told of, not blocked.
 */
function deployPreview(from: Point | null, to: Point, speed: Speed | null): Preview {
  if (from === null) {
    return { lines: ["You have no Entry Edge to Deploy from."], ready: false, lost: [] };
  }
  const length = Math.round(Math.hypot(to.x - from.x, to.y - from.y));
  const lines = [`Deploy ${inchLabel(length)}`];
  if (speed === null || !tooFar(from, to, speed)) return { lines, ready: true, lost: [] };
  if (speed.exact) lines.push(`More than its Speed of ${speed.inches}".`);
  else lines.push(`More than its Speed of ${speed.inches}": Confirm checks.`);
  return { lines, ready: !speed.exact, lost: [] };
}
