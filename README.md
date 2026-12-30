# StarCraft Online

A non-commercial fan-made game. Not affiliated with or endorsed by Blizzard Entertainment or
Archon. StarCraft is a trademark of Blizzard Entertainment.

## Run it

Needs Zig (version in `build.zig.zon`), Node, pnpm and [Git LFS](https://git-lfs.com) (unit voice
clips and images; run `git lfs install` once, and `git lfs pull` if you cloned before that). Two
terminals, from the repo root:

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

To host a playtest for friends from your machine, see [TAILSCALE.md](TAILSCALE.md).

## Map builder

Dev tool for the battlefield maps in `data/maps/*.zon`. Start the web dev server
(`pnpm --dir web dev`) and open `http://localhost:5173/dev/maps`; `?map=<name>` opens that file.
Saving only works under the Vite dev server, not in a production build.

- **Load:** pick a file in the Map file list.
- **New:** Standard 54x36, Skirmish 36x36 or a custom size.
- **Save** (Ctrl+S) and **Save as** (names use a-z, 0-9, `_`) write straight to
  `data/maps/<name>.zon`. If the file changed on disk meanwhile, choose Reload or Overwrite.
- **Preview panel:** the engine's own load check, a line of sight toggle (drag the two points)
  and gap clearance at 1" or 3".
- **New file:** add it by hand to `maps` in `data/data.zig`, so `zig build` loads and checks it
  (the "every shipped map loads" test).

| Key | Action |
|-----|--------|
| V, P, B, O, A | Select, polygon, rectangle, rotate, access tool |
| R, Shift+R | Rotate 90 degrees clockwise, counter-clockwise |
| Del | Delete the selection |
| Enter, Esc | Finish, cancel a polygon (Backspace drops its last point) |
| Ctrl+Z, Ctrl+Y | Undo, redo |

## Checks

`scripts/check.sh` runs every gate.
