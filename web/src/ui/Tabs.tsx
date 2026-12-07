import { useLocation } from "@solidjs/router";
import { For } from "solid-js";
import { isPhone } from "../media";

export function Tabs(props: { items: { label: string; href: string }[] }) {
  const location = useLocation();
  return (
    <nav class={["tabs", { full: isPhone() }]}>
      <For each={props.items}>
        {(item) => (
          <a
            href={item.href}
            class={["tab", { "is-sel": location.pathname === item.href }]}
            aria-current={location.pathname === item.href ? "page" : undefined}
          >
            <span class="max-md:!leading-[42px]">{item.label}</span>
          </a>
        )}
      </For>
    </nav>
  );
}
