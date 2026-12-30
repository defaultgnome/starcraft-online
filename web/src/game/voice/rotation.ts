import type { VoiceLine } from "./voice-lines.ts";

/** The clip to play next for a line: each key goes round its clips, whichever seat asks. */
export function createRotation(): (line: VoiceLine) => string {
  const places = new Map<string, number>();
  return ({ key, urls }) => {
    const place = places.get(key) ?? 0;
    places.set(key, (place + 1) % urls.length);
    return urls[place % urls.length] as string;
  };
}
