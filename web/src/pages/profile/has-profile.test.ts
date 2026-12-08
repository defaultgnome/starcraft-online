import { describe, expect, it } from "vitest";
import { hasProfile } from "./has-profile";

const user = { id: 1, username: "Mira", icon_id: 0, deleted: false, guest: false };

describe("hasProfile", () => {
  it("links a registered player", () => {
    expect(hasProfile(user)).toBe(true);
  });

  it("links neither a guest nor a deleted account", () => {
    expect(hasProfile({ ...user, guest: true })).toBe(false);
    expect(hasProfile({ ...user, deleted: true })).toBe(false);
  });
});
