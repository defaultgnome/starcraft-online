import { For } from "solid-js";
import { paths } from "../../router";

// One-off icons: only this nav draws them.
export const sections = [
  {
    id: "account",
    label: "Account",
    title: "Edit profile",
    icon: "M12 4.7a3.8 3.8 0 1 1 0 7.6 3.8 3.8 0 0 1 0-7.6zM4.5 20c1.2-4 4-6 7.5-6s6.3 2 7.5 6",
  },
  {
    id: "audio",
    label: "Audio",
    title: "Audio",
    icon: "M4 9v6h4l5 4V5L8 9zM16.5 9a4 4 0 0 1 0 6M19 6.5a7.5 7.5 0 0 1 0 11",
  },
  { id: "video", label: "Video", title: "Video", icon: "M3 5h18v12H3zM8 21h8M12 17v4" },
  {
    id: "controls",
    label: "Controls",
    title: "Controls",
    icon: "M2 6h20v12H2zM6 10h.1M10 10h.1M14 10h.1M18 10h.1M7 14h10",
  },
  {
    id: "gameplay",
    label: "Gameplay",
    title: "Gameplay",
    icon: "M12 2l8.5 5v10L12 22l-8.5-5V7zM12 8v8M8 12h8",
  },
] as const;

export type Section = (typeof sections)[number];

export function SectionNav(props: { current: Section["id"] }) {
  return (
    <aside class="panel w-[280px] flex-none pt-[22px] pb-3.5">
      <h1 class="h1 px-5 pb-4 !text-[26px]">Settings</h1>
      <div class="pm-sep !mt-0" />
      <nav aria-label="Settings sections" class="flex flex-col">
        <For each={sections}>
          {(item) => (
            <a
              href={paths.settings(item.id)}
              class={["pm-i !h-12", { "is-hover": props.current === item.id }]}
              aria-current={props.current === item.id ? "page" : undefined}
            >
              <svg
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                stroke-width="2"
                aria-hidden="true"
              >
                <path d={item.icon} />
              </svg>
              {item.label}
            </a>
          )}
        </For>
      </nav>
    </aside>
  );
}

export function SectionTabs(props: { current: Section["id"] }) {
  return (
    <nav aria-label="Settings sections" class="stabs flex-none">
      <For each={sections}>
        {(item) => (
          <a
            href={paths.settings(item.id)}
            ref={(element) => {
              // The last tabs start off screen.
              if (props.current !== item.id) return;
              requestAnimationFrame(() =>
                element.scrollIntoView({ block: "nearest", inline: "nearest" }),
              );
            }}
            class={[
              "fr chip flex !h-11 items-center no-underline",
              { "is-sel": props.current === item.id },
            ]}
            aria-current={props.current === item.id ? "page" : undefined}
          >
            {item.label}
          </a>
        )}
      </For>
    </nav>
  );
}
