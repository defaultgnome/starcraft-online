// A unit's Base in words, as the unit sheet shows it.
import type { UnitProfile } from "../../gen/data";

/** "32 mm" for a round Base; the length is `base_diameter_mm` for the other shapes. */
export function baseWords(profile: Pick<UnitProfile, "base_diameter_mm" | "base_shape">): string {
  const length = profile.base_diameter_mm;
  const shape = profile.base_shape;
  if ("oval" in shape) return `${length} x ${shape.oval.width_mm} mm oval`;
  if ("cross" in shape) return `two ${length} x ${shape.cross.arm_width_mm} mm pills, crossed`;
  return `${length} mm`;
}
