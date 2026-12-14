// A Charge being declared: the Units it names, and the Model that will lead the move.
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { ChargeOption, GameView, Point } from "../../gen/engine";
import { modelAt, tap_slop_world } from "../board/hit";
import { createHeld, type Menu } from "./menu";
import { unitName } from "../unit-name";
import type { Staged } from "./staged";

export interface ChargePickOptions {
  view: () => GameView;
  engine: () => Engine | null;
  content: () => ContentData;
  stage: (staged: Staged | null) => void;
}

interface Pick {
  unit: number;
  candidates: ChargeOption[];
  targets: number[];
  leader: number;
  /** The player tapped an own Model to lead: the leader is no longer picked for them. */
  manual: boolean;
  failure: string | null;
}

export function createChargePick(options: ChargePickOptions) {
  const held = createHeld<Pick>();
  const update = (pick: Pick) => {
    const next = pick.manual ? pick : { ...pick, leader: bestLeader(pick) };
    held.set(next);
    const { unit, leader, targets } = next;
    options.stage(targets.length === 0 ? null : { kind: "declare_charge", unit, leader, targets });
  };
  const toggle = (pick: Pick, target: number) => {
    const targets = pick.targets.includes(target)
      ? pick.targets.filter((other) => other !== target)
      : [...pick.targets, target];
    update({ ...pick, targets });
  };

  return {
    start(unit: number) {
      held.set(startOf(options, unit));
    },
    drop: () => held.set(null),
    /** A tap on a candidate toggles it; on an own Model, it leads. */
    tap(unit: number, world: Point): boolean {
      const pick = held.now();
      if (pick === null) return false;
      if (pick.candidates.some((option) => option.unit === unit)) {
        toggle(pick, unit);
        return true;
      }
      if (unit !== pick.unit) return false;
      const hit = modelAt(options.view().units, world, tap_slop_world);
      if (hit !== null && hit.unit === unit) update({ ...pick, leader: hit.model, manual: true });
      return true;
    },
    marked: () => held.read()?.candidates.map((option) => option.unit) ?? [],
    /** Over each chosen target, the roll the leader needs. */
    badges(): { unit: number; text: string }[] {
      const pick = held.read();
      if (pick === null) return [];
      return pick.targets.map((unit) => ({ unit, text: needText(pick, unit) }));
    },
    menu(): Menu | null {
      const pick = held.read();
      if (pick === null) return null;
      const entries = pick.candidates.map(({ unit: target }) => ({
        label: labelOf(options, pick, target),
        selected: pick.targets.includes(target),
        fires: false as const,
        choose: () => {
          const now = held.now();
          if (now !== null) toggle(now, target);
        },
      }));
      return { rows: [entries], note: noteOf(pick) };
    },
  };
}

function startOf(options: ChargePickOptions, unit: number): Pick {
  const pick = { unit, candidates: [], targets: [], leader: 0, manual: false, failure: null };
  const found = options.engine()?.chargeOptions(options.view(), unit);
  if (found === undefined) return pick;
  if ("failure" in found) return { ...pick, failure: found.failure };
  return { ...pick, candidates: found.ok };
}

/** What a Model needs to lead into `target`; null when no roll is enough. */
const needOf = (pick: Pick, target: number, model: number): number | null =>
  pick.candidates.find((option) => option.unit === target)?.needs[model] ?? null;

function needText(pick: Pick, target: number): string {
  const need = needOf(pick, target, pick.leader);
  return need === null ? "—" : `${need}+`;
}

/**
 * The Model whose hardest chosen target needs the lowest roll, lowest index on ties.
 * ponytail: targets are judged one at a time, so of a multi-Charge it may name a Model with no
 * one end Engaging all; the engine refuses that declaration and the player taps another.
 */
function bestLeader(pick: Pick): number {
  const models = pick.candidates[0]?.needs.length ?? 0;
  const out_of_reach = 7;
  let best = pick.leader;
  let best_need = Number.POSITIVE_INFINITY;
  for (let model = 0; model < models && pick.targets.length > 0; model++) {
    const needs = pick.targets.map((target) => needOf(pick, target, model) ?? out_of_reach);
    const need = Math.max(...needs);
    if (need < best_need) [best, best_need] = [model, need];
  }
  return best;
}

function labelOf(options: ChargePickOptions, pick: Pick, target: number): string {
  const name = unitName(options.content(), options.view(), target);
  return `Charge ${name}: ${needText(pick, target)}`;
}

function noteOf(pick: Pick): string {
  if (pick.failure !== null) return pick.failure;
  if (pick.candidates.length === 0) return "No Unit can be charged.";
  return `Model ${pick.leader + 1} leads. Tap one of your Models to change it.`;
}
