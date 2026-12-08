import { createRoot, createSignal, flush } from "solid-js";
import { describe, expect, it, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { ActionKind, Command, Decision, GameView, Move, Unit } from "../../gen/engine";
import type { BoardModel, MovePreview } from "../board/board-state";
import { unitAt } from "../board/test-units";
import { createPlay } from "./play-state";
import { activation } from "./test-decisions";

const units = [
  unitAt(5, [[500, 500]]),
  unitAt(2, [[900, 900]]),
  unitAt(3, [[100, 100]], { owner: 1 }),
  unitAt(7, [[200, 200]]),
];
const viewOf = (decision: Decision) =>
  ({ decisions: [decision], units, map: { width: 4000, height: 3000 } }) as unknown as GameView;

interface Setup {
  legal?: Partial<Record<number, ActionKind[]>>;
  lost?: number[];
  problem?: MovePreview["check"]["problem"];
  seat?: number;
  /** The Leading Model has no legal end within reach. */
  trapped?: boolean;
}

function setup(options: Setup = {}) {
  const legal = options.legal ?? { 5: ["move", "disengage", "hold"], 2: ["move", "hold"] };
  const sent: Command[] = [];
  const engine = {
    legalActions: (_: GameView, unit: number) => ({ ok: legal[unit] ?? [] }),
    moveReach: () => ({ ok: { cells: options.trapped ? "..." : ".#." } }),
  } as unknown as Engine;
  const made = createRoot((dispose) => {
    const [selected, setSelected] = createSignal<number | null>(null, { ownedWrite: true });
    const [draft, setDraft] = createSignal<Move | null>(null, { ownedWrite: true });
    const [view, setView] = createSignal(viewOf(activation()));
    const board = {
      selected,
      select: vi.fn((unit: number | null) => void setSelected(unit)),
      setReach: vi.fn(),
      setDraft: vi.fn((move: Move | null) => void setDraft(move)),
      preview: () => {
        const move = draft();
        if (move === null) return { kind: "waiting" };
        const check = { problem: options.problem ?? null, path: [], length: 540 };
        return { kind: "ok", value: { move, check, followers: [], lost: options.lost ?? [] } };
      },
    };
    const play = createPlay({
      view,
      seat: () => options.seat ?? 0,
      engine: () => engine,
      content: () => ({ units: [] }) as unknown as ContentData,
      open: () => true,
      send: (command) => sent.push(command),
      board: board as unknown as BoardModel,
    });
    return { play, board, setView, dispose };
  });
  flush();
  const act = (run: () => void) => {
    run();
    flush();
  };
  const pick = (unit: number) => act(() => made.play.tap(unit, { x: 0, y: 0 }));
  return { ...made, sent, act, pick };
}

const drag = (to: number, leading_model = 0, phase: "move" | "cancel" = "move") => ({
  phase,
  unit: 5,
  leading_model,
  to: { x: to, y: to },
});

describe("activation", () => {
  it("lists the selected Unit's actions only when the decision is yours", () => {
    const mine = setup();
    expect(mine.play.actions()).toEqual([]);
    mine.pick(5);
    expect(mine.play.actions()).toEqual(["move", "disengage", "hold"]);
    mine.dispose();
    const theirs = setup({ seat: 1 });
    theirs.pick(5);
    expect(theirs.play.actions()).toEqual([]);
    theirs.dispose();
  });

  it("cycles own Units that can act, by id, wrapping", () => {
    const { play, board, act, dispose } = setup();
    for (const step of [1, 1, 1, -1] as const) act(() => play.cycle(step));
    expect(board.select.mock.calls.map(([unit]) => unit)).toEqual([2, 5, 2, 5]);
    dispose();
  });

  it("cycles own deployed Units when none can act", () => {
    const { play, board, act, dispose } = setup({ legal: {} });
    act(() => play.cycle(-1));
    expect(board.select).toHaveBeenLastCalledWith(7);
    dispose();
  });

  it("chooses a sole action on select, and unstages it on leaving", () => {
    const { play, pick, dispose } = setup({ legal: { 5: ["hold"] } });
    pick(5);
    expect(play.action()).toBe("hold");
    expect(play.staged()).toEqual({ kind: "hold", unit: 5 });
    pick(2);
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("shades the reach once, and again only for another Leading Model", () => {
    const { play, board, pick, act, dispose } = setup();
    pick(5);
    act(() => play.chooseAction("move"));
    board.setReach.mockClear();
    act(() => play.drag(drag(600)));
    act(() => play.drag(drag(700)));
    expect(board.setReach).not.toHaveBeenCalled();
    act(() => play.drag(drag(700, 1)));
    expect(board.setReach.mock.calls).toEqual([[{ unit: 5, leader: 1, distance: null }]]);
    expect(play.staged()).toEqual({ kind: "move", unit: 5, leader: 1, to: { x: 700, y: 700 } });
    expect(play.preview()).toEqual({ lines: ['Move 5.40"'], ready: true, lost: [] });
    act(() => play.drag(drag(700, 1, "cancel")));
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("lets only the selected Unit be dragged, and only for a path", () => {
    const { play, pick, act, dispose } = setup();
    const [marines, other] = units as [Unit, Unit];
    pick(5);
    expect(play.draggable(marines)).toBe(false);
    act(() => play.chooseAction("hold"));
    expect(play.draggable(marines)).toBe(false);
    act(() => play.chooseAction("move"));
    expect(play.draggable(marines)).toBe(true);
    expect(play.draggable(other)).toBe(false);
    dispose();
  });

  it("stages a tap on empty board as the end, in whole units on the map", () => {
    const { play, pick, act, dispose } = setup();
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.tap(null, { x: 5000.4, y: 12.6 }));
    expect(play.staged()).toEqual({ kind: "move", unit: 5, leader: 0, to: { x: 4000, y: 13 } });
    dispose();
  });

  it("is not ready on a move the engine refuses, and says why", () => {
    const { play, sent, pick, act, dispose } = setup({ problem: "too_far" });
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.drag(drag(600)));
    expect(play.preview().ready).toBe(false);
    expect(play.preview().lines).toEqual(['Move 5.40"', "That is further than the Unit's Speed."]);
    act(play.confirm);
    expect(sent).toEqual([]);
    dispose();
  });

  it("warns before Models are lost, and sends only once accepted (C7)", () => {
    const { play, sent, pick, act, dispose } = setup({ lost: [1, 2] });
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.drag(drag(600)));
    act(play.confirm);
    expect(play.warning()).toEqual({ unit: "a Unit", count: 2, failed: false });
    expect(sent).toEqual([]);
    act(play.dismiss);
    expect(play.warning()).toBeNull();
    act(play.confirm);
    act(play.accept);
    expect(sent).toHaveLength(1);
    expect(play.warning()).toBeNull();
    dispose();
  });

  it("offers a trapped Disengage in place, behind a removal warning (R-063)", () => {
    const { play, sent, pick, act, dispose } = setup({ trapped: true, problem: "end_illegal" });
    pick(5);
    act(() => play.chooseAction("disengage"));
    const in_place = { kind: "disengage", unit: 5, leader: 0, to: { x: 500, y: 500 } };
    expect(play.staged()).toEqual(in_place);
    expect(play.preview()).toMatchObject({ ready: true, lost: [0] });
    act(play.confirm);
    expect(play.warning()).toEqual({ unit: "a Unit", count: 1, failed: true });
    expect(sent).toEqual([]);
    act(play.accept);
    expect(sent).toMatchObject([{ disengage: { unit: 5, to: { x: 500, y: 500 } } }]);
    dispose();
  });

  it("lets a trapped Disengage still be aimed, as the reach may miss an end", () => {
    const { play, pick, act, dispose } = setup({ trapped: true, problem: "end_illegal" });
    pick(5);
    act(() => play.chooseAction("disengage"));
    act(() => play.drag(drag(600)));
    expect(play.staged()).toMatchObject({ to: { x: 600, y: 600 } });
    expect(play.preview()).toMatchObject({ ready: false, lost: [] });
    expect(play.preview().failed).toBeUndefined();
    act(() => play.drag(drag(500)));
    expect(play.preview()).toMatchObject({ ready: true, lost: [0], failed: true });
    dispose();
  });

  it("does not stage a Disengage in place while there is a way out", () => {
    const { play, pick, act, dispose } = setup();
    pick(5);
    act(() => play.chooseAction("disengage"));
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("drops the action on Cancel, Pass, another Unit and a new view", () => {
    const { play, setView, pick, act, dispose } = setup();
    const drops = [
      play.cancel,
      play.pass,
      () => play.tap(2, { x: 0, y: 0 }),
      () => void setView(viewOf(activation())),
    ];
    for (const drop of drops) {
      pick(5);
      act(() => play.chooseAction("move"));
      act(drop);
      expect(play.action()).toBeNull();
      expect(play.draggable(units[0] as Unit)).toBe(false);
    }
    dispose();
  });
});
