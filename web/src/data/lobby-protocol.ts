import type { LobbyEnvelope } from "../gen/api";
import { keys } from "./keys";

const reconnect_delay_first_ms = 1000;
/** Soft limit: a long outage retries at this pace. */
const reconnect_delay_ms_max = 30_000;

const message_types: Record<LobbyEnvelope["type"], true> = {
  snapshot: true,
  table_upserted: true,
  table_removed: true,
  table_started: true,
  online: true,
};

export function backoffDelay_ms(attempt: number): number {
  return Math.min(reconnect_delay_first_ms * 2 ** attempt, reconnect_delay_ms_max);
}

/** `null` for anything that is not a lobby message we know. */
export function parseLobbyMessage(text: string): LobbyEnvelope | null {
  let value: unknown;
  try {
    value = JSON.parse(text);
  } catch {
    return null;
  }
  if (typeof value !== "object" || value === null) return null;
  const { channel, type, payload } = value as Record<string, unknown>;
  if (channel !== "lobby") return null;
  if (typeof type !== "string" || !Object.hasOwn(message_types, type)) return null;
  if (typeof payload !== "object" || payload === null) return null;
  return value as LobbyEnvelope;
}

/** The queries a message makes out of date. */
export function staleKeys(message: LobbyEnvelope): (readonly unknown[])[] {
  switch (message.type) {
    case "snapshot":
    case "table_upserted":
    case "table_removed":
    case "table_started":
      return [keys.tables];
    case "online":
      return [];
  }
}
