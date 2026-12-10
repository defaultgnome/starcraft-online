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

/** How a Unit is picked from its row. */
export interface UnitPicking {
  selected?: number | null;
  onSelect?: (unit: number) => void;
}

export function UnitsView(props: UnitPicking & { groups: SideModel["groups"] }) {
  return (
    <For each={group_labels}>
      {([key, label]) => (
        <>
          <GroupHead label={label} count={props.groups[key].length} />
          <For each={props.groups[key]}>
            {(unit) => (
              <UnitRow
                unit={unit}
                selected={props.selected === unit.id}
                onSelect={key === "destroyed" ? undefined : props.onSelect}
              />
            )}
          </For>
        </>
      )}
    </For>
  );
}

export function UnitRow(props: {
  unit: UnitModel;
  selected?: boolean;
  onSelect?: (unit: number) => void;
}) {
  return (
    <div
      class={[
        "fr relative flex flex-none flex-col gap-2 px-3 pt-2.5 pb-3",
        {
          "is-act": props.unit.state === "active" || props.selected === true,
          "is-off": props.unit.state === "off",
        },
      ]}
    >
      <div class="flex items-center gap-2">
        <Show
          when={props.onSelect}
          fallback={
            <span class="rt x min-w-0 flex-1 truncate text-xs" title={props.unit.name}>
              {props.unit.name}
            </span>
          }
        >
          {(select) => (
            // The pseudo-element makes the whole row the button's target.
            <button
              type="button"
              class={[
                "rt x min-w-0 flex-1 truncate text-left text-xs",
                "after:absolute after:inset-0",
              ]}
              aria-pressed={props.selected === true ? "true" : "false"}
              title={props.unit.name}
              onClick={() => select()(props.unit.id)}
            >
              {props.unit.name}
            </button>
          )}
        </Show>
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
      <div class="relative z-10 self-start">
        <DataErrorLink faction={props.unit.faction} unit_name={props.unit.name} />
      </div>
    </div>
  );
}

const unknown = "\u2014";

function supplyText(unit: UnitModel): string {
  return unit.supply === null ? unknown : String(unit.supply);
}
