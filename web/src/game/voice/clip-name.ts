/**
 * The names of voice clip files. The lookup, the importer and the tests read them by this one rule.
 * Only type imports: `scripts/import-unit-voices.mjs` runs this file in Node.
 */
import type { UnitProfileId } from "../../gen/data";

export type VoiceAction = "select" | "move" | "attack" | "death";

export interface ClipName {
  /** A Unit Card id, or the name profiles that sound alike share. */
  voice: string;
  action: VoiceAction;
  clip: number;
}

const shared_voices: Partial<Record<UnitProfileId, string>> = {
  nova_assault: "nova",
  nova_stealth: "nova",
};

/** `<voice>.<action>.<number>.mp3`, lower case, the number without leading zeros. */
const clip_name = /^([a-z0-9_]+)\.(select|move|attack|death)\.([1-9]\d*)\.mp3$/;

/** The voice a Unit Card speaks with. */
export function voiceName(profile: string): string {
  return shared_voices[profile as UnitProfileId] ?? profile;
}

/** The voices a file may be named after, from the Unit Card ids of the Content Data. */
export function voiceNames(profiles: readonly string[]): Set<string> {
  return new Set(profiles.map(voiceName));
}

export function parseClipName(name: string): ClipName | null {
  const [, voice, action, clip] = clip_name.exec(name) ?? [];
  if (voice === undefined) return null;
  return { voice, action: action as VoiceAction, clip: Number(clip) };
}

/** Why `name` is not a clip the game would ever play, or null when it is one. */
export function clipNameError(name: string, voices: ReadonlySet<string>): string | null {
  const parsed = parseClipName(name);
  if (parsed === null) return "not <unit>.<action>.<number>.mp3";
  return voices.has(parsed.voice) ? null : `unknown unit ${parsed.voice}`;
}
