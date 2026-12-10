// What is wrong with a list, in the player's words. The editor and the Lists page both ask here,
// so they count the same issues. Pure, so it tests in node.
import type { ListInput } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import type { ListCheck, ListViolation, Totals } from "../../gen/engine";
import { list_name_bytes_max, saved_list_units_max } from "../../gen/limits";
import { draft_cards_per_kind } from "./list-limits";

export type Step = "pregame" | "faction" | "tactical" | "units";

export const STEPS: readonly Step[] = ["pregame", "faction", "tactical", "units"];

export const STEP_NAMES: Record<Step, string> = {
  pregame: "Pre-game",
  faction: "Faction",
  tactical: "Tactical",
  units: "Units",
};

export interface Issue {
  step: Step;
  text: string;
}

export interface Status {
  text: string;
  tone: "err" | "warn" | "ok";
}

/**
 * `check` is null without a Faction Card (the engine needs one) or while the engine is not here;
 * then only what the draft and `totals` show is reported.
 */
export function listIssues(
  draft: ListInput,
  check: ListCheck | null,
  totals: Totals | null,
  content: ContentData,
): Issue[] {
  const issues = [
    ...draftCardIssues("Mission", draft.mission_cards.length),
    ...draftCardIssues("Deployment", draft.deployment_cards.length),
  ];
  if (!draft.faction_card) {
    issues.push({ step: "faction", text: "Choose a faction card" });
    if (totals) {
      issues.push(...overLimit("minerals", totals.minerals_spent, totals.minerals_max));
      issues.push(...overLimit("gas", totals.gas_spent, totals.gas_max));
    }
  }
  check?.report.violations.forEach((violation, index) => {
    const message = check.messages[index] ?? violation.rule;
    issues.push(...violationIssues(violation, message, draft, content));
  });
  issues.push(...storageIssues(draft));
  return issues.filter((issue, at) => issues.findIndex((each) => each.text === issue.text) === at);
}

/** The issues, or null when the engine's check failed: "no issues" would then be a guess. */
export function knownIssues(
  draft: ListInput,
  checked: { check: ListCheck | null; failure: string | null },
  totals: Totals | null,
  content: ContentData,
): Issue[] | null {
  return checked.failure ? null : listIssues(draft, checked.check, totals, content);
}

/** Only worth saying when there are no issues. */
export function unspent(totals: Totals | null): string[] {
  if (!totals) return [];
  const lines: string[] = [];
  const minerals = totals.minerals_max - totals.minerals_spent;
  const gas = totals.gas_max - totals.gas_spent;
  if (minerals > 0) lines.push(`${counted(minerals, "mineral")} unspent`);
  if (gas > 0) lines.push(`${gas} gas unspent`);
  return lines;
}

/** The one line beside Save: this step's issues, else another step's, else what is unspent. */
export function statusLine(issues: Issue[], step: Step, totals: Totals | null): Status {
  const here = issues.filter((issue) => issue.step === step);
  if (here.length > 0) return { text: here.map((issue) => issue.text).join(" · "), tone: "err" };
  const other = STEPS.flatMap((each) => issues.filter((issue) => issue.step === each))[0];
  if (other) return { text: `${STEP_NAMES[other.step]}: ${other.text}`, tone: "err" };
  const warnings = unspent(totals);
  if (warnings.length > 0) return { text: warnings.join(" · "), tone: "warn" };
  return { text: "List is ready to save", tone: "ok" };
}

/** Whether the chosen Faction Card takes a Creep Card: the engine's own test (R-012). */
export function wantsCreep(faction_card: string | null, content: ContentData): boolean {
  const card = content.faction_cards.find((each) => each.id === faction_card);
  return card?.abilities.some((ability) => ability.id === "zerg_creep") ?? false;
}

export function stepNote(
  step: Step,
  draft: ListInput,
  totals: Totals | null,
  content: ContentData,
): string {
  switch (step) {
    case "pregame": {
      const picked = draft.mission_cards.length + draft.deployment_cards.length;
      return `${picked} of ${draft_cards_per_kind * 2} picked`;
    }
    case "faction": {
      const picked = (draft.faction_card ? 1 : 0) + (draft.creep_card ? 1 : 0);
      return `${picked} of ${wantsCreep(draft.faction_card, content) ? 2 : 1} picked`;
    }
    case "tactical": {
      const gas = draft.tactical_cards.reduce(
        (sum, id) => sum + (content.tactical_cards.find((card) => card.id === id)?.cost_gas ?? 0),
        0,
      );
      return `${counted(draft.tactical_cards.length, "card")} · ${gas} gas`;
    }
    case "units":
      return `${counted(draft.units.length, "unit")} · ${totals?.supply ?? "—"} supply`;
  }
}

/** "1 card", "0 cards". */
export function counted(count: number, noun: string): string {
  return `${count} ${noun}${count === 1 ? "" : "s"}`;
}

function draftCardIssues(kind: "Mission" | "Deployment", count: number): Issue[] {
  const missing = draft_cards_per_kind - count;
  if (missing === 0) return [];
  const noun = `${kind} Card`;
  const text =
    missing > 0
      ? `Select ${missing} more ${noun}${missing === 1 ? "" : "s"}`
      : `List has ${-missing} too many ${noun}${missing === -1 ? "" : "s"}`;
  return [{ step: "pregame", text }];
}

function overLimit(kind: "minerals" | "gas", spent: number, max: number): Issue[] {
  if (spent <= max) return [];
  const name = kind === "gas" ? "Gas" : "Minerals";
  const step = kind === "gas" ? "tactical" : "units";
  return [{ step, text: `${name} over the limit by ${spent - max}` }];
}

function violationIssues(
  violation: ListViolation,
  message: string,
  draft: ListInput,
  content: ContentData,
): Issue[] {
  const { rule, at, value, limit } = violation;
  switch (rule) {
    case "mission_cards_count":
    case "deployment_cards_count":
      return []; // counted from the draft, so they show without a Faction Card too
    case "no_units": // not an issue: the status line says what is unspent instead
      return [];
    case "creep_card_missing":
      return [{ step: "faction", text: "Choose a creep card" }];
    case "minerals_exceeded":
      return overLimit("minerals", value, limit);
    case "gas_exceeded":
      return overLimit("gas", value, limit);
    case "slots_exceeded": {
      if (!("slot" in at)) break;
      const used = counted(value, `${at.slot} slot`);
      const advice =
        at.slot === "rockstar"
          ? "Collection only: no list can take it"
          : `Add a tactical card with ${at.slot} slots`;
      const text = `${used} used, ${limit} available. ${advice}`;
      return [{ step: "units", text }];
    }
  }
  const name = nameAt(at, draft, content);
  return [{ step: stepOf(rule), text: name ? `${name}: ${message}` : message }];
}

function stepOf(rule: ListViolation["rule"]): Step {
  if (rule.startsWith("tactical_") || rule === "too_many_tactical_cards") return "tactical";
  if (rule.startsWith("creep_")) return "faction";
  if (rule.startsWith("mission_") || rule.startsWith("deployment_")) return "pregame";
  return "units";
}

/** The card or Unit a violation points at, by name. */
function nameAt(
  at: ListViolation["at"],
  draft: ListInput,
  content: ContentData,
): string | undefined {
  const named = (cards: readonly { id: string; name: string }[], id: string | null | undefined) =>
    cards.find((card) => card.id === id)?.name;
  const unit = (index: number) => named(content.units, draft.units[index]?.profile);
  if ("unit" in at) return unit(at.unit);
  if ("upgrade" in at) return unit(at.upgrade.unit);
  if ("tactical_card" in at) {
    return named(content.tactical_cards, draft.tactical_cards[at.tactical_card]);
  }
  if ("creep_card" in at) return named(content.creep_cards, draft.creep_card);
  if ("mission_card" in at) {
    return named(content.mission_cards, draft.mission_cards[at.mission_card]);
  }
  if ("deployment_card" in at) {
    return named(content.deployment_cards, draft.deployment_cards[at.deployment_card]);
  }
  return undefined;
}

/** What the server refuses to store. */
function storageIssues(draft: ListInput): Issue[] {
  const issues: Issue[] = [];
  if (new TextEncoder().encode(draft.name.trim()).length > list_name_bytes_max) {
    issues.push({ step: "units", text: "That name is too long." });
  }
  if (draft.units.length > saved_list_units_max) {
    const text = `A list holds ${saved_list_units_max} Units at most.`;
    issues.push({ step: "units", text });
  }
  return issues;
}
