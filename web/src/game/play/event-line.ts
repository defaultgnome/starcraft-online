// One short line per notable event, in the players' and Units' names.
import { byId } from "../../data/ids";
import type { ContentData } from "../../gen/data";
import type { Event, GameResult, GameView } from "../../gen/engine";
import { unitName } from "../unit-name";
import { reportOnce } from "./report-once";
import { type Roll, rollLabel, succeeds } from "./rolls";

/** Soft limit on the lines kept: the oldest go. */
export const event_lines_max = 50;

const reportFull = reportOnce(`Event lines: over ${event_lines_max}, the oldest are dropped.`);

export interface Telling {
  /** The view after the events. */
  view: GameView;
  content: ContentData;
  names: [string, string];
  /** The dice are still tumbling in the tray: a line must not tell them first. */
  faces_hidden?: boolean;
}

/** `lines` with those of `events` after them. */
export function linesWith(
  lines: readonly string[],
  events: readonly Event[],
  telling: Telling,
): string[] {
  const told = events.flatMap((event) => eventLine(event, telling) ?? []);
  const all = [...lines, ...told];
  if (all.length > event_lines_max) reportFull();
  return all.slice(-event_lines_max);
}

/** `null`: not worth a line. */
export function eventLine(event: Event, telling: Telling): string | null {
  return unitLine(event, telling) ?? gameLine(event, telling);
}

function unitLine(event: Event, { view, content, names }: Telling): string | null {
  const named = (unit: number) => unitName(content, view, unit);
  if ("unit_activated" in event) {
    const { unit } = event.unit_activated;
    const owner = byId(view.units, unit)?.owner;
    return `${names[owner ?? 0]} activates ${named(unit)}.`;
  }
  if ("unit_deployed" in event) {
    const unit = event.unit_deployed;
    const deployed = unitName(content, { ...view, units: [unit] }, unit.id);
    return `${names[unit.owner]} deploys ${deployed}.`;
  }
  if ("leading_model_moved" in event) return `${named(event.leading_model_moved.unit)} moved.`;
  if ("damage_added" in event) {
    return `${named(event.damage_added.unit)} took ${event.damage_added.amount} Damage.`;
  }
  if ("wound_applied" in event) {
    return `${named(event.wound_applied.unit)} took ${event.wound_applied.damage} Damage.`;
  }
  if ("model_removed" in event) return `${named(event.model_removed.unit)} lost a Model.`;
  if ("charge_declared" in event) {
    const { unit, targets } = event.charge_declared;
    return `${named(unit)} declares a Charge at ${targets.map(named).join(", ")}.`;
  }
  if ("charge_failed" in event) return `The Charge of ${named(event.charge_failed.unit)} failed.`;
  return null;
}

function gameLine(event: Event, { names, faces_hidden }: Telling): string | null {
  if ("dice_rolled" in event) return rollLine(event.dice_rolled, names, faces_hidden === true);
  if ("player_passed" in event) return `${names[event.player_passed.player]} passed.`;
  if ("victory_points_scored" in event) {
    const { player, amount, supply, marker } = event.victory_points_scored;
    const where =
      marker !== null
        ? ` at Mission Marker ${marker + 1}`
        : supply
          ? " for a destroyed Supply"
          : "";
    return `${names[player]} scored ${amount} VP${where}.`;
  }
  if ("round_started" in event) return `Round ${event.round_started.round} begins.`;
  if ("phase_started" in event) {
    const { phase } = event.phase_started;
    return `${phase.charAt(0).toUpperCase()}${phase.slice(1)} Phase begins.`;
  }
  if ("game_ended" in event) return endLine(event.game_ended, names);
  return null;
}

function rollLine(roll: Roll, names: [string, string], faces_hidden: boolean): string {
  const who = roll.player === null ? "" : `${names[roll.player]}, `;
  if (faces_hidden) return `${who}${rollLabel(roll.purpose)}.`;
  const passed = roll.results.filter((die) => succeeds(die, roll.target_number)).length;
  const word = passed === 1 ? "success" : "successes";
  const tally = roll.target_number === null ? "" : ` (${roll.target_number}+, ${passed} ${word})`;
  return `${who}${rollLabel(roll.purpose)}: ${roll.results.join(", ")}${tally}.`;
}

function endLine(result: GameResult, names: [string, string]): string {
  return result.winner === null ? "The game is a draw." : `${names[result.winner]} wins the game.`;
}
