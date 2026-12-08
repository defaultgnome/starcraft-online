// Everything the handoff sheet does not show, live so behaviour can be tried.
import { createSignal, For } from "solid-js";
import { faction, setFaction } from "../../theme";
import { Avatar } from "../../ui/Avatar";
import { Button } from "../../ui/Button";
import { Checkbox } from "../../ui/Checkbox";
import { ChipGroup } from "../../ui/ChipGroup";
import { Dialog } from "../../ui/Dialog";
import { FactionTile } from "../../ui/FactionTile";
import { HexPattern } from "../../ui/HexPattern";
import { Icon } from "../../ui/Icon";
import { IconButton } from "../../ui/IconButton";
import { ICONS, type IconName } from "../../ui/icons";
import { Logo } from "../../ui/Logo";
import { Panel } from "../../ui/Panel";
import { Slider } from "../../ui/Slider";
import { EmptyState, ErrorState, Spinner } from "../../ui/states";
import { Tabs } from "../../ui/Tabs";
import { TextField } from "../../ui/TextField";
import { Toggle } from "../../ui/Toggle";
import { toast } from "../../ui/toast";
import { FACTIONS } from "../../ui/values";

export function KitSheet() {
  return (
    <div class="grid items-start gap-8 lg:grid-cols-3">
      <Controls />
      <Fields />
      <Identity />
    </div>
  );
}

function Controls() {
  const [on, setOn] = createSignal(true);
  const [volume, setVolume] = createSignal(70);
  const [timer, setTimer] = createSignal<"short" | "long" | "none">("short");
  return (
    <Panel head={<h2 class="h2">Controls</h2>}>
      <div class="flex flex-col gap-5 p-6">
        <Tabs
          items={[
            { label: "Selected", href: "/dev/gallery" },
            { label: "Normal", href: "/" },
          ]}
        />
        <ChipGroup
          label="Timer"
          value={timer()}
          onChange={setTimer}
          options={[
            { value: "short", label: "Short" },
            { value: "long", label: "Long" },
            { value: "none", label: "None", disabled: true },
          ]}
        />
        <div class="flex items-center gap-6">
          <Toggle label="Private table" checked={on()} onChange={setOn} />
          <Checkbox label="Pinned" checked={on()} onChange={setOn} />
          <Toggle label="Disabled toggle" checked={false} disabled onChange={setOn} />
          <Checkbox label="Disabled checkbox" checked={false} disabled onChange={setOn} />
        </div>
        <Slider
          label="Volume"
          min={0}
          max={100}
          value={volume()}
          onInput={setVolume}
          format={(value) => `${value}%`}
          onReset={() => setVolume(70)}
        />
        <div class="flex flex-wrap gap-4">
          <Button size="small">Small</Button>
          <Button color="danger" size="small">
            Danger
          </Button>
          <Button variant="cta" color="danger">
            Delete account
          </Button>
          <Button variant="cta" href="/dev/gallery">
            Link
          </Button>
        </div>
      </div>
    </Panel>
  );
}

function Fields() {
  const [text, setText] = createSignal("");
  const [open, setOpen] = createSignal(false);
  return (
    <Panel head={<h2 class="h2">Fields and overlays</h2>}>
      <div class="flex flex-col gap-5 p-6">
        <TextField label="Email" type="email" value={text()} onInput={setText} />
        <TextField
          label="Password"
          type="password"
          value={text()}
          onInput={setText}
          error="At least 8 characters."
        />
        <div class="flex flex-wrap gap-4">
          <Button size="small" onClick={() => setOpen(true)}>
            Open dialog
          </Button>
          <Button size="small" onClick={() => toast("Saved.")}>
            Toast
          </Button>
          <Button size="small" onClick={() => toast("Can't reach the server.", "error")}>
            Error toast
          </Button>
        </div>
        <Dialog open={open()} onClose={() => setOpen(false)} title="Dialog">
          <p>Esc, the close button and the backdrop all close it.</p>
        </Dialog>
        <Spinner />
        <EmptyState title="No tables" body="Open one and wait for a challenger." />
        <ErrorState message="Can't reach the server." onRetry={() => toast("Retried.")} />
      </div>
    </Panel>
  );
}

function Identity() {
  return (
    <Panel head={<h2 class="h2">Identity</h2>}>
      <div class="relative flex flex-col items-start gap-5 overflow-hidden p-6">
        <HexPattern />
        <Logo variant="header" />
        <Logo variant="emblem" />
        <div class="flex items-end gap-4">
          <Avatar name="Commander Mira" size="small" />
          <Avatar name="Commander Mira" />
          <Avatar name="Commander Mira" size="large" />
        </div>
        <div class="flex w-full gap-2">
          <For each={FACTIONS}>
            {(name) => (
              <FactionTile
                faction={name}
                selected={faction() === name}
                onSelect={() => setFaction(name)}
              />
            )}
          </For>
        </div>
        <div class="flex flex-wrap gap-3">
          <For each={Object.keys(ICONS) as IconName[]}>
            {(name) => (
              <span title={name}>
                <Icon name={name} size={22} />
              </span>
            )}
          </For>
        </div>
        <IconButton icon="bell" label="Notifications" disabled />
      </div>
    </Panel>
  );
}
