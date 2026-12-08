import { For, Show } from "solid-js";
import type { AbilityText, UnitProfile, Upgrade } from "../../gen/data";
import { DataErrorLink } from "../../ui/DataErrorLink";
import { RESOURCE_NAMES } from "../../ui/values";
import { counted } from "./list-issues";
import { abilityGroups, keywordText, rangeText, rateText, words } from "./unit-sheet";

/** Everything a Unit Card prints. */
export function UnitSheet(props: { profile: UnitProfile }) {
  const profile = () => props.profile;
  return (
    <div class="t1 flex flex-col gap-4 text-sm">
      <Facts profile={profile()} />
      <Weapons profile={profile()} />
      <For each={abilityGroups(profile().abilities)}>
        {(group) => (
          <section>
            <h3 class="cap tl mb-1">{group.title}</h3>
            <For each={group.abilities}>
              {(ability) => <Ability ability={ability} profile={profile()} />}
            </For>
          </section>
        )}
      </For>
      <Show when={profile().upgrades.length > 0}>
        <section>
          <h3 class="cap tl mb-1">Upgrades</h3>
          <For each={profile().upgrades}>
            {(upgrade) => <UpgradeLine upgrade={upgrade} profile={profile()} />}
          </For>
        </section>
      </Show>
      <DataErrorLink faction={profile().faction} unit_name={profile().name} />
    </div>
  );
}

function Facts(props: { profile: UnitProfile }) {
  const stats = () => {
    const card = props.profile;
    const inches = (value: number | null) => (value === null ? null : `${value}"`);
    const all: [string, string | number | null][] = [
      ["Speed", inches(card.speed_inches)],
      ["Alone", inches(card.speed_alone_inches)],
      ["Armour", card.armour],
      ["Evade", card.evade],
      ["HP", card.hit_points],
      ["Shield", card.shield],
      ["Size", card.size],
      ["Base", `${card.base_diameter_mm} mm`],
    ];
    return all.filter(([, value]) => value !== null);
  };
  const supply = () =>
    props.profile.supply
      .map((bracket) => `${bracket.supply} from ${counted(bracket.models_min, "model")}`)
      .join(", ");
  return (
    <section class="flex flex-col gap-2">
      <dl class="grid grid-cols-4 gap-2">
        <For each={stats()}>
          {([label, value]) => (
            <div>
              <dt class="cap tl">{label}</dt>
              <dd class="num">{value}</dd>
            </div>
          )}
        </For>
      </dl>
      <p>
        <span class="capitalize">{props.profile.slot}</span>
        {props.profile.unique ? " · Unique" : ""} ·{" "}
        {props.profile.combat_tags.map(words).join(", ")}
      </p>
      <p>
        {props.profile.composition
          .map((each) => `${counted(each.models, "model")}: ${each.cost_minerals} minerals`)
          .join(" · ")}
      </p>
      <p>Supply {supply()}</p>
    </section>
  );
}

function Weapons(props: { profile: UnitProfile }) {
  const headings = ["Weapon", "Phase", "Range", "Target", "RoA", "Hit", "Damage", "Surge"];
  return (
    <Show when={props.profile.weapons.length > 0}>
      <section class="overflow-x-auto">
        <table class="w-full text-left whitespace-nowrap">
          <thead>
            <tr>
              <For each={headings}>{(heading) => <th class="cap tl pr-3">{heading}</th>}</For>
            </tr>
          </thead>
          <tbody>
            <For each={props.profile.weapons}>
              {(weapon) => (
                <>
                  <tr>
                    <th class="t0 pr-3 font-semibold">{weapon.name}</th>
                    <td class="pr-3">{words(weapon.phase)}</td>
                    <td class="pr-3">{rangeText(weapon.range)}</td>
                    <td class="pr-3">{words(weapon.target)}</td>
                    <td class="pr-3">{rateText(weapon.rate_of_attack)}</td>
                    <td class="pr-3">{weapon.hit}+</td>
                    <td class="pr-3">{weapon.damage}</td>
                    <td>
                      {weapon.surge_dice
                        ? `${words(weapon.surge_dice)} vs ${weapon.surge_tags.join(", ")}`
                        : "—"}
                    </td>
                  </tr>
                  <Show when={weapon.keywords.length > 0}>
                    <tr>
                      <td colspan={headings.length} class="tl pb-1 text-xs">
                        {weapon.keywords.map(keywordText).join(", ")}
                      </td>
                    </tr>
                  </Show>
                </>
              )}
            </For>
          </tbody>
        </table>
      </section>
    </Show>
  );
}

function Ability(props: { ability: AbilityText; profile: UnitProfile }) {
  const details = () => {
    const { kind, cost, frequency } = props.ability;
    const parts: string[] = [words(kind)];
    if (cost) {
      const amount = "amount" in cost ? cost.amount : "X";
      parts.push(`${amount} ${RESOURCE_NAMES[props.profile.faction]}`);
    }
    if (frequency !== "standard") parts.push(words(frequency));
    return parts.join(" · ");
  };
  return (
    <p class="mb-1.5">
      <span class="t0 font-semibold">{props.ability.name}</span>
      <span class="tl"> · {details()}</span>
      <br />
      {props.ability.text}
    </p>
  );
}

function UpgradeLine(props: { upgrade: Upgrade; profile: UnitProfile }) {
  const cost = () =>
    props.upgrade.cost_minerals
      .map((minerals, at) => `${minerals} (${props.profile.composition[at]?.models ?? "?"})`)
      .join(" / ");
  return (
    <p class="mb-1.5">
      <span class="t0 font-semibold">{props.upgrade.name}</span>
      <span class="tl"> · {cost()} minerals</span>
      <br />
      {props.upgrade.ability?.text}
    </p>
  );
}
