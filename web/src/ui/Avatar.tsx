import { dynamic } from "@solidjs/web";
import { initials } from "./values";

const SIZES = {
  small: { box: "h-10 w-9", text: "text-[11px]" },
  medium: { box: "h-[50px] w-11", text: "text-[13px]" },
  large: { box: "h-27 w-24", text: "text-[28px]" },
};

export function Avatar(props: {
  name: string;
  size?: "small" | "medium" | "large";
  href?: string;
  label?: string;
}) {
  const size = () => SIZES[props.size ?? "medium"];
  const Root = dynamic(() => (props.href === undefined ? "span" : "a"));
  return (
    <Root
      href={props.href}
      role={props.href === undefined ? "img" : undefined}
      aria-label={props.label ?? props.name}
      class={["av hex", size().box]}
    >
      <span class={["hex", size().text]}>{initials(props.name)}</span>
    </Root>
  );
}
