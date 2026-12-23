// The ability flows through the play controller: from the action bar, a Reaction, an input.
import { createRoot, createSignal, flush } from "solid-js";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { Command, Decision, GameView, Unit } from "../../gen/engine";
import type { BoardModel } from "../board/board-state";
import { createPlay } from "./play-state";
import { activation } from "./test-decisions";

const text = (id: string, cost: unknown = null, options: string[] = []) => ({
  id,
  name: id,
  text: "words",
  cost,
  options,
});
const orders_options = ["Critical Hit (2)", "Ignore Disengage", "Remove Activation Marker"];
const content = {
  units: [
    {
      id: "marine",
      name: "Marine",
      abilities: [text("orders", { amount: 1 }, orders_options), text("consume")],
      upgrades: [],
    },
    {
      id: "hydralisk",
      name: "Hydralisk",
      abilities: [],
      upgrades: [],
      base_diameter_mm: 50,
      base_shape: { oval: { width_mm: 20 } },
    },
    { id: "ravager", name: "Ravager", base_diameter_mm: 50, base_shape: { round: {} } },
  ],
  faction_cards: [
    { id: "khalai", name: "Khalai", faction: "protoss", resource: 2, abilities: [text("daeuhl")] },
    {
      id: "daelaam",
      name: "Daelaam",
      faction: "protoss",
      resource: 1,
      abilities: [text("ancestral_wisdom")],
    },
  ],
  tactical_cards: [],
  creep_cards: [],
  virus_cards: [],
} as unknown as ContentData;

const unitAt = (id: number, owner: number, x: number) => ({
  id,
  owner,
  profile: "marine",
  activated_in: null,
  deployed: true,
  models: [{ position: { x, y: 100 }, base: { circle: { radius: 40 } } }],
});

const oval = { oval: { radius: 79, half_spine: 118 } };

// `shaped`: Unit 1 is an oval turned 4 steps; Unit 3, in Reserves, is a Hydralisk.
const unitsOf = (shaped: boolean, models: number) => {
  const one = unitAt(1, 0, 100);
  const stand = (_: unknown, index: number) => unitAt(1, 0, 100 + 200 * index).models;
  const mine = { ...one, models: Array.from({ length: models }, stand).flat() };
  const own = shaped
    ? { ...mine, models: mine.models.map((model) => ({ ...model, base: oval, facing: 4 })) }
    : mine;
  const reserved = { ...unitAt(3, 0, 0), models: [], profile: shaped ? "hydralisk" : "marine" };
  // The Decoy the acting Unit just made: its answer is a move of this one.
  const decoy = { ...unitAt(4, 0, 700), profile: "holo_decoy", summoned_by: 1 };
  return [own, unitAt(2, 1, 500), reserved, decoy];
};

const viewOf = (decision: Decision, tokens: unknown[] = [], shaped = false, models = 1) =>
  ({
    decisions: [decision],
    tokens,
    units: unitsOf(shaped, models),
    players: [
      {
        cards: [
          { card: { faction: "khalai" }, exhausted: false },
          { card: { faction: "daelaam" }, exhausted: false },
        ],
      },
    ],
    map: { width: 2000, height: 2000 },
    markers: [],
    phase: "movement",
  }) as unknown as GameView;

// What the engine lists: who may discount and pay, the options, and the Units a Trigger names.
const aims = (target_kind: string | null, takes_path = false) => ({ target_kind, takes_path });
const orders = {
  owner: { unit: 1 },
  ability: "orders",
  discounts: [1],
  option_count: 3,
  ...aims("unit"),
};
const only = { discounts: [], option_count: 1 };
const daeuhl = { owner: { card: 0 }, ability: "daeuhl", ...only, ...aims(null) };
const wall = { owner: { unit: 1 }, ability: "force_wall", ...only, ...aims("point") };
const push = { owner: { unit: 1 }, ability: "telekinetic_push", ...only, ...aims("point") };
const blink = { owner: { unit: 1 }, ability: "blink", ...only, ...aims(null, true) };
const comsat = { owner: { card: 0 }, ability: "comsat_station", ...only, ...aims("edge") };
const stretch = (side: string, b: { x: number; y: number }) => ({
  edge: { side, from: 0, to: 2000 },
  line: { a: { x: 0, y: 0 }, b },
});
const free = [stretch("left", { x: 0, y: 2000 }), stretch("top", { x: 2000, y: 0 })];
const engine = {
  previewMove: () => ({ ok: { check: { problem: null }, snapped: null } }),
  freeEdges: () => ({ ok: free }),
  // A Storm takes one point; the walls take two.
  pointTargets: (_: GameView, { ability, targets }: { ability: string; targets: unknown[] }) => {
    const takes = ability === "psionic_storm" ? 1 : 2;
    return { ok: { cells: targets.length < takes ? "#" : "." } };
  },
  // Anywhere on a 1 inch grid may be ended on; a Deploy at an indicator only at its spot.
  moveReach: () => ({ ok: grid }),
  deployReach: () => ({ ok: { ...grid, cells: "#", columns: 1, rows: 1, first: indicated } }),
  legalActions: () => ({ ok: [] }),
  // A one-target ability: once it is named, no other may follow it.
  abilityTargets: (_: GameView, { targets }: { targets: unknown[] }) => ({
    ok: targets.length === 0 ? reach : [],
  }),
  // What the cards still owe: a card discount takes 1 off, a Consume all of it.
  abilityDue: (_: GameView, __: unknown, discounts: object[]) => ({
    ok:
      owed === null
        ? null
        : discounts.reduce<number>((due, one) => Math.max(0, due - ("card" in one ? 1 : 2)), owed),
  }),
  usableAbilities: () => ({
    ok: [
      { ...orders, payers: [0, 1], named: [] },
      { ...wall, payers: [], named: [] },
      { ...push, payers: [], named: [] },
    ],
  }),
  tokenBase: () => ({ ok: { oval: { radius: 79, half_spine: 118 } } }),
  eligibleReactions: () => ({ ok: [{ ...daeuhl, payers: [1], named: [2, 1] }] }),
} as unknown as Engine;

// What the mock engine takes as a first target, and what an ability costs after passives.
let reach = [2];
let owed: number | null = 2;
afterEach(() => {
  reach = [2];
  owed = 2;
});

const window = () =>
  ({
    reaction_window: { player: 0, trigger: { charge_declared: { unit: 2, targets: [1] } } },
  }) as unknown as Decision;
// A Unit's Reaction, which `content` prints at 1 and `unpriced` free.
const shout = { owner: { unit: 1 }, ability: "orders", ...only, ...aims(null), named: [] };
const reacting = (...found: unknown[]) =>
  ({ ...engine, eligibleReactions: () => ({ ok: found }) }) as unknown as Engine;
const unpriced = {
  ...content,
  units: content.units.map((unit) => ({ ...unit, abilities: [text("orders")] })),
} as ContentData;

const centre = { x: 900, y: 900 };
const indicated = { x: 940, y: 900 };
const grid = {
  first: { x: 0, y: 0 },
  step: 100,
  columns: 21,
  rows: 21,
  base: null,
  cells: "#".repeat(441),
};
const _spot = { base: { circle: { radius: 40 } } };

/** The input asking where Unit 1, of `models` Models, comes out at its token. */
function emerging(ability: string, kind: string, models: number) {
  const input = {
    ability_input: { player: 0, owner: { unit: 1 }, ability, kind: "generic" },
  } as unknown as Decision;
  return setup(input, [{ kind, from_unit: 1, circle: { centre } }], false, [], models);
}

const chips = (play: ReturnType<typeof createPlay>) =>
  play
    .menu()
    ?.rows.flat()
    .map((chip) => chip.label) ?? [];

/** The engine, listing `extra` beside its own abilities. */
function listing(extra: unknown[]): Engine {
  const own = engine.usableAbilities as unknown as () => { ok: unknown[] };
  return { ...engine, usableAbilities: () => ({ ok: [...own().ok, ...extra] }) } as Engine;
}

function setup(
  decision: Decision,
  tokens: unknown[] = [],
  shaped = false,
  extra: unknown[] = [],
  models = 1,
  other: Engine | null = null,
  told: ContentData = content,
) {
  const [selected, select] = createSignal<number | null>(null, { ownedWrite: true });
  let arriving: Unit | null = null;
  let drafted: unknown = null;
  const board = {
    selected,
    select,
    observer: () => null,
    setReach: vi.fn(),
    showDraft: vi.fn(),
    setPlaced: vi.fn(),
    setFollowerAim: vi.fn(),
    setArriving: vi.fn((unit: Unit | null) => {
      arriving = unit;
    }),
    setDeployReach: vi.fn(),
    unitOf: (id: number) =>
      arriving?.id === id
        ? arriving
        : viewOf(decision, tokens, shaped, models).units.find((unit) => unit.id === id),
    setDraft: vi.fn((move: unknown) => {
      drafted = move;
    }),
    draft: () => drafted,
    preview: vi.fn(() => ({ kind: "waiting" })),
    setDeployPick: vi.fn(),
    setPointAim: vi.fn(),
    shading: vi.fn(() => ({ kind: "waiting" })),
    setMarked: vi.fn(),
    setBlast: vi.fn(),
    setSpot: vi.fn(),
    setGhosts: vi.fn(),
    setAble: vi.fn(),
    setCasualties: vi.fn(),
    setReadout: vi.fn(),
  };
  const sent: Command[] = [];
  const made = createRoot((dispose) => {
    const [view] = createSignal(viewOf(decision, tokens, shaped, models));
    const play = createPlay({
      view,
      seat: () => 0,
      engine: () => other ?? (extra.length > 0 ? listing(extra) : engine),
      content: () => told,
      open: () => true,
      send: (command) => sent.push(command),
      board: board as unknown as BoardModel,
    });
    return { play, dispose };
  });
  flush();
  const act = (run: () => void) => {
    run();
    flush();
  };
  const choose = (label: string) => {
    const entry = made.play
      .menu()
      ?.rows.flat()
      .find((other) => other.label === label);
    if (entry === undefined) throw new Error(`No entry ${label}.`);
    act(entry.choose);
  };
  // As a click on the chip, so that a second one may send.
  const click = (label: string, nth = 0) => {
    const entry = made.play
      .menu()
      ?.rows.flat()
      .filter((other) => other.label === label)[nth];
    if (entry === undefined) throw new Error(`No entry ${label}.`);
    act(() => made.play.fire({ kind: "entry", entry }));
  };
  return { ...made, sent, act, choose, click, board };
}

describe("abilities in play", () => {
  it("lists the usable abilities from the action bar and sends the one aimed", () => {
    const { play, sent, act, choose, dispose } = setup(activation());
    act(() => play.tap(1, { x: 100, y: 100 }));
    expect(play.actions()).toEqual(["ability"]);
    act(() => play.chooseAction("ability"));
    choose("orders");
    expect(play.ability()).toEqual({ name: "orders", text: "words" });
    act(() => play.tap(2, { x: 500, y: 100 }));
    choose("Ignore Disengage");
    expect(sent).toEqual([]);
    act(play.confirm);
    expect(sent).toEqual([
      {
        use_ability: {
          unit: 1,
          owner: { unit: 1 },
          ability: "orders",
          targets: [{ unit: 2 }],
          payment: [],
          option: 1,
          path: null,
          discounts: [],
          facings: [],
        },
      },
    ]);
    dispose();
  });

  it("splits the abilities into the Unit's own and the player's cards", () => {
    const card = { ...daeuhl, payers: [], named: [] };
    const { play, act, dispose } = setup(activation(), [], false, [card]);
    act(() => play.tap(1, { x: 100, y: 100 }));
    expect(play.abilitySources()).toEqual(["unit", "card"]);
    act(() => play.chooseAction("ability", "card"));
    expect(chips(play)).toEqual(["daeuhl (Khalai)"]);
    expect(play.armed({ kind: "ability", source: "card" })).toBe(true);
    expect(play.armed({ kind: "ability", source: "unit" })).toBe(false);
    act(() => play.fire({ kind: "ability", source: "unit" }));
    expect(chips(play)).toEqual(["orders", "force_wall", "telekinetic_push"]);
    dispose();
  });

  it("uses a card's ability from the card itself", () => {
    const card = { ...daeuhl, payers: [], named: [] };
    const other = { ...comsat, owner: { card: 1 }, payers: [], named: [] };
    const { play, act, dispose } = setup(activation(), [], false, [card, other]);
    act(() => play.tap(1, { x: 100, y: 100 }));
    expect(play.usableCards()).toEqual([0, 1]);
    // Card 1 has the one ability: it opens at once, with nothing to pick from.
    act(() => play.fire({ kind: "ability", source: "card", card: 1 }));
    expect(play.menu()?.note).not.toBe("Pick an ability.");
    expect(play.armed({ kind: "ability", source: "card", card: 1 })).toBe(true);
    expect(play.armed({ kind: "ability", source: "card", card: 0 })).toBe(false);
    dispose();
  });

  it("widens to every card when the Tactical cards petal follows a card click", () => {
    const card = { ...daeuhl, payers: [], named: [] };
    const other = { ...comsat, owner: { card: 1 }, payers: [], named: [] };
    const { play, act, dispose } = setup(activation(), [], false, [card, other]);
    act(() => play.tap(1, { x: 100, y: 100 }));
    act(() => play.fire({ kind: "ability", source: "card", card: 1 }));
    expect(play.armed({ kind: "ability", source: "card" })).toBe(false);
    act(() => play.fire({ kind: "ability", source: "card" }));
    expect(chips(play)).toEqual(["daeuhl (Khalai)", "comsat_station (Daelaam)"]);
    dispose();
  });

  it("forgets the card filter when the Action is dropped", () => {
    const card = { ...daeuhl, payers: [], named: [] };
    const other = { ...comsat, owner: { card: 1 }, payers: [], named: [] };
    const { play, act, dispose } = setup(activation(), [], false, [card, other]);
    act(() => play.tap(1, { x: 100, y: 100 }));
    act(() => play.fire({ kind: "ability", source: "card", card: 1 }));
    act(() => play.back());
    act(() => play.back());
    act(() => play.fire({ kind: "ability", source: "card" }));
    expect(chips(play)).toEqual(["daeuhl (Khalai)", "comsat_station (Daelaam)"]);
    dispose();
  });

  it("lists only that card's abilities when it has several", () => {
    const first = { ...daeuhl, payers: [], named: [] };
    const second = { ...comsat, payers: [], named: [] };
    const other = { ...comsat, owner: { card: 1 }, payers: [], named: [] };
    const { play, act, dispose } = setup(activation(), [], false, [first, second, other]);
    act(() => play.tap(1, { x: 100, y: 100 }));
    act(() => play.fire({ kind: "ability", source: "card", card: 0 }));
    expect(chips(play)).toEqual(["daeuhl (Khalai)", "comsat_station (Khalai)"]);
    dispose();
  });

  it("offers no card to use when no Action is asked of you", () => {
    const trigger = { charge_declared: { unit: 2, targets: [1] } };
    const window = { reaction_window: { player: 1, trigger } } as unknown as Decision;
    const card = { ...daeuhl, payers: [], named: [] };
    const { play, dispose } = setup(window, [], false, [card]);
    expect(play.usableCards()).toEqual([]);
    dispose();
  });

  it("stages Decline in a Reaction Window, and a Reaction only when chosen", () => {
    const trigger = { charge_declared: { unit: 2, targets: [1] } };
    const window = { reaction_window: { player: 0, trigger } } as unknown as Decision;
    const { play, sent, act, choose, dispose } = setup(window);
    expect(play.staged()).toEqual({ kind: "pass" });
    choose("daeuhl (Khalai)");
    expect(play.staged()).toEqual({
      kind: "react",
      unit: 1,
      ability: "daeuhl",
      targets: [],
      payment: [],
      discounts: [],
    });
    choose("Decline");
    expect(play.staged()).toEqual({ kind: "pass" });
    expect(play.ability()).toBeNull();
    act(play.confirm);
    expect(sent).toEqual([{ decline_reaction: {} }]);
    dispose();
  });

  it("sends a Reaction on the second click of its name", () => {
    const reaction = reacting(shout);
    const { play, sent, click, dispose } = setup(window(), [], false, [], 1, reaction, unpriced);
    click("orders (Marine)");
    expect(play.staged()).toMatchObject({ kind: "react", unit: 1 });
    expect(sent).toEqual([]);
    click("orders (Marine)");
    expect(sent).toEqual([
      { react: { unit: 1, ability: "orders", targets: [], payment: [], discounts: [] } },
    ]);
    dispose();
  });

  it("asks for a second click, not a Confirm, to use a Reaction with nothing to pick", () => {
    const reaction = reacting(shout);
    const { play, click, dispose } = setup(window(), [], false, [], 1, reaction, unpriced);
    click("orders (Marine)");
    expect(play.menu()?.note).toBe("Click it again to use it.");
    dispose();
  });

  it("waits for a Reaction's target before the second click sends it", () => {
    const aimed = { ...shout, ...aims("unit") };
    const { play, sent, act, click, dispose } = setup(
      window(),
      [],
      false,
      [],
      1,
      reacting(aimed),
      unpriced,
    );
    click("orders (Marine)");
    const entry = () => play.menu()?.rows[0]?.[1];
    expect(entry()?.selected).toBe(true);
    expect(play.ready({ kind: "entry", entry: entry() as never })).toBe(false);
    click("orders (Marine)");
    expect(sent).toEqual([]);
    act(() => play.tap(2, { x: 500, y: 100 }));
    click("orders (Marine)");
    expect(sent).toMatchObject([{ react: { targets: [{ unit: 2 }] } }]);
    dispose();
  });

  it("puts a second Unit tapped in the place of a Reaction's only target", () => {
    reach = [2, 4];
    const card = reacting({ ...daeuhl, ...aims("unit"), payers: [], named: [1] });
    const { play, act, click, dispose } = setup(window(), [], false, [], 1, card);
    click("daeuhl (Khalai)");
    act(() => play.tap(2, { x: 500, y: 100 }));
    act(() => play.tap(4, { x: 700, y: 100 }));
    expect(play.staged()).toMatchObject({ kind: "react", targets: [{ unit: 4 }] });
    dispose();
  });

  it("takes for a Reaction only a Unit the engine would, before it is said whose it is", () => {
    const card = reacting({ ...daeuhl, ...aims("unit"), payers: [], named: [2] });
    const { play, board, act, click, choose, dispose } = setup(window(), [], false, [], 1, card);
    click("daeuhl (Khalai)");
    expect(board.setMarked).toHaveBeenLastCalledWith([2]);
    act(() => play.tap(4, { x: 700, y: 100 }));
    expect(play.menu()?.note).toBe("Choose a Unit: tap it on the map.");
    act(() => play.tap(2, { x: 500, y: 100 }));
    choose("For Marine");
    expect(play.staged()).toMatchObject({ kind: "react", unit: 1, targets: [{ unit: 2 }] });
    dispose();
  });

  it("names each next step of a card Reaction whose Trigger names no own Unit", () => {
    const card = reacting({ ...daeuhl, payers: [], named: [2] });
    const { play, sent, click, choose, dispose } = setup(window(), [], false, [], 1, card);
    click("daeuhl (Khalai)");
    expect(play.menu()?.note).toBe("Choose which of your Units it is for.");
    click("daeuhl (Khalai)");
    expect(sent).toEqual([]);
    choose("For Marine");
    expect(play.menu()?.note).toBe("Click it again to use it.");
    click("daeuhl (Khalai)");
    expect(sent).toMatchObject([{ react: { unit: 1, ability: "daeuhl" } }]);
    dispose();
  });

  it("asks for a second click once a card Reaction's target is picked", () => {
    const card = reacting({ ...daeuhl, ...aims("unit"), payers: [], named: [1] });
    const { play, act, click, dispose } = setup(window(), [], false, [], 1, card);
    click("daeuhl (Khalai)");
    expect(play.menu()?.note).toBe("Choose a Unit: tap it on the map.");
    act(() => play.tap(2, { x: 500, y: 100 }));
    expect(play.menu()?.note).toBe("Click it again to use it.");
    dispose();
  });

  it("asks for the Model to remove while a Reaction's Consume is picked", () => {
    const { play, click, choose, dispose } = setup(window(), [], false, [], 1, reacting(shout));
    click("orders (Marine)");
    choose("Consume");
    expect(play.menu()?.note).toBe("Tap the Friendly Model to remove.");
    dispose();
  });

  it("sends on the second click a Reaction whose cost the player chooses", () => {
    owed = null;
    const { play, sent, act, click, dispose } = setup(window(), [], false, [], 1, reacting(shout));
    click("orders (Marine)");
    click("orders (Marine)");
    // The engine refuses a chosen cost paid with no card.
    expect(sent).toEqual([]);
    act(() => play.pay(0));
    click("orders (Marine)");
    expect(sent).toMatchObject([{ react: { ability: "orders", payment: [0] } }]);
    dispose();
  });

  it("does not send a Reaction not yet paid for", () => {
    const { sent, click, dispose } = setup(window(), [], false, [], 1, reacting(shout));
    click("orders (Marine)");
    click("orders (Marine)");
    expect(sent).toEqual([]);
    dispose();
  });

  it("selects only the clicked Unit's Reaction where two Units have the same one", () => {
    const other = { ...shout, owner: { unit: 3 } };
    const both = reacting(shout, other);
    const { play, sent, click, dispose } = setup(window(), [], false, [], 1, both, unpriced);
    const selected = () => play.menu()?.rows[0]?.map((entry) => entry.selected);
    click("orders (Marine)");
    expect(selected()).toEqual([false, true, false]);
    click("orders (Marine)", 1);
    expect(selected()).toEqual([false, false, true]);
    expect(sent).toEqual([]);
    click("orders (Marine)", 1);
    expect(sent).toMatchObject([{ react: { unit: 3 } }]);
    dispose();
  });

  it("stages the Move of an input that names where a Unit is set, as any move", () => {
    const input = {
      ability_input: { player: 0, owner: { unit: 1 }, ability: "orders", kind: "path" },
    } as unknown as Decision;
    const { play, act, board, dispose } = setup(input);
    act(() => play.tap(null, { x: 300, y: 500 }));
    expect(board.setDraft.mock.lastCall?.[0]).toMatchObject({
      unit: 1,
      ability: "orders",
      to: { x: 300, y: 500 },
    });
    dispose();
  });

  it("moves a Holo Decoy as a move, dragged where it stands, not as an arrival", () => {
    const input = {
      ability_input: { player: 0, owner: { unit: 1 }, ability: "holo_decoy", kind: "path" },
    } as unknown as Decision;
    const made = setup(input);
    expect(made.play.draggable({ id: 4 } as unknown as Unit)).toBe(true);
    made.act(() =>
      made.play.drag({ phase: "end", unit: 4, leading_model: 0, to: { x: 300, y: 500 } }),
    );
    expect(made.board.setDraft.mock.lastCall?.[0]).toMatchObject({
      unit: 4,
      to: { x: 300, y: 500 },
    });
    made.dispose();
  });

  // The engine snaps these to the token; the web asks it for the preview at the tapped spot.
  it.each([
    ["psionic_transfer", "shade", 1],
    ["deep_tunnel", "ravager_burrow", 2],
    ["deep_tunnel", "ravager_burrow", 1],
  ])("previews %s's move at the spot tapped, for the engine to snap", (ability, kind, models) => {
    const { act, play, board, dispose } = emerging(ability, kind, models);
    act(() => play.tap(null, { x: 1000, y: 900 }));
    expect(board.setDraft.mock.lastCall?.[0]).toMatchObject({
      unit: 1,
      ability,
      to: { x: 1000, y: 900 },
    });
    expect(play.staged()).toMatchObject({ path: { to: { x: 1000, y: 900 } } });
    dispose();
  });

  it("opens the picker for an ability input, and Decline declines it", () => {
    const input = {
      ability_input: { player: 0, owner: { unit: 1 }, ability: "orders", kind: "targets" },
    } as unknown as Decision;
    const { play, sent, act, dispose } = setup(input);
    expect(play.ability()?.name).toBe("orders");
    expect(play.confirmable()).toBe(false);
    act(() => play.select(2));
    expect(play.confirmable()).toBe(true);
    act(play.pass);
    act(play.confirm);
    expect(sent).toEqual([{ ability_input: { targets: [], path: null, decline: true } }]);
    dispose();
  });
});

describe("aiming an ability", () => {
  const aimed = (name = "orders") => {
    const made = setup(activation(), [], false, [blink]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose(name);
    return made;
  };
  const labels = (made: ReturnType<typeof aimed>) =>
    made.play
      .menu()
      ?.rows.flat()
      .map((entry) => entry.label) ?? [];

  it("shades where an ability may move its Unit", () => {
    const reach = { unit: 1, leader: 0, distance: null, facing: null, ability: "blink" };
    const listed = { ...blink, payers: [], named: [] };
    const made = setup(activation(), [], false, [{ ...listed, ability: "leap" }, listed]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("blink");
    expect(made.board.setReach).toHaveBeenLastCalledWith(expect.objectContaining(reach));
    made.act(made.play.back);
    expect(made.board.setReach).toHaveBeenLastCalledWith(null);
    made.dispose();
  });

  it("summons where tapped, on the acting Unit's Base too (#89)", () => {
    const arrives = { profile: "hydralisk", models: 1 };
    const decoy = { owner: { unit: 1 }, ability: "holo_decoy", ...only, ...aims(null, true) };
    const made = setup(activation(), [], false, [{ ...decoy, arrives, payers: [], named: [] }]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("holo_decoy");
    expect(made.board.setArriving).toHaveBeenLastCalledWith(expect.objectContaining({ id: 1 }));
    expect(made.board.setReach).toHaveBeenLastCalledWith(expect.objectContaining({ unit: 1 }));
    made.act(() => made.play.tap(null, { x: 300, y: 500 }));
    expect(made.board.setDraft.mock.lastCall?.[0]).toMatchObject({
      unit: 1,
      to: { x: 300, y: 500 },
    });
    made.dispose();
  });

  describe("placing the rest of a Unit by hand after it moved", () => {
    // The first shaded cell nearest a tap; Auto coherency's spot; what the engine accepts.
    const cells = { first: { x: 400, y: 400 }, step: 100, columns: 1, rows: 1, cells: "#" };
    const auto = { x: 700, y: 700 };
    const manual = [{ x: 400, y: 400 }];
    const placing = {
      ...listing([{ ...blink, shaded: true, payers: [], named: [] }]),
      followerReach: vi.fn(() => ({ ok: cells })),
      autoCoherency: () => ({ ok: { spots: [{ model: 1, at: auto }], in_coherency: true } }),
      previewMove: (_: GameView, __: unknown, placed: unknown[]) => ({
        ok: {
          check: { problem: null },
          spots: [{ model: 1, at: auto, in_coherency: true, facing: 0 }],
          followers_check: placed.length > 0 ? { problem: null, out_of_coherency: [] } : null,
          reach: null,
          snapped: null,
        },
      }),
    } as unknown as Engine;

    const moved = (preview?: object, engine = placing) => {
      const made = setup(activation(), [], false, [], 2, engine);
      if (preview) made.board.preview.mockReturnValue({ kind: "ok", value: preview } as never);
      made.act(() => made.play.tap(1, { x: 100, y: 100 }));
      made.act(() => made.play.chooseAction("ability"));
      made.choose("blink");
      made.act(() => made.play.tap(null, { x: 300, y: 500 }));
      return made;
    };
    const aimOf = (made: ReturnType<typeof moved>) => made.board.setFollowerAim.mock.lastCall?.[0];

    it("shades where the next Follower may go, in place of the reach", () => {
      const made = moved();
      expect(aimOf(made)).toMatchObject({ model: 1, placed: [], move: { ability: "blink" } });
      expect(made.board.setReach).toHaveBeenLastCalledWith(null);
      expect(made.play.cohering()).toBe(true);
      made.dispose();
    });

    it("places it where tapped, and sends every Follower where it is", () => {
      const made = moved();
      made.act(() => made.play.tap(null, { x: 420, y: 420 }));
      expect(made.board.setPlaced).toHaveBeenLastCalledWith([{ model: 1, at: manual[0] }]);
      expect(made.play.staged()).toMatchObject({ path: { to: { x: 300, y: 500 } } });
      made.act(made.play.confirm);
      expect(made.sent[0]).toMatchObject({ use_ability: { path: { followers: manual } } });
      made.dispose();
    });

    it("takes the move back on X, and aiming again sets the Leading Model down anew", () => {
      const made = moved();
      made.act(made.play.cancelStaged);
      expect(made.play.staged()).toBeNull();
      expect(made.board.setPlaced).toHaveBeenLastCalledWith([]);
      made.act(() => made.play.chooseAction("ability"));
      made.choose("blink");
      made.act(() => made.play.tap(null, { x: 500, y: 700 }));
      expect(made.play.staged()).toMatchObject({ path: { leader: 0, to: { x: 500, y: 700 } } });
      expect(aimOf(made)).toMatchObject({ model: 1, move: { to: { x: 500, y: 700 } } });
      made.dispose();
    });

    it("places them for the player with Auto coherency", () => {
      const made = moved();
      made.act(made.play.autoCoherency);
      expect(made.board.setPlaced).toHaveBeenLastCalledWith([{ model: 1, at: auto }]);
      made.dispose();
    });

    it("holds the send while the engine would refuse the Followers", () => {
      const move = { unit: 1, leader: 0, to: { x: 300, y: 500 } };
      const refused = { move, check: { problem: null }, lost: [] };
      const made = moved({ ...refused, hand_problem: "not_in_coherency" });
      expect(made.play.preview()).toMatchObject({ ready: false, bad: true });
      expect(made.play.confirmable()).toBe(false);
      made.dispose();
    });

    // Unit 1's Models stand at (100,100) and (300,100): taps there hit them, not ghosts.
    it("places on a tap on the Unit's own Models, keeping the Leading Model down", () => {
      const made = moved();
      made.act(() => made.play.tap(1, { x: 420, y: 420 }));
      made.act(() => made.play.tap(1, { x: 100, y: 100 }));
      expect(made.board.setPlaced).toHaveBeenLastCalledWith([{ model: 1, at: manual[0] }]);
      expect(made.play.staged()).toMatchObject({ path: { leader: 0, to: { x: 300, y: 500 } } });
      made.dispose();
    });

    it("holds the send where a Model with no spot is left and others are placed by hand", () => {
      const move = { unit: 1, leader: 0, to: { x: 300, y: 500 } };
      const placed = [{ model: 1, at: manual[0] }];
      const short = { move, check: { problem: null }, lost: [2], manual: [], placed };
      const made = moved({ ...short, hand_problem: null });
      expect(made.play.preview()).toMatchObject({ ready: false, bad: true, lost: [2] });
      expect(made.play.confirmable()).toBe(false);
      made.dispose();
    });
  });

  it("draws the new Ravager where Ravager Morph would set it", () => {
    const kind = aims("model", true);
    const arrives = { profile: "ravager", models: 1 };
    const morph = { owner: { card: 0 }, ability: "ravager_morph", ...only, ...kind, arrives };
    const made = setup(activation(), [], false, [{ ...morph, payers: [], named: [] }]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability", "card"));
    made.choose("ravager_morph (Khalai)");
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.tap(null, { x: 300, y: 500 }));
    expect(made.board.setArriving).toHaveBeenLastCalledWith(
      expect.objectContaining({
        models: [expect.objectContaining({ base: { circle: { radius: 98 } } })],
      }),
    );
    expect(made.board.setDraft.mock.lastCall?.[0]).toMatchObject({ to: { x: 300, y: 500 } });
    made.dispose();
  });

  it("names the free table edge nearest a tap, on a Unit or off it", () => {
    const made = setup(activation(), [], false, [{ ...comsat, payers: [], named: [] }]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability", "card"));
    made.choose("comsat_station (Khalai)");
    const lines = free.map(({ line }) => line);
    const shown = (edges: unknown[]) => ({ edges });
    expect(made.board.setDeployPick).toHaveBeenLastCalledWith(shown(lines));
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    made.act(() => made.play.tap(null, { x: 100, y: 700 }));
    expect(made.board.setDeployPick).toHaveBeenLastCalledWith(shown([lines[0]]));
    made.act(made.play.confirm);
    expect(made.sent[0]).toMatchObject({ use_ability: { targets: [{ edge: free[0]?.edge }] } });
    made.dispose();
  });

  it("snaps a tapped point into the shaded area, and moves the open one on a tap by it", () => {
    const made = aimed("force_wall");
    const shading = { first: { x: 400, y: 400 }, step: 100, columns: 1, rows: 1, cells: "#" };
    made.board.shading.mockReturnValue({ kind: "ok", value: shading } as never);
    expect(made.board.setPointAim).toHaveBeenLastCalledWith(
      expect.objectContaining({ unit: 1, ability: "force_wall", targets: [] }),
      expect.anything(),
    );
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    expect(made.play.staged()).toMatchObject({ targets: [{ point: { x: 400, y: 400 } }] });
    made.act(() => made.play.tap(null, { x: 410, y: 400 }));
    expect(made.play.staged()).toMatchObject({ targets: [{ point: { x: 400, y: 400 } }] });
    made.act(made.play.back);
    expect(made.board.setPointAim).toHaveBeenLastCalledWith(null);
    made.dispose();
  });

  it("moves the point of an ability that takes one, on a second tap", () => {
    const kind = { owner: { unit: 1 }, ability: "psionic_storm", ...only, ...aims("point") };
    const made = setup(activation(), [], false, [{ ...kind, payers: [], named: [] }]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("psionic_storm");
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    expect(made.board.setPointAim).toHaveBeenLastCalledWith(
      expect.objectContaining({ targets: [] }),
      null,
    );
    made.act(() => made.play.tap(null, { x: 700, y: 300 }));
    expect(made.play.staged()).toMatchObject({ targets: [{ point: { x: 700, y: 300 } }] });
    made.dispose();
  });

  it("keeps the point when a second tap snaps to the same spot", () => {
    const kind = { owner: { unit: 1 }, ability: "psionic_storm", ...only, ...aims("point") };
    const made = setup(activation(), [], false, [{ ...kind, payers: [], named: [] }]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("psionic_storm");
    const shading = { first: { x: 400, y: 400 }, step: 100, columns: 1, rows: 1, cells: "#" };
    made.board.shading.mockReturnValue({ kind: "ok", value: shading } as never);
    made.act(() => made.play.tap(null, { x: 900, y: 900 }));
    made.act(() => made.play.tap(null, { x: 1200, y: 1200 }));
    expect(made.play.staged()).toMatchObject({ targets: [{ point: { x: 400, y: 400 } }] });
    made.dispose();
  });

  it("offers no list of what to aim at", () => {
    const made = aimed();
    const listed = chips(made.play);
    for (const aim of ["Unit", "Model", "Point", "Edge", "Move to"]) {
      expect(listed).not.toContain(aim);
    }
    made.dispose();
  });

  it("takes the Unit in Reserves, then the spot drawn up to the Faction Indicator", () => {
    const input = {
      ability_input: {
        player: 0,
        owner: { card: 0 },
        ability: "ready_for_dust_off",
        kind: "generic",
        indicator: 4,
      },
    } as unknown as Decision;
    const made = setup(input, [], true);
    made.act(() => made.play.select(3));
    made.act(() => made.play.tap(null, { x: 1500, y: 900 }));
    expect(made.play.staged()).toMatchObject({
      targets: [{ unit: 3 }],
      path: { to: { x: 940, y: 900 } },
    });
    expect(made.board.setDraft.mock.lastCall?.[0]).toMatchObject({ to: indicated });
    made.dispose();
  });

  it("takes an Enemy tap as Blink towards only for a Unit printing Bloodshard Blink", () => {
    const own = content.units[0] as unknown as { abilities: unknown[] };
    const printed = own.abilities;
    const tapped = (prints: boolean) => {
      own.abilities = prints ? [...printed, text("bloodshard_blink")] : printed;
      const made = aimed("blink");
      made.act(() => made.play.tap(2, { x: 500, y: 100 }));
      made.act(() => made.play.tap(1, { x: 100, y: 100 }));
      made.act(made.play.confirm);
      made.dispose();
      return JSON.stringify(made.sent);
    };
    try {
      expect(tapped(true)).toContain('"towards":2');
      expect(tapped(false)).toContain('"towards":null');
    } finally {
      own.abilities = printed;
    }
  });

  it("says the board is full where the engine cannot preview a new Unit", () => {
    const arrives = { profile: "hydralisk", models: 1 };
    const made = setup(activation(), [], false, [{ ...blink, arrives, payers: [], named: [] }]);
    made.board.preview.mockReturnValue({
      kind: "failed",
      message: "wording is not switched on",
      code: "board_full",
    } as never);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("blink");
    made.act(() => made.play.tap(null, { x: 300, y: 500 }));
    expect(made.play.preview()).toMatchObject({ lines: ["The board is full."], ready: false });
    made.dispose();
  });

  it("takes the aimed move back on X, and clears its shading", () => {
    const made = setup(activation(), [], false, [blink]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("blink");
    made.act(() => made.play.tap(null, { x: 300, y: 500 }));
    expect(made.play.cancellable()).toBe(true);
    made.act(made.play.cancelStaged);
    expect(made.play.staged()).toBeNull();
    expect(made.board.setArriving).toHaveBeenLastCalledWith(null);
    made.dispose();
  });

  describe("a Deploy at the Faction Indicator", () => {
    const input = {
      ability_input: {
        player: 0,
        owner: { card: 0 },
        ability: "ready_for_dust_off",
        kind: "generic",
        indicator: 4,
      },
    } as unknown as Decision;

    it("shades where the named Unit may arrive, and draws it there (#89)", () => {
      const made = setup(input, [], true);
      made.act(() => made.play.select(3));
      expect(made.board.setDeployReach).toHaveBeenLastCalledWith(
        expect.objectContaining({ unit: 3, via: { faction_indicator: { token: 4 } } }),
      );
      expect(made.board.setArriving).toHaveBeenLastCalledWith(expect.objectContaining({ id: 3 }));
      made.dispose();
    });

    it("shows a spot the engine refuses, such as an enemy's Zone of Influence, as refused", () => {
      const made = setup(input, [], true);
      made.act(() => made.play.select(3));
      const check = { problem: "end_illegal", path: [], length: 0 };
      const move = { unit: 3, leader: 0, to: indicated };
      made.board.preview.mockReturnValue({
        kind: "ok",
        value: { move, check, lost: [], placed: [], manual: [] },
      } as never);
      made.act(() => made.play.tap(null, indicated));
      expect(made.play.preview()).toMatchObject({
        ready: false,
        lines: ["The Model cannot end there."],
      });
      made.dispose();
    });
  });

  it("drags the Leading Model only while aiming a move, then draws and names it", () => {
    const own = { id: 1 } as unknown as Unit;
    expect(aimed().play.draggable(own)).toBe(false);
    const made = aimed("blink");
    expect(made.play.draggable(own)).toBe(true);
    const to = { x: 300, y: 500 };
    made.act(() => made.play.drag({ phase: "end", unit: 1, leading_model: 0, to }));
    expect(made.board.setDraft.mock.lastCall?.[0]).toMatchObject({
      unit: 1,
      leader: 0,
      to,
      ability: "blink",
    });
    expect(labels(made)).toContain('Move to 3.00", 5.00" (remove)');
    made.choose('Move to 3.00", 5.00" (remove)');
    expect(made.board.setDraft).toHaveBeenLastCalledWith(null);
    made.dispose();
  });

  describe("the verdict on a path", () => {
    const answered = (problem: string | null, lost: number[] = []) => ({
      kind: "ok",
      value: {
        move: { unit: 1, leader: 0, to: { x: 300, y: 500 } },
        check: { problem, path: [], length: 0 },
        lost,
        placed: [],
        manual: [],
      },
    });
    const dragged = (answer: unknown) => {
      const made = aimed("blink");
      // Before the drag: the preview is a memo, and this stand-in for the board's is not reactive.
      made.board.preview.mockReturnValue(answer as never);
      made.act(() =>
        made.play.drag({ phase: "end", unit: 1, leading_model: 0, to: { x: 300, y: 500 } }),
      );
      return made;
    };

    it("keeps the Models the path would remove", () => {
      const made = dragged(answered(null, [1]));
      expect(made.play.preview()).toMatchObject({ lost: [1], mover: 1, ready: true });
      made.dispose();
    });

    it("blocks Confirm on what the ability does not allow, in its own words", () => {
      const made = dragged(answered("too_far"));
      expect(made.play.preview()).toMatchObject({
        ready: false,
        lines: ["That is further than the ability allows."],
      });
      made.dispose();
    });
  });

  it("says where a targeted point is", () => {
    const made = aimed("force_wall");
    made.act(() => made.play.tap(null, { x: 300, y: 500 }));
    expect(labels(made)).toContain('Point 3.00", 5.00" (remove)');
    made.dispose();
  });

  it("offers the cards that discount, and sends the one named", () => {
    const made = aimed();
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    made.choose("Discount: Daelaam");
    made.act(made.play.confirm);
    expect(made.sent[0]).toMatchObject({ use_ability: { discounts: [{ card: 1 }] } });
    made.dispose();
  });

  it("names the Model a Consume removes", () => {
    const made = aimed();
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    made.choose("Consume");
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(made.play.confirm);
    expect(made.sent[0]).toMatchObject({
      use_ability: { targets: [{ unit: 2 }], discounts: [{ consume: { unit: 1, model: 0 } }] },
    });
    made.dispose();
  });
});

describe("turning the tokens an ability sets (R-195)", () => {
  const aimedAt = (name: string, tokens: unknown[] = []) => {
    const made = setup(activation(), tokens);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose(name);
    return made;
  };

  it("moves the open wall with a nudge instead of taking it back", () => {
    const made = aimedAt("force_wall");
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    made.act(() => made.play.tap(null, { x: 310, y: 300 }));
    expect(made.play.staged()).toMatchObject({ targets: [{ point: { x: 310, y: 300 } }] });
    made.dispose();
  });

  it("moves the first wall with a second tap, and turns it", () => {
    const made = aimedAt("force_wall");
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    made.act(() => made.play.turn(8));
    made.act(() => made.play.tap(null, { x: 500, y: 300 }));
    expect(made.play.staged()).toMatchObject({
      targets: [{ point: { x: 500, y: 300 } }],
      facings: [8],
    });
    made.act(() => made.play.turn(1));
    expect(made.board.setPointAim).toHaveBeenLastCalledWith(
      expect.objectContaining({ targets: [], facings: [9] }),
      oval,
    );
    made.dispose();
  });

  it("sets each Force Wall with a check, turns only the open one, and sends both", () => {
    const made = aimedAt("force_wall");
    expect(made.play.turnable()).toBe(false);
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    expect(made.play.turnable()).toBe(true);
    made.act(() => made.play.turn(8));
    made.act(made.play.confirm);
    expect(made.sent).toEqual([]);
    expect(made.play.turnable()).toBe(false);
    expect(made.board.setPointAim).toHaveBeenLastCalledWith(
      expect.objectContaining({ targets: [{ point: { x: 300, y: 300 } }], facings: [8, 0] }),
      oval,
    );
    made.act(() => made.play.tap(null, { x: 700, y: 300 }));
    made.act(() => made.play.turn(-1));
    // The set wall is not moved by a tap near it, nor by a tap elsewhere.
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    expect(made.board.setGhosts).toHaveBeenLastCalledWith([
      { at: { x: 300, y: 300 }, base: oval, facing: 8 },
      { at: { x: 700, y: 300 }, base: oval, facing: 63 },
    ]);
    made.act(made.play.confirm);
    expect(made.sent[0]).toMatchObject({
      use_ability: {
        ability: "force_wall",
        targets: [{ point: { x: 300, y: 300 } }, { point: { x: 700, y: 300 } }],
        facings: [8, 63],
      },
    });
    made.dispose();
  });

  it("asks for payment after the last check, and sends nothing before", () => {
    const priced = {
      ...content,
      units: [
        { ...content.units[0], abilities: [text("force_wall", { amount: 1 })] },
        ...content.units.slice(1),
      ],
    } as unknown as ContentData;
    const made = setup(activation(), [], false, [], 1, null, priced);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("force_wall");
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    expect(made.play.paying()).toBeNull();
    made.act(made.play.confirm);
    made.act(() => made.play.tap(null, { x: 700, y: 300 }));
    expect(made.play.paying()).toBeNull();
    made.act(made.play.confirm);
    expect(made.sent).toEqual([]);
    expect(made.play.paying()).not.toBeNull();
    made.act(() => made.play.pay(0));
    expect(made.sent[0]).toMatchObject({
      use_ability: { targets: [{ point: {} }, { point: {} }], facings: [0, 0], payment: [0] },
    });
    made.dispose();
  });

  it("starts a pushed wall as it lies, and keeps its facing when moved", () => {
    const wall = { id: 9, kind: "force_wall", owner: 0, circle: { facing: 20 } };
    const made = aimedAt("telekinetic_push", [wall]);
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    expect(made.play.staged()).toMatchObject({ facings: [20] });
    made.act(() => made.play.turn(1));
    expect(made.play.staged()).toMatchObject({ facings: [21] });
    made.act(() => made.play.tap(null, { x: 500, y: 300 }));
    expect(made.play.staged()).toMatchObject({
      targets: [{ point: { x: 500, y: 300 } }],
      facings: [21],
    });
    made.dispose();
  });

  it("clears the ghosts when the ability is dropped", () => {
    const made = aimedAt("force_wall");
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    expect(made.board.setGhosts).toHaveBeenLastCalledWith([expect.anything()]);
    made.act(made.play.back);
    expect(made.board.setGhosts).toHaveBeenLastCalledWith([]);
    made.dispose();
  });

  it("starts the second pushed wall at its own facing, after the first is set", () => {
    const walls = [
      { id: 8, kind: "force_wall", owner: 0, circle: { facing: 10 } },
      { id: 9, kind: "force_wall", owner: 0, circle: { facing: 20 } },
    ];
    const made = aimedAt("telekinetic_push", walls);
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    made.act(made.play.confirm);
    made.act(() => made.play.tap(null, { x: 700, y: 300 }));
    expect(made.play.staged()).toMatchObject({ facings: [10, 20] });
    // The set wall stays where it is.
    made.act(() => made.play.tap(null, { x: 300, y: 300 }));
    expect(made.play.staged()).toMatchObject({ facings: [10, 20] });
    made.dispose();
  });

  it("sends no facings for an ability that sets no token", () => {
    const made = setup(activation());
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("orders");
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    expect(made.play.turnable()).toBe(false);
    made.act(made.play.confirm);
    expect(made.sent[0]).toMatchObject({ use_ability: { facings: [] } });
    made.dispose();
  });
});

describe("turning an ability's path (R-192)", () => {
  const moving = (shaped = true) => {
    const made = setup(activation(), [], shaped, [blink]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("blink");
    return made;
  };
  const to = { x: 300, y: 500 };

  it("turns the Leading Model from the way it faces, and keeps the turn as it is dragged", () => {
    const made = moving();
    made.act(() => made.play.drag({ phase: "end", unit: 1, leading_model: 0, to }));
    expect(made.play.turnable()).toBe(true);
    made.act(() => made.play.turn(8));
    expect(made.board.setDraft.mock.lastCall?.[0]).toMatchObject({ facing: 12 });
    expect(made.play.staged()).toMatchObject({ path: { to, facing: 12 } });
    made.act(() => made.play.drag({ phase: "end", unit: 1, leading_model: 0, to: { x: 5, y: 5 } }));
    expect(made.play.staged()).toMatchObject({ path: { facing: 12 } });
    made.dispose();
  });

  it("turns a Unit arriving, from the Base its profile gives", () => {
    const arrives = { profile: "hydralisk", models: 1 };
    const made = setup(activation(), [], true, [{ ...blink, arrives }]);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose("blink");
    made.act(() => made.play.tap(null, to));
    expect(made.play.turnable()).toBe(true);
    made.act(() => made.play.turn(2));
    expect(made.play.staged()).toMatchObject({ path: { to, facing: 2 } });
    made.dispose();
  });

  it("offers no turn for a round Leading Model", () => {
    const made = moving(false);
    made.act(() => made.play.drag({ phase: "end", unit: 1, leading_model: 0, to }));
    expect(made.play.turnable()).toBe(false);
    made.dispose();
  });
});

describe("aim first, then pay from the Cards tab", () => {
  const aimedAt = (name: string, extra: unknown[] = []) => {
    const made = setup(activation(), [], false, extra);
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    made.act(() => made.play.chooseAction("ability"));
    made.choose(name);
    return made;
  };
  const named = () => {
    const made = aimedAt("orders");
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    return made;
  };
  const free = {
    owner: { unit: 1 },
    ability: "consume",
    ...only,
    ...aims("unit"),
    payers: [],
    named: [],
  };

  it("asks for payment only once the ability is aimed, and lists no Pay chips", () => {
    const made = aimedAt("orders");
    expect(made.play.paying()).toBeNull();
    expect(chips(made.play)).toEqual(["Critical Hit (2)", "Ignore Disengage", orders_options[2]]);
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    expect(made.play.paying()).toEqual({ payable: [0, 1], paid: [], due: "2 PE" });
    expect(chips(made.play)).toContain("Discount: Daelaam");
    expect(chips(made.play).filter((label) => label.startsWith("Pay "))).toEqual([]);
    made.dispose();
  });

  it("marks the Units the engine says it may target", () => {
    const made = aimedAt("orders");
    expect(made.board.setMarked).toHaveBeenLastCalledWith([2]);
    made.dispose();
  });

  // The Khalai card gives 2 and the Daelaam card 1; 2 is owed.
  it("sends once the cards cover what is owed", () => {
    const made = named();
    made.act(() => made.play.pay(1));
    expect(made.sent).toEqual([]);
    expect(made.play.paying()?.paid).toEqual([1]);
    // The Daelaam card's 1 leaves 1 to pay.
    expect(made.play.paying()?.due).toBe("1 PE");
    made.act(() => made.play.pay(1));
    expect(made.play.paying()?.paid).toEqual([]);
    made.act(() => made.play.pay(0));
    expect(made.sent).toEqual([expect.objectContaining({ use_ability: expect.anything() })]);
    expect(made.sent[0]).toMatchObject({
      use_ability: { targets: [{ unit: 2 }], payment: [0] },
    });
    made.dispose();
  });

  it("unlocks a card the cost no longer needs, and sends without it", () => {
    const made = named();
    made.act(() => made.play.pay(1));
    made.act(() => made.play.pay(0));
    expect(made.sent).toMatchObject([{ use_ability: { payment: [0] } }]);
    made.dispose();
  });

  it("sends once a discount covers what is owed", () => {
    const made = named();
    made.act(() => made.play.pay(1));
    made.choose("Discount: Daelaam");
    expect(made.sent).toEqual([]);
    made.choose("Consume");
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    expect(made.sent).toMatchObject([{ use_ability: { payment: [] } }]);
    made.dispose();
  });

  it("asks for no card where nothing is owed", () => {
    owed = 0;
    const made = named();
    expect(made.play.paying()).toBeNull();
    expect(made.play.menu()?.note).toBe("Confirm to use it.");
    made.dispose();
  });

  const targets = (made: ReturnType<typeof setup>) => {
    const staged = made.play.staged();
    return staged?.kind === "use_ability" ? staged.targets : null;
  };
  const tapThree = (made: ReturnType<typeof setup>) =>
    made.act(() => made.play.tap(3, { x: 700, y: 100 }));

  it("ignores a tap on a Unit the engine would not take", () => {
    const made = aimedAt("orders");
    tapThree(made);
    expect(targets(made)).toEqual([]);
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    tapThree(made);
    expect(targets(made)).toEqual([{ unit: 2 }]);
    made.dispose();
  });

  it("replaces the only target with another the engine would take", () => {
    reach = [2, 3];
    const made = named();
    tapThree(made);
    expect(targets(made)).toEqual([{ unit: 3 }]);
    made.dispose();
  });

  it("filters a side panel pick as a tap, and still takes a named one back", () => {
    const made = aimedAt("orders");
    made.act(() => made.play.select(3));
    expect(targets(made)).toEqual([]);
    expect(made.play.paying()).toBeNull();
    made.act(() => made.play.select(2));
    expect(targets(made)).toEqual([{ unit: 2 }]);
    made.act(() => made.play.select(2));
    expect(targets(made)).toEqual([]);
    made.dispose();
  });

  // A check that needs two targets lists none for the first.
  it("names a tapped Unit while the engine lists no first target", () => {
    reach = [];
    const made = named();
    expect(targets(made)).toEqual([{ unit: 2 }]);
    made.dispose();
  });

  it("keeps the target, and sends nothing, when it is tapped again unpaid", () => {
    const made = named();
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    expect(made.sent).toEqual([]);
    expect(made.play.staged()).toMatchObject({ targets: [{ unit: 2 }] });
    made.dispose();
  });

  it("sends a free ability when its target is tapped again", () => {
    const made = aimedAt("consume", [free]);
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    expect(made.sent).toEqual([]);
    made.act(() => made.play.tap(2, { x: 500, y: 100 }));
    expect(made.sent).toMatchObject([{ use_ability: { targets: [{ unit: 2 }] } }]);
    made.dispose();
  });

  it("cancels on a tap of the acting Unit where it is no target", () => {
    const made = named();
    made.act(() => made.play.tap(1, { x: 100, y: 100 }));
    expect(made.play.staged()).toBeNull();
    expect(made.play.paying()).toBeNull();
    made.dispose();
  });
});
