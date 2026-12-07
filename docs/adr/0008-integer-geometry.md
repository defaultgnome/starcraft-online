# Rules geometry uses integers only

Positions are `i32` in 1/100 inch, distances are compared squared in `i64`, and lengths use integer `isqrt`. There are no floats and no `sqrt` in rules code. Placement is free (no grid). The engine runs natively on the server and as wasm in the browser, and both must give identical results ([ADR-0006](0006-small-events-and-state-hash.md)); floats don't guarantee that across targets. The browser draws with floats and converts to integers before calling the engine.

## Consequences

- Bases are circles (`union(enum)`, so `.oval` can be added when a card needs it). Terrain is convex integer polygons; concave pieces are split into several and rejected at load.
- Path lengths round down and corners are approximated ([ADR-0010](0010-paths-visibility-graph.md)).
