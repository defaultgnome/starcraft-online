import { createEffect, createRoot, createSignal, flush } from "solid-js";
import { describe, expect, it, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type {
  ActionKind,
  Command,
  Decision,
  DeployCheck,
  GameView,
  Move,
  Point,
  Unit,
} from "../../gen/engine";
import type { HandPlaced } from "../board/board-queries";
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
const viewOf = (decision: Decision, extra: Unit[] = [], colour: "red" | null = "red") =>
  ({
    decisions: [decision],
    units: [...units, ...extra],
    map: { width: 4000, height: 3000 },
    deployment: "acropolis",
    players: [{ colour }, { colour: "blue" }],
  }) as unknown as GameView;
const content = {
  units: [
    {
      id: "marine",
      name: "Marine",
      base_diameter_mm: 32,
      base_shape: { round: {} },
      speed_inches: 6,
    },
    {
      id: "hydralisk",
      name: "Hydralisk",
      base_diameter_mm: 50,
      base_shape: { oval: { width_mm: 20 } },
      speed_inches: 6,
    },
    {
      id: "marauder",
      name: "Marauder",
      base_diameter_mm: 32,
      base_shape: { round: {} },
      speed_inches: 3,
    },
  ],
  deployment_cards: [
    {
      id: "acropolis",
      entry_edges: [{ colour: "red", side: "top", from_inches: 6, to_inches: 18 }],
    },
  ],
} as unknown as ContentData;
const deployStart = { x: 900, y: -63 };
const reserve = unitAt(4, [], { deployed: false, profile: "marine", effects: [] });

interface Setup {
  legal?: Partial<Record<number, ActionKind[]>>;
  lost?: number[];
  handProblem?: "end_illegal" | "not_in_coherency";
  problem?: MovePreview["check"]["problem"];
  seat?: number;
  /** Units added to the four on the board. */
  extra?: Unit[];
  /** The player's Colour: red has the top edge. */
  colour?: "red" | null;
  /** The Leading Model has no legal end within reach. */
  trapped?: boolean;
  /** The board keeps the Models put down by hand, and the engine takes them. */
  handManual?: boolean;
  /** What the engine says of a Deploy; by default a 4" reach from an Entry Edge start. */
  deploy?: DeployCheck;
}

function setup(options: Setup = {}) {
  const legal = options.legal ?? { 5: ["move", "disengage", "hold"], 2: ["move", "hold"] };
  const sent: Command[] = [];
  const engine = {
    legalActions: (_: GameView, unit: number) => ({ ok: legal[unit] ?? [] }),
    moveReach: () => ({ ok: { cells: options.trapped ? "..." : ".#." } }),
    checkMove: () => ({ ok: { problem: null, path: [], length: 540 } }),
    checkDeploy: (_: GameView, _unit: number, at: Point) => ({
      ok: options.deploy ?? { from: deployStart, length: at.y + 63, reach: 400, within: true },
    }),
    placeFollowers: () => ({ ok: [{ model: 1, at: null, in_coherency: false }] }),
    checkFollowers: () => ({ ok: { problem: null } }),
  } as unknown as Engine;
  let placed: HandPlaced[] = [];
  const made = createRoot((dispose) => {
    const [selected, setSelected] = createSignal<number | null>(null, { ownedWrite: true });
    const [draft, setDraft] = createSignal<Move | null>(null, { ownedWrite: true });
    const [view, setView] = createSignal(viewOf(activation(), options.extra, options.colour));
    const board = {
      selected,
      select: vi.fn((unit: number | null) => void setSelected(unit)),
      observer: () => null,
      setReach: vi.fn(),
      setDeployPick: vi.fn(),
      setMarked: vi.fn(),
      setBlast: vi.fn(),
      setSpot: vi.fn(),
      setGhosts: vi.fn(),
      setDraft: vi.fn((move: Move | null) => void setDraft(move)),
      setPlaced: vi.fn((next: HandPlaced[]) => {
        placed = next;
      }),
      preview: () => {
        const move = draft();
        if (move === null) return { kind: "waiting" };
        const check = { problem: options.problem ?? null, path: [], length: 540 };
        const lost = options.lost ?? [];
        const rest = {
          followers: [],
          manual: options.handManual ? placed.map((hand) => hand.at) : [],
          manual_facings: options.handManual ? placed.map((hand) => hand.facing ?? 0) : [],
          hand_problem: options.handProblem ?? null,
          placed: [],
        };
        return { kind: "ok", value: { move, check, lost, ...rest } };
      },
    };
    const play = createPlay({
      view,
      seat: () => options.seat ?? 0,
      engine: () => engine,
      content: () => content,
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
    expect(board.setReach.mock.calls).toEqual([
      [{ unit: 5, leader: 1, distance: null, facing: null }],
    ]);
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

  it("drags a Model with no place by hand and sends it as the followers (R-001)", () => {
    const { play, board, sent, pick, act, dispose } = setup({ lost: [1] });
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.drag(drag(600)));
    board.setReach.mockClear();
    act(() => play.drag(drag(650, 1)));
    // Model 1 is trailing, so it is placed: the Leading Model stays 0 and the reach is kept.
    expect(board.setReach).not.toHaveBeenCalled();
    expect(board.setPlaced).toHaveBeenLastCalledWith([{ model: 1, at: { x: 650, y: 650 } }]);
    const followers = [{ x: 650, y: 650 }];
    expect(play.staged()).toEqual({
      kind: "move",
      unit: 5,
      leader: 0,
      to: { x: 600, y: 600 },
      followers,
    });
    act(() => play.drag(drag(650, 1, "cancel")));
    expect(play.staged()).toEqual({ kind: "move", unit: 5, leader: 0, to: { x: 600, y: 600 } });
    act(() => play.drag(drag(650, 1)));
    act(() => play.drag(drag(700)));
    expect(board.setPlaced).toHaveBeenLastCalledWith([]);
    act(() => play.drag(drag(650, 1)));
    // This board fake keeps Model 1 lost, so Confirm asks first; the real one does not.
    act(play.confirm);
    act(play.accept);
    expect(sent).toMatchObject([{ move: { followers: [{ x: 650, y: 650 }] } }]);
    dispose();
  });

  it("lets the player accept the removal when a hand placement is refused", () => {
    const { play, sent, pick, act, dispose } = setup({ lost: [1], handProblem: "end_illegal" });
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.drag(drag(600)));
    expect(play.preview()).toMatchObject({ ready: true, lost: [1] });
    expect(play.preview().lines).toContain("A Model cannot end there.");
    act(play.confirm);
    act(play.accept);
    expect(sent).toMatchObject([{ move: { followers: [] } }]);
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

  it("warns before an ability's move removes Models, as for any move (C7)", () => {
    const { play, board, sent, act, dispose } = setup({ lost: [1] });
    const to = { x: 600, y: 600 };
    const move = {
      unit: 5,
      leader: 0,
      to,
      waypoints: null,
      distance: null,
      charge_targets: [],
      ability: null,
      facing: null,
    };
    const path = {
      leader: 0,
      to,
      waypoints: [],
      followers: [],
      facing: null,
      follower_facings: [],
    };
    const priced = { unit: 5, ability: "orders" as const, targets: [], payment: [], discounts: [] };
    act(() => board.setDraft(move));
    act(() => play.stage({ kind: "use_ability", ...priced, owner: { unit: 5 }, option: 0, path }));
    expect(play.preview().lost).toEqual([1]);
    act(play.confirm);
    expect(play.warning()).toEqual({ unit: "a Unit", count: 1, failed: false });
    expect(sent).toEqual([]);
    act(play.accept);
    expect(sent).toHaveLength(1);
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

describe("Deploy", () => {
  const options = { extra: [reserve], legal: { 4: ["deploy"] as ActionKind[] } };
  const lines = [{ a: { x: 600, y: -63 }, b: { x: 1800, y: -63 } }];
  const edge = { a: { x: 600, y: 0 }, b: { x: 1800, y: 0 } };
  const reach = { lines, distance: 400 };
  const from = { x: 900, y: -63 };
  const to = { x: 900, y: 337 };

  it("is reached by Q/R, shows the Entry Edge and its reach, and is staged by a tap", () => {
    const { play, board, sent, act, dispose } = setup(options);
    act(() => play.cycle(1));
    expect(board.selected()).toBe(4);
    expect(play.action()).toBe("deploy");
    expect(board.setDeployPick).toHaveBeenLastCalledWith({ edges: [edge], reach, ghost: null });
    act(() => play.tap(null, to));
    expect(play.staged()).toEqual({ kind: "deploy", unit: 4, leader: 0, from, to });
    const ghost = { at: to, from, base: { circle: { radius: 63 } }, facing: 0, ok: true };
    expect(board.setDeployPick).toHaveBeenLastCalledWith({ edges: [edge], reach, ghost });
    expect(play.preview()).toEqual({ lines: ['Deploy 4.00"'], ready: true, lost: [] });
    act(play.confirm);
    expect(sent).toMatchObject([{ deploy: { unit: 4, from, to } }]);
    act(play.cancel);
    expect(board.setDeployPick).toHaveBeenLastCalledWith(null);
    dispose();
  });

  it("shows a spot beyond the reach as invalid and withholds Confirm", () => {
    const deploy = { from, length: 401, reach: 400, within: false };
    const { play, board, sent, act, dispose } = setup({ ...options, deploy });
    act(() => play.select(4));
    act(() => play.tap(null, to));
    expect(play.preview()).toEqual({
      lines: ['Deploy 4.01"', 'More than its Speed of 4.00".'],
      ready: false,
      lost: [],
    });
    const ghost = { at: to, from, base: { circle: { radius: 63 } }, facing: 0, ok: false };
    expect(board.setDeployPick).toHaveBeenLastCalledWith({ edges: [edge], reach, ghost });
    act(play.confirm);
    expect(sent).toEqual([]);
    dispose();
  });

  it("goes by the engine's measure: 400.14 floors to 400 and stays Confirmable", () => {
    // The web never measures: hypot(50, 397) is 400.14, which a real-valued test would refuse.
    const deploy = { from, length: 400, reach: 400, within: true };
    const spot = { x: 950, y: 334 };
    const { play, sent, act, dispose } = setup({ ...options, deploy });
    act(() => play.select(4));
    act(() => play.tap(null, spot));
    expect(play.preview()).toEqual({ lines: ['Deploy 4.00"'], ready: true, lost: [] });
    act(play.confirm);
    expect(sent).toMatchObject([{ deploy: { unit: 4, from, to: spot } }]);
    dispose();
  });

  it("starts from the Entry Edge start the engine picks", () => {
    const start = { x: 3700, y: 3063 };
    const deploy = { from: start, length: 63, reach: 400, within: true };
    const spot = { x: 3700, y: 3000 };
    const { play, sent, act, dispose } = setup({ ...options, deploy });
    act(() => play.select(4));
    act(() => play.tap(null, spot));
    expect(play.staged()).toEqual({ kind: "deploy", unit: 4, leader: 0, from: start, to: spot });
    act(play.confirm);
    expect(sent).toMatchObject([{ deploy: { unit: 4, from: start, to: spot } }]);
    dispose();
  });

  it("cannot be Confirmed without an Entry Edge of one's own", () => {
    const deploy = { from: null, length: 0, reach: 400, within: false };
    const { play, sent, act, dispose } = setup({ ...options, deploy });
    act(() => play.select(4));
    act(() => play.tap(null, to));
    expect(play.preview()).toEqual({
      lines: ["You have no Entry Edge to Deploy from."],
      ready: false,
      lost: [],
    });
    act(play.confirm);
    expect(sent).toEqual([]);
    dispose();
  });
});

describe("turning (R-192)", () => {
  const oval = { oval: { radius: 79, half_spine: 118 } };
  const hydra = (models: [number, number][]): Unit =>
    unitAt(9, models, { profile: "hydralisk" }) as Unit & { models: { base: unknown }[] };
  const ovals = (unit: Unit): Unit => ({
    ...unit,
    models: unit.models.map((model) => ({ ...model, base: oval })),
  });
  const own = ovals(
    hydra([
      [800, 800],
      [900, 900],
    ]),
  );
  const options = { extra: [own], legal: { 9: ["move"] as ActionKind[] } };
  const dragged = (to: number, leading_model = 0) => ({
    phase: "move" as const,
    unit: 9,
    leading_model,
    to: { x: to, y: to },
  });

  it("turns in place with no end picked, as a zero-length move", () => {
    const { play, board, sent, pick, act, dispose } = setup(options);
    pick(9);
    expect(play.turnable()).toBe(true);
    expect(play.staged()).toBeNull();
    act(() => play.turn(8));
    expect(play.staged()).toEqual({
      kind: "move",
      unit: 9,
      leader: 0,
      to: { x: 800, y: 800 },
      facing: 8,
    });
    expect(board.setDraft).toHaveBeenLastCalledWith(expect.objectContaining({ facing: 8 }));
    expect(board.setReach).toHaveBeenLastCalledWith({
      unit: 9,
      leader: 0,
      distance: null,
      facing: 8,
    });
    act(play.confirm);
    expect(sent).toMatchObject([
      { move: { to: { x: 800, y: 800 }, facing: 8, follower_facings: [] } },
    ]);
    dispose();
  });

  it("shows the turn controls as soon as a Move is chosen, before an end is staged", () => {
    const { play, pick, act, dispose } = setup({
      ...options,
      legal: { 9: ["move", "hold"] as ActionKind[] },
    });
    const seen: boolean[] = [];
    createRoot(() =>
      createEffect(
        () => play.turnable(),
        (now) => void seen.push(now),
      ),
    );
    flush();
    pick(9);
    expect(seen.at(-1)).toBe(false);
    act(() => play.chooseAction("move"));
    expect(seen.at(-1)).toBe(true);
    act(play.cancel);
    expect(seen.at(-1)).toBe(false);
    dispose();
  });

  it("turns a Run in place as a zero-length run", () => {
    const { play, sent, pick, act, dispose } = setup({
      ...options,
      legal: { 9: ["run"] as ActionKind[] },
    });
    pick(9);
    act(() => play.turn(8));
    expect(play.staged()).toEqual({
      kind: "run",
      unit: 9,
      leader: 0,
      to: { x: 800, y: 800 },
      facing: 8,
    });
    act(play.confirm);
    expect(sent).toMatchObject([{ run: { to: { x: 800, y: 800 }, facing: 8 } }]);
    dispose();
  });

  it("keeps the turn as the end moves, and wraps left", () => {
    const { play, pick, act, dispose } = setup(options);
    pick(9);
    act(() => play.turn(-1));
    act(() => play.drag(dragged(600)));
    expect(play.staged()).toMatchObject({ to: { x: 600, y: 600 }, facing: 63 });
    act(() => play.turn(2));
    expect(play.staged()).toMatchObject({ facing: 1 });
    dispose();
  });

  it("sends a Model turned by hand its own facing beside its spot", () => {
    const { play, sent, pick, act, dispose } = setup({ ...options, lost: [1], handManual: true });
    pick(9);
    act(() => play.drag(dragged(600)));
    act(() => play.drag(dragged(650, 1)));
    act(() => play.turn(8));
    // The Model last put down is turned, not the leader.
    expect(play.staged()).toEqual({
      kind: "move",
      unit: 9,
      leader: 0,
      to: { x: 600, y: 600 },
      followers: [{ x: 650, y: 650 }],
      follower_facings: [8],
    });
    act(play.confirm);
    act(play.accept);
    expect(sent).toMatchObject([
      { move: { followers: [{ x: 650, y: 650 }], follower_facings: [8] } },
    ]);
    dispose();
  });

  it("offers no turn for a round Base", () => {
    const { play, pick, act, dispose } = setup();
    pick(5);
    act(() => play.chooseAction("move"));
    expect(play.turnable()).toBe(false);
    act(() => play.turn(8));
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("offers no turn when it is not your decision or nothing is staged", () => {
    const theirs = setup({ ...options, seat: 1 });
    expect(theirs.play.turnable()).toBe(false);
    theirs.dispose();
    const idle = setup(options);
    expect(idle.play.turnable()).toBe(false);
    idle.dispose();
  });

  describe("Deploy", () => {
    const reserved = unitAt(4, [], { deployed: false, profile: "hydralisk", effects: [] });
    const deploying = { extra: [reserved], legal: { 4: ["deploy"] as ActionKind[] } };
    const to = { x: 900, y: 337 };

    it("turns the ghost and sends the facing", () => {
      const { play, board, sent, act, dispose } = setup(deploying);
      const seen: boolean[] = [];
      createRoot(() =>
        createEffect(
          () => play.turnable(),
          (now) => void seen.push(now),
        ),
      );
      flush();
      act(() => play.cycle(1));
      expect(seen.at(-1)).toBe(true);
      expect(play.turnable()).toBe(true);
      act(() => play.turn(8));
      act(() => play.tap(null, to));
      expect(play.staged()).toMatchObject({ kind: "deploy", unit: 4, facing: 8 });
      expect(board.setDeployPick).toHaveBeenLastCalledWith(
        expect.objectContaining({ ghost: expect.objectContaining({ facing: 8 }) }),
      );
      act(() => play.turn(-8));
      act(() => play.turn(-8));
      expect(board.setDeployPick).toHaveBeenLastCalledWith(
        expect.objectContaining({ ghost: expect.objectContaining({ facing: 56 }) }),
      );
      act(play.confirm);
      expect(sent).toMatchObject([{ deploy: { unit: 4, to, facing: 56 } }]);
      dispose();
    });

    it("sends a straight Deploy with no facing, and a round Unit gets no turn", () => {
      const round = setup({ extra: [reserve], legal: { 4: ["deploy"] as ActionKind[] } });
      round.act(() => round.play.cycle(1));
      expect(round.play.turnable()).toBe(false);
      round.dispose();
      const { play, sent, act: run, dispose } = setup(deploying);
      run(() => play.cycle(1));
      run(() => play.tap(null, to));
      run(play.confirm);
      expect(sent).toMatchObject([{ deploy: { facing: null } }]);
      dispose();
    });
  });
});
