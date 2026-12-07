# Unit moves: drag the leader, one shared `placeFollowers()` places the rest

The player drags the Leading Model and the other models keep their offsets. Any follower in an illegal spot is moved by `placeFollowers()`: closest to the leader first, exhaustive ring search (0.25" steps out to 3"), first legal spot with a Coherency Link wins, retried in two other orders if a model is left over. The same function runs in the browser (helper) and in the engine (to validate casualties). Players can still drag any model before Confirm. A search over every arrangement of the unit is exponential; greedy with three orders handles real formations and is the engine default the player can adjust (PRODUCT C5).

## Consequences

- House ruling **R-001**: "no legal position" is judged per model, given where the other models stand, not over every combination. Accepted by product (PRODUCT C3), with a warning pop-up before any coherency casualty (C7).
- A model marked `no_legal_position` is accepted as a casualty only if `placeFollowers()` also finds no spot.
