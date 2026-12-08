import { createUniqueId, For, Show } from "solid-js";
import type { ListUnit } from "../../gen/api";
import type { UnitProfile, UpgradeId } from "../../gen/data";
import type { ListUnitLine } from "../../gen/engine";
import { IconButton } from "../../ui/IconButton";
import { Panel } from "../../ui/Panel";
import { EmptyState } from "../../ui/states";
import { formatMinerals } from "../../ui/values";
import { option, stepModels, toggled, upgradeCost } from "./list-math";

/** The Units chosen, each with its model count. `lines` is the engine's price of each, in the
 * same order; null until the engine has loaded. */
export function Units(props: {
  units: ListUnit[];
  lines: readonly ListUnitLine[] | null;
  profiles: UnitProfile[];
  onChange: (units: ListUnit[]) => void;
}) {
  const set = (index: number, patch: Partial<ListUnit>) =>
    props.onChange(props.units.map((unit, at) => (at === index ? { ...unit, ...patch } : unit)));
  const remove = (index: number) => props.onChange(props.units.filter((_, at) => at !== index));
  return (
    <Panel
      head={
        <h2 class="h2 text-lg">
          Your list <span class="tl text-sm">· {props.units.length}</span>
        </h2>
      }
    >
      <div class="flex flex-col gap-2.5 p-4 md:px-6.5 md:py-5">
        <For
          each={props.units}
          keyed={false}
          fallback={<EmptyState title="No Units" body="Add Units from the cards." />}
        >
          {(unit, index) => (
            <Show when={props.profiles.find((profile) => profile.id === unit().profile)}>
              {(profile) => (
                <div class="fr row flex-wrap !gap-2.5 py-2 max-md:!gap-1.5 max-md:!px-2.5">
                  <div class="flex min-w-0 flex-1 flex-col leading-tight">
                    <span class="rt truncate text-base">{profile().name}</span>
                    <span class="tl text-[13px] max-md:text-[12px]">
                      {lineText(props.lines?.[index])}
                    </span>
                  </div>
                  <Stepper
                    profile={profile()}
                    models={unit().models}
                    onChange={(models) => set(index, { models })}
                  />
                  <IconButton
                    icon="close"
                    label={`Remove ${profile().name}`}
                    onClick={() => remove(index)}
                  />
                  <Upgrades
                    profile={profile()}
                    unit={unit()}
                    onChange={(upgrades) => set(index, { upgrades })}
                  />
                </div>
              )}
            </Show>
          )}
        </For>
      </div>
    </Panel>
  );
}

function Upgrades(props: {
  profile: UnitProfile;
  unit: ListUnit;
  onChange: (upgrades: UpgradeId[]) => void;
}) {
  const describe_id = createUniqueId();
  return (
    <Show when={props.profile.upgrades.length > 0}>
      <div class="flex basis-full flex-wrap gap-1.5">
        <For each={props.profile.upgrades}>
          {(upgrade) => {
            const chosen = () => props.unit.upgrades.includes(upgrade.id);
            return (
              <div class="flex max-w-64 flex-col gap-1">
                <button
                  type="button"
                  class={["fr abl max-md:!h-11", { "is-sel": chosen() }]}
                  aria-pressed={chosen() ? "true" : "false"}
                  aria-describedby={
                    upgrade.ability?.text ? `${describe_id}-${upgrade.id}` : undefined
                  }
                  onClick={() => props.onChange(toggled(props.unit.upgrades, upgrade.id))}
                >
                  {upgrade.name} · {upgradeCost(props.profile, props.unit.models, upgrade.id)}
                </button>
                <Show when={upgrade.ability?.text}>
                  <span id={`${describe_id}-${upgrade.id}`} class="tl text-xs">
                    {upgrade.ability?.text}
                  </span>
                </Show>
              </div>
            );
          }}
        </For>
      </div>
    </Show>
  );
}

function Stepper(props: {
  profile: UnitProfile;
  models: number;
  onChange: (models: number) => void;
}) {
  const step = (by: number) => props.onChange(stepModels(props.profile, props.models, by));
  const first = () => option(props.profile, 0).models;
  const last = () => option(props.profile, -1).models;
  const button = "fr ib text-lg max-md:!size-11";
  return (
    <fieldset
      class="flex items-center gap-1 max-md:gap-0.5"
      aria-label={`${props.profile.name} models`}
    >
      <button
        type="button"
        class={[button, { "is-off": props.models <= first() }]}
        aria-label="Fewer models"
        disabled={props.models <= first()}
        onClick={() => step(-1)}
      >
        −
      </button>
      <output class="num w-7 text-center">{props.models}</output>
      <button
        type="button"
        class={[button, { "is-off": props.models >= last() }]}
        aria-label="More models"
        disabled={props.models >= last()}
        onClick={() => step(1)}
      >
        +
      </button>
    </fieldset>
  );
}

function lineText(line: ListUnitLine | undefined): string {
  return line ? `${formatMinerals(line.minerals)} · ${line.supply} Supply` : "—";
}
