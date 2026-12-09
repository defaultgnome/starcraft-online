import type { ArmyList } from "../../gen/api";

const blank_name = "Untitled";

export interface SavePlan {
  name: string;
  /** The list written into; absent to create one. */
  target: number | undefined;
  /** Other lists of the same name, deleted after the write. */
  doomed: number[];
  /** Whether another list would be overridden: the player is asked first. */
  asks: boolean;
}

/** A name holds one list. `id` is the list being edited, absent for a new one. */
export function savePlan(
  typed: string,
  id: number | undefined,
  lists: readonly ArmyList[],
): SavePlan {
  const name = typed.trim() || blank_name;
  const others = lists.filter((each) => each.name.trim() === name && each.id !== id);
  const target = id ?? others[0]?.id;
  const doomed = others.map((each) => each.id).filter((each) => each !== target);
  return { name, target, doomed, asks: others.length > 0 };
}
