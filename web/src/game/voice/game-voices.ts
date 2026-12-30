/** The committed clips, said on the page's audio context at the player's volume. */
import { byId } from "../../data/ids";
import { settings } from "../../data/settings";
import type { Event, GameView } from "../../gen/engine";
import { audioContext, gameVolume } from "../play/turn-sound";
import { eventVoices } from "./event-voices";
import { voiceLine } from "./voice-lines";
import { createVoicePlayer } from "./voice-player";

// One for the page: a line's rotation is shared by both seats and goes on from game to game.
const say = createVoicePlayer({
  lookup: voiceLine,
  context: audioContext,
  gain: () => gameVolume(settings().audio),
});

export function saySelected(view: GameView, unit: number): void {
  const profile = byId(view.units, unit)?.profile;
  if (profile !== undefined) say(profile, "select");
}

export function sayEvents(events: Event[], view: GameView, from: GameView | undefined): void {
  for (const { profile, action } of eventVoices(events, view, from)) say(profile, action);
}
