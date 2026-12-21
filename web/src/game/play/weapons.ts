// The weapons a Unit can pick for an attack: the engine's loadout slots, named from content.
import { byId } from "../../data/ids";
import type { ContentData, Weapon, WeaponPhase } from "../../gen/data";
import type { UnitWeapon, WeaponId } from "../../gen/engine";

export interface WeaponChoice {
  /** The slot index an attack names. */
  slot: number;
  id: WeaponId;
  name: string;
  /** How many Models may attack with a Flamer Template (R-207). */
  flamer_models: number;
}

/** The carried weapons of one Phase that may be picked now. */
export function weaponsFor(
  content: ContentData,
  profile: string,
  slots: readonly UnitWeapon[],
  phase: WeaponPhase,
): WeaponChoice[] {
  const known = weaponsOf(content, profile);
  return slots.flatMap(({ weapon, models, usable, flamer_models }, slot) => {
    const found = byId(known, weapon);
    if (models === 0 || !usable || found?.phase !== phase) return [];
    return [{ slot, id: weapon, name: found.name, flamer_models }];
  });
}

// The card's weapons and those its Upgrades bring.
function weaponsOf(content: ContentData, profile: string): Weapon[] {
  const unit = byId(content.units, profile);
  if (unit === undefined) return [];
  const brought = unit.upgrades
    .flatMap((upgrade) => upgrade.effects)
    .flatMap((effect) => {
      if ("add_weapon" in effect) return [effect.add_weapon];
      return "replace_weapon" in effect ? [effect.replace_weapon.weapon] : [];
    });
  return [...unit.weapons, ...brought];
}
