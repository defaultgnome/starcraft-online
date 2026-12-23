// The chips of an ability being aimed: for whom, at what, paid how, and which option.
import type { ContentData } from "../../gen/data";
import type { AbilityOption, Discount, GameView, Point, Target } from "../../gen/engine";
import { inchLabel } from "../board/ruler";
import { type Aim, aimed, type Draft, type Edit, restingAim, targets_max } from "./ability-draft";
import { cardOf, discounters, optionName, ownDeployed, textOf } from "./ability-info";
import type { Menu, MenuEntry } from "./menu";
import { unitName } from "../unit-name";

export interface AbilityMenuInput {
  content: ContentData;
  view: GameView;
  seat: number;
  /** The engine's listing of the ability aimed: what may discount and pay it, and its options. */
  listed: AbilityOption | null;
  /** False once the discounts and passives leave the cards nothing to pay. */
  owed: boolean;
  /** A second click on the Reaction aimed would send it. */
  sendable: boolean;
  edit: (change: Edit) => void;
}

const aim_notes: Record<Aim, string> = {
  unit: "Choose a Unit: tap it on the map.",
  model: "Choose a Model: tap it on the map.",
  point: "Choose a point on the map: it may go in the shaded area.",
  card: "Pick one of your cards.",
  edge: "Choose a table edge: tap it on the map.",
  path: "Tap where the Leading Model goes, or drag it.",
  consume: "Tap the Friendly Model to remove.",
  none: "Confirm to use it.",
};

/** A Deploy at a Faction Indicator says what each of its two picks is for. */
const indicator_notes: Partial<Record<Aim, string>> = {
  unit: "Choose a Unit in Reserves to Deploy at your Faction Indicator.",
  path: "Tap where its Leading Model goes, beside the Faction Indicator.",
};

const pay_note = "Click a card twice to pay with it.";
const whose_note = "Choose which of your Units it is for.";

const side_labels = { top: "Top", bottom: "Bottom", left: "Left", right: "Right" };

export function abilityMenu(input: AbilityMenuInput, draft: Draft): Menu {
  const paying = costs(input, draft) && aimed(draft);
  const rows = [
    unitRow(input, draft),
    paying ? aimRow(input, draft) : [],
    pickRow(input, draft),
    targetRow(input, draft),
    paying ? discountRow(input, draft) : [],
    optionRow(input, draft),
  ];
  const full = draft.targets.length >= targets_max;
  const special = draft.indicator == null ? undefined : indicator_notes[draft.aim];
  const paid = input.owed ? pay_note : aim_notes.none;
  const asked = paying && draft.aim !== "consume" ? paid : (special ?? aim_notes[draft.aim]);
  const note = full ? `No more than ${targets_max} targets.` : asked;
  // A Reaction Window has no Confirm: the Reaction's own entry sends.
  const next = () => {
    if (input.sendable) return "Click it again to use it.";
    const unnamed = draft.mode === "react" && aimed(draft) && draft.unit === null;
    return unnamed ? whose_note : note;
  };
  return { rows, note: next() };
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

// What is aimed at follows from the ability; only what pays for it less is a choice.
function aimRow(input: AbilityMenuInput, draft: Draft) {
  if (!canConsume(input, draft)) return [];
  const consuming = draft.aim === "consume";
  const aim = consuming ? restingAim(draft, draft.targets) : "consume";
  return [entry("Consume", consuming, () => input.edit({ aim }))];
}

// An `ability_input` was paid for when the ability was used.
export function costs(
  { content, view, seat }: Pick<AbilityMenuInput, "content" | "view" | "seat">,
  draft: Draft,
): boolean {
  const cost = textOf(content, view, seat, draft.owner, draft.ability)?.cost;
  return draft.mode !== "input" && cost !== null && cost !== undefined;
}

function canConsume(input: AbilityMenuInput, draft: Draft): boolean {
  const { content, view, seat } = input;
  if (draft.unit === null) return false;
  return textOf(content, view, seat, { unit: draft.unit }, "consume") !== undefined;
}

/** Cards are not on the board. */
function pickRow({ content, view, seat, edit }: AbilityMenuInput, draft: Draft) {
  if (draft.aim !== "card") return [];
  return (view.players[seat]?.cards ?? []).map((held, at) => {
    const target = { card: at };
    const key = JSON.stringify(target);
    const selected = draft.targets.some((other) => JSON.stringify(other) === key);
    const label = cardOf(content, held.card)?.name ?? `Card ${at + 1}`;
    return entry(label, selected, () => edit({ target }));
  });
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

// A card discount is the player's Reaction, so a Reaction takes none (R-104).
function discountRow(input: AbilityMenuInput, draft: Draft) {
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
