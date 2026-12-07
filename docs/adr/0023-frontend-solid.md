# Frontend: Solid SPA with TanStack Query, no SSR

Solid + Vite + Solid Router, built as static files. Fine-grained updates suit a ticking clock, streaming events and dragging, and the bundle stays small on phones. `@tanstack/solid-query` handles HTTP data (profile, lists, history, tables, settings). Game state lives in Solid stores fed by the WebSocket, whose `lobby` messages invalidate matching queries.

## Considered options

- **React.** Heavier, with coarser re-renders during drags.
- **SSR frameworks (SolidStart etc.).** Nothing here needs SEO or server rendering.

## Consequences

- We start on Solid 2 (`solid-js` + `@solidjs/web` 2.x, `@solidjs/router` 2.x, `@solidjs/vite-plugin` 3.x), not Solid 1, so we don't have to migrate later. Stable `@tanstack/solid-query` 5.x only supports Solid 1, so we pin its `6.0.0-rc` line and move to 6.0.0 once it ships.
