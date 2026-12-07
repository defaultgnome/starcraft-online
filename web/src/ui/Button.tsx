import { Dynamic, type JSX } from "@solidjs/web";
import { Show } from "solid-js";

export function Button(props: {
  variant?: "cta" | "btn";
  small?: boolean;
  danger?: boolean;
  href?: string;
  type?: "button" | "submit";
  disabled?: boolean;
  onClick?: () => void;
  class?: string;
  children: JSX.Element;
}) {
  const is_link = () => props.href !== undefined;
  return (
    <Dynamic
      component={is_link() ? "a" : "button"}
      href={props.disabled ? undefined : props.href}
      type={is_link() ? undefined : (props.type ?? "button")}
      disabled={is_link() ? undefined : props.disabled}
      aria-disabled={props.disabled ? "true" : undefined}
      class={[
        props.variant ?? "btn",
        { "sm max-md:h-11": props.small, danger: props.danger, "is-off": props.disabled },
        props.class,
      ]}
      onClick={() => props.disabled || props.onClick?.()}
    >
      {props.children}
      <Show when={!props.small}>
        <i />
      </Show>
    </Dynamic>
  );
}
