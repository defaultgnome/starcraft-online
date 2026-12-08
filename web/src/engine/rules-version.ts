import type { RulesVersion } from "../gen/engine";
import { engine_versions } from "../gen/versions";
import { EngineError } from "./engine";

/**
 * The engine's name for a release label ("2026.12.0" is "v2026_12"), from the table
 * `zig build gen` writes out of `RulesVersion`. A label the table lacks means this build does
 * not know that Rules Version: a bug, so it throws.
 */
export function engineVersionOf(label: string): RulesVersion {
  const version = Object.hasOwn(engine_versions, label) ? engine_versions[label] : undefined;
  if (!version) throw new EngineError(`The rules engine does not know version ${label}.`);
  return version;
}
