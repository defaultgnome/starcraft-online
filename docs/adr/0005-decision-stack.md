# Who acts next is a stack of pending decisions

Game flow is a stack of `Decision`s: `activation`, `reaction_window`, `choice` (carrying the engine's default) and `draft_pick`. The top of the stack is who may act, and only their commands are legal. Abilities push with `ctx.choose()` (or `ctx.askInput()`). One structure covers alternating activation, reactions in the opponent's turn (Concussive Shells) and defender choices, and gives the clock ([ADR-0013](0013-clock-lives-in-the-room.md)) one obvious answer for whose time is running.

## Consequences

- A `reaction_window` is pushed only if a reaction is eligible and affordable (PRODUCT C4), so there are no pointless prompts.
- Every `choice` carries a default that the UI pre-selects (C5).
- Amendment (#85): the Colour choice is the exception. The UI pre-selects no Colour; its default applies only when the Clock times the decision out.
