// The strip under the board: the decision on top, and for a player Confirm, Cancel and Pass.
import { For, Show } from "solid-js";
import type { ContentData } from "../../gen/data";
import type { Decision, GameView } from "../../gen/engine";
import { Button } from "../../ui/Button";
import { AbilityPicker } from "./AbilityPicker";
import { ActionBar } from "./ActionBar";
import { CoherencyWarning } from "./CoherencyWarning";
import { asksAction, decisionLine, passLabel } from "./decision";
import { DecisionPrompt } from "./DecisionPrompt";
import { PickMenu } from "./PickMenu";
import { usePlayKeys } from "./play-keys";
import type { Play } from "./play-state";
import { unitName } from "./prompt";

interface Strip {
  play: Play;
  view: GameView;
  content: ContentData;
  names: [string, string];
  /** `null`: a spectator, who gets the line and no buttons. */
  seat: number | null;
  /** The board's selected Unit. */
  selected: number | null;
  /** What happened last. */
  news?: string | null;
}

export function PlayControls(props: Strip) {
  usePlayKeys(props.play);
  return (
    <Show when={props.play.decision()}>
      {(decision) => (
        <div class="panel flex flex-none flex-wrap items-center justify-between gap-3 px-3 py-2">
          <div class="flex min-w-0 flex-1 basis-64 flex-col gap-1">
            <Show
              when={props.play.yours()}
              fallback={
                <p role="status" class="tl text-sm">
                  {decisionLine(decision(), props.names, props.content, props.view)}
                </p>
              }
            >
              <Asked {...props} decision={decision()} />
              <AbilityPicker ability={props.play.ability()} />
              <PickMenu menu={props.play.menu()} />
            </Show>
            <p role="status" class="td text-xs empty:hidden">
              {props.news}
            </p>
            <div role="status" class="tl text-xs empty:hidden">
              <For each={props.play.preview().lines}>{(line) => <p>{line}</p>}</For>
            </div>
          </div>
          <Show when={props.seat !== null}>
            <Buttons play={props.play} pass={passLabel(decision())} />
          </Show>
          <CoherencyWarning play={props.play} />
        </div>
      )}
    </Show>
  );
}

/** What is asked of you: a question, a Unit's Action, or something done on the board. */
function Asked(props: Strip & { decision: Decision }) {
  return (
    <Show
      when={asks(props.decision)}
      fallback={
        <Show
          when={asksAction(props.decision)}
          fallback={<p class="t0 text-sm font-semibold">{turnLine(props.decision)}</p>}
        >
          <ActionBar
            play={props.play}
            unit={unitName(props.content, props.view, props.selected)}
            selected={props.selected !== null}
            hint={turnLine(props.decision)}
          />
        </Show>
      }
    >
      {/* New buttons per view: focus left on an old one would eat the next Enter. */}
      <Show when={props.view} keyed>
        {(view) => (
          <DecisionPrompt
            decision={props.decision}
            view={view}
            content={props.content}
            names={props.names}
            staged={props.play.staged()}
            onStage={props.play.stage}
          />
        )}
      </Show>
    </Show>
  );
}

function Buttons(props: { play: Play; pass: string | null }) {
  const key = (label: string) => (
    <span class="kbd ml-2 !h-5 !min-w-0 !px-1.5 !text-[10px] max-md:!hidden">{label}</span>
  );
  return (
    <div class="flex flex-none flex-wrap gap-2 max-md:w-full max-md:justify-end">
      <Button
        size="small"
        variant="cta"
        disabled={!props.play.confirmable()}
        title={
          props.play.confirmable() || props.play.pending() ? undefined : "Nothing to confirm yet"
        }
        onClick={() => props.play.confirm()}
      >
        {props.play.pending() ? "Sending…" : "Confirm"}
        {key("Enter")}
      </Button>
      <Button
        size="small"
        color="secondary"
        disabled={!props.play.cancellable() || props.play.pending()}
        title={props.play.cancellable() ? undefined : "Nothing to cancel"}
        onClick={() => props.play.cancel()}
      >
        Cancel
        {key("Esc")}
      </Button>
      <Button
        size="small"
        color="secondary"
        disabled={props.pass === null || !props.play.yours() || props.play.pending()}
        title={props.pass === null || !props.play.yours() ? "You cannot pass now" : undefined}
        onClick={() => props.play.pass()}
      >
        {props.pass ?? "Pass"}
        {key("Space")}
      </Button>
    </div>
  );
}

/** Whether the strip asks a question, rather than waiting for something done on the board. */
function asks(decision: Decision): boolean {
  return "choice" in decision || "draft_pick" in decision || "reaction_window" in decision;
}

function turnLine(decision: Decision): string {
  if ("activation" in decision) return "Your turn to activate. You can Pass.";
  if ("unit_turn" in decision) return "You can end the Activation.";
  if ("ability_input" in decision) return "An ability asks for input. Confirm it, or Decline.";
  if ("charge_move" in decision) return "Drag your Leading Model, or tap where it goes.";
  if ("displacement" in decision) {
    return "Tap where the pushed-aside token or Unit goes: touching your Leading Model.";
  }
  return "Remove casualties.";
}
