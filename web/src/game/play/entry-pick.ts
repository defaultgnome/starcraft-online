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

  const speedOf = (unit: number) => {
    const id = options.view().units.find((other) => other.id === unit)?.profile;
    return options.content().units.find((other) => other.id === id)?.speed_inches ?? null;
  };

  return {
    preview: ({ unit, from, to }: Extract<Staged, { kind: "deploy" }>): Preview =>
      deployPreview(from, to, speedOf(unit)),
    start(unit: number) {
      picked = unit;
      options.board.setDeployPick({ edges: edges(), ghost: null });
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
      const ghost = from === null || radius === null ? null : { at: to, from, radius };
      options.board.setDeployPick({ edges: stretches, ghost });
      options.stage({ kind: "deploy", unit: picked, leader: 0, from, to });
      return true;
    },
  };
}

/**
 * The engine has no query for a Deploy: only Confirm says whether it stands. A Deploy never
 * removes Models for Coherency: the engine refuses it instead (rules 8.5.5), so it has no
 * warning. A card may change the Speed, so a long Deploy is told of, not blocked.
 */
function deployPreview(from: Point | null, to: Point, speed_inches: number | null): Preview {
  if (from === null) {
    return { lines: ["You have no Entry Edge to Deploy from."], ready: false, lost: [] };
  }
  const length = Math.round(Math.hypot(to.x - from.x, to.y - from.y));
  const lines = [`Deploy ${inchLabel(length)}`];
  if (speed_inches !== null && length > speed_inches * units_per_inch) {
    lines.push(`More than its Speed of ${speed_inches}": Confirm checks.`);
  }
  return { lines, ready: true, lost: [] };
}
