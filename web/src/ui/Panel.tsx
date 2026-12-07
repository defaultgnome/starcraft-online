import { Dynamic, type JSX } from "@solidjs/web";
import { Show } from "solid-js";

export function Panel(props: {
  head?: JSX.Element;
  class?: string;
  as?: "section" | "aside";
  label?: string;
  children: JSX.Element;
}) {
  return (
    <Dynamic
      component={props.as ?? "section"}
      class={["panel", props.class]}
      aria-label={props.label}
    >
      <Show when={props.head}>
        <div class="head">{props.head}</div>
      </Show>
      {props.children}
    </Dynamic>
  );
}
