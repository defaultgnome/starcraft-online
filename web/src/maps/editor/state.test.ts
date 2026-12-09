import { describe, expect, it } from "vitest";
import type { MapComments, MapFile, MapTerrain, ParsedMap } from "../schema";
import { fromMapFile, toMapFile } from "./state";
import { rect } from "./test-helpers";

function terrain(patch: Partial<MapTerrain> = {}): MapTerrain {
  return {
    footprint: rect(0, 0, 100, 100),
    size: 2,
    kind: "platform",
    on: null,
    access_points: [],
    group: null,
    art: null,
    ...patch,
  };
}

function parsed(pieces: MapTerrain[], comments?: Partial<MapComments>): ParsedMap {
  const map: MapFile = { name: "Map", width: 5400, height: 3600, art: "bg.png", terrain: pieces };
  return {
    map,
    comments: {
      header: [],
      terrain: pieces.map(() => []),
      ...comments,
    },
    dropped_comment_count: 0,
  };
}

describe("fromMapFile / toMapFile", () => {
  it("round-trips, renumbering groups in order of first use", () => {
    const input = parsed(
      [terrain({ group: 7 }), terrain({ on: 0 }), terrain({ group: 3 }), terrain({ group: 7 })],
      { header: ["Top"], terrain: [["a"], [], ["b", "c"], []] },
    );
    const { state, problems } = fromMapFile(input);
    expect(problems).toEqual([]);
    expect(state.pieces.map((p) => p.id)).toEqual([0, 1, 2, 3]);
    expect(state.next_id).toBe(4);
    expect(state.next_group).toBe(8);
    const out = toMapFile(state);
    expect(out.map.terrain.map((t) => t.group)).toEqual([0, null, 1, 0]);
    expect(out.map.terrain[1]?.on).toBe(0);
    expect(out.comments).toEqual(input.comments);
    expect(out.map.art).toBe("bg.png");
  });

  it("writes `on` as an index after a piece before it is gone", () => {
    const { state } = fromMapFile(parsed([terrain(), terrain(), terrain({ on: 1 })]));
    const without_first = { ...state, pieces: state.pieces.slice(1) };
    expect(toMapFile(without_first).map.terrain.map((t) => t.on)).toEqual([null, 0]);
  });

  it("clears an out-of-range `on` or group with a problem, never failing", () => {
    const { state, problems } = fromMapFile(
      parsed([terrain({ on: 9 }), terrain({ on: 1 }), terrain({ group: 70000 })]),
    );
    expect(problems).toEqual([
      "piece 0: on = 9 names no other piece; cleared",
      "piece 1: on = 1 names no other piece; cleared",
      "piece 2: group = 70000 is not 0 to 65535; cleared",
    ]);
    expect(state.pieces.map((p) => [p.on, p.group])).toEqual([
      [null, null],
      [null, null],
      [null, null],
    ]);
  });

  it("copies rather than shares the file's arrays", () => {
    const input = parsed([terrain()]);
    const { state } = fromMapFile(input);
    expect(state.pieces[0]?.footprint).not.toBe(input.map.terrain[0]?.footprint);
  });
});
