# Tailwind v4 layered over the UI handoff's CSS

The handoff's `theme.css` and `mob.css` stay the source of truth. Its ~150 component classes go into `@layer components` unchanged, and its tokens are mapped with `@theme inline { --color-bg0: var(--bg0); … }`, so the faction theme swap (root class `sc terran|protoss|zerg`) keeps working. Tailwind utilities are for layout and spacing. Tailwind is build-time only, with no runtime cost.

## Consequences

Colours only through theme tokens: a CI grep fails on hex/rgb outside `theme.css`, arbitrary values like `bg-[#123]` are not allowed, and `dark:`-style variants are used only for real exceptions.
