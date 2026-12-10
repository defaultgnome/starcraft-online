// Scoring: each player's VP by round, split into the Mission and destroyed Supply.
import { Portal } from "@solidjs/web";
import { createSignal, For, Show } from "solid-js";
import type { MissionCard } from "../gen/data";
import type { GameView } from "../gen/engine";
import { Dialog } from "../ui/Dialog";
import { MenuButton } from "./GameMenu";
import { objectivesOf, tableOf, unlogged } from "./scoring";

interface ScoringProps {
  view: GameView;
  names: [string, string];
  mission: MissionCard | undefined;
}

const cell = (mission: number, supply: number) => `${mission} / ${supply}`;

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
  const rows = () => tableOf(props.view.players);
  const rest = () => unlogged(props.view.players);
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
        <caption class="tl pb-1 text-start text-xs">Mission VP / destroyed Supply VP</caption>
        <thead>
          <tr class="tl">
            <th scope="col" class="text-start">
              Round
            </th>
            <For each={props.names}>{(name) => <th scope="col">{name}</th>}</For>
          </tr>
        </thead>
        <tbody class="num">
          <For each={rows()}>
            {(row) => (
              <tr>
                <th scope="row" class="tl text-start font-normal">
                  {row.round}
                </th>
                <td>{cell(row.mission[0], row.supply[0])}</td>
                <td>{cell(row.mission[1], row.supply[1])}</td>
              </tr>
            )}
          </For>
          <Show when={rest()}>
            {(row) => (
              <tr>
                <th scope="row" class="tl text-start font-normal">
                  Earlier
                </th>
                <td>{cell(row().mission[0], row().supply[0])}</td>
                <td>{cell(row().mission[1], row().supply[1])}</td>
              </tr>
            )}
          </Show>
        </tbody>
        <tfoot class="num t0 border-e1 border-t font-semibold">
          <tr>
            <th scope="row" class="text-start">
              Total
            </th>
            <For each={[0, 1] as const}>
              {(seat) => <td>{props.view.players[seat]?.victory_points ?? "—"} VP</td>}
            </For>
          </tr>
        </tfoot>
      </table>
      <ObjectiveTable {...props} />
    </div>
  );
}

/** An entry of the game menu that opens the scoring. */
export function ScoringButton(props: ScoringProps) {
  const [open, setOpen] = createSignal(false);
  return (
    <>
      <MenuButton label="Scoring" onClick={() => setOpen(true)} />
      <Portal>
        <Dialog open={open()} onClose={() => setOpen(false)} title="Scoring">
          <ScoringTable {...props} />
        </Dialog>
      </Portal>
    </>
  );
}
