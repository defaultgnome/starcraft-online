// A finished game's views, worked out from its first view and each action's events.
import type { Engine, EngineResult } from "../engine/engine";
import type { Event, GameView } from "../gen/engine";
import { assert } from "../maps/editor/assert";

/** Soft limit, actions: a view is kept every this many, so a step back applies fewer than it. */
export const replay_checkpoint_actions = 20;

/** The view after the first `position` actions (0 is the start, `steps.length` the end). */
export function createReplay(engine: Engine, start: GameView, steps: Event[][]) {
  // `kept[k]` is the view after `k * replay_checkpoint_actions` actions.
  const kept = [start];
  const apply = (view: GameView, from: number, to: number): EngineResult<GameView> => {
    if (from === to) return { ok: view };
    const applied = engine.applyEvents(view, steps.slice(from, to).flat());
    return "failure" in applied ? applied : { ok: applied.ok.view };
  };
  return {
    viewAt(position: number): EngineResult<GameView> {
      assert(position >= 0, "a replay position is not before the start");
      assert(position <= steps.length, "a replay position is not past the end");
      const block = Math.floor(position / replay_checkpoint_actions);
      for (let next = kept.length; next <= block; next++) {
        const to = next * replay_checkpoint_actions;
        const made = apply(kept[next - 1] as GameView, to - replay_checkpoint_actions, to);
        if ("failure" in made) return made;
        kept.push(made.ok);
      }
      return apply(kept[block] as GameView, block * replay_checkpoint_actions, position);
    },
  };
}

/** Each Round's first position (the view right after its `round_started`), in order. */
export function roundStarts(steps: Event[][]): { round: number; position: number }[] {
  return steps.flatMap((events, index) =>
    events.flatMap((event) =>
      "round_started" in event ? [{ round: event.round_started.round, position: index + 1 }] : [],
    ),
  );
}
