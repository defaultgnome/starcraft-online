import { byId } from "../../data/ids";
import { createUniqueId, For, Show } from "solid-js";
import type { ListUnit } from "../../gen/api";
import type { UnitProfile, UpgradeId } from "../../gen/data";
import type { ListUnitLine } from "../../gen/engine";
import { IconButton } from "../../ui/IconButton";
import { longPress } from "../../ui/long-press";
import { EmptyState } from "../../ui/states";
import { formatMinerals } from "../../ui/values";
import { option, stepModels, toggled, upgradeCost } from "./list-math";
import { Stepper } from "./Stepper";

/** The Units chosen, each with its model count. `lines` is the engine's price of each, in the
 * same order; null until the engine has loaded. */
export function Units(props: {
  units: ListUnit[];
  lines: readonly ListUnitLine[] | null;
  profiles: UnitProfile[];
  onChange: (units: ListUnit[]) => void;
  onShow: (profile: UnitProfile) => void;
}) {
  const set = (index: number, patch: Partial<ListUnit>) =>
    props.onChange(props.units.map((unit, at) => (at === index ? { ...unit, ...patch } : unit)));
  const remove = (index: number) => props.onChange(props.units.filter((_, at) => at !== index));
  return (
    <For
      each={props.units}
      keyed={false}
      fallback={<EmptyState title="No Units" body="Add Units from the cards." />}
    >
      {(unit, index) => (
        <Show when={byId(props.profiles, unit().profile)}>
          {(profile) => {
            const press = longPress(() => props.onShow(profile()));
            return (
              <div
                {...press}
                class={[
                  "fr row flex-wrap !gap-2.5 py-2 max-md:!gap-1.5 max-md:!px-2.5",
                  "[-webkit-touch-callout:none] pointer-coarse:select-none",
                ]}
              >
                <div class="flex min-w-0 flex-1 flex-col leading-tight">
                  <span class="rt truncate text-base">{profile().name}</span>
                  <span class="tl text-[13px] max-md:text-[12px]">
                    {lineText(props.lines?.[index])}
                  </span>
                </div>
                <Models
                  profile={profile()}
                  models={unit().models}
                  onChange={(models) => set(index, { models })}
                />
                <IconButton
                  icon="info"
                  label={`${profile().name} card`}
                  onClick={() => props.onShow(profile())}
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
            );
          }}
        </Show>
      )}
    </For>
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

function Models(props: {
  profile: UnitProfile;
  models: number;
  onChange: (models: number) => void;
}) {
  return (
    <Stepper
      label={`${props.profile.name} models`}
      value={String(props.models)}
      fewer={{ label: "Fewer models", off: props.models <= option(props.profile, 0).models }}
      more={{ label: "More models", off: props.models >= option(props.profile, -1).models }}
      onStep={(by) => props.onChange(stepModels(props.profile, props.models, by))}
    />
  );
}

function lineText(line: ListUnitLine | undefined): string {
  return line ? `${formatMinerals(line.minerals)} · ${line.supply} Supply` : "—";
}
