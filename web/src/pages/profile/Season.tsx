import { createSignal, For } from "solid-js";
import type { EngagementScale, Profile } from "../../gen/api";
import { HexPattern } from "../../ui/HexPattern";
import { Panel } from "../../ui/Panel";
import { ChoiceTabs } from "../../ui/Tabs";
import { RankEmblem } from "./RankEmblem";

const ladders: { value: EngagementScale; label: string }[] = [
  { value: "standard", label: "Standard" },
  { value: "skirmish", label: "Skirmish" },
];

/** Gap: the API has no ladders yet (#15), so every ranked figure is "—". */
export function Season(props: { profile: Profile; mine: boolean }) {
  const [ladder, setLadder] = createSignal<EngagementScale>("standard");
  return (
    <Panel
      head={
        <div class="flex w-full flex-col gap-3 md:flex-row md:items-center md:justify-between">
          <h2 class="h2 text-[17px] md:text-2xl">Season</h2>
          <ChoiceTabs items={ladders} value={ladder()} onChange={(scale) => setLadder(scale)} />
        </div>
      }
    >
      <div
        class={[
          "flex flex-col gap-5 px-4 py-5",
          "md:flex-row md:flex-wrap md:gap-9 md:px-7 md:py-6.5",
        ]}
      >
        <div class="flex items-center gap-3.5 md:flex-col md:gap-0.5 md:self-start">
          <RankEmblem />
          <div class="flex flex-col md:items-center">
            <span class="cap t1">Rank</span>
            <span class="num text-2xl md:text-[40px]">—</span>
          </div>
        </div>
        <div class="flex flex-col gap-2.5 md:flex-1 md:basis-85">
          <p class="tl m-0 text-[17px]">
            {props.mine ? "Your" : "Their"} {ladder()} rating:{" "}
            <span class="num text-[17px]">—</span>
          </p>
          <h3 class="h2 mt-3 text-[13px] md:text-[15px]">This season</h3>
          <div class="stats">
            <Stat label="Games played" />
            <Stat label="Wins" />
            <Stat label="Peak rating" />
          </div>
        </div>
        <div class="flex flex-col gap-3.5 md:flex-1 md:basis-90">
          <h3 class="h2 text-[15px] max-md:hidden">All time</h3>
          <div class="stats max-md:hidden">
            <Stat label="Total matches" value={props.profile.record.games} />
            <Stat label="Best win streak" value={props.profile.win_streak_best} />
          </div>
          <h3 class="h2 mt-2 text-[13px] md:text-[15px]">Ladders</h3>
          <For each={ladders}>
            {(item) => (
              <div class={["ban", { dim: ladder() !== item.value }]}>
                <div>
                  <HexPattern />
                  <span class="av hex relative h-14 w-12.5">
                    <span class="hex text-t0 text-base">—</span>
                  </span>
                  <div class="relative flex flex-col leading-tight">
                    <span class="h2 text-base md:text-xl">{item.label}</span>
                    <span class="tl text-sm md:text-[15px]">Unranked</span>
                  </div>
                </div>
              </div>
            )}
          </For>
        </div>
      </div>
    </Panel>
  );
}

function Stat(props: { label: string; value?: number }) {
  return (
    <div class="stat">
      <span>{props.label}</span>
      <span>{props.value ?? "—"}</span>
    </div>
  );
}
