// An ability being picked: which one, then what it is aimed at, by chips and taps on the board.
import { byId } from "../../data/ids";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type {
  AbilityId,
  AbilityOption,
  Base,
  BlastCover,
  DecisionAbilityInput,
  DecisionReactionWindow,
  GameView,
  Move,
  Point,
  Target,
  TokenKind,
  Unit,
} from "../../gen/engine";
import { judgedEnd } from "../board/board-queries";
import type { BoardModel, LeadingModelDrag } from "../board/board-state";
import { modelAt, tap_slop_world } from "../board/hit";
import {
  type Draft,
  draftOf,
  type Edit,
  edit,
  type Opening,
  stagedOf,
  token_abilities,
} from "./ability-draft";
import { ownDeployed, ownerName, textOf } from "./ability-info";
import { abilityMenu } from "./ability-menu";
import { baseOfProfile } from "./reserve-base";
import { createHeld, type Menu } from "./menu";
import { onMap } from "./path-shape";
import { mayUse, type Staged } from "./staged";
import { turnable, turned } from "./turn";

/** The abilities that lay a Blast Template on the point they are aimed at. */
const template_abilities: ReadonlySet<AbilityId> = new Set([
  "psionic_storm",
  "psionic_gale",
  "plague",
]);

/** The abilities answered at a token they set earlier: its kind. */
const emerge_tokens: Readonly<Partial<Record<AbilityId, TokenKind>>> = {
  deep_tunnel: "ravager_burrow",
  psionic_transfer: "shade",
};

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
 * Reserves if one is named, else the one acting.
 */
function moverOf(view: GameView, { unit, targets }: Draft): number | null {
  const arriving = targets.flatMap((target) => {
    if (!("unit" in target)) return [];
    const named = byId(view.units, target.unit);
    return named !== undefined && named.models.length === 0 ? [named.id] : [];
  });
  return arriving[0] ?? unit;
}

function moveOf(view: GameView, draft: Draft): Move | null {
  const { path, mode, ability } = draft;
  const mover = moverOf(view, draft);
  // An input sets the Unit at a token or an indicator: the engine judges that on Confirm.
  if (path === null || mover === null || mode === "input") return null;
  const rest = { waypoints: null, distance: null, charge_targets: [], ability };
  const { leader, to } = path;
  return { kind: "move", unit: mover, leader, to, ...rest, facing: path.facing ?? null };
}

/** An illegal end of the path snaps to the nearest legal one, as a move's does (#79). */
function snapped(options: AbilityPickOptions, draft: Draft): Draft {
  const move = moveOf(options.view(), draft);
  if (move === null || draft.path === null) return draft;
  const { to } = judgedEnd(options.engine(), options.view(), move);
  return { ...draft, path: { ...draft.path, to } };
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
  const put = (asked: Draft) => {
    const next = snapped(options, asked);
    held.set({ draft: next });
    options.board.setDraft(moveOf(options.view(), next));
    options.board.setGhosts([...ghostsOf(options, next), ...arrivalGhosts(options, next)]);
    options.stage(stagedOf(next));
  };
  const change = (part: Edit) => {
    const now = draft();
    if (now === null) return;
    // A point a token ability sets starts as it lies already, or square.
    const faced = "target" in part ? { ...part, facing: startFacing(options, now) } : part;
    put(edit(now, faced));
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
      options.board.setGhosts([]);
    },
    ...turns(options, draft, change),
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
      const listed = now.draft.listed ?? null;
      const view = options.view();
      const input = { content: options.content(), view, seat, listed, edit: change };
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

/**
 * What the turn controls turn: the Unit's path end, or the last token point (R-192, R-195).
 * `turn` is false where nothing turnable is aimed.
 */
function turns(
  options: AbilityPickOptions,
  draft: () => Draft | null,
  change: (part: Edit) => void,
) {
  return {
    turnable: () => turning(options, draft()) !== null,
    turn(step: number): boolean {
      const now = draft();
      const found = turning(options, now);
      if (now === null || found === null) return false;
      if (found.kind === "path" && now.path !== null) {
        change({ path: { ...now.path, facing: turned(found.facing, step) } });
        return true;
      }
      const facings = [...now.facings];
      if (found.kind === "token") facings[found.index] = turned(found.facing, step);
      change({ facings });
      return true;
    },
  };
}

type Turning = { kind: "path"; facing: number } | { kind: "token"; facing: number; index: number };

/** The Unit an ability moves, and its Leading Model's Base and facing (none in Reserves). */
function leaderOf(options: AbilityPickOptions, draft: Draft) {
  const view = options.view();
  const id = moverOf(view, draft);
  const unit = view.units.find((other) => other.id === id);
  const model = unit?.models[draft.path?.leader ?? 0];
  if (model !== undefined) return { base: model.base, facing: model.facing };
  const profile = options.content().units.find((other) => other.id === unit?.profile);
  return profile === undefined ? null : { base: baseOfProfile(profile), facing: 0 };
}

/**
 * The wall tokens of the seat in the view's order, which is token id order as the engine's
 * `wallsOf` has it: the ones a Telekinetic Push pairs with its points.
 */
function wallsOf(options: AbilityPickOptions) {
  const seat = options.seat();
  return options.view().tokens.filter((t) => t.kind === "force_wall" && t.owner === seat);
}

/** What a point added to the draft is first turned to. */
function startFacing(options: AbilityPickOptions, draft: Draft): number {
  if (draft.ability !== "telekinetic_push") return 0;
  return wallsOf(options)[draft.targets.length]?.circle.facing ?? 0;
}

// What a kind of token is set as does not change: asked once per engine.
const token_bases = new WeakMap<Engine, Map<TokenKind, Base | null>>();

const tokenBaseOf = (options: AbilityPickOptions, ability: AbilityId): Base | null => {
  const kind = token_abilities[ability];
  const engine = options.engine();
  if (kind === undefined || engine === null) return null;
  const known = token_bases.get(engine) ?? new Map<TokenKind, Base | null>();
  token_bases.set(engine, known);
  if (known.has(kind)) return known.get(kind) ?? null;
  const found = engine.tokenBase(kind);
  if (!("ok" in found)) return null;
  known.set(kind, found.ok);
  return found.ok;
};

/** What the turn controls turn now, if it is not round. */
function turning(options: AbilityPickOptions, draft: Draft | null): Turning | null {
  if (draft === null) return null;
  if (draft.aim === "path" && draft.path !== null) {
    const leader = leaderOf(options, draft);
    if (leader === null || !turnable(leader.base)) return null;
    return { kind: "path", facing: draft.path.facing ?? leader.facing };
  }
  const base = tokenBaseOf(options, draft.ability);
  if (base === null || !turnable(base)) return null;
  const index = draft.targets.map((target) => "point" in target).lastIndexOf(true);
  if (index < 0) return null;
  return { kind: "token", index, facing: draft.facings[index] ?? 0 };
}

/** Each point of a token ability, drawn as the token set there, turned. */
function ghostsOf(options: AbilityPickOptions, draft: Draft) {
  const base = tokenBaseOf(options, draft.ability);
  if (base === null) return [];
  return draft.targets.flatMap((target, index) =>
    "point" in target ? [{ at: target.point, base, facing: draft.facings[index] ?? 0 }] : [],
  );
}

/**
 * Where a move the engine does not preview sets its Leading Model: a Ravager Morph's new Unit, or
 * a Unit coming out at its Deep Tunnel or Shade token (at the token until a spot is named).
 */
// ponytail: the Leading Model only, and Confirm judges it; Followers and a refused spot need an
// engine query.
function arrivalGhosts(options: AbilityPickOptions, draft: Draft) {
  const { ability, mode, unit, path } = draft;
  if (ability === "ravager_morph") {
    const ravager = byId(options.content().units, "ravager");
    if (path === null || ravager === undefined) return [];
    return [{ at: path.to, base: baseOfProfile(ravager), facing: path.facing ?? 0 }];
  }
  const kind = emerge_tokens[ability];
  if (mode !== "input" || kind === undefined) return [];
  const token = options.view().tokens.find((t) => t.kind === kind && t.from_unit === unit);
  const leader = leaderOf(options, draft);
  if (token === undefined || leader === null) return [];
  const facing = path?.facing ?? leader.facing;
  return [{ at: path?.to ?? token.circle.centre, base: leader.base, facing }];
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

/** Where an ability comes from: the Unit's own, or one of the player's cards. */
export type AbilitySource = "unit" | "card";

export const sourceOf = ({ owner }: AbilityOption): AbilitySource =>
  "card" in owner ? "card" : "unit";

/** The sources of the abilities listed, the Unit's own first. */
export function sourcesOf(found: AbilityOption[]): AbilitySource[] {
  const has = new Set(found.map(sourceOf));
  return (["unit", "card"] as const).filter((source) => has.has(source));
}

/** The abilities the engine would take from this Unit under the decision on top. */
export function usableOf(options: AbilityPickOptions, unit: number): AbilityOption[] {
  const view = options.view();
  const own = byId(view.units, unit);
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
  const deployed = ownDeployed(view.units, player);
  const entries = found.ok.map((listed) => {
    const { owner, ability, named } = listed;
    const text = textOf(options.content(), view, player, owner, ability);
    const from = ownerName(options.content(), view, player, owner);
    // A card's Reaction is first for the player's own Unit the Trigger names.
    const own = deployed.find(({ id }) => named.includes(id));
    const unit = "unit" in owner ? owner.unit : (own?.id ?? null);
    return {
      label: `${text?.name ?? ability} (${from})`,
      selected: staged?.kind === "react" && staged.ability === ability,
      choose: () => open({ mode: "react", unit, owner, ability, listed }),
      fires: false as const,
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
  const entries = found.map((listed) => {
    const { owner, ability } = listed;
    const text = textOf(content, options.view(), seat, owner, ability);
    const from = "card" in owner ? ` (${ownerName(content, options.view(), seat, owner)})` : "";
    return {
      label: `${text?.name ?? ability}${from}`,
      selected: false,
      choose: () => open({ mode: "use", unit, owner, ability, listed }),
      fires: false as const,
    };
  });
  return { rows: [entries], note: "Pick an ability." };
}
