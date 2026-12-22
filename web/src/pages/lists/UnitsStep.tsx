import { For, Show } from "solid-js";
import type { ListInput, ListUnit } from "../../gen/api";
import type { ContentData, UnitProfile } from "../../gen/data";
import type { ListReport } from "../../gen/engine";
import { saved_list_units_max } from "../../gen/limits";
import { isPhone } from "../../media";
import { Button } from "../../ui/Button";
import { DataErrorLink } from "../../ui/DataErrorLink";
import { IconButton } from "../../ui/IconButton";
import { longPress } from "../../ui/long-press";
import { EmptyState } from "../../ui/states";
import { CatalogPanel, SectionHead } from "./CatalogPanel";
import { infestedTerran, matches, offered, unitGroups } from "./catalog";
import { counted } from "../../ui/values";

interface Props {
  content: ContentData;
  draft: ListInput;
  /** Null until the engine has answered; then each group says its Army Slots. */
  report: ListReport | null;
  onChange: (units: ListUnit[]) => void;
  onShow: (profile: UnitProfile) => void;
}

export function UnitsStep(props: Props) {
  const slots = (slot: NonNullable<UnitProfile["slot"]>) => {
    const report = props.report;
    if (!report) return undefined;
    return `${report.slots_used[slot]} / ${report.slots_open[slot]} ${slot} slots`;
  };
  const cards = () => {
    const { units } = props.content;
    const { faction, faction_card } = props.draft;
    const card = props.content.faction_cards.find((each) => each.id === faction_card);
    const guests = units.filter((profile) => infestedTerran(profile, card));
    return [...offered(units, faction, faction_card), ...guests];
  };
  return (
    <CatalogPanel title="Units">
      {(search) => (
        <For
          each={unitGroups(cards().filter((profile) => matches(profile.name, search())))}
          fallback={<EmptyState title="No Units" body="No Unit Cards to show." />}
          keyed={false}
        >
          {(group) => (
            <>
              <SectionHead title={group().slot} note={slots(group().slot)} />
              <For each={group().profiles}>{(profile) => <Row {...props} profile={profile} />}</For>
            </>
          )}
        </For>
      )}
    </CatalogPanel>
  );
}

function Row(props: Props & { profile: UnitProfile }) {
  const profile = () => props.profile;
  const taken = () => props.draft.units.some((unit) => unit.profile === profile().id);
  const press = longPress(() => props.onShow(profile()));
  const line = () => {
    const models = profile().composition.map((each) => each.models);
    const count =
      models.length === 1 ? counted(models[0] ?? 0, "model") : `${models.join(" or ")} models`;
    return `${count}${profile().unique ? " · Unique" : ""}`;
  };
  return (
    <div
      {...press}
      class={[
        "fr row flex-wrap !gap-2.5 py-2 [-webkit-touch-callout:none] pointer-coarse:select-none",
        { "is-sel": taken() },
      ]}
    >
      <div class="flex min-w-0 flex-1 flex-col leading-tight max-md:basis-full">
        <span class="rt text-base">{profile().name}</span>
        <span class="tl text-[13px]">
          <span class="capitalize">{profile().slot}</span> · {line()}
        </span>
        <span class="t1 text-[13px]">
          {profile()
            .abilities.map((ability) => ability.name)
            .join(", ")}
        </span>
        <DataErrorLink faction={profile().faction} unit_name={profile().name} />
      </div>
      <span class="num text-sm max-md:mr-auto" title="Minerals per option">
        {profile()
          .composition.map((each) => each.cost_minerals)
          .join(" / ")}
      </span>
      <IconButton
        icon="info"
        label={`${profile().name} card`}
        onClick={() => props.onShow(profile())}
      />
      <Adds {...props} />
    </div>
  );
}

/** A Unique Unit is in or out; others are added once per tap, at the chosen size. */
function Adds(props: Props & { profile: UnitProfile }) {
  const taken = () => props.draft.units.filter((unit) => unit.profile === props.profile.id).length;
  const full = () => props.draft.units.length >= saved_list_units_max;
  const add = (models: number) =>
    props.onChange([...props.draft.units, { profile: props.profile.id, models, upgrades: [] }]);
  const remove = () =>
    props.onChange(props.draft.units.filter((unit) => unit.profile !== props.profile.id));
  return (
    <Show
      when={props.profile.unique}
      fallback={
        <div class="flex gap-2.5 max-md:basis-full">
          <For each={props.profile.composition}>
            {(option) => (
              <Button
                size="small"
                class="max-md:flex-1"
                disabled={full()}
                onClick={() => add(option.models)}
              >
                + {option.models}
                <span class={isPhone() ? "ml-1" : "sr-only"}>models</span>
                <span class="sr-only"> of {props.profile.name}</span>
              </Button>
            )}
          </For>
        </div>
      }
    >
      <span class="num tl text-sm">{taken()}/1</span>
      <Button
        size="small"
        disabled={taken() === 0 && full()}
        onClick={() => (taken() === 0 ? add(props.profile.composition[0]?.models ?? 1) : remove())}
      >
        {taken() === 0 ? "Add" : "Remove"}
        <span class="sr-only"> {props.profile.name}</span>
      </Button>
    </Show>
  );
}
