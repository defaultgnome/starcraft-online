# The engine is final: no undo, no overrides

Once a player presses Confirm, the action is done. There is no undo, no take-back and no "both players agree" state edit. Product chose this (PRODUCT C1, C2): the point of rules enforcement is that players stop arguing, and a rare engine error is the accepted price. Rule bugs are reported and fixed in the next `rules_version`.

## Consequences

- Previews (reach, targets, dice counts) run in the browser through wasm queries. Nothing reaches the engine before Confirm, so the engine has no tentative state.
- No override command and no rollback in the event log.
