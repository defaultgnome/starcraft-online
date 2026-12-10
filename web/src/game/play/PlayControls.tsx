// What floats over the board: the turn pill at the bottom centre, and above it the card that
// holds the question, the selected Unit's Actions or the pick. Nothing here takes board room.
import { For, Show } from "solid-js";
import type { ContentData } from "../../gen/data";
import type { Decision, GameView } from "../../gen/engine";
import { ChipButton } from "../../ui/ChipButton";
import { unitName } from "../unit-name";
import { AbilityPicker } from "./AbilityPicker";
import { ActionBar } from "./ActionBar";
import { CoherencyWarning } from "./CoherencyWarning";
import { asksAction, asksQuestion, decisionLine, passLabel, turnLine } from "./decision";
import { DecisionPrompt } from "./DecisionPrompt";
import { PickMenu } from "./PickMenu";
import { usePlayKeys } from "./play-keys";
import type { Play } from "./play-state";
import type { Staged } from "./staged";

interface Strip {
  play: Play;
  view: GameView;
  content: ContentData;
  names: [string, string];
  /** `null`: a spectator, who gets the line and no buttons. */
  seat: number | null;
  /** The board's selected Unit. */
  selected: number | null;
}

const pass = { kind: "pass" } as const;

const sends: Record<string, string> = {
  casualties: "Remove",
  charge_move: "Charge move",
  ability_input: "Answer",
  // Only once a reaction is staged: Decline is what the Pass sends.
  reaction_window: "React",
};

export function PlayControls(props: Strip) {
  usePlayKeys(props.play);
  return (
    <Show when={props.play.decision()}>
      {(decision) => (
        // New controls per view: focus left on an old one would eat the next Enter.
        <Show when={props.view} keyed>
          {(view) => (
            <>
              <div class="pointer-events-none absolute inset-0 z-10">
                <Show when={props.play.yours() && showsCard(props, decision())}>
                  <Card {...props} view={view} decision={decision()} />
                </Show>
                <Pill {...props} view={view} decision={decision()} />
              </div>
              {/* Outside the layer above: pointer-events inherit, and the dialog needs clicks. */}
              <CoherencyWarning play={props.play} />
            </>
          )}
        </Show>
      )}
    </Show>
  );
}

function showsCard(props: Strip, decision: Decision): boolean {
  return (
    asksQuestion(decision) ||
    props.selected !== null ||
    props.play.menu() !== null ||
    props.play.ability() !== null
  );
}

/** The decisions Space cannot answer: they get a send chip beside the Pass. */
function sendLabel(decision: Decision, staged: Staged | null): string | undefined {
  if ("reaction_window" in decision && staged?.kind !== "react") return undefined;
  return Object.keys(sends).find((key) => key in decision);
}

function Pill(props: Strip & { decision: Decision }) {
  const label = () => passLabel(props.decision);
  const send = () => sendLabel(props.decision, props.play.staged());
  return (
    <div
      class={[
        "panel pointer-events-auto absolute bottom-3 left-1/2 -translate-x-1/2",
        "flex max-w-[calc(100%-1rem)] items-center gap-2 px-3 py-1.5 text-sm whitespace-nowrap",
      ]}
    >
      <Show
        when={props.play.yours()}
        fallback={
          <p role="status" class="tl min-w-0 truncate">
            {decisionLine(props.decision, props.names, props.content, props.view)}
          </p>
        }
      >
        <p role="status" class="t0 min-w-0 truncate font-semibold">
          {turnLine(props.decision, props.content, props.view)}
        </p>
        <Show when={label()}>
          {(text) => (
            <ChipButton
              pressed={props.play.armed(pass)}
              disabled={props.play.pending()}
              title={`Click again to ${text()}`}
              onClick={() => props.play.fire(pass)}
            >
              {text()}
              {props.play.ready(pass) ? "? ✓" : ""}
              <span class="kbd ml-2 !h-5 !min-w-0 !px-1.5 !text-[10px] max-md:!hidden">Space</span>
            </ChipButton>
          )}
        </Show>
        <Show when={send()}>
          {(key) => (
            <ChipButton
              pressed={props.play.confirmable()}
              disabled={!props.play.confirmable()}
              onClick={() => props.play.confirm()}
            >
              {sends[key()]} ✓
            </ChipButton>
          )}
        </Show>
        <Show when={props.play.pending()}>
          <span class="td text-xs">Sending…</span>
        </Show>
      </Show>
    </div>
  );
}

/** The question, the Unit's Actions, or the pick: whatever needs more than the board. */
function Card(props: Strip & { decision: Decision }) {
  return (
    <div
      class={[
        "panel pointer-events-auto absolute bottom-16 left-1/2 -translate-x-1/2",
        "flex max-h-[45%] max-md:max-h-[35%] w-[min(42rem,calc(100%-2rem))] flex-col",
        "gap-2 overflow-y-auto p-3",
      ]}
    >
      <Show
        when={asksQuestion(props.decision)}
        fallback={
          <Show when={asksAction(props.decision) && props.selected !== null}>
            <ActionBar
              play={props.play}
              unit={unitName(props.content, props.view, props.selected)}
            />
          </Show>
        }
      >
        <DecisionPrompt
          decision={props.decision}
          view={props.view}
          content={props.content}
          names={props.names}
          play={props.play}
        />
      </Show>
      <AbilityPicker ability={props.play.ability()} />
      <PickMenu play={props.play} />
      <div role="status" class="tl text-xs empty:hidden">
        <For each={props.play.preview().lines}>{(line) => <p>{line}</p>}</For>
      </div>
    </div>
  );
}
