import { expect, test } from "vitest";
import { offersTableOn } from "./my-table";

test("the way back to your table is offered in the lists section only", () => {
  expect(offersTableOn("/lists")).toBe(true);
  expect(offersTableOn("/lists/3")).toBe(true);
  expect(offersTableOn("/play")).toBe(false);
  expect(offersTableOn("/play/table")).toBe(false);
});
