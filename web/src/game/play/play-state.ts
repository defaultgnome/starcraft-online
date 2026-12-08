// The play controller: what is staged under the decision on top, and the one Command in flight.
import { createEffect, createMemo, createSignal } from "solid-js";
import type { Command, Decision, Event, GameView } from "../../gen/engine";
import { toast } from "../../ui/toast";
import type { BoardModel } from "../board/board-state";
import { deciderOf, passLabel, topDecision } from "./decision";
import { commandOf, defaultStaged, type Staged } from "./staged";

export interface PlayOptions {
  view: () => GameView;
  /** `null`: a spectator, with nothing to stage. */
  seat: () => number | null;
  /** Feed live, and no result or playing on untimed. */
  open: () => boolean;
  /** The command's `client_id`, or `null` when nothing went. */
  send: (command: Command) => number | null;
  board: BoardModel;
}

export interface Preview {
  lines: string[];
  /** The Staged Action makes a Command. */
  ready: boolean;
  /** Models the Action would remove. */
  lost: number[];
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
  const preview = (): Preview => ({ lines: [], ready: command() !== null, lost: [] });
  const confirmable = () => preview().ready && !flight.pending() && options.open();
  const restage = (asked: Decision | null) => {
    options.board.setDraft(null);
    const own = asked !== null && isYours(asked, options.seat());
    setStaged(own ? defaultStaged(asked) : null);
  };
  // A memo, because a `room` message publishes the same view again: that must change nothing here.
  const shown = createMemo(() => options.view());
  createEffect(
    () => shown(),
    (view) => {
      flight.land();
      options.board.setReach(null);
      restage(topDecision(view));
    },
  );
  const stage = (next: Staged | null) => {
    if (yours()) setStaged(next);
  };

  return {
    decision,
    yours,
    staged,
    stage,
    preview,
    confirmable,
    pending: flight.pending,
    confirm() {
      const next = command();
      if (next === null || !confirmable()) return;
      const sent = options.send(next);
      if (sent === null) return toast("Not connected. Try again in a moment.", "error");
      flight.leave(sent);
    },
    cancel: () => restage(decision()),
    pass() {
      const asked = decision();
      if (asked !== null && passLabel(asked) !== null) stage({ kind: "pass" });
    },
    tap: (unit: number | null) => options.board.select(unit),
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
