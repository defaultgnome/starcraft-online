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
  return envelope as LobbyEnvelope;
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
