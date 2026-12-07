import { Dynamic } from "@solidjs/web";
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
}) {
  const is_link = () => props.href !== undefined && !props.disabled;
  return (
    <Dynamic
      component={is_link() ? "a" : "button"}
      href={is_link() ? props.href : undefined}
      type={is_link() ? undefined : "button"}
      disabled={is_link() ? undefined : props.disabled}
      class={["fr ib max-md:!size-11", { "is-off": props.disabled }, props.class]}
      aria-label={props.label}
      title={props.label}
      onClick={() => props.onClick?.()}
    >
      <Icon name={props.icon} size={props.size ?? 16} />
    </Dynamic>
  );
}
