// The chips of an ability being aimed: for whom, at what, paid how, and which option.
import type { ContentData } from "../../gen/data";
import type { GameView, Target } from "../../gen/engine";
import { type Aim, type Draft, type Edit, targets_max } from "./ability-draft";
import { cardOf, optionCount, ownDeployed, payers, textOf } from "./ability-info";
import type { Menu, MenuEntry } from "./menu";
import { unitName } from "./prompt";

export interface AbilityMenuInput {
  content: ContentData;
  view: GameView;
  seat: number;
  edit: (change: Edit) => void;
}

const aim_labels: Record<Aim, string> = {
  unit: "Unit",
  model: "Model",
  point: "Point",
  marker: "Marker",
  card: "Card",
  path: "Move to",
};

const aim_notes: Record<Aim, string> = {
  unit: "Tap a Unit to target it.",
  model: "Tap a Model to target it.",
  point: "Tap the board to target a point.",
  marker: "Pick a Mission Marker.",
  card: "Pick one of your cards.",
  path: "Tap where the Leading Model goes, or drag it.",
};

export function abilityMenu(input: AbilityMenuInput, draft: Draft): Menu {
  const rows = [
    unitRow(input, draft),
    aimRow(input, draft),
    pickRow(input, draft),
    targetRow(input, draft),
    paymentRow(input, draft),
    optionRow(input, draft),
  ];
  const full = draft.targets.length >= targets_max;
  const note = full ? `No more than ${targets_max} targets.` : aim_notes[draft.aim];
  return { rows, note };
}

const entry = (label: string, selected: boolean, choose: () => void): MenuEntry => ({
  label,
  selected,
  choose,
});

// A card's Reaction is for one of your Units, which only you can name.
function unitRow({ content, view, seat, edit }: AbilityMenuInput, draft: Draft) {
  if (draft.mode !== "react" || !("card" in draft.owner)) return [];
  return ownDeployed(view.units, seat).map(({ id }) =>
    entry(`For ${unitName(content, view, id)}`, draft.unit === id, () => edit({ unit: id })),
  );
}

function aimRow({ edit }: AbilityMenuInput, draft: Draft) {
  const aims = Object.keys(aim_labels) as Aim[];
  // A Reaction takes no path.
  return aims
    .filter((aim) => aim !== "path" || draft.mode !== "react")
    .map((aim) => entry(aim_labels[aim], draft.aim === aim, () => edit({ aim })));
}

/** What the board cannot be tapped for. */
function pickRow({ content, view, seat, edit }: AbilityMenuInput, draft: Draft) {
  const named = (target: Target, label: string) => {
    const key = JSON.stringify(target);
    const selected = draft.targets.some((other) => JSON.stringify(other) === key);
    return entry(label, selected, () => edit({ target }));
  };
  if (draft.aim === "marker") {
    return (view.markers ?? []).map((_, at) => named({ marker: at }, `Mission Marker ${at + 1}`));
  }
  if (draft.aim !== "card") return [];
  return (view.players[seat]?.cards ?? []).map((held, at) =>
    named({ card: at }, cardOf(content, held.card)?.name ?? `Card ${at + 1}`),
  );
}

function targetRow({ content, view, edit }: AbilityMenuInput, draft: Draft) {
  return draft.targets.map((target) =>
    entry(`${targetWords(content, view, target)} (remove)`, true, () => edit({ target })),
  );
}

function targetWords(content: ContentData, view: GameView, target: Target): string {
  if ("unit" in target) return unitName(content, view, target.unit);
  if ("model" in target) {
    return `${unitName(content, view, target.model.unit)}, Model ${target.model.model + 1}`;
  }
  if ("point" in target) return "A point";
  if ("marker" in target) return `Mission Marker ${target.marker + 1}`;
  return "A card";
}

function paymentRow({ content, view, seat, edit }: AbilityMenuInput, draft: Draft) {
  // An `ability_input` was paid for when the ability was used.
  const cost = textOf(content, view, seat, draft.owner, draft.ability)?.cost;
  if (draft.mode === "input" || cost === null || cost === undefined) return [];
  return payers(content, view, seat, draft.owner).map(({ index, label }) =>
    entry(label, draft.payment.includes(index), () => edit({ pay: index })),
  );
}

function optionRow({ edit }: AbilityMenuInput, draft: Draft) {
  if (draft.mode !== "use") return [];
  return Array.from({ length: optionCount(draft.ability) }, (_, option) =>
    entry(`Option ${option + 1}`, draft.option === option, () => edit({ option })),
  );
}
