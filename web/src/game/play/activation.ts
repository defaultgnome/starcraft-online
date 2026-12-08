// An Activation being picked: the selected Unit, its Action and where it goes.
import { createMemo, createSignal } from "solid-js";
import { type Answer, answerOf } from "../../engine/answer";
import type { ActionKind, Point } from "../../gen/engine";
import { selectableUnits } from "../board/battlefield";
import { isBuilt, isPath } from "./action-words";
import { createEntryPick, deployPreview, type EntryPickOptions } from "./entry-pick";
import { createPathPick, type PathPickOptions } from "./path-pick";
import type { Staged } from "./staged";

export interface ActivationOptions extends PathPickOptions, EntryPickOptions {
  /** An Action is asked of you. */
  asked: () => boolean;
  /** Another Unit is being selected. */
  leave: () => void;
}

export function createActivation(options: ActivationOptions) {
  const [action, setAction] = createSignal<ActionKind | null>(null, { ownedWrite: true });
  const path = createPathPick(options);
  const entry = createEntryPick(options);
  const legalOf = (unit: number | null): Answer<ActionKind[]> => {
    const engine = options.engine();
    if (engine === null || unit === null || !options.asked()) return { kind: "waiting" };
    return answerOf(engine.legalActions(options.view(), unit));
  };
  const legal = createMemo(() => legalOf(options.board.selected()));
  const actions = () => actionsIn(legal());

  const drop = () => {
    path.drop();
    entry.drop();
    setAction(null);
  };
  const choose = (unit: number, kind: ActionKind) => {
    if (!isBuilt(kind)) return;
    drop();
    setAction(kind);
    if (kind === "hold") return options.stage({ kind, unit });
    options.stage(null);
    if (isPath(kind)) path.start(unit, kind, 0);
    else entry.start(unit);
  };
  const select = (unit: number | null) => {
    options.leave();
    options.board.select(unit);
    drop();
    const [only, ...others] = actionsIn(legalOf(unit));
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
    /** Selects the next own Unit that can act, by id; with none, the next own Unit. */
    cycle(step: 1 | -1) {
      const seat = options.seat();
      if (seat === null) return;
      const own = selectableUnits(options.view().units)
        .filter((unit) => unit.owner === seat)
        .map((unit) => unit.id)
        .sort((a, b) => a - b);
      const able = own.filter((unit) => actionsIn(legalOf(unit)).length > 0);
      const next = stepped(able.length > 0 ? able : own, options.board.selected(), step);
      if (next !== null) select(next);
    },
    draggable: path.draggable,
    drag: path.drag,
    tapEnd: (world: Point) => path.tapEnd(world) || entry.tapEnd(world),
    preview: (staged: Extract<Staged, { to: Point }>) =>
      staged.kind === "deploy" ? deployPreview(staged.from) : path.preview(staged),
  };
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
