import { expect, test } from "vitest";
import { gameChannel } from "./game-channel";

function setup() {
  const feeds: string[] = [];
  const handler = gameChannel(5, { status: (feed) => feeds.push(feed) });
  return { handler, feeds };
}

test("the channel is named for the game and resets on a view", () => {
  const { handler } = setup();
  expect(handler.name).toBe("game:5");
  expect(handler.resets.has("view")).toBe(true);
});

test("a refused subscription makes the feed unavailable", () => {
  const { handler, feeds } = setup();
  handler.refused("unknown_channel");
  expect(feeds).toEqual(["unavailable"]);
});

test("other refusals leave the feed as it is", () => {
  const { handler, feeds } = setup();
  handler.refused("no_commands");
  expect(feeds).toEqual([]);
});

test("any message makes the feed live", () => {
  const { handler, feeds } = setup();
  handler.receive({ channel: "game:5", seq: 1, type: "view", payload: {} });
  expect(feeds).toEqual(["live"]);
});
