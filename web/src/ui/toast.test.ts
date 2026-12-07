import { flush } from "solid-js";
import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { TOAST_LIFETIME_MS, TOASTS_VISIBLE_MAX, toast, toasts } from "./toast";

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
  for (let index = 0; index <= TOASTS_VISIBLE_MAX; index++) toast(`toast ${index}`);
  expect(messages()).toEqual(["toast 1", "toast 2", "toast 3"]);
});

test("toasts dismiss themselves", () => {
  toast("saved");
  vi.advanceTimersByTime(TOAST_LIFETIME_MS);
  expect(messages()).toEqual([]);
});
