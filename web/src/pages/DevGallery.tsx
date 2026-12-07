// The design handoff's "UI states" sheet rebuilt from the kit, then the rest of the kit.
import { For } from "solid-js";
import { faction, setFaction } from "../theme";
import { SvgDefs } from "../ui/SvgDefs";
import { Toaster } from "../ui/Toaster";
import { FACTION_NAMES, parseFaction } from "../ui/values";
import { KitSheet } from "./gallery/KitSheet";
import { StatesSheet } from "./gallery/StatesSheet";

export default function DevGallery() {
  // `?faction=zerg` lets a headless screenshot pick the theme.
  const asked = new URLSearchParams(window.location.search).get("faction");
  if (asked !== null) setFaction(parseFaction(asked));
  return (
    <main class="flex flex-col gap-10 p-4 md:px-16 md:py-14">
      <SvgDefs />
      <Toaster />
      <header class="flex flex-wrap items-end justify-between gap-10">
        <div class="flex flex-col gap-2.5">
          <div class="eb text-[15px]">Theme language · v3 · {FACTION_NAMES[faction()]}</div>
          <h1 class="h1 text-[54px] max-md:text-4xl">UI states</h1>
          <p class="tl max-w-[760px] text-[17px]">
            Every interactive surface has a disabled, normal, hover and selected look. Edges
            brighten, an inner glow rises from the bottom, and a faint outer line frames each
            element.
          </p>
        </div>
        <div class="tabs">
          <For each={["terran", "protoss", "zerg"] as const}>
            {(name) => (
              <button
                type="button"
                class={["tab", { "is-sel": faction() === name }]}
                onClick={() => setFaction(name)}
              >
                <span>{FACTION_NAMES[name]}</span>
              </button>
            )}
          </For>
        </div>
      </header>
      <div class="flex flex-wrap items-start gap-12 xl:flex-nowrap">
        <StatesSheet />
      </div>
      <KitSheet />
    </main>
  );
}
