import type { JSX } from "@solidjs/web";
import { Match, Switch } from "solid-js";
import { ErrorState, Spinner } from "../ui/states";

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
  /** A way out, shown under a failed load. */
  errorAction?: JSX.Element;
  children: (data: () => T) => JSX.Element;
}) {
  const data = () => props.query.data as T;
  return (
    <Switch fallback={props.children(data)}>
      <Match when={props.query.isLoadingError}>
        <ErrorState
          message={props.query.error?.message ?? ""}
          onRetry={() => props.query.refetch()}
          action={props.errorAction}
        />
      </Match>
      <Match when={props.query.isPending}>
        <Spinner />
      </Match>
      <Match when={props.empty?.(data())}>{props.emptyView}</Match>
    </Switch>
  );
}
