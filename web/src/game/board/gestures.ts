// Pointer events to board gestures: tap, pan, pinch, Leading Model drag and ruler. A pure reducer.
import { byId } from "../../data/ids";
import type { Point } from "../../gen/engine";
import type { Hit } from "./hit";

/** Soft limits, CSS px: movement below this is still a tap. */
const tap_slop_px = 6;
const touch_slop_px = 12;
/** Soft limit: two taps this close in time, and in place, are a double tap (ms). */
const double_tap_ms = 350;
/** CSS px: the Leading Model's ghost sits this far above a finger (ADR-0025). */
const drag_offset_touch_px = 48;
/** Soft limit: further pointers are ignored. */
const pointers_max = 2;
/** `PointerEvent.button` values. */
export const left_button = 0;
export const middle_button = 1;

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
  /** `PointerEvent.timeStamp`, ms. */
  time: number;
}

export type GestureEvent =
  | { kind: "down" | "move" | "up"; pointer: Pointer }
  | { kind: "cancel"; id: number }
  /** Esc: give up the running drag. */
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

export interface LeadingModelDrag {
  phase: "move" | "end" | "cancel";
  unit: number;
  /** The index of the Model the drag started on. */
  leading_model: number;
  to: Point;
}

export interface RulerEnds {
  a: Point;
  b: Point;
  a_unit: number | null;
  b_unit: number | null;
}

export type Effect =
  /** `double`: a second tap close to the first, in time. */
  | { kind: "tap"; unit: number | null; world: Point; double: boolean }
  | { kind: "pan"; dx: number; dy: number }
  | { kind: "pinch"; at: ScreenPoint; factor: number; dx: number; dy: number }
  | { kind: "drag"; drag: LeadingModelDrag };

type Mode =
  | { kind: "idle" }
  | { kind: "press"; start: ScreenPoint; hit: Hit | null; slop_px: number }
  | { kind: "pan" }
  | { kind: "drag"; unit: number; leading_model: number; to: Point }
  /** `before` is the reading a pinch gives back. */
  | { kind: "ruler"; before: RulerEnds | null }
  | { kind: "pinch" }
  /** The gesture is over; its pointers do nothing until they all lift. */
  | { kind: "spent" };

export interface GestureState {
  pointers: readonly Pointer[];
  mode: Mode;
  ruler: RulerEnds | null;
  /** The last tap that was not the second of a double; where and when. */
  last_tap: { screen: ScreenPoint; time: number } | null;
}

export interface GestureStep {
  state: GestureState;
  effect: Effect | null;
}

export const idle: GestureState = {
  pointers: [],
  mode: { kind: "idle" },
  ruler: null,
  last_tap: null,
};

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
    const ruler = state.mode.kind === "ruler" ? state.mode.before : state.ruler;
    const last_tap = null;
    return { state: { ...state, pointers, mode: { kind: "pinch" }, ruler, last_tap }, effect };
  }
  const next = (mode: Mode, ruler = state.ruler): GestureStep => ({
    // A press that turns out a drag, pan or ruler ends the pair: only a tap keeps it.
    state: {
      ...state,
      pointers,
      mode,
      ruler,
      last_tap: mode.kind === "press" ? state.last_tap : null,
    },
    effect: null,
  });
  if (pointer.button === middle_button) return next({ kind: "pan" });
  if (pointer.button !== left_button) return next({ kind: "spent" });
  const slop_px = slopOf(pointer);
  const world = context.world(pointer.screen);
  const hit = context.hit(world, slop_px);
  if (!context.ruler_on) return next({ kind: "press", start: pointer.screen, hit, slop_px });
  const at = context.clamp(world);
  const unit = hit?.unit ?? null;
  return next({ kind: "ruler", before: state.ruler }, { a: at, b: at, a_unit: unit, b_unit: unit });
}

function motion(state: GestureState, pointer: Pointer, context: GestureContext): GestureStep {
  const before = byId(state.pointers, pointer.id);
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
    const world = context.clamp(context.world(pointer.screen));
    const double = isDouble(state.last_tap, pointer, mode.slop_px);
    const effect: Effect = { kind: "tap", unit: mode.hit?.unit ?? null, world, double };
    const last_tap = double ? null : { screen: pointer.screen, time: pointer.time };
    return lift({ ...state, last_tap }, pointer.id, effect);
  }
  if (mode.kind === "drag") {
    const { effect } = dragTo(state, mode, pointer, context, "end");
    return lift({ ...state, last_tap: null }, pointer.id, effect);
  }
  if (mode.kind === "ruler") {
    const ruler = ruled(state.ruler, pointer, context);
    return lift({ ...state, ruler, last_tap: null }, pointer.id, null);
  }
  return lift({ ...state, last_tap: null }, pointer.id, null);
}

function isDouble(last: GestureState["last_tap"], pointer: Pointer, slop_px: number): boolean {
  if (last === null || pointer.time - last.time > double_tap_ms) return false;
  const { x, y } = last.screen;
  return Math.hypot(pointer.screen.x - x, pointer.screen.y - y) <= 2 * slop_px;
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
    const pan = { ...state, mode: { kind: "pan" }, last_tap: null } as const;
    return { state: pan, effect: { kind: "pan", dx, dy } };
  }
  const { unit, model: leading_model } = mode.hit;
  const drag = {
    kind: "drag",
    unit,
    leading_model,
    to: context.clamp(context.world(mode.start)),
  } as const;
  return dragTo({ ...state, mode: drag, last_tap: null }, drag, pointer, context, "move");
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
  const { unit, leading_model } = mode;
  return {
    state: { ...state, mode: { ...mode, to } },
    effect: { kind: "drag", drag: { phase, unit, leading_model, to } },
  };
}

function cancelled(mode: Mode): Effect | null {
  if (mode.kind !== "drag") return null;
  const { unit, leading_model, to } = mode;
  return { kind: "drag", drag: { phase: "cancel", unit, leading_model, to } };
}

function ruled(
  ruler: RulerEnds | null,
  pointer: Pointer,
  context: GestureContext,
): RulerEnds | null {
  if (ruler === null) return null;
  const world = context.world(pointer.screen);
  const b_unit = context.hit(world, slopOf(pointer))?.unit ?? null;
  return { ...ruler, b: context.clamp(world), b_unit };
}

function slopOf(pointer: Pointer): number {
  return pointer.type === "touch" ? touch_slop_px : tap_slop_px;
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
