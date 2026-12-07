import { For } from "solid-js";
import type { GameView } from "../gen/engine";
import fixture from "../fixtures/game_view.json";

// ponytail: the engine's test parses this same file into GameView, so the cast cannot drift.
// A runtime decoder arrives with the wire format.
const view = fixture as unknown as GameView;

export function FixtureView() {
  return (
    <main class="mx-auto max-w-3xl p-6">
      <section class="panel">
        <header class="head">
          <h1 class="h2">
            Fixture · {view.rules_version} · round {view.round} · {view.phase}
          </h1>
        </header>
        <p class="p-6">
          Battlefield {view.map.width}×{view.map.height} · {view.map.terrain.length} terrain
        </p>
        <ul class="p-6">
          <For each={view.units}>
            {(unit) => (
              <li>
                #{unit.id} {unit.profile} (player {unit.owner}) · {unit.models.length} models
              </li>
            )}
          </For>
        </ul>
      </section>
    </main>
  );
}
