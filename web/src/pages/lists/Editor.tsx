import { useNavigate } from "@solidjs/router";
import { createMemo, createSignal, flush, onSettled, Show, untrack } from "solid-js";
import { useCreateList, useUpdateList, useValidateList } from "../../data/mutations";
import type { ArmyList, Faction, ListInput, ListValidation } from "../../gen/api";
import type { ContentData, UnitProfile } from "../../gen/data";
import { customStart } from "../../engine/custom-start";
import { useEngine, useEngineError } from "../../engine/use-engine";
import { paths } from "../../router";
import { faction } from "../../theme";
import { Button } from "../../ui/Button";
import { ChipGroup } from "../../ui/ChipGroup";
import { Dialog } from "../../ui/Dialog";
import { Panel } from "../../ui/Panel";
import { TextField } from "../../ui/TextField";
import { FACTIONS, FACTION_NAMES } from "../../ui/values";
import { NumberField } from "../play/NumberField";
import { gas_range, minerals_range } from "../play/table-view";
import { Cards } from "./Cards";
import { listAdvice, listProblem, listTotals, option } from "./list-math";
import {
  keptCards,
  limitsForChoice,
  type ScaleChoice,
  scale_choice_names,
  scaleChoice,
} from "./list-limits";
import { UnitCards } from "./UnitCards";
import { Units } from "./Units";
import { useUnsavedGuard } from "./useUnsavedGuard";

// The query client already toasts a failed write.
const reported = () => {};

const no_cards = { faction_card: null, tactical_cards: [], creep_card: null };

const scale_options = (Object.keys(scale_choice_names) as ScaleChoice[]).map((value) => ({
  value,
  label: scale_choice_names[value],
}));

/** The draft of one list; `list` is absent for a new one. */
export function Editor(props: { list: ArmyList | undefined; content: ContentData }) {
  const initial = untrack((): ListInput => {
    const list = props.list;
    if (!list) {
      const empty = { name: "", units: [], ...no_cards, mission_cards: [], deployment_cards: [] };
      return { ...empty, faction: faction(), limits: { scale: "standard" } };
    }
    const { id: _id, minerals: _m, playable: _p, updated_at_s: _u, ...input } = list;
    return input;
  });
  const [draft, setDraft] = createSignal(initial);
  const [saved, setSaved] = createSignal(JSON.stringify(initial));
  const [id, setId] = createSignal(untrack(() => props.list?.id));
  const [validation, setValidation] = createSignal<ListValidation | null>(null);
  const [next_faction, setNextFaction] = createSignal<Faction | null>(null);
  const engine = useEngine();
  const engine_error = useEngineError();
  const navigate = useNavigate();
  const create = useCreateList();
  const update = useUpdateList();
  const validate = useValidateList();
  // The first save moves "new" to its own id: that is not leaving, even with later edits.
  const guard = useUnsavedGuard((to) => {
    const list_id = id();
    if (list_id !== undefined && to === paths.lists(String(list_id))()) return false;
    return JSON.stringify(draft()) !== saved();
  });
  // A save can land after the player discarded and left.
  let mounted = true;
  onSettled(() => () => {
    mounted = false;
  });

  const edit = (patch: Partial<ListInput>) => {
    setDraft((current) => ({ ...current, ...patch }));
    setValidation(null);
  };
  // Cards of another scale are taken out; under Custom limits every card stays.
  const changeLimits = (choice: ScaleChoice) => {
    const limits = limitsForChoice(choice, draft().limits, customStart(draft().limits, engine()));
    const { mission_cards, deployment_cards } = draft();
    edit({
      limits,
      mission_cards: keptCards(mission_cards, props.content.mission_cards, limits),
      deployment_cards: keptCards(deployment_cards, props.content.deployment_cards, limits),
    });
  };
  const custom = () => {
    const limits = draft().limits;
    return "custom" in limits ? limits.custom : null;
  };
  const changeFaction = (value: Faction) => {
    const { units, faction_card, tactical_cards, creep_card } = draft();
    const chosen = units.length + tactical_cards.length;
    if (chosen > 0 || faction_card || creep_card) setNextFaction(value);
    else edit({ faction: value });
  };
  const add = (profile: UnitProfile) => {
    const unit = { profile: profile.id, models: option(profile, 0).models, upgrades: [] };
    edit({ units: [...draft().units, unit] });
  };

  const afterSave = (list: ArmyList, sent: ListInput) => {
    if (!mounted) return;
    const was_new = id() === undefined;
    setId(list.id);
    setSaved(JSON.stringify(sent));
    flush(); // the leave guard must see the draft as saved before we navigate
    if (was_new) navigate(paths.lists(String(list.id))(), { replace: true });
    validate.mutate(list.id).then((result) => {
      // An answer about an older draft says nothing about this one.
      if (JSON.stringify(draft()) === JSON.stringify(sent)) setValidation(result);
    }, reported);
  };
  const save = () => {
    const input = draft();
    const list_id = id();
    const write =
      list_id === undefined ? create.mutate(input) : update.mutate({ id: list_id, input });
    write.then((list) => afterSave(list, input), reported);
  };

  const totals = createMemo(() => listTotals(engine(), draft(), props.content.rules_version));
  const advice = createMemo(() => listAdvice(engine(), draft(), props.content.rules_version));
  const problem = () => listProblem(draft().name, draft().units);
  const busy = () => create.isPending || update.isPending;

  return (
    <>
      <Panel
        head={
          <>
            <h1 class="h2 text-lg">{id() === undefined ? "New list" : "Edit list"}</h1>
            <Button size="small" href={paths.lists()}>
              All lists
            </Button>
          </>
        }
      >
        <div class="flex flex-col gap-5 p-4 md:flex-row md:flex-wrap md:items-end md:px-6.5">
          <div class="md:w-80">
            <TextField label="Name" value={draft().name} onInput={(name) => edit({ name })} />
          </div>
          <ChipGroup
            label="Faction"
            options={FACTIONS.map((value) => ({ value, label: FACTION_NAMES[value] }))}
            value={draft().faction}
            onChange={changeFaction}
          />
          <ChipGroup
            label="Scale"
            options={scale_options}
            value={scaleChoice(draft().limits)}
            onChange={changeLimits}
          />
          <Show when={custom()}>
            {(limits) => (
              <>
                <div class="md:w-36">
                  <NumberField
                    label="Minerals"
                    value={limits().minerals_max}
                    range={minerals_range}
                    disabled={false}
                    onCommit={(minerals_max) =>
                      edit({ limits: { custom: { ...limits(), minerals_max } } })
                    }
                  />
                </div>
                <div class="md:w-36">
                  <NumberField
                    label="Vespene Gas"
                    value={limits().gas_max}
                    range={gas_range}
                    disabled={false}
                    onCommit={(gas_max) => edit({ limits: { custom: { ...limits(), gas_max } } })}
                  />
                </div>
              </>
            )}
          </Show>
        </div>
      </Panel>

      <div class="grid items-start gap-6 md:grid-cols-2">
        <UnitCards
          profiles={props.content.units.filter((profile) => profile.faction === draft().faction)}
          factionCards={props.content.faction_cards}
          full={draft().units.length}
          onAdd={add}
        />
        <Units
          units={draft().units}
          lines={totals()?.units ?? null}
          profiles={props.content.units}
          onChange={(units) => edit({ units })}
        />
      </div>

      <Cards content={props.content} draft={draft()} onChange={edit} />

      <Panel label="Totals" class="bg-bg1 sticky bottom-[78px] z-[4] md:bottom-4">
        <div class="flex flex-wrap items-center gap-x-6 gap-y-2 px-4 max-md:gap-x-4 py-3 md:px-6.5">
          <span class="num text-lg max-md:text-base">
            {spent(totals()?.minerals_spent, totals()?.minerals_max)} minerals
          </span>
          <span class="num text-lg max-md:text-base">
            {spent(totals()?.gas_spent, totals()?.gas_max)} gas
          </span>
          <span class="num text-lg max-md:text-base">{totals()?.supply ?? "—"} Supply</span>
          <Status validation={validation()} problem={problem() ?? engine_error() ?? advice()} />
          <Button
            variant="cta"
            color="secondary"
            class="ml-auto max-md:w-full"
            disabled={problem() !== null || busy()}
            onClick={save}
          >
            {busy() ? "Saving" : "Save list"}
          </Button>
        </div>
      </Panel>

      <Dialog
        open={next_faction() !== null}
        onClose={() => setNextFaction(null)}
        title="Change faction"
      >
        <Confirm
          body="Changing faction removes every Unit and card from this list."
          action="Remove all"
          onCancel={() => setNextFaction(null)}
          onConfirm={() => {
            const value = next_faction();
            if (value) edit({ faction: value, units: [], ...no_cards });
            setNextFaction(null);
          }}
        />
      </Dialog>
      <Dialog open={guard.asking()} onClose={guard.stay} title="Unsaved changes">
        <Confirm
          body="Leave without saving? Your changes will be lost."
          action="Discard"
          onCancel={guard.stay}
          onConfirm={guard.leave}
        />
      </Dialog>
    </>
  );
}

/** "1,760 / 2,000", or a dash while the engine has not answered. */
function spent(value: number | undefined, max: number | undefined): string {
  if (value === undefined || max === undefined) return "—";
  return `${value.toLocaleString("en-US")} / ${max.toLocaleString("en-US")}`;
}

function Status(props: { validation: ListValidation | null; problem: string | null }) {
  return (
    <span class="text-sm" role="status">
      <Show when={props.validation} fallback={<span class="tl">{props.problem}</span>}>
        {(result) => (
          <span class={result().legal ? "st-ok" : "st-eq"}>
            {result().legal ? "Saved · legal list" : result().problems.join(" ")}
          </span>
        )}
      </Show>
    </span>
  );
}

function Confirm(props: {
  body: string;
  action: string;
  onCancel: () => void;
  onConfirm: () => void;
}) {
  return (
    <>
      <p class="t1 mb-6">{props.body}</p>
      <div class="flex justify-end gap-3">
        <Button size="small" onClick={() => props.onCancel()}>
          Cancel
        </Button>
        <Button color="danger" size="small" onClick={() => props.onConfirm()}>
          {props.action}
        </Button>
      </div>
    </>
  );
}
