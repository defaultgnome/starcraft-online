import { describe, expect, it } from "vitest";
import type { ListInput } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import type { ListCheck, ListViolation, Totals } from "../../gen/engine";
import { list_name_bytes_max, saved_list_units_max } from "../../gen/limits";
import { knownIssues, listIssues, statusLine, stepNote, unspent } from "./list-issues";

const content = {
  units: [{ id: "spec_ops_marauder", name: "Spec Ops Marauder" }],
  faction_cards: [
    { id: "zerg_swarm", abilities: [{ id: "zerg_creep" }] },
    { id: "raynors_raiders", abilities: [] },
  ],
  tactical_cards: [{ id: "barracks", name: "Barracks", cost_gas: 25 }],
  creep_cards: [],
  virus_cards: [],
  mission_cards: [],
  deployment_cards: [],
} as unknown as ContentData;

const unit = { profile: "spec_ops_marauder" as const, models: 3, upgrades: [] };

const draft: ListInput = {
  name: "a",
  faction: "terran",
  limits: { scale: "standard" },
  units: [unit],
  faction_card: "raynors_raiders",
  tactical_cards: ["barracks"],
  creep_card: null,
  virus_card: null,
  mission_cards: ["supply_drop", "frontlines"],
  deployment_cards: ["acropolis", "breach"],
};

const totals: Totals = {
  minerals_spent: 670,
  minerals_max: 2000,
  gas_spent: 25,
  gas_max: 200,
  supply: 4,
  units: [],
};

const violation = (
  rule: ListViolation["rule"],
  at: ListViolation["at"] = { list: {} },
  value = 0,
  limit = 0,
): ListViolation => ({ rule, at, value, limit });

const check = (...violations: ListViolation[]) =>
  ({
    report: { violations },
    messages: violations.map((each) => `engine says ${each.rule}.`),
  }) as unknown as ListCheck;

const texts = (input: ListInput, answer: ListCheck | null) =>
  listIssues(input, answer, content).map((issue) => `${issue.step}: ${issue.text}`);

describe("a list's issues", () => {
  it("counts the Draft cards short or over, in the singular or plural", () => {
    const short = check(
      violation("mission_cards_count", { list: {} }, 1, 2),
      violation("deployment_cards_count", { list: {} }, 0, 2),
    );
    expect(texts(draft, short)).toEqual([
      "pregame: Select 1 more Mission Card",
      "pregame: Select 2 more Deployment Cards",
    ]);
    const over = check(violation("mission_cards_count", { list: {} }, 3, 2));
    expect(texts(draft, over)).toEqual(["pregame: List has 1 too many Mission Card"]);
  });

  it("asks for a Faction Card, and says what is over", () => {
    const answer = check(
      violation("faction_card_missing", { faction_card: {} }),
      violation("minerals_exceeded", { list: {} }, 2100, 2000),
      violation("gas_exceeded", { list: {} }, 230, 200),
    );
    expect(texts({ ...draft, faction_card: null }, answer)).toEqual([
      "faction: Choose a faction card",
      "units: Minerals over the limit by 100",
      "tactical: Gas over the limit by 30",
    ]);
    expect(texts({ ...draft, faction_card: null }, null)).toEqual([]);
  });

  it("words the engine's violations", () => {
    const answer = check(
      violation("no_units"),
      violation("creep_card_missing", { creep_card: {} }),
      violation("virus_card_missing", { virus_card: {} }),
      violation("slots_exceeded", { slot: "core" }, 2, 1),
      violation("slots_exceeded", { slot: "hero" }, 1, 0),
      violation("slots_exceeded", { slot: "rockstar" }, 1, 0),
      violation("minerals_exceeded", { list: {} }, 2010, 2000),
      violation("gas_exceeded", { list: {} }, 225, 200),
    );
    expect(texts(draft, answer)).toEqual([
      "faction: Choose a creep card",
      "faction: Choose a virus card",
      "units: 2 core slots used, 1 available. Add a tactical card with core slots",
      "units: 1 hero slot used, 0 available. Add a tactical card with hero slots",
      "units: 1 rockstar slot used, 0 available. Collection only: no list can take it",
      "units: Minerals over the limit by 10",
      "tactical: Gas over the limit by 25",
    ]);
  });

  it("keeps the engine's words for the rest, naming the card, each text once", () => {
    const answer = check(
      violation("unit_needs_faction_card", { unit: 0 }),
      violation("unit_needs_faction_card", { unit: 0 }),
      violation("tactical_card_unique_repeated", { tactical_card: 0 }),
    );
    expect(texts(draft, answer)).toEqual([
      "units: Spec Ops Marauder: engine says unit_needs_faction_card.",
      "tactical: Barracks: engine says tactical_card_unique_repeated.",
    ]);
  });

  it("reports what the server would refuse to store", () => {
    const long = { ...draft, name: "é".repeat(list_name_bytes_max) };
    expect(texts(long, check())).toEqual(["units: That name is too long."]);
    const many = {
      ...draft,
      units: Array.from({ length: saved_list_units_max + 1 }, () => unit),
    };
    expect(texts(many, check())).toEqual([
      `units: A list holds ${saved_list_units_max} Units at most.`,
    ]);
  });
});

describe("the status line", () => {
  const issues = [
    { step: "faction" as const, text: "Choose a faction card" },
    { step: "units" as const, text: "Minerals over the limit by 1" },
  ];

  it("shows the current step's issues first, then another step's first one", () => {
    expect(statusLine(issues, "units", totals)).toEqual({
      text: "Minerals over the limit by 1",
      tone: "err",
    });
    expect(statusLine(issues, "pregame", totals)).toEqual({
      text: "Faction: Choose a faction card",
      tone: "err",
    });
  });

  it("warns of what is unspent only with no issues", () => {
    expect(statusLine([], "units", totals)).toEqual({
      text: "1330 minerals unspent · 175 gas unspent",
      tone: "warn",
    });
    const all = { ...totals, minerals_spent: 1999, gas_spent: 200 };
    expect(unspent(all)).toEqual(["1 mineral unspent"]);
    expect(statusLine([], "units", { ...all, minerals_spent: 2000 })).toEqual({
      text: "List is ready to save",
      tone: "ok",
    });
    expect(unspent(null)).toEqual([]);
  });
});

describe("a step's note", () => {
  it("says what is picked", () => {
    const note = (step: Parameters<typeof stepNote>[0], input = draft, answer = check()) =>
      stepNote(step, input, totals, answer, content);
    expect(note("pregame")).toBe("4 of 4 picked");
    expect(note("faction")).toBe("1 of 1 picked");
    const creep = {
      report: { violations: [], creep_card_wanted: true },
    } as unknown as ListCheck;
    expect(note("faction", { ...draft, faction_card: "zerg_swarm" }, creep)).toBe("1 of 2 picked");
    // Stukov's Forces takes a Virus Card, not a Creep Card.
    const virus = {
      report: { violations: [], virus_card_wanted: true },
    } as unknown as ListCheck;
    expect(note("faction", { ...draft, faction_card: "stukovs_forces" }, virus)).toBe(
      "1 of 2 picked",
    );
    expect(
      note(
        "faction",
        {
          ...draft,
          faction_card: "stukovs_forces",
          virus_card: "healing_pathogen",
        },
        virus,
      ),
    ).toBe("2 of 2 picked");
    expect(note("tactical")).toBe("1 card · 25 gas");
    expect(note("units")).toBe("1 unit · 4 supply");
    expect(stepNote("units", { ...draft, units: [] }, null, null, content)).toBe(
      "0 units · — supply",
    );
  });
});

describe("a failed check", () => {
  it("leaves the issues unknown, not empty", () => {
    const draft = {
      name: "",
      units: [],
      mission_cards: [],
      deployment_cards: [],
    };
    const failed = { check: null, failure: "The engine refused the list." };
    expect(knownIssues(draft as unknown as ListInput, failed, content)).toBeNull();
  });
});
