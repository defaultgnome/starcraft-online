// Scoring: each player's VP by Round, split into destroyed Supply and objectives.
import { Portal } from "@solidjs/web";
import { createSignal, For, Show } from "solid-js";
import type { MissionCard } from "../gen/data";
import type { GameView } from "../gen/engine";
import { Dialog } from "../ui/Dialog";
import { MenuButton } from "./GameMenu";
import { blocksOf, objectivesOf, type ScoreBlock } from "./scoring";

interface ScoringProps {
  view: GameView;
  names: [string, string];
  mission: MissionCard | undefined;
}

function ObjectiveTable(props: ScoringProps) {
  const objectives = () => objectivesOf(props.view.players);
  return (
    <Show when={objectives().length > 0}>
      <table class="w-full text-center">
        <caption class="tl pb-1 text-start text-xs">Mission VP by objective</caption>
        <thead>
          <tr class="tl">
            <th scope="col" class="text-start">
              Objective
            </th>
            <For each={props.names}>{(name) => <th scope="col">{name}</th>}</For>
          </tr>
        </thead>
        <tbody class="num">
          <For each={objectives()}>
            {(objective) => (
              <tr>
                <th scope="row" class="tl text-start font-normal">
                  {objective.marker === null ? "Other" : `Marker ${objective.marker + 1}`}
                </th>
                <td>{objective.points[0]}</td>
                <td>{objective.points[1]}</td>
              </tr>
            )}
          </For>
        </tbody>
      </table>
    </Show>
  );
}

export function ScoringTable(props: ScoringProps) {
  const blocks = () => blocksOf(props.view.players, props.view.round);
  return (
    <div class="flex flex-col gap-3 text-sm">
      <Show when={props.mission}>
        {(mission) => (
          <p class="tl">
            <span class="t0 font-semibold">{mission().name}</span>: {mission().scoring_text}
          </p>
        )}
      </Show>
      <table class="w-full text-center">
        <caption class="sr-only">Victory Points by Round</caption>
        <thead>
          <tr class="tl">
            <th scope="col">Round</th>
            <th scope="col" class="pl-3 text-start">
              Victory Point
            </th>
            <For each={props.names}>{(name) => <th scope="col">{name}</th>}</For>
          </tr>
        </thead>
        <For each={blocks()} keyed={false}>
          {(block) => <RoundBlock block={block()} />}
        </For>
        <tfoot class="num t0 border-e1 border-t font-semibold">
          <tr>
            <th scope="row" colspan="2" class="text-start">
              Total
            </th>
            <For each={[0, 1] as const}>
              {(seat) => <td>{props.view.players[seat]?.victory_points ?? "—"}</td>}
            </For>
          </tr>
        </tfoot>
      </table>
      <ObjectiveTable {...props} />
    </div>
  );
}

/** A Round's two rows, its number spanning both. */
function RoundBlock(props: { block: ScoreBlock }) {
  return (
    <tbody class="num border-e1 border-t">
      <tr>
        <th scope="rowgroup" rowspan="2" class="tl font-normal">
          {props.block.round}
        </th>
        <th scope="row" class="tl pl-3 text-start font-normal">
          Supply Destroyed
        </th>
        <td>{props.block.supply[0]}</td>
        <td>{props.block.supply[1]}</td>
      </tr>
      <tr>
        <th scope="row" class="tl pl-3 text-start font-normal">
          Objective Points
        </th>
        <td>{props.block.objective[0]}</td>
        <td>{props.block.objective[1]}</td>
      </tr>
    </tbody>
  );
}

/** The scoring table as a popup. */
export function ScoringDialog(props: ScoringProps & { open: boolean; onClose(): void }) {
  return (
    <Dialog open={props.open} onClose={props.onClose} title="Scoring">
      <ScoringTable {...props} />
    </Dialog>
  );
}

/** An entry of the game menu that opens the scoring. */
export function ScoringButton(props: ScoringProps) {
  const [open, setOpen] = createSignal(false);
  return (
    <>
      <MenuButton label="Scoring" onClick={() => setOpen(true)} />
      <Portal>
        <ScoringDialog {...props} open={open()} onClose={() => setOpen(false)} />
      </Portal>
    </>
  );
}
