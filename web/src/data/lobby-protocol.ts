import type { LobbyEnvelope } from "../gen/api";
import { keys } from "./keys";
import type { Envelope } from "./socket";

const message_types: Record<LobbyEnvelope["type"], true> = {
  snapshot: true,
  table_upserted: true,
  table_removed: true,
  table_started: true,
  online: true,
};

/** `null` for anything that is not a lobby message we know. */
export function lobbyMessageOf(envelope: Envelope): LobbyEnvelope | null {
  if (envelope.channel !== "lobby") return null;
  if (!Object.hasOwn(message_types, envelope.type)) return null;
  return hasFields(envelope) ? (envelope as LobbyEnvelope) : null;
}

// The fields the lobby channel reads: checked at the trust boundary.
function hasFields(envelope: Envelope): boolean {
  const payload = envelope.payload as Record<string, unknown>;
  switch (envelope.type) {
    case "snapshot":
      return (
        typeof payload.online_count === "number" &&
        Array.isArray(payload.tables) &&
        (payload.started === null || isStarted(payload.started))
      );
    case "online":
      return typeof payload.count === "number";
    case "table_started":
      return isStarted(payload);
    default:
      return true;
  }
}

function isStarted(value: unknown): boolean {
  if (typeof value !== "object" || value === null) return false;
  const { game_id, table_id } = value as Record<string, unknown>;
  return typeof game_id === "number" && typeof table_id === "number";
}

/** The queries a message makes out of date. */
export function staleKeys(message: LobbyEnvelope): (readonly unknown[])[] {
  switch (message.type) {
    // A snapshot follows a reconnect and a start makes a game: both may change the banner.
    case "snapshot":
    case "table_started":
      return [keys.tables, keys.active_game, keys.games];
    case "table_upserted":
    case "table_removed":
      return [keys.tables];
    case "online":
      return [];
  }
}
