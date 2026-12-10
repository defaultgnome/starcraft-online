// An attack being picked: the weapon, then the Unit it is aimed at.
import { byId } from "../../data/ids";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { GameView, TargetOption } from "../../gen/engine";
import { createHeld, type Menu } from "./menu";
import { unitName } from "../unit-name";
import type { AttackKind, Staged } from "./staged";
import { type WeaponChoice, weaponsFor } from "./weapons";

export interface AttackPickOptions {
  view: () => GameView;
  engine: () => Engine | null;
  content: () => ContentData;
  stage: (staged: Staged | null) => void;
}

interface Pick {
  unit: number;
  kind: AttackKind;
  weapons: WeaponChoice[];
  weapon: WeaponChoice | null;
  targets: TargetOption[];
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
      // The first weapon is the default; the weapons row shows only when there is a choice.
      const [first] = pick.weapons;
      if (first !== undefined) arm(pick, first);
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
        fires: false as const,
      }));
      const targets = pick.targets.map((target) => ({
        label: targetLabel(options, pick.weapon?.name ?? "", target),
        selected: pick.target === target.unit,
        choose: () => void aim(target.unit),
      }));
      return { rows: [weapons.length > 1 ? weapons : [], targets], note: noteOf(pick) };
    },
  };
}

function startOf(options: AttackPickOptions, unit: number, kind: AttackKind): Pick {
  const pick = { unit, kind, weapon: null, targets: [], target: null };
  const engine = options.engine();
  const view = options.view();
  const profile = byId(view.units, unit)?.profile;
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
): { targets: TargetOption[]; failure: string | null } {
  const engine = options.engine();
  if (engine === null) return { targets: [], failure: null };
  const found = engine.validTargets(options.view(), pick.unit, weapon);
  if ("failure" in found) return { targets: [], failure: found.failure };
  return { targets: found.ok, failure: null };
}

function targetLabel(options: AttackPickOptions, weapon: string, target: TargetOption): string {
  const name = unitName(options.content(), options.view(), target.unit);
  return `${weapon} at ${name}: ${target.dice} dice`;
}

function noteOf(pick: Pick): string | null {
  if (pick.failure !== null) return pick.failure;
  if (pick.weapons.length === 0) return "This Unit has no weapon for this attack.";
  if (pick.weapon === null) return "Pick a weapon.";
  if (pick.targets.length > 0) return null;
  if (pick.kind === "ranged_attack") return "This weapon has no target.";
  return "No enemy Unit is Engaged with it.";
}
