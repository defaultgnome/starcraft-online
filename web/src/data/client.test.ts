import { afterEach, expect, test, vi } from "vitest";
import { api } from "./client";
import { ApiError } from "./errors";

afterEach(() => vi.unstubAllGlobals());

function answer(status: number, body: string | null): void {
  vi.stubGlobal("fetch", async () => new Response(body, { status }));
}

async function failureOf(call: Promise<unknown>): Promise<ApiError> {
  const error = await call.then(
    () => null,
    (reason: unknown) => reason,
  );
  if (!(error instanceof ApiError)) throw new Error("expected an ApiError");
  return error;
}

test("a Failure body becomes the error's message, code and field", async () => {
  answer(409, '{"code":"conflict","message":"Name taken.","field":"username"}');
  const error = await failureOf(api("POST", "/api/auth/register", {}));
  expect(error).toMatchObject({ status: 409, code: "conflict", field: "username" });
  expect(error.message).toBe("Name taken.");
});

test("a non-Failure error body still gives a human message", async () => {
  answer(502, "<html>bad gateway</html>");
  const error = await failureOf(api("GET", "/api/me"));
  expect(error).toMatchObject({ status: 502, code: "internal" });
  expect(error.message).toBe("The server failed. Try again.");
});

test("a network failure is status 0", async () => {
  vi.stubGlobal("fetch", async () => {
    throw new TypeError("fetch failed");
  });
  const error = await failureOf(api("GET", "/api/me"));
  expect(error).toMatchObject({ status: 0, message: "Can't reach the server." });
});

test("204 is undefined; a bodyless POST still declares JSON", async () => {
  const fetch_spy = vi.fn(async () => new Response(null, { status: 204 }));
  vi.stubGlobal("fetch", fetch_spy);
  expect(await api("POST", "/api/auth/logout")).toBeUndefined();
  expect(fetch_spy).toHaveBeenCalledWith("/api/auth/logout", {
    method: "POST",
    credentials: "same-origin",
    headers: { "Content-Type": "application/json" },
    body: undefined,
  });
});
