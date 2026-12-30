import { afterEach, describe, expect, it, vi } from "vitest";
import { settings_default } from "../../data/settings-schema.ts";
import { voiceLines } from "./voice-lines.ts";
import { createVoicePlayer, voiceGain, voices_playing_max } from "./voice-player.ts";

const lines = voiceLines({
  "./clips/marine.select.1.mp3": "/a.mp3",
  "./clips/marine.select.2.mp3": "/b.mp3",
});

afterEach(() => vi.restoreAllMocks());

/** A context that records what starts, at which volume. */
function fakeContext() {
  const started: { clip: string; gain: number; end(): void }[] = [];
  const context = {
    destination: {},
    state: "running" as AudioContextState,
    resume: vi.fn(async () => {}),
    decodeAudioData: async (data: ArrayBuffer) => new TextDecoder().decode(data),
    createGain: () => ({ gain: { value: 1 }, connect: (next: unknown) => next }),
    createBufferSource() {
      let volume = { gain: { value: 1 } };
      const source = {
        buffer: "",
        onended: null as (() => void) | null,
        connect(next: typeof volume) {
          volume = next;
          return next as unknown as { connect(to: unknown): void };
        },
        start: () =>
          started.push({
            clip: source.buffer,
            gain: volume.gain.value,
            end: () => source.onended?.(),
          }),
      };
      return source;
    },
  };
  return { started, fake: context, context: context as unknown as AudioContext };
}

function setup({ lookup = lines, gain = 0.5, ready = true } = {}) {
  const { started, context, fake } = fakeContext();
  const load = vi.fn(async (url: string) => new TextEncoder().encode(url).buffer as ArrayBuffer);
  const say = createVoicePlayer({
    lookup,
    context: () => (ready ? context : null),
    gain: () => gain,
    load,
  });
  return { say, load, started, fake };
}

const settled = () => new Promise((resolve) => setTimeout(resolve));

describe("voice player", () => {
  it("plays the line's clips in turn at the volume, loading each once", async () => {
    const { say, load, started } = setup();
    for (let i = 0; i < 3; i++) {
      say("marine", "select");
      await settled();
    }
    expect(started.map((one) => one.clip)).toEqual(["/a.mp3", "/b.mp3", "/a.mp3"]);
    expect(started[0]?.gain).toBe(0.5);
    expect(load).toHaveBeenCalledTimes(2);
  });

  it("asks for nothing without clips, at zero volume or before a gesture", async () => {
    for (const each of [setup({ lookup: voiceLines({}) }), setup({ gain: 0 })]) {
      each.say("marine", "select");
      await settled();
      expect(each.load).not.toHaveBeenCalled();
    }
    const unarmed = setup({ ready: false });
    unarmed.say("marine", "select");
    expect(unarmed.load).not.toHaveBeenCalled();
  });

  it("drops a line while too many are still being said", async () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const { say, started } = setup();
    for (let i = 0; i <= voices_playing_max; i++) say("marine", "select");
    await settled();
    expect(started).toHaveLength(voices_playing_max);
    started[0]?.end();
    say("marine", "select");
    await settled();
    expect(started).toHaveLength(voices_playing_max + 1);
  });

  it("says nothing on a context that is not running, and asks it to resume", async () => {
    const { say, load, started, fake } = setup();
    fake.state = "suspended";
    fake.resume.mockRejectedValue(new Error("not allowed"));
    for (let i = 0; i <= voices_playing_max; i++) say("marine", "select");
    await settled();
    expect(load).not.toHaveBeenCalled();
    expect(fake.resume).toHaveBeenCalled();
    fake.state = "running";
    // No slot and no place in the rotation was taken.
    say("marine", "select");
    await settled();
    expect(started.map((one) => one.clip)).toEqual(["/a.mp3"]);
  });

  it("drops a line whose context stops running while its clip loads", async () => {
    const { say, started, fake } = setup();
    for (let i = 0; i < voices_playing_max; i++) say("marine", "select");
    fake.state = "suspended";
    await settled();
    expect(started).toEqual([]);
    fake.state = "running";
    for (let i = 0; i < voices_playing_max; i++) say("marine", "select");
    await settled();
    expect(started).toHaveLength(voices_playing_max);
  });

  it("survives a clip that fails to load, and tries it again later", async () => {
    const warn = vi.spyOn(console, "warn").mockImplementation(() => {});
    const { say, load, started } = setup();
    load.mockRejectedValueOnce(new Error("offline"));
    for (let i = 0; i < 3; i++) {
      say("marine", "select");
      await settled();
    }
    expect(warn).toHaveBeenCalled();
    expect(started.map((one) => one.clip)).toEqual(["/b.mp3", "/a.mp3"]);
    expect(load).toHaveBeenCalledTimes(3);
  });
});

describe("voice volume", () => {
  const at = (master_percent: number, game_percent: number, speech_percent: number) =>
    voiceGain({ ...settings_default.audio, master_percent, game_percent, speech_percent });

  it("is master times unit speech", async () => {
    const { say, started } = setup({ gain: at(50, 100, 50) });
    say("marine", "select");
    await settled();
    expect(started[0]?.gain).toBe(0.25);
  });

  it("is silent at speech 0 or master 0, and loads nothing", async () => {
    for (const gain of [at(100, 100, 0), at(0, 100, 100)]) {
      const { say, load } = setup({ gain });
      say("marine", "select");
      await settled();
      expect(load).not.toHaveBeenCalled();
    }
  });

  it("speaks with the game volume at 0", async () => {
    const { say, started } = setup({ gain: at(100, 0, 100) });
    say("marine", "select");
    await settled();
    expect(started).toHaveLength(1);
  });
});
