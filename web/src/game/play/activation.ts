// An Activation being picked: the selected Unit, its Action and what the Action needs.
import { createEffect, createMemo, createSignal } from "solid-js";
import { type Answer, answerOf } from "../../engine/answer";
import type { AbilityOption, ActionKind, DecisionChargeMove, Point, Unit } from "../../gen/engine";
import { byId } from "../../data/ids";
import { selectableUnits } from "../board/battlefield";
import type { LeadingModelDrag } from "../board/board-state";
import { modelAt } from "../board/hit";
import {
  type AbilitySource,
  type AbilityPickOptions,
  createAbilityPick,
  sourceOf,
  sourcesOf,
  useOpening,
  usableOf,
} from "./ability-pick";
import { isPath } from "./action-words";
import { type AttackPickOptions, createAttackPick } from "./attack-pick";
import type { Declared } from "./charge-memory";
import { createChargePick } from "./charge-pick";
import { createEntryPick, type EntryPickOptions } from "./entry-pick";
import { createMissionPick } from "./mission-pick";
import { createPathPick, type PathPickOptions, type PathStaged } from "./path-pick";
import type { Staged } from "./staged";

export interface ActivationOptions
  extends PathPickOptions,
    EntryPickOptions,
    AttackPickOptions,
    Pick<AbilityPickOptions, "covered"> {
  seat: () => number | null;
  /** An Action is asked of you. */
  asked: () => boolean;
  /** A move is owed, so no other Unit may be picked up. */
  locked: () => boolean;
  /** Another Unit is being selected. */
  leave: () => void;
  /** The player picked this Unit. */
  onSelect?: (unit: number) => void;
}

export function createActivation(options: ActivationOptions) {
  const [action, setAction] = createSignal<ActionKind | null>(null, { ownedWrite: true });
  const picks = createPicks(options);
  const { legalOf, legal, actions, sources, abilityCards } = createActionList(options);
  const abilities = createAbilityList(options, picks);

  const drop = () => {
    picks.drop();
    setAction(null);
    abilities.forget();
  };
  const choose = (
    unit: number,
    kind: ActionKind,
    leader = 0,
    from: AbilitySource | null = null,
    card: number | null = null,
  ) => {
    // Run after a drag keeps where the Move was going.
    if (isPath(kind) && picks.rekind(unit, kind)) return void setAction(kind);
    drop();
    setAction(kind);
    if (kind === "ability") return abilities.list(unit, from, card);
    if (kind === "hold") return options.stage({ kind, unit });
    options.stage(null);
    picks.start(unit, kind, leader);
  };
  const select = (unit: number | null) => {
    if (options.locked()) return;
    options.leave();
    options.board.select(unit);
    if (unit !== null) options.onSelect?.(unit);
    drop();
    const [only, ...others] = actionsIn(legalOf(unit));
    if (unit !== null && only !== undefined && others.length === 0) choose(unit, only);
  };
  // The own Units with a legal Action now.
  const able = createMemo(() => ableOf(options, legalOf), { equals: sameIds });
  const dragging = createDragging(options, { picks, legalOf, select, choose });
  showOnBoard(picks, options.board);

  return {
    ...picks.used,
    able,
    ...dragging,
    action,
    actions,
    /** Where the selected Unit's usable abilities come from, and the source armed. */
    abilitySources: sources,
    abilitySource: abilities.source,
    abilityCard: abilities.card,
    abilityCards,
    drop,
    select,
    /** Why the engine could not list the Actions. */
    failure: () => failureOf(legal()),
    /** `from`: which abilities Ability lists; by default the source and card already armed. */
    chooseAction(
      kind: ActionKind,
      from: AbilitySource | null = abilities.source(),
      card: number | null = abilities.card(),
    ) {
      const unit = options.board.selected();
      if (unit !== null && actions().includes(kind)) choose(unit, kind, 0, from, card);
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

const failureOf = (answer: Answer<ActionKind[]>) =>
  answer.kind === "failed" ? answer.message : null;

/** The armed Ability Action's list: the Unit's own abilities, or the cards'. */
function createAbilityList(options: ActivationOptions, picks: ReturnType<typeof createPicks>) {
  const [source, setSource] = createSignal<AbilitySource | null>(null, { ownedWrite: true });
  const [card, setCard] = createSignal<number | null>(null, { ownedWrite: true });
  return {
    source,
    card,
    forget() {
      setSource(null);
      setCard(null);
    },
    /** `card`: only the abilities of that held card; with just one, it opens straight away. */
    list(unit: number, from: AbilitySource | null, held: number | null = null) {
      const usable = usableOf(options, unit);
      const picked = from ?? sourcesOf(usable)[0] ?? null;
      const found = usable.filter(
        (each) => sourceOf(each) === picked && (held === null || heldCardOf(each) === held),
      );
      setSource(picked);
      setCard(held);
      options.stage(null);
      const [only, ...others] = found;
      if (held !== null && only !== undefined && others.length === 0) {
        return picks.ability.open(useOpening(unit, only));
      }
      picks.ability.list(unit, found);
    },
  };
}

interface Dragging {
  picks: ReturnType<typeof createPicks>;
  legalOf: (unit: number | null) => Answer<ActionKind[]>;
  select: (unit: number) => void;
  choose: (unit: number, kind: ActionKind, leader: number) => void;
}

/** What a drag may take hold of, and what it then does. */
function createDragging(options: ActivationOptions, { picks, legalOf, select, choose }: Dragging) {
  const movers = createMemo(() => moversOf(options, legalOf));
  // A press on a Unit that can move, dragged: it is picked, its move armed, its end staged.
  const grab = (unit: number, kind: "move" | "disengage", leader: number) => {
    if (options.board.selected() !== unit) select(unit);
    choose(unit, kind, leader);
  };
  return {
    draggable: (unit: Unit) => picks.used.draggable(unit) || movers().has(unit.id),
    drag(drag: LeadingModelDrag) {
      const unit = byId(options.view().units, drag.unit);
      const kind = movers().get(drag.unit);
      const owned = unit !== undefined && picks.used.draggable(unit);
      if (drag.phase !== "cancel" && !owned && kind !== undefined) {
        grab(drag.unit, kind, drag.leading_model);
      }
      picks.used.drag(drag);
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
  const sources = () => sourcesOf(usable());
  const abilityCards = () => usable().flatMap((each) => heldCardOf(each) ?? []);
  return { legalOf, legal, actions, sources, abilityCards };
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

type Picked = Exclude<ActionKind, "ability">;

/** The path and attack picks: a Close Ranks opens both, the path's end going to the attack. */
function createPathAndAttack(options: ActivationOptions) {
  const attack = createAttackPick(options);
  let ranks = false;
  const path = createPathPick({
    ...options,
    stage: (staged) =>
      ranks
        ? attack.closeRanks(staged?.kind === "close_ranks" ? staged : null)
        : options.stage(staged),
  });
  return {
    path,
    attack,
    closeRanks(unit: number, leader: number) {
      ranks = true;
      attack.start(unit, "close_combat_attack", true);
      path.start(unit, "close_ranks", leader);
    },
    dropBoth() {
      ranks = false;
      path.drop();
      attack.drop();
    },
  };
}

/** The picks an Action can open; one at a time. */
function createPicks(options: ActivationOptions) {
  const { path, attack, closeRanks, dropBoth } = createPathAndAttack(options);
  const entry = createEntryPick(options);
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
      if (kind === "close_ranks") return closeRanks(unit, leader);
      if (kind === "deploy") return entry.start(unit);
      if (kind === "charge") return charge.start(unit);
      if (kind === "sabotage" || kind === "gather") return mission.start(unit, kind);
      if (kind === "ranged_attack" || kind === "close_combat_attack") attack.start(unit, kind);
    },
    drop() {
      dropBoth();
      entry.drop();
      charge.drop();
      mission.drop();
      ability.drop();
    },
    /** What the rest of play asks of whichever pick is open. */
    used: {
      badges: () => [...attack.badges(), ...charge.badges()],
      menu: () =>
        attack.menu() ?? charge.menu() ?? mission.menu() ?? entry.menu() ?? ability.menu(),
      draggable: (unit: Unit) =>
        path.draggable(unit) ||
        entry.draggable(unit) ||
        ability.draggable(unit) ||
        attack.draggable(unit),
      drag(drag: LeadingModelDrag) {
        path.drag(drag);
        entry.drag(drag);
        ability.drag(drag);
        attack.drag(drag);
      },
      tapTarget: (unit: number, world: Point) =>
        ability.tap(unit, world) || attack.tap(unit, world) || charge.tap(unit, world),
      tapEnd: (world: Point) => ability.tapEnd(world) || path.tapEnd(world) || entry.tapEnd(world),
      turnable: () => path.turnable() || entry.turnable() || ability.turnable(),
      /** Turns what is staged `step` (R-192); false where nothing is turnable. */
      turn: (step: number) => path.turn(step) || entry.turn(step) || ability.turn(step),
      /** A check that sets a wall, not sends; true where it did. */
      step: ability.step,
      stepping: ability.stepping,
      openAbility: ability.open,
      /** The Unit whose path is open, as a signal. */
      pathUnit: path.open,
      formation: path.formation,
      setFormation: path.setFormation,
      resetPlaced: path.reset,
      handed: path.handed,
      committed: path.committed,
      ...ownTaps(options, path, entry),
      blast: () => attack.blast() ?? ability.blast(),
      ...coherencyOf(path, entry, ability),
      ...abilityAsked(ability),
      preview: (staged: Extract<Staged, { to: Point }>) =>
        staged.kind === "deploy" ? entry.preview(staged) : path.preview(staged),
      /** The Staged Action as sent: a path carries the Models placed by hand. */
      sent: (staged: Staged, remove = false): Staged => {
        if (staged.kind === "deploy") return entry.withFollowers(staged);
        return isPathStaged(staged)
          ? path.withFollowers(staged, remove)
          : ability.withFollowers(staged);
      },
    },
  };
}

/** What a tap on the Unit whose path or Deploy is open means. */
function ownTaps(
  options: ActivationOptions,
  path: ReturnType<typeof createPathPick>,
  entry: ReturnType<typeof createEntryPick>,
) {
  const owns = (unit: number) => path.owns(unit) || entry.owns(unit);
  return {
    /**
     * With the Leading Model down, a tap in another Unit's slop, off its Base, is still the
     * move's: only a tap on the Base leaves it.
     */
    slipped: (unit: number, world: Point) =>
      (path.committed() || entry.committed()) &&
      !owns(unit) &&
      modelAt(options.view().units, world, 0)?.unit !== unit,
    /** A tap on the selected Unit backs out, unless the open path has a use for it. */
    backsOut: (unit: number, world: Point) => !owns(unit) || path.onLeader(world),
    /** A tap on a Model of the Unit whose path or Deploy is open is theirs. */
    tapOwn: (unit: number, world: Point) =>
      (path.owns(unit) && path.tapEnd(world)) || (entry.owns(unit) && entry.tapEnd(world)),
  };
}

/** Auto coherency, for whichever of a path, a Deploy or an ability has its Leading Model down. */
function coherencyOf(
  path: ReturnType<typeof createPathPick>,
  entry: ReturnType<typeof createEntryPick>,
  ability: ReturnType<typeof createAbilityPick>,
) {
  return {
    autoCoherency: () => path.autoCoherency() || entry.autoCoherency() || ability.autoCoherency(),
    cohering: () => path.committed() || entry.committed() || ability.committed(),
  };
}

/** What the rest of play asks of the ability being aimed. */
function abilityAsked(ability: ReturnType<typeof createAbilityPick>) {
  return {
    aimed: ability.shown,
    reacting: ability.reacting,
    targeted: ability.target,
    paying: ability.paying,
    pay: ability.pay,
    settled: ability.settled,
    namedTarget: ability.named,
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

const heldCardOf = ({ owner }: AbilityOption) => ("card" in owner ? owner.card : null);
