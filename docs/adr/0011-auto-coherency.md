# Unit moves: drag the leader, one shared `placeFollowers()` places the rest

The player drags the Leading Model and the other models keep their offsets. `placeFollowers()` accepts every follower whose offset is legal and has a Coherency Link, and places the rest on a 0.25" grid: first the spot nearest the offset that is Wholly Within 3", else the spot nearest the Leading Model, anywhere on the battlefield (rules 4.4 set no distance limit). If any follower is left out of Coherency or without a spot it tries again, twice: offsets kept but farthest first, then no offsets kept, nearest first; the attempt with the fewest casualties, then the fewest models beyond 3", wins. A Deploy that cannot set every model In Coherency is refused (`error.DeployRefused`, rules 8.5.5). The same function runs in the browser (helper) and in the engine (to validate casualties). Players can still drag any model before Confirm. A search over every arrangement of the unit is exponential; greedy with three orders handles real formations and is the engine default the player can adjust (PRODUCT C5).

## Consequences

- House ruling **R-001**: "no legal position" is judged per model, given where the other models stand, not over every combination. Accepted by product (PRODUCT C3), with a warning pop-up before any coherency casualty (C7).
- A model marked `no_legal_position` is accepted as a casualty only if `placeFollowers()` also finds no spot.
- A player may also confirm a move with Models out of Coherency, losing them (**R-201**).
