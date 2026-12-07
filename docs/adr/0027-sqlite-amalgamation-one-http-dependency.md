# SQLite from the official amalgamation; one dependency for HTTP and WebSocket

SQLite is the official amalgamation zip, pinned by hash in `build.zig.zon`, compiled with the server and translated with `addTranslateC`: no system library, no third-party Zig binding to keep up with Zig master. `http.zig` vendors `websocket.zig` and exposes it as `httpz.websocket`, so `http.zig` is the only HTTP/WebSocket dependency we pin (narrows ADR-0017).
