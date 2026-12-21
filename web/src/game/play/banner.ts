// The banners that announce a new round, phase, turn or draft result, from the events.
import { byId } from "../../data/ids";
import type { SettingsEffects } from "../../gen/api";
import type { ContentData } from "../../gen/data";
import type { Event, GameView } from "../../gen/engine";
import { atGameSpeed } from "../game-speed";
import { unitName } from "../unit-name";

/** A `big` banner is centred over the board; a `small` one sits at its top. */
export interface Banner {
  kind: "big" | "small";
  title: string;
  sub?: string;
  /** Stale by the next news: it is not shown late. */
  lapses?: true;
  /** How long it stays, already at the player's game speed. */
  ms: number;
}

export interface Announcing {
  /** The view after the events. */
  view: GameView;
  content: ContentData;
  names: [string, string];
  /** `null` for a spectator, who has no activation of their own. */
  seat: number | null;
  effects: SettingsEffects;
  game_speed_percent: number;
}

const big_ms = 1400;
const small_ms = 2200;

type Raw = Omit<Banner, "ms">;

/** `off` shows none; `subtle` only the small ones. */
export function bannersOf(events: readonly Event[], told: Announcing): Banner[] {
  if (told.effects === "off") return [];
  return rawBanners(events, told)
    .filter((banner) => told.effects === "full" || banner.kind === "small")
    .map((banner) => ({
      ...banner,
      ms: atGameSpeed(banner.kind === "big" ? big_ms : small_ms, told.game_speed_percent),
    }));
}

function rawBanners(events: readonly Event[], told: Announcing): Raw[] {
  const out: Raw[] = [];
  for (const event of events) {
    if ("round_started" in event) {
      out.push({ kind: "big", title: `Round ${event.round_started.round}` });
    } else if ("phase_started" in event) {
      out.push({ kind: "big", title: `${capital(event.phase_started.phase)} Phase` });
    } else {
      const one = banner(event, told);
      if (one !== null) out.push(one);
    }
  }
  return out;
}

function banner(event: Event, { view, content, names, seat }: Announcing): Raw | null {
  if ("activation_started" in event && event.activation_started.player === seat) {
    return { kind: "big", title: "Your activation", lapses: true };
  }
  if ("unit_activated" in event) {
    const owner = byId(view.units, event.unit_activated.unit)?.owner;
    if (owner === undefined || owner === seat) return null;
    const unit = unitName(content, view, event.unit_activated.unit);
    return { kind: "small", title: `${names[owner]} · ${unit}`, lapses: true };
  }
  if ("deployment_set" in event) {
    return { kind: "small", title: `Deployment: ${words(event.deployment_set)}` };
  }
  if ("mission_set" in event) {
    return { kind: "small", title: `Mission: ${words(event.mission_set)}` };
  }
  if ("colour_set" in event) {
    const { player, colour } = event.colour_set;
    return { kind: "small", title: `${names[player]} plays ${words(colour)}` };
  }
  return null;
}

function capital(text: string): string {
  return `${text.charAt(0).toUpperCase()}${text.slice(1)}`;
}

function words(id: string): string {
  return capital(id.replaceAll("_", " "));
}
