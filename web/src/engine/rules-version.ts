import type { RulesVersion } from "../gen/engine";

/**
 * The engine's name for a release label: "2026.12.0" is "v2026_12" (`RulesVersion` in
 * engine/src/rules_version.zig). `null` for a label of another shape. The wasm test checks
 * that the engine accepts what this makes from the shipped Content Data.
 */
export function engineVersionOf(label: string): RulesVersion | null {
  const parts = /^(\d{4})\.(\d{1,2})\.\d+$/.exec(label);
  return parts ? (`v${parts[1]}_${parts[2]}` as RulesVersion) : null;
}
