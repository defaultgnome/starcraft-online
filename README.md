# StarCraft Online

## Run it

Needs Zig (version in `build.zig.zon`), Node and pnpm. Two terminals, from the repo root:

```sh
zig build run              # API and websocket on http://localhost:8080
pnpm --dir web install     # first time
pnpm --dir web dev         # web on http://localhost:5173, proxies /api and /ws
```

Open the web address, not the server's. Emails (verify, reset) are not sent: with `SC_DEV=1` the
server logs each link, and `zig build run` sets it for you (any other way of starting the server
needs `SC_DEV=1` in its environment, or the link is hidden).

`zig build run -- seed` fills an empty database with players, lists and games (usernames and
password are in `server/src/seed.zig`).

| Variable | Default | Meaning |
|----------|---------|---------|
| `SC_PORT` | `8080` | Server port; the web dev proxy reads it too. |
| `SC_DB` | `dev.db` | SQLite file. |
| `SC_PUBLIC_URL` | `http://localhost:5173` | Origin the browser sees. Must match, or `/ws` is refused. |
| `SC_STATIC_DIR` | `web/dist` | Built web app the server serves. |
| `SC_COOKIE_SECURE` | on for https | `0` or `1`. |
| `SC_DEV` | `0` (`1` under `zig build run`) | `1` on a developer machine: emailed links are also written to the log. |
| `SC_DISCORD_CLIENT_ID`, `SC_DISCORD_CLIENT_SECRET` | unset | Both, to turn Discord on. |

One process, as deployed: `pnpm --dir web build`, then run the server with
`SC_PUBLIC_URL=http://localhost:8080`.

## Checks

`scripts/check.sh` runs every gate.
