import type { Settings } from "../gen/api";

/**
 * Whether settings read from the server replace the local ones. Not when a local change is unsent
 * or in flight (it is newer), and not for the reply to our own write (it can trail a newer change).
 */
export function adoptServerSettings(args: {
  server: Settings;
  last_sent: Settings | null;
  unsent: boolean;
}): boolean {
  if (args.unsent) return false;
  return JSON.stringify(args.server) !== JSON.stringify(args.last_sent);
}
