/** An id from a URL segment, or `null` when it is not one: such a page asks the server nothing. */
export function parseId(text: string | undefined): number | null {
  if (text === undefined || !/^[0-9]+$/.test(text)) return null;
  const id = Number(text);
  return Number.isSafeInteger(id) && id > 0 ? id : null;
}

/**
 * The item with this id, or `undefined` when none has it. `id` is any value: a raw string from a
 * select or the URL is looked up the same way.
 */
export function byId<T extends { readonly id: unknown }>(
  items: readonly T[],
  id: unknown,
): T | undefined {
  return items.find((item) => item.id === id);
}

/** The name of the item with this id, or `undefined` when none has it. */
export function nameOf<T extends { readonly id: unknown; readonly name: string }>(
  items: readonly T[],
  id: unknown,
): string | undefined {
  return byId(items, id)?.name;
}
