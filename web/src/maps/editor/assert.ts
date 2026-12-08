// Invariant checks. A failed one is a bug, never bad player input.

export function assert(condition: boolean, message: string): asserts condition {
  if (!condition) throw new Error(`assertion failed: ${message}`);
}

/** `items[index]`, which must exist (the project reads arrays with `noUncheckedIndexedAccess`). */
export function at<T>(items: readonly T[], index: number): T {
  const item = items[index];
  assert(item !== undefined, `index ${index} of ${items.length}`);
  return item;
}

/** `items[index]` with the index taken modulo the length: the cyclic neighbour of a vertex. */
export function cyclic<T>(items: readonly T[], index: number): T {
  assert(items.length > 0, "cyclic of an empty list");
  return at(items, ((index % items.length) + items.length) % items.length);
}
