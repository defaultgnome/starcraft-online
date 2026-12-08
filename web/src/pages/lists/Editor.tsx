import { createMemo, createSignal, Show, untrack } from "solid-js";
import { customStart } from "../../engine/custom-start";
import { useEngine } from "../../engine/use-engine";
import type { ArmyList, Faction, ListInput } from "../../gen/api";
import type { ContentData, FactionCardId, UnitProfile } from "../../gen/data";
import { isPhone } from "../../media";
import { faction } from "../../theme";
import { Dialog } from "../../ui/Dialog";
import { Confirm } from "./Confirm";
import { FactionStep } from "./FactionStep";
import { Header } from "./Header";
import {
  listIssues,
  type Status,
  statusLine,
  type Step,
  stepNote,
  wantsCreep,
} from "./list-issues";
import { keptCards, limitsForChoice, type ScaleChoice } from "./list-limits";
import { inputOf, listCheck, listTotals } from "./list-math";
import { PreGameStep } from "./PreGameStep";
import { heldIn } from "./picked";
import { StepTabs } from "./StepTabs";
import { TacticalStep } from "./TacticalStep";
import { TotalsBar } from "./TotalsBar";
import { UnitSheet } from "./UnitSheet";
import { UnitsStep } from "./UnitsStep";
import { useSaveList } from "./useSaveList";
import { useUnsavedGuard } from "./useUnsavedGuard";
import { YourList } from "./YourList";

const no_cards = { faction_card: null, tactical_cards: [], creep_card: null };

/** The draft of one list; `list` is absent for a new one. `lists` is every saved one. */
export function Editor(props: {
  list: ArmyList | undefined;
  lists: readonly ArmyList[];
  content: ContentData;
}) {
  const initial = untrack((): ListInput => {
    if (props.list) return inputOf(props.list);
    const empty = { name: "", units: [], ...no_cards, mission_cards: [], deployment_cards: [] };
    return { ...empty, faction: faction(), limits: { scale: "standard" } };
  });
  const [draft, setDraft] = createSignal(initial);
  const [saved, setSaved] = createSignal(JSON.stringify(initial));
  const [step, setStep] = createSignal<Step>("pregame");
  const [list_shown, setListShown] = createSignal(false);
  const [shown, setShown] = createSignal<UnitProfile | null>(null);
  const [next_faction, setNextFaction] = createSignal<Faction | null>(null);
  const { engine, error: engine_error } = useEngine();
  const guard = useUnsavedGuard(() => JSON.stringify(draft()) !== saved());
  const saving = useSaveList(
    draft,
    untrack(() => props.list?.id),
    () => props.lists,
    (sent) => setSaved(JSON.stringify(sent)),
  );

  const edit = (patch: Partial<ListInput>) => setDraft((current) => ({ ...current, ...patch }));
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
  const changeFaction = (value: Faction) => {
    const { units, faction_card, tactical_cards, creep_card } = draft();
    const chosen = units.length + tactical_cards.length;
    if (chosen > 0 || faction_card || creep_card) setNextFaction(value);
    else edit({ faction: value });
  };
  const changeFactionCard = (id: FactionCardId) => {
    const creep_card = wantsCreep(id, props.content) ? draft().creep_card : null;
    edit({ faction_card: id, creep_card });
  };

  const totals = createMemo(() => listTotals(engine(), draft(), props.content.rules_version));
  const checked = createMemo(() => listCheck(engine(), draft(), props.content.rules_version));
  const issues = createMemo(() => listIssues(draft(), checked().check, totals(), props.content));
  const status = (): Status => {
    const failure = engine_error() ?? checked().failure;
    if (failure) return { text: failure, tone: "err" };
    // Without the engine "ready" would be a guess.
    if (!engine()) return { text: "Loading the rules", tone: "warn" };
    return statusLine(issues(), step(), totals());
  };

  const catalogue = () => {
    switch (step()) {
      case "pregame":
        return <PreGameStep content={props.content} draft={draft()} onChange={edit} />;
      case "faction":
        return (
          <FactionStep
            content={props.content}
            draft={draft()}
            onFactionCard={changeFactionCard}
            onChange={edit}
          />
        );
      case "tactical":
        return <TacticalStep content={props.content} draft={draft()} onChange={edit} />;
      case "units":
        return (
          <UnitsStep
            content={props.content}
            draft={draft()}
            report={checked().check?.report ?? null}
            onChange={(units) => edit({ units })}
            onShow={setShown}
          />
        );
    }
  };

  return (
    <>
      <Header
        title={props.list ? "Edit list" : "New list"}
        draft={draft()}
        totals={totals()}
        onName={(name) => edit({ name })}
        onFaction={changeFaction}
        onScale={changeLimits}
        onCustom={(custom) => edit({ limits: { custom } })}
      />
      <StepTabs
        step={step()}
        note={(each) => stepNote(each, draft(), totals(), props.content)}
        issues={engine() ? issues() : null}
        onChoose={setStep}
      />
      <Show when={isPhone()}>
        <div class="tabs">
          <PhoneTab selected={!list_shown()} onClick={() => setListShown(false)}>
            {step() === "units" ? "Units" : "Cards"}
          </PhoneTab>
          <PhoneTab selected={list_shown()} onClick={() => setListShown(true)}>
            {`Your list · ${heldIn(step(), draft(), props.content)}`}
          </PhoneTab>
        </div>
      </Show>
      <div class="grid items-start gap-6 md:grid-cols-[3fr_2fr]">
        <Show when={!isPhone() || !list_shown()}>{catalogue()}</Show>
        <Show when={!isPhone() || list_shown()}>
          <YourList
            step={step()}
            content={props.content}
            draft={draft()}
            lines={totals()?.units ?? null}
            onChange={edit}
            onShow={setShown}
          />
        </Show>
      </div>

      <TotalsBar totals={totals()} status={status()} busy={saving.busy()} onSave={saving.save} />

      <Dialog open={shown() !== null} onClose={() => setShown(null)} title={shown()?.name ?? ""}>
        <Show when={shown()}>{(profile) => <UnitSheet profile={profile()} />}</Show>
      </Dialog>
      <Dialog open={saving.asking()} onClose={saving.cancel} title="Override list">
        <Confirm
          body="Are you sure? This will override an existing list"
          action="Override"
          onCancel={saving.cancel}
          onConfirm={saving.confirm}
        />
      </Dialog>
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

/** On a phone the cards and "Your list" take turns. */
function PhoneTab(props: { selected: boolean; onClick: () => void; children: string }) {
  return (
    <button
      type="button"
      class={["tab flex-1", { "is-sel": props.selected }]}
      aria-pressed={props.selected ? "true" : "false"}
      onClick={() => props.onClick()}
    >
      <span>{props.children}</span>
    </button>
  );
}
