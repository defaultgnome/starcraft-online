# Small events plus a state hash per command

The engine emits small, concrete events (`model_moved`, `dice_rolled{results}`, `wound_applied`, `decision_pushed`, …). The browser applies them with the same wasm `apply` the server uses. The server sends `hash(view)` with each command's events; on a mismatch the browser fetches the full state and logs a desync bug. Small events make animation, replays and append-only versioning easy; the hash catches native/wasm drift at once instead of letting two players see different boards.

## Considered options

- **Sending the full state on every update.** Simple, but heavier on phones and loses the step-by-step record animation and replays need.

## Consequences

- Native and wasm must agree bit for bit, hence integer-only rules maths ([ADR-0008](0008-integer-geometry.md)).
