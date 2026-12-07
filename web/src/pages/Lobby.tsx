import { paths } from "../router";

export function Lobby() {
  return (
    <main class="mx-auto max-w-3xl p-6">
      <section class="panel">
        <header class="head">
          <h1 class="h1">Lobby</h1>
          <a class="cta" href={paths.dev.fixture}>
            Open fixture
          </a>
        </header>
        <p class="p-6">Placeholder lobby. Real flow lands in a later step.</p>
      </section>
    </main>
  );
}
