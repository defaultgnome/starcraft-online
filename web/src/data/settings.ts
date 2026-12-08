import { type QueryClient, useQueryClient } from "@tanstack/solid-query";
import { createEffect, createSignal, deep, onSettled } from "solid-js";
import type { Me, MeUpdate, Settings } from "../gen/api";
import { keys } from "./keys";
import { useUpdateMe } from "./mutations";
import { createSerial } from "./serial";
import { useSession } from "./session";
import { mergeSettings, readSettings, type SettingsPatch } from "./settings-schema";
import { adoptServerSettings } from "./settings-sync";

const storage_key = "sc.settings";
const push_delay_ms = 500;

// The newest value, readable before the signal flushes.
let newest = readSettings(stored(), takeLegacyFaction());
const [current, setCurrent] = createSignal<Settings>(newest);
paintMotion(newest);
paintTheme(newest);
let schedule: (() => void) | null = null;
let push_timer: ReturnType<typeof setTimeout> | undefined;
// Writes of `Me` go one at a time, each built from the newest state when its turn comes: a slow
// reply cannot revert a newer change, and two writers cannot send different snapshots.
const writes = createSerial();
let last_sent: Settings | null = null;

export const settings = current;

/** The only writer: stored locally at once, sent to the server shortly after. */
export function updateSettings(patch: SettingsPatch): void {
  save(mergeSettings(newest, patch));
  clearTimeout(push_timer);
  push_timer = setTimeout(() => {
    push_timer = undefined;
    schedule?.();
  }, push_delay_ms);
}

/** Writes the signed-in user's `Me` with the newest settings; rejects when signed out. */
function sendMe(
  client: QueryClient,
  update_me: ReturnType<typeof useUpdateMe>,
  username?: string,
): Promise<unknown> {
  return writes.run(async () => {
    const me = client.getQueryData<Me | null>(keys.me);
    if (!me) throw new Error("Sign in to save this.");
    const body: MeUpdate = {
      username: username ?? me.username,
      icon_id: me.icon_id,
      settings: newest,
    };
    // Set before the write and kept if it fails: the server may hold this value, and a read that
    // equals it is then not adopted (it is ours). The next adoption of a server value clears it.
    last_sent = newest;
    await update_me.mutate(body);
  });
}

/** Renames the signed-in user, ordered with the settings writes. */
export function useRename() {
  const client = useQueryClient();
  const update_me = useUpdateMe();
  return {
    save: (username: string) => sendMe(client, update_me, username),
    pending: () => update_me.isPending,
  };
}

/**
 * Call once, in the app shell. Server settings win when `me` loads; local changes are sent back
 * while signed in. Signed out, the faction picked here stays in this browser.
 */
export function useSettingsSync(): void {
  const session = useSession();
  const client = useQueryClient();
  const update_me = useUpdateMe();

  onSettled(() => {
    schedule = () => {
      // Signed out, the settings stay in this browser.
      if (!client.getQueryData<Me | null>(keys.me)) return;
      sendMe(client, update_me).catch(() => {
        // The mutation cache shows the reason.
      });
    };
    return () => {
      schedule = null;
    };
  });
  createEffect(
    () => {
      const user = session.user();
      // Query data is a store: take a plain copy to keep and to store.
      return user && { id: user.id, settings: deep(user.settings) };
    },
    (server, before) => {
      if (!server) return;
      if (server.id !== before?.id) last_sent = null;
      const unsent = push_timer !== undefined || writes.busy();
      if (!adoptServerSettings({ server: server.settings, last_sent, unsent })) return;
      save(server.settings);
      // Adopted: later values from the server are news again, even one equal to the last sent.
      last_sent = null;
    },
  );
}

function save(next: Settings): void {
  newest = next;
  setCurrent(next);
  paintMotion(next);
  paintTheme(next);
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

// On <html> so dialogs, popovers and body inherit the theme tokens.
function paintTheme(next: Settings): void {
  document.documentElement.className = `sc ${next.theme}`;
}

// The faction once had its own key; read it once, then drop it.
function takeLegacyFaction(): string | null {
  try {
    const legacy = localStorage.getItem("sc.faction");
    if (legacy !== null) localStorage.removeItem("sc.faction");
    return legacy;
  } catch {
    return null;
  }
}

function stored(): string | null {
  try {
    return localStorage.getItem(storage_key);
  } catch {
    return null;
  }
}
