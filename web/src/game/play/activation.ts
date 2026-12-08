// An Activation being picked: the selected Unit's Action and where its Leading Model goes.
import { createMemo, createSignal } from "solid-js";
import { type Answer, answerOf } from "../../engine/answer";
import type { Engine } from "../../engine/engine";
import type { ActionKind, Decision, GameView, Point, Unit } from "../../gen/engine";
import { deployedUnits } from "../board/battlefield";
import type { BoardModel, LeadingModelDrag } from "../board/board-state";
import { inchLabel } from "../board/ruler";
import { action_labels, isBuilt, isPath, problem_words } from "./action-words";
import type { PathKind, Staged } from "./staged";

export interface ActivationOptions {
  view: () => GameView;
  seat: () => number | null;
  engine: () => Engine | null;
  board: BoardModel;
  /** The decision on top when it is yours and asks for an Action, else `null`. */
  turn: () => Decision | null;
  stage: (staged: Staged | null) => void;
  /** Another Unit is being selected. */
  leave: () => void;
}

export interface Preview {
  lines: string[];
  /** The Staged Action can be sent, as far as this screen knows. */
  ready: boolean;
  /** Models the Action would remove. */
  lost: number[];
}

interface PathPick {
  unit: number;
  kind: PathKind;
  leader: number;
}

export function createActivation(options: ActivationOptions) {
  const [action, setAction] = createSignal<ActionKind | null>(null, { ownedWrite: true });
  // A plain value: drag frames of one tick must see each other's Leading Model.
  let path: PathPick | null = null;
  const legalOf = (unit: number | null): Answer<ActionKind[]> => {
    const engine = options.engine();
    if (engine === null || unit === null || options.turn() === null) return { kind: "waiting" };
    return answerOf(engine.legalActions(options.view(), unit));
  };
  const legal = createMemo(() => legalOf(options.board.selected()));
  const actions = () => {
    const answer = legal();
    return answer.kind === "ok" ? answer.value : [];
  };

  const drop = () => {
    path = null;
    setAction(null);
    options.board.setReach(null);
    options.board.setDraft(null);
  };
  const shade = (pick: PathPick) => {
    path = pick;
    options.board.setReach({ unit: pick.unit, leader: pick.leader, distance: null });
  };
  const choose = (unit: number, kind: ActionKind) => {
    if (!isBuilt(kind)) return;
    drop();
    setAction(kind);
    if (!isPath(kind)) return options.stage({ kind, unit });
    options.stage(null);
    shade({ unit, kind, leader: 0 });
  };
  const stageEnd = (pick: PathPick, to: Point) => {
    const { unit, kind, leader } = pick;
    const move = { unit, leader, to, waypoints: null, distance: null, charge_targets: [] };
    options.board.setDraft(move);
    options.stage({ kind, unit, leader, to });
  };
  const select = (unit: number | null) => {
    options.leave();
    options.board.select(unit);
    drop();
    const answer = legalOf(unit);
    const [only, ...others] = answer.kind === "ok" ? answer.value : [];
    if (unit !== null && only !== undefined && others.length === 0) choose(unit, only);
  };

  return {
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
    /** Selects the next own Unit that can act, by id; with none, the next own deployed Unit. */
    cycle(step: 1 | -1) {
      const seat = options.seat();
      if (seat === null) return;
      // The board holds only deployed Units: one in Reserves cannot be selected yet.
      const own = deployedUnits(options.view().units)
        .filter((unit) => unit.owner === seat)
        .map((unit) => unit.id)
        .sort((a, b) => a - b);
      const able = own.filter((unit) => {
        const answer = legalOf(unit);
        return answer.kind === "ok" && answer.value.length > 0;
      });
      const next = stepped(able.length > 0 ? able : own, options.board.selected(), step);
      if (next !== null) select(next);
    },
    draggable: (unit: Unit) => path?.unit === unit.id,
    drag({ phase, unit, leading_model, to }: LeadingModelDrag) {
      if (path === null || path.unit !== unit) return;
      if (phase === "cancel") {
        options.board.setDraft(null);
        return options.stage(null);
      }
      if (path.leader !== leading_model) shade({ ...path, leader: leading_model });
      stageEnd(path, to);
    },
    /** A tap on empty board says where to go, when a path is being picked. */
    tapEnd(world: Point): boolean {
      if (path === null) return false;
      const { width, height } = options.view().map;
      const within = (value: number, max: number) => Math.min(Math.max(Math.round(value), 0), max);
      stageEnd(path, { x: within(world.x, width), y: within(world.y, height) });
      return true;
    },
  };
}

/** What the board's engine answer says of a staged path. */
export function pathPreview(staged: Staged & { kind: PathKind }, board: BoardModel): Preview {
  const answer = board.preview();
  const not_ready = { ready: false, lost: [] };
  if (answer.kind === "failed") return { ...not_ready, lines: [answer.message] };
  if (answer.kind === "waiting") return { ...not_ready, lines: [] };
  const { move, check, lost } = answer.value;
  const { unit, leader, to } = staged;
  const same_end = move.to.x === to.x && move.to.y === to.y;
  // An answer about an earlier drag frame says nothing of this one.
  if (move.unit !== unit || move.leader !== leader || !same_end) {
    return { ...not_ready, lines: [] };
  }
  const lines = [`${action_labels[staged.kind]} ${inchLabel(check.length)}`];
  if (check.problem !== null) {
    return { ...not_ready, lines: [...lines, problem_words[check.problem]] };
  }
  return { lines, ready: true, lost };
}

function stepped(units: number[], selected: number | null, step: 1 | -1): number | null {
  const at = selected === null ? -1 : units.indexOf(selected);
  const first = step === 1 ? 0 : units.length - 1;
  const next = at < 0 ? first : at + step;
  return units[(next + units.length) % units.length] ?? null;
}
