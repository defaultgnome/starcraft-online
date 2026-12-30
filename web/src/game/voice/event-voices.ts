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
  for (const event of events) {
    const heard = spokenBy(event);
    if (heard === null) continue;
    const { unit: id, action } = heard;
    const unit = [view, from].flatMap((each) => each?.units ?? []).find((each) => each.id === id);
    if (unit) said.set(`${id}.${action}`, { profile: unit.profile, action });
  }
  return [...said.values()];
}

/**
 * Every move, charge and Deploy moves a Leading Model; Followers after it add nothing. A death is
 * a Model leaving as a casualty, as each soldier of a squad has a last word.
 */
function spokenBy(event: Event): { unit: number; action: VoiceAction } | null {
  if ("leading_model_moved" in event) {
    return { unit: event.leading_model_moved.unit, action: "move" };
  }
  if ("attack_declared" in event) return { unit: event.attack_declared.unit, action: "attack" };
  if ("model_removed" in event) return { unit: event.model_removed.unit, action: "death" };
  return null;
}
