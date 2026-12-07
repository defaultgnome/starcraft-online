# Playtest on a host machine over Tailscale, then one small VM

Until the playtest is stable, one tester's machine runs the server and `tailscale serve` gives it an HTTPS URL; other testers join the tailnet. Free, with no ops. After that: one ~$5–10/month VM, a domain, Caddy for TLS and static files, and nightly SQLite backups. Moving between them means copying the binary and the database file.

## Consequences

Games run only while the host machine is on, and testers have to install Tailscale.
