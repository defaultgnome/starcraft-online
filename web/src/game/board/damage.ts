// Damage on the board: the number that floats up when a Unit takes it, and the marker its Base
// keeps. Damage is a Unit's one pool, so one Model stands for it: the last Leading Model.
import { byId } from "../../data/ids";
import type { Decision, Event, GameView, Point, Unit } from "../../gen/engine";
import { baseReach } from "./base-shape";

export interface DamageFloat {
  unit: number;
  amount: number;
  at: Point;
  /** How far the Base under it reaches, 1/100 inch. */
  reach: number;
  started_ms: number;
  duration_ms: number;
}

/** Each Unit's last Leading Model, by index. A Unit not listed has its first. */
export type Leaders = ReadonlyMap<number, number>;

export interface Marks {
  floats: DamageFloat[];
  leaders: Leaders;
}

export const no_marks: Marks = { floats: [], leaders: new Map() };

export function floatRunning(float: DamageFloat, now_ms: number): boolean {
  return now_ms - float.started_ms < float.duration_ms;
}

export interface Dealing {
  /** The view after the events, and the one before: a destroyed Unit stood there. */
  view: GameView;
  from: GameView;
  leaders: Leaders;
  now_ms: number;
  duration_ms: number;
}

/** The numbers in the air after `events`: one a Unit, so never more than there are Units. */
export function floatsAfter(
  running: readonly DamageFloat[],
  events: readonly Event[],
  { view, from, leaders, now_ms, duration_ms }: Dealing,
): DamageFloat[] {
  const floats = new Map(
    running.filter((one) => floatRunning(one, now_ms)).map((one) => [one.unit, one]),
  );
  for (const event of events) {
    if (!("damage_dealt" in event)) continue;
    const { unit, amount } = event.damage_dealt;
    const models = [view, from]
      .map((each) => byId(each.units, unit)?.models)
      .find((each) => each !== undefined && each.length > 0);
    const model = models?.[leaders.get(unit) ?? 0] ?? models?.[0];
    if (!model) continue;
    const total = (floats.get(unit)?.amount ?? 0) + amount;
    const at = model.position;
    const reach = baseReach(model.base);
    floats.set(unit, { unit, amount: total, at, reach, started_ms: now_ms, duration_ms });
  }
  return [...floats.values()];
}

// ponytail: a RESPAWNed Model slipping in before the leader is not followed; the view would have
// to carry the Leading Model for that, and for the marker to survive a reload.
export function leadersAfter(held: Leaders, events: readonly Event[]): Leaders {
  const leaders = new Map(held);
  for (const event of events) {
    if ("leading_model_moved" in event) {
      leaders.set(event.leading_model_moved.unit, event.leading_model_moved.model);
    } else if ("model_removed" in event) {
      const { unit, model } = event.model_removed;
      const leader = leaders.get(unit);
      if (leader === model) leaders.delete(unit);
      else if (leader !== undefined && model < leader) leaders.set(unit, leader - 1);
    } else if ("unit_returned_to_reserves" in event) {
      leaders.delete(event.unit_returned_to_reserves.unit);
    }
  }
  return leaders;
}

export interface DamageMark {
  model: number;
  /** Hit Points lost, or what is left of a Shield that has taken all the Damage so far. */
  kind: "lost" | "shield";
  amount: number;
}

/**
 * `shield`: the Unit Card's. The first Model carries it, until that Model is removed.
 * `top`: the Decision being waited on. While it asks for this Unit's casualties, the Unit's
 * Damage is all still to be assigned, some of it to Models about to die, so nothing is marked.
 */
export function damageMarkOf(
  unit: Unit,
  shield: number | null,
  leader: number | undefined,
  top: Decision | undefined,
): DamageMark | null {
  if (unit.damage === 0) return null;
  if (top !== undefined && "casualties" in top && top.casualties.unit === unit.id) return null;
  const model = leader !== undefined && leader < unit.models.length ? leader : 0;
  const shielded = unit.first_model_removed ? 0 : (shield ?? 0);
  if (unit.damage <= shielded) return { model, kind: "shield", amount: shielded - unit.damage };
  return { model, kind: "lost", amount: unit.damage - shielded };
}
