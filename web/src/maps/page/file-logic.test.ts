import { describe, expect, it } from "vitest";
import { seedState } from "../editor/test-helpers";
import { toMapFile } from "../editor/state";
import { serializeMapZon } from "../zon-serialize";
import { readsBack, sameValue, savedMessage, writeFailureAction } from "./file-logic";

describe("writeFailureAction", () => {
  it("maps 409 to a conflict and 412 to an overwrite question", () => {
    expect(writeFailureAction(409)).toBe("conflict");
    expect(writeFailureAction(412)).toBe("confirm_overwrite");
  });
  it("reports everything else", () => {
    expect(writeFailureAction(500)).toBe("report");
    expect(writeFailureAction(null)).toBe("report");
  });
});

describe("sameValue", () => {
  it("ignores key order", () => {
    expect(sameValue({ a: 1, b: { c: 2, d: 3 } }, { b: { d: 3, c: 2 }, a: 1 })).toBe(true);
  });
  it("sees value and array order differences", () => {
    expect(sameValue({ a: 1 }, { a: 2 })).toBe(false);
    expect(sameValue([1, 2], [2, 1])).toBe(false);
  });
});

describe("savedMessage", () => {
  it("is plain when there are no problems", () => {
    expect(savedMessage("m", 0)).toBe("Saved m.zon");
  });
  it("counts problems with the right plural", () => {
    expect(savedMessage("m", 1)).toContain("1 problem:");
    expect(savedMessage("m", 2)).toContain("2 problems:");
  });
});

describe("readsBack", () => {
  const { map, comments } = toMapFile(seedState());
  it("accepts the serialized map", () => {
    expect(readsBack(serializeMapZon(map, comments), map)).toBe(true);
  });
  it("refuses text that is another map or is not ZON", () => {
    expect(readsBack(serializeMapZon({ ...map, width: map.width + 1 }, comments), map)).toBe(false);
    expect(readsBack("not zon", map)).toBe(false);
  });
});
