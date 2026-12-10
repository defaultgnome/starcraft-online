import { Show } from "solid-js";
import { list_name_bytes_max } from "../../gen/limits";
import type { CustomLimits, ListInput } from "../../gen/api";
import type { Faction } from "../../gen/data";
import type { Totals } from "../../gen/engine";
import { paths } from "../../router";
import { Button } from "../../ui/Button";
import { ChipGroup } from "../../ui/ChipGroup";
import { Panel } from "../../ui/Panel";
import { TextField } from "../../ui/TextField";
import { FACTION_NAMES, FACTIONS } from "../../ui/values";
import { NumberField } from "../play/NumberField";
import { gas_range, minerals_range } from "../play/table-view";
import { type ScaleChoice, scale_choice_names, scaleChoice, withMinerals } from "./list-limits";

const scale_options = (Object.keys(scale_choice_names) as ScaleChoice[]).map((value) => ({
  value,
  label: scale_choice_names[value],
}));

/** The list's name, faction and limits. */
export function Header(props: {
  title: string;
  draft: ListInput;
  totals: Totals | null;
  onName: (name: string) => void;
  onFaction: (faction: Faction) => void;
  onScale: (choice: ScaleChoice) => void;
  onCustom: (limits: CustomLimits) => void;
}) {
  const allowed = () => {
    const totals = props.totals;
    if (!totals) return "—";
    const minerals = totals.minerals_max.toLocaleString("en-US");
    return `${minerals} minerals · ${totals.gas_max.toLocaleString("en-US")} gas`;
  };
  return (
    <Panel>
      <div class="flex flex-col gap-4 p-4 md:flex-row md:flex-wrap md:items-end md:px-6.5">
        <div class="flex flex-col">
          <span class="cap tl">Army builder</span>
          <h1 class="h2 text-2xl">{props.title}</h1>
          <Button size="small" class="mt-2 self-start" href={paths.lists()}>
            All lists
          </Button>
        </div>
        <div class="md:min-w-64 md:flex-1">
          <TextField
            label="Name"
            placeholder="Untitled"
            autocomplete="off"
            maxlength={list_name_bytes_max}
            value={props.draft.name}
            onInput={props.onName}
          />
        </div>
        <ChipGroup
          label="Faction"
          options={FACTIONS.map((value) => ({ value, label: FACTION_NAMES[value] }))}
          value={props.draft.faction}
          onChange={props.onFaction}
        />
        <div class="flex flex-col">
          <span class="tl self-end text-xs">{allowed()}</span>
          <ChipGroup
            label="Scale"
            options={scale_options}
            value={scaleChoice(props.draft.limits)}
            onChange={props.onScale}
          />
        </div>
        <CustomFields limits={props.draft.limits} onCustom={props.onCustom} />
      </div>
    </Panel>
  );
}

function CustomFields(props: {
  limits: ListInput["limits"];
  onCustom: (limits: CustomLimits) => void;
}) {
  const custom = () => ("custom" in props.limits ? props.limits.custom : null);
  return (
    <Show when={custom()}>
      {(limits) => (
        <>
          <div class="md:w-36">
            <NumberField
              label="Minerals"
              value={limits().minerals_max}
              range={minerals_range}
              disabled={false}
              onCommit={(minerals) => props.onCustom(withMinerals(limits(), minerals))}
            />
          </div>
          <div class="md:w-36">
            <NumberField
              label="Gas"
              value={limits().gas_max}
              range={gas_range}
              disabled={false}
              onCommit={(gas_max) => props.onCustom({ ...limits(), gas_max })}
            />
          </div>
        </>
      )}
    </Show>
  );
}
