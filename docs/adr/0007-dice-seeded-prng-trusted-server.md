# Dice: one seeded PRNG per game on the server, no verifiable dice

Each game has one PRNG, seeded from `std.crypto.random` at game start; its state is part of game state, and `step` draws from it (no rng is passed in). We use a named std algorithm (`std.Random.Xoshiro256`, not `DefaultPrng`) and a golden test that pins the first N results of our `rollD6()`. If a Zig upgrade breaks it, we copy the old std code into the engine. The seed and PRNG state never leave the server while the game is in progress (`view()` strips them), or a browser could predict rolls; a finished game may export its seed ([ADR-0029](0029-seed-exported-after-game-ends.md)). Previews never draw from it.

## Considered options

- **Commit/reveal verifiable dice.** Extra protocol and UI for a trust problem we don't have: the audience is friends and the local community.
