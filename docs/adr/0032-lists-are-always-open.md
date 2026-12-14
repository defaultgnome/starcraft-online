# Lists are always open

The table option for Closed Lists is gone (#86): every new game starts with `Setup.roster` open. This supersedes the table option of [ADR-0012](0012-hidden-info-per-player-view.md) and PRODUCT E2.

## Consequences

- The engine keeps `Setup.roster`, `view()` redaction and reveals: stored Closed Lists games rebuild from their Setup and play on unchanged.
