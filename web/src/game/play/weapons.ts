// The weapons a Unit can pick for an attack: the engine's loadout slots, named from content.
import type { ContentData, Weapon, WeaponPhase } from "../../gen/data";
import type { UnitWeapon } from "../../gen/engine";

export interface WeaponChoice {
  /** The slot index an attack names. */
  slot: number;
  name: string;
}

/** The carried weapons of one Phase. */
export function weaponsFor(
  content: ContentData,
  profile: string,
  slots: readonly UnitWeapon[],
  phase: WeaponPhase,
): WeaponChoice[] {
  const known = weaponsOf(content, profile);
  return slots.flatMap(({ weapon, models }, slot) => {
    const found = known.find((other) => other.id === weapon);
    if (models === 0 || found?.phase !== phase) return [];
    return [{ slot, name: found.name }];
  });
}

// The card's weapons and those its Upgrades bring.
function weaponsOf(content: ContentData, profile: string): Weapon[] {
  const unit = content.units.find((other) => other.id === profile);
  if (unit === undefined) return [];
  const brought = unit.upgrades
    .flatMap((upgrade) => upgrade.effects)
    .flatMap((effect) => {
      if ("add_weapon" in effect) return [effect.add_weapon];
      return "replace_weapon" in effect ? [effect.replace_weapon.weapon] : [];
    });
  return [...unit.weapons, ...brought];
}
