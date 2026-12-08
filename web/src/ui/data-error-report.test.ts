import { describe, expect, test } from "vitest";
import { dataErrorUrl } from "./data-error-report";

describe("report a data error", () => {
  test("opens a new GitHub issue naming the faction and the Unit", () => {
    const url = new URL(dataErrorUrl("terran", "Raynor's Raider"));
    expect(url.origin + url.pathname).toBe(
      "https://github.com/defaultgnome/starcraft-online/issues/new",
    );
    expect(url.searchParams.get("title")).toBe("Data error: Raynor's Raider (Terran)");
    expect(url.searchParams.get("body")).toBe(
      "Faction: Terran\nUnit: Raynor's Raider\n\nWhat is wrong:\n",
    );
  });
});
