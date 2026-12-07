import { Dynamic } from "@solidjs/web";
import { initials } from "./values";

const SIZES = {
  sm: { box: "h-10 w-9", text: "text-[11px]" },
  md: { box: "h-[50px] w-11", text: "text-[13px]" },
  lg: { box: "h-27 w-24", text: "text-[28px]" },
};

export function Avatar(props: {
  name: string;
  size?: "sm" | "md" | "lg";
  href?: string;
  label?: string;
}) {
  const size = () => SIZES[props.size ?? "md"];
  return (
    <Dynamic
      component={props.href === undefined ? "span" : "a"}
      href={props.href}
      role={props.href === undefined ? "img" : undefined}
      aria-label={props.label ?? props.name}
      class={["av hex", size().box]}
    >
      <span class={["hex", size().text]}>{initials(props.name)}</span>
    </Dynamic>
  );
}
