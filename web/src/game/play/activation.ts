// An Activation being picked: the selected Unit, its Action and what the Action needs.
import { createEffect, createMemo, createSignal } from "solid-js";
import { type Answer, answerOf } from "../../engine/answer";
import type { ActionKind, DecisionChargeMove, Point, Unit } from "../../gen/engine";
import { byId } from "../../data/ids";
import { selectableUnits } from "../board/battlefield";
import type { LeadingModelDrag } from "../board/board-state";
import { createAbilityPick, usableOf } from "./ability-pick";
import { isBuilt, isPath } from "./action-words";
import { type AttackPickOptions, createAttackPick } from "./attack-pick";
import type { Declared } from "./charge-memory";
import { createChargePick } from "./charge-pick";
import { createEntryPick, type EntryPickOptions } from "./entry-pick";
import { createMissionPick } from "./mission-pick";
import { createPathPick, type PathPickOptions, type PathStaged } from "./path-pick";
import { onGhost } from "./path-shape";
import type { Staged } from "./staged";

export interface ActivationOptions extends PathPickOptions, EntryPickOptions, AttackPickOptions {
  seat: () => number | null;
  /** An Action is asked of you. */
  asked: () => boolean;
  /** A move is owed, so no other Unit may be picked up. */
  locked: () => boolean;
  /** Another Unit is being selected. */
  leave: () => void;
}

export function createActivation(options: ActivationOptions) {
  const [action, setAction] = createSignal<ActionKind | null>(null, { ownedWrite: true });
  const picks = createPicks(options);
  const { legalOf, legal, actions } = createActionList(options);

  const drop = () => {
    picks.drop();
    setAction(null);
  };
  const choose = (unit: number, kind: ActionKind, leader = 0) => {
    if (!isBuilt(kind)) return;
    // Run after a drag keeps where the Move was going.
    if (isPath(kind) && picks.rekind(unit, kind)) return void setAction(kind);
    drop();
    setAction(kind);
    if (kind === "ability") {
      options.stage(null);
      return picks.ability.list(unit, usableOf(options, unit));
    }
    if (kind === "hold") return options.stage({ kind, unit });
    options.stage(null);
    picks.start(unit, kind, leader);
  };
  const select = (unit: number | null) => {
    if (options.locked()) return;
    options.leave();
    options.board.select(unit);
    drop();
    const [only, ...others] = actionsIn(legalOf(unit));
    if (unit !== null && only !== undefined && others.length === 0) choose(unit, only);
  };
  const movers = createMemo(() => moversOf(options, legalOf));
  // The own Units with a legal Action now.
  const able = createMemo(() => ableOf(options, legalOf), { equals: sameIds });
  // A press on a Unit that can move, dragged: it is picked, its move armed, its end staged.
  const grab = (unit: number, kind: "move" | "disengage", leader: number) => {
    if (options.board.selected() !== unit) select(unit);
    choose(unit, kind, leader);
  };
  showOnBoard(picks, options.board);

  return {
    ...picks.used,
    able,
    draggable: (unit: Unit) => picks.used.draggable(unit) || movers().has(unit.id),
    drag(drag: LeadingModelDrag) {
      const unit = byId(options.view().units, drag.unit);
      const kind = movers().get(drag.unit);
      const owned = unit !== undefined && picks.used.draggable(unit);
      if (drag.phase === "move" && !owned && kind !== undefined) {
        grab(drag.unit, kind, drag.leading_model);
      }
      picks.used.drag(drag);
    },
    action,
    actions,
    drop,
    select,
    /** Why the engine could not list the Actions. */
    failure: () => {
      const answer = legal();
      return answer.kind === "failed" ? answer.message : null;
    },
    chooseAction(kind: ActionKind) {
      const unit = options.board.selected();
      if (unit !== null && actions().includes(kind)) choose(unit, kind);
    },
    /** The move a Charge owes, picked up where the declaration left it. */
    resumeCharge({ unit, distance }: DecisionChargeMove, declared: Declared) {
      options.board.select(unit);
      picks.startCharge(unit, distance, declared);
    },
    /** Selects the next own Unit that can act, by id; with none, the next own Unit. */
    cycle(step: 1 | -1) {
      const next = nextUnit(options, (unit) => actionsIn(legalOf(unit)).length > 0, step);
      if (next !== null) select(next);
    },
  };
}

/** What the picks mark and cover, drawn on the board. */
function showOnBoard(picks: ReturnType<typeof createPicks>, board: ActivationOptions["board"]) {
  createEffect(
    () => picks.used.blast(),
    (blast) => board.setBlast(blast),
    { defer: true },
  );
  createEffect(
    () => picks.marked(),
    (marked) => board.setMarked(marked),
    { defer: true },
  );
}

/** The ids of the own Units that may be told to do something; none unless an Action is asked. */
function ableOf(
  options: ActivationOptions,
  legalOf: (unit: number | null) => Answer<ActionKind[]>,
): number[] {
  const seat = options.seat();
  if (!options.asked() || seat === null) return [];
  return selectableUnits(options.view().units)
    .filter((unit) => unit.owner === seat && actionsIn(legalOf(unit.id)).length > 0)
    .map((unit) => unit.id);
}

const sameIds = (a: number[], b: number[]) =>
  a.length === b.length && a.every((id, i) => id === b[i]);

/** The own Units a drag may take hold of, with the Action the drag arms. */
function moversOf(
  options: ActivationOptions,
  legalOf: (unit: number | null) => Answer<ActionKind[]>,
): Map<number, "move" | "disengage"> {
  const movers = new Map<number, "move" | "disengage">();
  const seat = options.seat();
  if (!options.asked() || options.locked() || seat === null) return movers;
  for (const unit of selectableUnits(options.view().units)) {
    if (unit.owner !== seat) continue;
    const found = actionsIn(legalOf(unit.id));
    if (found.includes("move")) movers.set(unit.id, "move");
    else if (found.includes("disengage")) movers.set(unit.id, "disengage");
  }
  return movers;
}

/** What the selected Unit may be told to do. */
function createActionList(options: ActivationOptions) {
  const legalOf = (unit: number | null): Answer<ActionKind[]> => {
    const engine = options.engine();
    if (engine === null || unit === null || !options.asked()) return { kind: "waiting" };
    return answerOf(engine.legalActions(options.view(), unit));
  };
  const legal = createMemo(() => legalOf(options.board.selected()));
  // The engine lists abilities apart from the Actions.
  const usable = createMemo(() => {
    const unit = options.board.selected();
    return unit === null || !options.asked() ? [] : usableOf(options, unit);
  });
  const actions = (): ActionKind[] => {
    const found = actionsIn(legal()).filter((kind) => kind !== "ability");
    return usable().length > 0 ? [...found, "ability"] : found;
  };
  return { legalOf, legal, actions };
}

function nextUnit(
  options: ActivationOptions,
  acts: (unit: number) => boolean,
  step: 1 | -1,
): number | null {
  const seat = options.seat();
  if (seat === null) return null;
  const own = selectableUnits(options.view().units)
    .filter((unit) => unit.owner === seat)
    .map((unit) => unit.id)
    .sort((a, b) => a - b);
  const able = own.filter(acts);
  return stepped(able.length > 0 ? able : own, options.board.selected(), step);
}

type Picked = Exclude<ActionKind, "ability" | "close_ranks">;

/** The picks an Action can open; one at a time. */
function createPicks(options: ActivationOptions) {
  const path = createPathPick(options);
  const entry = createEntryPick(options);
  const attack = createAttackPick(options);
  const charge = createChargePick(options);
  const mission = createMissionPick(options);
  const ability = createAbilityPick(options);

  return {
    ability,
    startCharge: path.startCharge,
    rekind: path.rekind,
    marked: () => [...attack.marked(), ...charge.marked(), ...ability.marked()],
    start(unit: number, kind: Picked, leader: number) {
      if (isPath(kind)) return path.start(unit, kind, leader);
      if (kind === "deploy") return entry.start(unit);
      if (kind === "charge") return charge.start(unit);
      if (kind === "sabotage" || kind === "gather") return mission.start(unit, kind);
      if (kind === "ranged_attack" || kind === "close_combat_attack") attack.start(unit, kind);
    },
    drop() {
      path.drop();
      entry.drop();
      attack.drop();
      charge.drop();
      mission.drop();
      ability.drop();
    },
    /** What the rest of play asks of whichever pick is open. */
    used: {
      menu: () => attack.menu() ?? charge.menu() ?? mission.menu() ?? ability.menu(),
      draggable: (unit: Unit) =>
        path.draggable(unit) || ability.draggable(unit) || attack.draggable(unit),
      drag(drag: LeadingModelDrag) {
        path.drag(drag);
        ability.drag(drag);
        attack.drag(drag);
      },
      tapTarget: (unit: number, world: Point) =>
        ability.tap(unit, world) || attack.tap(unit, world) || charge.tap(unit, world),
      tapEnd: (world: Point) => ability.tapEnd(world) || path.tapEnd(world) || entry.tapEnd(world),
      turnable: () => path.turnable() || entry.turnable() || ability.turnable(),
      /** Turns what is staged `step` (R-192); false where nothing is turnable. */
      turn: (step: number) => path.turn(step) || entry.turn(step) || ability.turn(step),
      openAbility: ability.open,
      /** The Unit whose path is open, as a signal. */
      pathUnit: path.open,
      formation: path.formation,
      setFormation: path.setFormation,
      resetPlaced: path.reset,
      handed: path.handed,
      /** A tap on the staged path's ghost. */
      onGhost: (staged: Staged, world: Point) =>
        isPathStaged(staged) && onGhost(options.view(), staged, world),
      aimed: ability.shown,
      blast: () => attack.blast() ?? ability.blast(),
      targeted: ability.target,
      preview: (staged: Extract<Staged, { to: Point }>) =>
        staged.kind === "deploy" ? entry.preview(staged) : path.preview(staged),
      /** The Staged Action as sent: a path carries the Models placed by hand. */
      sent: (staged: Staged): Staged =>
        isPathStaged(staged) ? path.withFollowers(staged) : staged,
    },
  };
}

export function isPathStaged(staged: Staged): staged is PathStaged {
  const { kind } = staged;
  return kind === "move" || kind === "run" || kind === "disengage" || kind === "charge_move";
}

function actionsIn(answer: Answer<ActionKind[]>): ActionKind[] {
  return answer.kind === "ok" ? answer.value : [];
}

function stepped(units: number[], selected: number | null, step: 1 | -1): number | null {
  const at = selected === null ? -1 : units.indexOf(selected);
  const first = step === 1 ? 0 : units.length - 1;
  const next = at < 0 ? first : at + step;
  return units[(next + units.length) % units.length] ?? null;
}
