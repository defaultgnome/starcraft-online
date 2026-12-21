import { createSignal, Show } from "solid-js";
import { useSession } from "../../data/session";
import { online_count } from "../../data/lobby-channel";
import { Button } from "../../ui/Button";
import { ChipGroup } from "../../ui/ChipGroup";
import { Panel } from "../../ui/Panel";
import { formatMinerals } from "../../ui/values";
import { ListPicker } from "./ListPicker";
import { PlayTabs } from "./PlayTabs";
import { useSelectedList } from "./selected-list";

/** Matchmaking and bots are not built: the choices show, the two buttons are off. */
export function FindMatch() {
  const picked = useSelectedList();
  const [picking, setPicking] = createSignal(false);
  const cost = () => {
    const list = picked.selected();
    return list ? formatMinerals(list.minerals) : "";
  };
  const choice = () => ({
    name: picked.selected()?.name ?? "No list",
    cost: cost(),
    onChange: () => setPicking(true),
  });
  return (
    <Panel
      label="Find a match"
      head={
        <>
          <PlayTabs />
          <ListInHead {...choice()} />
        </>
      }
    >
      <div class="flex flex-col gap-3.5 px-3.5 pt-4 pb-5 md:gap-4 md:px-[26px] md:pt-6 md:pb-9">
        <ListRow {...choice()} />
        <MatchOptions />
        <MatchActions />
      </div>
      <ListPicker open={picking()} onClose={() => setPicking(false)} picked={picked} />
    </Panel>
  );
}

interface ListChoice {
  name: string;
  cost: string;
  onChange: () => void;
}

/** Desktop. */
function ListInHead(props: ListChoice) {
  return (
    <div class="flex items-center gap-3 text-[15px] max-md:hidden">
      <span class="cap td">List</span>
      <span class="t0 font-bold">{props.name}</span>
      <span class="tl">{props.cost}</span>
      <button
        type="button"
        class="lk x border-0 bg-transparent p-0 text-xs font-bold"
        onClick={() => props.onChange()}
      >
        Change ›
      </button>
    </div>
  );
}

/** Phone. */
function ListRow(props: ListChoice) {
  return (
    <div class="fr row !gap-2.5 !pr-1.5 py-1 md:!hidden">
      <span class="cap td !text-[9px]">List</span>
      <div class="flex min-w-0 flex-col leading-tight">
        <span class="rt truncate text-[15px]">{props.name}</span>
        <span class="tl text-[13px]">{props.cost}</span>
      </div>
      <Button size="small" class="ml-auto" onClick={() => props.onChange()}>
        Change
      </Button>
    </div>
  );
}

function MatchOptions() {
  const [timer, setTimer] = createSignal<"none" | "long" | "short">("none");
  const session = useSession();
  const guest = () => session.user()?.guest ?? false;
  const [chosen, setMode] = createSignal<"casual" | "ranked" | "any">("ranked");
  // A guest cannot play ranked, so casual only.
  const mode = () => (guest() ? "casual" : chosen());
  const [size, setSize] = createSignal<"1k" | "2k">("1k");
  return (
    <>
      <ChipGroup
        layout="inline"
        label="Timer"
        value={timer()}
        onChange={setTimer}
        options={[
          { value: "none", label: "No limit" },
          { value: "long", label: "Long" },
          { value: "short", label: "Short" },
        ]}
      />
      <ChipGroup
        layout="inline"
        label="Mode"
        value={mode()}
        onChange={setMode}
        options={[
          { value: "casual", label: "Casual" },
          { value: "ranked", label: "Ranked", disabled: guest() },
          { value: "any", label: "Any", disabled: guest() },
        ]}
      />
      <Show when={guest()}>
        <p class="tl text-[13px]">Ranked tables need an account.</p>
      </Show>
      <ChipGroup
        layout="inline"
        label="Minerals"
        value={size()}
        onChange={setSize}
        options={[
          { value: "1k", label: "1k" },
          { value: "2k", label: "2k" },
        ]}
      />
    </>
  );
}

function MatchActions() {
  return (
    <div class="mt-2 flex flex-col gap-4 md:flex-row md:flex-wrap md:items-center md:gap-5">
      <Button variant="cta" color="secondary" disabled class="!h-14 !text-[17px] md:min-w-[260px]">
        Find match
      </Button>
      <Button variant="cta" disabled class="max-md:!h-12">
        Play vs bot
      </Button>
      <span class="tl text-sm max-md:text-center">
        Matchmaking opens later
        <Show when={online_count()}>{(count) => <> · {count()} online</>}</Show>
      </span>
    </div>
  );
}
