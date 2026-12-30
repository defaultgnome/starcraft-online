// The play controller: what is staged under the decision on top, and the one Command in flight.
import { createEffect, createMemo, createSignal, flush } from "solid-js";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type {
  ActionKind,
  Command,
  Decision,
  DecisionDisplacement,
  Event,
  GameView,
  LeaderPath,
  Point,
  ServerMessageRejectReason,
} from "../../gen/engine";
import { byId } from "../../data/ids";
import { toast } from "../../ui/toast";
import { type AbilitySource, inputOpening, reactionRow } from "./ability-pick";
import type { BoardModel, Readout } from "../board/board-state";
import { baseOfCircle, baseReach } from "../board/base-shape";
import { tools } from "../tools";
import { ability_problem_words, handRefusal, problem_words, isPath } from "./action-words";
import { createActivation, isPathStaged } from "./activation";
import { casualtiesStaged, casualtyMenu, casualtyTapped } from "./casualties";
import { nearestModel } from "./attack-pick";
import { createChargeMemory, type Declared } from "./charge-memory";
import { createDeclinedMemory, type Declined } from "./declined-reactions";
import { asksAction, deciderOf, passLabel, topDecision } from "./decision";
import type { Menu, MenuEntry } from "./menu";
import type { Preview } from "./path-pick";
import { onMap } from "./path-shape";
import { previewedCard } from "./prompt";
import { unitName } from "../unit-name";
import { commandOf, defaultStaged, isDefault, type Staged } from "./staged";

/** World units: the widest Coherency a Unit has (Squadron), for the ring to clear. */
const coherency_clear_world = 400;

export interface PlayOptions {
  view: () => GameView;
  /** `null`: a spectator, with nothing to stage. */
  seat: () => number | null;
  engine: () => Engine | null;
  content: () => ContentData;
  /** Feed live, and no result. */
  open: () => boolean;
  /** The game has ended: nothing is yours, as for a spectator, and what was staged goes. */
  over?: () => boolean;
  /** The command's `client_id`, or `null` when nothing went. */
  send: (command: Command) => number | null;
  board: BoardModel;
  /** The player picked this Unit, their own or not. */
  onSelect?: (unit: number) => void;
  /** Said when `send` sends nothing. Default: that there is no connection. */
  unsent?: string;
}

/** C7: what the player is asked to accept before Models are removed. */
export interface Warning {
  unit: string;
  count: number;
  /** The Models go because a Disengage fails (R-063), not for Coherency. */
  failed: boolean;
  /** A move the player may send anyway, losing them, or mend with Auto coherency (#79). */
  choice: boolean;
}

/** What a click can arm and then fire: the Pass, an option, an Action, a pick's entry. */
export type FireTarget =
  | { kind: "pass" }
  | { kind: "option"; option: number }
  | { kind: "action"; action: ActionKind }
  | { kind: "ability"; source: AbilitySource; card?: number }
  | { kind: "entry"; entry: MenuEntry };

export type Play = ReturnType<typeof createPlay>;

export function createPlay(given: PlayOptions) {
  const options = seatedUntilOver(given);
  const decision = createMemo(() => topDecision(options.view()));
  const yours = () => isYours(decision(), options.seat());
  const { staged, setStaged, warning, setWarning, stage, leave } = createStaging(yours);
  const memory = createChargeMemory();
  const yoursAnd = yoursWhen(decision, yours);
  const activation = createActivation({
    ...options,
    locked: yoursAnd(owesMove),
    asked: yoursAnd(asksAction),
    stage,
    leave,
    // Only ever called once the controls below are made: it takes a tap on a card or a chip.
    covered: () => controls.covered(),
  });
  const casualty = createBoardMarks(options, { decision, yours, staged, stage, activation });
  const reactions = createDeclinedMemory();
  const sender = createSender(reactions.remembering(options, staged), memory.declare, (remove) => {
    const top = decision();
    const picked = staged();
    if (top === null || picked === null || !yours()) return null;
    return commandOf(activation.sent(picked, remove), top);
  });
  // `preview`: a memo, as each read of a staged Deploy's preview would ask the engine again.
  const preview = createMemo(
    (): Preview => previewOf(staged(), activation, options.board, sender.command() !== null),
  );
  const confirmable = () => preview().ready && !sender.pending() && options.open();
  const restaging = createRestaging(options, { activation, sender, memory, setStaged, setWarning });
  const asked = { staged, warning, preview, confirmable, sender, setWarning };
  const confirmation = createConfirmation(options, { ...asked, activation });
  const pass = createPass(decision, () => warning() === null, activation, stage);
  const asking = { activation, staged, pass, casualty, declined: reactions.declined };
  const menu = createMenu(options, decision, yours, asking);
  // After `createRestaging`, whose effect lands the Command in flight.
  createAutos(options, decision, yours, sender, reactions.declined);
  const firing = createFiring({
    decision,
    yours,
    staged,
    stage,
    pass,
    activation,
    board: options.board,
    ...restaging,
    confirmable,
    pending: sender.pending,
    confirm: confirmation.confirm,
  });
  const controls = createAbilityControls({ yours, activation, confirmable, sender, confirmation });
  return {
    decision,
    yours,
    ...pathControlsOf(options, activation, { yours, staged, preview }),
    hover: createDraftPreview(options, decision, staged, yours),
    staged,
    stage,
    preview,
    confirmable,
    pending: sender.pending,
    ...actionControlsOf(options.board, activation),
    ...controls,
    warning,
    ...createTurning({ decision, yours, staged, activation, sender }),
    ...confirmation,
    ...firing,
    tap: casualtyOr(options, casualty, displacingOr(options, yoursAnd, stage, firing.tap)),
    pass,
    menu,
    received: receiverOf(memory, sender),
    rejected: sender.rejected,
  };
}

function seatedUntilOver(options: PlayOptions): PlayOptions {
  // A memo: a `room` message that changes nothing must not restage.
  const over = createMemo(() => options.over?.() ?? false);
  return { ...options, over, seat: () => (over() ? null : options.seat()) };
}

type YoursAnd = (test: (top: Decision) => boolean) => () => boolean;

/** A test of the decision on top, true only while it is yours. */
function yoursWhen(decision: () => Decision | null, yours: () => boolean): YoursAnd {
  return (test) => () => {
    const top = decision();
    return top !== null && yours() && test(top);
  };
}

/** A move is owed: no other Unit may be picked up. */
function owesMove(top: Decision): boolean {
  return "charge_move" in top || "ability_input" in top || "displacement" in top;
}

interface BoardMarks {
  decision: () => Decision | null;
  yours: () => boolean;
  staged: () => Staged | null;
  stage: (staged: Staged | null) => void;
  activation: Activation;
}

/**
 * Own Units that may activate glow. Shows the Models that may be removed and those picked, and
 * returns what picks or unpicks one while that is yours to say.
 */
function createBoardMarks(
  options: PlayOptions,
  { decision, yours, staged, stage, activation }: BoardMarks,
) {
  glowAble(options.board, decision, yours, activation);
  createEffect(
    () => {
      const top = decision();
      const picked = staged();
      if (top === null || !yours() || !("casualties" in top)) return null;
      if (picked?.kind !== "remove_casualties") return null;
      return { unit: top.casualties.unit, legal: picked.next ?? [], picked: picked.models };
    },
    (shown) => options.board.setCasualties(shown),
  );
  return (model: number) => {
    const top = topDecision(options.view());
    if (top === null || !("casualties" in top) || !yours()) return;
    const next = casualtyTapped(options, top.casualties, staged(), model);
    if (next !== null) stage(next);
  };
}

/** The defender's tap on the Unit losing Models picks the one nearest it; else it is `tap`'s. */
function casualtyOr(
  options: PlayOptions,
  pick: (model: number) => void,
  tap: (unit: number | null, world: Point) => void,
) {
  return (unit: number | null, world: Point) => {
    const top = topDecision(options.view());
    const defending = top !== null && "casualties" in top && isYours(top, options.seat());
    if (defending && unit === top.casualties.unit) {
      const model = nearestModel(options.view(), unit, world);
      if (model !== null) return pick(model);
    }
    tap(unit, world);
  };
}

/** A tap aims the pushed-aside thing while a Displacement is asked; else it is `tap`'s. */
function displacingOr(
  options: PlayOptions,
  yoursAnd: YoursAnd,
  stage: (staged: Staged | null) => void,
  tap: (unit: number | null, world: Point) => void,
) {
  const displacing = yoursAnd((top) => "displacement" in top);
  return (unit: number | null, world: Point) => {
    const top = topDecision(options.view());
    if (top !== null && "displacement" in top && displacing()) {
      return aimSpot(options, stage, top.displacement, world);
    }
    tap(unit, world);
  };
}

interface Turning {
  decision: () => Decision | null;
  yours: () => boolean;
  staged: () => Staged | null;
  activation: Activation;
  sender: Sender;
}

/** The turn controls (R-192): only while staging an Action with a Model that is not round. */
function createTurning({ decision, yours, staged, activation, sender }: Turning) {
  return {
    turnable: () => {
      // Read so that it follows what is staged, where the picks say they changed.
      staged();
      decision();
      return yours() && activation.turnable();
    },
    /** A check now sets a wall rather than sends. */
    stepping: () => yours() && activation.stepping(),
    /** Turns it `step` of 64. */
    turn(step: number) {
      if (yours() && !sender.pending()) activation.turn(step);
    },
  };
}

/** Own Units pulse only while a Unit is to be picked, not while one is mid-turn. */
function glowAble(
  board: BoardModel,
  decision: () => Decision | null,
  yours: () => boolean,
  activation: Activation,
) {
  createEffect(
    (): number[] => {
      const top = decision();
      return top !== null && yours() && "activation" in top ? activation.able() : [];
    },
    (ids) => board.setAble(ids),
  );
}

/** The selected Unit's Actions, arming one, and picking or dragging a Unit. */
function actionControlsOf(board: BoardModel, activation: Activation) {
  const { action, actions, abilitySource, abilitySources, badges, chooseAction, cycle } =
    activation;
  const { draggable, drag, abilityCards } = activation;
  const select = selectFrom(board, activation);
  const armed = { action, actions, abilitySource, abilitySources, badges, chooseAction, cycle };
  return { ...armed, select, draggable, drag, usableCards: abilityCards };
}

/** The readout beside the ghost of a staged move, and the Formation control. */
function pathControlsOf(
  options: PlayOptions,
  activation: Activation,
  {
    yours,
    staged,
    preview,
  }: { yours: () => boolean; staged: () => Staged | null; preview: () => Preview },
) {
  const readout = createMemo(() =>
    readoutOf(staged(), preview(), activation.action() === "close_ranks"),
  );
  createEffect(readout, (next) => options.board.setReadout(next));
  return {
    readout,
    formation: activation.formation,
    setFormation: activation.setFormation,
    resetPlaced: activation.resetPlaced,
    autoCoherency: () => void activation.autoCoherency(),
    /** The Leading Model is down, so Auto coherency has something to do. */
    cohering: () => staged() !== null && activation.cohering(),
    endGhost: () => endGhostOf(options.board, staged()),
    /** The control shows: a path is open for a Unit of more than one Model. */
    formationShown: () => {
      const unit = activation.pathUnit();
      const models = unit === null ? 0 : (byId(options.view().units, unit)?.models.length ?? 0);
      return yours() && models > 1;
    },
    /** Some Model was put down by hand (Keep shape's own placements do not count). */
    hasPlaced: () => activation.handed() > 0,
  };
}

/** A Leading Model is down under an armed Action: Esc is X. */
function ghostedOf(board: BoardModel, staged: Staged | null, activation: Activation): boolean {
  const asked = activation.action() !== null || staged?.kind === "ability_input";
  return endGhostOf(board, staged) !== null && asked;
}

/** Where a staged move ends, for the ring to go round, clear of where the others may go. */
function endGhostOf(board: BoardModel, staged: Staged | null) {
  const path = staged === null ? null : pathOfStaged(board, staged);
  if (path === null) return null;
  // A Unit coming in from Reserves has its Models on the board's stand-in.
  const models = board.unitOf(path.unit)?.models ?? [];
  const base = models[path.leader]?.base;
  if (base === undefined) return null;
  const clear = models.length > 1 ? coherency_clear_world : 0;
  return { at: path.to, base, clear };
}

/** Who goes where: a staged path's own, or the one a staged ability moves. */
function pathOfStaged(
  board: BoardModel,
  staged: Staged,
): { unit: number; leader: number; to: Point } | null {
  if (isPathStaged(staged) || staged.kind === "deploy") return staged;
  if (staged.kind !== "use_ability" && staged.kind !== "ability_input") return null;
  if (staged.path === null) return null;
  // The Unit the stage holds is the one that moves or arrives: the board's draft names it.
  const unit = board.draft()?.unit ?? (staged.kind === "use_ability" ? staged.unit : null);
  return unit === null ? null : { unit, leader: staged.path.leader, to: staged.path.to };
}

/** What is drawn beside the ghost of a staged path: its words, red when it is refused. */
function readoutOf(staged: Staged | null, preview: Preview, ranks: boolean): Readout | null {
  const path = ranks || (staged !== null && isPathStaged(staged));
  if (!path || preview.lines.length === 0) return null;
  return { lines: preview.lines, bad: preview.bad === true };
}

/** The staged attack's target tapped again: a second click sends, as on a petal. */
function resent(picked: Staged | null, unit: number | null, send: () => void): boolean {
  if (unit === null || picked === null) return false;
  if (picked.kind !== "ranged_attack" && picked.kind !== "close_combat_attack") return false;
  if (picked.target !== unit) return false;
  send();
  return true;
}

/** A Unit picked off the board, as from a side panel. */
function selectFrom(board: BoardModel, activation: Activation) {
  return (unit: number) => {
    if (activation.targeted(unit)) return;
    if (unit !== board.selected()) activation.select(unit);
  };
}

function receiverOf(memory: ReturnType<typeof createChargeMemory>, sender: Sender) {
  return (events: Event[], ack: number | null) => {
    // Before the new view lands, so the Charge move it asks for knows its targets.
    memory.heard(events);
    sender.received(ack);
  };
}

interface Firing {
  decision: () => Decision | null;
  yours: () => boolean;
  staged: () => Staged | null;
  stage: (staged: Staged | null) => void;
  pass: () => void;
  activation: Activation;
  board: BoardModel;
  restage: (top: Decision | null) => void;
  /** What `restage` stages under `top`. */
  opening: (top: Decision | null) => Staged | null;
  confirmable: () => boolean;
  pending: () => boolean;
  confirm: () => void;
}

/** The Staged kind an option click stages under `top`. */
function optionKindOf(top: Decision | null) {
  return top !== null && "draft_pick" in top ? "draft_pick" : "choose";
}

/** The staged target tapped again: a second click sends, as on a petal. */
function tappedAgain(
  activation: Activation,
  picked: Staged | null,
  unit: number | null,
  send: () => void,
) {
  if (unit === null || !activation.namedTarget(unit)) return resent(picked, unit, send);
  // Named already: the tap takes nothing back, and sends only once all is paid.
  if (activation.settled()) send();
  return true;
}

/** Arm then fire: a first click stages, a second on the same thing sends; Esc steps back. */
function createFiring(parts: Firing) {
  const { decision, yours, staged, activation, board, restage, confirmable } = parts;
  const ghosted = () => ghostedOf(board, staged(), activation);
  const cancellable = () => cancellableOf(parts, ghosted());
  const optionKind = () => optionKindOf(decision());
  const armed = (target: FireTarget): boolean => {
    const picked = staged();
    switch (target.kind) {
      case "pass":
        return passArmed(decision(), picked);
      case "option":
        return (
          picked?.kind === optionKind() && "option" in picked && picked.option === target.option
        );
      case "action":
        return activation.action() === target.action;
      case "ability":
        return (
          activation.action() === "ability" &&
          activation.abilitySource() === target.source &&
          activation.abilityCard() === (target.card ?? null)
        );
      case "entry":
        return target.entry.selected && target.entry.fires !== false;
    }
  };
  const arm = (target: FireTarget) => {
    switch (target.kind) {
      case "pass":
        return parts.pass();
      case "option":
        return parts.stage({ kind: optionKind(), option: target.option });
      case "action":
        return activation.chooseAction(target.action);
      case "ability":
        return activation.chooseAction("ability", target.source, target.card ?? null);
      case "entry":
        return target.entry.choose();
    }
  };
  const blocked = (target: FireTarget) => target.kind === "entry" && !!target.entry.blocked;
  const fire = (target: FireTarget) => {
    if (!yours() || parts.pending()) return;
    if (!armed(target)) return arm(target);
    if (confirmable() && !blocked(target)) parts.confirm();
  };
  const send = () => confirmable() && parts.confirm();
  const again = (unit: number | null) => tappedAgain(activation, staged(), unit, send);
  return {
    armed,
    /** A tap on the board; the staged target again sends it. */
    tap(unit: number | null, world: Point) {
      if (!again(unit)) {
        tapOn(board, activation, unit, world, () => parts.pending() || restage(decision()));
      }
    },
    /** Armed and sendable: a second click sends. */
    ready: (target: FireTarget) => armed(target) && !blocked(target) && confirmable(),
    fire,
    cancellable,
    cancelStaged: () => yours() && !parts.pending() && restage(decision()),
    /** Esc: unstage, else disarm the Action, else deselect the Unit. */
    back() {
      if (parts.pending()) return;
      const top = decision();
      const picked = staged();
      if (yours() && picked !== null && !isDefault(picked, parts.opening(top))) {
        if (ghosted()) return restage(top);
        const action = activation.action();
        // The same Action again, with a fresh pick.
        if (action !== null && action !== "hold" && picked.kind !== "pass") {
          return activation.chooseAction(action);
        }
        return restage(top);
      }
      if (activation.action() !== null) return restage(top);
      if (board.selected() !== null) activation.select(null);
    },
  };
}

/** In a Unit Turn, End activation with nothing chosen armed Hold: a second End sends it. */
function passArmed(top: Decision | null, picked: Staged | null): boolean {
  const holding = top !== null && "unit_turn" in top && picked?.kind === "hold";
  return picked?.kind === "pass" || holding;
}

/** X: any Action armed in your Unit Turn, or a pick that is not the decision's default. */
function cancellableOf(parts: Firing, ghosted: boolean): boolean {
  const top = parts.decision();
  if (!parts.yours() || top === null) return false;
  if (ghosted) return true;
  const picked = parts.staged();
  if (picked !== null && !isDefault(picked, parts.opening(top))) return true;
  return "unit_turn" in top && parts.activation.action() !== null;
}

interface Paying {
  yours: () => boolean;
  activation: Activation;
  confirmable: () => boolean;
  sender: Sender;
  confirmation: { confirm: () => void };
}

/**
 * The ability being aimed, and its pay step: cards locked in from the Cards tab, and enough of
 * them sends it.
 */
function createAbilityControls({ yours, activation, confirmable, sender, confirmation }: Paying) {
  return {
    ability: activation.aimed,
    paying: () => activation.paying(),
    /** Locks the card at `index` in, or takes it out again. */
    pay(index: number) {
      if (yours() && !sender.pending()) activation.pay(index);
    },
    /** Sends the ability where what was just added pays for it. */
    covered() {
      // The staged use and its preview are read below.
      flush();
      if (yours() && activation.settled() && confirmable()) confirmation.confirm();
    },
  };
}

/** Stages declining what is asked, dropping whatever was being picked. */
function createPass(
  decision: () => Decision | null,
  free: () => boolean,
  activation: Activation,
  stage: (staged: Staged | null) => void,
) {
  return () => {
    const top = decision();
    if (top === null || !free() || passLabel(top) === null) return;
    // End activation with no Action chosen holds.
    if (
      "unit_turn" in top &&
      activation.action() === null &&
      activation.actions().includes("hold")
    ) {
      return activation.chooseAction("hold");
    }
    activation.drop();
    stage({ kind: "pass" });
  };
}

function createMenu(
  options: PlayOptions,
  decision: () => Decision | null,
  yours: () => boolean,
  asking: Omit<Asking, "staged"> & { staged: () => Staged | null },
) {
  return createMemo(() =>
    yours() ? menuOf(options, decision(), { ...asking, staged: asking.staged() }) : null,
  );
}

interface Asking {
  activation: Activation;
  staged: Staged | null;
  pass: () => void;
  casualty: (model: number) => void;
  declined: Declined;
}

/** Shows the hovered or staged draft option's Deployment Card on the board; returns the hover. */
function createDraftPreview(
  options: PlayOptions,
  decision: () => Decision | null,
  staged: () => Staged | null,
  yours: () => boolean,
) {
  // Tied to the decision it was over: removed chips never say the pointer left.
  const [over, setOver] = createSignal<{ top: Decision | null; at: number } | null>(null);
  const hover = (at: number | null) => setOver(at === null ? null : { top: decision(), at });
  createEffect(
    () => {
      const top = decision();
      const picked = staged();
      if (top === null || !yours()) return null;
      const option = picked?.kind === "draft_pick" ? picked.option : null;
      const now = over();
      const at = now !== null && now.top === top ? now.at : null;
      return previewedCard(top, options.content(), at, option);
    },
    (card) => {
      options.board.showDraft(card);
    },
  );
  return hover;
}

/** What the pick or the casualty removal asks beside the board. */
function menuOf(options: PlayOptions, top: Decision | null, asking: Asking): Menu | null {
  const { activation, staged, pass, casualty } = asking;
  if (top === null) return null;
  if ("casualties" in top) {
    return casualtyMenu(options.view(), staged, top.casualties, casualty);
  }
  if (!("reaction_window" in top)) return activation.menu();
  const window = top.reaction_window;
  const offered = reactionRow(
    options,
    window,
    staged,
    activation.openAbility,
    pass,
    (...of) => asking.declined(top, ...of),
    activation.reacting(),
  );
  const aimed = activation.menu();
  if (aimed === null) return offered;
  return { rows: [...offered.rows, ...aimed.rows], note: aimed.note };
}

/** What is staged, and the warning waiting on it. */
function createStaging(yours: () => boolean) {
  const [staged, setStaged] = createSignal<Staged | null>(null);
  const [warning, setWarning] = createSignal<Warning | null>(null, { ownedWrite: true });
  // Whatever is staged anew, the warning was about something else.
  const stage = (next: Staged | null) => {
    if (!yours()) return;
    setWarning(null);
    setStaged(next);
  };
  // A Staged Action of the Unit left behind goes with it.
  const leave = () => {
    const picked = staged();
    if (picked !== null && "unit" in picked) stage(null);
  };
  return { staged, setStaged, warning, setWarning, stage, leave };
}

interface Restaging {
  activation: Activation;
  sender: Sender;
  memory: ReturnType<typeof createChargeMemory>;
  setStaged: (staged: Staged | null) => void;
  setWarning: (warning: Warning | null) => void;
}

/** The view's declaration where it has one for the Unit, else what this browser heard. */
function declaredOf(heard: Declared, unit: number, view: GameView): Declared {
  const known = view.charge;
  if (known === null || known.unit !== unit) return heard;
  return { leader: known.leader, targets: known.targets };
}

/** What is staged as `top` becomes yours; casualties start with the picks the rules force. */
function openingStaged(options: PlayOptions, top: Decision | null): Staged | null {
  if (top === null) return null;
  if ("casualties" in top) return casualtiesStaged(options, top.casualties, []);
  return defaultStaged(top);
}

/** Back to the decision's default, as on Cancel and on every new view. */
function createRestaging(options: PlayOptions, parts: Restaging) {
  const { activation, sender, memory, setStaged, setWarning } = parts;
  const restage = (top: Decision | null) => {
    setWarning(null);
    options.board.setSpot(null);
    activation.drop();
    const own = top !== null && isYours(top, options.seat());
    setStaged(own ? openingStaged(options, top) : null);
    if (own && "ability_input" in top) {
      const opening = inputOpening(top.ability_input);
      // The Unit answering is ringed, so the ring can show.
      if (opening.unit !== null) options.board.select(opening.unit);
      activation.openAbility(opening);
    }
    if (own && "charge_move" in top) {
      const move = top.charge_move;
      activation.resumeCharge(move, declaredOf(memory.of(move.unit), move.unit, options.view()));
    }
  };
  // A memo, because a `room` message publishes the same view again: that must change nothing here.
  const shown = createMemo(() => options.view());
  createEffect(
    () => shown(),
    (view) => {
      sender.land();
      restage(topDecision(view));
    },
  );
  // The engine loading after the view: the forced casualties are now known.
  createEffect(
    () => options.engine(),
    () => {
      const top = topDecision(options.view());
      if (top !== null && "casualties" in top) restage(top);
    },
    { defer: true },
  );
  createEffect(
    () => options.over?.(),
    () => restage(topDecision(options.view())),
    { defer: true },
  );
  return { restage, opening: (top: Decision | null) => openingStaged(options, top) };
}

interface Confirmation {
  staged: () => Staged | null;
  warning: () => Warning | null;
  activation: Activation;
  preview: () => Preview;
  confirmable: () => boolean;
  sender: ReturnType<typeof createSender>;
  setWarning: (warning: Warning | null) => void;
}

/** Confirm, asking first when Models would be removed. */
function createConfirmation(options: PlayOptions, parts: Confirmation) {
  const { staged, preview, confirmable, sender, setWarning, activation } = parts;
  const send = (remove = false) => {
    if (confirmable()) sender.send(remove);
  };
  return {
    confirm() {
      if (activation.step()) return;
      const { lost, failed = false, mover } = preview();
      if (lost.length === 0 || !confirmable()) return send();
      const unit = mover ?? options.board.selected();
      const name = unitName(options.content(), options.view(), unit);
      const kind = staged()?.kind;
      const choice = !failed && kind !== undefined && isPath(kind);
      setWarning({ unit: name, count: lost.length, failed, choice });
    },
    accept() {
      send(parts.warning()?.choice === true);
      setWarning(null);
    },
    /** Auto coherency from the warning: all fit and the move is sent, else it is handed back. */
    mend() {
      const fitted = activation.autoCoherency();
      setWarning(null);
      // Not `confirmable`: the preview read here is of the placement before.
      if (fitted && !sender.pending()) sender.send();
    },
    dismiss: () => void setWarning(null),
  };
}

/**
 * With no Action and no ability left in your Unit Turn, End activation sends itself (#79). The
 * engine ends most of these; what remains are abilities it counts but no player is offered.
 */
// ponytail: two tabs of one player both send, and the second is told no.
function createAutoEnd(
  options: PlayOptions,
  decision: () => Decision | null,
  yours: () => boolean,
  sender: Sender,
) {
  // The view it is spent in, so that a `room` message publishing it again sends nothing more.
  const spent = createMemo((): GameView | null => {
    const top = decision();
    const engine = options.engine();
    if (top === null || !("unit_turn" in top) || engine === null) return null;
    if (!yours() || !options.open()) return null;
    const view = options.view();
    const { unit } = top.unit_turn;
    const nothing = (found: ReturnType<Engine["legalActions" | "usableAbilities"]>) =>
      "ok" in found && found.ok.length === 0;
    const idle =
      nothing(engine.legalActions(view, unit)) && nothing(engine.usableAbilities(view, unit));
    return idle ? view : null;
  });
  createEffect(
    () => spent(),
    (view) => {
      if (view !== null && !sender.pending()) sender.post({ end_activation: {} });
    },
  );
}

/** What answers itself: a spent Unit Turn, and a Reaction Window already answered. */
function createAutos(
  options: PlayOptions,
  decision: () => Decision | null,
  yours: () => boolean,
  sender: Sender,
  declined: Declined,
) {
  createAutoEnd(options, decision, yours, sender);
  createAutoDecline(options, decision, yours, sender, declined);
}

/** A Reaction Window with nothing in it but Reactions already said no to declines itself. */
function createAutoDecline(
  options: PlayOptions,
  decision: () => Decision | null,
  yours: () => boolean,
  sender: Sender,
  declined: Declined,
) {
  const spent = createMemo((): GameView | null => {
    const top = decision();
    const engine = options.engine();
    if (top === null || !("reaction_window" in top) || engine === null) return null;
    if (!yours() || !options.open()) return null;
    const view = options.view();
    const { player, trigger } = top.reaction_window;
    const found = engine.eligibleReactions(view, player, trigger);
    if ("failure" in found || found.ok.length === 0) return null;
    return found.ok.every(({ owner, ability }) => declined(top, owner, ability)) ? view : null;
  });
  // Once per view, so that a refused one is not sent again. `pending` is tracked: the attack
  // that opened the window is still in flight as its view lands.
  let answered: GameView | null = null;
  createEffect(
    () => ({ view: spent(), waiting: sender.pending() }),
    ({ view, waiting }) => {
      if (view === null || waiting || view === answered) return;
      answered = view;
      sender.post({ decline_reaction: {} });
    },
  );
}

type Activation = ReturnType<typeof createActivation>;
type Sender = ReturnType<typeof createSender>;

function previewOf(
  staged: Staged | null,
  activation: Activation,
  board: BoardModel,
  sendable: boolean,
): Preview {
  const failure = activation.failure();
  const lines = failure === null ? [] : [failure];
  if (staged !== null && "path" in staged && staged.path !== null) {
    const verdict = abilityPreview(board, staged.path, sendable);
    return { ...verdict, lines: [...lines, ...verdict.lines] };
  }
  if (activation.action() === "close_ranks") {
    const found = closeRanksPreview(staged, activation, board, sendable);
    return { ...found, lines: [...lines, ...found.lines] };
  }
  if (staged === null || !("to" in staged)) return { lines, ready: sendable, lost: [] };
  const path = activation.preview(staged);
  return { ...path, lines: [...lines, ...path.lines], ready: sendable && path.ready };
}

/**
 * A Close Ranks is judged as any path, before and after its attack has a target: the end is the
 * staged attack's, else the one the board shows.
 */
function closeRanksPreview(
  staged: Staged | null,
  activation: Activation,
  board: BoardModel,
  sendable: boolean,
): Preview {
  const attack = staged?.kind === "close_combat_attack" ? staged : null;
  const answer = board.preview();
  const shown = answer.kind === "ok" ? answer.value.move : null;
  const path = attack?.close_ranks ?? shown;
  const unit = attack?.unit ?? shown?.unit;
  if (path === null || unit === undefined) return { lines: [], ready: false, lost: [] };
  const { leader, to } = path;
  const found = activation.preview({ kind: "close_ranks", unit, leader, to });
  return { ...found, ready: found.ready && sendable && attack !== null };
}

/** An engine refusal of the preview: a Unit that would not fit on a full board reads so. */
function refusedWords(message: string, code?: "board_full"): Preview {
  const lines = [code === "board_full" ? "The board is full." : message];
  return { lines, ready: false, lost: [], bad: true };
}

/** The verdict on an ability's path, by the ability's own rule (the board asked the engine). */
function abilityPreview(board: BoardModel, path: LeaderPath, sendable: boolean): Preview {
  const answer = board.preview();
  if (answer.kind === "failed") return refusedWords(answer.message, answer.code);
  if (answer.kind !== "ok") return { lines: [], ready: sendable, lost: [] };
  const { move, check, lost, hand_problem, placed, manual } = answer.value;
  const same = move.leader === path.leader && move.to.x === path.to.x && move.to.y === path.to.y;
  if (!same) return { lines: [], ready: sendable, lost: [] };
  const { problem } = check;
  // An ability has no removal flag: Followers it would refuse hold the send.
  if (problem === null && hand_problem) {
    return { lines: [handRefusal(hand_problem)], ready: false, lost: [], bad: true };
  }
  // A use names a spot for every Follower or for none, so hand placements beside a Model with no
  // spot cannot be sent as the ghost shows them.
  if (problem === null && lost.length > 0 && placed.length > 0 && manual.length === 0) {
    const why = "Place the Models with no spot too, or use Auto coherency.";
    return { lines: [why], ready: false, lost, bad: true };
  }
  if (problem === null) return { lines: [], ready: sendable, lost, mover: move.unit };
  // A Unit in Reserves has nothing on the board to preview; its use sets it.
  if (problem === "in_reserves") return { lines: [], ready: sendable, lost: [] };
  const words = ability_problem_words[problem] ?? problem_words[problem];
  return { lines: [words], ready: false, lost: [] };
}

/**
 * A tap on the board aims the pushed-aside thing: it is set in Base contact with the Leading
 * Model, in the direction of the tap, as the engine projects it (`displacement.zig`).
 */
// ponytail: the ghost is always at contact, though the engine sets it further out when the
// contact spots are held, and it never turns red: telling a refused spot needs a wasm query.
// For an oval or a cross the engine measures the turned shapes (`contactAimed`); here both are
// taken by their reach, so the ghost sits as far out as the longest way round and is never
// overlapping, only sometimes short of contact. Mirror `contactAimed` if playtests mind.
function aimSpot(
  options: PlayOptions,
  stage: (staged: Staged | null) => void,
  asked: DecisionDisplacement,
  world: Point,
) {
  const view = options.view();
  const { thing } = asked;
  const lead = view.units.find((unit) => unit.id === asked.unit)?.models[asked.leader];
  const held = view.units.find((unit) => unit.id === (thing as { unit?: number }).unit);
  const token = "token" in thing ? view.tokens.find((each) => each.id === thing.token) : undefined;
  const shape =
    token === undefined
      ? held?.models[0] && { base: held.models[0].base, facing: held.models[0].facing }
      : { base: baseOfCircle(token.circle), facing: token.circle.facing };
  if (shape === undefined || lead === undefined) return;
  const tap = onMap(view, world);
  const at = towards(lead.position, baseReach(lead.base) + baseReach(shape.base) + 1, tap);
  stage({ kind: "displace", at });
  options.board.setSpot({ at, ...shape });
}

/** The point `distance` from `from` on the way to `to`; `to` itself where they are one point. */
function towards(from: Point, distance: number, to: Point): Point {
  const dx = to.x - from.x;
  const dy = to.y - from.y;
  // As the engine does: the length in sixteenths, floored.
  const length = Math.floor(Math.sqrt(256 * (dx * dx + dy * dy)));
  if (length === 0) return to;
  return {
    x: from.x + Math.round((dx * distance * 16) / length),
    y: from.y + Math.round((dy * distance * 16) / length),
  };
}

/**
 * A tap aims line of sight (tapping the aim selects it), says where a path ends, or selects. On the
 * selected Unit it drops the armed Action: of a path, on its leader and until that is down.
 */
function tapOn(
  board: BoardModel,
  activation: Activation,
  unit: number | null,
  world: Point,
  disarm: () => void,
) {
  const selected = board.selected();
  // A Unit in Reserves sees nothing, so it aims at nothing; the observer is never its own aim.
  const aiming =
    tools().line_of_sight &&
    board.observer() !== null &&
    unit !== board.observer() &&
    unit !== board.sightTarget();
  if (aiming && unit !== null) return board.setSightTarget(unit);
  if (unit !== null && activation.tapTarget(unit, world)) return;
  const again = unit === selected && unit !== null && activation.action() !== null;
  if (again && !activation.committed() && activation.backsOut(unit, world)) return disarm();
  if (unit !== null && activation.tapOwn(unit, world)) return;
  if (unit !== null && activation.slipped(unit, world)) return void activation.tapEnd(world);
  if (unit === null && activation.tapEnd(world)) return;
  if (unit === null || unit !== selected) activation.select(unit);
}

function isYours(decision: Decision | null, seat: number | null): boolean {
  return decision !== null && seat !== null && deciderOf(decision) === seat;
}

/** The Command as staged, and sending it. */
function createSender(
  options: PlayOptions,
  declared: (unit: number, leader: number) => void,
  command: (remove?: boolean) => Command | null,
) {
  const flight = createFlight();
  return {
    command,
    pending: flight.pending,
    land: flight.land,
    received(ack: number | null) {
      if (ack !== null) flight.landed(ack);
    },
    // 0 names no command: saving or playing on was refused, or, when `unavailable`, the room
    // could not take the command and cannot say which it was.
    rejected(client_id: number, reason: ServerMessageRejectReason) {
      const unavailable = "room" in reason && reason.room === "unavailable";
      if (client_id === 0 && unavailable) flight.land();
      else flight.landed(client_id);
    },
    send(remove = false) {
      const next = command(remove);
      if (next !== null) post(next);
    },
    post,
  };
  function post(next: Command) {
    const sent = options.send(next);
    if (sent === null) {
      return toast(options.unsent ?? "Not connected. Try again in a moment.", "error");
    }
    flight.leave(sent);
    // The Charge move's decision will not say which Model was to lead.
    if ("declare_charge" in next) declared(next.declare_charge.unit, next.declare_charge.leader);
  }
}

/** The one Command sent and not yet answered. */
function createFlight() {
  // A plain value beside the signal: a second Confirm in the same tick must see the first.
  let id: number | null = null;
  const [pending, setPending] = createSignal(false, { ownedWrite: true });
  const set = (next: number | null) => {
    id = next;
    setPending(next !== null);
  };
  return {
    pending: () => pending() || id !== null,
    leave: (sent: number) => set(sent),
    land: () => set(null),
    landed: (answered: number) => {
      if (answered === id) set(null);
    },
  };
}
