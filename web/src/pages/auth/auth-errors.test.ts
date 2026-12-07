import { describe, expect, test } from "vitest";
import { discordFailure, linkNotice } from "./auth-errors";

describe("discordFailure", () => {
  test("words the code the Discord callback sends back, never echoing the URL", () => {
    expect(discordFailure("?failure=unavailable")).toBe("Discord sign-in is not available.");
    expect(discordFailure("?failure=<b>hi")).toBe("Discord sign-in failed. Try again.");
    expect(discordFailure("?next=/play")).toBeNull();
  });
});

describe("linkNotice", () => {
  test("words what came back, never echoing the URL", () => {
    expect(linkNotice("?failure=conflict")?.message).toContain("another player");
    expect(linkNotice("?failure=<b>hi")?.message).toBe("Linking Discord failed. Try again.");
    expect(linkNotice("?discord=linked")).toEqual({ message: "Discord linked.", kind: "ok" });
    expect(linkNotice("")).toBeNull();
  });
});
