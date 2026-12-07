import { createRouter } from "@solidjs/router";
import { FixtureView } from "./pages/FixtureView";
import { Lobby } from "./pages/Lobby";

export const Router = createRouter({
  routes: [
    { path: "/", component: Lobby },
    { path: "/dev/fixture", component: FixtureView },
  ],
});

export const { paths } = Router;
