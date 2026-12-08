# Line of sight: exact blocker filter, then sampled lines

Step 1 decides exactly, for each terrain piece, whether it can block this pair (Full Cover, Direct Cover, Flying, Close Quarters; Elevation Dead Zone as its own check), using integer comparisons. Step 2 samples points every ~0.25" around each base edge (up to ~0.3" on the largest base) and calls the target visible if any segment clears every blocker (exact integer segment-vs-convex-polygon test), trying centre to centre first. Exact tangent geometry needs rationals or floats ([ADR-0008](0008-integer-geometry.md)) and far more code; sampling is simple and deterministic.

## Consequences

- Known ceiling: it can miss gaps thinner than ~0.25" (~0.3" on the largest base). Upgrade path: smaller spacing, or exact tangents with rationals if a ruling ever needs it.
