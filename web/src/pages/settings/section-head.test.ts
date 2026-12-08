import { describe, expect, it } from "vitest";
import { sectionHead } from "./section-head";

const account = { id: "account", title: "Edit profile" };

describe("sectionHead", () => {
  it("offers a registered player their profile to edit", () => {
    expect(sectionHead(account, false)).toEqual({ title: "Edit profile", saves: true });
  });

  it("promises a guest nothing to edit on the account section", () => {
    expect(sectionHead(account, true)).toEqual({ title: "Account", saves: false });
  });

  it("leaves a guest's other sections as they are", () => {
    expect(sectionHead({ id: "audio", title: "Audio" }, true).saves).toBe(true);
  });
});
