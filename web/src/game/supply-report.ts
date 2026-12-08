import type { Engine } from "../engine/engine";
import type { GameView, SupplyReport } from "../gen/engine";

let warned = false;

/**
 * The engine's Supply report on the view, or `null` until the engine has loaded. A view it
 * refuses shows as unknown ("—") with one console warning, not a broken screen.
 */
export function supplyReport(engine: Engine | null, view: GameView): SupplyReport | null {
  const result = engine?.supply(view);
  if (!result) return null;
  if ("ok" in result) return result.ok;
  if (!warned) {
    warned = true;
    console.warn(`The engine would not report Supply: ${result.failure}`);
  }
  return null;
}
