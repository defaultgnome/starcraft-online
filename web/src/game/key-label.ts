/** What the key cap says for a `KeyboardEvent.code`. */
export function keyLabel(code: string): string {
  return code.replace(/^(Key|Digit|Arrow)(?=.)/, "").replace(/(?<=[a-z])(?=[A-Z0-9])/g, " ");
}
