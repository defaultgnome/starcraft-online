import { describe, expect, test } from "vitest";
import { ApiError, fieldError, formError } from "./errors";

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
