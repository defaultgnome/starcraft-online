import type { Settings } from "../gen/api";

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
  controls: { ruler: "Tab", line_of_sight: "KeyS", grid: "KeyG", effects: "KeyE", zones: "KeyZ" },
  gameplay: {
    always_show_reserve: false,
    always_show_killed: false,
    show_dice_rolls: true,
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
export function readSettings(stored: string | null): Settings {
  let value: unknown = null;
  try {
    value = JSON.parse(stored ?? "null");
  } catch {
    // Bad JSON is the same as nothing stored.
  }
  const root = fieldsOf(value);
  const defaults = settings_default;
  const video = section(defaults.video, root.video);
  return {
    theme: oneOf(["terran", "zerg", "protoss"], root.theme, defaults.theme),
    reduced_motion: section(defaults, root).reduced_motion,
    audio: section(defaults.audio, root.audio),
    video: {
      ...video,
      effects: oneOf(["full", "subtle", "off"], video.effects, defaults.video.effects),
      hover_data: oneOf(["full", "minimal"], video.hover_data, defaults.video.hover_data),
    },
    controls: section(defaults.controls, root.controls),
    gameplay: section(defaults.gameplay, root.gameplay),
  };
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
