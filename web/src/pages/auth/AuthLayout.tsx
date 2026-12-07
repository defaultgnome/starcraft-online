import type { JSX } from "@solidjs/web";
import { For, Show } from "solid-js";
import { isPhone } from "../../media";
import { faction, pickRandomFaction, setFaction } from "../../theme";
import { FactionTile } from "../../ui/FactionTile";
import { Logo } from "../../ui/Logo";
import { FACTIONS } from "../../ui/values";

/**
 * The frame of every signed-out page: emblem and allegiance on the left, the form on the right.
 * On a phone both columns dissolve (`contents`) and `order-*` makes one column of them.
 */
export function AuthLayout(props: {
  title: string;
  blurb: string;
  /** Shorter wording for a phone. */
  phoneBlurb?: string;
  footer?: JSX.Element;
  children: JSX.Element;
}) {
  return (
    <main class="flex flex-1 flex-col md:items-center md:justify-center md:px-8 md:py-12">
      <div
        class={[
          "flex w-full flex-1 flex-col gap-5 px-5 pt-9 pb-7",
          "max-md:bg-[radial-gradient(ellipse_80%_30%_at_50%_12%,var(--glow2),transparent_70%)]",
          "md:max-w-[1180px] md:flex-none md:flex-row md:flex-wrap md:gap-0 md:p-0",
          // theme.css classes take no `md:` variant.
          { panel: !isPhone() },
        ]}
      >
        <div
          class={[
            "relative flex flex-[1_1_500px] flex-col justify-between gap-8 px-10 pt-9 pb-10",
            "bg-[radial-gradient(ellipse_70%_55%_at_50%_42%,var(--glow2),transparent_70%)]",
            "max-md:contents",
          ]}
        >
          <div
            class={[
              "absolute inset-y-6 right-0 w-px max-md:hidden",
              "via-e2 bg-linear-to-b from-transparent to-transparent",
            ]}
          />
          <div
            class={[
              "cap tl flex items-center gap-2.5",
              "max-md:order-2 max-md:-mt-1.5 max-md:justify-center max-md:!text-[10px]",
            ]}
          >
            <span class="dot st-ok" />
            {/* The shell only gets here after the server has answered. */}
            <span>
              <span class="max-md:hidden">Command uplink · </span>Servers online
            </span>
          </div>
          <div
            class={[
              "flex justify-center max-md:order-1",
              "max-md:[&_svg]:h-[110px] max-md:[&_svg]:w-[104px]",
            ]}
          >
            <Logo variant="emblem" />
          </div>
          <Allegiance />
        </div>

        <div class="flex flex-[1_1_420px] flex-col gap-[26px] px-12 pt-12 pb-11 max-md:contents">
          <div class="flex flex-col gap-3 max-md:order-3 max-md:gap-2 max-md:text-center">
            <div class="eb text-[13px] max-md:hidden">Commander authentication</div>
            <h1 class="h1 text-[32px] md:text-[44px]">{props.title}</h1>
            <p class="tl m-0 text-[15px] leading-[1.45] md:text-[17px] md:leading-normal">
              <Show when={props.phoneBlurb} fallback={props.blurb}>
                <span class="max-md:hidden">{props.blurb}</span>
                <span class="md:hidden">{props.phoneBlurb}</span>
              </Show>
            </p>
          </div>
          <div class="rule h-px flex-none max-md:order-5" />
          <div class="flex flex-col gap-4 max-md:order-6">{props.children}</div>
          <div class="max-md:order-7 max-md:mt-auto">{props.footer}</div>
        </div>
      </div>
    </main>
  );
}

/** Picking a faction re-themes the page at once; the choice is remembered in this browser. */
function Allegiance() {
  return (
    <fieldset class="m-0 flex min-w-0 flex-col gap-3.5 border-0 p-0 max-md:order-4 max-md:gap-2.5">
      <legend class="sr-only">Choose your allegiance</legend>
      <div class="flex items-baseline justify-between max-md:hidden" aria-hidden="true">
        <span class="h2 text-[15px]">Choose your allegiance</span>
        <span class="tl text-sm">Sets your interface theme</span>
      </div>
      <span class="cap t1 !text-[10px] md:hidden" aria-hidden="true">
        Allegiance · sets your theme
      </span>
      <div class="flex gap-3.5 max-md:gap-2 max-md:[&_.cap]:!text-[9px]">
        <For each={FACTIONS}>
          {(choice) => (
            <FactionTile
              faction={choice}
              selected={faction() === choice}
              onSelect={() => setFaction(choice)}
            />
          )}
        </For>
        <FactionTile
          faction="random"
          selected={false}
          onSelect={() => setFaction(pickRandomFaction())}
        />
      </div>
    </fieldset>
  );
}
