import { describe, expect, test } from "vitest";
import { ApiError } from "../../data/errors";
import { discordFailure, fieldError, formError, linkNotice } from "./auth-errors";

const taken = new ApiError(409, "conflict", "That name is taken.", "username");

describe("failures", () => {
  test("go under the field they name", () => {
    expect(fieldError(taken, "username")).toBe("That name is taken.");
    expect(fieldError(taken, "email")).toBeUndefined();
    expect(formError(taken, ["username", "email"])).toBeNull();
  });

  test("go to the form when no field on it takes them", () => {
    expect(formError(taken, ["email"])).toBe("That name is taken.");
    expect(formError(new ApiError(401, "unauthorized", "Wrong."), ["login"])).toBe("Wrong.");
    expect(formError(null, [])).toBeNull();
  });
});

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
