// The dice rolls among a game's events, and what each die means.
import type { DicePurpose, Event, EventDiceRolled } from "../../gen/engine";

export type Roll = EventDiceRolled;

const labels: Record<DicePurpose, string> = {
  unspecified: "Roll",
  roll_off: "Roll-Off",
  charge: "Charge Roll",
  hit: "Hit Roll",
  surge: "Surge Roll",
  armour: "Armour Roll",
  evade: "Evade Roll",
  impact: "Impact Roll",
  long_range_hit: "Long Range Hit Roll",
  marker: "Marker Roll",
  ability: "Ability Roll",
};

export function rollsOf(events: readonly Event[]): Roll[] {
  return events.flatMap((event) => ("dice_rolled" in event ? [event.dice_rolled] : []));
}

export function rollLabel(purpose: DicePurpose): string {
  return labels[purpose];
}

export function succeeds(result: number, target_number: number | null): boolean {
  return target_number !== null && result >= target_number;
}
