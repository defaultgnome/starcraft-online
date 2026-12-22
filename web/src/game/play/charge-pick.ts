// A Charge being declared: the Units it names, and the Model that will lead the move.
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { ChargeOption, GameView, Point } from "../../gen/engine";
import { modelAt, tap_slop_world } from "../board/hit";
import type { LeaderRing } from "../board/board-state";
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
    const next = led(asked(options, pick));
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
    /** The Leading Model, ringed on the board. */
    leaderRing(): LeaderRing | null {
      const pick = held.read();
      return pick === null ? null : { unit: pick.unit, model: pick.leader };
    },
    menu(): Menu | null {
      const pick = held.read();
      if (pick === null) return null;
      const entries = pick.candidates.map(({ unit: target }) => ({
        label: labelOf(options, pick, target),
        selected: pick.targets.includes(target),
        fires: false as const,
        onBoard: true as const,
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
  return asked(options, pick);
}

/** `pick` with the engine's rolls for the targets chosen so far. */
function asked(options: ChargePickOptions, pick: Pick): Pick {
  const found = options.engine()?.chargeOptions(options.view(), pick.unit, pick.targets);
  if (found === undefined) return pick;
  if ("failure" in found) return { ...pick, candidates: [], failure: found.failure };
  return { ...pick, candidates: found.ok, failure: null };
}

/** Unless tapped by hand, the leader of the chosen targets is the best one for them. */
function led(pick: Pick): Pick {
  const [first] = pick.targets;
  const option = pick.candidates.find((candidate) => candidate.unit === first);
  return option === undefined ? pick : { ...pick, leader: leaderFor(pick, option) };
}

/** Who would lead with `option` chosen: the lowest roll, lowest index on ties. */
function leaderFor(pick: Pick, option: ChargeOption): number {
  if (pick.manual) return pick.leader;
  const rolls = option.needs.map((need) => need ?? Number.POSITIVE_INFINITY);
  const lowest = Math.min(...rolls);
  return Number.isFinite(lowest) ? rolls.indexOf(lowest) : pick.leader;
}

/** What `target` takes, chosen or added to the chosen: "—" when no roll is enough. */
function needText(pick: Pick, target: number): string {
  const option = pick.candidates.find((candidate) => candidate.unit === target);
  const need = option?.needs[leaderFor(pick, option)] ?? null;
  return need === null ? "—" : `${need}+`;
}

function labelOf(options: ChargePickOptions, pick: Pick, target: number): string {
  const name = unitName(options.content(), options.view(), target);
  return `Charge ${name}: ${needText(pick, target)}`;
}

function noteOf(pick: Pick): string | null {
  if (pick.failure !== null) return pick.failure;
  if (pick.candidates.length === 0) return "No Unit can be charged.";
  return null;
}
