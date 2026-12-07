import type { Failure } from "../gen/api";
import { ApiError } from "./errors";

export type Method = "GET" | "POST" | "PUT" | "DELETE";

/** One JSON request. The caller names the response type from `gen/api`; 204 is `undefined`. */
export async function api<T>(method: Method, path: string, body?: unknown): Promise<T> {
  // The comparison is inlined so a production build drops the mock.
  const send =
    import.meta.env.VITE_API === "mock" ? (await import("./mock")).mockFetch : globalThis.fetch;
  let response: Response;
  try {
    response = await send(path, {
      method,
      credentials: "same-origin",
      // The server demands this on every non-GET, body or not (CSRF guard).
      headers: { "Content-Type": "application/json" },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  } catch {
    throw new ApiError(0, "unavailable", "Can't reach the server.");
  }
  if (!response.ok) throw await failureFrom(response);
  if (response.status === 204) return undefined as T;
  return (await response.json()) as T;
}

async function failureFrom(response: Response): Promise<ApiError> {
  const body: unknown = await response.json().catch(() => null);
  if (isFailure(body)) {
    return new ApiError(response.status, body.code, body.message, body.field);
  }
  return new ApiError(response.status, "internal", "The server failed. Try again.");
}

function isFailure(body: unknown): body is Failure {
  if (typeof body !== "object" || body === null) return false;
  return "code" in body && "message" in body && typeof body.message === "string";
}
