// Pointer events to board gestures: tap, pan, pinch, leader drag and ruler. A pure reducer.
import type { Point } from "../../gen/engine";
import type { Hit } from "./hit";

/** Soft limits, CSS px: movement below this is still a tap. */
const tap_slop_px = 6;
const touch_slop_px = 12;
/** CSS px: the Leading Model's ghost sits this far above a finger (ADR-0025). */
const drag_offset_touch_px = 48;
/** Hard limit: further pointers are ignored. */
const pointers_max = 2;
const left_button = 0;
const middle_button = 1;

export interface ScreenPoint {
  x: number;
  y: number;
}

export interface Pointer {
  id: number;
  /** CSS px from the canvas's top left. */
  screen: ScreenPoint;
  button: number;
  type: "mouse" | "touch" | "pen";
}

export type GestureEvent =
  | { kind: "down" | "move" | "up"; pointer: Pointer }
  | { kind: "cancel"; id: number }
  /** Esc: give up the running leader drag. */
  | { kind: "abort" }
  | { kind: "clear_ruler" };

export interface GestureContext {
  ruler_on: boolean;
  /** The Model within `slop_px` of a world point. */
  hit(world: Point, slop_px: number): Hit | null;
  draggable(unit: number): boolean;
  world(screen: ScreenPoint): Point;
  /** To the integer point on the battlefield the engine accepts. */
  clamp(world: Point): Point;
}

export interface LeaderDrag {
  phase: "move" | "end" | "cancel";
  unit: number;
  /** The Model the drag started on: the Leading Model. */
  leader: number;
  to: Point;
}

export interface RulerEnds {
  a: Point;
  b: Point;
  a_unit: number | null;
  b_unit: number | null;
}

export type Effect =
  | { kind: "tap"; unit: number | null; world: Point }
  | { kind: "pan"; dx: number; dy: number }
  | { kind: "pinch"; at: ScreenPoint; factor: number; dx: number; dy: number }
  | { kind: "drag"; drag: LeaderDrag };

type Mode =
  | { kind: "idle" }
  | { kind: "press"; start: ScreenPoint; hit: Hit | null; slop_px: number }
  | { kind: "pan" }
  | { kind: "drag"; unit: number; leader: number; to: Point }
  | { kind: "ruler" }
  | { kind: "pinch" }
  /** The gesture is over; its pointers do nothing until they all lift. */
  | { kind: "spent" };

export interface GestureState {
  pointers: readonly Pointer[];
  mode: Mode;
  ruler: RulerEnds | null;
}

export interface GestureStep {
  state: GestureState;
  effect: Effect | null;
}

export const idle: GestureState = { pointers: [], mode: { kind: "idle" }, ruler: null };

export function gestureStep(
  state: GestureState,
  event: GestureEvent,
  context: GestureContext,
): GestureStep {
  switch (event.kind) {
    case "down":
      return press(state, event.pointer, context);
    case "move":
      return motion(state, event.pointer, context);
    case "up":
      return release(state, event.pointer, context);
    case "cancel":
      return lift(state, event.id, cancelled(state.mode));
    case "abort":
      if (state.mode.kind !== "drag") return { state, effect: null };
      return { state: { ...state, mode: { kind: "spent" } }, effect: cancelled(state.mode) };
    case "clear_ruler": {
      const mode: Mode = state.mode.kind === "ruler" ? { kind: "spent" } : state.mode;
      return { state: { ...state, mode, ruler: null }, effect: null };
    }
  }
}

function press(state: GestureState, pointer: Pointer, context: GestureContext): GestureStep {
  const known = state.pointers.some((other) => other.id === pointer.id);
  if (known || state.pointers.length >= pointers_max) return { state, effect: null };
  const pointers = [...state.pointers, pointer];
  if (pointers.length === 2) {
    const effect = cancelled(state.mode);
    return { state: { ...state, pointers, mode: { kind: "pinch" } }, effect };
  }
  const next = (mode: Mode, ruler = state.ruler): GestureStep => ({
    state: { pointers, mode, ruler },
    effect: null,
  });
  if (pointer.button === middle_button) return next({ kind: "pan" });
  if (pointer.button !== left_button) return next({ kind: "spent" });
  const slop_px = pointer.type === "touch" ? touch_slop_px : tap_slop_px;
  const world = context.world(pointer.screen);
  const hit = context.hit(world, slop_px);
  if (!context.ruler_on) return next({ kind: "press", start: pointer.screen, hit, slop_px });
  const at = context.clamp(world);
  const unit = hit?.unit ?? null;
  return next({ kind: "ruler" }, { a: at, b: at, a_unit: unit, b_unit: unit });
}

function motion(state: GestureState, pointer: Pointer, context: GestureContext): GestureStep {
  const before = state.pointers.find((other) => other.id === pointer.id);
  if (before === undefined) return { state, effect: null };
  const pointers = state.pointers.map((other) => (other.id === pointer.id ? pointer : other));
  const moved = { ...state, pointers };
  const mode = state.mode;
  const dx = pointer.screen.x - before.screen.x;
  const dy = pointer.screen.y - before.screen.y;
  switch (mode.kind) {
    case "press":
      return pastSlop(moved, mode, pointer, context);
    case "pan":
      return { state: moved, effect: { kind: "pan", dx, dy } };
    case "drag":
      return dragTo(moved, mode, pointer, context, "move");
    case "ruler":
      return { state: { ...moved, ruler: ruled(state.ruler, pointer, context) }, effect: null };
    case "pinch":
      return { state: moved, effect: pinched(state.pointers, pointers) };
    default:
      return { state: moved, effect: null };
  }
}

function release(state: GestureState, pointer: Pointer, context: GestureContext): GestureStep {
  if (!state.pointers.some((other) => other.id === pointer.id)) return { state, effect: null };
  const mode = state.mode;
  if (mode.kind === "press") {
    const world = context.world(pointer.screen);
    const effect: Effect = { kind: "tap", unit: mode.hit?.unit ?? null, world };
    return lift(state, pointer.id, effect);
  }
  if (mode.kind === "drag") {
    const { effect } = dragTo(state, mode, pointer, context, "end");
    return lift(state, pointer.id, effect);
  }
  if (mode.kind === "ruler") {
    return lift({ ...state, ruler: ruled(state.ruler, pointer, context) }, pointer.id, null);
  }
  return lift(state, pointer.id, null);
}

/** Forgets a pointer. Whatever it was doing is over. */
function lift(state: GestureState, id: number, effect: Effect | null): GestureStep {
  if (!state.pointers.some((other) => other.id === id)) return { state, effect: null };
  const pointers = state.pointers.filter((other) => other.id !== id);
  const mode: Mode = pointers.length === 0 ? { kind: "idle" } : { kind: "spent" };
  return { state: { ...state, pointers, mode }, effect };
}

function pastSlop(
  state: GestureState,
  mode: Extract<Mode, { kind: "press" }>,
  pointer: Pointer,
  context: GestureContext,
): GestureStep {
  const dx = pointer.screen.x - mode.start.x;
  const dy = pointer.screen.y - mode.start.y;
  if (Math.hypot(dx, dy) <= mode.slop_px) return { state, effect: null };
  if (mode.hit === null || !context.draggable(mode.hit.unit)) {
    return { state: { ...state, mode: { kind: "pan" } }, effect: { kind: "pan", dx, dy } };
  }
  const { unit, model: leader } = mode.hit;
  const drag = {
    kind: "drag",
    unit,
    leader,
    to: context.clamp(context.world(mode.start)),
  } as const;
  return dragTo({ ...state, mode: drag }, drag, pointer, context, "move");
}

function dragTo(
  state: GestureState,
  mode: Extract<Mode, { kind: "drag" }>,
  pointer: Pointer,
  context: GestureContext,
  phase: "move" | "end",
): GestureStep {
  const offset = pointer.type === "touch" ? drag_offset_touch_px : 0;
  const to = context.clamp(context.world({ x: pointer.screen.x, y: pointer.screen.y - offset }));
  const { unit, leader } = mode;
  return {
    state: { ...state, mode: { ...mode, to } },
    effect: { kind: "drag", drag: { phase, unit, leader, to } },
  };
}

function cancelled(mode: Mode): Effect | null {
  if (mode.kind !== "drag") return null;
  const { unit, leader, to } = mode;
  return { kind: "drag", drag: { phase: "cancel", unit, leader, to } };
}

function ruled(
  ruler: RulerEnds | null,
  pointer: Pointer,
  context: GestureContext,
): RulerEnds | null {
  if (ruler === null) return null;
  const world = context.world(pointer.screen);
  const slop_px = pointer.type === "touch" ? touch_slop_px : tap_slop_px;
  const b_unit = context.hit(world, slop_px)?.unit ?? null;
  return { ...ruler, b: context.clamp(world), b_unit };
}

function pinched(before: readonly Pointer[], after: readonly Pointer[]): Effect | null {
  const was = spread(before);
  const is = spread(after);
  if (was === null || is === null || was.distance === 0) return null;
  return {
    kind: "pinch",
    at: is.middle,
    factor: is.distance / was.distance,
    dx: is.middle.x - was.middle.x,
    dy: is.middle.y - was.middle.y,
  };
}

function spread(pointers: readonly Pointer[]): { middle: ScreenPoint; distance: number } | null {
  const [first, second] = pointers;
  if (first === undefined || second === undefined) return null;
  const a = first.screen;
  const b = second.screen;
  return {
    middle: { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 },
    distance: Math.hypot(b.x - a.x, b.y - a.y),
  };
}
