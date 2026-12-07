# The server is Zig and calls the engine natively

One language, one binary: the server links the engine directly, with no serialisation between them.

## Considered options

- **A TypeScript server running `engine.wasm`.** Mature libraries for OAuth, email and WebSockets, but two runtimes and a wasm boundary on the hot path.

## Consequences

- Accepted costs: auth, email, sessions and WS resync are written on young libraries, and Zig upgrades bring std churn.
- Way back if server work drags: the engine API (commands in, events out, JSON) doesn't depend on the server language.
