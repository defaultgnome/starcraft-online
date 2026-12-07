# Movement paths: inflated visibility graph, integer lengths

The rules measure the Leading Model's actual path, so straight-line distance or a grid would be wrong. The engine builds a visibility graph per elevation layer: obstacles grown by half the Size-based gap clearance as integer convex polygons with flat-cut corners, access points linking layers, Dijkstra, and leg lengths by integer `isqrt`. A move command is an endpoint plus optional waypoints; the default is the shortest path, and the engine checks and sums each leg.

## Consequences

- Known ceiling: corner paths can be up to ~4% longer than true arcs. Upgrade path: more offset vertices.
- The browser's move shading is a 0.25" grid for display only; drop and Confirm use the exact engine query.
- Only the Leading Model's path is checked; followers are *set* in coherency ([ADR-0011](0011-auto-coherency.md)).
