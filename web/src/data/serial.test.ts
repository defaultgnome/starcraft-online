import { expect, test } from "vitest";
import { createSerial } from "./serial";

test("tasks run one after another, in the order they were queued", async () => {
  const serial = createSerial();
  const log: string[] = [];
  const slow = serial.run(async () => {
    log.push("a start");
    await new Promise((resolve) => setTimeout(resolve, 20));
    log.push("a end");
  });
  const fast = serial.run(async () => {
    log.push("b");
  });
  await Promise.all([slow, fast]);
  expect(log).toEqual(["a start", "a end", "b"]);
});

test("a failed task does not stop the ones behind it", async () => {
  const serial = createSerial();
  const failed = serial.run(async () => {
    throw new Error("no");
  });
  await expect(failed).rejects.toThrow("no");
  await expect(serial.run(async () => 5)).resolves.toBe(5);
});

test("busy is true from queuing until the last task ends", async () => {
  const serial = createSerial();
  expect(serial.busy()).toBe(false);
  const done = serial.run(async () => {});
  expect(serial.busy()).toBe(true);
  await done;
  expect(serial.busy()).toBe(false);
});
