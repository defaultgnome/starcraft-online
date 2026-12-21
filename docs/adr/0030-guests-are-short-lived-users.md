# A guest is a short-lived user

A guest is an ordinary `users` row with a guest bit in `users.flags`, a generated name and no way to sign in again, so lists, tables, seats, rooms and `/ws` work for it unchanged. Its cookie ends with the browser and its session after 24 h idle; requests and `/ws` messages both count as use, and a guest with an open socket is not cleaned up. When the session ends (sign out, or expiry), the guest is deleted as an account is: lists gone, unfinished games conceded, the row kept for finished games, which go on showing the guest's name. Expired guests are cleaned up in a bounded batch when the next guest is made, not on a timer.

A guest cannot play ranked (maintainer, 2026-12-10): the server refuses a guest hosting a ranked table, taking a seat at one, or a table being made ranked while a guest holds a seat, with 403; the web disables those choices with a short reason.

## Considered options

- **Guest lists only in the browser (`sessionStorage`).** Rejected: a table seats a server list id, and rooms and history need a user id.
- **A separate `guests` table.** Rejected: every user-keyed table and foreign key would need a second path.
