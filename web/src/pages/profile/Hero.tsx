import { Show } from "solid-js";
import type { Profile } from "../../gen/api";
import { isPhone } from "../../media";
import { paths } from "../../router";
import { Avatar } from "../../ui/Avatar";
import { HexPattern } from "../../ui/HexPattern";
import { Panel } from "../../ui/Panel";
import { joined, lastSeen, winRate } from "./format";

const panel_layout =
  "flex flex-col gap-4.5 overflow-hidden px-4 py-5 " +
  "md:flex-row md:flex-wrap md:items-center md:gap-6.5 md:px-7 md:py-5.5";

export function Hero(props: { profile: Profile; mine: boolean }) {
  const record = () => props.profile.record;
  return (
    <Panel class={panel_layout}>
      <HexPattern />
      <div class="relative flex min-w-0 flex-1 items-center gap-4 md:basis-70 md:gap-6.5">
        <span class="flex drop-shadow-[0_0_12px_var(--glow)]">
          <Avatar name={props.profile.user.username} size="hero" />
        </span>
        <div class="flex min-w-0 flex-col gap-1.5">
          <div class="flex flex-wrap items-baseline gap-x-4.5">
            <h1 class="h1 text-[22px] break-words md:text-[32px]">{props.profile.user.username}</h1>
            <Show when={props.mine}>
              <a
                href={paths.settings()}
                class="lk x text-xs font-bold tracking-wider max-md:py-3.5"
              >
                Edit profile ›
              </a>
            </Show>
          </div>
          <p class="tl m-0 text-sm md:text-base">
            Joined {joined(props.profile.joined_at_s)}
            <Show when={props.profile.last_seen_at_s !== null}>
              {" "}
              · Last seen {lastSeen(props.profile.last_seen_at_s, Date.now() / 1000)}
            </Show>
          </p>
        </div>
      </div>
      <dl class="relative m-0 grid grid-cols-3 gap-2 md:flex md:gap-10">
        <Figure label="Matches" value={record().games} />
        <Show
          when={isPhone()}
          fallback={
            <Figure
              label="Record · Win rate"
              value={`${record().wins}–${record().losses}`}
              note={winRate(record())}
            />
          }
        >
          <Figure
            label="Win rate"
            value={winRate(record())}
            note={`${record().wins}W ${record().losses}L`}
          />
        </Show>
        <Figure
          label="Win streak"
          value={props.profile.win_streak}
          note={`best ${props.profile.win_streak_best}`}
        />
      </dl>
    </Panel>
  );
}

function Figure(props: { label: string; value: string | number; note?: string }) {
  return (
    <div class="max-md:border-e1 px-2.5 pt-2.5 pb-3 max-md:border md:p-0">
      <dt class="tl text-xs md:text-[15px]">{props.label}</dt>
      <dd class="m-0 flex flex-col md:flex-row md:items-baseline md:gap-2">
        <span class="num text-[22px] md:text-[28px]">{props.value}</span>
        <span class="text-t2 text-[11px] md:text-[15px]">{props.note}</span>
      </dd>
    </div>
  );
}
