// Where the action ring's petals sit: pure screen maths, so it can be tested without a board.
import type { ActionKind } from "../../gen/engine";
import { toScreen, type Viewport } from "../../maps/page/viewport";
import type { ScreenPoint } from "../board/gestures";
import { isBuilt } from "./action-words";
import type { MenuEntry } from "./menu";

export const petal_px = 40;
export const radius_min_px = 56;
export const card_w_px = 320;
const extent_gap_px = 28;
const edge_px = 8;
const petal_gap_px = 4;
/** Clears the turn pill at the bottom edge. */
const dock_bottom_px = 76;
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

/** The ring around a Unit's Models; `null` when the Unit is panned off the board. */
export function ringLayout(
  models: { position: { x: number; y: number }; radius: number }[],
  camera: Viewport,
  size: Size,
  count: number,
): RingLayout | null {
  if (models.length === 0 || count === 0) return null;
  const spots = models.map((model) => toScreen(camera, model.position));
  const mean = {
    x: spots.reduce((sum, spot) => sum + spot.x, 0) / spots.length,
    y: spots.reduce((sum, spot) => sum + spot.y, 0) / spots.length,
  };
  if (mean.x < 0 || mean.x > size.width || mean.y < 0 || mean.y > size.height) return null;
  const extent = Math.max(
    ...spots.map(
      (spot, at) =>
        Math.hypot(spot.x - mean.x, spot.y - mean.y) + (models[at]?.radius ?? 0) * camera.scale,
    ),
  );
  const crowd = count > 1 ? (petal_px + petal_gap_px) / (2 * Math.sin(Math.PI / count)) : 0;
  const cap = Math.max(
    radius_min_px,
    Math.min(size.width, size.height) / 2 - petal_px / 2 - edge_px,
  );
  const radius = Math.min(Math.max(radius_min_px, extent + extent_gap_px, crowd), cap);
  const margin = radius + petal_px / 2 + edge_px;
  const cx = clamp(mean.x, margin, size.width - margin);
  const cy = clamp(mean.y, margin, size.height - margin);
  const petals = Array.from({ length: count }, (_, at) => {
    const angle = -Math.PI / 2 + (at * 2 * Math.PI) / count;
    return { x: cx + radius * Math.cos(angle), y: cy + radius * Math.sin(angle) };
  });
  const reach = radius + petal_px / 2;
  return {
    petals,
    box: { left: cx - reach, top: cy - reach, right: cx + reach, bottom: cy + reach },
  };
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
  | { kind: "pass" }
  | { kind: "info" }
  | { kind: "entry"; entry: MenuEntry };

/** What the ring shows. `picking`: the usable abilities, while one is being chosen. */
export function petalsOf(from: {
  actions: ActionKind[];
  /** An Action is asked of you. */
  acting: boolean;
  /** A `unit_turn` is on top: End activation is there. */
  ending: boolean;
  picking: MenuEntry[] | null;
  /** The Unit's info can be opened. */
  info: boolean;
}): Petal[] {
  if (from.picking !== null) return from.picking.map((entry) => ({ kind: "entry", entry }));
  const petals: Petal[] = [];
  if (from.acting) {
    for (const action of from.actions) if (isBuilt(action)) petals.push({ kind: "action", action });
    if (from.ending) petals.push({ kind: "pass" });
  }
  if (from.info) petals.push({ kind: "info" });
  return petals;
}
