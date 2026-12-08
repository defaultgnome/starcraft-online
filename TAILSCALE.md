# Hosting a playtest over Tailscale

One machine (the **host**) runs the server; friends reach it over [Tailscale](https://tailscale.com)
at a private HTTPS address. Nothing is open to the internet and no router setup is needed. Why this
setup: [ADR 0022](docs/adr/0022-hosting-tailscale-then-vm.md).

Tailscale joins your devices into a private network, a **tailnet**. `tailscale serve` gives a local
port an address like `https://sc-host.tail1234.ts.net` that only devices on, or shared with, your
tailnet can open. The server listens on localhost only; `serve` handles HTTPS and forwards to it.

## Players

1. Install Tailscale from <https://tailscale.com/download> and sign in with any account.
2. Open the share link the host sent you and accept it.
3. Open the host's URL (`https://<machine>.<tailnet>.ts.net`) in a desktop browser.

You only see the host's machine, and it only works while the host is running the server.

## Host

Needs everything in the README's [Run it](README.md#run-it): Zig, Node and pnpm.

### 1. Set up Tailscale (once)

1. Install Tailscale from <https://tailscale.com/download> and sign in. This creates your tailnet.
2. In the [admin console](https://login.tailscale.com/admin), open **DNS**: check that
   **MagicDNS** is on, then turn on **HTTPS Certificates**. `tailscale serve` needs both.
3. Optional: under **Machines**, rename this machine (⋯ → Edit machine name), e.g. `sc-host`.
   The name is part of the URL.
4. Note your URL: `tailscale status` lists this machine, and the admin console's **DNS** page shows
   the tailnet name. The URL is `https://<machine>.<tailnet>.ts.net`.

### 2. Run the server

Build the web app, then start the server with the tailnet URL as its public URL. Use the exact URL,
no trailing slash: the WebSocket is refused if the browser's origin doesn't match it.

```sh
pnpm --dir web install     # first time
pnpm --dir web build       # after every pull that touches web/
```

Bash:

```sh
SC_PUBLIC_URL=https://sc-host.tail1234.ts.net zig build run
```

PowerShell:

```powershell
$env:SC_PUBLIC_URL = "https://sc-host.tail1234.ts.net"; zig build run
```

An `https://` public URL turns on secure cookies. The server serves `web/dist` itself; don't run
the Vite dev server for a playtest. The database is `dev.db` unless `SC_DB` says otherwise.

### 3. Serve it on the tailnet

In a second terminal:

```sh
tailscale serve --bg 8080
```

It prints the URL. Open it yourself and sign in before inviting anyone. `--bg` keeps serving after
the terminal closes, and across reboots; stop it with `tailscale serve --https=443 off` (or
`tailscale serve reset`). Check what is served with `tailscale serve status`.

If you changed `SC_PORT`, serve that port instead.

Don't use `tailscale funnel`: it puts the server on the public internet.

### 4. Invite players

Share only the host machine: admin console → **Machines** → this machine → ⋯ → **Share**, and send
each player the link. They keep their own tailnet and see nothing else of yours.

Inviting them as users of your tailnet also works, but they then see all your devices, and the
free plan limits the number of users.

### 5. Discord sign-in (optional)

In the [Discord developer portal](https://discord.com/developers/applications), add this redirect
URI to your application (OAuth2 → Redirects):

```
https://sc-host.tail1234.ts.net/api/auth/discord/callback
```

Then also set `SC_DISCORD_CLIENT_ID` and `SC_DISCORD_CLIENT_SECRET` when starting the server.
Without them, players sign up with a username and password.

## Limits

- Games run only while the host machine is on and the server is running.
- Emails are not sent. Verification and password reset links appear in the server log; the host
  passes them on.
- The server listens on localhost only, so players must come through `tailscale serve`, not the
  host's tailnet IP and port.

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| Page loads, but the game never connects ("This origin may not connect.") | `SC_PUBLIC_URL` doesn't match the URL in the address bar exactly. Restart the server with the URL `tailscale serve` printed. |
| `tailscale serve` says HTTPS is not enabled | Turn on MagicDNS and HTTPS Certificates in the admin console (step 1). |
| First page load takes a while, or shows a certificate error | The certificate is fetched on first use; wait a minute and reload. |
| A player can't open the URL | They must be signed in to Tailscale and have accepted the share. `tailscale status` on their machine should list the host. |
| Sign-in works, then you are signed out at once | Secure cookies need HTTPS: open the `https://…ts.net` URL, not `http://` or the tailnet IP. |
| Discord says the redirect URI is invalid | Add the exact callback URL from step 5 in the Discord portal. |
| Changes to the web app don't show | Run `pnpm --dir web build` again; the server serves `web/dist`. |
