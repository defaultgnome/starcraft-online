import { expect, test } from "vitest";
import { mergeSettings, readSettings, settings_default } from "./settings-schema";

test("nothing stored or bad JSON gives the defaults", () => {
  expect(readSettings(null)).toEqual(settings_default);
  expect(readSettings("{oops")).toEqual(settings_default);
  expect(readSettings("[1]")).toEqual(settings_default);
});

test("good fields are kept, bad ones fall back, unknown ones are dropped", () => {
  const read = readSettings(
    JSON.stringify({
      theme: "zerg",
      reduced_motion: "yes",
      audio: { master_percent: 10, music_percent: null },
      video: { effects: "sparkly", hover_delay_ms: 500 },
      extra: 1,
    }),
  );
  expect(read).toEqual({
    ...settings_default,
    theme: "zerg",
    audio: { ...settings_default.audio, master_percent: 10 },
    video: { ...settings_default.video, hover_delay_ms: 500 },
  });
});

test("a patch changes only what it names", () => {
  const next = mergeSettings(settings_default, { gameplay: { instant_dice: true } });
  expect(next.gameplay).toEqual({ ...settings_default.gameplay, instant_dice: true });
  expect(next.audio).toEqual(settings_default.audio);
  expect(settings_default.gameplay.instant_dice).toBe(false);
});
