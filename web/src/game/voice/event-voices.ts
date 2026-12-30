/** Which events a Unit speaks at. */
import type { UnitProfileId } from "../../gen/data";
import type { Event, GameView } from "../../gen/engine";
import type { VoiceAction } from "./clip-name.ts";

export interface Spoken {
  profile: UnitProfileId;
  action: VoiceAction;
}

/**
 * What the Units say for a batch of events, once per Unit and action. `view` is the one after
 * them; `from`, the one before, still holds a Unit that left play.
 */
export function eventVoices(events: readonly Event[], view: GameView, from?: GameView): Spoken[] {
  const said = new Map<string, Spoken>();
  const morphed = morphedAway(events);
  for (const event of events) {
    if (morphed.has(event)) continue;
    const heard = spokenBy(event);
    if (heard === null) continue;
    const { unit: id, action } = heard;
    const unit = [view, from].flatMap((each) => each?.units ?? []).find((each) => each.id === id);
    if (unit) said.set(`${id}.${action}`, { profile: unit.profile, action });
  }
  return [...said.values()];
}

/**
 * The removals that are no death: a MORPH takes Models and destroys nothing (R-160). Its use
 * names them as targets, its new Unit arrives `morphed`, then they leave. A later removal from
 * the same Unit, such as one paid away (R-105), is a death again.
 */
function morphedAway(events: readonly Event[]): Set<Event> {
  const away = new Set<Event>();
  let source: number | null = null;
  let named = 0;
  let owed = 0;
  for (const event of events) {
    if ("ability_used" in event) {
      const { unit, targets } = event.ability_used;
      source = unit;
      named = targets.filter((one) => "model" in one && one.model.unit === unit).length;
    } else if ("unit_deployed" in event && event.unit_deployed.morphed) {
      owed = named;
      named = 0;
    } else if (owed > 0 && "model_removed" in event && event.model_removed.unit === source) {
      away.add(event);
      owed--;
    }
  }
  return away;
}

/**
 * Every move, charge and Deploy moves a Leading Model; Followers after it add nothing. A death is
 * a Model removed, as each soldier of a squad has a last word.
 */
function spokenBy(event: Event): { unit: number; action: VoiceAction } | null {
  if ("leading_model_moved" in event) {
    return { unit: event.leading_model_moved.unit, action: "move" };
  }
  if ("attack_declared" in event) return { unit: event.attack_declared.unit, action: "attack" };
  if ("model_removed" in event) return { unit: event.model_removed.unit, action: "death" };
  return null;
}
