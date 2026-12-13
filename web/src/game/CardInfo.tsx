// What a card's popover shows: its name and its text.
import { For } from "solid-js";
import type { ChipInfo } from "./view-model";

export function CardInfo(props: { label: string; card: ChipInfo }) {
  return (
    <>
      <h2 class="h2 mb-1 text-base">
        {props.label}: {props.card.name}
      </h2>
      <For each={props.card.lines}>
        {(line) => <p class="t1 mb-1.5 whitespace-pre-line">{line}</p>}
      </For>
    </>
  );
}
