// An ability being picked: which one, then what it is aimed at, by chips and taps on the board.
import { byId } from "../../data/ids";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type {
  AbilityId,
  AbilityOption,
  AbilityOwner,
  Base,
  BlastCover,
  DecisionAbilityInput,
  FreeEdge,
  DecisionReactionWindow,
  GameView,
  Point,
  PointAim,
  TargetKind,
  TokenKind,
  Unit,
} from "../../gen/engine";
import type { BoardModel, DeployPick, LeadingModelDrag } from "../board/board-state";
import { modelAt, tap_slop_world } from "../board/hit";
import { nearestEdge } from "./ability-aim";
import {
  type Aim,
  aimed,
  type Draft,
  draftOf,
  type Edit,
  edit,
  type Opening,
  stagedOf,
  token_abilities,
} from "./ability-draft";
import { ownDeployed, ownerName, resourceAt, resourceNameOf, textOf } from "./ability-info";
import { abilityMenu, costs } from "./ability-menu";
import { createAbilityPath } from "./ability-path";
import { createHeld, type Menu } from "./menu";
import { nearestOpen } from "./path-place";
import { onMap } from "./path-shape";
import { mayUse, type Staged } from "./staged";
import { turnable, turned } from "./turn";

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
  /** Something was added that pays for the ability aimed: send it if that covers the cost. */
  covered?: () => void;
}

interface Listed {
  unit: number;
  found: AbilityOption[];
}

type Held = { listed: Listed } | { draft: Draft };

/** What the board shades while the draft's next point is picked. */
function pointAimOf(options: AbilityPickOptions, draft: Draft): PointAim | null {
  const { aim, mode, unit, owner, ability, option, targets, facings } = draft;
  if (aim !== "point" || mode !== "use" || unit === null) return null;
  if (ability in token_abilities) {
    // Shade for the open wall, as turned: the set ones are named already.
    const { points_locked: locked } = draft;
    const turns = [
      ...facings.slice(0, locked),
      facings[locked] ?? startFacing(options, draft, locked),
    ];
    return { unit, owner, ability, option, targets: targets.slice(0, locked), facings: turns };
  }
  const turns = [...facings.slice(0, targets.length), startFacing(options, draft, targets.length)];
  const next = { unit, owner, ability, option, targets, facings: turns };
  if (targets.length === 0 || opens(options, next)) return next;
  // Full: the next tap moves the last point, so shade as if it were not named. An ability that
  // wants an exact count of points opens neither way until it has them all but one.
  // ponytail: the whole battlefield asked again; keep the answer if it shows in a profile.
  const last = {
    ...next,
    targets: targets.slice(0, -1),
    facings: facings.slice(0, targets.length),
  };
  return opens(options, last) ? last : next;
}

/** Whether the ability accepts any point at all as its next. */
function opens(options: AbilityPickOptions, aim: PointAim): boolean {
  const found = options.engine()?.pointTargets(options.view(), aim);
  return found !== undefined && "ok" in found && found.ok.cells.includes("#");
}

/** The stretches the table edge being picked may be on. */
// ponytail: ComSat, the only ability aimed at an edge, denies the opponent.
function edgesOf(options: AbilityPickOptions): FreeEdge[] {
  const seat = options.seat();
  if (seat === null) return [];
  const found = options.engine()?.freeEdges(options.view(), 1 - seat);
  return found !== undefined && "ok" in found ? found.ok : [];
}

function edgePick(options: AbilityPickOptions, draft: Draft): DeployPick | null {
  if (draft.target_kind !== "edge") return null;
  const named = draft.targets.find((target) => "edge" in target);
  const free = edgesOf(options);
  const chosen = free.filter(({ edge }) => JSON.stringify({ edge }) === JSON.stringify(named));
  const shown = chosen.length > 0 ? chosen : free;
  return { edges: shown.map(({ line }) => line) };
}

/**
 * The Deploy overlay (table edges, or an arrival's ground) is the Deploy picker's too: only what
 * an ability drew is taken off again.
 */
function createEdgeOverlay(board: BoardModel) {
  let drawn = false;
  return (pick: DeployPick | null) => {
    if (pick === null && !drawn) return;
    drawn = pick !== null;
    board.setDeployPick(pick);
  };
}

/** Lays a draft out on the board and stages it; `change` edits the one held. */
function createEditing(
  options: AbilityPickOptions,
  {
    held,
    draft,
    showEdges,
    path,
  }: {
    held: ReturnType<typeof createHeld<Held>>;
    draft: () => Draft | null;
    showEdges: (pick: DeployPick | null) => void;
    path: ReturnType<typeof createAbilityPath>;
  },
) {
  const put = (asked: Draft) => {
    // A path opened anew starts with no end: the stage, not the draft, holds where it went.
    const next = path.sync(asked) ? { ...asked, path: null } : asked;
    held.set({ draft: next });
    options.board.setGhosts(ghostsOf(options, next));
    options.board.setPointAim(pointAimOf(options, next), tokenBaseOf(options, next.ability));
    showEdges(edgePick(options, next));
    options.stage(stagedOf(next));
  };
  const change = (part: Edit) => {
    const now = draft();
    if (now === null) return;
    // A point a token ability sets starts as it lies already, or square.
    const faced =
      "target" in part ? { ...part, facing: startFacing(options, now, now.targets.length) } : part;
    put(edit(now, faced));
    if (!("pay" in part || "discount" in part)) return;
    const next = draft();
    // Taken out again: nothing was added.
    if (next === null || paidFor(next) <= paidFor(now)) return;
    const kept = needed(options, next, "pay" in part ? part.pay : null);
    if (kept.length < next.payment.length) put({ ...next, payment: kept });
    options.covered?.();
  };
  return { put, change };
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
  const showEdges = createEdgeOverlay(options.board);
  // The path's end is edited into the draft as the stage stages it.
  const path = createAbilityPath(options, (end) => editing.change({ path: end }));
  const editing = createEditing(options, { held, draft, showEdges, path });
  const { put, change } = editing;
  const open = (opening: Opening) => put(draftOf(opening));
  const board = boardPicks(options, draft, change, path);

  return {
    ...board,
    ...payments(options, { draft, shownDraft, change }),
    committed: path.committed,
    autoCoherency: path.autoCoherency,
    withFollowers: path.withFollowers,
    open,
    list: (unit: number, found: AbilityOption[]) => held.set({ listed: { unit, found } }),
    drop() {
      held.set(null);
      path.drop();
      options.board.setGhosts([]);
      options.board.setPointAim(null);
      showEdges(null);
    },
    ...turns(options, draft, path, change),
    ...steps(options, draft, change),
    reacting: () => reactingOf(options, shownDraft()),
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
      const owed = dueOf(options, now.draft) !== 0;
      const sendable = reactingOf(options, now.draft)?.sendable ?? false;
      const input = { content: options.content(), view, seat, listed, owed, sendable };
      return abilityMenu({ ...input, edit: change }, now.draft);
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
      const now = shownDraft();
      if (now === null) return [];
      const named = now.targets.flatMap((target) => ("unit" in target ? [target.unit] : []));
      return [...new Set([...named, ...targetable(options, now)])];
    },
  };
}

/**
 * The Reaction being aimed, and whether it may be sent: for a Unit, aimed and paid; a cost the
 * player chooses takes at least one card.
 */
function reactingOf(options: AbilityPickOptions, draft: Draft | null): Reacting | null {
  if (draft?.mode !== "react") return null;
  const { owner, ability, payment } = draft;
  const chosen = () => payment.length > 0 && dueOf(options, draft) === null;
  const paid = () => settledOf(options, draft) || chosen();
  return { owner, ability, sendable: draft.unit !== null && aimed(draft) && paid() };
}

/** The ability as the engine is asked about it; null while no Unit acts. */
function askedOf({ unit, owner, ability, option, targets, facings }: Draft): PointAim | null {
  return unit === null ? null : { unit, owner, ability, option, targets, facings };
}

/** The Units the engine would take as the next target. */
function targetable(options: AbilityPickOptions, draft: Draft): number[] {
  if (draft.aim !== "unit" || draft.mode === "input") return [];
  // Whose a card's Reaction is may not be said yet; any own Unit asks, as that changes no target.
  const seat = options.seat() ?? 0;
  const unit = draft.unit ?? ownDeployed(options.view().units, seat)[0]?.id ?? null;
  const aim = askedOf({ ...draft, unit });
  if (aim === null) return [];
  const found = options.engine()?.abilityTargets(options.view(), aim);
  return found !== undefined && "ok" in found ? found.ok : [];
}

const paidFor = ({ payment, discounts }: Draft) => payment.length + discounts.length;

/** What the cards must still pay; null where the player chooses it or the engine refuses. */
function dueOf(options: AbilityPickOptions, draft: Draft): number | null {
  const aim = askedOf(draft);
  if (aim === null) return null;
  const found = options.engine()?.abilityDue(options.view(), aim, draft.discounts);
  return found !== undefined && "ok" in found ? found.ok : null;
}

/** What the card at `index` gives; 0 for a spectator, who pays nothing. */
function worth(options: AbilityPickOptions, index: number): number {
  const seat = options.seat();
  return seat === null ? 0 : resourceAt(options.content(), options.view(), seat, index);
}

const sumOf = (options: AbilityPickOptions, cards: number[]) =>
  cards.reduce((sum, index) => sum + worth(options, index), 0);

/**
 * The locked cards the cost still needs: the engine refuses one it is paid without. The card
 * just locked, `newest`, stays.
 */
function needed(options: AbilityPickOptions, draft: Draft, newest: number | null): number[] {
  const due = dueOf(options, draft);
  if (due === null) return draft.payment;
  let sum = sumOf(options, draft.payment);
  return draft.payment.filter((index) => {
    if (index === newest || sum - worth(options, index) < due) return true;
    sum -= worth(options, index);
    return false;
  });
}

/** Whether what was aimed and locked in covers the ability, so that it may be sent. */
function settledOf(options: AbilityPickOptions, draft: Draft): boolean {
  const seat = options.seat();
  if (seat === null || !aimed(draft)) return false;
  const [content, view] = [options.content(), options.view()];
  if (!costs({ content, view, seat }, draft)) return true;
  const due = dueOf(options, draft);
  if (due === null) return false;
  const over = sumOf(options, draft.payment) - due;
  // The engine refuses a card the cost is paid without.
  return over >= 0 && draft.payment.every((index) => over < worth(options, index));
}

/** The pay step: what may pay the aimed ability, and locking it in. */
function payments(
  options: AbilityPickOptions,
  {
    draft,
    shownDraft,
    change,
  }: {
    draft: () => Draft | null;
    shownDraft: () => Draft | null;
    change: (part: Edit) => void;
  },
) {
  return {
    /**
     * By card index; null until the ability is aimed, or where it costs nothing. `due`: what is
     * left to pay, e.g. "2 CP"; null once paid or when the engine cannot tell.
     */
    paying(): { payable: number[]; paid: number[]; due: string | null } | null {
      const now = shownDraft();
      const seat = options.seat();
      if (now === null || seat === null || !aimed(now)) return null;
      const input = { content: options.content(), view: options.view(), seat };
      if (!costs(input, now)) return null;
      const due = dueOf(options, now);
      if (now.payment.length === 0 && due === 0) return null;
      const left = due === null ? 0 : due - sumOf(options, now.payment);
      const named = `${left} ${resourceNameOf(input.content, input.view, seat)}`.trim();
      const payable = [...(now.listed?.payers ?? [])];
      return { payable, paid: now.payment, due: left > 0 ? named : null };
    },
    pay: (index: number) => change({ pay: index }),
    settled(): boolean {
      const now = draft();
      return now !== null && settledOf(options, now);
    },
    /** A Unit already named as the target: tapping it again asks to send. */
    named(unit: number): boolean {
      const now = draft();
      if (now?.aim !== "unit") return false;
      return now.targets.some((target) => "unit" in target && target.unit === unit);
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
  path: ReturnType<typeof createAbilityPath>,
  change: (part: Edit) => void,
) {
  return {
    turnable: () => {
      const now = draft();
      return now?.aim === "path" ? path.turnable() : turning(options, now) !== null;
    },
    turn(step: number): boolean {
      const now = draft();
      if (now?.aim === "path") return path.turn(step);
      const found = turning(options, now);
      if (now === null || found === null) return false;
      const facings = [...now.facings];
      facings[found.index] = turned(found.facing, step);
      change({ facings });
      return true;
    },
  };
}

/**
 * Checking a wall sets it and asks for the next; with none left the ability is aimed, and sends
 * if nothing is owed.
 */
function steps(
  options: AbilityPickOptions,
  draft: () => Draft | null,
  change: (part: Edit) => void,
) {
  const stepping = () => {
    const now = draft();
    return (
      now?.aim === "point" &&
      now.ability in token_abilities &&
      now.targets.length > now.points_locked
    );
  };
  return {
    /** A check on the open wall would set it rather than send. */
    stepping,
    /** True where the check was spent setting a wall or showing what is owed. */
    step(): boolean {
      const now = draft();
      if (now?.aim !== "point" || !(now.ability in token_abilities)) return false;
      change({ lock: true });
      const asked = askedOf(draft() ?? now);
      if (asked !== null && opens(options, asked)) return true;
      change({ aim: "none" });
      const done = draft();
      return done !== null && !settledOf(options, done);
    },
  };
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
function startFacing(options: AbilityPickOptions, draft: Draft, index: number): number {
  if (draft.ability !== "telekinetic_push") return 0;
  return wallsOf(options)[index]?.circle.facing ?? 0;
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

/** The open token point and its way, if the token it sets is not round. */
function turning(options: AbilityPickOptions, draft: Draft | null) {
  if (draft === null || draft.aim !== "point") return null;
  const base = tokenBaseOf(options, draft.ability);
  if (base === null || !turnable(base)) return null;
  const index = draft.targets.map((target) => "point" in target).lastIndexOf(true);
  if (index < draft.points_locked) return null;
  return { index, facing: draft.facings[index] ?? 0 };
}

/** Each point of a token ability, drawn as the token set there, turned. */
function ghostsOf(options: AbilityPickOptions, draft: Draft) {
  const base = tokenBaseOf(options, draft.ability);
  if (base === null) return [];
  return draft.targets.flatMap((target, index) =>
    "point" in target ? [{ at: target.point, base, facing: draft.facings[index] ?? 0 }] : [],
  );
}

const pointsOf = ({ targets }: Draft) =>
  targets.flatMap((target) => ("point" in target ? [target.point] : []));

/** The named point a tap at `to` is on. */
const namedNear = (draft: Draft, to: Point) =>
  pointsOf(draft).find((at) => Math.hypot(at.x - to.x, at.y - to.y) <= tap_slop_world);

/**
 * The point a tap names: one already named, to take it back; else the nearest the ability
 * accepts, as the board shades them.
 */
function pointAt(options: AbilityPickOptions, draft: Draft, world: Point): Point {
  const to = onMap(options.view(), world);
  const near = namedNear(draft, to);
  if (near !== undefined) return near;
  const shading = options.board.shading();
  return shading.kind === "ok" ? (nearestOpen(shading.value, to) ?? to) : to;
}

/**
 * A tap on a named point takes it back; where the ability is full any other tap moves the last.
 * A tap elsewhere that snaps onto a named point changes nothing.
 */
function pointed(options: AbilityPickOptions, draft: Draft, world: Point): Edit | null {
  const point = pointAt(options, draft, world);
  const target = { point };
  if (draft.ability in token_abilities) return wallPointed(options, draft, world);
  if (namedNear(draft, onMap(options.view(), world)) !== undefined) return { target };
  const shaded = pointAimOf(options, draft)?.targets.length ?? draft.targets.length;
  if (shaded < draft.targets.length) return { target, replaces: true };
  const taken = pointsOf(draft).some((at) => at.x === point.x && at.y === point.y);
  return taken ? null : { target };
}

/**
 * A wall point: a tap moves the open wall, even a nudge, and one set by a check stays. With none
 * open, a tap adds one. X takes the whole ability back.
 */
function wallPointed(options: AbilityPickOptions, draft: Draft, world: Point): Edit | null {
  const to = onMap(options.view(), world);
  const locked = pointsOf(draft).slice(0, draft.points_locked);
  const set = locked.some((at) => Math.hypot(at.x - to.x, at.y - to.y) <= tap_slop_world);
  if (set) return null;
  const shading = options.board.shading();
  const point = shading.kind === "ok" ? (nearestOpen(shading.value, to) ?? to) : to;
  return { target: { point }, replaces: draft.targets.length > draft.points_locked };
}

/** What a tap names when a Unit under it makes no difference; null when the aim is on Units. */
function spotted(options: AbilityPickOptions, draft: Draft, world: Point): Edit | null {
  if (draft.aim === "point") return pointed(options, draft, world);
  if (draft.aim !== "edge") return null;
  const found = nearestEdge(edgesOf(options), world);
  return found === null ? null : { target: { edge: found.edge } };
}

/** While an ability is aimed, the board names its targets and path, and selects nothing. */
function boardPicks(
  options: AbilityPickOptions,
  draft: () => Draft | null,
  change: (part: Edit) => void,
  path: ReturnType<typeof createAbilityPath>,
) {
  return {
    tap(unit: number, world: Point): boolean {
      const now = draft();
      if (now === null) return false;
      // Bloodshard Blink: a tap on an Enemy Unit names it, before the path takes the tap.
      const towards = now.aim === "path" ? blinkTowards(options, now, unit) : undefined;
      if (towards !== undefined) {
        const to = now.path?.to ?? onMap(options.view(), world);
        change({ path: { leader: now.path?.leader ?? 0, to, facing: now.path?.facing, towards } });
        return true;
      }
      if (now.aim === "path" && path.tapEnd(world)) return true;
      const named = spotted(options, now, world) ?? tapped(options.view(), now, unit, world);
      // A tap on the acting Unit that names nothing is left to back out.
      const own = unit === now.unit && now.mode === "use";
      const listed = now.aim === "unit" ? targetable(options, now) : [];
      if (own && (named === null || (now.aim === "unit" && !listed.includes(unit)))) return false;
      const part = now.aim === "unit" ? taken(options, now, unit, listed) : named;
      if (part !== null) change(part);
      return true;
    },
    tapEnd(world: Point): boolean {
      const now = draft();
      if (now === null) return false;
      if (now.aim === "path") {
        path.tapEnd(world);
        return true;
      }
      const part = spotted(options, now, world);
      if (part !== null) change(part);
      return true;
    },
    /** A Unit picked off a side panel, as a Unit in Reserves must be. */
    target(unit: number): boolean {
      const now = draft();
      if (now === null) return false;
      // While a move is aimed, a side panel still names the Unit in Reserves that arrives.
      if (!["unit", "model", "point", "path"].includes(now.aim)) return true;
      // A row tapped again takes its Unit back; a new one is filtered as a tap on the board is.
      const named = now.targets.some((other) => "unit" in other && other.unit === unit);
      const filtered = now.aim === "unit" && !named;
      const part = filtered
        ? taken(options, now, unit, targetable(options, now))
        : { target: { unit } };
      if (part !== null) change(part);
      return true;
    },
    draggable: (unit: Unit) => draft()?.aim === "path" && path.draggable(unit.id),
    drag(drag: LeadingModelDrag) {
      if (draft()?.aim === "path") path.drag(drag);
    },
  };
}

/**
 * What a tap on a Unit names while the aim is on Units: only one the engine would take, or one in
 * the only target's place. A check that needs two targets lists none for the first, and an input
 * lists none at all.
 */
function taken(
  options: AbilityPickOptions,
  draft: Draft,
  unit: number,
  listed: number[],
): Edit | null {
  const target = { unit };
  const first = draft.targets.length === 0;
  if (draft.mode === "input" || listed.includes(unit)) return { target };
  if (listed.length > 0) return null;
  if (first) return { target };
  const alone = draft.targets.length === 1;
  const instead = alone && targetable(options, { ...draft, targets: [] }).includes(unit);
  return instead ? { target, replaces: true } : null;
}

/** What a tap on a Unit names; null where the aim is not picked on the board. */
function tapped(view: GameView, draft: Draft, unit: number, world: Point): Edit | null {
  const hit = modelAt(view.units, world, tap_slop_world);
  const model = hit !== null && hit.unit === unit ? hit.model : 0;
  if (draft.aim === "consume") return { discount: { consume: { unit, model } } };
  if (draft.aim === "model") return { target: { model: { unit, model } } };
  return draft.aim === "unit" ? { target: { unit } } : null;
}

// ponytail: Bloodshard Blink's choice is a tap on an Enemy Unit's Model while Blink is aimed
// (a Model cannot be set on another anyway); the same tap again takes it back. No line preview.
function blinkTowards(
  options: AbilityPickOptions,
  draft: Draft,
  unit: number,
): number | null | undefined {
  if (draft.ability !== "blink") return undefined;
  const view = options.view();
  // Only the Slayer's Blink goes towards a Unit; a Stalker's does not.
  const seat = options.seat() ?? 0;
  const prints = textOf(
    options.content(),
    view,
    seat,
    { unit: draft.unit ?? 0 },
    "bloodshard_blink",
  );
  if (!prints) return undefined;
  const owner = (id: number | null) => view.units.find((one) => one.id === id)?.owner;
  if (owner(unit) === owner(draft.unit)) return undefined;
  return draft.path?.towards === unit ? null : unit;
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

/** Markers and tokens are no ability's target. */
const aimOf = (kind: TargetKind | null): Aim | null =>
  kind === "marker" || kind === "token" ? null : kind;

/** An input names where Models are set, or a Unit in Reserves and where it arrives. */
export function inputOpening(asked: DecisionAbilityInput): Opening {
  const { owner, ability, indicator } = asked;
  const unit = "unit" in owner ? owner.unit : null;
  const opening = { mode: "input" as const, unit, owner, ability, takes_path: true };
  return indicator != null ? { ...opening, target_kind: "unit", indicator } : opening;
}

interface Reacting {
  owner: AbilityOwner;
  ability: AbilityId;
  sendable: boolean;
}

/** Decline, and the Reactions that may answer; choosing one aims it, choosing it again sends. */
export function reactionRow(
  options: Pick<AbilityPickOptions, "view" | "engine" | "content">,
  { player, trigger }: DecisionReactionWindow,
  staged: Staged | null,
  open: (opening: Opening) => void,
  decline: () => void,
  skip: (owner: AbilityOwner, ability: AbilityId) => boolean = () => false,
  aiming: Reacting | null = null,
): Menu {
  const view = options.view();
  const found = options.engine()?.eligibleReactions(view, player, trigger);
  const declined = { label: "Decline", selected: staged?.kind === "pass", choose: decline };
  if (found === undefined || "failure" in found) {
    return { rows: [[declined]], note: found?.failure ?? null };
  }
  const deployed = ownDeployed(view.units, player);
  const open_to = found.ok.filter(({ owner, ability }) => !skip(owner, ability));
  const entries = open_to.map((listed) => {
    const { owner, ability, named } = listed;
    const text = textOf(options.content(), view, player, owner, ability);
    const from = ownerName(options.content(), view, player, owner);
    // A card's Reaction is first for the player's own Unit the Trigger names.
    const own = deployed.find(({ id }) => named.includes(id));
    const unit = "unit" in owner ? owner.unit : (own?.id ?? null);
    // By owner too: two Units may have the same Reaction.
    const selected = aiming?.ability === ability && sameOwner(aiming.owner, owner);
    return {
      label: `${text?.name ?? ability} (${from})`,
      selected,
      blocked: selected && !aiming?.sendable,
      choose: () => {
        const target_kind = aimOf(listed.target_kind);
        open({ mode: "react", unit, owner, ability, listed, target_kind });
      },
    };
  });
  return { rows: [[declined, ...entries]], note: null };
}

function sameOwner(one: AbilityOwner, other: AbilityOwner): boolean {
  if ("card" in one) return "card" in other && one.card === other.card;
  return "unit" in other && one.unit === other.unit;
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
      choose: () => open(useOpening(unit, listed)),
      fires: false as const,
    };
  });
  return { rows: [entries], note: "Pick an ability." };
}

/** Where aiming a listed ability starts. */
export function useOpening(unit: number, listed: AbilityOption): Opening {
  const { owner, ability, target_kind, takes_path } = listed;
  return { mode: "use", unit, owner, ability, listed, target_kind: aimOf(target_kind), takes_path };
}
