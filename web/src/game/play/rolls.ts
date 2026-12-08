// The dice rolls among a game's events, and what each die means.
import type { DicePurpose, Event, EventDiceRolled } from "../../gen/engine";

export type Roll = EventDiceRolled;

const labels: Record<DicePurpose, string> = {
  unspecified: "Roll",
  roll_off: "Roll-Off",
  charge: "Charge roll",
  hit: "Hit roll",
  surge: "Surge roll",
  armour: "Armour roll",
  evade: "Evade roll",
  impact: "Impact roll",
  long_range_hit: "Long range hit roll",
  marker: "Marker roll",
  ability: "Ability roll",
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
