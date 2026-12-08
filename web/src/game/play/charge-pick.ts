// A Charge being declared: the Units it names, and the Model that will lead the move.
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { GameView, Point } from "../../gen/engine";
import { modelAt } from "../board/hit";
import { createHeld, type Menu } from "./menu";
import { unitName } from "./prompt";
import type { Staged } from "./staged";

export interface ChargePickOptions {
  view: () => GameView;
  engine: () => Engine | null;
  content: () => ContentData;
  stage: (staged: Staged | null) => void;
}

interface Pick {
  unit: number;
  candidates: number[];
  targets: number[];
  leader: number;
  failure: string | null;
}

/** World units around a base that still count as tapping it. */
const tap_slop = 40;

export function createChargePick(options: ChargePickOptions) {
  const held = createHeld<Pick>();
  const update = (next: Pick) => {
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
      if (pick.candidates.includes(unit)) {
        toggle(pick, unit);
        return true;
      }
      if (unit !== pick.unit) return false;
      const hit = modelAt(options.view().units, world, tap_slop);
      if (hit !== null && hit.unit === unit) update({ ...pick, leader: hit.model });
      return true;
    },
    leader: () => held.now()?.leader ?? 0,
    marked: () => held.read()?.candidates ?? [],
    menu(): Menu | null {
      const pick = held.read();
      if (pick === null) return null;
      const entries = pick.candidates.map((target) => ({
        label: `Charge ${unitName(options.content(), options.view(), target)}`,
        selected: pick.targets.includes(target),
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
  const pick = { unit, candidates: [], targets: [], leader: 0, failure: null };
  const found = options.engine()?.chargeTargets(options.view(), unit);
  if (found === undefined) return pick;
  if ("failure" in found) return { ...pick, failure: found.failure };
  return { ...pick, candidates: found.ok };
}

function noteOf(pick: Pick): string {
  if (pick.failure !== null) return pick.failure;
  if (pick.candidates.length === 0) return "No Unit can be charged.";
  return `Model ${pick.leader + 1} leads. Tap one of your Models to change it.`;
}
