// Casualty removal: the defender picks which Models go, in order, starting from the default.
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
  const models = view.units.find((unit) => unit.id === decision.unit)?.models ?? [];
  const entries = models.map((model, index) => {
    const order = picked.indexOf(index);
    const removed = order < 0 ? "" : ` (removed ${ordinals[order] ?? `${order + 1}th`})`;
    return {
      label: `Model ${index + 1}: ${model.damage} damage${removed}`,
      selected: order >= 0,
      choose: () => {
        const next = toggled(picked, index, decision.removable_max);
        stage({ kind: "remove_casualties", models: next });
      },
    };
  });
  const note = `Remove up to ${decision.removable_max}: ${picked.length} picked.`;
  return { rows: [entries], note };
}

function toggled(picked: number[], model: number, max: number): number[] {
  if (picked.includes(model)) return picked.filter((other) => other !== model);
  return picked.length < max ? [...picked, model] : picked;
}
