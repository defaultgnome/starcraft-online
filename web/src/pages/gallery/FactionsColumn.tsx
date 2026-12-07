import { For } from "solid-js";
import { FactionTile } from "../../ui/FactionTile";

const STATES = [
  { label: "Disabled", disabled: true, selected: false, class: "" },
  { label: "Normal", disabled: false, selected: false, class: "" },
  { label: "Hover", disabled: false, selected: false, class: "is-hover" },
  { label: "Selected", disabled: false, selected: true, class: "" },
];
const KINDS = ["terran", "zerg", "protoss", "random"] as const;
const STAR = "M12 2l2.9 6.6 7.1.6-5.4 4.7 1.6 7L12 17.3 5.8 21l1.6-7L2 9.2l7.1-.6z";

export function FactionTiles() {
  return (
    <>
      <div class="cap t1 !text-[13px]">Faction select</div>
      <For each={STATES}>
        {(state) => (
          <div class="flex items-center gap-4">
            <span class="cap td w-16 flex-none !text-[10px]">{state.label}</span>
            <div class="flex min-w-0 flex-1 gap-1.5 md:gap-3.5">
              <For each={KINDS}>
                {(kind) => (
                  <FactionTile
                    faction={kind}
                    selected={state.selected}
                    disabled={state.disabled}
                    class={state.class}
                    onSelect={() => {}}
                  />
                )}
              </For>
            </div>
          </div>
        )}
      </For>
    </>
  );
}

export function Badges() {
  return (
    <>
      <div class="cap t1 mt-4.5 !text-[13px]">Rank &amp; badges</div>
      <div class="flex flex-wrap items-center gap-6.5 md:pl-20">
        <span class="medal">8</span>
        <span class="medal !relative flex-col gap-[3px] pt-1 leading-none">
          {/* .p2 is the theme's red palette. */}
          <span class="p2 absolute -top-[9px]">
            <span
              class={[
                "bg-e2 border-bg0 text-t0 flex size-4.5 items-center justify-center",
                "rounded-full border-2 text-[11px] [font-stretch:100%]",
              ]}
            >
              !
            </span>
          </span>
          <span class="t1 text-[9px] font-bold tracking-[.14em]">CAPPED</span>
          <span class="text-[26px]">5</span>
        </span>
        <span class="medal c">15</span>
        <span class="medal c">
          <svg width="34" height="34" viewBox="0 0 24 24" aria-hidden="true">
            <path d={STAR} style={{ fill: "var(--ct)" }} />
          </svg>
        </span>
        <span class="medal off">?</span>
      </div>
    </>
  );
}
