import type { JSX } from "@solidjs/web";
import { Match, Switch } from "solid-js";

interface AsyncQuery<T> {
  readonly data: T | undefined;
  readonly error: Error | null;
  readonly isPending: boolean;
  readonly isLoadingError: boolean;
  refetch(): unknown;
}

/** The one way a page shows a query: loading, failed, empty, or the data. */
export function Async<T>(props: {
  query: AsyncQuery<T>;
  empty?: (data: T) => boolean;
  emptyView?: JSX.Element;
  children: (data: () => T) => JSX.Element;
}) {
  const data = () => props.query.data as T;
  // Loading and failure are plain markup until the UI kit's Spinner and ErrorState replace them.
  return (
    <Switch fallback={props.children(data)}>
      <Match when={props.query.isLoadingError}>
        <div role="alert">
          <p>{props.query.error?.message}</p>
          <button type="button" onClick={() => props.query.refetch()}>
            Retry
          </button>
        </div>
      </Match>
      <Match when={props.query.isPending}>
        <p role="status">Loading…</p>
      </Match>
      <Match when={props.empty?.(data())}>{props.emptyView}</Match>
    </Switch>
  );
}
