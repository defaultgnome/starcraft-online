// An ability being picked: which one, then what it is aimed at, by chips and taps on the board.
import { rejectionMessage } from "../room-status";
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
  Reach,
  TargetKind,
  TokenKind,
  Unit,
} from "../../gen/engine";
import { judgedEnd } from "../board/board-queries";
import type { BoardModel, DeployPick, LeadingModelDrag } from "../board/board-state";
import { modelAt, tap_slop_world } from "../board/hit";
import { nearestEdge } from "./ability-aim";
import { deployArea } from "./entry-pick";
import {
  type Aim,
  aimed,
  type Draft,
  draftOf,
  type Edit,
  edit,
  moveOf,
  moverOf,
  type Opening,
  stagedOf,
  token_abilities,
} from "./ability-draft";
import { ownDeployed, ownerName, resourceAt, resourceNameOf, textOf } from "./ability-info";
import { abilityMenu, costs } from "./ability-menu";
import {
  cohered,
  downMove,
  followerAim,
  putFollower,
  standsStill,
  tapDown,
  withFollowers,
} from "./ability-place";
import { baseOfProfile } from "./reserve-base";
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

/** The abilities answered at a token they set earlier: its kind. */
const emerge_tokens: Readonly<Partial<Record<AbilityId, TokenKind>>> = {
  deep_tunnel: "ravager_burrow",
  psionic_transfer: "shade",
};

/** The abilities whose path is where a new Unit is summoned, not where the acting Unit goes. */
const summon_abilities: ReadonlySet<AbilityId> = new Set(["holo_decoy"]);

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

/** Where the Leading Model may go by the ability's path, for the board to shade. */
function reachOf(options: AbilityPickOptions, draft: Draft): Reach | null {
  const { aim, mode, ability, listed, path } = draft;
  if (aim !== "path" || mode === "input" || !listed?.shaded) return null;
  const view = options.view();
  const mover = moverOf(view, draft);
  if (mover === null || !byId(view.units, mover)?.models.length) return null;
  const leader = path?.leader ?? 0;
  const facing = path?.facing ?? null;
  return { unit: mover, leader, distance: null, facing, ability, close_ranks: false };
}

/** The Unit in Reserves an input Deploys at its Faction Indicator, once it is named. */
function arrivingAt(view: GameView, draft: Draft) {
  const unit = draft.indicator == null ? null : moverOf(view, draft);
  return unit === null || draft.indicator == null ? null : { unit, token: draft.indicator };
}

type ArrivalCheck = ReturnType<Engine["checkDeploy"]>;
const arrival_checks = new WeakMap<AbilityPickOptions, { asked: unknown[]; found: ArrivalCheck }>();

/**
 * The engine's check of the Unit arriving at its Faction Indicator, going to `to`; null where none
 * arrives. The last answer is kept: a pointer move asks for the same spot several times.
 */
function arrivalCheck(options: AbilityPickOptions, draft: Draft, to: Point) {
  const view = options.view();
  const arriving = arrivingAt(view, draft);
  const engine = options.engine();
  if (arriving === null || engine === null) return null;
  const facing = draft.path?.facing ?? null;
  const asked = [engine, view, arriving.unit, arriving.token, to.x, to.y, facing];
  let last = arrival_checks.get(options);
  if (last === undefined || !asked.every((part, index) => part === last?.asked[index])) {
    const via = { faction_indicator: { token: arriving.token } };
    last = { asked, found: engine.checkDeploy(view, arriving.unit, to, via, facing) };
    arrival_checks.set(options, last);
  }
  return "ok" in last.found ? last.found.ok : null;
}

/** Where the Unit arriving at its Faction Indicator may be set, for the board to shade. */
function arrivalArea(options: AbilityPickOptions, draft: Draft): DeployPick | null {
  // The area does not depend on the spot: any one tells it.
  const check = arrivalCheck(options, draft, draft.path?.to ?? { x: 0, y: 0 });
  // No Entry Edge at an indicator, and `arrivalGhosts` draws the ghost.
  return check && { ...deployArea(check), edges: [], ghost: null };
}

/** Why the Unit arriving at its Faction Indicator cannot be set where the path ends. */
function arrivalRefusal(options: AbilityPickOptions, draft: Draft): string | null {
  if (draft.path === null || !arrivalCheck(options, draft, draft.path.to)?.in_zone) return null;
  return rejectionMessage({ engine: "in_zone_of_influence" });
}

/** An illegal end of the path snaps to the nearest legal one, as a move's does (#79). */
function snapped(options: AbilityPickOptions, draft: Draft, held: boolean): Draft {
  if (draft.path !== null && arrivingAt(options.view(), draft) !== null) {
    const check = arrivalCheck(options, draft, draft.path.to);
    return check === null ? draft : { ...draft, path: { ...draft.path, to: check.to } };
  }
  const move = moveOf(options.view(), draft);
  // A Leading Model only named stays on its own spot: snapped off it, it would count as down.
  if (move === null || draft.path === null || standsStill(options.view(), move)) return draft;
  const { to } = judgedEnd(options.engine(), options.view(), move, held);
  return { ...draft, path: { ...draft.path, to } };
}

/** What the board shades while the draft's next point is picked. */
function pointAimOf(options: AbilityPickOptions, draft: Draft): PointAim | null {
  const { aim, mode, unit, owner, ability, option, targets, facings } = draft;
  if (aim !== "point" || mode !== "use" || unit === null) return null;
  const turns = [...facings.slice(0, targets.length), startFacing(options, draft)];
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
  return { edges: shown.map(({ line }) => line), reach: null, zones: [], ghost: null };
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
  }: {
    held: ReturnType<typeof createHeld<Held>>;
    draft: () => Draft | null;
    showEdges: (pick: DeployPick | null) => void;
  },
) {
  const put = (asked: Draft, dragging = false) => {
    const next = snapped(options, asked, dragging);
    held.set({ draft: next });
    options.board.setDraft(moveOf(options.view(), next));
    options.board.setGhosts([...ghostsOf(options, next), ...arrivalGhosts(options, next)]);
    options.board.setPointAim(pointAimOf(options, next));
    const down = downMove(options, next);
    options.board.setReach(down === null ? reachOf(options, next) : null);
    options.board.setPlaced(next.placed);
    options.board.setFollowerAim(down && followerAim(options.view(), down, next.placed));
    showEdges(edgePick(options, next) ?? arrivalArea(options, next));
    options.stage(stagedOf(next));
  };
  const change = (part: Edit, dragging = false) => {
    const now = draft();
    if (now === null) return;
    // A point a token ability sets starts as it lies already, or square.
    const faced = "target" in part ? { ...part, facing: startFacing(options, now) } : part;
    put(edit(now, faced), dragging);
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
  const { put, change } = createEditing(options, { held, draft, showEdges });
  const open = (opening: Opening) => put(draftOf(opening));
  const board = boardPicks(options, draft, change);

  return {
    ...board,
    ...payments(options, { draft, shownDraft, change }),
    ...followers(options, draft, change),
    open,
    refusal() {
      const now = shownDraft();
      return now === null ? null : arrivalRefusal(options, now);
    },
    list: (unit: number, found: AbilityOption[]) => held.set({ listed: { unit, found } }),
    drop() {
      held.set(null);
      options.board.setDraft(null);
      options.board.setGhosts([]);
      options.board.setPointAim(null);
      options.board.setReach(null);
      options.board.setPlaced([]);
      options.board.setFollowerAim(null);
      showEdges(null);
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
      const owed = dueOf(options, now.draft) !== 0;
      const input = { content: options.content(), view, seat, listed, owed, edit: change };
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
      const now = shownDraft();
      if (now === null) return [];
      const named = now.targets.flatMap((target) => ("unit" in target ? [target.unit] : []));
      return [...new Set([...named, ...targetable(options, now)])];
    },
  };
}

/** The ability as the engine is asked about it; null while no Unit acts. */
function askedOf({ unit, owner, ability, option, targets, facings }: Draft): PointAim | null {
  return unit === null ? null : { unit, owner, ability, option, targets, facings };
}

/** The Units the engine would take as the next target. */
function targetable(options: AbilityPickOptions, draft: Draft): number[] {
  const aim = draft.aim === "unit" && draft.mode === "use" ? askedOf(draft) : null;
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

/** The Followers of the path aimed, once its Leading Model is down. */
function followers(
  options: AbilityPickOptions,
  draft: () => Draft | null,
  change: (part: Edit) => void,
) {
  return {
    committed: () => downMove(options, draft()) !== null,
    autoCoherency(): boolean {
      const now = draft();
      const down = downMove(options, now);
      const found = now && down && cohered(options, down, now.placed);
      if (!found) return false;
      // With a Model left no spot the hand placements cannot be sent: they are dropped, and the
      // engine places the Unit, with its removal warning.
      change({ placed: found.all ? found.placed : [] });
      return found.all;
    },
    withFollowers: (staged: Staged) => withFollowers(options, draft(), staged),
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
  if (arrivingAt(options.view(), draft) !== null) {
    const arriving = leaderOf(options, draft);
    if (path === null || arriving === null) return [];
    const bad = arrivalRefusal(options, draft) !== null;
    return [{ at: path.to, base: arriving.base, facing: path.facing ?? 0, ...(bad && { bad }) }];
  }
  const kind = emerge_tokens[ability];
  if (mode !== "input" || kind === undefined) return [];
  const token = options.view().tokens.find((t) => t.kind === kind && t.from_unit === unit);
  const leader = leaderOf(options, draft);
  if (token === undefined || leader === null) return [];
  const facing = path?.facing ?? leader.facing;
  return [{ at: path?.to ?? token.circle.centre, base: leader.base, facing }];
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
  if (namedNear(draft, onMap(options.view(), world)) !== undefined) return { target };
  const shaded = pointAimOf(options, draft)?.targets.length ?? draft.targets.length;
  if (shaded < draft.targets.length) return { target, replaces: true };
  const taken = pointsOf(draft).some((at) => at.x === point.x && at.y === point.y);
  return taken ? null : { target };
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
  change: (part: Edit, dragging?: boolean) => void,
) {
  // With the Leading Model down, a tap is for the Followers, whatever it lands on.
  const placeNext = (now: Draft, world: Point) => {
    const down = downMove(options, now);
    if (down === null) return false;
    change(tapDown(options, { move: down, placed: now.placed }, world));
    return true;
  };
  // A Follower goes back to the engine; a Leading Model held in terrain snaps out, as on release.
  const cancelDrag = (now: Draft, down: ReturnType<typeof downMove>, model: number) => {
    if (down !== null && model !== down.leader) {
      return change({ placed: now.placed.filter((other) => other.model !== model) });
    }
    if (now.path !== null) change({ path: now.path });
  };
  return {
    tap(unit: number, world: Point): boolean {
      const now = draft();
      if (now === null) return false;
      if (placeNext(now, world)) return true;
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
      if (placeNext(now, world)) return true;
      const to = onMap(options.view(), world);
      const path = now.aim === "path" ? { leader: now.path?.leader ?? 0, to } : null;
      const part = path === null ? spotted(options, now, world) : { path };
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
    draggable(unit: Unit): boolean {
      const now = draft();
      return now?.aim === "path" && now.unit === unit.id;
    },
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      const now = draft();
      if (now?.aim !== "path" || now.unit !== unit) return;
      const down = downMove(options, now);
      if (phase === "cancel") return cancelDrag(now, down, leading_model);
      const held = phase === "move";
      // Any other Model dragged is a Follower being set.
      if (down !== null && leading_model !== down.leader) {
        const aim = { move: down, placed: now.placed, model: leading_model };
        change({ placed: putFollower(options, aim, to, held) });
        return;
      }
      change({ path: { leader: leading_model, to } }, held);
    },
  };
}

/**
 * What a tap on a Unit names while the aim is on Units: in use, only one the engine would take, or
 * one in the only target's place. A check that needs two targets lists none for the first.
 */
function taken(
  options: AbilityPickOptions,
  draft: Draft,
  unit: number,
  listed: number[],
): Edit | null {
  const target = { unit };
  const first = draft.targets.length === 0;
  if (draft.mode !== "use" || listed.includes(unit)) return { target };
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
  if (draft.aim === "path") {
    const to = onMap(view, world);
    // A tap on the acting Unit says which Model leads; anywhere else says where it goes.
    if (unit !== draft.unit) return { path: { leader: draft.path?.leader ?? 0, to } };
    // A one-Model Unit has no Leading Model to name, and a summon's spots reach under its Base.
    const alone = byId(view.units, unit)?.models.length === 1;
    if (alone && summon_abilities.has(draft.ability)) return { path: { leader: 0, to } };
    const { path } = draft;
    const down = path !== null && !standsStill(view, { unit, leader: path.leader, to: path.to });
    // Not down, it is only named: its end is where it stands.
    const stood = byId(view.units, unit)?.models[model]?.position ?? to;
    return { path: { leader: model, to: down ? path.to : stood } };
  }
  if (draft.aim === "consume") return { discount: { consume: { unit, model } } };
  if (draft.aim === "model") return { target: { model: { unit, model } } };
  return draft.aim === "unit" ? { target: { unit } } : null;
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

/**
 * The engine sets the Leading Model on the token and nowhere else: a Psionic Transfer always, a
 * Deep Tunnel while the Followers are left to it (`setAtTokenAs`, `setNearToken`).
 */
function heldAtToken(view: GameView, ability: AbilityId, unit: number | null): boolean {
  if (ability === "psionic_transfer") return true;
  const models = view.units.find((other) => other.id === unit)?.models.length ?? 0;
  return ability === "deep_tunnel" && models > 1;
}

/** An input names where Models are set, or a Unit in Reserves and where it arrives. */
export function inputOpening(asked: DecisionAbilityInput, view: GameView): Opening {
  const { owner, ability, indicator } = asked;
  const unit = "unit" in owner ? owner.unit : null;
  const opening = { mode: "input" as const, unit, owner, ability };
  if (indicator != null) return { ...opening, target_kind: "unit", takes_path: true, indicator };
  return { ...opening, takes_path: !heldAtToken(view, ability, unit) };
}

/** Decline, and the Reactions that may answer; choosing one aims it. */
export function reactionRow(
  options: Pick<AbilityPickOptions, "view" | "engine" | "content">,
  { player, trigger }: DecisionReactionWindow,
  staged: Staged | null,
  open: (opening: Opening) => void,
  decline: () => void,
  skip: (owner: AbilityOwner, ability: AbilityId) => boolean = () => false,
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
    return {
      label: `${text?.name ?? ability} (${from})`,
      selected: staged?.kind === "react" && staged.ability === ability,
      choose: () => {
        const target_kind = aimOf(listed.target_kind);
        open({ mode: "react", unit, owner, ability, listed, target_kind });
      },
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
