// The canvas gesture reducer: pointer input in, the next gesture and (on release) a commit out.
// Pure, so the whole drawing flow is tested without a canvas. The page owns the signals.
import { byId } from "../../data/ids";
import { constrainAccessPoint } from "../editor/access";
import { at } from "../editor/assert";
import { boundingBox, clampToRect, snapToGrid, type Loose } from "../editor/geometry";
import { accessPointAt, edgeAt, nearestVertex, pieceAt, vertexAt } from "../editor/hit";
import {
  addAccessPoint,
  addPolygon,
  addRectangle,
  moveVertex,
  movePieces,
  type OpResult,
  rotatePieces,
} from "../editor/ops";
import { addWall } from "../editor/wall";
import { expandSelection, groupMembers } from "../editor/stack";
import { type EditorState, type PieceId, type PieceProps, pieceById } from "../editor/state";
import type { Point } from "../schema";

export type Tool = "select" | "polygon" | "rectangle" | "rotate" | "access";

export type Gesture =
  | { kind: "idle" }
  | { kind: "polygon"; points: Point[]; hover: Point | null }
  | { kind: "rectangle"; from: Point; to: Point }
  | { kind: "wall"; from: Point; to: Point }
  | {
      kind: "move";
      ids: PieceId[];
      from: Loose;
      delta: Point;
      narrow: PieceId[] | null;
    }
  | { kind: "vertex"; id: PieceId; index: number; to: Point }
  | {
      kind: "rotate";
      ids: PieceId[];
      center: Point;
      start_deg: number;
      degrees: number;
    }
  | { kind: "access"; id: PieceId; edge: number; from: Loose; to: Loose }
  | { kind: "pan"; last_x: number; last_y: number };

/** One access point of one piece, picked on the canvas for Delete. */
export interface AccessRef {
  id: PieceId;
  index: number;
}

export interface Context {
  state: EditorState;
  selection: readonly PieceId[];
  tool: Tool;
  /** World units between snap lines. */
  grid: number;
  props: PieceProps;
  /** World units per CSS pixel: converts the pixel hit radii. */
  units_per_px: number;
  access_selected: AccessRef | null;
}

export interface PointerInput {
  world: Loose;
  screen_x: number;
  screen_y: number;
  button: number;
  shift: boolean;
  alt: boolean;
}

export interface Step {
  gesture: Gesture;
  commit?: EditorState;
  selection?: PieceId[];
  access_selected?: AccessRef | null;
  /** One human sentence for a toast. */
  refused?: string;
  /** Screen pixels the view moved by during a pan. */
  pan?: { dx: number; dy: number };
}

const idle: Gesture = { kind: "idle" };
const hit_radius_px = 8;
const rotate_snap_degrees = 15;
const rotate_snap_shift_degrees = 90;
const middle_button = 1;

export function pointerDown(ctx: Context, g: Gesture, input: PointerInput): Step {
  if (input.button === middle_button) {
    return { gesture: { kind: "pan", last_x: input.screen_x, last_y: input.screen_y } };
  }
  if (input.button !== 0) return { gesture: g };
  if (drawsWall(ctx)) return wallDown(ctx, g, input);
  switch (ctx.tool) {
    case "select":
      return selectDown(ctx, input);
    case "polygon":
      return polygonDown(ctx, g, input);
    case "rectangle": {
      const corner = snap(ctx, input.world, []);
      return { gesture: { kind: "rectangle", from: corner, to: corner } };
    }
    case "rotate":
      return rotateDown(ctx, input);
    case "access":
      return accessDown(ctx, input);
  }
}

export function pointerMove(ctx: Context, g: Gesture, input: PointerInput): Step {
  switch (g.kind) {
    case "idle":
      return { gesture: g };
    case "polygon":
      return { gesture: { ...g, hover: snap(ctx, input.world, []) } };
    case "rectangle":
    case "wall":
      return { gesture: { ...g, to: snap(ctx, input.world, []) } };
    case "move": {
      const moved = { x: input.world.x - g.from.x, y: input.world.y - g.from.y };
      const delta = keepInside(ctx.state, g.ids, snapToGrid(moved, ctx.grid));
      return { gesture: { ...g, delta } };
    }
    case "vertex":
      return { gesture: { ...g, to: snap(ctx, input.world, [g.id]) } };
    case "rotate":
      return { gesture: { ...g, degrees: snappedDegrees(g, input) } };
    case "access":
      return { gesture: { ...g, to: input.world } };
    case "pan":
      return {
        gesture: { kind: "pan", last_x: input.screen_x, last_y: input.screen_y },
        pan: { dx: input.screen_x - g.last_x, dy: input.screen_y - g.last_y },
      };
  }
}

export function pointerUp(ctx: Context, g: Gesture, input: PointerInput): Step {
  switch (g.kind) {
    case "move":
    case "vertex":
    case "rotate":
      return finishPreview(ctx, g);
    case "rectangle":
      return finishRectangle(ctx, g, input);
    case "wall":
      return finishWall(ctx, g, input);
    case "access":
      return finishAccess(ctx, g);
    case "polygon":
      return onFirstVertex(ctx, g, input.world) ? closePolygon(ctx, g) : { gesture: g };
    case "pan":
    case "idle":
      return { gesture: idle };
  }
}

/** Enter or double click: commit the outline drawn so far. */
export function closePolygon(ctx: Context, g: Gesture): Step {
  if (g.kind !== "polygon") return { gesture: g };
  if (g.points.length < 3) return { gesture: g, refused: "Too few corners" };
  const result = addPolygon(ctx.state, g.points, ctx.props);
  // A refused outline stays on the canvas so Backspace can fix it.
  if (!result.ok) return { gesture: g, refused: result.reason };
  return { gesture: idle, commit: result.state, selection: result.ids };
}

export function cancelGesture(_g: Gesture): Step {
  return { gesture: idle };
}

export function removeLastVertex(g: Gesture): Step {
  if (g.kind === "wall") return { gesture: idle };
  if (g.kind !== "polygon") return { gesture: g };
  const points = g.points.slice(0, -1);
  return { gesture: points.length === 0 ? idle : { ...g, points } };
}

/** The result of committing the gesture now, for the preview; null when there is none. */
export function previewResult(ctx: Context, g: Gesture): OpResult | null {
  switch (g.kind) {
    case "move":
      return g.delta.x === 0 && g.delta.y === 0
        ? null
        : movePieces(ctx.state, g.ids, g.delta.x, g.delta.y);
    case "vertex":
      return moveVertex(ctx.state, g.id, g.index, g.to);
    case "rotate":
      return g.degrees === 0 ? null : rotatePieces(ctx.state, g.ids, rotationOf(g), ctx.grid);
    default:
      return null;
  }
}

/** The state to draw while dragging: the edit if it is allowed, else the untouched state. */
export function previewState(ctx: Context, g: Gesture): EditorState {
  const result = previewResult(ctx, g);
  return result?.ok ? result.state : ctx.state;
}

/** `ids` that still name a piece of `state`. */
export function pruneSelection(state: EditorState, ids: readonly PieceId[]): PieceId[] {
  return ids.filter((id) => state.pieces.some((piece) => piece.id === id));
}

/** `ref` if its piece and access point still exist in `state`, else null. */
export function pruneAccessSelection(state: EditorState, ref: AccessRef | null): AccessRef | null {
  if (ref === null) return null;
  const owner = byId(state.pieces, ref.id);
  return owner !== undefined && ref.index < owner.access_points.length ? ref : null;
}

export type KeyAction =
  | "tool_select"
  | "tool_polygon"
  | "tool_rectangle"
  | "tool_rotate"
  | "tool_access"
  | "delete"
  | "rotate_cw"
  | "rotate_ccw"
  | "undo"
  | "redo"
  | "save"
  | "close_polygon"
  | "cancel"
  | "remove_last_vertex";

const plain_keys: Record<string, KeyAction> = {
  v: "tool_select",
  p: "tool_polygon",
  b: "tool_rectangle",
  o: "tool_rotate",
  a: "tool_access",
  r: "rotate_cw",
  Delete: "delete",
  Backspace: "remove_last_vertex",
  Enter: "close_polygon",
  Escape: "cancel",
};

/** On a Mac, Cmd is the shortcut key; elsewhere Meta chords belong to the browser. */
export function modifiers(
  event: { ctrlKey: boolean; metaKey: boolean },
  mac: boolean,
): { ctrl: boolean; meta: boolean } {
  return { ctrl: event.ctrlKey || (mac && event.metaKey), meta: !mac && event.metaKey };
}

/** Ctrl and plain keys never mix; typing in a field is left alone except Ctrl+S. */
export function actionForKey(press: {
  key: string;
  ctrl: boolean;
  shift: boolean;
  in_input: boolean;
}): KeyAction | null {
  const key = press.key.length === 1 ? press.key.toLowerCase() : press.key;
  if (press.ctrl) {
    if (key === "s") return "save";
    if (press.in_input) return null;
    if (key === "z") return press.shift ? "redo" : "undo";
    return key === "y" ? "redo" : null;
  }
  if (press.in_input) return null;
  if (key === "r" && press.shift) return "rotate_ccw";
  return plain_keys[key] ?? null;
}

/** Actions a held key must not repeat (delete, turn, undo, save). */
const repeat_blocked = new Set<KeyAction>([
  "delete",
  "remove_last_vertex",
  "rotate_cw",
  "rotate_ccw",
  "undo",
  "redo",
  "save",
]);

/**
 * Whether a key press runs an editor action, and which. DOM facts arrive as plain values.
 * Dialogs own the keyboard while open; Alt and Meta chords belong to the browser; away from the
 * board (a focused button or field) only save, undo and redo still apply.
 */
export function keyPolicy(press: {
  key: string;
  ctrl: boolean;
  shift: boolean;
  alt: boolean;
  meta: boolean;
  repeat: boolean;
  in_input: boolean;
  on_board: boolean;
  dialog_open: boolean;
}): KeyAction | null {
  if (press.dialog_open || press.alt || press.meta) return null;
  const action = actionForKey(press);
  if (action === null) return null;
  const anywhere = action === "save" || action === "undo" || action === "redo";
  if (!press.on_board && !anywhere) return null;
  if (press.repeat && repeat_blocked.has(action)) return null;
  return action;
}

/**
 * Whether Space belongs to the canvas (hold to pan) and must not scroll the page. A focused
 * button or field keeps its Space.
 */
export function spaceStartsPan(press: {
  /** Space is already panning: its key repeats stay with the canvas wherever the pointer goes. */
  held: boolean;
  canvas_focused: boolean;
  canvas_hovered: boolean;
  nothing_focused: boolean;
}): boolean {
  if (press.held) return true;
  return press.canvas_focused || (press.canvas_hovered && press.nothing_focused);
}

// --- select -------------------------------------------------------------------------------

function selectDown(ctx: Context, input: PointerInput): Step {
  const radius = hit_radius_px * ctx.units_per_px;
  for (const id of ctx.selection) {
    const index = vertexAt(pieceById(ctx.state, id), input.world, radius);
    if (index === null) continue;
    const corner = at(pieceById(ctx.state, id).footprint, index);
    return { gesture: { kind: "vertex", id, index, to: { x: corner.x, y: corner.y } } };
  }
  const hit = pieceAt(ctx.state, input.world);
  if (hit === null) return input.shift ? { gesture: idle } : { gesture: idle, selection: [] };
  const members = input.alt ? [hit] : groupMembers(ctx.state, hit);
  const selection = nextSelection(ctx.selection, hit, members, input);
  // Pressing inside a bigger selection keeps it for a drag; a plain click then narrows it.
  const narrows = !input.shift && !input.alt && ctx.selection.includes(hit);
  const gesture: Gesture = selection.includes(hit)
    ? {
        kind: "move",
        ids: selection,
        from: input.world,
        delta: { x: 0, y: 0 },
        narrow: narrows ? [...members] : null,
      }
    : idle;
  return { gesture, selection };
}

function nextSelection(
  current: readonly PieceId[],
  hit: PieceId,
  members: readonly PieceId[],
  input: PointerInput,
): PieceId[] {
  if (input.shift) {
    return current.includes(hit)
      ? current.filter((id) => !members.includes(id))
      : [...new Set([...current, ...members])];
  }
  // Pressing inside the selection keeps it so the whole selection can be dragged.
  return current.includes(hit) && !input.alt ? [...current] : [...members];
}

function finishPreview(ctx: Context, g: Gesture): Step {
  if (g.kind === "move" && g.delta.x === 0 && g.delta.y === 0 && g.narrow !== null) {
    return { gesture: idle, selection: g.narrow };
  }
  const result = previewResult(ctx, g);
  if (result === null) return { gesture: idle };
  if (!result.ok) return { gesture: idle, refused: result.reason };
  return { gesture: idle, commit: result.state };
}

/**
 * `delta`, cut short where the pieces would leave the battlefield, so a drag past an edge leaves
 * them against it. A piece already outside may still move back in, and no further out.
 */
function keepInside(state: EditorState, ids: readonly PieceId[], delta: Point): Point {
  const points = expandSelection(state, ids).flatMap((id) => pieceById(state, id).footprint);
  const { min, max } = boundingBox(points);
  const clamp = (value: number, low: number, high: number) =>
    Math.min(Math.max(value, Math.min(low, 0)), Math.max(high, 0)) + 0;
  return {
    x: clamp(delta.x, -min.x, state.width - max.x),
    y: clamp(delta.y, -min.y, state.height - max.y),
  };
}

// --- polygon and rectangle ------------------------------------------------------------------

function polygonDown(ctx: Context, g: Gesture, input: PointerInput): Step {
  const point = snap(ctx, input.world, []);
  const points = g.kind === "polygon" ? g.points : [];
  // Pressing the first corner adds nothing: the release closes the outline.
  if (onFirstVertex(ctx, g, input.world)) return { gesture: g };
  const last = points.at(-1);
  if (last !== undefined && last.x === point.x && last.y === point.y) {
    return { gesture: { kind: "polygon", points, hover: point } };
  }
  return { gesture: { kind: "polygon", points: [...points, point], hover: point } };
}

/** Three or more corners drawn and `world` within reach of the first. */
function onFirstVertex(ctx: Context, g: Gesture, world: Loose): boolean {
  if (g.kind !== "polygon" || g.points.length < 3) return false;
  const first = at(g.points, 0);
  return Math.hypot(first.x - world.x, first.y - world.y) <= hit_radius_px * ctx.units_per_px;
}

function finishRectangle(
  ctx: Context,
  g: Extract<Gesture, { kind: "rectangle" }>,
  input: PointerInput,
): Step {
  const to = snap(ctx, input.world, []);
  if (g.from.x === to.x || g.from.y === to.y) return { gesture: idle };
  const result = addRectangle(ctx.state, g.from, to, ctx.props);
  if (!result.ok) return { gesture: idle, refused: result.reason };
  return { gesture: idle, commit: result.state, selection: result.ids };
}

// --- wall -----------------------------------------------------------------------------------

/** Walls are two points, whichever drawing tool is on. */
function drawsWall(ctx: Context): boolean {
  return (ctx.tool === "polygon" || ctx.tool === "rectangle") && ctx.props.kind === "wall";
}

function wallDown(ctx: Context, g: Gesture, input: PointerInput): Step {
  const to = snap(ctx, input.world, []);
  return { gesture: { kind: "wall", from: g.kind === "wall" ? g.from : to, to } };
}

/** A release on the first point waits for the second one. */
function finishWall(
  ctx: Context,
  g: Extract<Gesture, { kind: "wall" }>,
  input: PointerInput,
): Step {
  const to = snap(ctx, input.world, []);
  if (g.from.x === to.x && g.from.y === to.y) return { gesture: { ...g, to } };
  const result = addWall(ctx.state, g.from, to, ctx.props);
  if (!result.ok) return { gesture: idle, refused: result.reason };
  return { gesture: idle, commit: result.state, selection: result.ids };
}

// --- rotate ---------------------------------------------------------------------------------

function rotateDown(ctx: Context, input: PointerInput): Step {
  const ids = expandSelection(ctx.state, ctx.selection);
  if (ids.length === 0) return { gesture: idle, refused: "Select something to rotate" };
  const everything = ids.flatMap((id) => pieceById(ctx.state, id).footprint);
  const box = boundingBox(everything);
  // The same centre `rotatePieces` picks, so the preview and the commit turn about one point.
  const center = snapToGrid(
    { x: (box.min.x + box.max.x) / 2, y: (box.min.y + box.max.y) / 2 },
    ctx.grid,
  );
  const start_deg = angleDegrees(center, input.world);
  return { gesture: { kind: "rotate", ids: [...ctx.selection], center, start_deg, degrees: 0 } };
}

function snappedDegrees(g: Extract<Gesture, { kind: "rotate" }>, input: PointerInput): number {
  const step = input.shift ? rotate_snap_shift_degrees : rotate_snap_degrees;
  let turned = angleDegrees(g.center, input.world) - g.start_deg;
  turned = ((((turned + 180) % 360) + 360) % 360) - 180;
  // -180 and 180 are the same turn; keep it positive.
  const snapped = Math.round(turned / step) * step + 0;
  return snapped === -180 ? 180 : snapped;
}

function angleDegrees(center: Loose, p: Loose): number {
  return (Math.atan2(p.y - center.y, p.x - center.x) * 180) / Math.PI;
}

function rotationOf(
  g: Extract<Gesture, { kind: "rotate" }>,
): { quarters: number } | { degrees: number } {
  return g.degrees % 90 === 0 ? { quarters: g.degrees / 90 } : { degrees: g.degrees };
}

// --- access points --------------------------------------------------------------------------

function accessDown(ctx: Context, input: PointerInput): Step {
  const id = ctx.selection.length === 1 ? ctx.selection[0] : undefined;
  const target = id === undefined ? undefined : pieceById(ctx.state, id);
  if (target === undefined || (target.kind !== "platform" && target.kind !== "ramp")) {
    return { gesture: idle, refused: "Select one platform or ramp first" };
  }
  const radius = hit_radius_px * ctx.units_per_px;
  const existing = accessPointAt(target, input.world, radius);
  if (existing !== null) {
    return { gesture: idle, access_selected: { id: target.id, index: existing } };
  }
  const edge = edgeAt(target, input.world, radius);
  if (edge === null) return { gesture: idle, access_selected: null };
  return {
    gesture: { kind: "access", id: target.id, edge, from: input.world, to: input.world },
    access_selected: null,
  };
}

function finishAccess(ctx: Context, g: Extract<Gesture, { kind: "access" }>): Step {
  const piece = pieceById(ctx.state, g.id);
  const segment = constrainAccessPoint(piece.footprint, g.edge, g.from, g.to, ctx.grid);
  if (segment === null) return { gesture: idle };
  const result = addAccessPoint(ctx.state, g.id, segment);
  if (!result.ok) return { gesture: idle, refused: result.reason };
  return { gesture: idle, commit: result.state };
}

// --- snapping -------------------------------------------------------------------------------

/** A neighbouring vertex within 8 px, else the grid; always inside the battlefield. */
function snap(ctx: Context, world: Loose, exclude: readonly PieceId[]): Point {
  const near = nearestVertex(ctx.state, world, hit_radius_px * ctx.units_per_px, exclude);
  const point = near ?? snapToGrid(world, ctx.grid);
  return clampToRect(point, ctx.state.width, ctx.state.height);
}
