// Casualty removal: the defender taps the Models that go, on the board or here, in order. The
// engine says which may go next and makes the picks the rules leave no say in.
import { byId } from "../../data/ids";
import type { Engine } from "../../engine/engine";
import type { DecisionCasualties, GameView } from "../../gen/engine";
import type { Menu } from "./menu";
import type { Staged } from "./staged";

const ordinals = ["1st", "2nd", "3rd"];

export interface CasualtyOptions {
  view: () => GameView;
  engine: () => Engine | null;
}

/** `picked` and what it forces, staged. Without an engine, the decision's default. */
export function casualtiesStaged(
  options: CasualtyOptions,
  decision: DecisionCasualties,
  picked: number[],
): Staged {
  const answer = options.engine()?.casualtyChoices(options.view(), picked);
  if (answer === undefined || !("ok" in answer)) {
    return { kind: "remove_casualties", models: decision.default };
  }
  const { order, next } = answer.ok;
  return { kind: "remove_casualties", models: order, next };
}

/**
 * A tap on `model`: picks it when it may go next, or takes it and every later pick back. A
 * forced pick stays. Null: the tap changes nothing.
 */
export function casualtyTapped(
  options: CasualtyOptions,
  decision: DecisionCasualties,
  staged: Staged | null,
  model: number,
): Staged | null {
  if (staged?.kind !== "remove_casualties") return null;
  const at = staged.models.indexOf(model);
  if (at < 0) {
    if (!staged.next?.includes(model)) return null;
    return casualtiesStaged(options, decision, [...staged.models, model]);
  }
  const back = casualtiesStaged(options, decision, staged.models.slice(0, at));
  return back.kind === "remove_casualties" && back.models.includes(model) ? null : back;
}

/** The same picks beside the board, for a keyboard: only what is picked or may be. */
export function casualtyMenu(
  view: GameView,
  staged: Staged | null,
  decision: DecisionCasualties,
  tap: (model: number) => void,
): Menu {
  const chosen = staged?.kind === "remove_casualties" ? staged : null;
  const picked = chosen?.models ?? [];
  const next = chosen?.next ?? [];
  const models = byId(view.units, decision.unit)?.models ?? [];
  const entries = models.flatMap((model, index) => {
    const order = picked.indexOf(index);
    if (order < 0 && !next.includes(index)) return [];
    const removed = order < 0 ? "" : ` (${ordinals[order] ?? `${order + 1}th`})`;
    const label = `Model ${index + 1}${hurt(model.damage)}${removed}`;
    return [{ label, selected: order >= 0, fires: false as const, choose: () => tap(index) }];
  });
  const what = next.length > 0 ? "Tap a highlighted Model to remove it" : "Confirm to remove them";
  return { rows: [entries], note: `${what}: ${picked.length} picked.` };
}

// Short unless a Model is hurt: a full Unit must fit the strip without scrolling the default away.
function hurt(damage: number): string {
  return damage > 0 ? `, ${damage} damage` : "";
}
