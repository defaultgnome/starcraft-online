# `http.zig` + `websocket.zig`, behind one wrapper file

HTTP and WebSocket come from `http.zig` and `websocket.zig`, pinned by commit hash in `build.zig.zon`. Only `server/src/http.zig` imports them; rooms and the engine never do, so a swap touches one file. They are young libraries tracking Zig master, and the wrapper caps that risk. Fallback: std `http.Server` plus our own WS framing. The first server milestone (auth + one WS room) doubles as the spike.
