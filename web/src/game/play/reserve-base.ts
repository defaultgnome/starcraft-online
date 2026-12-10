// The Base of a Unit in Reserves: it has no Model to read one from, so it is built from the card.
import type { UnitProfile } from "../../gen/data";
import type { Base } from "../../gen/engine";

/** The engine's `baseRadiusFromMillimetres`. */
export function baseRadius(diameter_mm: number): number {
  return Math.floor((diameter_mm * 500 + 127) / 254);
}

/**
 * The Base a Unit's Models have in Reserves, as the engine's `baseOf` builds it: a round one,
 * or an oval or cross whose `base_diameter_mm` is its length (R-193, R-194). Its reach is
 * `baseRadius(base_diameter_mm)` for every shape.
 */
export function baseOfProfile(profile: UnitProfile): Base {
  const length = baseRadius(profile.base_diameter_mm);
  const shape = profile.base_shape;
  if ("round" in shape) return { circle: { radius: length } };
  const width_mm = "oval" in shape ? shape.oval.width_mm : shape.cross.arm_width_mm;
  const radius = baseRadius(width_mm);
  const capsule = { radius, half_spine: length - radius };
  return "oval" in shape ? { oval: capsule } : { cross: capsule };
}
