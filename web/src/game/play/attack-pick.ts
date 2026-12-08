// An attack being picked: the weapon, then the Unit it is aimed at.
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { GameView, TargetOption } from "../../gen/engine";
import { deployedUnits } from "../board/battlefield";
import { createHeld, type Menu } from "./menu";
import { unitName } from "./prompt";
import type { AttackKind, Staged } from "./staged";
import { type WeaponChoice, weaponsFor } from "./weapons";

export interface AttackPickOptions {
  view: () => GameView;
  engine: () => Engine | null;
  content: () => ContentData;
  stage: (staged: Staged | null) => void;
}

// `dice` is null for a Close Combat Attack: no engine query counts them.
type Target = Omit<TargetOption, "dice"> & { dice: number | null };

interface Pick {
  unit: number;
  kind: AttackKind;
  weapons: WeaponChoice[];
  weapon: WeaponChoice | null;
  targets: Target[];
  target: number | null;
  failure: string | null;
}

export function createAttackPick(options: AttackPickOptions) {
  const held = createHeld<Pick>();
  const arm = (pick: Pick, weapon: WeaponChoice) => {
    options.stage(null);
    held.set({ ...pick, weapon, target: null, ...targetsOf(options, pick, weapon.slot) });
  };
  const aim = (unit: number) => {
    const pick = held.now();
    const found = pick?.targets.find((target) => target.unit === unit);
    if (pick === null || pick.weapon === null || found === undefined) return false;
    held.set({ ...pick, target: unit });
    const { spotter, uses } = found;
    const weapon = pick.weapon.slot;
    options.stage({ kind: pick.kind, unit: pick.unit, weapon, target: unit, spotter, uses });
    return true;
  };

  return {
    start(unit: number, kind: AttackKind) {
      const pick = startOf(options, unit, kind);
      held.set(pick);
      const [only, ...others] = pick.weapons;
      if (only !== undefined && others.length === 0) arm(pick, only);
    },
    drop: () => held.set(null),
    tap: aim,
    marked: () => held.read()?.targets.map((target) => target.unit) ?? [],
    menu(): Menu | null {
      const pick = held.read();
      if (pick === null) return null;
      const weapons = pick.weapons.map((weapon) => ({
        label: weapon.name,
        selected: pick.weapon?.slot === weapon.slot,
        choose: () => arm(pick, weapon),
      }));
      const targets = pick.targets.map((target) => ({
        label: targetLabel(options, pick.weapon?.name ?? "", target),
        selected: pick.target === target.unit,
        choose: () => void aim(target.unit),
      }));
      return { rows: [weapons, targets], note: noteOf(pick) };
    },
  };
}

function startOf(options: AttackPickOptions, unit: number, kind: AttackKind): Pick {
  const pick = { unit, kind, weapon: null, targets: [], target: null };
  const engine = options.engine();
  const view = options.view();
  const profile = view.units.find((other) => other.id === unit)?.profile;
  if (engine === null || profile === undefined) return { ...pick, weapons: [], failure: null };
  const slots = engine.unitWeapons(view, unit);
  if ("failure" in slots) return { ...pick, weapons: [], failure: slots.failure };
  const phase = kind === "ranged_attack" ? "assault" : "combat";
  const weapons = weaponsFor(options.content(), profile, slots.ok, phase);
  return { ...pick, weapons, failure: null };
}

function targetsOf(
  options: AttackPickOptions,
  pick: Pick,
  weapon: number,
): { targets: Target[]; failure: string | null } {
  const engine = options.engine();
  if (engine === null) return { targets: [], failure: null };
  const view = options.view();
  if (pick.kind === "ranged_attack") {
    const found = engine.validTargets(view, pick.unit, weapon);
    if ("failure" in found) return { targets: [], failure: found.failure };
    return { targets: found.ok, failure: null };
  }
  return engagedWith(engine, view, pick.unit);
}

// `validTargets` answers for ranged weapons only; a melee target is an Engaged enemy.
function engagedWith(
  engine: Engine,
  view: GameView,
  unit: number,
): { targets: Target[]; failure: string | null } {
  const owner = view.units.find((other) => other.id === unit)?.owner;
  const targets: Target[] = [];
  for (const other of deployedUnits(view.units)) {
    if (other.owner === owner) continue;
    const measured = engine.measure(view, unit, other.id);
    if ("failure" in measured) return { targets: [], failure: measured.failure };
    if (!measured.ok.engaged) continue;
    targets.push({ unit: other.id, dice: null, spotter: null, uses: null });
  }
  return { targets, failure: null };
}

function targetLabel(options: AttackPickOptions, weapon: string, target: Target): string {
  const name = unitName(options.content(), options.view(), target.unit);
  const dice = target.dice === null ? "" : `: ${target.dice} dice`;
  return `${weapon} at ${name}${dice}`;
}

function noteOf(pick: Pick): string | null {
  if (pick.failure !== null) return pick.failure;
  if (pick.weapons.length === 0) return "This Unit has no weapon for this attack.";
  if (pick.weapon === null) return "Pick a weapon.";
  if (pick.targets.length > 0) return null;
  if (pick.kind === "ranged_attack") return "This weapon has no target.";
  return "No enemy Unit is Engaged with it.";
}
