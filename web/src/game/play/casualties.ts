// Casualty removal: the defender picks which Models go, in order, starting from the default.
import { byId } from "../../data/ids";
import type { DecisionCasualties, GameView } from "../../gen/engine";
import type { Menu } from "./menu";
import type { Staged } from "./staged";

const ordinals = ["1st", "2nd", "3rd"];

export function casualtyMenu(
  view: GameView,
  decision: DecisionCasualties,
  staged: Staged | null,
  stage: (staged: Staged) => void,
): Menu {
  const picked = staged?.kind === "remove_casualties" ? staged.models : [];
  const models = byId(view.units, decision.unit)?.models ?? [];
  const entries = models.map((model, index) => {
    const order = picked.indexOf(index);
    const removed = order < 0 ? "" : ` (${ordinals[order] ?? `${order + 1}th`})`;
    return {
      label: `Model ${index + 1}${hurt(model.damage)}${removed}`,
      selected: order >= 0,
      toggles: true as const,
      choose: () => {
        const next = toggled(picked, index, decision.removable_max);
        stage({ kind: "remove_casualties", models: next });
      },
    };
  });
  const note = `Remove up to ${decision.removable_max}: ${picked.length} picked.`;
  return { rows: [entries], note };
}

// Short unless a Model is hurt: a full Unit must fit the strip without scrolling the default away.
function hurt(damage: number): string {
  return damage > 0 ? `, ${damage} damage` : "";
}

function toggled(picked: number[], model: number, max: number): number[] {
  if (picked.includes(model)) return picked.filter((other) => other !== model);
  return picked.length < max ? [...picked, model] : picked;
}
