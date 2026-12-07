# Movement paths: inflated visibility graph, integer lengths

The rules measure the Leading Model's actual path, so straight-line distance or a grid would be wrong. The engine builds a visibility graph per elevation layer: obstacles grown by the Base's radius as integer convex polygons with flat-cut corners, access points linking layers, Dijkstra, and leg lengths by integer `isqrt`. Gap Clearance is a separate rule: a segment across every gap narrower than the clearance (or the Base, if wider) that no leg may cross. A given leg is checked exactly against the ungrown shapes.

Growing obstacles by half the clearance, as first decided, was wrong for Size 3: clearance governs movement through a space, not stopping inside one (rules 4.6), yet a 50 mm model could then never end within 0.52" of a wall. A move command is an endpoint plus optional waypoints; the default is the shortest path, and the engine checks and sums each leg.

## Consequences

- A platform's edge is grown only on its outside. While moving on top the Base may hang over it
  (R-035), so inside a platform a leg's centre only has to stay on the footprint. Gap closures
  that end on the edge are also kept off by a centre running along it. A move's end keeps the
  whole Base on a platform that can hold it.
- Known ceiling: corner paths can be up to ~4% longer than true arcs. Upgrade path: more offset vertices.
- The browser's move shading is a 0.25" grid for display only; drop and Confirm use the exact engine query.
- Only the Leading Model's path is checked; followers are *set* in coherency ([ADR-0011](0011-auto-coherency.md)).
