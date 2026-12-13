import { parseFaction } from "../ui/values";
import type { Settings } from "../gen/api";
import {
  settings_dice_hold_ms_max,
  settings_game_speed_percent_max,
  settings_game_speed_percent_min,
  settings_hover_delay_ms_max,
  settings_key_code_bytes_max,
  settings_volume_percent_max,
} from "../gen/limits";

/** Mirrors the defaults in server/src/api.zig. */
export const settings_default: Settings = {
  theme: "terran",
  reduced_motion: false,
  audio: {
    master_percent: 80,
    game_percent: 100,
    interface_percent: 100,
    music_percent: 50,
    speech_percent: 100,
    abilities_percent: 100,
  },
  video: { game_speed_percent: 100, effects: "full", hover_data: "full", hover_delay_ms: 300 },
  // `effects` names a board tool no longer offered; kept while the server sends it.
  controls: { ruler: "Tab", line_of_sight: "KeyS", grid: "KeyG", effects: "KeyE", zones: "KeyZ" },
  gameplay: {
    always_show_reserve: false,
    always_show_killed: false,
    show_dice_rolls: true,
    dice_hold_ms: 1700,
    instant_dice: false,
    turn_sound: true,
  },
};

export interface SettingsPatch {
  theme?: Settings["theme"];
  reduced_motion?: boolean;
  audio?: Partial<Settings["audio"]>;
  video?: Partial<Settings["video"]>;
  controls?: Partial<Settings["controls"]>;
  gameplay?: Partial<Settings["gameplay"]>;
}

export function mergeSettings(base: Settings, patch: SettingsPatch): Settings {
  return {
    theme: patch.theme ?? base.theme,
    reduced_motion: patch.reduced_motion ?? base.reduced_motion,
    audio: { ...base.audio, ...patch.audio },
    video: { ...base.video, ...patch.video },
    controls: { ...base.controls, ...patch.controls },
    gameplay: { ...base.gameplay, ...patch.gameplay },
  };
}

/** Stored text is untrusted: every field that does not fit falls back to its default. */
export function readSettings(
  stored: string | null,
  legacy_faction: string | null = null,
): Settings {
  let value: unknown = null;
  try {
    value = JSON.parse(stored ?? "null");
  } catch {
    // Bad JSON is the same as nothing stored.
  }
  const root = fieldsOf(value);
  const defaults = settings_default;
  // The old `sc.faction` key seeds the theme only while no settings are stored.
  const theme_default = stored === null ? parseFaction(legacy_faction) : defaults.theme;
  return {
    theme: oneOf(["terran", "zerg", "protoss"], root.theme, theme_default),
    reduced_motion: section(defaults, root).reduced_motion,
    audio: readAudio(root.audio),
    video: readVideo(root.video),
    controls: readControls(root.controls),
    gameplay: readGameplay(root.gameplay),
  };
}

function readAudio(value: unknown): Settings["audio"] {
  const audio = section(settings_default.audio, value);
  for (const key of Object.keys(audio) as (keyof Settings["audio"])[]) {
    audio[key] = within(audio[key], 0, settings_volume_percent_max, settings_default.audio[key]);
  }
  return audio;
}

function readVideo(value: unknown): Settings["video"] {
  const video = section(settings_default.video, value);
  const defaults = settings_default.video;
  return {
    game_speed_percent: within(
      video.game_speed_percent,
      settings_game_speed_percent_min,
      settings_game_speed_percent_max,
      defaults.game_speed_percent,
    ),
    effects: oneOf(["full", "subtle", "off"], video.effects, defaults.effects),
    hover_data: oneOf(["full", "minimal"], video.hover_data, defaults.hover_data),
    hover_delay_ms: within(
      video.hover_delay_ms,
      0,
      settings_hover_delay_ms_max,
      defaults.hover_delay_ms,
    ),
  };
}

function readGameplay(value: unknown): Settings["gameplay"] {
  const gameplay = section(settings_default.gameplay, value);
  const { dice_hold_ms } = settings_default.gameplay;
  gameplay.dice_hold_ms = within(gameplay.dice_hold_ms, 0, settings_dice_hold_ms_max, dice_hold_ms);
  return gameplay;
}

// The play keys turn with these (R-192): a stored binding on one reads as unbound.
const turn_codes = ["Comma", "Period"];

function readControls(value: unknown): Settings["controls"] {
  const controls = section(settings_default.controls, value);
  for (const key of Object.keys(controls) as (keyof Settings["controls"])[]) {
    const code = controls[key];
    const fits = code.length <= settings_key_code_bytes_max && /^[\x20-\x7e]*$/.test(code);
    if (!fits) controls[key] = settings_default.controls[key];
    else if (turn_codes.includes(code)) controls[key] = "";
  }
  return controls;
}

/** The server's numbers are unsigned integers. */
function within(value: number, min: number, max: number, fallback: number): number {
  return Number.isInteger(value) && value >= min && value <= max ? value : fallback;
}

function fieldsOf(value: unknown): Record<string, unknown> {
  const is_object = typeof value === "object" && value !== null && !Array.isArray(value);
  return is_object ? (value as Record<string, unknown>) : {};
}

/** The default's keys, each taking the stored value only when its type matches. */
function section<T extends object>(defaults: T, value: unknown): T {
  const fields = fieldsOf(value);
  const entries = Object.entries(defaults).map(([key, fallback]) => {
    const found = fields[key];
    return [key, typeof found === typeof fallback ? found : fallback];
  });
  return Object.fromEntries(entries) as T;
}

function oneOf<T extends string>(allowed: readonly T[], value: unknown, fallback: T): T {
  return allowed.find((candidate) => candidate === value) ?? fallback;
}
