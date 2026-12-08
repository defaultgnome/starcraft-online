/** Runs async tasks one at a time, so writes built from "the latest value" never overlap. */
export function createSerial() {
  let tail: Promise<unknown> = Promise.resolve();
  let waiting = 0;
  return {
    run<T>(task: () => Promise<T>): Promise<T> {
      waiting += 1;
      const result = tail.then(task);
      const settled = () => {
        waiting -= 1;
      };
      tail = result.then(settled, settled);
      return result;
    },
    /** A task is queued or running. */
    busy: (): boolean => waiting > 0,
  };
}
