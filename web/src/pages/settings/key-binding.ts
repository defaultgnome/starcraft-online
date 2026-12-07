import type { SettingsControls } from "../../gen/api";

// Space passes and Escape cancels, always.
const fixed_codes: readonly string[] = ["Space", "Escape"];

/** What the key cap says for a `KeyboardEvent.code`. */
export function keyLabel(code: string): string {
  return code.replace(/^(Key|Digit|Arrow)(?=.)/, "").replace(/(?<=[a-z])(?=[A-Z0-9])/g, " ");
}

/** The controls with `action` on `code`, swapping with its holder; `null` if refused. */
export function rebind(
  controls: SettingsControls,
  action: keyof SettingsControls,
  code: string,
): SettingsControls | null {
  if (code === "" || fixed_codes.includes(code)) return null;
  const next = { ...controls };
  for (const other of Object.keys(next) as (keyof SettingsControls)[]) {
    if (next[other] === code) next[other] = controls[action];
  }
  next[action] = code;
  return next;
}
