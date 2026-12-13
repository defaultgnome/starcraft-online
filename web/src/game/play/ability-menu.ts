// The chips of an ability being aimed: for whom, at what, paid how, and which option.
import type { ContentData } from "../../gen/data";
import type { AbilityOption, Discount, GameView, Point, Target } from "../../gen/engine";
import { inchLabel } from "../board/ruler";
import { type Aim, type Draft, type Edit, targets_max } from "./ability-draft";
import { cardOf, discounters, optionName, ownDeployed, payers, textOf } from "./ability-info";
import type { Menu, MenuEntry } from "./menu";
import { unitName } from "../unit-name";

export interface AbilityMenuInput {
  content: ContentData;
  view: GameView;
  seat: number;
  /** The engine's listing of the ability aimed: what may discount and pay it, and its options. */
  listed: AbilityOption | null;
  edit: (change: Edit) => void;
}

const aim_labels: Record<Aim, string> = {
  unit: "Unit",
  model: "Model",
  point: "Point",
  marker: "Marker",
  card: "Card",
  edge: "Edge",
  path: "Move to",
  consume: "Consume",
};

const aim_notes: Record<Aim, string> = {
  unit: "Tap a Unit to target it.",
  model: "Tap a Model to target it.",
  point: "Tap the board to target a point.",
  marker: "Pick a Mission Marker.",
  card: "Pick one of your cards.",
  edge: "Pick a table edge.",
  path: "Tap where the Leading Model goes, or drag it.",
  consume: "Tap the Friendly Model to remove.",
};

const sides = ["top", "bottom", "left", "right"] as const;

const side_labels = { top: "Top", bottom: "Bottom", left: "Left", right: "Right" };

export function abilityMenu(input: AbilityMenuInput, draft: Draft): Menu {
  const rows = [
    unitRow(input, draft),
    aimRow(input, draft),
    pickRow(input, draft),
    targetRow(input, draft),
    paymentRow(input, draft),
    discountRow(input, draft),
    optionRow(input, draft),
  ];
  const full = draft.targets.length >= targets_max;
  const note = full ? `No more than ${targets_max} targets.` : aim_notes[draft.aim];
  return { rows, note };
}

// Every row here picks or edits: clicking an entry again never sends.
const entry = (label: string, selected: boolean, choose: () => void): MenuEntry => ({
  label,
  selected,
  choose,
  fires: false,
});

// A card's Reaction is for one of your Units, which only you can name.
function unitRow({ content, view, seat, edit }: AbilityMenuInput, draft: Draft) {
  if (draft.mode !== "react" || !("card" in draft.owner)) return [];
  return ownDeployed(view.units, seat).map(({ id }) =>
    entry(`For ${unitName(content, view, id)}`, draft.unit === id, () => edit({ unit: id })),
  );
}

function aimRow(input: AbilityMenuInput, draft: Draft) {
  const aims = Object.keys(aim_labels) as Aim[];
  const offered: Partial<Record<Aim, boolean>> = {
    // A Reaction takes no path.
    path: draft.mode !== "react" && !heldAtToken(input.view, draft),
    consume: canConsume(input, draft),
  };
  return aims
    .filter((aim) => offered[aim] ?? true)
    .map((aim) => entry(aim_labels[aim], draft.aim === aim, () => input.edit({ aim })));
}

/**
 * The engine sets the Leading Model on the token and nowhere else: a Psionic Transfer always, a
 * Deep Tunnel while the Followers are left to it (`setAtTokenAs`, `setNearToken`).
 */
function heldAtToken(view: GameView, { mode, ability, unit }: Draft): boolean {
  if (mode !== "input") return false;
  if (ability === "psionic_transfer") return true;
  const models = view.units.find((other) => other.id === unit)?.models.length ?? 0;
  return ability === "deep_tunnel" && models > 1;
}

// An `ability_input` was paid for when the ability was used.
function costs({ content, view, seat }: AbilityMenuInput, draft: Draft): boolean {
  const cost = textOf(content, view, seat, draft.owner, draft.ability)?.cost;
  return draft.mode !== "input" && cost !== null && cost !== undefined;
}

function canConsume(input: AbilityMenuInput, draft: Draft): boolean {
  const { content, view, seat } = input;
  if (draft.unit === null || !costs(input, draft)) return false;
  return textOf(content, view, seat, { unit: draft.unit }, "consume") !== undefined;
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
  if (draft.aim === "edge") {
    const { width, height } = view.map;
    // "Select one table edge": the whole side.
    return sides.map((side) => {
      const to = side === "top" || side === "bottom" ? width : height;
      return named({ edge: { side, from: 0, to } }, `${side_labels[side]} edge`);
    });
  }
  if (draft.aim !== "card") return [];
  return (view.players[seat]?.cards ?? []).map((held, at) =>
    named({ card: at }, cardOf(content, held.card)?.name ?? `Card ${at + 1}`),
  );
}

function targetRow({ content, view, edit }: AbilityMenuInput, draft: Draft) {
  const targets = draft.targets.map((target) =>
    entry(`${targetWords(content, view, target)} (remove)`, true, () => edit({ target })),
  );
  if (draft.path === null) return targets;
  const move = `Move to ${placeWords(draft.path.to)} (remove)`;
  return [...targets, entry(move, true, () => edit({ path: null }))];
}

/** Measured from the left and top edges of the map. */
const placeWords = ({ x, y }: Point) => `${inchLabel(x)}, ${inchLabel(y)}`;

function modelWords(content: ContentData, view: GameView, unit: number, model: number): string {
  return `${unitName(content, view, unit)}, Model ${model + 1}`;
}

function targetWords(content: ContentData, view: GameView, target: Target): string {
  if ("unit" in target) return unitName(content, view, target.unit);
  if ("model" in target) {
    return modelWords(content, view, target.model.unit, target.model.model);
  }
  if ("point" in target) return `Point ${placeWords(target.point)}`;
  if ("marker" in target) return `Mission Marker ${target.marker + 1}`;
  if ("edge" in target) return `${side_labels[target.edge.side]} edge`;
  return "A card";
}

function paymentRow(input: AbilityMenuInput, draft: Draft) {
  if (!costs(input, draft)) return [];
  const { content, view, seat, edit } = input;
  return payers(content, view, seat, input.listed?.payers ?? []).map(({ index, label }) =>
    entry(label, draft.payment.includes(index), () => edit({ pay: index })),
  );
}

// A card discount is the player's Reaction, so a Reaction takes none (R-104).
function discountRow(input: AbilityMenuInput, draft: Draft) {
  if (!costs(input, draft)) return [];
  const { content, view, seat, edit } = input;
  const named = (discount: Discount) =>
    draft.discounts.some((other) => JSON.stringify(other) === JSON.stringify(discount));
  const discounts = input.listed?.discounts ?? [];
  const cards = draft.mode === "use" ? discounters(content, view, seat, discounts) : [];
  const offered = cards.map(({ index, label }) =>
    entry(label, named({ card: index }), () => edit({ discount: { card: index } })),
  );
  const consumed = draft.discounts.flatMap((discount) => {
    if (!("consume" in discount)) return [];
    const { unit, model } = discount.consume;
    const label = `Consume ${modelWords(content, view, unit, model)} (remove)`;
    return [entry(label, true, () => edit({ discount }))];
  });
  return [...offered, ...consumed];
}

function optionRow({ content, view, seat, listed, edit }: AbilityMenuInput, draft: Draft) {
  const count = listed?.option_count ?? 1;
  if (draft.mode !== "use" || count < 2) return [];
  return Array.from({ length: count }, (_, option) => {
    const name = optionName(content, view, seat, draft, option);
    return entry(name, draft.option === option, () => edit({ option }));
  });
}
