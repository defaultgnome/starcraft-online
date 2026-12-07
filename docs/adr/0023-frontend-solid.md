# Frontend: Solid SPA with TanStack Query, no SSR

Solid + Vite + Solid Router, built as static files. Fine-grained updates suit a ticking clock, streaming events and dragging, and the bundle stays small on phones. `@tanstack/solid-query` handles HTTP data (profile, lists, history, tables, settings). Game state lives in Solid stores fed by the WebSocket, whose `lobby` messages invalidate matching queries.

## Considered options

- **React.** Heavier, with coarser re-renders during drags.
- **SSR frameworks (SolidStart etc.).** Nothing here needs SEO or server rendering.
