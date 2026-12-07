import { ApiError } from "../../data/errors";

// Mutation errors are typed `Error`; only an `ApiError` can name a field.
const fieldOf = (error: Error | null) => (error instanceof ApiError ? error.field : null);

export function fieldError(error: Error | null, field: string): string | undefined {
  return fieldOf(error) === field ? error?.message : undefined;
}

/** What no field of the form shows, or `null`. */
export function formError(error: Error | null, fields: readonly string[]): string | null {
  const field = fieldOf(error);
  if (!error || (field !== null && fields.includes(field))) return null;
  return error.message;
}

/** A signed-in player's Discord failure comes back to the account settings. */
export function linkFailure(search: string): string | null {
  const code = new URLSearchParams(search).get("failure");
  if (code === null) return null;
  if (code === "conflict") return "That Discord account is linked to another player.";
  if (code === "unavailable") return "Discord is not available.";
  return "Linking Discord failed. Try again.";
}

/** The Discord callback returns here with `?failure=<FailureCode>`. */
export function discordFailure(search: string): string | null {
  const code = new URLSearchParams(search).get("failure");
  if (code === null) return null;
  if (code === "unavailable") return "Discord sign-in is not available.";
  return "Discord sign-in failed. Try again.";
}
