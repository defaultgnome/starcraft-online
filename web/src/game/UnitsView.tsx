import { For, Show } from "solid-js";
import { DataErrorLink } from "../ui/DataErrorLink";
import { Icon } from "../ui/Icon";
import { GroupHead } from "./GroupHead";
import type { SideModel, UnitModel } from "./view-model";

const group_labels = [
  ["deployed", "Deployed"],
  ["reserved", "Reserved"],
  ["destroyed", "Destroyed"],
] as const;

export function UnitsView(props: { groups: SideModel["groups"] }) {
  return (
    <For each={group_labels}>
      {([key, label]) => (
        <>
          <GroupHead label={label} count={props.groups[key].length} />
          <For each={props.groups[key]}>{(unit) => <UnitRow unit={unit} />}</For>
        </>
      )}
    </For>
  );
}

export function UnitRow(props: { unit: UnitModel }) {
  return (
    <div
      class={[
        "fr flex flex-none flex-col gap-2 px-3 pt-2.5 pb-3",
        { "is-act": props.unit.state === "active", "is-off": props.unit.state === "off" },
      ]}
    >
      <div class="flex items-center gap-2">
        <span class="rt x min-w-0 flex-1 text-xs">{props.unit.name}</span>
        <span
          class={[
            "flex items-center gap-1 text-xs font-semibold",
            props.unit.models_alive < props.unit.models_max ? "st-eq" : "tl",
          ]}
        >
          <Icon name="models" size={13} />
          <span class="sr-only">Models remaining of full strength: </span>
          {props.unit.models_alive}/{props.unit.models_max}
        </span>
        <span class="num border-e1 border px-1.5 py-px text-xs">{supplyText(props.unit)} SP</span>
      </div>
      <Show when={props.unit.upgrades.length > 0}>
        <div class="flex flex-wrap gap-1.5">
          <For each={props.unit.upgrades}>{(upgrade) => <span class="upg">{upgrade}</span>}</For>
        </div>
      </Show>
      <DataErrorLink faction={props.unit.faction} unit_name={props.unit.name} />
    </div>
  );
}

const unknown = "\u2014";

function supplyText(unit: UnitModel): string {
  return unit.supply === null ? unknown : String(unit.supply);
}
