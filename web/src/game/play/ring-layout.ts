// Where the action ring's petals sit: pure screen maths, so it can be tested without a board.
import type { ActionKind, Base, Point } from "../../gen/engine";
import { toScreen, type Viewport } from "../../maps/page/viewport";
import { baseReach } from "../board/base-shape";
import { ring_gap_px } from "../board/draw-units";
import { radiusPx } from "../board/draw-shapes";
import type { ScreenPoint } from "../board/gestures";
import { tap_slop_world } from "../board/hit";
import type { AbilitySource } from "./ability-pick";
import type { MenuEntry } from "./menu";

export const petal_px = 40;
export const petal_class =
  "fr pointer-events-auto absolute grid size-10 place-items-center rounded-full";
export const radius_min_px = 56;
export const card_w_px = 320;
const clear_px = 12;
const radius_step_px = 8;
const edge_px = 8;
const petal_gap_px = 4;
/** Keeps the ring off the bottom edge, where the card floats; the dock row sits this high. */
export const dock_bottom_px = 76;
/** Clears the turn pill at the top edge: two lines of text over its buttons (`PlayControls`). */
export const pill_clear_px = 112;
/** A board too narrow for the pill beside the tools (44rem) puts it under them. */
const pill_beside_tools_board_px = 704;
const pill_clear_under_tools_px = 172;
const card_room_min_px = 160;

export interface Box {
  left: number;
  top: number;
  right: number;
  bottom: number;
}

export interface Size {
  width: number;
  height: number;
}

/** Petal centres in the board's CSS px, and the box around them. */
export interface RingLayout {
  petals: ScreenPoint[];
  box: Box;
}

const clamp = (value: number, low: number, high: number) =>
  high < low ? (low + high) / 2 : Math.min(Math.max(value, low), high);

/** What `ringLayout` cannot place on the board: no room around the Unit, use the dock. */
export type Crowded = "dock";

/**
 * The ring around a Unit's Models, concentric with them and never over them. Near an edge the
 * petals take the arc that fits. `null`: the Unit is panned off the board; "dock": no ring fits.
 */
export function ringLayout(
  models: { position: { x: number; y: number }; radius: number }[],
  camera: Viewport,
  size: Size,
  count: number,
): RingLayout | Crowded | null {
  if (models.length === 0 || count === 0) return null;
  const spots = models.map((model) => toScreen(camera, model.position));
  const mean = {
    x: spots.reduce((sum, spot) => sum + spot.x, 0) / spots.length,
    y: spots.reduce((sum, spot) => sum + spot.y, 0) / spots.length,
  };
  if (mean.x < 0 || mean.x > size.width || mean.y < 0 || mean.y > size.height) return null;
  // What a petal must stay clear of: the drawn Base, its rings, and the tap's slop.
  const extent = Math.max(
    ...spots.map(
      (spot, at) =>
        Math.hypot(spot.x - mean.x, spot.y - mean.y) +
        radiusPx(camera, models[at]?.radius ?? 0) +
        2 * ring_gap_px +
        tap_slop_world * camera.scale,
    ),
  );
  const crowd = count > 1 ? (petal_px + petal_gap_px) / (2 * Math.sin(Math.PI / count)) : 0;
  const cap = Math.min(size.width, size.height) / 2 - petal_px / 2 - edge_px;
  const first = Math.max(radius_min_px, extent + petal_px / 2 + clear_px, crowd);
  for (let radius = first; radius <= cap; radius += radius_step_px) {
    const petals = arc(mean, radius, count, size);
    if (petals !== null) return { petals, box: boxOf(petals) };
  }
  return "dock";
}

/** Whether a petal centred here sits inside the board, clear of the turn pill and the card. */
function fits(spot: ScreenPoint, size: Size): boolean {
  const { left, right, top, bottom } = petalBounds(size);
  return spot.x >= left && spot.x <= right && spot.y >= top && spot.y <= bottom;
}

/** Where a petal's centre may be. */
function petalBounds(size: Size): Box {
  const margin = petal_px / 2 + edge_px;
  const pill = size.width < pill_beside_tools_board_px ? pill_clear_under_tools_px : pill_clear_px;
  return {
    left: margin,
    right: size.width - margin,
    top: pill + petal_px / 2,
    bottom: size.height - dock_bottom_px,
  };
}

/** A petal's centre just above a Unit's Models, kept on the board; null when it is panned off. */
export function badgeSpot(
  models: { position: { x: number; y: number }; radius: number }[],
  camera: Viewport,
  size: Size,
): ScreenPoint | null {
  if (models.length === 0) return null;
  const spots = models.map((model) => toScreen(camera, model.position));
  const x = spots.reduce((sum, spot) => sum + spot.x, 0) / spots.length;
  const y = spots.reduce((sum, spot) => sum + spot.y, 0) / spots.length;
  if (x < 0 || x > size.width || y < 0 || y > size.height) return null;
  const edge = Math.min(
    ...spots.map((spot, at) => spot.y - radiusPx(camera, models[at]?.radius ?? 0)),
  );
  const { left, right, top, bottom } = petalBounds(size);
  const above = edge - 2 * ring_gap_px - clear_px - petal_px / 2;
  return { x: clamp(x, left, right), y: clamp(above, top, bottom) };
}

/** Petals evenly round the circle, else packed closer on the arc that fits; from the top. */
function arc(centre: ScreenPoint, radius: number, count: number, size: Size): ScreenPoint[] | null {
  const tight =
    count > 1 ? 2 * Math.asin(Math.min(1, (petal_px + petal_gap_px) / (2 * radius))) : 0;
  for (const step of [(2 * Math.PI) / count, tight]) {
    for (let at = 0; at < 72; at++) {
      // 0, +5, -5, +10, -10 degrees ...: the start nearest 12 o'clock that fits.
      const turn = (Math.ceil(at / 2) * (at % 2 === 1 ? 1 : -1) * Math.PI) / 36;
      const petals = Array.from({ length: count }, (_, each) => {
        const angle = -Math.PI / 2 + turn + each * step;
        return { x: centre.x + radius * Math.cos(angle), y: centre.y + radius * Math.sin(angle) };
      });
      if (petals.every((petal) => fits(petal, size))) return petals;
    }
  }
  return null;
}

function boxOf(petals: ScreenPoint[]): Box {
  const half = petal_px / 2;
  return {
    left: Math.min(...petals.map((petal) => petal.x)) - half,
    top: Math.min(...petals.map((petal) => petal.y)) - half,
    right: Math.max(...petals.map((petal) => petal.x)) + half,
    bottom: Math.max(...petals.map((petal) => petal.y)) + half,
  };
}

/**
 * What the ring goes round: the spot a staged Deploy sets the Unit at, else its Models on the
 * board. `null`: a Unit in Reserves with no spot yet.
 */
export function ringedModels(
  models: { position: Point; base: Base }[],
  ghost: Ghost | null,
): { position: Point; radius: number }[] | null {
  if (ghost !== null) {
    return [{ position: ghost.at, radius: baseReach(ghost.base) + (ghost.clear ?? 0) }];
  }
  if (models.length === 0) return null;
  return models.map(({ position, base }) => ({ position, radius: baseReach(base) }));
}

interface Ghost {
  at: Point;
  base: Base;
  /** World units to stay clear of beyond the Base. */
  clear?: number;
}

/** The spot the ring goes round for a staged Deploy, and whose it is. */
export type Anchor = Ghost & { unit: number };

/** Held while End activation is armed: arming it drops the Deploy, and its ghost with it. */
export function deployAnchor(
  last: Anchor | null,
  now: { unit: number | null; ghost: Ghost | null; passing: boolean },
): Anchor | null {
  const { unit, ghost, passing } = now;
  if (unit === null) return null;
  if (ghost !== null) return { ...ghost, unit };
  return passing && last?.unit === unit ? last : null;
}

/** A Unit in Reserves has no place on the board: its petals sit in a row at the bottom. */
export function dockLayout(size: Size, count: number): RingLayout {
  const step = petal_px + 8;
  const y = size.height - dock_bottom_px;
  const first = size.width / 2 - ((count - 1) * step) / 2;
  const petals = Array.from({ length: count }, (_, at) => ({ x: first + at * step, y }));
  const half = petal_px / 2;
  return {
    petals,
    box: {
      left: first - half,
      right: first + (count - 1) * step + half,
      top: y - half,
      bottom: y + half,
    },
  };
}

/** Where the pick card goes: under the ring, or over it (`at` is then CSS `bottom`). */
export function cardSpot(box: Box, size: Size) {
  const x = clamp(
    (box.left + box.right) / 2 - card_w_px / 2,
    edge_px,
    size.width - card_w_px - edge_px,
  );
  if (size.height - box.bottom - edge_px >= card_room_min_px) {
    const at = box.bottom + edge_px;
    return { x, side: "below" as const, at, room: size.height - at - edge_px };
  }
  return {
    x,
    side: "above" as const,
    at: size.height - box.top + edge_px,
    room: box.top - 2 * edge_px,
  };
}

export type Petal =
  | { kind: "action"; action: ActionKind }
  | { kind: "ability"; source: AbilitySource }
  | { kind: "pass" }
  | { kind: "coherency" }
  | { kind: "turn"; step: number }
  | { kind: "cancel" }
  | { kind: "info" }
  | { kind: "entry"; entry: MenuEntry };

/** What makes a petal the same petal from one list to the next: its button, and its digit key. */
export function petalKey(petal: Petal): string {
  if (petal.kind === "action") return petal.action;
  if (petal.kind === "ability") return `ability ${petal.source}`;
  if (petal.kind === "entry") return `entry ${petal.entry.label}`;
  if (petal.kind === "turn") return `turn ${petal.step}`;
  return petal.kind;
}

/**
 * Where the petal a digit names is shown, or -1. Digits count `numbered`, the list with nothing
 * armed, so arming one, which hides the others, moves no number.
 */
export function shownAt(shown: Petal[], numbered: Petal[], digit: number): number {
  const wanted = numbered[digit];
  if (wanted === undefined) return -1;
  return shown.findIndex((petal) => petalKey(petal) === petalKey(wanted));
}

/** What the ring shows. `picking`: the usable abilities, while one is being chosen. */
export function petalsOf(from: {
  actions: ActionKind[];
  /** Where the usable abilities come from: a petal each, in place of Ability. */
  sources: AbilitySource[];
  /** An Action is asked of you. */
  acting: boolean;
  /** A `unit_turn` is on top: End activation is there. */
  ending: boolean;
  picking: MenuEntry[] | null;
  /** The Unit's info can be opened. */
  info: boolean;
  /** The armed Action's petal: it stands alone until the Action is done or dropped. */
  armed: Petal | null;
  /** Auto coherency can run now. */
  coherency: boolean;
  /** What is armed can be turned: a petal each way, before X. */
  turn?: number;
  /** Something was chosen: X returns to before it. */
  cancel?: boolean;
  /** The armed Deploy waits for its spot: the board takes the tap, so no petals. */
  placing?: boolean;
}): Petal[] {
  if (from.picking !== null) {
    const entries: Petal[] = from.picking.map((entry) => ({ kind: "entry", entry }));
    return from.cancel ? [...entries, { kind: "cancel" }] : entries;
  }
  if (from.placing) return from.cancel ? [{ kind: "cancel" }] : [];
  const petals: Petal[] = [];
  if (from.armed !== null) {
    petals.push(from.armed);
  } else if (from.acting) {
    for (const action of from.actions) {
      if (action === "ability") {
        petals.push(...from.sources.map((source) => ({ kind: "ability" as const, source })));
      } else petals.push({ kind: "action", action });
    }
    if (from.ending) petals.push({ kind: "pass" });
  }
  // With no Action armed too: an answer that sets Models has its own staged move.
  if (from.coherency) petals.push({ kind: "coherency" });
  if (from.turn !== undefined) {
    petals.push({ kind: "turn", step: -from.turn }, { kind: "turn", step: from.turn });
  }
  if (from.cancel) petals.push({ kind: "cancel" });
  if (from.info) petals.push({ kind: "info" });
  return petals;
}
