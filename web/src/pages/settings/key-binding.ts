import type { SettingsControls } from "../../gen/api";

// The play keys are always these (H5): Space pass, Enter confirm, Escape cancel, Q/R cycle Units,
// comma and period turn what is staged.
const fixed_codes: readonly string[] = [
  "Space",
  "Escape",
  "Enter",
  "KeyQ",
  "KeyR",
  "Comma",
  "Period",
];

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
