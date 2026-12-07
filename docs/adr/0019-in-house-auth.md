# Auth is in-house: Argon2id, DB sessions, Discord OAuth

Accounts are either password (email required, Argon2id from Zig std) or Discord (OAuth scope `identify`, ~100 lines via `std.http.Client`). Sessions are random tokens in an `HttpOnly` cookie, with only their sha256 stored. Email goes through one `sendEmail()` call to a free-tier transactional API, used only for verification and reset links.

## Considered options

- **Clerk or other hosted auth.** JS-first SDKs, no public Zig std API for RS256 JWT verification, user data split across two systems, and per-user billing.
