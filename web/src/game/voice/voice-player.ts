/** Says a Unit's lines: a clip is fetched when first played, and decoded once. */
import type { Settings } from "../../gen/api";
import type { UnitProfileId } from "../../gen/data";
import { reportOnce } from "../play/report-once.ts";
import type { VoiceAction } from "./clip-name.ts";
import { createRotation } from "./rotation.ts";
import type { VoiceLookup } from "./voice-lines.ts";

/** Soft limit on lines loading or sounding at once: a further one is dropped. */
export const voices_playing_max = 4;

const reportVoicesFull = reportOnce(
  `Voices: ${voices_playing_max} are already speaking, further lines are dropped.`,
);
const reportNotResumed = reportOnce("Voices: the sound could not be resumed.");
const reportClipFailed = reportOnce("Voices: a clip could not be loaded or played.");

/** Master times unit speech volume, 0 to 1. */
export function voiceGain(audio: Settings["audio"]): number {
  return (audio.master_percent * audio.speech_percent) / 10_000;
}

export interface VoicePlayerOptions {
  lookup: VoiceLookup;
  /** Null until the browser lets sound start. */
  context: () => AudioContext | null;
  /** 0 to 1; at 0 nothing is loaded. */
  gain: () => number;
  load?: (url: string) => Promise<ArrayBuffer>;
}

export function createVoicePlayer({ lookup, context, gain, load = fetched }: VoicePlayerOptions) {
  const next = createRotation();
  // Bounded by the number of clip files.
  const decoded = new Map<string, Promise<AudioBuffer>>();
  let playing = 0;
  const bufferOf = (audio: AudioContext, url: string) => {
    let buffer = decoded.get(url);
    if (buffer === undefined) {
      buffer = load(url).then((data) => audio.decodeAudioData(data));
      decoded.set(url, buffer);
    }
    return buffer;
  };
  const play = async (audio: AudioContext, url: string, volume_gain: number) => {
    try {
      const source = audio.createBufferSource();
      source.buffer = await bufferOf(audio, url);
      // It stopped while the clip loaded: a start now would sound whenever it resumes.
      if (audio.state !== "running") {
        playing--;
        return;
      }
      const volume = audio.createGain();
      volume.gain.value = volume_gain;
      source.connect(volume).connect(audio.destination);
      source.onended = () => void playing--;
      source.start();
    } catch (cause) {
      // Forgotten, so a later line asks for it again.
      decoded.delete(url);
      playing--;
      reportClipFailed();
      console.debug(url, cause);
    }
  };
  return (profile: UnitProfileId, action: VoiceAction): void => {
    const line = lookup(profile, action);
    const audio = context();
    const volume_gain = gain();
    if (line === null || audio === null || volume_gain === 0) return;
    // A stopped context ends nothing, so a line started on it would hold its slot.
    if (audio.state !== "running") {
      wake(audio);
      return;
    }
    if (playing >= voices_playing_max) {
      reportVoicesFull();
      return;
    }
    playing++;
    void play(audio, next(line), volume_gain);
  };
}

/** Asks a stopped context to run again, for the lines after this one. */
function wake(audio: AudioContext): void {
  audio.resume().catch(reportNotResumed);
}

async function fetched(url: string): Promise<ArrayBuffer> {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`${url}: ${response.status}`);
  return response.arrayBuffer();
}
