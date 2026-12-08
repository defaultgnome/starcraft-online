/** An id from a URL segment, or `null` when it is not one: such a page asks the server nothing. */
export function parseId(text: string | undefined): number | null {
  if (text === undefined || !/^[0-9]+$/.test(text)) return null;
  const id = Number(text);
  return Number.isSafeInteger(id) && id > 0 ? id : null;
}
