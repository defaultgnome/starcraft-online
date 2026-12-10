// The play controller: what is staged under the decision on top, and the one Command in flight.
import { createEffect, createMemo, createSignal } from "solid-js";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type {
  Command,
  Decision,
  DecisionDisplacement,
  Event,
  GameView,
  LeaderPath,
  Point,
  ServerMessageRejectReason,
} from "../../gen/engine";
import { toast } from "../../ui/toast";
import { inputOpening, reactionRow } from "./ability-pick";
import type { BoardModel } from "../board/board-state";
import { baseOfCircle, baseReach } from "../board/base-shape";
import { tools } from "../tools";
import { ability_problem_words, problem_words } from "./action-words";
import { createActivation } from "./activation";
import { casualtyMenu } from "./casualties";
import { createChargeMemory, type Declared } from "./charge-memory";
import { asksAction, deciderOf, passLabel, topDecision } from "./decision";
import type { Menu } from "./menu";
import { onMap, type Preview } from "./path-pick";
import { unitName } from "./prompt";
import { commandOf, defaultStaged, type Staged } from "./staged";

export interface PlayOptions {
  view: () => GameView;
  /** `null`: a spectator, with nothing to stage. */
  seat: () => number | null;
  engine: () => Engine | null;
  content: () => ContentData;
  /** Feed live, and no result or playing on untimed. */
  open: () => boolean;
  /** The command's `client_id`, or `null` when nothing went. */
  send: (command: Command) => number | null;
  board: BoardModel;
  /** Said when `send` sends nothing. Default: that there is no connection. */
  unsent?: string;
}

/** C7: what the player is asked to accept before Models are removed. */
export interface Warning {
  unit: string;
  count: number;
  /** The Models go because a Disengage fails (R-063), not for Coherency. */
  failed: boolean;
}

export type Play = ReturnType<typeof createPlay>;

export function createPlay(options: PlayOptions) {
  const decision = createMemo(() => topDecision(options.view()));
  const yours = () => isYours(decision(), options.seat());
  const { staged, setStaged, warning, setWarning, stage, leave } = createStaging(yours);
  const memory = createChargeMemory();
  const activation = createActivation({
    ...options,
    locked: () => {
      const top = topDecision(options.view());
      if (top === null || !isYours(top, options.seat())) return false;
      return "charge_move" in top || "ability_input" in top || "displacement" in top;
    },
    asked: () => {
      const top = decision();
      return top !== null && asksAction(top) && yours();
    },
    stage,
    leave,
  });
  const sender = createSender(options, memory.declare, () => {
    const top = decision();
    const picked = staged();
    return top !== null && picked !== null && yours() ? commandOf(picked, top) : null;
  });
  const preview = (): Preview =>
    previewOf(staged(), activation, options.board, sender.command() !== null);
  const confirmable = () => preview().ready && !sender.pending() && options.open();
  const parts = { activation, sender, memory, setStaged, setWarning };
  const restage = createRestaging(options, parts);
  const confirmation = createConfirmation(options, { preview, confirmable, sender, setWarning });
  const pass = createPass(decision, () => warning() === null, activation, stage);
  const menu = () => menuOf(options, decision(), { activation, staged: staged(), stage, pass });

  return {
    decision,
    yours,
    staged,
    stage,
    preview,
    confirmable,
    pending: sender.pending,
    action: activation.action,
    actions: activation.actions,
    chooseAction: activation.chooseAction,
    cycle: activation.cycle,
    /** A Unit picked off the board, as from a side panel. */
    select(unit: number) {
      if (activation.targeted(unit)) return;
      if (unit !== options.board.selected()) activation.select(unit);
    },
    /** The ability being aimed. */
    ability: activation.aimed,
    draggable: activation.draggable,
    drag: activation.drag,
    warning,
    ...createTurning({ decision, yours, staged, activation, sender }),
    /** Something is picked that Cancel would undo. */
    cancellable: () => staged() !== null || activation.action() !== null,
    ...confirmation,
    cancel: () => restage(decision()),
    pass,
    /** What the pick or the casualty removal asks beside the board. */
    menu: () => (yours() ? menu() : null),
    tap(unit: number | null, world: Point) {
      const top = decision();
      if (top !== null && "displacement" in top && yours()) {
        return aimSpot(options, stage, top.displacement, world);
      }
      tapOn(options.board, activation, unit, world);
    },
    received(events: Event[], ack: number | null) {
      // Before the new view lands, so the Charge move it asks for knows its targets.
      memory.heard(events);
      sender.received(ack);
    },
    rejected: sender.rejected,
  };
}

interface Turning {
  decision: () => Decision | null;
  yours: () => boolean;
  staged: () => Staged | null;
  activation: Activation;
  sender: ReturnType<typeof createSender>;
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
    /** Turns it `step` of 64. */
    turn(step: number) {
      if (yours() && !sender.pending()) activation.turn(step);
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
    activation.drop();
    stage({ kind: "pass" });
  };
}

interface Asking {
  activation: Activation;
  staged: Staged | null;
  stage: (staged: Staged | null) => void;
  pass: () => void;
}

function menuOf(options: PlayOptions, top: Decision | null, asking: Asking): Menu | null {
  const { activation, staged, stage, pass } = asking;
  if (top === null) return null;
  if ("casualties" in top) return casualtyMenu(options.view(), top.casualties, staged, stage);
  if (!("reaction_window" in top)) return activation.menu();
  const window = top.reaction_window;
  const offered = reactionRow(options, window, staged, activation.openAbility, pass);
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
  sender: ReturnType<typeof createSender>;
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

/** Back to the decision's default, as on Cancel and on every new view. */
function createRestaging(options: PlayOptions, parts: Restaging) {
  const { activation, sender, memory, setStaged, setWarning } = parts;
  const restage = (top: Decision | null) => {
    setWarning(null);
    options.board.setSpot(null);
    activation.drop();
    const own = top !== null && isYours(top, options.seat());
    setStaged(own ? defaultStaged(top) : null);
    if (own && "ability_input" in top) {
      activation.openAbility(inputOpening(top.ability_input));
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
  return restage;
}

interface Confirmation {
  preview: () => Preview;
  confirmable: () => boolean;
  sender: ReturnType<typeof createSender>;
  setWarning: (warning: Warning | null) => void;
}

/** Confirm, asking first when Models would be removed. */
function createConfirmation(options: PlayOptions, parts: Confirmation) {
  const { preview, confirmable, sender, setWarning } = parts;
  const send = () => {
    if (confirmable()) sender.send();
  };
  return {
    confirm() {
      const { lost, failed = false, mover } = preview();
      if (lost.length === 0 || !confirmable()) return send();
      const unit = mover ?? options.board.selected();
      const name = unitName(options.content(), options.view(), unit);
      setWarning({ unit: name, count: lost.length, failed });
    },
    accept() {
      send();
      setWarning(null);
    },
    dismiss: () => void setWarning(null),
  };
}

type Activation = ReturnType<typeof createActivation>;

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
  if (staged === null || !("to" in staged)) return { lines, ready: sendable, lost: [] };
  const path = activation.preview(staged);
  return { ...path, lines: [...lines, ...path.lines], ready: sendable && path.ready };
}

/** The verdict on an ability's path, by the ability's own rule (the board asked the engine). */
function abilityPreview(board: BoardModel, path: LeaderPath, sendable: boolean): Preview {
  const answer = board.preview();
  if (answer.kind !== "ok") return { lines: [], ready: sendable, lost: [] };
  const { move, check, lost } = answer.value;
  const same = move.leader === path.leader && move.to.x === path.to.x && move.to.y === path.to.y;
  if (!same) return { lines: [], ready: sendable, lost: [] };
  const { problem } = check;
  if (problem === null) return { lines: [], ready: sendable, lost, mover: move.unit };
  if (problem === "not_previewed") {
    return { lines: [problem_words[problem]], ready: sendable, lost: [] };
  }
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

/** A tap aims line of sight (tapping the aim selects it), says where a path ends, or selects. */
function tapOn(board: BoardModel, activation: Activation, unit: number | null, world: Point) {
  const selected = board.selected();
  // A Unit in Reserves sees nothing, so it aims at nothing; the observer is never its own aim.
  const aiming =
    tools().line_of_sight &&
    board.observer() !== null &&
    unit !== board.observer() &&
    unit !== board.sightTarget();
  if (aiming && unit !== null) return board.setSightTarget(unit);
  if (unit !== null && activation.tapTarget(unit, world)) return;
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
  command: () => Command | null,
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
    send() {
      const next = command();
      if (next === null) return;
      const sent = options.send(next);
      if (sent === null) {
        return toast(options.unsent ?? "Not connected. Try again in a moment.", "error");
      }
      flight.leave(sent);
      // The Charge move's decision will not say which Model was to lead.
      if ("declare_charge" in next) {
        declared(next.declare_charge.unit, next.declare_charge.leader);
      }
    },
  };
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
