# Solid 2 notes

The web app is on Solid 2 (ADR-0023). Most Solid examples online, and most model knowledge, are
Solid 1. When an API looks unfamiliar, read the package README in `web/node_modules/<pkg>/`.

## Packages

| Package | Version line | Note |
|---|---|---|
| `solid-js` + `@solidjs/web` | 2.x | DOM APIs (`render`, JSX runtime) moved from `solid-js/web` to `@solidjs/web` |
| `@solidjs/router` | 2.x | Config-object routes, no `<A>` |
| `@solidjs/vite-plugin` | 3.x | Renamed from `vite-plugin-solid` (2.x is Solid 1 only) |
| `@tanstack/solid-query` | `6.0.0-rc` | 5.x is Solid 1 only; move to 6.0.0 stable when it ships |

`tsconfig.json`: `"jsxImportSource": "@solidjs/web"`.

## Router

- Routes live in `web/src/router.ts`: `createRouter({ routes: [{ path, component }] })`. The
  instance is the provider; render it as `<Router>{(props) => props.children}</Router>`, where the
  render-prop child is the root layout.
- `export const { paths } = Router` is a typed URL builder: `paths.dev.fixture`.
- Links are plain anchors: `<a href={paths.login}>`. Modifiers are attributes (`replace`,
  `noscroll`). Active state is CSS: `a[aria-current="page"]`, `a[data-active]`.

## Control flow

- `<For each={list}>{(item) => …}</For>`: keyed by default, `item` is the value. With
  `keyed={false}` the item is an accessor and the index is a number.
