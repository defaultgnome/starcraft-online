import { describe, expect, it } from "vitest";
import type { ContentData } from "../../gen/data";
import type { GameView } from "../../gen/engine";
import {
  aimed,
  type Draft,
  draftOf,
  edit,
  pathMover,
  stagedOf,
  surprisedNova,
  targets_max,
} from "./ability-draft";

const use = draftOf({ mode: "use", unit: 1, owner: { unit: 1 }, ability: "orders" });

const edited = (draft: Draft, ...edits: Parameters<typeof edit>[1][]) => edits.reduce(edit, draft);

describe("ability draft", () => {
  it("toggles targets, keeping the order they were named in", () => {
    const named = edited(use, { target: { unit: 2 } }, { target: { marker: 0 } });
    expect(named.targets).toEqual([{ unit: 2 }, { marker: 0 }]);
    expect(edit(named, { target: { unit: 2 } }).targets).toEqual([{ marker: 0 }]);
  });

  it("holds no more targets than one command may name", () => {
    let draft = use;
    for (let unit = 0; unit <= targets_max; unit++) draft = edit(draft, { target: { unit } });
    expect(draft.targets).toHaveLength(targets_max);
  });

  it("is aimed once its targets and path are named", () => {
    const opening = { mode: "use", unit: 1, owner: { unit: 1 }, ability: "orders" } as const;
    const path = { path: { leader: 0, to: { x: 1, y: 1 } } };
    const target = { target: { unit: 2 } };
    expect(aimed(draftOf(opening))).toBe(true);
    // A wall is paid for after the last one is set, not after the first tap.
    const wall = { ...opening, ability: "force_wall" as const, target_kind: "point" as const };
    const tapped = edit(draftOf(wall), { target: { point: { x: 1, y: 1 } } });
    expect(aimed(tapped)).toBe(false);
    expect(aimed(edit(tapped, { aim: "none" }))).toBe(true);
    const unit = draftOf({ ...opening, target_kind: "unit" });
    expect(aimed(unit)).toBe(false);
    expect(aimed(edit(unit, target))).toBe(true);
    const moves = draftOf({ ...opening, takes_path: true });
    expect(aimed(moves)).toBe(false);
    expect(aimed(edit(moves, path))).toBe(true);
    const both = draftOf({ ...opening, target_kind: "unit", takes_path: true });
    expect(aimed(edit(both, target))).toBe(false);
    expect(aimed(edited(both, target, path))).toBe(true);
  });

  it("toggles the cards that pay", () => {
    expect(edited(use, { pay: 1 }, { pay: 2 }, { pay: 1 }).payment).toEqual([2]);
  });

  it("stages a use with what was picked", () => {
    const draft = edited(use, { target: { unit: 2 } }, { pay: 0 }, { option: 2 });
    expect(stagedOf(draft)).toEqual({
      kind: "use_ability",
      unit: 1,
      owner: { unit: 1 },
      ability: "orders",
      targets: [{ unit: 2 }],
      payment: [0],
      discounts: [],
      option: 2,
      path: null,
      facings: [],
    });
  });

  it("keeps the Unit a Blink goes towards across a later tap for its end", () => {
    const to = { x: 5, y: 6 };
    const aimed = edited(use, { path: { leader: 0, to, towards: 9 } }, { path: { leader: 0, to } });
    expect(stagedOf(aimed)).toMatchObject({ path: { towards: 9 } });
    expect(stagedOf(edit(use, { path: { leader: 0, to } }))).toMatchObject({
      path: { towards: null },
    });
  });

  it("stages a path from where the Leading Model is sent", () => {
    const to = { x: 5, y: 6 };
    expect(stagedOf(edit(use, { path: { leader: 1, to } }))).toMatchObject({
      path: { leader: 1, to, waypoints: [], followers: [] },
    });
  });

  it("stages no Reaction until the Unit it is for is named", () => {
    const react = draftOf({ mode: "react", unit: null, owner: { card: 0 }, ability: "daeuhl" });
    expect(stagedOf(react)).toBeNull();
    expect(stagedOf(edit(react, { unit: 3 }))).toEqual({
      kind: "react",
      unit: 3,
      ability: "daeuhl",
      targets: [],
      payment: [],
      discounts: [],
    });
  });

  it("answers an ability input, aiming at a path where one is taken", () => {
    const opening = { mode: "input", unit: 1, owner: { unit: 1 }, ability: "blink" } as const;
    expect(draftOf(opening).aim).toBe("none");
    expect(stagedOf(draftOf(opening))).toEqual({
      kind: "ability_input",
      targets: [],
      path: null,
    });
    expect(draftOf({ ...opening, takes_path: true }).aim).toBe("path");
  });
});

describe("what an ability draft is aimed at", () => {
  const opening = { mode: "use", unit: 1, owner: { card: 0 }, ability: "ravager_morph" } as const;
  const model = { model: { unit: 1, model: 0 } };

  it("is what the engine says the ability is aimed at", () => {
    expect(draftOf({ ...opening, target_kind: "edge" }).aim).toBe("edge");
    expect(draftOf({ ...opening, target_kind: null }).aim).toBe("none");
  });

  it("is its target, then where the Leading Model goes, and back once taken back", () => {
    const draft = draftOf({ ...opening, target_kind: "model", takes_path: true });
    expect(draft.aim).toBe("model");
    const named = edit(draft, { target: model });
    expect(named.aim).toBe("path");
    expect(edit(named, { target: model }).aim).toBe("model");
  });

  it("names one Unit to Deploy at a Faction Indicator, the last picked", () => {
    const draft = draftOf({ ...opening, mode: "input", indicator: 4, takes_path: true });
    const named = edited(draft, { target: { unit: 2 } }, { target: { unit: 3 } });
    expect(named.targets).toEqual([{ unit: 3 }]);
  });
});

describe("ability draft, edges and discounts", () => {
  const left = { edge: { side: "left", from: 0, to: 3600 } } as const;
  const top = { edge: { side: "top", from: 0, to: 4400 } } as const;

  it("holds one table edge, the last picked", () => {
    expect(edited(use, { target: left }, { target: top }).targets).toEqual([top]);
    expect(edited(use, { target: left }, { target: left }).targets).toEqual([]);
  });

  it("names one card and one Model as discounts, and takes them back", () => {
    const model = { consume: { unit: 3, model: 1 } };
    const named = edited(use, { discount: { card: 1 } }, { discount: model });
    expect(named.discounts).toEqual([{ card: 1 }, model]);
    expect(edit(named, { discount: { card: 2 } }).discounts).toEqual([model, { card: 2 }]);
    expect(edit(named, { discount: model }).discounts).toEqual([{ card: 1 }]);
  });

  it("never has one card both paying and discounting", () => {
    const discounted = edited(use, { pay: 1 }, { discount: { card: 1 } });
    expect(discounted.payment).toEqual([]);
    expect(edit(discounted, { pay: 1 }).discounts).toEqual([]);
  });

  it("stages the discounts of a use and of a Reaction", () => {
    const discounts = [{ card: 1 }];
    expect(stagedOf(edit(use, { discount: { card: 1 } }))).toMatchObject({ discounts });
    const react = draftOf({ mode: "react", unit: 1, owner: { card: 0 }, ability: "orders" });
    expect(stagedOf(edit(react, { discount: { card: 1 } }))).toMatchObject({ discounts });
  });
});

describe("turning in an ability draft (R-192, R-195)", () => {
  const wall = draftOf({ mode: "use", unit: 1, owner: { unit: 1 }, ability: "force_wall" });
  const at = (x: number) => ({ point: { x, y: x } });

  it("keeps one facing per target, and drops it with the target", () => {
    const named = edited(wall, { target: at(1), facing: 8 }, { target: at(2) });
    expect(named.facings).toEqual([8, 0]);
    expect(edit(named, { target: at(1) }).facings).toEqual([0]);
  });

  it("sends the facings of a token ability only", () => {
    expect(stagedOf(edited(wall, { target: at(1), facing: 8 }))).toMatchObject({ facings: [8] });
    expect(stagedOf(edited(use, { target: { unit: 2 }, facing: 8 }))).toMatchObject({
      facings: [],
    });
  });

  it("keeps the way a path was turned when it is named anew", () => {
    const turned = edited(use, { path: { leader: 0, to: { x: 1, y: 1 }, facing: 12 } });
    const moved = edit(turned, { path: { leader: 0, to: { x: 5, y: 5 } } });
    expect(stagedOf(moved)).toMatchObject({ path: { to: { x: 5, y: 5 }, facing: 12 } });
  });
});

describe("the Unit whose Move an ability path stages", () => {
  const model = { position: { x: 0, y: 0 }, base: { circle: { radius: 40 } } };
  const unit = (id: number, models: unknown[], extra = {}) => ({
    id,
    owner: 0,
    profile: "marine",
    models,
    ...extra,
  });
  const view = {
    units: [
      unit(1, [model]),
      unit(2, [], { summoned_by: 1 }),
      unit(3, [model], { summoned_by: 1, ability: null }),
    ],
    tokens: [],
  } as unknown as GameView;
  const content = {
    units: [{ id: "roachling", base_diameter_mm: 25, base_shape: { round: {} } }],
  } as unknown as ContentData;
  const open = (extra: object) =>
    draftOf({ mode: "use", unit: 1, owner: { unit: 1 }, ability: "blink", ...extra } as never);

  it("is the acting Unit for an on-board move", () => {
    expect(pathMover(view, content, open({ takes_path: true }))).toMatchObject({
      unit: 1,
      ability: "blink",
      standIn: null,
    });
  });

  it("stands the Models an ability makes in for the acting Unit", () => {
    const arrives = { profile: "roachling", models: 3 };
    const draft = { ...open({ takes_path: true }), listed: { arrives } } as unknown as Draft;
    const mover = pathMover(view, content, draft);
    expect(mover).toMatchObject({ unit: 1 });
    expect(mover?.standIn?.id).toBe(1);
    expect(mover?.standIn?.models).toHaveLength(3);
  });
});

describe("the Nova Surprise! sets", () => {
  const nova = (id: number, models: number, extra = {}) => ({
    id,
    owner: 0,
    profile: "nova_stealth",
    models: Array.from({ length: models }),
    ...extra,
  });
  const decoy = { id: 9, owner: 0, profile: "holo_decoy", models: [{}], summoned_by: 1 };
  const viewOf = (...units: object[]) => ({ units }) as unknown as GameView;

  it("is the Decoy's own Nova on the battlefield", () => {
    const view = viewOf(nova(2, 1), nova(1, 1), decoy);
    expect(surprisedNova(view, 9)?.id).toBe(1);
  });

  it("falls back to the first Nova on the battlefield where its own is gone", () => {
    const view = viewOf(nova(1, 0), nova(3, 1, { owner: 1 }), nova(2, 1), nova(4, 1), decoy);
    expect(surprisedNova(view, 9)?.id).toBe(2);
    expect(surprisedNova(viewOf(decoy), 9)).toBeUndefined();
  });
});
