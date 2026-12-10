import { dynamic } from "@solidjs/web";
import { Icon } from "./Icon";
import type { IconName } from "./icons";

export function IconButton(props: {
  icon: IconName;
  label: string;
  onClick?: () => void;
  href?: string;
  size?: number;
  disabled?: boolean;
  class?: string;
  title?: string;
  ref?: (element: HTMLElement) => void;
}) {
  const is_link = () => props.href !== undefined && !props.disabled;
  const Root = dynamic(() => (is_link() ? "a" : "button"));
  return (
    <Root
      ref={props.ref}
      href={is_link() ? props.href : undefined}
      type={is_link() ? undefined : "button"}
      disabled={is_link() ? undefined : props.disabled}
      class={["fr ib max-md:!size-11", { "is-off": props.disabled }, props.class]}
      aria-label={props.label}
      title={props.title ?? props.label}
      onClick={() => props.onClick?.()}
    >
      <Icon name={props.icon} size={props.size ?? 16} />
    </Root>
  );
}
