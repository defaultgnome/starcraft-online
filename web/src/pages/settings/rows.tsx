import type { JSX } from "@solidjs/web";
import { Show } from "solid-js";
import { Slider } from "../../ui/Slider";

// On a phone the value (and Reset) join the title's line and the slider takes the next.
const phone_stacked = [
  "max-md:!grid max-md:grid-cols-[1fr_auto_auto] max-md:!gap-x-4 max-md:!gap-y-2",
  "max-md:[&>div]:contents max-md:[&>div>div]:contents",
  "max-md:[&_.rngw]:order-last max-md:[&_.rngw]:col-span-3",
  "max-md:[&_.val]:!w-auto max-md:[&_.val]:!border-0 max-md:[&_.val]:!bg-none",
  "max-md:[&_.val]:!shadow-none [&_button]:text-[11px] [&_button]:font-bold [&_button]:uppercase",
];

export function Label(props: { title: string; description?: string; class?: string }) {
  return (
    <div class="flex min-w-0 flex-1 flex-col gap-1">
      <span class={["stt", props.class]}>{props.title}</span>
      <Show when={props.description}>
        <span class="sds">{props.description}</span>
      </Show>
    </div>
  );
}

/** A labelled setting; the last one drops its divider. */
export function Row(props: {
  title: string;
  description?: string;
  class?: string | string[];
  titleClass?: string;
  children: JSX.Element;
}) {
  return (
    <div class={["srow last:!bg-none", props.class]}>
      <Label title={props.title} description={props.description} class={props.titleClass} />
      {props.children}
    </div>
  );
}

export function SliderRow(props: Parameters<typeof Slider>[0]) {
  return (
    <div class={["srow last:!bg-none", phone_stacked]}>
      <span class="stt t1 md:w-[190px] md:flex-none">{props.label}</span>
      <div class="md:min-w-0 md:flex-1">
        <Slider {...props} />
      </div>
    </div>
  );
}
