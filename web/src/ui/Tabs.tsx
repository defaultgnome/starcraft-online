import { useLocation } from "@solidjs/router";
import { For } from "solid-js";
import { isPhone } from "../media";

/** Tabs that are links: the one for the current page is selected. */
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

/** Tabs that switch what the page shows, without a link. */
export function ChoiceTabs<T>(props: {
  items: readonly { label: string; value: T }[];
  value: T;
  onChange: (value: T) => void;
}) {
  return (
    <div class={["tabs", { full: isPhone() }]}>
      <For each={props.items}>
        {(item) => (
          <button
            type="button"
            class={["tab", { "is-sel": props.value === item.value }]}
            aria-pressed={props.value === item.value ? "true" : "false"}
            onClick={() => props.onChange(item.value)}
          >
            <span class="max-md:!leading-[42px]">{item.label}</span>
          </button>
        )}
      </For>
    </div>
  );
}
