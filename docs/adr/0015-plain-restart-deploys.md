# Deploys are plain restarts, no blue/green

A deploy copies the binary and runs `systemctl restart`. Rooms rebuild from their commands, browsers show "Reconnecting…" and resync by seq, and clocks pause around a graceful shutdown. Blue/green would only be needed to keep old rules versions running or to avoid losing in-memory state; [ADR-0003](0003-one-rules-version-one-binary.md) and [ADR-0014](0014-rebuild-from-commands.md) remove both reasons.
