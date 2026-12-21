// A cold load: nothing cached, so the Rules Version is still being asked for when the page is
// set up. Runs Solid's dev build, which refuses a pending read there.
import { QueryClient, QueryClientProvider } from "@tanstack/solid-query";
import {
  children,
  createComponent,
  createEffect,
  createRenderEffect,
  createRoot,
  flush,
} from "solid-js";
import { afterEach, expect, test, vi } from "vitest";
import { useContentData } from "./content";

// Without `window`, solid-query takes its server path.
vi.hoisted(() => vi.stubGlobal("window", globalThis));

afterEach(() => vi.unstubAllGlobals());

const content = {
  rules_version: "1.0.0",
  units: [],
  faction_cards: [],
  tactical_cards: [],
  creep_cards: [],
  virus_cards: [],
  deployment_cards: [],
  mission_cards: [],
  maps: [],
};

test("a page set up before the server's version is known gets the content later", async () => {
  vi.stubGlobal("fetch", async (url: string) =>
    Response.json(url === "/api/health" ? { rules_version: "1.0.0" } : content),
  );
  const client = new QueryClient();
  let seen: unknown;
  const dispose = createRoot((dispose) => {
    const tree = createComponent(QueryClientProvider, {
      client,
      get children() {
        return createComponent(() => {
          const query = useContentData();
          createEffect(
            () => (query.isSuccess ? query.data?.rules_version : undefined),
            (version) => {
              seen = version;
            },
          );
          return null;
        }, {});
      },
    });
    // Stands in for the DOM: runs the component, and keeps it alive until `dispose`.
    createRenderEffect(
      children(() => tree),
      () => {},
    );
    return dispose;
  });
  flush();
  await vi.waitFor(() => expect(seen).toBe("1.0.0"));
  dispose();
  client.clear();
});
