// The editor's document: pieces with stable ids, converted to and from the file's shape.
import { byId } from "../../data/ids";
import type { MapComments, MapFile, MapTerrain, ParsedMap, Point, Segment } from "../schema";
import type { TerrainKind } from "../schema";
import { assert } from "./assert";

export type PieceId = number; // stable for the session, never written

/** The number a player sees for a piece: its place in the list, as in problems and file text. */
export function pieceNumber(state: EditorState, id: PieceId): number {
  return state.pieces.findIndex((piece) => piece.id === id);
}

export interface Piece {
  id: PieceId;
  /** Always whole numbers; positive winding once committed. */
  footprint: Point[];
  size: number;
  kind: TerrainKind;
  on: PieceId | null;
  /** Exactly on an edge (see access.ts). */
  access_points: Segment[];
  /** Session group id; renumbered on save. */
  group: number | null;
  art: string | null;
  comment: string[];
}

export interface EditorState {
  name: string;
  width: number;
  height: number;
  /** Background picture name, as `MapFile.art`. */
  art: string | null;
  /** Order is file order and the draw tiebreak. */
  pieces: Piece[];
  next_id: PieceId;
  next_group: number;
  header_comment: string[];
}

export interface PieceProps {
  kind: TerrainKind;
  size: number;
}

export interface BattlefieldPreset {
  id: "standard" | "skirmish";
  label: string;
  width: number;
  height: number;
}

export const battlefield_presets: readonly BattlefieldPreset[] = [
  { id: "standard", label: "Standard 54 x 36 in", width: 5400, height: 3600 },
  { id: "skirmish", label: "Skirmish 36 x 36 in", width: 3600, height: 3600 },
];

export const piece_props_default: PieceProps = { kind: "wall", size: 2 };

export function emptyState(name: string, width: number, height: number): EditorState {
  return {
    name,
    width,
    height,
    art: null,
    pieces: [],
    next_id: 0,
    next_group: 0,
    header_comment: [],
  };
}

const group_max = 65535;

/** Problems read like "piece 3: on = 9 names no piece; cleared". Load never fails on rules. */
export function fromMapFile(parsed: ParsedMap): { state: EditorState; problems: string[] } {
  const { map, comments } = parsed;
  const problems: string[] = [];
  const pieces: Piece[] = map.terrain.map((terrain, index) => {
    const comment = comments.terrain[index] ?? [];
    return pieceFromTerrain(terrain, index, map.terrain.length, comment, problems);
  });
  let next_group = 0;
  for (const piece of pieces)
    if (piece.group !== null) next_group = Math.max(next_group, piece.group + 1);
  const state: EditorState = {
    name: map.name,
    width: map.width,
    height: map.height,
    art: map.art,
    pieces,
    next_id: pieces.length,
    next_group,
    header_comment: [...comments.header],
  };
  return { state, problems };
}

function pieceFromTerrain(
  terrain: MapTerrain,
  index: number,
  count: number,
  comment: string[],
  problems: string[],
): Piece {
  let on = terrain.on;
  if (on !== null && (!Number.isInteger(on) || on < 0 || on >= count || on === index)) {
    problems.push(`piece ${index}: on = ${on} names no other piece; cleared`);
    on = null;
  }
  let group = terrain.group;
  if (group !== null && (!Number.isInteger(group) || group < 0 || group > group_max)) {
    problems.push(`piece ${index}: group = ${group} is not 0 to ${group_max}; cleared`);
    group = null;
  }
  return {
    id: index,
    footprint: terrain.footprint.map((p) => ({ x: p.x, y: p.y })),
    size: terrain.size,
    kind: terrain.kind,
    on,
    access_points: terrain.access_points.map((s) => ({
      a: { x: s.a.x, y: s.a.y },
      b: { x: s.b.x, y: s.b.y },
    })),
    group,
    art: terrain.art,
    comment: [...comment],
  };
}

/** `on` becomes an index; groups are renumbered 0.. in order of first use. */
export function toMapFile(state: EditorState): { map: MapFile; comments: MapComments } {
  const index_of = new Map<PieceId, number>();
  for (const [index, piece] of state.pieces.entries()) index_of.set(piece.id, index);
  const group_of = new Map<number, number>();
  const terrain: MapTerrain[] = state.pieces.map((piece) => {
    let group: number | null = null;
    if (piece.group !== null) {
      if (!group_of.has(piece.group)) group_of.set(piece.group, group_of.size);
      group = group_of.get(piece.group) ?? null;
    }
    return {
      footprint: piece.footprint.map((p) => ({ x: p.x, y: p.y })),
      size: piece.size,
      kind: piece.kind,
      on: piece.on === null ? null : (index_of.get(piece.on) ?? null),
      access_points: piece.access_points.map((s) => ({
        a: { x: s.a.x, y: s.a.y },
        b: { x: s.b.x, y: s.b.y },
      })),
      group,
      art: piece.art,
    };
  });
  const { name, width, height, art } = state;
  const map: MapFile = { name, width, height, art, terrain };
  const comments: MapComments = {
    header: [...state.header_comment],
    terrain: state.pieces.map((piece) => [...piece.comment]),
  };
  return { map, comments };
}

/** The piece with `id`; it must exist. */
export function pieceById(state: EditorState, id: PieceId): Piece {
  const piece = byId(state.pieces, id);
  assert(piece !== undefined, `piece ${id} exists`);
  return piece;
}
