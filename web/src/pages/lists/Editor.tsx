import { createMemo, createSignal, untrack } from "solid-js";
import { useEngine } from "../../engine/use-engine";
import type { ArmyList } from "../../gen/api";
import type { ContentData, UnitProfile } from "../../gen/data";
import { EditorDialogs } from "./EditorDialogs";
import { Header } from "./Header";
import { knownIssues, type Status, statusLine, type Step, stepNote } from "./list-issues";
import { listCheck, listTotals } from "./list-math";
import { StepColumns } from "./StepColumns";
import { StepTabs } from "./StepTabs";
import { TotalsBar } from "./TotalsBar";
import { useDraft } from "./useDraft";
import { useSaveList } from "./useSaveList";
import { useUnsavedGuard } from "./useUnsavedGuard";

/** The draft of one list; `list` is absent for a new one. `lists` is every saved one. */
export function Editor(props: {
  list: ArmyList | undefined;
  lists: readonly ArmyList[];
  content: ContentData;
}) {
  const { engine, error: engine_error } = useEngine();
  const list = untrack(() => props.list);
  const state = useDraft(
    list,
    untrack(() => props.content),
    engine,
  );
  const draft = state.draft;
  const [step, setStep] = createSignal<Step>("pregame");
  const [shown, setShown] = createSignal<UnitProfile | null>(null);
  const guard = useUnsavedGuard(state.dirty);
  const saving = useSaveList(draft, list?.id, () => props.lists, state.markSaved);

  const totals = createMemo(() => listTotals(engine(), draft(), props.content.rules_version));
  const checked = createMemo(() => listCheck(engine(), draft(), props.content.rules_version));
  const issues = createMemo(() => knownIssues(draft(), checked(), props.content));
  const status = (): Status => {
    const failure = engine_error() ?? checked().failure;
    if (failure) return { text: failure, tone: "err" };
    // Without the engine "ready" would be a guess.
    if (!engine()) return { text: "Loading the rules", tone: "warn" };
    return statusLine(issues() ?? [], step(), totals());
  };

  return (
    <>
      <Header
        title={props.list ? "Edit list" : "New list"}
        draft={draft()}
        totals={totals()}
        onName={(name) => state.edit({ name })}
        onFaction={state.changeFaction}
        onScale={state.changeLimits}
        onCustom={(custom) => state.edit({ limits: { custom } })}
      />
      <StepTabs
        step={step()}
        note={(each) => stepNote(each, draft(), totals(), checked().check, props.content)}
        issues={engine() ? issues() : null}
        onChoose={setStep}
      />
      <StepColumns
        step={step()}
        content={props.content}
        draft={state}
        // The Faction Card opens most Army Slots: without one, slot counts would mislead.
        report={draft().faction_card ? (checked().check?.report ?? null) : null}
        lines={totals()?.units ?? null}
        onShow={setShown}
      />
      <TotalsBar totals={totals()} status={status()} busy={saving.busy()} onSave={saving.save} />
      <EditorDialogs
        shown={shown()}
        onHide={() => setShown(null)}
        draft={state}
        saving={saving}
        guard={guard}
      />
    </>
  );
}
