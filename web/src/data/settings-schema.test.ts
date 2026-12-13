import { expect, test } from "vitest";
import { mergeSettings, readSettings, settings_default } from "./settings-schema";

test("the old faction key seeds the theme only when no settings are stored", () => {
  expect(readSettings(null, "zerg").theme).toBe("zerg");
  expect(readSettings(null, "orc").theme).toBe("terran");
  expect(readSettings(JSON.stringify({ theme: "protoss" }), "zerg").theme).toBe("protoss");
  expect(readSettings("{oops", "zerg").theme).toBe("terran");
});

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

test("numbers and key codes outside the server's limits fall back", () => {
  const read = readSettings(
    JSON.stringify({
      audio: { master_percent: 101, game_percent: -1, music_percent: 2.5, speech_percent: 0 },
      video: { game_speed_percent: 24, hover_delay_ms: 2001 },
      controls: { ruler: "K".repeat(25), grid: "K\u00e9", line_of_sight: "K".repeat(24) },
    }),
  );
  expect(read.audio).toEqual({ ...settings_default.audio, speech_percent: 0 });
  expect(read.video).toEqual(settings_default.video);
  expect(read.controls).toEqual({ ...settings_default.controls, line_of_sight: "K".repeat(24) });
});

test("dice stay 1.7 s by default, and between 0 and 2 s", () => {
  const stored = (dice_hold_ms: number) =>
    readSettings(JSON.stringify({ gameplay: { dice_hold_ms } })).gameplay.dice_hold_ms;
  expect(settings_default.gameplay.dice_hold_ms).toBe(1700);
  expect(stored(0)).toBe(0);
  expect(stored(2000)).toBe(2000);
  expect(stored(2001)).toBe(1700);
  expect(stored(-1)).toBe(1700);
});

test("a stored binding on a turn key reads as unbound", () => {
  const read = readSettings(JSON.stringify({ controls: { ruler: "Comma", grid: "Period" } }));
  expect(read.controls).toEqual({ ...settings_default.controls, ruler: "", grid: "" });
});

test("a patch changes only what it names", () => {
  const next = mergeSettings(settings_default, { gameplay: { instant_dice: true } });
  expect(next.gameplay).toEqual({ ...settings_default.gameplay, instant_dice: true });
  expect(next.audio).toEqual(settings_default.audio);
  expect(settings_default.gameplay.instant_dice).toBe(false);
});
