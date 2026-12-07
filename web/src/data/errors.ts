import type { FailureCode } from "../gen/api";

/** What the player asked for and did not get. `message` is shown as is. */
export class ApiError extends Error {
  /** HTTP status; 0 when the server was never reached. */
  status: number;
  code: FailureCode;
  /** Request field the message is about, for form highlighting. */
  field: string | null;

  constructor(status: number, code: FailureCode, message: string, field: string | null = null) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
    this.field = field;
  }
}

// Mutation errors are typed `Error`; only an `ApiError` can name a field.
const fieldOf = (error: Error | null) => (error instanceof ApiError ? error.field : null);

export function fieldError(error: Error | null, field: string): string | undefined {
  return fieldOf(error) === field ? error?.message : undefined;
}

/** What no field of the form shows, or `null`. */
export function formError(error: Error | null, fields: readonly string[]): string | null {
  const field = fieldOf(error);
  if (!error || (field !== null && fields.includes(field))) return null;
  return error.message;
}
