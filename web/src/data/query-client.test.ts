import { expect, test } from "vitest";
import { ApiError } from "./errors";
import { keys } from "./keys";
import { createQueryClient } from "./query-client";

const fail = (status: number) => async () => {
  throw new ApiError(status, "unauthorized", "No.");
};

test("a 401 from a query or a mutation makes the session stale", async () => {
  const client = createQueryClient(() => {});
  const stale = () => client.getQueryState(keys.me)?.isInvalidated;
  client.setQueryData(keys.me, {});

  await client.fetchQuery({ queryKey: keys.lists, queryFn: fail(403) }).catch(() => {});
  expect(stale()).toBe(false);
  await client.fetchQuery({ queryKey: keys.tables, queryFn: fail(401) }).catch(() => {});
  expect(stale()).toBe(true);

  client.setQueryData(keys.me, {});
  const mutation = client.getMutationCache().build(client, { mutationFn: fail(401) });
  await mutation.execute(undefined).catch(() => {});
  expect(stale()).toBe(true);
});
