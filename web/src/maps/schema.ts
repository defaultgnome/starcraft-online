// The TS shape of `data/maps/<map>.zon` (Zig `data/map.zig`). Lengths in 1/100 inch.
import type { Battlefield, Point, Segment, TerrainKind } from "../gen/engine";

export type { Point, Segment, TerrainKind };

export const terrain_kinds: readonly TerrainKind[] = ["wall", "platform", "ramp", "grass"];

export interface MapTerrain {
  footprint: Point[];
  size: number;
  kind: TerrainKind;
  /** Index into `MapFile.terrain`. */
  on: number | null;
  access_points: Segment[];
  group: number | null;
  art: string | null;
}

/** Not `Map`: that would shadow JS `Map`. */
export interface MapFile {
  name: string;
  width: number;
  height: number;
  /** Background picture in `data/maps/art/`, stretched over the battlefield. */
  art: string | null;
  terrain: MapTerrain[];
}

/** Whole-line `//` comments, text after `//` with one leading space removed. */
export interface MapComments {
  header: string[];
  /** `terrain[i]`: lines directly above piece i. Same length as `MapFile.terrain`. */
  terrain: string[][];
}

export interface ParsedMap {
  map: MapFile;
  comments: MapComments;
  /** Comments anywhere else; they do not survive a save. */
  dropped_comment_count: number;
}

export interface ZonError {
  message: string;
  /** 1-based. */
  line: number;
  column: number;
}

export type ParseResult = { ok: true; value: ParsedMap } | { ok: false; error: ZonError };

// A map must load where the engine's battlefield is expected (T2's wasm takes `Battlefield`).
const _fits_battlefield = (map: MapFile): Battlefield => map;
