// Two short tones when your turn arrives, made by WebAudio: there are no sound files.
import type { Settings } from "../../gen/api";

/** Loudness at full volumes. Soft. */
const peak_gain = 0.2;
const tone_s = 0.12;
const tones_hz = [660, 880];

let context: AudioContext | null = null;

/** The page's one context, or null before the first gesture. */
export function audioContext(): AudioContext | null {
  return context;
}

/** Master times game volume, 0 to 1. */
export function gameVolume(audio: Settings["audio"]): number {
  return (audio.master_percent * audio.game_percent) / 10_000;
}

/** A browser lets sound start only after a gesture: the context is made on the first press. */
export function armTurnSound(): () => void {
  const arm = () => {
    context ??= new AudioContext();
  };
  window.addEventListener("pointerdown", arm, { once: true });
  return () => window.removeEventListener("pointerdown", arm);
}

export function turnGain(audio: Settings["audio"], enabled: boolean): number {
  if (!enabled) return 0;
  return peak_gain * gameVolume(audio);
}

export function playTurnSound(settings: Settings): void {
  const gain = turnGain(settings.audio, settings.gameplay.turn_sound);
  if (context === null || gain === 0) return;
  for (const [at, hz] of tones_hz.entries()) {
    const tone = context.createOscillator();
    const volume = context.createGain();
    tone.frequency.value = hz;
    volume.gain.value = gain;
    tone.connect(volume).connect(context.destination);
    const start_s = context.currentTime + at * tone_s;
    tone.start(start_s);
    tone.stop(start_s + tone_s);
  }
}
