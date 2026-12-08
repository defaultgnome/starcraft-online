import { For, Show } from "solid-js";
import type { FactionCard, UnitProfile } from "../../gen/data";
import { Button } from "../../ui/Button";
import { DataErrorLink } from "../../ui/DataErrorLink";
import { Panel } from "../../ui/Panel";
import { EmptyState } from "../../ui/states";
import { Abilities } from "./Abilities";
import { saved_list_units_max } from "../../gen/limits";
import { option } from "./list-math";

/** The Unit Cards of the faction. `full` is how many Units the list already holds. */
export function UnitCards(props: {
  profiles: UnitProfile[];
  full: number;
  factionCards: FactionCard[];
  onAdd: (profile: UnitProfile) => void;
}) {
  return (
    <Panel head={<h2 class="h2 text-lg">Unit cards</h2>}>
      <div class="flex flex-col gap-2.5 p-4 md:px-6.5 md:py-5">
        <For
          each={props.profiles}
          fallback={<EmptyState title="No Units yet" body="This faction's cards are coming." />}
        >
          {(profile) => (
            <div class="fr row py-2">
              <div class="flex min-w-0 flex-1 flex-col leading-tight">
                <span class="rt text-base">{profile.name}</span>
                <span class="tl text-[13px]">
                  <span class="capitalize">{profile.slot}</span> ·{" "}
                  {profile.composition.map((each) => each.models).join(" or ")} models
                  {profile.unique ? " · Unique" : ""}
                  <Show when={profile.faction_card_required}>
                    {(id) => (
                      <> · Needs {props.factionCards.find((card) => card.id === id())?.name}</>
                    )}
                  </Show>
                </span>
                <Abilities abilities={profile.abilities} faction={profile.faction} />
                <DataErrorLink faction={profile.faction} unit_name={profile.name} />
              </div>
              <span class="num text-sm">{option(profile, 0).cost_minerals}</span>
              <Button
                size="small"
                disabled={props.full >= saved_list_units_max}
                onClick={() => props.onAdd(profile)}
              >
                Add
              </Button>
            </div>
          )}
        </For>
      </div>
    </Panel>
  );
}
