import { describe, expect, it } from "vitest";
import { type Draft, draftOf, edit, stagedOf, targets_max } from "./ability-draft";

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
      option: 2,
      path: null,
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
    });
  });

  it("answers an ability input, aiming at a path where one is asked", () => {
    const opening = { mode: "input", unit: 1, owner: { unit: 1 }, ability: "blink" } as const;
    expect(draftOf(opening).aim).toBe("unit");
    expect(stagedOf(draftOf(opening))).toEqual({
      kind: "ability_input",
      targets: [],
      path: null,
    });
    expect(draftOf({ ...opening, wants: "path" }).aim).toBe("path");
  });
});
