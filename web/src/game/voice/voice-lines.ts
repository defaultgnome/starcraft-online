import type { UnitProfileId } from "../../gen/data";
import { type ClipName, parseClipName, type VoiceAction, voiceName } from "./clip-name.ts";

export type { VoiceAction };

export interface VoiceLine {
  /** Names the rotation: profiles that sound alike share one. */
  key: string;
  /** Never empty. */
  urls: readonly string[];
}

/** The clips a Unit says for an action, or null when it is silent. */
export type VoiceLookup = (profile: UnitProfileId, action: VoiceAction) => VoiceLine | null;

/**
 * A lookup over clips named as `clip-name.ts` says. `files` maps each file's path to its URL.
 * Variants are silent: they never borrow the voice of the unit they are a version of.
 */
export function voiceLines(files: Record<string, string>): VoiceLookup {
  const clips = Object.entries(files)
    .flatMap(([path, url]) => {
      const name = parseClipName(path.slice(path.lastIndexOf("/") + 1));
      return name === null ? [] : [{ ...name, url }];
    })
    .sort((a, b) => a.clip - b.clip);
  const lines = new Map<string, string[]>();
  for (const clip of clips) {
    const key = lineKey(clip.voice, clip.action);
    lines.set(key, [...(lines.get(key) ?? []), clip.url]);
  }
  return (profile, action) => {
    const key = lineKey(voiceName(profile), action);
    const urls = lines.get(key);
    return urls === undefined ? null : { key, urls };
  };
}

/**
 * The committed clips. A file added to `clips/` is picked up by the next build. Only URLs are
 * bundled (`no-inline` keeps a small clip out too): a clip is fetched when it is played.
 */
export const voiceLine: VoiceLookup = voiceLines(
  import.meta.glob<string>("./clips/*.mp3", {
    eager: true,
    import: "default",
    query: "?url&no-inline",
  }),
);

function lineKey(voice: ClipName["voice"], action: VoiceAction): string {
  return `${voice}.${action}`;
}
