// An ability being picked: which one, then what it is aimed at, by chips and taps on the board.
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type {
  AbilityId,
  AbilityOption,
  BlastCover,
  DecisionAbilityInput,
  DecisionReactionWindow,
  GameView,
  Point,
  Target,
  Unit,
} from "../../gen/engine";
import type { BoardModel, LeadingModelDrag } from "../board/board-state";
import { modelAt, tap_slop_world } from "../board/hit";
import { type Draft, draftOf, type Edit, edit, type Opening, stagedOf } from "./ability-draft";
import { namedBy, ownDeployed, ownerName, textOf } from "./ability-info";
import { abilityMenu } from "./ability-menu";
import { createHeld, type Menu } from "./menu";
import { onMap } from "./path-pick";
import { mayUse, type Staged } from "./staged";

/** The abilities that lay a Blast Template on the point they are aimed at. */
const template_abilities: ReadonlySet<AbilityId> = new Set([
  "psionic_storm",
  "psionic_gale",
  "plague",
]);

export interface AbilityPickOptions {
  view: () => GameView;
  seat: () => number | null;
  engine: () => Engine | null;
  content: () => ContentData;
  stage: (staged: Staged | null) => void;
  board: BoardModel;
}

interface Listed {
  unit: number;
  found: AbilityOption[];
}

type Held = { listed: Listed } | { draft: Draft };

/**
 * The path as the board previews it, by the ability's own rule. The Unit that moves is a target in
 * Reserves if one is named, else the one acting. A Unit with no Models gets no preview: the
 * board's move check would refuse any destination as the Unit not being on the battlefield.
 */
function moveOf(view: GameView, { path, unit, targets, mode, ability }: Draft) {
  const arriving = targets.flatMap((target) => {
    if (!("unit" in target)) return [];
    const named = view.units.find((other) => other.id === target.unit);
    return named !== undefined && named.models.length === 0 ? [named.id] : [];
  });
  const mover = arriving[0] ?? unit;
  const onBoard = view.units.some((other) => other.id === mover && other.models.length > 0);
  // An input sets the Unit at a token or an indicator: the engine judges that on Confirm.
  if (path === null || mover === null || !onBoard || mode === "input") return null;
  return {
    unit: mover,
    ...path,
    waypoints: null,
    distance: null,
    charge_targets: [],
    ability,
    facing: null,
  };
}

export function createAbilityPick(options: AbilityPickOptions) {
  const held = createHeld<Held>();
  const draft = (): Draft | null => {
    const now = held.now();
    return now !== null && "draft" in now ? now.draft : null;
  };
  const shownDraft = (): Draft | null => {
    const now = held.read();
    return now !== null && "draft" in now ? now.draft : null;
  };
  const put = (next: Draft) => {
    held.set({ draft: next });
    options.board.setDraft(moveOf(options.view(), next));
    options.stage(stagedOf(next));
  };
  const change = (part: Edit) => {
    const now = draft();
    if (now !== null) put(edit(now, part));
  };
  const open = (opening: Opening) => put(draftOf(opening));
  const board = boardPicks(options, draft, change);

  return {
    ...board,
    open,
    list: (unit: number, found: AbilityOption[]) => held.set({ listed: { unit, found } }),
    drop() {
      held.set(null);
      options.board.setDraft(null);
    },
    /** The name and words of the ability being aimed. */
    shown() {
      const now = shownDraft();
      const seat = options.seat();
      if (now === null || seat === null) return null;
      const text = textOf(options.content(), options.view(), seat, now.owner, now.ability);
      return { name: text?.name ?? now.ability, text: text?.text ?? "" };
    },
    menu(): Menu | null {
      const now = held.read();
      const seat = options.seat();
      if (now === null || seat === null) return null;
      if ("listed" in now) return listMenu(options, seat, now.listed, open);
      const discounts = now.draft.discountCards ?? [];
      const view = options.view();
      const input = { content: options.content(), view, seat, discounts, edit: change };
      return abilityMenu(input, now.draft);
    },
    /** The Blast Template of a Storm, Gale or Plague aimed at a point, as it would lie there. */
    blast(): BlastCover | null {
      const now = shownDraft();
      if (now === null || !template_abilities.has(now.ability)) return null;
      const point = now.targets?.find((target): target is { point: Point } => "point" in target);
      if (point === undefined) return null;
      const found = options.engine()?.blastCover(options.view(), point.point, null);
      return found !== undefined && "ok" in found ? found.ok : null;
    },
    marked(): number[] {
      const targets = shownDraft()?.targets ?? [];
      return targets.flatMap((target) => ("unit" in target ? [target.unit] : []));
    },
  };
}

/** While an ability is aimed, the board names its targets and path, and selects nothing. */
function boardPicks(
  options: AbilityPickOptions,
  draft: () => Draft | null,
  change: (part: Edit) => void,
) {
  return {
    tap(unit: number, world: Point): boolean {
      const now = draft();
      if (now === null) return false;
      const part = tapped(options.view(), now, unit, world);
      if (part !== null) change(part);
      return true;
    },
    tapEnd(world: Point): boolean {
      const now = draft();
      if (now === null) return false;
      const to = onMap(options.view(), world);
      if (now.aim === "path") change({ path: { leader: now.path?.leader ?? 0, to } });
      if (now.aim === "point") change({ target: { point: to } });
      return true;
    },
    /** A Unit picked off a side panel, as a Unit in Reserves must be. */
    target(unit: number): boolean {
      const now = draft();
      if (now === null) return false;
      // While a move is aimed, a side panel still names the Unit in Reserves that arrives.
      if (["unit", "model", "point", "path"].includes(now.aim)) change({ target: { unit } });
      return true;
    },
    draggable(unit: Unit): boolean {
      const now = draft();
      return now?.aim === "path" && now.unit === unit.id;
    },
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      const now = draft();
      if (now?.aim !== "path" || now.unit !== unit || phase === "cancel") return;
      change({ path: { leader: leading_model, to } });
    },
  };
}

/** What a tap on a Unit names; null where the aim is not picked on the board. */
function tapped(view: GameView, draft: Draft, unit: number, world: Point): Edit | null {
  const hit = modelAt(view.units, world, tap_slop_world);
  const model = hit !== null && hit.unit === unit ? hit.model : 0;
  const to = onMap(view, world);
  if (draft.aim === "path") {
    // A tap on the acting Unit says which Model leads; anywhere else says where it goes.
    if (unit !== draft.unit) return { path: { leader: draft.path?.leader ?? 0, to } };
    return { path: { leader: model, to: draft.path?.to ?? to } };
  }
  if (draft.aim === "marker" || draft.aim === "card" || draft.aim === "edge") return null;
  if (draft.aim === "consume") return { discount: { consume: { unit, model } } };
  if (draft.aim === "model") return { target: { model: { unit, model } } };
  const target: Target = draft.aim === "point" ? { point: to } : { unit };
  return { target };
}

/** The abilities the engine would take from this Unit under the decision on top. */
export function usableOf(options: AbilityPickOptions, unit: number): AbilityOption[] {
  const view = options.view();
  const own = view.units.find((other) => other.id === unit);
  const top = view.decisions.at(-1);
  if (own === undefined || own.owner !== options.seat() || top === undefined) return [];
  if (!mayUse(top, unit)) return [];
  if ("activation" in top && own.activated_in === view.phase) return [];
  const found = options.engine()?.usableAbilities(view, unit);
  return found !== undefined && "ok" in found ? found.ok : [];
}

export function inputOpening({ owner, ability, kind }: DecisionAbilityInput): Opening {
  const unit = "unit" in owner ? owner.unit : null;
  return { mode: "input", unit, owner, ability, wants: kind };
}

/** Decline, and the Reactions that may answer; choosing one aims it. */
export function reactionRow(
  options: Pick<AbilityPickOptions, "view" | "engine" | "content">,
  { player, trigger }: DecisionReactionWindow,
  staged: Staged | null,
  open: (opening: Opening) => void,
  decline: () => void,
): Menu {
  const view = options.view();
  const found = options.engine()?.eligibleReactions(view, player, trigger);
  const declined = { label: "Decline", selected: staged?.kind === "pass", choose: decline };
  if (found === undefined || "failure" in found) {
    return { rows: [[declined]], note: found?.failure ?? null };
  }
  const named = namedBy(trigger);
  const own = ownDeployed(view.units, player).find(({ id }) => named.includes(id));
  const entries = found.ok.map(({ owner, ability }) => {
    const text = textOf(options.content(), view, player, owner, ability);
    const from = ownerName(options.content(), view, player, owner);
    const unit = "unit" in owner ? owner.unit : (own?.id ?? null);
    return {
      label: `${text?.name ?? ability} (${from})`,
      selected: staged?.kind === "react" && staged.ability === ability,
      choose: () => open({ mode: "react", unit, owner, ability }),
    };
  });
  return { rows: [[declined, ...entries]], note: null };
}

function listMenu(
  options: AbilityPickOptions,
  seat: number,
  { unit, found }: Listed,
  open: (opening: Opening) => void,
): Menu {
  const content = options.content();
  const entries = found.map(({ owner, ability, discounts }) => {
    const text = textOf(content, options.view(), seat, owner, ability);
    const from = "card" in owner ? ` (${ownerName(content, options.view(), seat, owner)})` : "";
    return {
      label: `${text?.name ?? ability}${from}`,
      selected: false,
      choose: () => open({ mode: "use", unit, owner, ability, discountCards: discounts }),
    };
  });
  return { rows: [entries], note: "Pick an ability." };
}
