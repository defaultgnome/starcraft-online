import { createRouter } from "@solidjs/router";
import { lazy } from "solid-js";
import { FixtureView } from "./pages/FixtureView";
import { Lobby } from "./pages/Lobby";

const DevGallery = lazy(() => import("./pages/DevGallery"));

export const Router = createRouter({
  routes: [
    { path: "/", component: Lobby },
    { path: "/dev/fixture", component: FixtureView },
    { path: "/dev/gallery", component: DevGallery },
  ],
});

export const { paths } = Router;
