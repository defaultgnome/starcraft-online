import { useQueryClient } from "@tanstack/solid-query";
import { createEffect, createSignal, deep, onSettled } from "solid-js";
import type { Me, MeUpdate, Settings } from "../gen/api";
import { setFaction } from "../theme";
import { keys } from "./keys";
import { useUpdateMe } from "./mutations";
import { mergeSettings, readSettings, type SettingsPatch } from "./settings-schema";
import { useSession } from "./session";

const storage_key = "sc.settings";
const push_delay_ms = 500;

// The newest value, readable before the signal flushes.
let newest = readSettings(stored());
const [current, setCurrent] = createSignal<Settings>(newest);
paintMotion(newest);
let push: ((settings: Settings) => void) | null = null;
let push_timer: ReturnType<typeof setTimeout> | undefined;

export const settings = current;

/** The only writer: stored locally at once, sent to the server shortly after. */
export function updateSettings(patch: SettingsPatch): void {
  save(mergeSettings(newest, patch));
  if (patch.theme) setFaction(patch.theme);
  clearTimeout(push_timer);
  push_timer = setTimeout(() => {
    push_timer = undefined;
    push?.(newest);
  }, push_delay_ms);
}

/**
 * Call once, in the app shell. Server settings win when `me` loads; local changes are sent back
 * while signed in. Signed out, the faction picked in theme.ts is left alone.
 */
export function useSettingsSync(): void {
  const session = useSession();
  const client = useQueryClient();
  const update_me = useUpdateMe();

  onSettled(() => {
    push = (next) => {
      const me = client.getQueryData<Me | null>(keys.me);
      if (!me) return;
      const body: MeUpdate = { username: me.username, icon_id: me.icon_id, settings: next };
      update_me.mutate(body);
    };
    return () => {
      push = null;
    };
  });
  createEffect(
    () => {
      const server = session.user()?.settings;
      // Query data is a store: take a plain copy to keep and to store.
      return server && deep(server);
    },
    (server) => {
      // An unsent local change is newer than what the server holds.
      if (!server || push_timer !== undefined) return;
      save(server);
      setFaction(server.theme);
    },
  );
}

function save(next: Settings): void {
  newest = next;
  setCurrent(next);
  paintMotion(next);
  try {
    localStorage.setItem(storage_key, JSON.stringify(next));
  } catch {
    // Storage blocked or full: the settings still apply to this tab and to the account.
  }
}

// styles/index.css stops animation under this attribute, as under the system preference.
function paintMotion(next: Settings): void {
  document.documentElement.toggleAttribute("data-reduced-motion", next.reduced_motion);
}

function stored(): string | null {
  try {
    return localStorage.getItem(storage_key);
  } catch {
    return null;
  }
}
