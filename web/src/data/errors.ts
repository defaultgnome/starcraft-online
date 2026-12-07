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
