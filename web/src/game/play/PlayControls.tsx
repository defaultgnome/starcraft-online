// What floats over the board: the turn pill at the top centre, and at the bottom the card that
// holds the question or a pick that has no Unit. Nothing here takes board room.
import { For, Show } from "solid-js";
import type { ContentData } from "../../gen/data";
import type { Decision, GameView } from "../../gen/engine";
import { Button } from "../../ui/Button";
import { ChipButton } from "../../ui/ChipButton";
import { AbilityPicker } from "./AbilityPicker";
import { CoherencyWarning } from "./CoherencyWarning";
import {
  asksAction,
  asksBesideColumns,
  asksQuestion,
  decisionLine,
  passLabel,
  turnLine,
} from "./decision";
import { ColumnChoices } from "./ColumnChoices";
import { DecisionPrompt } from "./DecisionPrompt";
import { FormationControls } from "./FormationControls";
import { cardQuiet, PickMenu, quiet_class } from "./PickMenu";
import { usePlayKeys } from "./play-keys";
import type { Play } from "./play-state";
import { wide_step } from "./turn";

interface Strip {
  play: Play;
  view: GameView;
  content: ContentData;
  names: [string, string];
  /** The viewer's seat, as for the game screen: it says which column is whose. */
  you?: number | null;
  /** The Unit whose action ring is up: it has End activation. */
  selected: number | null;
}

const pass = { kind: "pass" } as const;

const sends: Record<string, string> = {
  charge_move: "Charge move",
  ability_input: "Answer",
  displacement: "Set",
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
              <div class="@container pointer-events-none absolute inset-0 z-10">
                <Show when={props.play.yours() && showsCard(props, decision())}>
                  <Card {...props} view={view} decision={decision()} />
                </Show>
                <Show when={props.play.yours() && asksBesideColumns(decision())}>
                  <ColumnChoices {...props} view={view} decision={decision()} />
                </Show>
                {/* A Reaction Window is answered in the card alone. */}
                <Show when={!(props.play.yours() && "reaction_window" in decision())}>
                  <Pill {...props} view={view} decision={decision()} />
                </Show>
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

/** The Unit's Actions and picks are the ring's; the card keeps the questions. */
function showsCard(props: Strip, decision: Decision): boolean {
  if (asksAction(decision)) return false;
  return (
    asksQuestion(decision) ||
    props.play.menu() !== null ||
    props.play.ability() !== null ||
    props.play.formationShown()
  );
}

/** The decisions Space cannot answer: they get a send chip beside the Pass. */
function sendLabel(decision: Decision): string | undefined {
  return Object.keys(sends).find((key) => key in decision);
}

function Pill(props: Strip & { decision: Decision }) {
  return (
    <div
      class={[
        // Level with the tools, short of them on both sides; only a board too narrow for that
        // puts it under them. Below 60rem it is compact: the line over its buttons.
        "panel pointer-events-auto absolute top-4 left-1/2 -translate-x-1/2 @max-[44rem]:top-18",
        "flex w-max max-w-[calc(100%-32rem)] flex-wrap items-center justify-center gap-x-2",
        "gap-y-1 px-3 py-1.5 text-sm whitespace-nowrap @max-[44rem]:max-w-[calc(100%-1rem)]",
        "@max-[60rem]:px-2 @max-[60rem]:text-xs",
      ]}
    >
      <Show
        when={props.play.yours()}
        fallback={
          <p role="status" class="tl line-clamp-2 min-w-0 text-center whitespace-normal">
            {decisionLine(props.decision, props.names, props.content, props.view)}
          </p>
        }
      >
        <p
          role="status"
          class="t0 line-clamp-2 min-w-0 text-center font-semibold whitespace-normal"
          title={turnLine(props.decision, props.content, props.view)}
        >
          {turnLine(props.decision, props.content, props.view)}
        </p>
        <Answers {...props} />
      </Show>
    </div>
  );
}

/** The pill's buttons, kept on one row so that the pill never takes more than two. */
function Answers(props: Strip & { decision: Decision }) {
  // With a Unit selected and no Action armed, End activation is its ring's; else it is this chip.
  const inRing = () =>
    "unit_turn" in props.decision && props.selected !== null && props.play.action() === null;
  const label = () => (inRing() ? null : passLabel(props.decision));
  const send = () => sendLabel(props.decision);
  return (
    <div
      class={[
        "flex items-center gap-2 empty:hidden @max-[60rem]:gap-1",
        "@max-[60rem]:[&_.btn]:!px-2.5 @max-[60rem]:[&_.chip]:!px-2",
        "@max-[60rem]:[&_.chip]:!text-xs @max-[60rem]:[&_fieldset]:gap-1",
      ]}
    >
      <TurnButtons play={props.play} />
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
            <span
              class={[
                "kbd ml-2 !h-5 !min-w-0 !px-1.5 !text-[10px]",
                "max-md:!hidden @max-[60rem]:!hidden",
              ]}
            >
              Space
            </span>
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
        <span class="td text-xs @max-[60rem]:sr-only">Sending…</span>
      </Show>
    </div>
  );
}

/**
 * The question, or the pick: whatever needs more than the board. A Choice or a draft pick sits
 * in the middle of the play area; the rest keeps to the bottom, clear of the board it uses.
 */
function Card(props: Strip & { decision: Decision }) {
  const centred = () => "choice" in props.decision || "draft_pick" in props.decision;
  return (
    <div
      class={[
        "panel pointer-events-auto absolute left-1/2 -translate-x-1/2 flex flex-col",
        "gap-2 overflow-y-auto",
        // Beside the columns from `md` up; the card asks only where there are none.
        { "md:hidden": asksBesideColumns(props.decision) },
        centred()
          ? [
              "top-1/2 -translate-y-1/2 max-h-[calc(100%-8rem)] p-5",
              "w-max max-w-[min(52rem,calc(100%-2rem))]",
            ].join(" ")
          : "bottom-3 max-h-[45%] max-md:max-h-[35%] w-[min(42rem,calc(100%-2rem))] p-3",
        // Casualties and a quiet pick are chosen on the board; the chips are for the keyboard.
        ("casualties" in props.decision || cardQuiet(props.play)) && quiet_class,
      ]}
    >
      <Show when={asksQuestion(props.decision)}>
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
      <Show when={"reaction_window" in props.decision && props.play.pending()}>
        <p class="td text-center text-xs">Sending…</p>
      </Show>
      <FormationControls play={props.play} />
      <div role="status" class="tl text-xs empty:hidden">
        <For each={props.play.readout() === null ? props.play.preview().lines : []}>
          {(line) => <p>{line}</p>}
        </For>
      </div>
    </div>
  );
}

/** Turn left and right (R-192): shown while what is staged looks different turned. */
function TurnButtons(props: { play: Play }) {
  const turn = (label: string, glyph: string, key: string, code: string, step: number) => (
    <Button
      size="small"
      color="secondary"
      disabled={props.play.pending()}
      aria-label={label}
      aria-keyshortcuts={code}
      title={`${label} 45° (key ${key} turns 5.6°; Shift+${key} turns 45°)`}
      onClick={(event) => {
        props.play.turn(step);
        // After a pointer click the button must not keep focus: Enter then confirms instead of
        // turning again. A key press (detail 0) keeps it, so the keyboard user keeps their place.
        if (event.detail > 0 && event.currentTarget instanceof HTMLElement) {
          event.currentTarget.blur();
        }
      }}
    >
      <span aria-hidden="true">{glyph}</span>
    </Button>
  );
  return (
    <Show when={props.play.turnable()}>
      <fieldset class="flex gap-2">
        <legend class="sr-only">Turn</legend>
        {turn("Turn left", "↺", ",", "Comma", -wide_step)}
        {turn("Turn right", "↻", ".", "Period", wide_step)}
      </fieldset>
    </Show>
  );
}
