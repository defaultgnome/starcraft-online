import { flush } from "solid-js";
import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { toast_lifetime_ms, toasts_visible_max, toast, toasts } from "./toast";

beforeEach(() => vi.useFakeTimers());
afterEach(() => {
  vi.runAllTimers();
  vi.useRealTimers();
});

const messages = () => {
  flush();
  return toasts().map((entry) => entry.message);
};

test("over the visible limit the oldest toast is evicted", () => {
  for (let index = 0; index <= toasts_visible_max; index++) toast(`toast ${index}`);
  expect(messages()).toEqual(["toast 1", "toast 2", "toast 3"]);
});

test("toasts dismiss themselves", () => {
  toast("saved");
  vi.advanceTimersByTime(toast_lifetime_ms);
  expect(messages()).toEqual([]);
});
