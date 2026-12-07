/** What linking Discord came back to the account settings with. */
export function linkNotice(search: string): { message: string; kind: "ok" | "error" } | null {
  const query = new URLSearchParams(search);
  if (query.get("discord") === "linked") return { message: "Discord linked.", kind: "ok" };
  const failure = linkFailure(query.get("failure"));
  return failure === null ? null : { message: failure, kind: "error" };
}

function linkFailure(code: string | null): string | null {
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
