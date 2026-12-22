import { createRoot, createSignal, flush } from "solid-js";
import { expect, test, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { GameView, Move } from "../../gen/engine";
import { toScreen } from "../../maps/page/viewport";
import { toggleTool } from "../tools";
import { createBoard, ghostUnit } from "./board-state";
import { unitAt } from "./test-units";

const map = { width: 4000, height: 3000, terrain: [] };
const units = [unitAt(1, [[100, 100]]), unitAt(2, [[900, 900]])];
const full = { map, units, players: [], decisions: [], removed_terrain: [] } as unknown as GameView;

const one = { first: { x: 100, y: 100 }, step: 25, columns: 1, rows: 1, cells: "#" };

const engine = {
  followerReach: () => ({ ok: { ...one, base: null } }),
  pointTargets: () => ({ ok: { ...one, base: null } }),
  moveReach: (_view: GameView, reach: { unit: number }) =>
    reach.unit === 1
      ? { ok: { first: { x: 100, y: 100 }, step: 25, columns: 1, rows: 1, cells: "#" } }
      : { failure: "No such reach." },
} as unknown as Engine;

function setup() {
  return createRoot((dispose) => {
    const [view, setView] = createSignal(full);
    const board = createBoard({ view, engine: () => engine, name: (unit) => `${unit.id}` });
    return { board, setView, dispose };
  });
}

test("a selection of a Unit that left the board reads as none", () => {
  const { board, setView, dispose } = setup();
  board.select(2);
  board.setSightTarget(2);
  flush();
  expect(board.selected()).toBe(2);
  setView({ ...full, units: [units[0] ?? unitAt(1, [])] });
  flush();
  expect(board.selected()).toBeNull();
  expect(board.sightTarget()).toBeNull();
  dispose();
});

test("the shading follows the reach, and a refusal is the board's failure", () => {
  const { board, dispose } = setup();
  expect(board.shading().kind).toBe("waiting");
  board.setReach({
    unit: 1,
    leader: 0,
    distance: null,
    facing: null,
    ability: null,
    close_ranks: false,
    charge_targets: [],
  });
  flush();
  // Grown from the one legal centre to the Leading Model's whole Base.
  const shading = board.shading();
  expect(shading.kind === "ok" && shading.value.columns).toBeGreaterThan(1);
  expect(board.failure()).toBeNull();
  board.setReach({
    unit: 2,
    leader: 0,
    distance: null,
    facing: null,
    ability: null,
    close_ranks: false,
    charge_targets: [],
  });
  flush();
  expect(board.failure()).toBe("No such reach.");
  dispose();
});

test("hand placements go when the draft is replaced or cleared", () => {
  const { board, dispose } = setup();
  const move = {
    kind: "move" as const,
    unit: 1,
    leader: 0,
    to: { x: 5, y: 5 },
    waypoints: null,
    charge_targets: [],
    ability: null,
    facing: null,
  };
  board.setDraft({ ...move, distance: null });
  board.setPlaced([{ model: 1, at: { x: 9, y: 9 } }]);
  flush();
  expect(board.placed()).toHaveLength(1);
  board.setDraft(null);
  flush();
  expect(board.placed()).toEqual([]);
  dispose();
});

test("the sight target is cleared by a new selection and by the line of sight tool", () => {
  const { board, dispose } = setup();
  board.select(1);
  board.setSightTarget(2);
  flush();
  expect(board.sightTarget()).toBe(2);
  board.select(2);
  flush();
  expect(board.sightTarget()).toBeNull();
  for (const _turn of ["on", "off"]) {
    board.setSightTarget(1);
    flush();
    toggleTool("line_of_sight");
    flush();
    expect(board.sightTarget()).toBeNull();
  }
  dispose();
});

test("a resize refits until the camera is moved, and again after a fit", () => {
  const { board, dispose } = setup();
  const scale = () => {
    flush();
    return board.camera().scale;
  };
  board.resize(848, 648);
  expect(scale()).toBe(0.2);
  board.resize(848, 348);
  expect(scale()).toBe(0.1);
  board.setCamera((camera) => ({ ...camera, scale: 0.5 }));
  board.resize(848, 648);
  expect(scale()).toBe(0.5);
  board.fit();
  board.resize(848, 348);
  expect(scale()).toBe(0.1);
  dispose();
});

test("a Unit in Reserves can be selected, but sees and reaches nothing", () => {
  const { board, setView, dispose } = setup();
  const reserved = unitAt(3, [], { deployed: false });
  const destroyed = unitAt(4, [], { destroyed: true });
  setView({ ...full, units: [...units, reserved, destroyed] });
  board.select(3);
  board.setReach({
    unit: 3,
    leader: 0,
    distance: null,
    facing: null,
    ability: null,
    close_ranks: false,
    charge_targets: [],
  });
  flush();
  expect(board.selected()).toBe(3);
  expect(board.observer()).toBeNull();
  expect(board.reach()).toBeNull();
  board.select(4);
  flush();
  expect(board.selected()).toBeNull();
  dispose();
});

test("a map of another size refits without an untracked read", () => {
  const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
  const { board, setView, dispose } = setup();
  board.resize(800, 600);
  flush();
  const before = board.camera().scale;
  setView({ ...full, map: { ...map, width: 8000, height: 6000 } });
  flush();
  expect(board.camera().scale).toBeLessThan(before);
  expect(warn).not.toHaveBeenCalled();
  warn.mockRestore();
  dispose();
});

const columnsOf = (shading: { kind: string; value?: { columns: number } }) =>
  shading.kind === "ok" ? shading.value?.columns : undefined;

test("a follower's spots are drawn grown while the shading to snap to stays raw", () => {
  const { board, dispose } = setup();
  const move: Move = {
    kind: "charge",
    unit: 1,
    leader: 0,
    to: { x: 100, y: 100 },
    waypoints: null,
    distance: null,
    charge_targets: [],
    ability: null,
    facing: null,
  };
  board.setFollowerAim({ move, placed: [], model: 0 });
  flush();
  expect(columnsOf(board.shading())).toBe(1);
  expect(columnsOf(board.scene().shading)).toBeGreaterThan(1);
  dispose();
});

test("a point aim grows only where a body lands, and a move's shading is grown once", () => {
  const { board, dispose } = setup();
  const aim = {
    unit: 1,
    owner: { unit: 1 },
    ability: "holo_decoy",
    option: 0,
    targets: [],
    facings: [],
  };
  board.setPointAim(aim as never);
  flush();
  // A blast: nothing stands at the point.
  expect(columnsOf(board.scene().shading)).toBe(1);
  board.setPointAim(aim as never, { circle: { radius: 160 } });
  flush();
  expect(columnsOf(board.shading())).toBe(1);
  expect(columnsOf(board.scene().shading)).toBeGreaterThan(1);
  board.setPointAim(null);
  board.setReach({
    unit: 1,
    leader: 0,
    distance: null,
    facing: null,
    ability: null,
    close_ranks: false,
    charge_targets: [],
  });
  flush();
  expect(columnsOf(board.scene().shading)).toBe(columnsOf(board.shading()));
  dispose();
});

test("a Unit arriving from Reserves keeps its draft, its ghosts and its shading", () => {
  const reserve = unitAt(7, [], { deployed: false });
  const arriving = unitAt(
    7,
    [
      [-1e6, -1e6],
      [-1e6, -1e6],
    ],
    { owner: 0 },
  );
  const withReserve = { ...full, units: [...units, reserve] } as GameView;
  const deploy = { via: { entry_edge: {} }, from: { x: 300, y: -50 } } as const;
  const move: Move = {
    kind: "move",
    unit: 7,
    leader: 0,
    to: { x: 300, y: 100 },
    waypoints: null,
    distance: null,
    charge_targets: [],
    ability: null,
    facing: null,
  };
  const previewMove = vi.fn(() => ({
    ok: {
      check: { problem: null, path: [], length: 150 },
      spots: [{ model: 1, at: { x: 380, y: 100 }, in_coherency: true, facing: 0 }],
      followers_check: null,
      snapped: null,
      reach: null,
    },
  }));
  const deployReach = vi.fn(() => ({ ok: one }));
  const engine = { previewMove, deployReach, checkMove: () => ({ ok: {} }) } as unknown as Engine;
  const made = createRoot((dispose) => {
    const [view] = createSignal(withReserve);
    const board = createBoard({ view, engine: () => engine, name: (unit) => `${unit.id}` });
    return { board, dispose };
  });
  const { board } = made;
  board.setDraft(move, deploy);
  flush();
  // Not arriving: a Unit in Reserves is no pick.
  expect(board.draft()).toBeNull();
  board.setArriving(arriving);
  board.setDraft(move, deploy);
  flush();
  expect(board.draft()).toEqual(move);
  expect(board.unitOf(7)).toBe(arriving);
  expect(board.unitOf(1)).toBe(units[0]);
  expect(board.preview().kind).toBe("ok");
  expect(previewMove).toHaveBeenLastCalledWith(withReserve, move, [], deploy);
  // The Leading Model at its end, the other where the engine would set it.
  const preview = board.preview();
  expect(ghostUnit(preview, board)[0]?.models.map((model) => model.position)).toEqual([
    { x: 300, y: 100 },
    { x: 380, y: 100 },
  ]);
  // The Leading Model's spots are drawn grown by the stand-in's Base.
  board.setDeployReach({ unit: 7, via: deploy.via, leader: 0, facing: null });
  flush();
  expect(deployReach).toHaveBeenCalled();
  expect(columnsOf(board.shading())).toBe(1);
  expect(columnsOf(board.scene().shading)).toBeGreaterThan(1);
  board.setDraft(null);
  flush();
  expect(board.deploying()).toBeNull();
  made.dispose();
});

test("the acting Unit's real Models are not the arriving stand-in's, which has its id", () => {
  const { board, dispose } = setup();
  const at = toScreen(board.camera(), { x: 100, y: 100 });
  expect(board.unitAt(at)).toBe(1);
  board.setArriving(unitAt(1, [[1500, 1500]]));
  flush();
  expect(board.unitAt(at)).toBeNull();
  dispose();
});
