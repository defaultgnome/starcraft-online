import type { JSX } from "@solidjs/web";
import { Show } from "solid-js";
import { Button } from "./Button";

const BOX = "flex flex-col items-center justify-center gap-3 px-6 py-10 text-center";

export function Spinner() {
  return (
    <div class={BOX} role="status" aria-label="Loading">
      <span class="border-e1 border-t-ehi size-9 animate-spin rounded-full border-2" />
    </div>
  );
}

export function EmptyState(props: { title: string; body?: string; action?: JSX.Element }) {
  return (
    <div class={BOX}>
      <h3 class="h2 text-[15px]">{props.title}</h3>
      <Show when={props.body}>
        <p class="tl max-w-sm text-sm">{props.body}</p>
      </Show>
      {props.action}
    </div>
  );
}

export function ErrorState(props: { message: string; onRetry?: () => void; action?: JSX.Element }) {
  return (
    <div class={BOX} role="alert">
      <p class="st-eq">{props.message}</p>
      <Show when={props.onRetry}>
        <Button size="small" onClick={() => props.onRetry?.()}>
          Try again
        </Button>
      </Show>
      {props.action}
    </div>
  );
}
