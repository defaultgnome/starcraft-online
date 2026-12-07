import { describe, expect, it } from "vitest";
import type { TableCreate } from "../../gen/api";
import { default_settings } from "./table-view";
import { createTableWriter } from "./table-writer";

describe("table writer", () => {
  const saved: TableCreate = { name: "a", settings: default_settings };

  it("keeps an unsaved edit under the next one, and sends them in order", async () => {
    const sent: TableCreate[] = [];
    const shown: (TableCreate | null)[] = [];
    const release: (() => void)[] = [];
    const writer = createTableWriter(
      (body) => {
        sent.push(body);
        return new Promise<void>((resolve) => release.push(resolve));
      },
      (pending) => shown.push(pending),
    );

    writer.change(saved, { name: "b" });
    const done = writer.change(saved, { settings: { ranked: true } });
    await Promise.resolve();
    expect(sent).toHaveLength(1);
    expect(shown.at(-1)).toMatchObject({ name: "b", settings: { ranked: true } });

    release[0]?.();
    await new Promise((resolve) => setTimeout(resolve));
    expect(sent[1]).toMatchObject({ name: "b", settings: { ranked: true } });
    release[1]?.();
    await done;
    expect(shown.at(-1)).toBeNull();
  });

  it("drops the edit after a failed write", async () => {
    let shown: TableCreate | null = null;
    const writer = createTableWriter(
      () => Promise.reject(new Error("no")),
      (pending) => {
        shown = pending;
      },
    );
    await writer.change(saved, { name: "b" });
    expect(shown).toBeNull();
  });
});
