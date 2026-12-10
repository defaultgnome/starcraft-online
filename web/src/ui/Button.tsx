import { dynamic, type JSX } from "@solidjs/web";
import { Show } from "solid-js";

export function Button(props: {
  /** `cta` has the triangle at the bottom. */
  variant?: "default" | "cta";
  /** `primary` and `secondary` follow the faction theme; `danger` is red in all of them. */
  color?: "primary" | "secondary" | "danger";
  size?: "small" | "medium";
  href?: string;
  target?: "_self";
  type?: "button" | "submit";
  disabled?: boolean;
  autofocus?: boolean;
  title?: string;
  "aria-label"?: string;
  "aria-keyshortcuts"?: string;
  "aria-expanded"?: "true" | "false";
  onClick?: (event: MouseEvent) => void;
  class?: JSX.HTMLAttributes<HTMLElement>["class"];
  children: JSX.Element;
}) {
  const is_link = () => props.href !== undefined;
  const is_small = () => props.size === "small";
  const Root = dynamic(() => (is_link() ? "a" : "button"));
  return (
    <Root
      href={props.disabled ? undefined : props.href}
      target={props.target}
      type={is_link() ? undefined : (props.type ?? "button")}
      disabled={is_link() ? undefined : props.disabled}
      aria-disabled={props.disabled ? "true" : undefined}
      tabindex={is_link() && props.disabled ? -1 : undefined}
      title={props.title}
      aria-label={props["aria-label"]}
      aria-keyshortcuts={props["aria-keyshortcuts"]}
      aria-expanded={props["aria-expanded"]}
      autofocus={props.autofocus}
      class={[
        "btn",
        props.color ?? "primary",
        { tri: props.variant === "cta", "sm max-md:h-11": is_small(), "is-off": props.disabled },
        props.class,
      ]}
      onClick={(event: MouseEvent) => props.disabled || props.onClick?.(event)}
    >
      {props.children}
      <Show when={!is_small()}>
        <i />
      </Show>
    </Root>
  );
}
