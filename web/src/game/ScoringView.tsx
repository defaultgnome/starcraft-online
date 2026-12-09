// Scoring: each player's VP by round, split into the Mission and destroyed Supply.
import { createSignal, For, Show } from "solid-js";
import type { MissionCard } from "../gen/data";
import type { GameView } from "../gen/engine";
import { Button } from "../ui/Button";
import { Dialog } from "../ui/Dialog";
import { type Ledger, tableOf, unseenOf } from "./scoring";

interface ScoringProps {
  view: GameView;
  ledger: Ledger;
  names: [string, string];
  mission: MissionCard | undefined;
}

const cell = (mission: number, supply: number) => `${mission} / ${supply}`;

export function ScoringTable(props: ScoringProps) {
  const rows = () => tableOf(props.ledger);
  const unseen = () => unseenOf(props.ledger, props.view.players);
  const hasUnseen = () => [...unseen().mission, ...unseen().supply].some((points) => points !== 0);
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
          <Show when={hasUnseen()}>
            <tr>
              <th scope="row" class="tl text-start font-normal">
                Earlier
              </th>
              <td>{cell(unseen().mission[0], unseen().supply[0])}</td>
              <td>{cell(unseen().mission[1], unseen().supply[1])}</td>
            </tr>
          </Show>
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
      <Show when={hasUnseen()}>
        <p class="td text-xs">
          Earlier: scored before this page was opened, so not split by round.
        </p>
      </Show>
    </div>
  );
}

/** A button for the match bar that opens the scoring. */
export function ScoringButton(props: ScoringProps) {
  const [open, setOpen] = createSignal(false);
  return (
    <>
      <Button size="small" color="secondary" onClick={() => setOpen(true)}>
        Scoring
      </Button>
      <Dialog open={open()} onClose={() => setOpen(false)} title="Scoring">
        <ScoringTable {...props} />
      </Dialog>
    </>
  );
}
