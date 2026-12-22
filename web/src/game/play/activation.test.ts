import { createEffect, createRoot, createSignal, flush } from "solid-js";
import { describe, expect, it, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type {
  ActionKind,
  Command,
  Decision,
  DeployCheck,
  DeployVia,
  DeployWay,
  GameView,
  Move,
  Point,
  Shading,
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
const viewOf = (
  decision: Decision,
  extra: Unit[] = [],
  colour: "red" | null = "red",
  first: Unit = units[0] as Unit,
) =>
  ({
    decisions: [decision],
    units: [first, ...units.slice(1), ...extra],
    map: { width: 4000, height: 3000 },
    deployment: "acropolis",
    players: [{ colour }, { colour: "blue" }],
  }) as unknown as GameView;
const content = {
  units: [
    {
      id: "marine",
      name: "Marine",
      abilities: [{ id: "burrow_ambush", name: "Burrow Ambush" }],
      upgrades: [],
      weapons: [{ id: "bayonet", name: "Bayonet", phase: "combat" }],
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
// The red top edge, and where a Base of radius 63 touches it from outside.
const edges = [{ a: { x: 600, y: 0 }, b: { x: 1800, y: 0 } }];
const starts = [{ a: { x: 600, y: -63 }, b: { x: 1800, y: -63 } }];
const reserve = unitAt(4, [], {
  ...{ deployed: false, profile: "marine", effects: [], model_count_starting: 1 },
});
/** A Shading of one legal spot. */
const spotAt = (at: Point): Shading => ({
  first: at,
  step: 10,
  columns: 1,
  rows: 1,
  cells: "#",
  base: null,
});
// Legal everywhere over the Unit's start: a tap snaps by 10 units.
const everywhere: Shading = {
  first: { x: 500, y: 100 },
  step: 10,
  columns: 100,
  rows: 100,
  cells: "#".repeat(10000),
  base: null,
};

interface Setup {
  legal?: Partial<Record<number, ActionKind[]>>;
  lost?: number[];
  /** The Model the engine refuses as the Leading Model. */
  cannotLead?: number;
  /** What Auto coherency answers; true by default. */
  fits?: boolean;
  handProblem?: "end_illegal" | "not_in_coherency";
  problem?: MovePreview["check"]["problem"];
  seat?: number;
  /** Where Unit 5's Models stand; one at (500, 500) by default. */
  crew?: [number, number][];
  /** The only Model whose end the engine takes, snapped to there when asked for another. */
  snapsOnly?: { leader: number; to: Point };
  /** Unit 5 is a Marine, with the weapons of one. */
  armed?: boolean;
  /** The most the engine says the move may go, 1/100 inch. */
  reach?: number;
  /** Units added to the four on the board. */
  extra?: Unit[];
  /** The player's Colour: red has the top edge. */
  colour?: "red" | null;
  /** The Leading Model has no legal end within reach. */
  trapped?: boolean;
  /** What the engine says of a Deploy; by default a 4" reach from an Entry Edge start. */
  deploy?: Partial<DeployCheck>;
  /** The ways to Deploy the engine lists; by default only the Entry Edge. */
  ways?: DeployWay[];
  /** Where the Leading Model of a Deploy may end; by default a wide grid. */
  deployCells?: Shading;
  /** Where a Follower of a Deploy may be set; by default none is shaded. */
  followerCells?: Shading;
}

function setup(options: Setup = {}) {
  const legal = options.legal ?? { 5: ["move", "disengage", "hold"], 2: ["move", "hold"] };
  const sent: Command[] = [];
  const engine = {
    legalActions: (_: GameView, unit: number) => ({ ok: legal[unit] ?? [] }),
    usableAbilities: () => ({ ok: [] }),
    unitWeapons: () => ({ ok: [{ weapon: "bayonet", upgrade: null, models: 1, usable: true }] }),
    validTargets: () => ({ ok: [{ unit: 3, dice: 2, spotter: null, uses: null }] }),
    // Staying is what the engine judges when a Disengage starts.
    checkMove: () => ({
      ok: { problem: options.trapped ? "disengage_fails" : "end_illegal", path: [], length: 0 },
    }),
    deployWays: () => ({ ok: options.ways ?? [{ via: { entry_edge: {} }, ability: null }] }),
    checkDeploy: (_: GameView, _unit: number, at: Point, via: DeployVia) => ({
      ok: {
        ...{ via, to: at, placed: false },
        ...{ from: deployStart, length: at.y + 63, reach: 400, within: true },
        ...{ edges, starts, radius: 63, zones: [], in_zone: false },
        ...options.deploy,
      },
    }),
    deployReach: () => ({ ok: options.deployCells ?? everywhere }),
    // Model 1 has no spot; the engine checks the hand placement once it is placed.
    followerReach: vi.fn(() =>
      options.followerCells ? { ok: options.followerCells } : { failure: "no shading" },
    ),
    autoCoherency: vi.fn(() => ({
      ok: {
        spots: [{ model: 1, at: { x: 620, y: 600 }, in_coherency: true, facing: 0 }],
        in_coherency: options.fits !== false,
      },
    })),
    previewMove: (_: GameView, _move: Move, placed: { model: number }[]) => ({
      ok: {
        snapped: _move.leader === options.snapsOnly?.leader ? options.snapsOnly?.to : null,
        check: {
          problem:
            _move.leader === options.cannotLead ||
            (options.snapsOnly && _move.leader !== options.snapsOnly.leader)
              ? "path_too_long"
              : null,
          path: [],
          length: 540,
        },
        spots: [{ model: 1, at: null, in_coherency: false }],
        followers_check: placed.some((hand) => hand.model === 1) ? { problem: null } : null,
      },
    }),
  } as unknown as Engine;
  const made = createRoot((dispose) => {
    const [selected, setSelected] = createSignal<number | null>(null, { ownedWrite: true });
    const [draft, setDraft] = createSignal<Move | null>(null, { ownedWrite: true });
    const [placed, setPlaced] = createSignal<HandPlaced[]>([], { ownedWrite: true });
    const marine = options.armed ? { profile: "marine" as const } : {};
    const first = unitAt(5, options.crew ?? [[500, 500]], marine);
    const [view, setView] = createSignal(
      viewOf(activation(), options.extra, options.colour, first),
    );
    const [arriving, setArriving] = createSignal<Unit | null>(null, { ownedWrite: true });
    const board = {
      selected,
      select: vi.fn((unit: number | null) => void setSelected(unit)),
      observer: () => null,
      setReach: vi.fn(),
      showDraft: vi.fn(),
      setDeployPick: vi.fn(),
      setMarked: vi.fn(),
      setLeaderRing: vi.fn(),
      setBlast: vi.fn(),
      setSpot: vi.fn(),
      setGhosts: vi.fn(),
      setPointAim: vi.fn(),
      setAble: vi.fn(),
      setCasualties: vi.fn(),
      setReadout: vi.fn(),
      setDraft: vi.fn((move: Move | null) => void setDraft(move)),
      draft,
      setPlaced: vi.fn((hands: HandPlaced[]) => void setPlaced(hands)),
      setFollowerAim: vi.fn(),
      setArriving: vi.fn((unit: Unit | null) => void setArriving(unit)),
      setDeployReach: vi.fn(),
      unitOf: (id: number) =>
        arriving()?.id === id ? arriving() : view().units.find((unit) => unit.id === id),
      preview: () => {
        const move = draft();
        if (move === null) return { kind: "waiting" };
        const stays = options.trapped && move.to.x === 500 && move.to.y === 500;
        const problem = stays ? "disengage_fails" : (options.problem ?? null);
        const check = { problem, path: [], length: 540 };
        const lost = options.lost ?? [];
        const hand_problem = options.handProblem ?? null;
        // The engine takes the hand placement unless it names a problem with it.
        const taken = hand_problem === null ? placed() : [];
        const manual = taken.map((hand) => hand.at);
        const manual_facings = taken.map((hand) => hand.facing ?? 0);
        const reach = options.reach ?? null;
        const rest = {
          followers: [],
          manual,
          manual_facings,
          hand_problem,
          placed: placed(),
          reach,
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
  return { ...made, engine, sent, act, pick };
}

const drag = (to: number, leading_model = 0, phase: "move" | "end" | "cancel" = "end") => ({
  phase,
  unit: 5,
  leading_model,
  to: { x: to, y: to },
});

const crew: [number, number][] = [
  [500, 500],
  [560, 500],
  [500, 560],
];

describe("activation", () => {
  it("takes a tapped Model as leader, and backs out when the leader is tapped again", () => {
    const { play, board, pick, act, dispose } = setup({ crew });
    const second = () => act(() => play.tap(5, { x: 560, y: 500 }));
    pick(5);
    act(() => play.chooseAction("move"));
    second();
    expect(play.action()).toBe("move");
    expect(board.setReach).toHaveBeenLastCalledWith(expect.objectContaining({ leader: 1 }));
    act(() => play.tap(5, { x: 500, y: 500 }));
    expect(board.setReach).toHaveBeenLastCalledWith(expect.objectContaining({ leader: 0 }));
    second();
    second();
    expect(play.action()).toBeNull();
    expect(play.staged()).toBeNull();
    dispose();
  });

  it("opens the path and the attack for Close Ranks, and drops both", () => {
    const legal = { 5: ["close_combat_attack", "close_ranks"] as ActionKind[] };
    const { play, board, pick, act, dispose } = setup({ legal, armed: true });
    pick(5);
    act(() => play.chooseAction("close_ranks"));
    expect(play.action()).toBe("close_ranks");
    expect(board.setReach).toHaveBeenLastCalledWith(expect.objectContaining({ close_ranks: true }));
    act(() => play.tap(null, { x: 600, y: 600 }));
    expect(play.staged()).toBeNull();
    pick(3);
    const to = { x: 600, y: 600 };
    expect(play.staged()).toMatchObject({ target: 3, close_ranks: { leader: 0, to } });
    // Another tap re-aims the Leading Model.
    act(() => play.tap(null, { x: 700, y: 700 }));
    expect(play.staged()).toMatchObject({ close_ranks: { to: { x: 700, y: 700 } } });
    pick(2);
    expect(play.staged()).toBeNull();
    expect(board.setReach).toHaveBeenLastCalledWith(null);
    dispose();
  });

  it("shows a Close Ranks' distance, refusal and lost Models before it is sent", () => {
    const legal = { 5: ["close_combat_attack", "close_ranks"] as ActionKind[] };
    const open = (extra: Setup) => {
      const made = setup({ legal, armed: true, ...extra });
      made.pick(5);
      made.act(() => made.play.chooseAction("close_ranks"));
      made.act(() => made.play.tap(null, { x: 600, y: 600 }));
      return made;
    };
    const refused = open({ problem: "end_illegal" });
    const lines = ['Close Ranks 5.40"', "The Model cannot end there."];
    expect(refused.play.preview()).toMatchObject({ lines, ready: false, bad: true });
    refused.pick(3);
    expect(refused.play.preview()).toMatchObject({ lines, ready: false });
    refused.dispose();
    const costly = open({ lost: [1] });
    costly.pick(3);
    expect(costly.play.preview()).toMatchObject({ ready: true, lost: [1] });
    costly.act(costly.play.confirm);
    expect(costly.play.warning()).toMatchObject({ count: 1, choice: false });
    expect(costly.sent).toEqual([]);
    costly.act(costly.play.accept);
    expect(costly.sent).toMatchObject([{ close_combat_attack: { target: 3 } }]);
    costly.dispose();
  });

  it("leads a Close Ranks with a Model that can, for a tap none reaches", () => {
    const legal = { 5: ["close_combat_attack", "close_ranks"] as ActionKind[] };
    const snapsOnly = { leader: 1, to: { x: 600, y: 600 } };
    const made = setup({ legal, armed: true, crew, snapsOnly });
    made.pick(5);
    made.act(() => made.play.chooseAction("close_ranks"));
    // Nearest Model 0, which cannot.
    made.act(() => made.play.tap(null, { x: 100, y: 100 }));
    made.pick(3);
    expect(made.play.staged()).toMatchObject({ close_ranks: { leader: 1, to: snapsOnly.to } });
    made.dispose();
  });

  it("offers X once any Action is armed in a Unit Turn, and X returns to before it", () => {
    const { play, setView, act, pick, dispose } = setup({ crew });
    pick(5);
    act(() => setView(viewOf({ unit_turn: { player: 0, unit: 5, stage: "after_action" } })));
    expect(play.cancellable()).toBe(false);
    act(() => play.chooseAction("move"));
    expect(play.cancellable()).toBe(true);
    act(play.cancelStaged);
    expect(play.action()).toBeNull();
    expect(play.cancellable()).toBe(false);
    dispose();
  });

  it("holds when End activation is pressed with no Action chosen", () => {
    const { play, sent, setView, act, pick, dispose } = setup({ crew });
    pick(5);
    act(() => setView(viewOf({ unit_turn: { player: 0, unit: 5, stage: "before_action" } })));
    act(() => play.fire({ kind: "pass" }));
    expect(play.staged()).toEqual({ kind: "hold", unit: 5 });
    act(() => play.fire({ kind: "pass" }));
    expect(sent).toEqual([{ hold: { unit: 5 } }]);
    dispose();
  });

  it("backs out of an Action with no path on any tap on the Unit", () => {
    const { play, pick, act, dispose } = setup({ crew });
    pick(5);
    act(() => play.chooseAction("hold"));
    pick(5);
    expect(play.action()).toBeNull();
    dispose();
  });

  it("keeps the Action on the Unit's taps once the leader is down", () => {
    const { play, pick, act, dispose } = setup({ crew });
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.tap(null, { x: 900, y: 900 }));
    act(() => play.tap(5, { x: 500, y: 500 }));
    expect(play.action()).toBe("move");
    dispose();
  });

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

  it("shades the leader's reach, then nothing once it is down; another may lead before", () => {
    const { play, board, pick, act, dispose } = setup();
    pick(5);
    act(() => play.chooseAction("move"));
    expect(board.setReach).toHaveBeenLastCalledWith(expect.objectContaining({ leader: null }));
    board.setReach.mockClear();
    act(() => play.drag(drag(600, 0, "move")));
    act(() => play.drag(drag(700, 0, "move")));
    act(() => play.drag(drag(700, 1, "move")));
    expect(board.setReach.mock.calls).toEqual([
      [
        {
          unit: 5,
          leader: 0,
          distance: null,
          facing: null,
          ability: null,
          close_ranks: false,
          charge_targets: [],
        },
      ],
      // Another Model leads: the pick starts over, any Model until this one is named.
      [
        {
          unit: 5,
          leader: null,
          distance: null,
          facing: null,
          ability: null,
          close_ranks: false,
          charge_targets: [],
        },
      ],
      [
        {
          unit: 5,
          leader: 1,
          distance: null,
          facing: null,
          ability: null,
          close_ranks: false,
          charge_targets: [],
        },
      ],
    ]);
    act(() => play.drag(drag(700, 1)));
    expect(board.setReach).toHaveBeenLastCalledWith(null);
    expect(play.staged()).toEqual({ kind: "move", unit: 5, leader: 1, to: { x: 700, y: 700 } });
    expect(play.preview()).toEqual({ lines: ['Move 5.40"'], ready: true, lost: [] });
    // With the Leading Model down, a drag of it does nothing.
    act(() => play.drag(drag(900, 1)));
    expect(play.staged()).toMatchObject({ to: { x: 700, y: 700 } });
    dispose();
  });

  it("lets a Unit be dragged when it can move, and no other", () => {
    const { play, pick, act, dispose } = setup({ legal: { 5: ["move", "hold"], 2: ["hold"] } });
    const [marines, held, theirs, idle] = units as [Unit, Unit, Unit, Unit];
    expect(play.draggable(marines)).toBe(true);
    expect([held, theirs, idle].map((unit) => play.draggable(unit))).toEqual([false, false, false]);
    pick(5);
    act(() => play.chooseAction("hold"));
    // Holding does not take the drag from a Unit that could still move.
    expect(play.draggable(marines)).toBe(true);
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
    expect(play.preview()).toMatchObject({ bad: true });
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
    const warned = { unit: "a Unit", count: 2, failed: false, choice: true };
    expect(play.warning()).toEqual(warned);
    expect(sent).toEqual([]);
    act(play.dismiss);
    expect(play.warning()).toBeNull();
    act(play.confirm);
    act(play.accept);
    expect(sent).toMatchObject([{ move: { remove_out_of_coherency: true } }]);
    expect(play.warning()).toBeNull();
    dispose();
  });

  it("sends the warned move once Auto coherency fits everyone, else hands it back", () => {
    for (const fits of [true, false]) {
      const { play, board, sent, pick, act, dispose } = setup({ crew, lost: [1], fits });
      pick(5);
      act(() => play.chooseAction("move"));
      act(() => play.drag(drag(600)));
      act(play.confirm);
      act(play.mend);
      expect(play.warning()).toBeNull();
      expect(board.setPlaced.mock.lastCall?.[0]).toContainEqual({
        model: 1,
        at: { x: 620, y: 600 },
      });
      expect(sent).toHaveLength(fits ? 1 : 0);
      dispose();
    }
  });

  it("places the other Models with taps once the Leading Model is down (#79)", () => {
    const { play, board, sent, pick, act, dispose } = setup({ crew });
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.tap(null, { x: 900, y: 900 }));
    // The Model nearest the tap leads; the others stand where they were.
    expect(play.staged()).toMatchObject({ leader: 1, to: { x: 900, y: 900 } });
    act(() => play.tap(null, { x: 1000, y: 900 }));
    act(() => play.tap(null, { x: 900, y: 1000 }));
    expect(play.staged()).toMatchObject({ leader: 1, to: { x: 900, y: 900 } });
    // A tap just off a placed Model still selects it, and the next tap moves it.
    act(() => play.tap(null, { x: 1080, y: 900 }));
    act(() => play.tap(null, { x: 800, y: 900 }));
    expect(sent).toEqual([]);
    const at = [
      { model: 2, at: { x: 900, y: 1000 } },
      { model: 0, at: { x: 800, y: 900 } },
    ];
    expect(board.setPlaced).toHaveBeenLastCalledWith(at);
    act(play.confirm);
    expect(sent).toMatchObject([
      {
        move: {
          followers: [
            { x: 800, y: 900 },
            { x: 900, y: 1000 },
          ],
          remove_out_of_coherency: false,
        },
      },
    ]);
    dispose();
  });

  it("keeps the move when a tap is only in another Unit's slop, and leaves on its Base", () => {
    const { play, board, pick, act, dispose } = setup({ crew });
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.drag(drag(600)));
    act(() => play.tap(2, { x: 1000, y: 900 }));
    expect(play.action()).toBe("move");
    expect(board.selected()).toBe(5);
    act(() => play.tap(2, { x: 900, y: 900 }));
    expect(board.selected()).toBe(2);
    dispose();
  });

  it("gives a tapped end to the nearest Model that can lead there", () => {
    const { play, pick, act, dispose } = setup({ crew, cannotLead: 1 });
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.tap(null, { x: 900, y: 900 }));
    expect(play.staged()).toMatchObject({ leader: 2, to: { x: 900, y: 900 } });
    dispose();
  });

  it("refuses a move with a Model on an illegal end, and says so", () => {
    const { play, sent, pick, act, dispose } = setup({ crew, handProblem: "end_illegal" });
    pick(5);
    act(() => play.chooseAction("move"));
    act(() => play.drag(drag(600)));
    expect(play.preview()).toMatchObject({ ready: false, lost: [] });
    expect(play.preview().lines).toContain(
      "A Model cannot end there. Move it or use Auto coherency.",
    );
    act(play.confirm);
    expect(sent).toEqual([]);
    dispose();
  });

  it("offers a trapped Disengage in place, behind a removal warning (R-063)", () => {
    const { play, sent, pick, act, dispose } = setup({ trapped: true });
    pick(5);
    act(() => play.chooseAction("disengage"));
    const in_place = { kind: "disengage", unit: 5, leader: 0, to: { x: 500, y: 500 } };
    expect(play.staged()).toEqual(in_place);
    expect(play.preview()).toMatchObject({ ready: true, lost: [0] });
    act(play.confirm);
    expect(play.warning()).toEqual({ unit: "a Unit", count: 1, failed: true, choice: false });
    expect(sent).toEqual([]);
    act(play.accept);
    expect(sent).toMatchObject([{ disengage: { unit: 5, to: { x: 500, y: 500 } } }]);
    dispose();
  });

  it("lets a trapped Disengage still be aimed elsewhere, which the engine refuses", () => {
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
    const move: Move = {
      kind: "move",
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
      towards: null,
    };
    const priced = { unit: 5, ability: "orders" as const, targets: [], payment: [], discounts: [] };
    act(() => board.setDraft(move));
    act(() => play.stage({ kind: "use_ability", ...priced, owner: { unit: 5 }, option: 0, path }));
    expect(play.preview().lost).toEqual([1]);
    // The ring goes round where the ability's move ends (#75).
    expect(play.endGhost()).toMatchObject({ at: to });
    act(play.confirm);
    const warned = { unit: "a Unit", count: 1, failed: false, choice: false };
    expect(play.warning()).toEqual(warned);
    expect(sent).toEqual([]);
    act(play.accept);
    expect(sent).toHaveLength(1);
    dispose();
  });

  it("drops the action on Esc, Pass, another Unit and a new view", () => {
    const { play, setView, pick, act, dispose } = setup();
    const drops = [
      play.back,
      play.pass,
      () => play.tap(2, { x: 0, y: 0 }),
      () => void setView(viewOf(activation())),
    ];
    for (const drop of drops) {
      pick(5);
      act(() => play.chooseAction("move"));
      act(drop);
      expect(play.action()).toBeNull();
    }
    dispose();
  });
});

describe("Deploy", () => {
  const to = { x: 900, y: 337 };
  const options = {
    extra: [reserve],
    legal: { 4: ["deploy"] as ActionKind[] },
    deployCells: spotAt(to),
  };
  const edge = { a: { x: 600, y: 0 }, b: { x: 1800, y: 0 } };
  const from = { x: 900, y: -63 };

  it("asks which way when there are several, and sends the one chosen", () => {
    const ambush: DeployVia = { place_from_entry_edge: { enabler: { unit: 4 } } };
    const ways: DeployWay[] = [
      { via: { entry_edge: {} }, ability: null },
      { via: ambush, ability: "burrow_ambush" },
    ];
    const deploy = { placed: true, from: null, length: 0, reach: 1800 };
    const { play, sent, act, dispose } = setup({ ...options, ways, deploy });
    act(() => play.select(4));
    const entries = () => play.menu()?.rows[0] ?? [];
    expect(entries().map((entry) => entry.label)).toEqual([
      "Deploy from your Entry Edge",
      "Deploy using Burrow Ambush",
    ]);
    // No spot is taken before the way is.
    act(() => play.tap(null, to));
    expect(play.staged()).toBeNull();
    act(() => entries()[1]?.choose());
    expect(entries().map((entry) => entry.selected)).toEqual([false, true]);
    act(() => play.tap(null, to));
    const staged = { kind: "deploy", unit: 4, leader: 0, from: null, to, via: ambush };
    expect(play.staged()).toEqual(staged);
    expect(play.preview().ready).toBe(true);
    act(play.confirm);
    expect(sent).toMatchObject([{ deploy: { unit: 4, from: null, to, via: ambush } }]);
    dispose();
  });

  it("is reached by Q/R, shows the Entry Edge and its reach, and is staged by a tap", () => {
    const { play, board, sent, act, dispose } = setup(options);
    act(() => play.cycle(1));
    expect(board.selected()).toBe(4);
    expect(play.action()).toBe("deploy");
    expect(board.setDeployPick).toHaveBeenLastCalledWith({ edges: [edge] });
    expect(board.setDeployReach).toHaveBeenLastCalledWith({
      unit: 4,
      via: { entry_edge: {} },
      leader: 0,
      facing: null,
    });
    // One way: nothing to ask.
    expect(play.menu()).toBeNull();
    act(() => play.tap(null, to));
    expect(play.staged()).toEqual({ kind: "deploy", unit: 4, leader: 0, from, to });
    expect(board.setDraft).toHaveBeenLastCalledWith(expect.objectContaining({ unit: 4, to }), {
      via: { entry_edge: {} },
      from,
    });
    expect(play.preview()).toEqual({ lines: ['Deploy 4.00"'], ready: true, lost: [] });
    act(play.confirm);
    expect(sent).toMatchObject([{ deploy: { unit: 4, from, to } }]);
    act(() => play.received([], 1));
    act(play.back);
    act(play.back);
    expect(board.setDeployPick).toHaveBeenLastCalledWith(null);
    dispose();
  });

  it("shows a spot beyond the reach as invalid and withholds Confirm", () => {
    const deploy = { from, length: 401, reach: 400, within: false };
    const { play, sent, act, dispose } = setup({ ...options, deploy });
    act(() => play.select(4));
    act(() => play.tap(null, to));
    expect(play.preview()).toEqual({
      lines: ['Deploy 4.01"', 'More than its Speed of 4.00".'],
      ready: false,
      lost: [],
    });
    act(play.confirm);
    expect(sent).toEqual([]);
    dispose();
  });

  it("shows a spot in the enemy's Zone of Influence as invalid and withholds Confirm", () => {
    const zones = [{ box: { min: { x: 0, y: 0 }, max: { x: 1200, y: 600 } } }];
    const deploy = { from, length: 400, reach: 400, within: true, zones, in_zone: true };
    const { play, sent, act, dispose } = setup({ ...options, deploy });
    act(() => play.select(4));
    act(() => play.tap(null, to));
    expect(play.preview()).toEqual({
      lines: ['Deploy 4.00"', "That is inside an enemy Zone of Influence."],
      ready: false,
      lost: [],
    });
    act(play.confirm);
    expect(sent).toEqual([]);
    dispose();
  });

  it("goes by the engine's measure: 400.14 floors to 400 and stays Confirmable", () => {
    // The web never measures: hypot(50, 397) is 400.14, which a real-valued test would refuse.
    const deploy = { from, length: 400, reach: 400, within: true };
    const spot = { x: 950, y: 334 };
    const deployCells = spotAt(spot);
    const { play, sent, act, dispose } = setup({ ...options, deploy, deployCells });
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
    const deployCells = spotAt(spot);
    const { play, sent, act, dispose } = setup({ ...options, deploy, deployCells });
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

describe("Deploy of several Models", () => {
  const base = { effects: [], deployed: false, model_count_starting: 3 };
  const crewed = unitAt(4, [], { ...base, profile: "marine" });
  const legal = { 4: ["deploy"] as ActionKind[] };
  const leader = { x: 900, y: 337 };
  const follower = { x: 1100, y: 500 };
  const from = { x: 900, y: -63 };
  const way = { via: { entry_edge: {} }, from };
  const deploying = (more: Partial<Setup> = {}) => ({
    ...{ extra: [crewed], legal, deployCells: spotAt(leader), followerCells: spotAt(follower) },
    ...more,
  });
  const down = (made: ReturnType<typeof setup>) => {
    made.act(() => made.play.select(4));
    made.act(() => made.play.tap(null, { x: 1000, y: 900 }));
  };

  it("shades where the Leading Model may go, and holds the Unit's Models", () => {
    const { play, board, act, dispose } = setup(deploying());
    act(() => play.select(4));
    expect(play.action()).toBe("deploy");
    const reach = { unit: 4, via: { entry_edge: {} }, leader: 0, facing: null };
    expect(board.setDeployReach).toHaveBeenLastCalledWith(reach);
    const edges = [{ a: { x: 600, y: 0 }, b: { x: 1800, y: 0 } }];
    expect(board.setDeployPick).toHaveBeenLastCalledWith({ edges });
    const arriving = board.setArriving.mock.lastCall?.[0];
    expect(arriving?.models).toHaveLength(3);
    expect(arriving?.models[0]?.base).toEqual({ circle: { radius: 63 } });
    dispose();
  });

  it("stages a placed way's Deploy with no start", () => {
    const placed = { placed: true, from: null, length: 0, reach: 1800 };
    const made = setup(deploying({ deploy: placed }));
    down(made);
    expect(made.play.staged()).toMatchObject({ kind: "deploy", from: null });
    made.dispose();
  });

  it("snaps a tap to the nearest legal spot, from where the engine starts it", () => {
    const { play, act, dispose } = setup(deploying());
    down({ play, act } as never);
    expect(play.staged()).toEqual({ kind: "deploy", unit: 4, leader: 0, from, to: leader });
    dispose();
  });

  it("sets the next Model where a tap snaps in the Follower's shading", () => {
    const made = setup(deploying());
    const { play, board, engine, sent, act, dispose } = made;
    down(made);
    expect(board.setDeployReach).toHaveBeenLastCalledWith(null);
    act(() => play.tap(null, { x: 990, y: 420 }));
    expect(engine.followerReach).toHaveBeenLastCalledWith(
      expect.anything(),
      expect.objectContaining({ unit: 4, to: leader }),
      [],
      1,
      way,
    );
    expect(board.setPlaced).toHaveBeenLastCalledWith([{ model: 1, at: follower }]);
    act(play.confirm);
    expect(sent).toMatchObject([{ deploy: { unit: 4, from, to: leader, followers: [follower] } }]);
    dispose();
  });

  it("drags a Follower and snaps it on release; the Leading Model stays", () => {
    const made = setup(deploying());
    const { play, board, act, dispose } = made;
    down(made);
    const lead = { phase: "end" as const, unit: 4, leading_model: 0, to: { x: 700, y: 700 } };
    act(() => play.drag(lead));
    expect(board.setPlaced).toHaveBeenLastCalledWith([]);
    expect(play.staged()).toMatchObject({ to: leader });
    act(() => play.drag({ ...lead, leading_model: 2, to: { x: 1000, y: 430 } }));
    expect(board.setPlaced).toHaveBeenLastCalledWith([{ model: 2, at: follower }]);
    dispose();
  });

  it("offers Auto coherency once the Leading Model is down, for several Models", () => {
    const made = setup(deploying());
    const { play, engine, act, dispose } = made;
    act(() => play.select(4));
    expect(play.cohering()).toBe(false);
    act(() => play.tap(null, leader));
    expect(play.cohering()).toBe(true);
    act(play.autoCoherency);
    expect(engine.autoCoherency).toHaveBeenLastCalledWith(
      expect.anything(),
      expect.objectContaining({ unit: 4 }),
      expect.anything(),
      way,
    );
    dispose();
    const lone = setup({ extra: [reserve], legal });
    lone.act(() => lone.play.select(4));
    lone.act(() => lone.play.tap(null, leader));
    expect(lone.play.cohering()).toBe(false);
    lone.dispose();
  });

  it("sends the Models turned by hand with their own facing, and none otherwise", () => {
    const oval = unitAt(4, [], { ...base, profile: "hydralisk" });
    const made = setup(deploying({ extra: [oval] }));
    const { play, sent, act, dispose } = made;
    down(made);
    act(() => play.tap(null, follower));
    act(() => play.turn(8));
    act(play.confirm);
    expect(sent).toMatchObject([{ deploy: { followers: [follower], follower_facings: [8] } }]);
    dispose();
  });

  it("rings the Leading Model's spot, and X clears the Deploy and its shading", () => {
    const made = setup(deploying());
    const { play, board, act, dispose } = made;
    act(() => play.select(4));
    expect(play.cancellable()).toBe(false);
    act(() => play.tap(null, leader));
    expect(play.endGhost()).toMatchObject({ at: leader, base: { circle: { radius: 63 } } });
    expect(play.cancellable()).toBe(true);
    act(play.cancelStaged);
    expect(play.staged()).toBeNull();
    expect(board.setArriving).toHaveBeenLastCalledWith(null);
    expect(board.setDeployReach).toHaveBeenLastCalledWith(null);
    expect(board.setDeployPick).toHaveBeenLastCalledWith(null);
    dispose();
  });

  it("is not ready while the engine would refuse the Models, and says why", () => {
    const refused = setup(deploying({ lost: [1] }));
    down(refused);
    expect(refused.play.preview()).toMatchObject({ ready: false, bad: true });
    expect(refused.play.preview().lines.at(-1)).toBe("Place every Model In Coherency.");
    refused.dispose();
    const hand = setup(deploying({ handProblem: "end_illegal" }));
    down(hand);
    expect(hand.play.preview().lines.at(-1)).toContain("A Model cannot end there.");
    expect(hand.play.preview().ready).toBe(false);
    hand.dispose();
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
    phase: "end" as const,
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
    expect(board.setDraft).toHaveBeenLastCalledWith(expect.objectContaining({ facing: 8 }), null);
    expect(board.setReach).toHaveBeenLastCalledWith({
      unit: 9,
      leader: 0,
      distance: null,
      facing: 8,
      ability: null,
      close_ranks: false,
      charge_targets: [],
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
    act(play.back);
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
    const { play, sent, pick, act, dispose } = setup({ ...options, lost: [1] });
    pick(9);
    act(() => play.drag(dragged(600)));
    act(() => play.drag(dragged(650, 1)));
    act(() => play.turn(8));
    // The Model last put down is turned, not the leader.
    expect(play.staged()).toEqual({ kind: "move", unit: 9, leader: 0, to: { x: 600, y: 600 } });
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
    const reserved = unitAt(4, [], {
      ...{ deployed: false, profile: "hydralisk", effects: [], model_count_starting: 1 },
    });
    const deploying = { extra: [reserved], legal: { 4: ["deploy"] as ActionKind[] } };
    const to = { x: 900, y: 340 };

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
      expect(board.setDraft).toHaveBeenLastCalledWith(
        expect.objectContaining({ facing: 8 }),
        expect.anything(),
      );
      act(() => play.turn(-8));
      act(() => play.turn(-8));
      expect(board.setDraft).toHaveBeenLastCalledWith(
        expect.objectContaining({ facing: 56 }),
        expect.anything(),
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

describe("moving by dragging", () => {
  it("takes an own Unit that can Move: selects it, arms Move, stages the drop", () => {
    const { play, board, pick, act, dispose } = setup({ crew });
    act(() => play.drag(drag(600, 2)));
    expect(board.select).toHaveBeenCalledWith(5);
    expect(play.action()).toBe("move");
    expect(play.staged()).toEqual({ kind: "move", unit: 5, leader: 2, to: { x: 600, y: 600 } });
    expect(play.armed({ kind: "action", action: "move" })).toBe(true);
    expect(play.ready({ kind: "action", action: "move" })).toBe(true);
    pick(5);
    expect(play.action()).toBe("move");
    dispose();
  });

  it("arms Disengage for an engaged Unit", () => {
    const { play, act, dispose } = setup({ legal: { 5: ["disengage", "hold"] } });
    act(() => play.drag(drag(600)));
    expect(play.action()).toBe("disengage");
    expect(play.staged()).toMatchObject({ kind: "disengage", unit: 5, to: { x: 600, y: 600 } });
    dispose();
  });

  it("does not take a Unit for the opponent, nor one that cannot move", () => {
    const theirs = setup({ seat: 1 });
    theirs.act(() => theirs.play.drag(drag(600)));
    expect(theirs.play.staged()).toBeNull();
    expect(theirs.play.draggable(units[0] as Unit)).toBe(false);
    theirs.dispose();
    const held = setup({ legal: { 5: ["hold"] } });
    held.act(() => held.play.drag(drag(600)));
    expect(held.play.staged()).toBeNull();
    held.dispose();
  });

  it("keeps the end when Run is chosen after a drag", () => {
    const { play, act, dispose } = setup({ legal: { 5: ["move", "run", "hold"] } });
    act(() => play.drag(drag(600)));
    act(() => play.chooseAction("run"));
    expect(play.action()).toBe("run");
    expect(play.staged()).toEqual({ kind: "run", unit: 5, leader: 0, to: { x: 600, y: 600 } });
    expect(play.ready({ kind: "action", action: "run" })).toBe(true);
    dispose();
  });

  it("places any other Model by hand once the end is down, and Reset puts it back", () => {
    const { play, board, act, dispose } = setup({ crew });
    act(() => play.drag(drag(600)));
    const stood = [
      { model: 1, at: { x: 560, y: 500 } },
      { model: 2, at: { x: 500, y: 560 } },
    ];
    expect(board.setPlaced).toHaveBeenLastCalledWith(stood);
    act(() => play.drag(drag(650, 1)));
    expect(board.setPlaced).toHaveBeenLastCalledWith([
      { model: 1, at: { x: 650, y: 650 } },
      stood[1],
    ]);
    expect(play.staged()).toMatchObject({ leader: 0, to: { x: 600, y: 600 } });
    act(play.resetPlaced);
    expect(board.setPlaced).toHaveBeenLastCalledWith(stood);
    dispose();
  });

  it("drops leader and followers on cancel and on Esc, once the Leading Model is down", () => {
    for (const drop of ["cancelStaged", "back"] as const) {
      const { play, board, act, dispose } = setup({ crew });
      act(() => play.chooseAction("move"));
      expect(play.cancellable()).toBe(false);
      act(() => play.drag(drag(600)));
      act(() => play.drag(drag(650, 1)));
      expect(play.cancellable()).toBe(true);
      act(play[drop]);
      expect(play.cancellable()).toBe(false);
      expect(play.action()).toBeNull();
      expect(play.staged()).toBeNull();
      expect(play.hasPlaced()).toBe(false);
      expect(board.selected()).toBe(5);
      dispose();
    }
  });

  it("keeps the shape in Keep shape mode, and puts it back on Reset", () => {
    const { play, board, act, dispose } = setup({ crew });
    try {
      act(() => play.setFormation("keep"));
      act(() => play.drag(drag(600)));
      const kept = [
        { model: 1, at: { x: 660, y: 600 } },
        { model: 2, at: { x: 600, y: 660 } },
      ];
      expect(board.setPlaced).toHaveBeenLastCalledWith(kept);
      act(() => play.drag(drag(650, 1)));
      expect(board.setPlaced).toHaveBeenLastCalledWith([
        { model: 1, at: { x: 650, y: 650 } },
        { model: 2, at: { x: 600, y: 660 } },
      ]);
      expect(play.hasPlaced()).toBe(true);
      act(play.resetPlaced);
      expect(play.hasPlaced()).toBe(false);
      expect(board.setPlaced).toHaveBeenLastCalledWith(kept);
      // Back to "By hand" the others stand where they were.
      act(() => play.setFormation("auto"));
      expect(board.setPlaced.mock.lastCall?.[0][0]).toEqual({ model: 1, at: { x: 560, y: 500 } });
    } finally {
      play.setFormation("auto");
      dispose();
    }
  });

  it("restores the shape after an end dragged against the edge and back", () => {
    const { play, board, act, dispose } = setup({ crew });
    try {
      act(() => play.setFormation("keep"));
      act(() => play.drag(drag(600, 0, "move")));
      const kept = board.setPlaced.mock.lastCall;
      // The map is 4000 wide: the Model 60 ahead of the leader is clamped at the edge.
      act(() => play.drag(drag(3990, 0, "move")));
      act(() => play.drag(drag(600, 0, "move")));
      expect(board.setPlaced.mock.lastCall).toEqual(kept);
      // Keep shape's own Models are not hand placements.
      expect(play.hasPlaced()).toBe(false);
    } finally {
      play.setFormation("auto");
      dispose();
    }
  });

  it("says the reach beside the length", () => {
    const { play, act, dispose } = setup({ reach: 600 });
    act(() => play.drag(drag(600)));
    expect(play.preview().lines).toEqual(['Move 5.40" / 6.00"']);
    expect(play.readout()).toEqual({ lines: ['Move 5.40" / 6.00"'], bad: false });
    dispose();
  });
});
