// Every route, one page file each. A page changes its own file, not this one.
import { createRouter } from "@solidjs/router";
import { lazy } from "solid-js";

export { public_paths } from "./shell/guard";

const Profile = lazy(() => import("./pages/Profile"));

export const Router = createRouter({
  routes: [
    // The shell redirects `/` to `/play`.
    { path: "/", component: () => null },
    { path: "/sign-in", component: lazy(() => import("./pages/SignIn")) },
    { path: "/register", component: lazy(() => import("./pages/Register")) },
    { path: "/reset", component: lazy(() => import("./pages/ResetPassword")) },
    { path: "/verify", component: lazy(() => import("./pages/VerifyEmail")) },
    { path: "/play", component: lazy(() => import("./pages/Play")) },
    { path: "/play/table", component: lazy(() => import("./pages/OpenTable")) },
    { path: "/profile", component: Profile },
    { path: "/users/:id", component: Profile },
    { path: "/settings/:section?", component: lazy(() => import("./pages/Settings")) },
    { path: "/lists", component: lazy(() => import("./pages/Lists")) },
    { path: "/lists/:id", component: lazy(() => import("./pages/ListEditor")) },
    { path: "/leaderboard", component: lazy(() => import("./pages/Leaderboard")) },
    { path: "/history", component: lazy(() => import("./pages/History")) },
    { path: "/game/:id/replay", component: lazy(() => import("./pages/Replay")) },
    { path: "/game/:id", component: lazy(() => import("./pages/Game")) },
    { path: "/dev/game", component: lazy(() => import("./pages/DevGame")) },
    { path: "/dev/gallery", component: lazy(() => import("./pages/DevGallery")) },
    { path: "/dev/cards", component: lazy(() => import("./pages/DevCards")) },
    { path: "/dev/maps", component: lazy(() => import("./pages/DevMaps")) },
    { path: "*404", component: lazy(() => import("./pages/NotFound")) },
  ],
});

export const { paths } = Router;
