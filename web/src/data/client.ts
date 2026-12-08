import type { Failure } from "../gen/api";
import { ApiError } from "./errors";

export type Method = "GET" | "POST" | "PUT" | "DELETE";

/** One JSON request. The caller names the response type from `gen/api`; 204 is `undefined`. */
export async function api<T>(method: Method, path: string, body?: unknown): Promise<T> {
  let response: Response;
  try {
    response = await fetch(path, {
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
  // A success that is not JSON (a proxy's page, a stale server) is a failure to show, not a
  // SyntaxError.
  const raw: unknown = await response.json().catch(() => null);
  return fromServer<T>(raw, response.status);
}

/**
 * The one place a server body gets its type. Both sides are built from the same Zig structs
 * (ADR-0021: `gen/api.d.ts` is generated), so the shape is trusted; what can still go wrong is
 * a body that is not an object at all, which this refuses.
 */
function fromServer<T>(raw: unknown, status: number): T {
  if (typeof raw !== "object" || raw === null) {
    throw new ApiError(status, "internal", "The server failed. Try again.");
  }
  return raw as T;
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
