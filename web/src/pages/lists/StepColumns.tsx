import { createSignal, Show } from "solid-js";
import type { ContentData, UnitProfile } from "../../gen/data";
import type { ListReport, ListUnitLine } from "../../gen/engine";
import { isPhone } from "../../media";
import { FactionStep } from "./FactionStep";
import type { Step } from "./list-issues";
import { PreGameStep } from "./PreGameStep";
import { heldIn } from "./picked";
import { TacticalStep } from "./TacticalStep";
import { UnitsStep } from "./UnitsStep";
import type { Draft } from "./useDraft";
import { YourList } from "./YourList";

interface Props {
  step: Step;
  content: ContentData;
  draft: Draft;
  report: ListReport | null;
  lines: readonly ListUnitLine[] | null;
  onShow: (profile: UnitProfile) => void;
}

/** The step's cards beside "Your list". On a phone the two take turns. */
export function StepColumns(props: Props) {
  const [list_shown, setListShown] = createSignal(false);
  return (
    <>
      <Show when={isPhone()}>
        <div class="tabs">
          <PhoneTab selected={!list_shown()} onClick={() => setListShown(false)}>
            {props.step === "units" ? "Units" : "Cards"}
          </PhoneTab>
          <PhoneTab selected={list_shown()} onClick={() => setListShown(true)}>
            {`Your list · ${heldIn(props.step, props.draft.draft(), props.content)}`}
          </PhoneTab>
        </div>
      </Show>
      <div class="grid items-start gap-6 md:grid-cols-[3fr_2fr]">
        <Show when={!isPhone() || !list_shown()}>
          <Catalogue {...props} />
        </Show>
        <Show when={!isPhone() || list_shown()}>
          <YourList
            step={props.step}
            content={props.content}
            draft={props.draft.draft()}
            lines={props.lines}
            report={props.report}
            onChange={props.draft.edit}
            onShow={props.onShow}
          />
        </Show>
      </div>
    </>
  );
}

function Catalogue(props: Props) {
  const catalogue = () => {
    const { draft, edit, changeFactionCard } = props.draft;
    switch (props.step) {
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
            report={props.report}
            onChange={(units) => edit({ units })}
            onShow={props.onShow}
          />
        );
    }
  };
  return <>{catalogue()}</>;
}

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
