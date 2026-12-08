// The play controller: what is staged under the decision on top, and the one Command in flight.
import { createEffect, createMemo, createSignal } from "solid-js";
import type { Engine } from "../../engine/engine";
import type { ContentData } from "../../gen/data";
import type { Command, Decision, Event, GameView, Point } from "../../gen/engine";
import { toast } from "../../ui/toast";
import type { BoardModel } from "../board/board-state";
import { tools } from "../tools";
import { createActivation, pathPreview, type Preview } from "./activation";
import { deciderOf, passLabel, topDecision } from "./decision";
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
}

export type Play = ReturnType<typeof createPlay>;

export function createPlay(options: PlayOptions) {
  const decision = createMemo(() => topDecision(options.view()));
  const yours = () => isYours(decision(), options.seat());
  const [staged, setStaged] = createSignal<Staged | null>(null);
  const flight = createFlight();

  const command = (): Command | null => {
    const asked = decision();
    const picked = staged();
    return asked !== null && picked !== null && yours() ? commandOf(picked, asked) : null;
  };
  const [warning, setWarning] = createSignal<Warning | null>(null, { ownedWrite: true });
  // Whatever is staged anew, the warning was about something else.
  const stage = (next: Staged | null) => {
    if (!yours()) return;
    setWarning(null);
    setStaged(next);
  };
  const activation = createActivation({
    view: options.view,
    seat: options.seat,
    engine: options.engine,
    board: options.board,
    turn: () => {
      const asked = decision();
      const acting = asked !== null && ("activation" in asked || "unit_turn" in asked);
      return acting && yours() ? asked : null;
    },
    stage,
    // A Staged Action of the Unit left behind goes with it.
    leave: () => {
      const picked = staged();
      if (picked !== null && "unit" in picked) stage(null);
    },
  });
  const preview = (): Preview => {
    const picked = staged();
    const sendable = command() !== null;
    const failure = activation.failure();
    const lines = failure === null ? [] : [failure];
    if (picked === null || !("to" in picked)) return { lines, ready: sendable, lost: [] };
    const path = pathPreview(picked, options.board);
    return { ...path, lines: [...lines, ...path.lines], ready: sendable && path.ready };
  };
  const confirmable = () => preview().ready && !flight.pending() && options.open();
  const restage = (asked: Decision | null) => {
    setWarning(null);
    activation.drop();
    const own = asked !== null && isYours(asked, options.seat());
    setStaged(own ? defaultStaged(asked) : null);
  };
  // A memo, because a `room` message publishes the same view again: that must change nothing here.
  const shown = createMemo(() => options.view());
  createEffect(
    () => shown(),
    (view) => {
      flight.land();
      restage(topDecision(view));
    },
  );
  const send = () => {
    const next = command();
    if (next === null || !confirmable()) return;
    const sent = options.send(next);
    if (sent === null) {
      return toast(options.unsent ?? "Not connected. Try again in a moment.", "error");
    }
    flight.leave(sent);
  };

  return {
    decision,
    yours,
    staged,
    stage,
    preview,
    confirmable,
    pending: flight.pending,
    action: activation.action,
    actions: activation.actions,
    chooseAction: activation.chooseAction,
    cycle: activation.cycle,
    draggable: activation.draggable,
    drag: activation.drag,
    warning,
    /** Something is picked that Cancel would undo. */
    cancellable: () => staged() !== null || activation.action() !== null,
    confirm() {
      const { lost } = preview();
      if (lost.length === 0 || !confirmable()) return send();
      const name = unitName(options.content(), options.view(), options.board.selected());
      setWarning({ unit: name, count: lost.length });
    },
    accept() {
      send();
      setWarning(null);
    },
    dismiss: () => void setWarning(null),
    cancel: () => restage(decision()),
    pass() {
      const asked = decision();
      if (asked === null || warning() !== null || passLabel(asked) === null) return;
      activation.drop();
      stage({ kind: "pass" });
    },
    tap(unit: number | null, world: Point) {
      const selected = options.board.selected();
      const aiming = tools().line_of_sight && selected !== null && unit !== selected;
      if (aiming && unit !== null) return options.board.setSightTarget(unit);
      if (unit === null && activation.tapEnd(world)) return;
      if (unit === null || unit !== selected) activation.select(unit);
    },
    received(_events: Event[], ack: number | null) {
      if (ack !== null) flight.landed(ack);
    },
    rejected(client_id: number) {
      // 0: the room could not take it and cannot say which command it was.
      if (client_id === 0) flight.land();
      else flight.landed(client_id);
    },
  };
}

function isYours(decision: Decision | null, seat: number | null): boolean {
  return decision !== null && seat !== null && deciderOf(decision) === seat;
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
